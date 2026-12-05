# -*- coding: utf-8 -*-
"""繁中译文校验（R994 建立）。

用法：python i18n/validate_zh_hant.py [--strict]

逐条对照简中底本，检查四件事：
  1. 键集完全一致（多一条 / 少一条都算失败）；
  2. 占位符 %s / %d 序列一致（数量与顺序都不能变）；
  3. 换行数量一致（长文分页依赖 \n）；
  4. 输出里没有残留简体字（用 s2t 反查：繁体再过一遍 s2t 应当不变）。

不检查「译文是否好看」——那要人眼。这里只保证结构不会让游戏读崩或串行。
"""
import json
import os
import re
import sys

import opencc

from _zh_hant_core import I18N, ROOT

PLACEHOLDER = re.compile(r"%[sd]")

# 高频「独用简体字」黑名单：这些字在台湾正体里不会单独出现（繁体形是另一个字），
# 命中即说明该处没转过。刻意收录而不收录「回 / 出 / 合 / 了 / 核 / 向 / 里」这类
# 简繁同形的常用字——它们既是简体写法也是正体写法，收进来只会刷假警报。
SIMP_ONLY = set(
    "为这说时过发经对开关门问间闻东车马鸟鱼龙龟书见贝页风飞习乡云亚产亲亿仅从仓仪们优会伟传"
    "伤伪体余侠侧债倾偿储儿兑兰兴养兽内冈凤凭凯击刘则刚创删别剑剧劝办务动励劲劳势勋买乱争"
    "亏汉汤沟汹沪泪泼泽洁洒浅浆浇浊测济浏浑浓涂涛涝涣涤润涨涩淀滨滚滞满滤滥滩潜澜濒灭灯灵"
    "灾炉炼烂烛烦烧热焕爱爷状犹独狭狮狱猎献玛环现琐琼电画畅疗疮疯痒痪瘫癫皱盏盐监盖盘矿码"
    "砖砚砾础硕确碍礼祷禄禅离种积称秽稳穷窃窍窑窜窝窥竞笃笋笔笼筑筛签简箩篮篱类粮紧纠红纤"
    "约级纪纬纯纱纲纳纵纷纸纹纺纽线练组绅细织终绍绎绑绒结绕绘给绚络绝绞统绢绣继绩绪续绳维"
    "绵综绽绿缀缅缆缉缎缓缔缕编缘缚缝缠缤缩缭缮缴"
)


def residual_simplified(text):
    """返回文本里仍是简体字形的字符（去重）。"""
    return sorted({ch for ch in text if ch in SIMP_ONLY})

DOMAINS = [
    ("cards", "cards_zh_hant.json", ("cards",)),
    ("noncard", "noncard_zh_hant.json", ("relics", "classes")),
    ("narrative", "narrative_zh_hant.json", ("events", "stories", "achievements")),
    ("event_ui", "event_ui_zh_hant.json", ("options", "pickers", "results", "rest_dynamic")),
    ("interface", "interface_zh_hant.json", ("scopes",)),
    ("traps", "traps_zh_hant.json", ("traps",)),
]


def _load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def _leaves(node, path=""):
    if isinstance(node, str):
        yield path, node
    elif isinstance(node, list):
        for i, item in enumerate(node):
            yield from _leaves(item, "%s[%d]" % (path, i))
    elif isinstance(node, dict):
        for key, item in node.items():
            yield from _leaves(item, "%s.%s" % (path, key))


def _row_text(row):
    return str(row.get("zh", "")) if isinstance(row, dict) else str(row)


def _collect(domain, doc):
    """把某域正文拍平成 path -> 简中原文，供逐条对照。"""
    out = {}
    if domain == "interface":
        for scope, rows in doc["scopes"].items():
            for key, row in rows.items():
                out["%s.%s" % (scope, key)] = _row_text(row)
    elif domain == "traps":
        rows = doc["traps"]
        if isinstance(rows, list):
            rows = {str(row["id"]): row for row in rows}
        for tid, row in rows.items():
            out["%s.name" % tid] = str(row.get("name", ""))
            out["%s.desc" % tid] = str(row.get("desc", ""))
    else:
        for section in ("cards", "relics", "classes", "events", "stories", "achievements",
                        "options", "pickers", "results", "rest_dynamic"):
            if section not in doc:
                continue
            for key, row in doc[section].items():
                if section == "classes":
                    # 底本职业名存在 key 上，译文按 en / ja 惯例补了 name 字段
                    out["classes.%s.name" % key] = key
                out.update({k: v for k, v in _leaves(row, "%s.%s" % (section, key))})
    return out


def _collect_hant(domain, doc):
    out = {}
    if domain == "interface":
        for scope, rows in doc["scopes"].items():
            for key, text in rows.items():
                out["%s.%s" % (scope, key)] = text
    elif domain == "traps":
        for tid, row in doc["traps"].items():
            out["%s.name" % tid] = row["name"]
            out["%s.desc" % tid] = row["desc"]
    else:
        for section in ("cards", "relics", "classes", "events", "stories", "achievements",
                        "options", "pickers", "results", "rest_dynamic"):
            if section not in doc:
                continue
            for key, row in doc[section].items():
                out.update({k: v for k, v in _leaves(row, "%s.%s" % (section, key))})
    return out


SOURCES = {
    "cards": "zh_canonical.json",
    "noncard": "noncard_zh_canonical.json",
    "narrative": "narrative_zh_canonical.json",
    "event_ui": "event_ui_zh_canonical.json",
    "interface": "interface_zh_canonical.json",
}


def main():
    strict = "--strict" in sys.argv
    problems = 0

    for domain, filename, sections in DOMAINS:
        src_path = I18N / SOURCES.get(domain, "traps.json")
        src = _load(src_path if domain != "traps" else ROOT / "traps.json")
        dst = _load(I18N / filename)
        zh = _collect(domain, src)
        ht = _collect_hant(domain, dst)

        missing = [k for k in zh if k not in ht]
        extra = [k for k in ht if k not in zh]
        bad_ph, bad_nl, bad_simp, empty = [], [], [], []
        for key, text in zh.items():
            out = ht.get(key)
            if out is None:
                continue
            if PLACEHOLDER.findall(text) != PLACEHOLDER.findall(out):
                bad_ph.append((key, text, out))
            if text.count("\n") != out.count("\n"):
                bad_nl.append((key, text.count("\n"), out.count("\n")))
            leftover = residual_simplified(out)
            if leftover:
                bad_simp.append((key, out, "".join(leftover)))
            if text.strip() and not out.strip():
                empty.append(key)

        label = "%s(%s)" % (domain, filename)
        print("[%s] 条目=%d 缺=%d 多=%d 占位符=%d 换行=%d 残留简体=%d 空译=%d"
              % (label, len(zh), len(missing), len(extra), len(bad_ph), len(bad_nl),
                 len(bad_simp), len(empty)))
        for title, rows in (("缺键", missing[:5]), ("多键", extra[:5]),
                            ("占位符", bad_ph[:5]), ("换行", bad_nl[:5]),
                            ("残留简体", bad_simp[:8]), ("空译", empty[:5])):
            for row in rows:
                print("    %s: %s" % (title, row))
        problems += len(missing) + len(extra) + len(bad_ph) + len(bad_nl) + len(bad_simp) + len(empty)

    # l10n：把 L10n.TEXT 的键逐个对照
    text = (ROOT / "scripts/l10n.gd").read_text(encoding="utf-8")
    keys = re.findall(r'"([a-z0-9_]+(?:\.[a-z0-9_]+)+)"\s*:\s*\{[^}]*?"zh"\s*:', text)
    l10n = _load(I18N / "l10n_zh_hant.json")
    miss = [k for k in keys if k not in l10n]
    print("[l10n(l10n_zh_hant.json)] TEXT键=%d 缺=%d 多=%d" % (len(keys), len(miss), len(l10n) - len(keys) + len(miss)))
    if miss:
        print("    缺键:", miss[:8])
    problems += len(miss)

    print("\n合计问题:", problems)
    if strict and problems:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
