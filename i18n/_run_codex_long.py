# -*- coding: utf-8 -*-
"""R956 长文三域（noncard / narrative / event_ui）委托 codex 翻译。

与 `_run_codex_text.py`（cards）同一骨架，差别只有「按叶子路径展平」：
条目内部是嵌套 dict / 字符串数组，逐条翻译容易漏字段，展平成
`relics/6001/desc` 这样的路径后，一条路径一个字符串，回填时按原模板复原。

用法：
    python i18n/_run_codex_long.py noncard ru all
    python i18n/_run_codex_long.py noncard ru 0
    python i18n/_run_codex_long.py merge noncard ru

硬校验：路径集合一致 / 无中日韩字符 / 格式符与顺序 / ** 对数 / 换行数 / 空串保持空。
分片按「中文字符预算」切，不按条数 —— 叙事里一个事件能顶十张卡。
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
TASKS = os.path.join(I18N, "_long_tasks")
CODEX = os.path.expanduser(
    r"~\.local\codex-cli\node_modules\@openai\codex-win32-x64\vendor"
    r"\x86_64-pc-windows-msvc\bin\codex.exe")
MODEL = "gpt-6.2-astra"
EFFORT = "low"
CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]")
# 排除「前面是数字」的百分号：`100% de chance` 里的 % 是字面百分号，
# 不是 `% d` 格式符。空格从 flags 里拿掉同理（本项目不用 space flag）。
FMT = re.compile(r"(?<!\d)%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[diouxXeEfFgGcrs%]")
LANG_NAME = {"ru": "俄语（Русский）", "pt": "巴西葡语（português do Brasil）"}

DOMAINS = {
    "noncard": {
        "file": "noncard_zh_canonical.json",
        "sections": ("relics", "classes"),
        "budget": 5000,
        "hint": "`relics` 是道具（name 名称 / desc 获得时与效果说明）；"
                "`classes` 是玩家职业（subtitle 短标语 / desc 两段玩法说明，含换行）。",
    },
    "narrative": {
        "file": "narrative_zh_canonical.json",
        "sections": ("events", "stories", "achievements"),
        "budget": 5000,
        "hint": "`events` 是随机事件（name 标题 / texts 是若干正文，键名如 WHISPER_DESC，"
                "多段之间用换行）；`stories` 是剧情（chapter 章节名 / title 标题 / text 是台词数组，"
                "**逐句一一对应，不许合并或拆分**）；`achievements` 是成就（name 成就名 / hint 达成条件）。",
    },
    "event_ui": {
        "file": "event_ui_zh_canonical.json",
        "sections": ("options", "results", "pickers", "rest_dynamic"),
        "budget": 4000,
        "hint": "`options` 是事件选项按钮文字（一格一条，硬限 14 个字符以内）；"
                "`results` 是选项结果说明；`pickers` 是运送选货页；`rest_dynamic` 是休息处的动态句。",
    },
}


def log(msg):
    print("[%s] %s" % (time.strftime("%H:%M:%S"), msg), flush=True)


# ---------------------------------------------------------------- 展平 / 回填
def flatten(obj, prefix="", out=None):
    if out is None:
        out = {}
    if isinstance(obj, dict):
        for k, v in obj.items():
            flatten(v, "%s/%s" % (prefix, k) if prefix else str(k), out)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            flatten(v, "%s/%d" % (prefix, i), out)
    elif isinstance(obj, str):
        out[prefix] = obj
    else:
        raise TypeError("意外类型 %r @ %s" % (type(obj), prefix))
    return out


def unflatten(template, lines, prefix=""):
    """按模板复原结构，叶子取自 lines。

    ⚠️ 必须带着 prefix 递归：漏了前缀就变成「拿正文内容当键」去查，全表回填成 None。
    """
    if isinstance(template, dict):
        return {k: unflatten(v, lines, "%s/%s" % (prefix, k) if prefix else str(k))
                for k, v in template.items()}
    if isinstance(template, list):
        return [unflatten(v, lines, "%s/%d" % (prefix, i)) for i, v in enumerate(template)]
    return lines.get(prefix, template)


def load_src(domain):
    d = json.load(io.open(os.path.join(I18N, DOMAINS[domain]["file"]), encoding="utf-8"))
    body = {s: d[s] for s in DOMAINS[domain]["sections"]}
    return d, body, flatten(body)


# ---------------------------------------------------------------- 分片
def slices(domain):
    d, body, flat = load_src(domain)
    keys = list(flat.keys())
    budget = DOMAINS[domain]["budget"]
    out, cur, used = [], [], 0
    for k in keys:
        n = len(flat[k])
        if cur and used + n > budget:
            out.append(cur); cur, used = [], 0
        cur.append(k); used += n
    if cur:
        out.append(cur)
    return out, flat, body, d


def write_task(domain, idx, lang):
    sl, flat, body, d = slices(domain)
    keys = sl[idx]
    part = {k: flat[k] for k in keys}
    os.makedirs(TASKS, exist_ok=True)
    path = os.path.join(TASKS, "task_%s_%s_%02d.json" % (domain, lang, idx))
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(part, ensure_ascii=False, indent=1) + "\n")
    return path, part


# ---------------------------------------------------------------- prompt
def build_prompt(domain, lang, task_rel, out_rel, n):
    meta = DOMAINS[domain]
    return """你是资深游戏本地化译者，正在本地化一款中文卡牌 Roguelike（Steam 发行）。
目标语言：{lang}。

## 必读（先读，再动笔）
1. `i18n/glossary_{code}.json` —— 本项目**已定稿**的术语表，含 638 条官方译名与 `rules` 段。
   - 表中出现过的中文词，译文**必须**用表中译名，不许换同义词、不许自创。
   - `rules` 段每条都是硬性规定（哪两个概念必须区分、哪些写法禁用）。
2. `{task}` —— 待译内容，共 **{n}** 条。**键是位置路径**（如 `relics/6001/desc`、
   `stories/episode1/text/2`），不是可译文本，**原样照抄**。

## 本次翻译对象
{hint}

## 硬性约束
1. 键原样复制：一条不许少、不许增、不许改名、顺序不变。
2. 值必须是字符串。`%d` `%s` `%%` 原样保留，数量与顺序不变。
3. `**加粗**` 成对保留；`\\n` 换行数量与原文一致。
4. 阿拉伯数字保持数字；`X` / `2X` 等变量写法原样。
5. 原文为空串，输出仍为空串。
6. 译文里不许出现任何中日韩字符（引号请用目标语言的规范引号）。
7. 语域：规则与说明用书面语；剧情台词保留人物口吻与情绪，不要译成说明书。
   选项按钮要短，**14 个字符以内**。
8. 只写下面指定的输出文件，不要改动仓库里任何其他文件。

## 输出
写严格 JSON（UTF-8、无 BOM、无注释、无代码块围栏）到 `{out}`：

{{ "lines": {{ "<键>": "<译文>" }} }}

写完终端只回一行：DONE <条数>
""".format(lang=LANG_NAME[lang], code=lang, task=task_rel, n=n,
           hint=meta["hint"], out=out_rel)


# ---------------------------------------------------------------- 校验
def check(part, got):
    errs, warns, ok = [], [], 0
    miss = [k for k in part if k not in got]
    extra = [k for k in got if k not in part]
    if miss:
        errs.append("缺 %d 条：%s" % (len(miss), miss[:6]))
    if extra:
        errs.append("多 %d 条：%s" % (len(extra), extra[:6]))
    for k, zh in part.items():
        tr = got.get(k)
        if not isinstance(tr, str):
            errs.append("%s 不是字符串" % k); continue
        bad = False
        if CJK.search(tr):
            errs.append("%s 含中日文：%s" % (k, tr[:30])); bad = True
        if zh.strip() == "":
            if tr.strip() != "":
                warns.append("%s 原文空但译了" % k)
            if not bad:
                ok += 1
            continue
        if not tr.strip():
            errs.append("%s 空译" % k); bad = True
        if FMT.findall(zh) != FMT.findall(tr):
            errs.append("%s 格式符不符 %s -> %s" % (k, FMT.findall(zh), FMT.findall(tr))); bad = True
        if zh.count("**") != tr.count("**"):
            errs.append("%s 加粗对数 %d/%d" % (k, zh.count("**") // 2, tr.count("**") // 2)); bad = True
        if zh.count("\n") != tr.count("\n"):
            warns.append("%s 换行 %d/%d" % (k, zh.count("\n"), tr.count("\n")))
        if len(tr) > max(30, len(zh) * 4.0):
            warns.append("%s 疑似超长 %d（原 %d）" % (k, len(tr), len(zh)))
        if not bad:
            ok += 1
    return errs, warns, ok


def term_hit(lang, part, got):
    gl = json.load(io.open(os.path.join(I18N, "glossary_%s.json" % lang), encoding="utf-8"))
    terms = sorted(gl["terms"].items(), key=lambda kv: -len(kv[0]))
    hit = miss = 0
    for k, zh in part.items():
        tr = got.get(k, "") if isinstance(got.get(k), str) else ""
        for z, t in terms:
            if len(z) < 2 or z not in zh:
                continue
            if t.lower()[:6] in tr.lower():
                hit += 1
            else:
                miss += 1
    return hit, miss


# ---------------------------------------------------------------- 主流程
def run(domain, lang, idx):
    task_path, part = write_task(domain, idx, lang)
    out_path = os.path.join(TASKS, "out_%s_%s_%02d.json" % (domain, lang, idx))
    log("%s/%s #%02d  %d 条 / %d 字" %
        (domain, lang, idx, len(part), sum(len(v) for v in part.values())))
    if os.path.exists(out_path):
        try:
            got = json.load(io.open(out_path, encoding="utf-8")).get("lines", {})
            errs, _, _ = check(part, got)
            if not errs:
                log("  SKIP 已有且校验通过"); return True
        except Exception:  # noqa: BLE001
            pass
        log("  重跑（旧文件不过校验）")
        os.remove(out_path)

    prompt = build_prompt(domain, lang,
                          os.path.relpath(task_path, ROOT).replace("\\", "/"),
                          os.path.relpath(out_path, ROOT).replace("\\", "/"),
                          len(part))
    pf = os.path.join(TASKS, "_prompt_%s_%s_%02d.txt" % (domain, lang, idx))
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

    if not os.path.exists(out_path):
        log("  FAIL 没写出文件"); return False
    try:
        got = json.load(io.open(out_path, encoding="utf-8")).get("lines", {})
    except Exception as e:  # noqa: BLE001
        log("  FAIL JSON 解析：%r" % e); return False
    errs, warns, ok = check(part, got)
    hit, miss = term_hit(lang, part, got)
    log("  合格 %d/%d  术语命中 %d / 未命中 %d  %.0fs" % (ok, len(part), hit, miss, time.time() - t0))
    for e in errs[:10]:
        log("  ✗ " + e)
    for w in warns[:8]:
        log("  ! " + w)
    if errs:
        log("  FAIL %d 处" % len(errs)); return False
    log("  OK"); return True


def merge(domain, lang):
    d, body, flat = load_src(domain)
    files = sorted(f for f in os.listdir(TASKS)
                   if f.startswith("out_%s_%s_" % (domain, lang)) and f.endswith(".json"))
    lines = {}
    for f in files:
        lines.update(json.load(io.open(os.path.join(TASKS, f), encoding="utf-8"))["lines"])
    miss = [k for k in flat if k not in lines]
    assert not miss, "缺 %d 条，例如 %s" % (len(miss), miss[:5])
    out = {"version": d.get("version", 1),
           "updated": time.strftime("%Y-%m-%d"),
           "source": "i18n/" + DOMAINS[domain]["file"]}
    for s in DOMAINS[domain]["sections"]:
        out[s] = unflatten(body[s], lines, s)
    path = os.path.join(I18N, "%s_%s.json" % (domain, lang))
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    print("合并 %d 批 -> %s  %d 条 / %d 字 / %d 字节" %
          (len(files), path, len(lines), sum(len(v) for v in lines.values()),
           os.path.getsize(path)))


def main():
    if len(sys.argv) >= 4 and sys.argv[1] == "merge":
        merge(sys.argv[2], sys.argv[3]); return 0
    if len(sys.argv) < 4:
        print(__doc__); return 2
    domain, lang, which = sys.argv[1], sys.argv[2], sys.argv[3]
    if domain not in DOMAINS or lang not in LANG_NAME:
        print("参数错误"); return 2
    n = len(slices(domain)[0])
    idxs = list(range(n)) if which == "all" else [int(which)]
    bad = 0
    for i in idxs:
        if not run(domain, lang, i):
            bad += 1
    log("=== 完成 %d 批，失败 %d" % (len(idxs), bad))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
