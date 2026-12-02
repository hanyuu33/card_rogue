# -*- coding: utf-8 -*-
"""R956 委托 codex（gpt-6.2-astra / reasoning=low）产出俄语、巴西葡语术语表。

用法：
    python i18n/_run_codex_terms.py ru a      # 俄语 · 机制+界面 450 条
    python i18n/_run_codex_terms.py ru b      # 俄语 · 专名 188 条
    python i18n/_run_codex_terms.py pt a
    python i18n/_run_codex_terms.py pt b
    python i18n/_run_codex_terms.py merge ru  # 合并 a+b -> i18n/glossary_ru.json

约定：
  * codex 只许写 i18n/_terms_tasks/out_<lang>_<batch>.json，不碰别的文件；
  * 键必须逐字复制中文原键，条数与输入一致，脚本事后逐条核对；
  * 值里不许出现中日韩字符（专名也不许，俄/葡一律用本语言字母）。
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
TASKS = os.path.join(I18N, "_terms_tasks")
CODEX = os.path.expanduser(
    r"~\.local\codex-cli\node_modules\@openai\codex-win32-x64\vendor"
    r"\x86_64-pc-windows-msvc\bin\codex.exe")
MODEL = "gpt-6.2-astra"
EFFORT = "low"

CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff\uff65-\uff9f]")

LANG_META = {
    "ru": {
        "name": "Russian",
        "native": "русский",
        "rules": """\
- 目标语言：俄语（Русский）。读者是俄语区 PC 玩家。
- 每个词给**主格单数 / 不定式**原形（名词给主格单数阳性或该词固有性数，动词给不定式，
  形容词给阳性单数主格）。句子中允许按格变化，但词根必须与本表一致，不得换同义词。
- 术语优先对齐俄语区已流通的卡牌/肉鸽官方译法（Hearthstone、Slay the Spire、MTG 俄语版）。
  例：嘲讽 → Провокация；护甲 → Броня；抽牌 → Взять карту。
- 界面词要短（按钮宽度有限），不要用长复合词；能用单个名词就不用「существительное +
  существительное в родительном」的长串。
- 自造机制词（中文原词本身就是本项目造的，如「接通」「构装体」「构状体」「沉睡」「量产型」
  「次元」）按**机制含义**意译，不要逐字直译；同一机制的词根全表统一。""",
    },
    "pt": {
        "name": "Brazilian Portuguese",
        "native": "português do Brasil",
        "rules": """\
- 目标语言：**巴西葡语（pt-BR）**，不是欧洲葡语。禁止使用 ecrã / telemóvel / gerir /
  equipa / autocarro 这类 pt-PT 用词；对应写 tela / celular / gerenciar / equipe / ônibus。
- 每个词给单数原形（名词给单数，动词给不定式）。
- 术语优先对齐巴西葡语的卡牌/肉鸽官方译法（Hearthstone BR、Legends of Runeterra BR、
  Slay the Spire BR）。例：嘲讽 → Provocar；护甲 → Armadura；抽牌 → Comprar carta。
- 界面词要短（按钮宽度有限）。
- 自造机制词（「接通」「构装体」「构状体」「沉睡」「量产型」「次元」）按**机制含义**意译，
  不要逐字直译；同一机制的词根全表统一。""",
    },
}

SCHEMA = """\
{
 "version": 1,
 "locale": "<LOCALE>",
 "batch": "<BATCH>",
 "sections": {
  "<段名，原样复制>": {
   "<中文键，原样复制>": "<译文>"
  }
 }
}"""


def log(msg):
    print("[%s] %s" % (time.strftime("%H:%M:%S"), msg), flush=True)


def build_prompt(lang, batch, task_path, out_path, n_items):
    meta = LANG_META[lang]
    return """你是资深游戏本地化译者。本次任务：为一款中文卡牌 Roguelike（类《Slay the Spire》，
Steam 发行）产出**术语表**的 {lang_name} 版本。

## 输入
`{task}` —— 严格 JSON，顶层是「段名」，每段是「中文词 → 参考译文」：
  - `en` / `ja` 是已定稿的英文、日文译名，**只作语义参考，不要照抄字母**；
  - `note` 是中文口径说明（区域定义、机制区别等），必须遵守；
  - 段名含义：mechanics = 机制关键词；traits = 单位特性；names = 词缀名；
    statuses = 状态；zones = 区域名；rooms = 房间类型；ui = 界面文案；
    relics/levels/events/stories/achievements = 专名（道具 / 关卡 / 事件 / 剧情 / 成就）。

本批共 **{n}** 条。

## 翻译规则
{rules}

## 硬性约束
1. **键必须逐字复制**中文原键（含标点、空格、`-1`、`+2` 这类写法），一个字都不许改。
2. 段名和段的顺序原样复制；**条数与输入完全一致，不许省略、合并不许新增**。
3. 每段输出一个扁平对象：中文键 → 译文字符串。不要嵌套 `{{"en": ...}}`。
4. 译文里**不许出现任何中日韩字符**。
5. 表示数值/符号的条目（如「费用 -1」「+2 攻击」）保持数字与符号原样，只翻词。
6. 只写文件，不要改动仓库里任何其他文件。

## 输出
把结果写成严格 JSON（UTF-8、无 BOM、无注释、无 markdown 代码块围栏）到：
`{out}`

结构：
{schema}

写完在终端只回一行：DONE <条数>。
""".format(lang_name=meta["name"], task=task_path, out=out_path, n=n_items,
           rules=meta["rules"], schema=SCHEMA.replace("<LOCALE>", lang)
           .replace("<BATCH>", batch))


def run_codex(prompt, logpath, timeout=1500):
    env = _codex_env.codex_env()
    with io.open(logpath, "w", encoding="utf-8", newline="\n") as lf:
        lf.write(prompt)
    proc = subprocess.run(
        [CODEX, "exec", "-m", MODEL, "-c", 'model_reasoning_effort="%s"' % EFFORT,
         "--json", "--skip-git-repo-check", "-s", "workspace-write", "-C", ROOT],
        input=prompt.encode("utf-8"), stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, env=env, timeout=timeout, cwd=ROOT,
        creationflags=0x08000000)
    text = proc.stdout.decode("utf-8", "replace")
    io.open(logpath + ".jsonl", "w", encoding="utf-8", newline="\n").write(text)
    return text


def verify(lang, batch, task_path, out_path):
    """逐段核对键集合与条数，返回 (ok, 报告行列表)。"""
    rep, ok = [], True
    src = json.load(io.open(task_path, encoding="utf-8"))
    if not os.path.exists(out_path):
        return False, ["  输出文件不存在：%s" % out_path]
    try:
        got = json.load(io.open(out_path, encoding="utf-8"))
    except Exception as e:  # noqa: BLE001
        return False, ["  JSON 解析失败：%r" % e]
    secs = got.get("sections")
    if not isinstance(secs, dict):
        return False, ["  缺少 sections 对象"]
    miss_sec = [s for s in src if s not in secs]
    extra_sec = [s for s in secs if s not in src]
    if miss_sec or extra_sec:
        ok = False
        rep.append("  段不符 缺=%s 多=%s" % (miss_sec, extra_sec))
    n_ok = n_bad = 0
    for sec, rows in src.items():
        g = secs.get(sec) or {}
        miss = [k for k in rows if k not in g]
        extra = [k for k in g if k not in rows]
        if miss or extra:
            ok = False
            rep.append("  [%s] 键不符 缺%d 多%d 例:%s" % (sec, len(miss), len(extra),
                                                       (miss or extra)[:3]))
        for k, v in g.items():
            if not isinstance(v, str) or not v.strip():
                ok = False
                n_bad += 1
                continue
            if CJK.search(v):
                ok = False
                rep.append("  [%s] 含中文/日文：%s -> %s" % (sec, k, v))
                continue
            n_ok += 1
    rep.insert(0, "  合格 %d 条 / 异常 %d 条" % (n_ok, n_bad))
    return ok, rep


def merge(lang):
    src_a = json.load(io.open(os.path.join(TASKS, "out_%s_a.json" % lang), encoding="utf-8"))
    src_b = json.load(io.open(os.path.join(TASKS, "out_%s_b.json" % lang), encoding="utf-8"))
    terms, sections = {}, {}
    for s in (src_a, src_b):
        for sec, rows in s["sections"].items():
            sections[sec] = rows
            for k, v in rows.items():
                if k in terms and terms[k] != v:
                    print("  ⚠ 同词不同译：%s (%s / %s)" % (k, terms[k], v))
                terms[k] = v
    out = {
        "version": 1,
        "locale": lang,
        "base": "i18n/glossary.json",
        "updated": time.strftime("%Y-%m-%d"),
        "count": len(terms),
        "terms": terms,
        "sections": sections,
    }
    path = os.path.join(I18N, "glossary_%s.json" % lang)
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    print("合并完成：%s  段 %d / 条 %d  %d 字节" %
          (path, len(sections), len(terms), os.path.getsize(path)))


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "merge":
        merge(sys.argv[2])
        return 0
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    lang, batch = sys.argv[1], sys.argv[2]
    if lang not in LANG_META or batch not in ("a", "b"):
        print("参数错误"); return 2
    task_name = "batch_%s.json" % batch
    task_path = os.path.join(TASKS, task_name)
    out_path = os.path.join(TASKS, "out_%s_%s.json" % (lang, batch))
    src = json.load(io.open(task_path, encoding="utf-8"))
    n_items = sum(len(v) for v in src.values())
    if os.path.exists(out_path):
        ok_exist, _ = verify(lang, batch, task_path, out_path)
        if ok_exist:
            log("SKIP %s/%s（已存在且校验通过）" % (lang, batch))
            return 0
        log("重跑 %s/%s（已有文件校验不过）" % (lang, batch))
        os.remove(out_path)

    prompt = build_prompt(lang, batch, os.path.relpath(task_path, ROOT).replace("\\", "/"),
                          os.path.relpath(out_path, ROOT).replace("\\", "/"), n_items)
    log("RUN %s/%s  %d 条  model=%s effort=%s" % (lang, batch, n_items, MODEL, EFFORT))
    t0 = time.time()
    try:
        text = run_codex(prompt, os.path.join(TASKS, "_prompt_%s_%s.txt" % (lang, batch)))
    except subprocess.TimeoutExpired:
        log("TIMEOUT  %s/%s 超过 %ds" % (lang, batch, 1500)); return 1
    tail = [ln for ln in text.strip().splitlines() if ln.strip()][-2:]
    for ln in tail:
        log("  codex: " + ln[:200])
    ok, rep = verify(lang, batch, task_path, out_path)
    for ln in rep:
        log(ln)
    log("%s %s/%s  %.0fs" % ("OK" if ok else "FAIL", lang, batch, time.time() - t0))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
