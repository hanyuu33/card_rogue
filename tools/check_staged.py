# -*- coding: utf-8 -*-
"""素材闸门：拦住「没正式更新进游戏的图片素材」进版本库（R953b）。

## 为什么要有这个脚本

店长反复说过同一件事：**没接入游戏的图不要提交**。但历史上它一次次被重新加回来，
因为拦它的只有 `.gitignore` 和人的记性，而这两样都会失效：

  * `git add -f` / `git add -A` 会绕过 `.gitignore`；
  * 「这图是不是已经进游戏了」要靠人脑判断，而人脑在出图批次里正好最糊涂；
  * 存量（`assets/pics/_pending/` 116 张）历史上一直躺在库里，谁 `git add assets/`
    都会把它连同旧图一起再提交一遍（R953b 已 `git rm -r --cached` 移出，规则永久保留）。

所以这里把判断写成**可执行规则**：提交前跑一次，命中就退出码 1，直接拦在门口。

## 两类规则

**BAN（硬禁）**——这些路径下的东西**永远**不该进版本库，命中即失败，不给放行开关：
    art_src/                     出图过程档案（R940 起移出，见 .gitignore 同段注释）
    assets/pics/_pending/        候选图 / 被替换下来的旧图（R953b 移出）
    assets/ui/_bgnew/            裁切前的 1536x1024 原图
    release/trailer/             宣传片素材（raw/ 单项 9.4GB）
    assets/audio/_audition/*/raw|audition|loop
    根目录探针图（_*.png / shot_*.png）、一次性备份目录（_bk_* / _preview/）

**UNUSED（未接入）**——`assets/` 下的 png，文件名既不是卡/道具 id、也没被任何
代码 / 场景 / JSON 引用 → 判为「图已有、游戏没用到」。默认只告警，`--strict` 下失败。
判定刻意**保守**（宁可漏判也不误杀）：stem 本体、去掉版本后缀、前 6 字符，
任一在文本里出现就算已接入。
数据驱动的拼接族（`bg_<事件键>` / `bx_<特效名>`）另按「前缀 + 数据里真实存在的键」判定：
源码里只有 `bg_%s` 这种模板，纯子串判断看不见后缀（R990）。

## 用法

    python tools/check_staged.py              # 查暂存区（提交前必跑）
    python tools/check_staged.py --strict     # 未接入也算失败
    python tools/check_staged.py --tracked    # 查全部已跟踪文件（存量审计，_verify 用）
    python tools/check_staged.py --paths a b  # 查指定路径（还没 add 时预估）

退出码：0 = 干净；1 = 有违规；2 = 用法/环境问题。
"""
import argparse
import io
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ── BAN：命中即失败，无放行开关 ────────────────────────────────────────────────
# (判定, 说明)。判定以 "/" 结尾 = 目录前缀；否则 = fnmatch 风格的通配。
BAN_RULES = [
    ("art_src/", "出图过程档案（R940 移出，只推正式素材）"),
    ("assets/pics/_pending/", "候选图 / 被替换的旧图（R953b 移出）"),
    ("assets/ui/_bgnew/", "裁切前的 1536x1024 原图"),
    ("release/trailer/", "宣传片素材（raw 单项 9.4GB）"),
    ("assets/audio/_audition/raw/", "试听素材（可幂等重下）"),
    ("assets/audio/_audition/audition/", "试听成片（可重生成）"),
    ("assets/audio/_audition/loop/", "zip 抓出来的 loop ogg（可重抓）"),
    ("_bk_", "一次性备份目录（含 .gdignore 的 _bk_*）"),
    ("_preview/", "预览产物"),
    ("_exe_title.png", "一次性探针图"),
]
BAN_GLOBS = [
    re.compile(r"^_/[^/]+\.png$"),                                   # 根目录 _*.png
    re.compile(r"^_[^/]*\.png$"),                                    # 根目录探针图（无子目录）
    re.compile(r"(^|/)shot_[^/]*\.png$"),                            # 调试截图
    re.compile(r"(^|/)screenshot[^/]*\.png$"),
    re.compile(r"\.(tmp|orig|bak|rej)$"),                            # 编辑器残留
    re.compile(r"(^|/)\.DS_Store$"),
]

# R1065（店长：「参考图可以推」）：art_src/ 硬禁的唯一例外 —— 新风格 7 张参考图。
#   只放行这一个精确目录（与 .gitignore 的 ! 例外、pre-push 的豁免同一条路径），
#   其余 art_src 过程稿 / 候选图 / 旧图照旧硬禁；不要把它改成宽泛的 `_ref/` 通配，
#   否则任何批次的参考图都能被带进版本库。
ART_REF_ALLOW = (
    "art_src/2026-12-10_森林精魄卡图交付/_ref/",
)

# 素材类扩展名（只有这些才做 UNUSED 检测）
ASSET_EXT = (".png", ".jpg", ".jpeg", ".webp", ".ogg", ".wav", ".mp3")

# UNUSED 检测的搜索范围：代码 / 场景 / 数据 / 文本表
TEXT_GLOBS = ("scripts", "tools", "content", "i18n", "addons")
TEXT_SUFFIX = (".gd", ".tscn", ".tres", ".json", ".cfg", ".md", ".py")


def _git(*args):
    p = subprocess.run(["git"] + list(args), cwd=ROOT,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        sys.stderr.write(p.stderr.decode("utf-8", "replace"))
        sys.exit(2)
    return p.stdout.decode("utf-8", "replace")


def _staged_paths():
    return [p for p in _git("diff", "--cached", "--name-only", "--diff-filter=ACMR").split("\n") if p.strip()]


def _tracked_paths():
    return [p for p in _git("ls-files").split("\n") if p.strip()]


def ban_hits(paths):
    """返回 [(path, reason)] —— 命中硬禁规则的路径。"""
    hits = []
    for p in paths:
        p = p.replace("\\", "/")
        if p.startswith(ART_REF_ALLOW):
            continue          # R1065：新风格 7 张参考图（店长口径允许入库）
        for pref, reason in BAN_RULES:
            if p == pref.rstrip("/") or p.startswith(pref):
                hits.append((p, reason))
                break
        else:
            for rx in BAN_GLOBS:
                if rx.search(p):
                    hits.append((p, "一次性产物 / 编辑器残留"))
                    break
    return hits


def _load_ids():
    """卡 / 道具 / 关卡的 id 集合 —— 纯数字文件名靠这个判「是不是游戏里的东西」。"""
    ids = set()
    for f, key in (("cards.json", "cards"), ("relics.json", "relics")):
        p = os.path.join(ROOT, f)
        if not os.path.isfile(p):
            continue
        try:
            d = json.load(io.open(p, encoding="utf-8"))
        except Exception:
            continue
        arr = d.get(key, d) if isinstance(d, dict) else d
        if isinstance(arr, list):
            for it in arr:
                if isinstance(it, dict) and isinstance(it.get("id"), int):
                    ids.add(str(it["id"]))
    return ids


def _load_text():
    """把全部代码 / 场景 / 数据拼成一个大字符串，用于「名字有没有被引用」判定。"""
    buf = []
    for base in TEXT_GLOBS:
        d = os.path.join(ROOT, base)
        if not os.path.isdir(d):
            continue
        for dirpath, dirnames, filenames in os.walk(d):
            dirnames[:] = [x for x in dirnames if x not in (".godot", "__pycache__")]
            for fn in filenames:
                if not fn.endswith(TEXT_SUFFIX):
                    continue
                fp = os.path.join(dirpath, fn)
                try:
                    if os.path.getsize(fp) > 8 * 1024 * 1024:
                        continue
                    buf.append(io.open(fp, encoding="utf-8", errors="ignore").read())
                except OSError:
                    pass
    # 根目录的数据文件也算引用来源
    for fn in ("cards.json", "relics.json", "project.godot"):
        fp = os.path.join(ROOT, fn)
        if os.path.isfile(fp):
            buf.append(io.open(fp, encoding="utf-8", errors="ignore").read())
    return "\n".join(buf)


# R990：数据驱动的拼接族 —— 源码里只有 `<前缀> + 键 + ".png"`，键来自数据而不是字面量。
#   (前缀, 键源文件, 取键函数)：键源缺失 / 解析失败时返回空集 → 该族按原规则判（不会放宽）。
CONCAT_FAMILIES = (
    # UiAssets.event_bg_path(kind) -> res://assets/ui/bg_<事件键>.png
    ("bg_", "i18n/event_ui_zh_canonical.json", "_event_ui_keys"),
    # FxArt.path_of(name) -> res://assets/fx/bx_<特效名>.png
    ("bx_", "scripts/fx_art.gd", "_fx_art_names"),
)
_concat_cache = {}


def _event_ui_keys(text):
    """事件分组键：event_ui 的 options / results / pickers 三节的分组名。"""
    try:
        d = json.loads(text)
    except Exception:
        return set()
    keys = set()
    for section in ("options", "results", "pickers"):
        for group in (d.get(section, {}) if isinstance(d, dict) else {}):
            keys.add(str(group))
    return keys


def _fx_art_names(text):
    """特效名：fx_art.gd 里 `const XXX := "name"` 的小写值（机制专属 + 技能通用两族）。"""
    return set(re.findall(r'const [A-Z][A-Z0-9_]* := "([a-z][a-z0-9_]*)"', text))


def _concat_used(stem):
    """stem 是不是「拼接前缀 + 该族数据里真实存在的键"。."""
    for prefix, rel, loader in CONCAT_FAMILIES:
        if not stem.startswith(prefix) or len(stem) <= len(prefix):
            continue
        if rel not in _concat_cache:
            keys = set()
            fp = os.path.join(ROOT, rel)
            if os.path.isfile(fp):
                try:
                    keys = globals()[loader](io.open(fp, encoding="utf-8", errors="ignore").read())
                except Exception:
                    keys = set()
            _concat_cache[rel] = keys
        if stem[len(prefix):] in _concat_cache[rel]:
            return True
    return False


def _stems(stem):
    """候选匹配串：本体 / 去版本后缀 / 首个下划线前 / 前 6 字符。

    刻意宽松 —— 这些候选只要有一个在源码里出现过就算「已接入」。
    宁可漏判（把没用的图放过），也不误判（把在用的图拦下），
    因为误判会让店长在正常出图时被反复卡住，那时人就会去加 `-f` 绕过闸门。
    """
    out = [stem]
    s = re.sub(r"_v\d+$", "", stem)
    s = re.sub(r"_\d+x\d+$", "", s)
    s = re.sub(r"_\d+$", "", s)
    if s != stem:
        out.append(s)
    # 程序拼路径的图（art_frame_%s.png / 8002_%s.png）源码里只有前缀，
    # 所以「首个下划线之前」的片段也必须算已接入。
    head = s.split("_")[0]
    if len(head) >= 3:
        out.append(head)
    if len(s) > 6:
        out.append(s[:6])
    return out


def unused_hits(paths, ids=None, text=None):
    """返回 [(path, 说明)] —— assets/ 下「已有图、游戏没引用」的文件。"""
    ids = _load_ids() if ids is None else ids
    text = _load_text() if text is None else text
    hits = []
    for p in paths:
        p = p.replace("\\", "/")
        if not p.startswith("assets/") or not p.lower().endswith(ASSET_EXT):
            continue
        if p.endswith(".import"):
            continue
        stem = os.path.splitext(os.path.basename(p))[0]
        if stem.isdigit() and stem in ids:
            continue
        # 名字被引用就是「接入」了。这里用纯子串判断（不加词边界）——
        # 程序拼路径时源码里只有 `art_frame_%s.png` 这种带下划线的前缀，
        # 加边界会把 `art_fr` 判成没出现，属于误杀。
        if _concat_used(stem):
            continue
        if any(c in text for c in _stems(stem)):
            continue
        hits.append((p, "文件名未被任何代码 / 场景 / 数据引用"))
    return hits


def main():
    ap = argparse.ArgumentParser(description="素材闸门：拦住没进游戏的图片素材")
    ap.add_argument("--strict", action="store_true", help="未接入的素材也算失败")
    ap.add_argument("--tracked", action="store_true", help="检查全部已跟踪文件（存量审计）")
    ap.add_argument("--paths", nargs="*", default=None, help="检查指定路径")
    ap.add_argument("--quiet", action="store_true", help="只打结论行")
    a = ap.parse_args()

    if a.paths is not None:
        paths, scope = a.paths, "指定路径"
    elif a.tracked:
        paths, scope = _tracked_paths(), "已跟踪"
    else:
        paths, scope = _staged_paths(), "暂存区"

    if not paths:
        print("assets  0 检查 / 0 违规（%s为空）" % scope)
        return 0

    bad = ban_hits(paths)
    unused = unused_hits(paths)
    n_asset = sum(1 for p in paths if p.lower().endswith(ASSET_EXT))

    if bad and not a.quiet:
        print("✗ 命中硬禁路径（这些永远不该进版本库）：")
        for p, why in bad[:40]:
            print("    %-52s %s" % (p, why))
        if len(bad) > 40:
            print("    ... 另有 %d 条" % (len(bad) - 40))

    if unused and not a.quiet:
        print("%s 未接入游戏的素材（%d）：" % ("✗" if a.strict else "!", len(unused)))
        for p, why in unused[:40]:
            print("    %-52s %s" % (p, why))
        if len(unused) > 40:
            print("    ... 另有 %d 条" % (len(unused) - 40))

    fail = bool(bad) or (a.strict and bool(unused))
    print("assets  %d 检查（其中素材 %d） / %d 硬禁 / %d 未接入%s"
          % (len(paths), n_asset, len(bad), len(unused),
             "" if a.strict else "（未接入仅告警）"))
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
