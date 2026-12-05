# -*- coding: utf-8 -*-
"""繁中术语表（R994 建立）。

用法：python i18n/build_glossary_zh_hant.py

来源：`i18n/glossary.json`（简中权威术语唯一表）。本脚本只读不写它，
把每个 section 的**中文源词**转成台湾正体，落 `i18n/glossary_zh_hant.json`。
转换规则见 `i18n/_zh_hant_core.py`；本文件只负责收集与记录定案。

为什么术语表要先建：正文里大量短词（格挡 / 抽牌库 / 嘲讽）不是完整句子，
机器翻译与人工翻译都会各写各的。术语表先钉死，正文转换时同一批词被强制
替换（core 的保护表），运行时 `GameI18n._collect_glossary` 也读这张表补齐短词。
"""
import json
from datetime import date

from _zh_hant_core import I18N, ROOT, to_hant

SRC = I18N / "glossary.json"
DST = I18N / "glossary_zh_hant.json"
SKIP = {"brand"}          # brand 是 {'zh','en','ja'} 三语品牌名，不是术语

RULES = [
    "繁中以台湾正体为准（OpenCC s2twp 字形 + 词汇），不复用简中写法。",
    "「字段」译「關鍵字」：本作指卡牌关键词（Keyword，AFFIX_DEFS），不是数据库欄位。",
    "「远程」译「遠距離」：指 attack_range 射程，不是软件远程／遠端。",
    "「循环」译「循環」，不用「迴圈」（迴圈是程式語境）。",
    "「激光」译「雷射」，「激光炮」译「雷射砲」，不取港式「鐳射」。",
    "「概率」与「机率」统一写作「機率」。",
    "「麻痹」作「麻痺」，「自愈」作「自癒」。",
    "「全屏」作「全螢幕」，「自定义」作「自訂」。",
    "「道具」是 relic 系统、「信物」是 Key Relic，二者分开记账，繁中不得混同。",
    "「接通」「消失」「改造」「素體」「合體」「組合」为机制专名，繁中沿用同一词形，不另造译名。",
    "全部译文必须与简中逐条同键、同占位符（%s / %d）、同换行；术语表不参与长句改写。",
]


def main():
    src = json.loads(SRC.read_text(encoding="utf-8"))
    terms, sections = {}, {}
    for section, rows in src.items():
        if section in SKIP or not isinstance(rows, dict):
            continue
        out = {}
        for zh in rows:
            hant = to_hant(zh)
            out[zh] = hant
            terms.setdefault(zh, hant)
        sections[section] = out

    payload = {
        "version": 1,
        "locale": "zh-Hant",
        "base": "i18n/glossary.json",
        "source_lang": "zh-CN",
        "updated": date.today().isoformat(),
        "count": len(terms),
        "rules": RULES,
        "terms": dict(sorted(terms.items())),
        "sections": sections,
    }
    # newline="\n"：i18n/ 下所有 JSON 都是 LF，不跟着 Windows 默认走 CRLF
    with open(DST, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(json.dumps(payload, ensure_ascii=False, indent=2) + "\n")
    print("wrote %s  terms=%d  sections=%d" % (DST.relative_to(ROOT), len(terms), len(sections)))
    changed = {k: v for k, v in terms.items() if k != v}
    print("form changed:", len(changed))
    for k, v in list(changed.items())[:15]:
        print("  %s -> %s" % (k, v))


if __name__ == "__main__":
    main()
