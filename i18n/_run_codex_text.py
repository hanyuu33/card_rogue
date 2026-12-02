# -*- coding: utf-8 -*-
"""R956 委托 codex（gpt-6.2-astra / reasoning=low）按术语表翻译正文。

用法：
    python i18n/_run_codex_text.py cards ru 0        # 第 0 批
    python i18n/_run_codex_text.py cards ru all      # 全部批次
    python i18n/_run_codex_text.py merge cards ru    # 合批 -> i18n/cards_ru.json

支持域：cards（卡名 + 正文）。其余域后续按同一骨架扩。

硬校验（不过就重跑）：
  * 键集合 / 字段集合与中文底本一致；
  * 译文里不许有中日韩字符；
  * %d %s %% 的出现次数与顺序一致；
  * ** 加粗标记成对且数量一致；换行 \n 数量一致；
  * 原文为空串的必须仍为空串。
软校验（只报不拦）：术语表命中率。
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
TASKS = os.path.join(I18N, "_text_tasks")
CODEX = os.path.expanduser(
    r"~\.local\codex-cli\node_modules\@openai\codex-win32-x64\vendor"
    r"\x86_64-pc-windows-msvc\bin\codex.exe")
MODEL = "gpt-6.2-astra"
EFFORT = "low"
BATCH_SIZE = {"cards": 90}

CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]")
# 排除「前面是数字」的百分号：`100% de chance` 里的 % 是字面百分号，
# 不是 `% d` 格式符。空格从 flags 里拿掉同理（本项目不用 space flag）。
FMT = re.compile(r"(?<!\d)%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[diouxXeEfFgGcrs%]")

LANG_NAME = {"ru": "俄语（Русский）", "pt": "巴西葡语（português do Brasil）"}


def log(msg):
    print("[%s] %s" % (time.strftime("%H:%M:%S"), msg), flush=True)


# ---------------------------------------------------------------- 任务包
def collect_cards():
    d = json.load(io.open(os.path.join(I18N, "zh_canonical.json"), encoding="utf-8"))
    return d["cards"]


DOMAINS = {
    "cards": {
        "collect": collect_cards,
        "unit": "卡牌",
        "fields": ("name", "effect_text"),
        "hint": "name 是卡名（短、要像卡名，不要写成句子）；effect_text 是卡面效果正文，"
                "可能含 %d / %s 格式符、**加粗** 标记与换行 \\n。",
    },
}


def batches(domain):
    src = DOMAINS[domain]["collect"]()
    keys = list(src.keys())
    step = BATCH_SIZE.get(domain, 100)
    return [keys[i:i + step] for i in range(0, len(keys), step)]


def write_task(domain, idx, lang):
    src = DOMAINS[domain]["collect"]()
    keys = batches(domain)[idx]
    part = {k: src[k] for k in keys}
    os.makedirs(TASKS, exist_ok=True)
    path = os.path.join(TASKS, "task_%s_%s_%02d.json" % (domain, lang, idx))
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(part, ensure_ascii=False, indent=1) + "\n")
    return path, part


def build_prompt(domain, lang, task_rel, out_rel, n):
    meta = DOMAINS[domain]
    fields = " / ".join(meta["fields"])
    return """你是资深游戏本地化译者，正在本地化一款中文卡牌 Roguelike（Steam 发行）。
目标语言：{lang}。

## 必读（先读，再动笔）
1. `i18n/glossary_{code}.json` —— 本项目**已定稿**的术语表，含 638 条官方译名与 `rules` 段。
   - 术语表里出现过的中文词，译文**必须**使用表中给出的译名，不许换同义词、不许自创。
   - `rules` 段里的每一条都是硬性规定（哪两个概念必须区分、哪些写法禁止使用）。
2. `{task}` —— 本次待译内容，中文为唯一底本。共 **{n}** 条。

## 本次翻译对象
{fields}。{hint}

## 硬性约束
1. 键（如 `1011`）原样复制，一条不许少、不许增、顺序不变。
2. 每条只输出 `{fields}` 这几个字段，值必须是字符串。
3. `%d` `%s` `%%` 这类格式符**原样保留**，数量与顺序不得改变，不得翻译或删除。
4. `**加粗**` 标记成对保留；换行 `\\n` 保留原有数量。
5. 阿拉伯数字保持数字，`X` / `2X` 等变量写法原样。
6. 原文是空字符串的字段，输出仍为空字符串。
7. 译文里不许出现任何中日韩字符。
8. 卡面正文要像规则文本：短句、祈使或名词短语、不用口语、不用「you」的直译堆砌。
9. 只写下面指定的输出文件，不要改动仓库里任何其他文件。

## 输出
写严格 JSON（UTF-8、无 BOM、无注释、无代码块围栏）到 `{out}`：

{{ "cards": {{ "<键>": {{ {field_example} }} }} }}

写完终端只回一行：DONE <条数>
""".format(lang=LANG_NAME[lang], code=lang, task=task_rel, n=n,
           fields=fields, hint=meta["hint"], out=out_rel,
           field_example=", ".join('"%s": "..."' % f for f in meta["fields"]))


# ---------------------------------------------------------------- 校验
def check(lang, src_part, got_cards):
    errs, warns = [], []
    fields = DOMAINS["cards"]["fields"]
    miss = [k for k in src_part if k not in got_cards]
    extra = [k for k in got_cards if k not in src_part]
    if miss:
        errs.append("缺 %d 条：%s" % (len(miss), miss[:6]))
    if extra:
        errs.append("多 %d 条：%s" % (len(extra), extra[:6]))
    n_ok = 0
    for k, row in src_part.items():
        g = got_cards.get(k)
        if not isinstance(g, dict):
            errs.append("%s 不是对象" % k); continue
        bad = False
        for f in fields:
            zh = row.get(f, "") or ""
            tr = g.get(f, None)
            if not isinstance(tr, str):
                errs.append("%s.%s 类型错" % (k, f)); bad = True; continue
            if CJK.search(tr):
                errs.append("%s.%s 含中日文：%s" % (k, f, tr)); bad = True; continue
            if zh.strip() == "":
                if tr.strip() != "":
                    warns.append("%s.%s 原文为空但译了：%s" % (k, f, tr[:30]))
                continue
            if not tr.strip():
                errs.append("%s.%s 空译" % (k, f)); bad = True; continue
            a, b = FMT.findall(zh), FMT.findall(tr)
            if a != b:
                errs.append("%s.%s 格式符不符 %s -> %s" % (k, f, a, b)); bad = True
            if zh.count("**") != tr.count("**"):
                errs.append("%s.%s 加粗标记数 %d/%d" % (k, f, zh.count("**"),
                                                       tr.count("**"))); bad = True
            if zh.count("\n") != tr.count("\n"):
                warns.append("%s.%s 换行数 %d/%d" % (k, f, zh.count("\n"),
                                                     tr.count("\n")))
            if len(tr) > max(24, len(zh) * 4.5):
                warns.append("%s.%s 疑似超长 %d 字（原文 %d）" % (k, f, len(tr), len(zh)))
        if not bad:
            n_ok += 1
    return errs, warns, n_ok


def term_hit(lang, src_part, got_cards):
    gl = json.load(io.open(os.path.join(I18N, "glossary_%s.json" % lang), encoding="utf-8"))
    terms = sorted(gl["terms"].items(), key=lambda kv: -len(kv[0]))
    hit = miss = 0
    samples = []
    for k, row in src_part.items():
        g = got_cards.get(k, {})
        for f in DOMAINS["cards"]["fields"]:
            zh = row.get(f, "") or ""
            tr = g.get(f, "") if isinstance(g.get(f), str) else ""
            for zh_t, tr_t in terms:
                if len(zh_t) < 2 or zh_t not in zh:
                    continue
                if tr_t.lower()[:6] in tr.lower():
                    hit += 1
                else:
                    miss += 1
                    if len(samples) < 6:
                        samples.append("%s: %s 应含「%s」-> %s" % (k, zh_t, tr_t, tr[:40]))
    return hit, miss, samples


# ---------------------------------------------------------------- 主流程
def run(domain, lang, idx):
    task_path, src_part = write_task(domain, idx, lang)
    out_path = os.path.join(TASKS, "out_%s_%s_%02d.json" % (domain, lang, idx))
    log("%s/%s #%02d  %d 条" % (domain, lang, idx, len(src_part)))
    if os.path.exists(out_path):
        try:
            got = json.load(io.open(out_path, encoding="utf-8")).get("cards", {})
            errs, _, _ = check(lang, src_part, got)
            if not errs:
                log("  SKIP 已有且校验通过"); return True
        except Exception:  # noqa: BLE001
            pass
        log("  重跑（旧文件不过校验）")
        os.remove(out_path)

    prompt = build_prompt(domain, lang,
                          os.path.relpath(task_path, ROOT).replace("\\", "/"),
                          os.path.relpath(out_path, ROOT).replace("\\", "/"),
                          len(src_part))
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
        got = json.load(io.open(out_path, encoding="utf-8")).get("cards", {})
    except Exception as e:  # noqa: BLE001
        log("  FAIL JSON 解析：%r" % e); return False
    errs, warns, n_ok = check(lang, src_part, got)
    hit, miss, samples = term_hit(lang, src_part, got)
    log("  合格 %d/%d  术语命中 %d / 未命中 %d  %.0fs" %
        (n_ok, len(src_part), hit, miss, time.time() - t0))
    for e in errs[:10]:
        log("  ✗ " + e)
    for w in warns[:8]:
        log("  ! " + w)
    for s in samples:
        log("  · " + s)
    if errs:
        log("  FAIL %d 处" % len(errs)); return False
    log("  OK"); return True


def merge(domain, lang):
    files = sorted(f for f in os.listdir(TASKS)
                   if f.startswith("out_%s_%s_" % (domain, lang)) and f.endswith(".json"))
    cards = {}
    for f in files:
        cards.update(json.load(io.open(os.path.join(TASKS, f), encoding="utf-8"))["cards"])
    out = {
        "version": 1,
        "lang": lang,
        "source": "i18n/zh_canonical.json",
        "count": len(cards),
        "cards": cards,
    }
    path = os.path.join(I18N, "%s_%s.json" % (domain, lang))
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    print("合并 %d 批 -> %s  %d 条  %d 字节" %
          (len(files), path, len(cards), os.path.getsize(path)))


def main():
    if len(sys.argv) >= 4 and sys.argv[1] == "merge":
        merge(sys.argv[2], sys.argv[3]); return 0
    if len(sys.argv) < 4:
        print(__doc__); return 2
    domain, lang, which = sys.argv[1], sys.argv[2], sys.argv[3]
    if domain not in DOMAINS or lang not in LANG_NAME:
        print("参数错误"); return 2
    n = len(batches(domain))
    idxs = list(range(n)) if which == "all" else [int(which)]
    bad = 0
    for i in idxs:
        if not run(domain, lang, i):
            bad += 1
    log("=== 完成 %d 批，失败 %d" % (len(idxs), bad))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
