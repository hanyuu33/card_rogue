# -*- coding: utf-8 -*-
"""R956 `l10n` 域（界面骨架 73 条：标题页 / 设置页 / 首次语言选择）委托 codex。

用法：
    python i18n/_run_codex_l10n.py ru
    python i18n/_run_codex_l10n.py merge ru

源 = `i18n/_l10n_zh.json`（由 `tools/_dump_l10n_zh.gd` 从 `L10n.TEXT` 引擎侧导出，
不靠正则啃 .gd）。产物 = `i18n/l10n_<lang>.json`，格式与 `l10n_es.json` 一致：扁平 key→字符串。
"""
import io
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _run_codex_long as L  # noqa: E402  复用 CODEX / 校验 / 日志
import _codex_env  # noqa: E402  统一代理（见文件头说明）

I18N = L.I18N
TASKS = os.path.join(I18N, "_l10n_tasks")
SRC = os.path.join(I18N, "_l10n_zh.json")
log = L.log


def load_src():
    return json.load(io.open(SRC, encoding="utf-8"))


def build_prompt(lang, task_rel, out_rel, n):
    return """你是资深游戏本地化译者，正在本地化一款中文卡牌 Roguelike（Steam 发行）。
目标语言：{lang}。

## 必读
1. `i18n/glossary_{code}.json` —— 已定稿术语表（638 条）+ `rules` 段，表中出现的中文词必须用表中译名。
2. `{task}` —— 待译内容，共 **{n}** 条。键是界面键名（如 `title.start`），原样照抄。

## 说明
这些是游戏骨架界面的文字：标题页按钮、设置页各项、首次进游戏的选语言页。
它们**出现在按钮和窄栏里**，必须短。中文原文已经很短，译文不要展开成解释。
`language.kicker` 原文是英文 `LANGUAGE`，保留英文即可（不要译）。

## 硬约束
1. 键原样复制，一条不少、不增、不改名。
2. 值必须是字符串；`%s` `%d` `%%` 原样保留，数量与顺序不变。
3. 原文为空串则输出空串；译文不许出现中日韩字符。
4. 按钮类**不超过 18 个字符**；说明句不超过原文的 1.6 倍视觉长度。
5. 只写 `{out}`，别动仓库其他文件。

## 输出
严格 JSON（UTF-8、无 BOM、无围栏）：

{{ "lines": {{ "<键>": "<译文>" }} }}

写完终端只回一行：DONE <条数>
""".format(lang=L.LANG_NAME[lang], code=lang, task=task_rel, n=n, out=out_rel)


def run(lang):
    src = load_src()
    os.makedirs(TASKS, exist_ok=True)
    task = os.path.join(TASKS, "task_%s.json" % lang)
    io.open(task, "w", encoding="utf-8", newline="\n").write(
        json.dumps(src, ensure_ascii=False, indent=1) + "\n")
    out_path = os.path.join(TASKS, "out_%s.json" % lang)
    log("l10n/%s  %d 条" % (lang, len(src)))
    if os.path.exists(out_path):
        try:
            got = json.load(io.open(out_path, encoding="utf-8")).get("lines", {})
            errs, _, _ = L.check(src, got)
            if not errs:
                log("  SKIP 已有且校验通过"); return True
        except Exception:  # noqa: BLE001
            pass
        os.remove(out_path)
    prompt = build_prompt(lang, os.path.relpath(task, L.ROOT).replace("\\", "/"),
                          os.path.relpath(out_path, L.ROOT).replace("\\", "/"), len(src))
    pf = os.path.join(TASKS, "_prompt_%s.txt" % lang)
    io.open(pf, "w", encoding="utf-8", newline="\n").write(prompt)
    t0 = time.time()
    try:
        proc = subprocess.run(
            [L.CODEX, "exec", "-m", L.MODEL, "-c", 'model_reasoning_effort="%s"' % L.EFFORT,
             "--json", "--skip-git-repo-check", "-s", "workspace-write", "-C", L.ROOT],
            input=prompt.encode("utf-8"), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            timeout=1800, cwd=L.ROOT, creationflags=0x08000000,
            env=_codex_env.codex_env())
        text = proc.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        log("  TIMEOUT"); return False
    io.open(pf + ".jsonl", "w", encoding="utf-8", newline="\n").write(text)
    if not os.path.exists(out_path):
        log("  FAIL 没写出文件"); return False
    got = json.load(io.open(out_path, encoding="utf-8")).get("lines", {})
    errs, warns, ok = L.check(src, got)
    log("  合格 %d/%d  %.0fs" % (ok, len(src), time.time() - t0))
    for e in errs[:10]:
        log("  ✗ " + e)
    for w in warns[:8]:
        log("  ! " + w)
    return not errs


def merge(lang):
    got = json.load(io.open(os.path.join(TASKS, "out_%s.json" % lang),
                            encoding="utf-8"))["lines"]
    src = load_src()
    miss = [k for k in src if k not in got]
    assert not miss, "缺 %d 条：%s" % (len(miss), miss[:5])
    path = os.path.join(I18N, "l10n_%s.json" % lang)
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(got, ensure_ascii=False, indent=1) + "\n")
    print("合并 -> %s  %d 条  %d 字节" % (path, len(got), os.path.getsize(path)))


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "merge":
        merge(sys.argv[2])
    elif len(sys.argv) >= 2:
        sys.exit(0 if run(sys.argv[1]) else 1)
    else:
        print(__doc__)
