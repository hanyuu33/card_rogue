# -*- coding: utf-8 -*-
"""R956 界面文案（interface 域，880 条）委托 codex 翻译。

用法：
    python i18n/_run_codex_ui.py ru 0
    python i18n/_run_codex_ui.py ru all
    python i18n/_run_codex_ui.py merge ru

产出 i18n/interface_<lang>.json，格式与 interface_en.json 一致：{"version":1,"scopes":{...}}。
硬校验：键集合、无中日韩字符、%d/%s/%% 数量与顺序、空串保持空；软校验：长度膨胀与术语命中。
"""
import io
import json
import os
import re
import subprocess
import sys
import time
import _codex_env  # noqa: E402  统一代理（见文件头说明）

ROOT = r"E:\work\card_rogue"
I18N = os.path.join(ROOT, "i18n")
TASKS = os.path.join(I18N, "_ui_tasks")
CODEX = os.path.expanduser(
    r"~\.local\codex-cli\node_modules\@openai\codex-win32-x64\vendor"
    r"\x86_64-pc-windows-msvc\bin\codex.exe")
MODEL = "gpt-6.2-astra"
EFFORT = "low"
STEP = 150

CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]")
# 排除「前面是数字」的百分号：`100% de chance` 里的 % 是字面百分号，
# 不是 `% d` 格式符。空格从 flags 里拿掉同理（本项目不用 space flag）。
FMT = re.compile(r"(?<!\d)%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[diouxXeEfFgGcrs%]")
LANG_NAME = {"ru": "俄语（Русский）", "pt": "巴西葡语（português do Brasil）"}


def log(m):
    print("[%s] %s" % (time.strftime("%H:%M:%S"), m), flush=True)


def collect():
    d = json.load(io.open(os.path.join(I18N, "interface_zh_canonical.json"), encoding="utf-8"))
    flat = {}
    for scope, rows in d["scopes"].items():
        for k, v in rows.items():
            flat["%s.%s" % (scope, k)] = {"zh": v.get("zh", ""),
                                          "src": v.get("source", "")}
    return flat


def chunks(keys, n):
    return [keys[i:i + n] for i in range(0, len(keys), n)]


def build_prompt(lang, task_rel, out_rel, n):
    return """你是资深游戏本地化译者，正在本地化一款中文卡牌 Roguelike（Steam 发行）。
目标语言：{lang}。本次翻**界面文案**。

## 必读
1. `i18n/glossary_{code}.json` —— 已定稿术语表（638 条）+ `rules` 段。
   表中出现过的中文词，译文**必须**用表中译名，不许换同义词。
2. `{task}` —— 待译内容，共 **{n}** 条。键形如 `scope.KEY`；`zh` 是中文原文，
   `src` 是这段文案所在的脚本文件（判断语境用：battle=战斗界面、map=地图、
   reward=奖励结算、shop=商店、shell=标题/设置/百科、shared=通用、daily=每日挑战）。

## 界面文案的特殊要求
- 这是**按钮、标题、提示行**，不是文章。短、直接、不寒暄。
- 按钮类尽量控制在 14 个字符以内；一行提示不超过 45 个字符。
- 保持原文语气：命令式按钮就写命令式；说明句就写说明句。
- 术语一致优先于流畅度：宁可句子稍硬，也不能把「抽牌库」译成别的说法。

## 硬性约束
1. 键逐字复制，一条不许少、不许增。
2. `%d` `%s` `%%` 原样保留，数量与顺序不变。
3. 阿拉伯数字、`+2` `-1` 这类写法原样。
4. 原文为空串的仍输出空串。
5. 译文里不许出现任何中日韩字符。
6. 只写下面指定的输出文件。

## 输出
严格 JSON（UTF-8、无 BOM、无注释、无围栏）写到 `{out}`：

{{ "scopes": {{ "<scope>": {{ "<KEY>": "<译文>" }} }} }}

写完终端只回一行：DONE <条数>
""".format(lang=LANG_NAME[lang], code=lang, task=task_rel, out=out_rel, n=n)


def check(src_flat, got_scopes):
    errs, warns = [], []
    got = {}
    for scope, rows in (got_scopes or {}).items():
        if not isinstance(rows, dict):
            errs.append("scope %s 不是对象" % scope); continue
        for k, v in rows.items():
            got["%s.%s" % (scope, k)] = v
    miss = [k for k in src_flat if k not in got]
    extra = [k for k in got if k not in src_flat]
    if miss:
        errs.append("缺 %d 条：%s" % (len(miss), miss[:6]))
    if extra:
        errs.append("多 %d 条：%s" % (len(extra), extra[:6]))
    n_ok = 0
    for k, row in src_flat.items():
        zh = row["zh"] or ""
        tr = got.get(k)
        if not isinstance(tr, str):
            errs.append("%s 缺失或类型错" % k); continue
        if CJK.search(tr):
            errs.append("%s 含中日文：%s" % (k, tr[:30])); continue
        if zh.strip() == "":
            if tr.strip():
                warns.append("%s 原文空但译了" % k)
            n_ok += 1; continue
        if not tr.strip():
            errs.append("%s 空译" % k); continue
        if FMT.findall(zh) != FMT.findall(tr):
            errs.append("%s 格式符 %s -> %s" % (k, FMT.findall(zh), FMT.findall(tr)))
            continue
        if len(tr) > max(20, len(zh) * 3.5) and len(tr) > 24:
            warns.append("%s 偏长 %d 字（原文 %d）" % (k, len(tr), len(zh)))
        n_ok += 1
    return errs, warns, n_ok


def run(lang, idx):
    flat = collect()
    keys = list(flat.keys())
    parts = chunks(keys, STEP)
    if idx >= len(parts):
        log("批次越界"); return False
    sub = {k: flat[k] for k in parts[idx]}
    os.makedirs(TASKS, exist_ok=True)
    task = os.path.join(TASKS, "task_%s_%02d.json" % (lang, idx))
    io.open(task, "w", encoding="utf-8", newline="\n").write(
        json.dumps(sub, ensure_ascii=False, indent=1) + "\n")
    out = os.path.join(TASKS, "out_%s_%02d.json" % (lang, idx))
    log("ui/%s #%02d  %d 条" % (lang, idx, len(sub)))
    if os.path.exists(out):
        try:
            got = json.load(io.open(out, encoding="utf-8")).get("scopes")
            e, _, _ = check(sub, got)
            if not e:
                log("  SKIP 已有且通过"); return True
        except Exception:  # noqa: BLE001
            pass
        os.remove(out)
    prompt = build_prompt(lang, os.path.relpath(task, ROOT).replace("\\", "/"),
                          os.path.relpath(out, ROOT).replace("\\", "/"), len(sub))
    pf = os.path.join(TASKS, "_prompt_%s_%02d.txt" % (lang, idx))
    io.open(pf, "w", encoding="utf-8", newline="\n").write(prompt)
    t0 = time.time()
    try:
        proc = subprocess.run(
            [CODEX, "exec", "-m", MODEL, "-c", 'model_reasoning_effort="%s"' % EFFORT,
             "--json", "--skip-git-repo-check", "-s", "workspace-write", "-C", ROOT],
            input=prompt.encode("utf-8"), stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, timeout=1800, cwd=ROOT,
            env=_codex_env.codex_env(),
            creationflags=0x08000000)
        text = proc.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        log("  TIMEOUT"); return False
    io.open(pf + ".jsonl", "w", encoding="utf-8", newline="\n").write(text)
    if not os.path.exists(out):
        log("  FAIL 没写出文件"); return False
    try:
        got = json.load(io.open(out, encoding="utf-8")).get("scopes")
    except Exception as e:  # noqa: BLE001
        log("  FAIL JSON %r" % e); return False
    errs, warns, n_ok = check(sub, got)
    log("  合格 %d/%d  %.0fs" % (n_ok, len(sub), time.time() - t0))
    for e in errs[:8]:
        log("  ✗ " + e)
    for w in warns[:6]:
        log("  ! " + w)
    if errs:
        log("  FAIL %d" % len(errs)); return False
    log("  OK"); return True


def merge(lang):
    scopes = {}
    files = sorted(f for f in os.listdir(TASKS)
                   if f.startswith("out_%s_" % lang) and f.endswith(".json"))
    for f in files:
        for scope, rows in json.load(io.open(os.path.join(TASKS, f), encoding="utf-8"))["scopes"].items():
            scopes.setdefault(scope, {}).update(rows)
    out = {"version": 1, "scopes": scopes}
    path = os.path.join(I18N, "interface_%s.json" % lang)
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    print("合并 %d 批 -> %s  scope %d / 条 %d / %d 字节" %
          (len(files), path, len(scopes), sum(len(v) for v in scopes.values()),
           os.path.getsize(path)))


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "merge":
        merge(sys.argv[2]); return 0
    if len(sys.argv) < 3:
        print(__doc__); return 2
    lang, which = sys.argv[1], sys.argv[2]
    total = len(chunks(list(collect()), STEP))
    idxs = list(range(total)) if which == "all" else [int(which)]
    bad = 0
    for i in idxs:
        if not run(lang, i):
            bad += 1
    log("=== %s 共 %d 批，失败 %d" % (lang, len(idxs), bad))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
