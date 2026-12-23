# -*- coding: utf-8 -*-
"""发行包内容闸门：检查 EXE / APK / PCK 实际打包内容 + 导出预设排除规则（R1079）。

## 为什么要有这个脚本

2026-12-23 全量体检查出：历史发行包把**十个测试脚本**（`scripts/test_*.gd`，
其中 `test_engine.gdc` 单项 1.6MB）、两个开发预览场景（`adventure_ui_preview` /
`reward_adventure_preview`）、`i18n/_*_tasks/` 上百个翻译审稿 JSON、根目录
`_*_audit.json` 和 `output/` 出图过程目录全部打进了包。原因是 `export_presets.cfg`
用 `all_resources` 全量导出，排除规则里没有这几项。

「导出前看一眼」不管用，所以拆成两条可执行规则：

  1. `--presets`：读 `export_presets.cfg`，每个预设的 `exclude_filter` 必须覆盖
     `REQUIRED_EXCLUDES` 里的每一项（`_verify.py` 每次跑，配置漏了就红）。
  2. 给定实际包（`.exe` 内嵌 PCK / 独立 `.pck` / `.apk`）解析**真实清单**：
     BAN 命中即失败；`REQUIRED_PRESENT` 缺失也失败（防过度排除把正常资源排掉）。
     `--list` / `--csv` 输出完整清单，供发布验收留档。

## 包格式

* EXE 内嵌 PCK：Godot 4 在 exe 尾部追加 PCK；最后 12 字节是
  `[uint64 pck_size][uint32 "GDPC"]`，PCK 起点 = 文件长度 - 12 - pck_size。
  起点 +96 字节处起是目录：`uint32 条数`，之后逐条
  `uint32 路径长 + 路径 + int64 offset + int64 size + 20 字节 (MD5 16 + flags 4)`。
  （偏移量与 Godot 4.3 `pck_packer.cpp` 的头部布局一致，已在 dist/Quackill.exe 实测。）
* 独立 `.pck`：同上，起点 = 0（文件尾部同样带 trailer）。
* `.apk`：zip；Godot 资源在 `assets/` 前缀下（`assets/scripts/...`），
  去掉前缀后按同一份规则判定。

## 用法

    python tools/check_release_pack.py --presets                  # 校验导出预设（_verify 用）
    python tools/check_release_pack.py dist/Quackill.exe ...      # 检查实际包
    python tools/check_release_pack.py --list dist/Quackill.exe   # 目录分布
    python tools/check_release_pack.py --csv out.csv dist/x.apk   # 导出全清单

退出码：0 = 通过；1 = 有违规/缺项；2 = 参数或解析错误。
"""
import csv
import os
import re
import struct
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PRESETS_CFG = os.path.join(ROOT, "export_presets.cfg")

# 每个预设的 exclude_filter 必须逐项包含；右列是缺了会漏什么
REQUIRED_EXCLUDES = [
    ("scripts/test_*.gd", "测试脚本（test_engine.gdc 1.6MB 等）"),
    ("scripts/*_preview.gd", "开发预览脚本"),
    ("scenes/*_preview.tscn", "开发预览场景"),
    ("i18n/_*", "翻译审稿任务/过程 JSON"),
    ("_*/*", "根目录下划线过程/备份目录（_audit_* / _bk_* / _preview / _shots 等；"
             "CSV 还会被导成 .translation 混进包）"),
    ("_*.json", "根目录审计 JSON"),
    ("output/*", "出图过程目录"),
    ("tools/*", "工具脚本"),
    ("release/*", "发行素材"),
    ("assets/pics/_pending/*", "未采用候选图"),
    ("*.py", "Python 工具"),
    ("*.md", "文档"),
    ("*.txt", "文本"),
    ("*.log", "日志"),
    ("*.cfg", "配置"),
]

# 故意放进包里的「违规路径」判定；返回说明串，None = 正常
_EXT_BANNED = (".py", ".pyc", ".md", ".txt", ".log", ".tmp", ".bat", ".cfg",
               ".keystore", ".ps1", ".csv", ".html")


def _ban_reason(rel):
    low = rel.lower()
    if rel.startswith("scripts/test_"):
        return "测试脚本"
    if re.match(r"^scripts/[^/]*_preview\.gd(\.remap)?$", rel):
        return "开发预览脚本"
    if re.match(r"^scenes/[^/]*_preview\.tscn(\.remap)?$", rel):
        return "开发预览场景"
    if rel.startswith(".godot/exported/") and low.endswith("_preview.scn"):
        return "开发预览场景（导出转换产物）"
    if rel.startswith("i18n/_"):
        return "翻译审稿/任务过程文件"
    if "/" not in rel and rel.startswith("_") and rel.endswith(".json"):
        return "根目录审计 JSON"
    if rel.split("/", 1)[0].startswith("_"):
        return "根目录下划线过程/备份目录"
    if rel.startswith("output/"):
        return "出图过程目录"
    if rel.startswith("tools/") or rel.startswith("release/") or rel.startswith("art_src/"):
        return "工具/发行素材目录"
    if rel.startswith("assets/pics/_pending/") or rel.startswith("_bk_") or rel.startswith("_preview/"):
        return "未采用候选图/备份目录"
    if "__pycache__" in rel.split("/"):
        return "Python 缓存"
    if rel.startswith(".godot/"):
        # .godot/ 下是导出器自己的产物（exported/*.scn、extension_list.cfg、
        # global_script_class_cache.cfg）；.cfg 白名单只放这一层
        return None
    if low.endswith(_EXT_BANNED):
        return "不该进包的文件类型（%s）" % os.path.splitext(low)[1]
    return None


# 包内必须存在的条目（任一条缺失 = 排除规则过度，会缺资源）
REQUIRED_PRESENT = [
    "project.binary",
    "cards.json",
    "relics.json",
    "traps.json",
    "stories.json",
    "i18n/cards_en.json",
    "i18n/cards_ja.json",
    "i18n/cards_ru.json",
    "i18n/cards_es.json",
    "i18n/cards_pt.json",
    "i18n/cards_zh_hant.json",
    "i18n/interface_zh_canonical.json",
    "i18n/narrative_zh_canonical.json",
    "i18n/event_ui_zh_canonical.json",
    "scenes/title.tscn.remap",
    "scripts/game_engine.gd.remap",
    "scripts/game_i18n.gd.remap",
]


# ---------------------------------------------------------------- 包解析

def _normalize(name):
    name = name.replace("\\", "/")
    if name.startswith("res://"):
        name = name[6:]
    if name.startswith("./"):
        name = name[2:]
    return name


def read_pck_entries(path):
    """返回 [(rel_path, size)]；失败抛 ValueError。只 seek 读索引，不整读文件。

    两种形态：
      * EXE 内嵌 PCK（embed_pck=true）：exe 尾部 12 字节是 [uint64 pck_size]["GDPC"]，
        PCK 起点 = total - 12 - pck_size；
      * 独立 .pck（--export-pack / embed_pck=false 的 .pck 文件）：没有 trailer，
        起点就是文件开头（已验证 `--export-pack` 产物）。
    """
    total = os.path.getsize(path)
    if total < 12 + 96:
        raise ValueError("文件太小，不是 PCK: %d 字节" % total)
    with open(path, "rb") as f:
        if f.read(4) != b"GDPC":
            raise ValueError("不是 PCK（开头无 GDPC 魔数）；若该预设 embed_pck=false，"
                             "内容在同目录同名 .pck，请改查 .pck")
        start = 0
        f.seek(total - 12)
        trailer = f.read(12)
        tsize = struct.unpack("<Q", trailer[:8])[0]
        if trailer[8:12] == b"GDPC" and 0 <= total - 12 - tsize <= total - 96:
            f.seek(total - 12 - tsize)
            if f.read(4) == b"GDPC":
                start = total - 12 - tsize
        f.seek(start + 96)
        raw = f.read(4)
        if len(raw) < 4:
            raise ValueError("读不到目录条数")
        n = struct.unpack("<I", raw)[0]
        if n > 2000000:
            raise ValueError("目录条数异常: %d" % n)
        out = []
        for i in range(n):
            l = struct.unpack("<I", f.read(4))[0]
            if l > 4096:
                raise ValueError("第 %d 条路径长度异常: %d" % (i, l))
            p = f.read(l).rstrip(b"\0").decode("utf-8", "replace")
            off, sz = struct.unpack("<QQ", f.read(16))
            f.read(20)  # MD5 16 + flags 4
            out.append((_normalize(p), sz))
    return out


def read_apk_entries(path):
    """返回 [(rel_path, size)]；zip 内 assets/ 前缀剥掉，其余（lib/、classes.dex 等）丢弃。"""
    out = []
    with zipfile.ZipFile(path) as z:
        for info in z.infolist():
            name = info.filename.replace("\\", "/")
            if not name.startswith("assets/"):
                continue
            rel = name[len("assets/"):]
            if not rel or rel.endswith("/"):
                continue
            out.append((rel, info.file_size))
    return out


def read_entries(path):
    low = path.lower()
    if low.endswith(".apk"):
        return read_apk_entries(path), "apk"
    if low.endswith(".pck"):
        return read_pck_entries(path), "pck"
    if low.endswith(".exe"):
        return read_pck_entries(path), "exe+pck"
    raise ValueError("不认识的包类型（只支持 .exe / .pck / .apk）: %s" % path)


# ---------------------------------------------------------------- 检查

class Gate(object):
    def __init__(self, quiet=False):
        self.quiet = quiet
        self.ok = 0
        self.fails = []

    def check(self, cond, msg):
        if cond:
            self.ok += 1
        else:
            self.fails.append(msg)
        return cond


def check_package(g, path):
    name = os.path.basename(path)
    try:
        entries, kind = read_entries(path)
    except Exception as e:  # noqa: BLE001
        g.check(False, "%s 解析失败：%s" % (name, e))
        return
    g.check(len(entries) > 0, "%s 清单为空" % name)
    rel_set = set()
    bad = {}
    for rel, _sz in entries:
        rel_set.add(rel)
        why = _ban_reason(rel)
        if why:
            bad.setdefault(why, []).append(rel)
    g.check(not bad, "%s 含违规条目 %d 项：%s" % (
        name, sum(len(v) for v in bad.values()),
        "；".join("%s×%d（如 %s）" % (k, len(v), v[0]) for k, v in sorted(bad.items()))))
    missing = [r for r in REQUIRED_PRESENT if r not in rel_set]
    g.check(not missing, "%s 缺必需资源 %d 项：%s" % (name, len(missing), missing[:6]))
    if not g.quiet:
        print("  [%s] %s：%d 条，违规 %d，缺必需 %d" % (
            kind, name, len(entries), sum(len(v) for v in bad.values()), len(missing)))


def load_presets():
    """返回 [(preset_name, exclude_filter_raw)]——按 [preset.N] 块顺序。"""
    presets = []
    cur = None
    with open(PRESETS_CFG, "r", encoding="utf-8") as f:
        for line in f:
            s = line.strip()
            # [preset.N] 是预设本体，[preset.N.options] 是选项块——不算新预设
            if re.match(r"^\[preset\.\d+\]$", s):
                if cur is not None:
                    presets.append(cur)
                cur = {"name": "", "exclude": ""}
            elif cur is not None:
                if s.startswith("name="):
                    cur["name"] = s[5:].strip().strip('"')
                elif s.startswith("exclude_filter="):
                    cur["exclude"] = s[len("exclude_filter="):].strip().strip('"')
    if cur is not None:
        presets.append(cur)
    return [(p["name"], p["exclude"]) for p in presets]


def check_presets(g):
    if not os.path.isfile(PRESETS_CFG):
        g.check(False, "找不到 export_presets.cfg")
        return
    presets = load_presets()
    g.check(len(presets) > 0, "export_presets.cfg 里没读到任何预设")
    for name, excl in presets:
        items = set(x.strip() for x in excl.split(",") if x.strip())
        missing = [pat for pat, _why in REQUIRED_EXCLUDES if pat not in items]
        g.check(not missing, "预设「%s」exclude_filter 缺：%s" % (name, ", ".join(missing)))


def main():
    args = sys.argv[1:]
    do_list = "--list" in args
    csv_path = None
    if "--csv" in args:
        i = args.index("--csv")
        if i + 1 >= len(args):
            print("--csv 后面要跟输出路径")
            return 2
        csv_path = args[i + 1]
        del args[i:i + 2]
    args = [a for a in args if a != "--list"]

    g = Gate(quiet=False)
    if "--presets" in args:
        check_presets(g)
        for m in g.fails:
            print("    !! " + m)
        print("pack  presets %d 检查 / %d 失败" % (g.ok, len(g.fails)))
        return 1 if g.fails else 0

    if not args:
        print(__doc__)
        return 2
    for path in args:
        if not os.path.isfile(path):
            print("找不到文件：" + path)
            return 2
        check_package(g, path)
        if do_list or csv_path:
            try:
                entries, _kind = read_entries(path)
            except Exception:  # noqa: BLE001 —— check_package 已经报过解析失败
                continue
            if do_list:
                counts = {}
                top_bytes = {}
                for rel, sz in entries:
                    top = rel.split("/")[0] if "/" in rel else ("(根)" + os.path.splitext(rel)[1])
                    counts[top] = counts.get(top, 0) + 1
                    top_bytes[top] = top_bytes.get(top, 0) + sz
                for top in sorted(counts, key=lambda k: -counts[k]):
                    print("    %-28s %5d 项  %8.1f KB" % (top, counts[top], top_bytes[top] / 1024.0))
            if csv_path:
                with open(csv_path, "w", newline="", encoding="utf-8") as cf:
                    w = csv.writer(cf)
                    w.writerow(["file", "bytes"])
                    for rel, sz in sorted(entries):
                        w.writerow([rel, sz])
                print("  清单已写：" + csv_path)
    for m in g.fails:
        print("    !! " + m[:400])
    print("pack  %d 检查 / %d 失败" % (g.ok, len(g.fails)))
    return 1 if g.fails else 0


if __name__ == "__main__":
    sys.exit(main())
