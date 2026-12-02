# -*- coding: utf-8 -*-
"""R956 `traps` 域（19 条陷阱 / 工具）委托 codex 翻译。

用法：
    python i18n/_run_codex_traps.py ru
    python i18n/_run_codex_traps.py merge ru

源 = 根目录 `traps.json`（列表，含 price / damage 等非文本字段）；
产物 = `i18n/traps_<lang>.json`，格式与 `traps_en.json` 一致：只留 name / desc。
"""
import io
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _run_codex_long as L  # noqa: E402
import _codex_env  # noqa: E402  统一代理（见文件头说明）

I18N = L.I18N
ROOT = L.ROOT
TASKS = os.path.join(I18N, "_trap_tasks")
SRC = os.path.join(ROOT, "traps.json")
log = L.log


def load_src():
    """{id: {name, desc}} —— 与 cards 同形，方便复用 long 驱动那套校验。"""
    rows = json.load(io.open(SRC, encoding="utf-8"))["traps"]
    return {str(r["id"]): {"name": r["name"], "desc": r["desc"]} for r in rows}


def flatten_src(src):
    out = {}
    for k, v in src.items():
        for f in ("name", "desc"):
            out["%s/%s" % (k, f)] = v[f]
    return out


def build_prompt(lang, task_rel, out_rel, n):
    return """你是资深游戏本地化译者，正在本地化一款中文卡牌 Roguelike（Steam 发行）。
目标语言：{lang}。

## 必读
1. `i18n/glossary_{code}.json` —— 已定稿术语表（638 条）+ `rules` 段，表中出现的中文词必须用表中译名。
2. `{task}` —— 待译内容，共 **{n}** 个字段。键是位置路径（如 `7001/desc`），原样照抄。

## 本次翻译对象
陷阱 / 工具的道具说明：`name` 是道具名（短，2~3 个词），
`desc` 是「拖到战场空格上放置。敌人踩到时……用掉后从工具栏移除。」这类操作说明。

## 硬约束
1. 键原样复制，一条不少、不增、不改名。
2. 值必须是字符串；阿拉伯数字保持数字，`X` / `2X` 等变量写法原样。
3. 译文不许出现中日韩字符。
4. 道具名要短，不超过 22 个字符；说明用祈使句，别写成口语解释。
5. 只写 `{out}`，别动仓库其他文件。

## 输出
严格 JSON（UTF-8、无 BOM、无围栏）：

{{ "lines": {{ "<键>": "<译文>" }} }}

写完终端只回一行：DONE <条数>
""".format(lang=L.LANG_NAME[lang], code=lang, task=task_rel, n=n, out=out_rel)


def run(lang):
    src = load_src()
    flat = flatten_src(src)
    os.makedirs(TASKS, exist_ok=True)
    task = os.path.join(TASKS, "task_%s.json" % lang)
    io.open(task, "w", encoding="utf-8", newline="\n").write(
        json.dumps(flat, ensure_ascii=False, indent=1) + "\n")
    out_path = os.path.join(TASKS, "out_%s.json" % lang)
    log("traps/%s  %d 条 / %d 字" % (lang, len(flat), sum(len(v) for v in flat.values())))
    if os.path.exists(out_path):
        try:
            got = json.load(io.open(out_path, encoding="utf-8")).get("lines", {})
            errs, _, _ = L.check(flat, got)
            if not errs:
                log("  SKIP 已有且校验通过"); return True
        except Exception:  # noqa: BLE001
            pass
        os.remove(out_path)
    prompt = build_prompt(lang, os.path.relpath(task, ROOT).replace("\\", "/"),
                          os.path.relpath(out_path, ROOT).replace("\\", "/"), len(flat))
    pf = os.path.join(TASKS, "_prompt_%s.txt" % lang)
    io.open(pf, "w", encoding="utf-8", newline="\n").write(prompt)
    t0 = time.time()
    try:
        proc = subprocess.run(
            [L.CODEX, "exec", "-m", L.MODEL, "-c", 'model_reasoning_effort="%s"' % L.EFFORT,
             "--json", "--skip-git-repo-check", "-s", "workspace-write", "-C", ROOT],
            input=prompt.encode("utf-8"), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            timeout=1800, cwd=ROOT, creationflags=0x08000000,
            env=_codex_env.codex_env())
        text = proc.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        log("  TIMEOUT"); return False
    io.open(pf + ".jsonl", "w", encoding="utf-8", newline="\n").write(text)
    if not os.path.exists(out_path):
        log("  FAIL 没写出文件"); return False
    got = json.load(io.open(out_path, encoding="utf-8")).get("lines", {})
    errs, warns, ok = L.check(flat, got)
    log("  合格 %d/%d  %.0fs" % (ok, len(flat), time.time() - t0))
    for e in errs[:10]:
        log("  ✗ " + e)
    for w in warns[:8]:
        log("  ! " + w)
    return not errs


def merge(lang):
    got = json.load(io.open(os.path.join(TASKS, "out_%s.json" % lang),
                            encoding="utf-8"))["lines"]
    src = load_src()
    miss = [k for k in src if "%s/name" % k not in got or "%s/desc" % k not in got]
    assert not miss, "缺 %d 条：%s" % (len(miss), miss[:5])
    out = {"version": 1, "lang": lang, "source": "traps.json",
           "traps": {k: {"name": got["%s/name" % k], "desc": got["%s/desc" % k]}
                     for k in src}}
    path = os.path.join(I18N, "traps_%s.json" % lang)
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    print("合并 -> %s  %d 条  %d 字节" % (path, len(out["traps"]), os.path.getsize(path)))


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "merge":
        merge(sys.argv[2])
    elif len(sys.argv) >= 2:
        sys.exit(0 if run(sys.argv[1]) else 1)
    else:
        print(__doc__)
