# -*- coding: utf-8 -*-
"""简体中文 → 繁体中文（台灣）转换核心（R994 建立）。

本模块只被 i18n/ 下的繁中构建与校验脚本引用，不参与游戏运行时。
游戏侧读的是 `i18n/*_zh_hant.json`（构建产物），与 en / ja / es / ru / pt 走同一条桥。

三层结构：
  1. `OVERRIDES`  —— 项目术语人工定案。整词精确命中即用，绕过 OpenCC。
                    既是术语表（glossary_zh_hant.json）的译文来源，也是正文转换的强制替换表。
  2. `LOCAL_FIX`  —— 转换期保护词，不写入术语表（「操作系统」这类要靠上下文判定的词）。
  3. `_TW`        —— OpenCC `s2twp`（台灣正體 + 詞彙替換），处理其余全部文本。

为什么不用 `s2tw`：`s2twp` 会把「软件→軟體」「界面→介面」「刷新→重新整理」这类
台湾实际用词一并做掉，省一张手写词表；代价是它有少量语境误判，全部收在下面两张表里纠正。
"""
import json
import re
from pathlib import Path

from opencc import OpenCC

ROOT = Path(__file__).resolve().parent.parent
I18N = ROOT / "i18n"
_TW = OpenCC("s2twp")

# ---- 项目术语定案（简 → 繁）----------------------------------------------
# 只收「OpenCC 会译错」或「项目语义与通用义不同」的词。其余 650 条术语走 s2twp。
OVERRIDES = {
    # 语义错位：项目里的「字段」是卡牌关键词 Keyword，不是数据库 column
    "字段": "關鍵字",
    # 语境错位：「远程」在本作指射程（attack_range），不是 remote / 遠端
    "远程": "遠距離",
    # 港式词形，台湾作「雷射」
    "激光": "雷射",
    "激光炮": "雷射砲",
    # 台湾标准字形
    "麻痹": "麻痺",
    "自愈": "自癒",
    # 台湾 UI 习惯
    "全屏": "全螢幕",
    "自定义": "自訂",
    # OpenCC 把游戏内「循环」误当程式术语「迴圈」
    "循环": "循環",
    # OpenCC 把「镜像」误转「映象」（台湾通用仍是鏡像）
    "镜像": "鏡像",
    # 统一「概率 / 机率」书写，全库只留「機率」
    "概率": "機率",
    # 「普通过关」会被 OpenCC 当成 through 拆成「普透過關」
    "通关": "通關",
    "过关": "通關",
    # 台湾不叫「芝士」，一律「起司」
    "芝士": "起司",
}

# ---- 转换期保护词（不进术语表）------------------------------------------
LOCAL_FIX = {
    # 必须排在「操作」之前：长词优先命中，避免「作業」被反向覆盖
    "操作系统": "作業系統",
    "操作": "操作",
}

# ---- 还原后的兜底修正（正则，作用于纯繁体结果）--------------------------
POST_FIX = [
    (r"普透過關", "普通通關"),
    (r"遠端(攻擊|射程|距離)", r"遠距離\1"),
    (r"(?<![作])作業系統", "作業系統"),
]

_protect_re = None
_protect_terms = set()
_HOLD = "\uE000%d\uE001"
_HELD = []


def _hold(text):
    """把已定案的译文放进私用区占位符：OpenCC 不认私用区字符，译文不会被二次改写。"""
    _HELD.append(text)
    return _HOLD % (len(_HELD) - 1)


def translate_locked(text):
    """已被保护词拆出来的片段（术语 / 专名）的单段转换：OVERRIDES 优先，其余交 OpenCC。"""
    saved = len(_HELD)
    pieces = []
    out = text
    for src in sorted(OVERRIDES, key=len, reverse=True):
        if src in out:
            out = out.replace(src, _hold(OVERRIDES[src]))
    out = _TW.convert(out)
    for i in range(saved, len(_HELD)):
        out = out.replace(_HOLD % i, _HELD[i])
    del _HELD[saved:]
    for pattern, repl in POST_FIX:
        out = re.sub(pattern, repl, out)
    return out


def _collect_protect_terms():
    """保护词 = 术语表全部源词 + 专名（卡名 / 道具名 / 陷阱 / 关卡 / 事件 / 成就 / 剧情 / 职业）。

    专名纳入保护是保证「正文里引用的卡名」与「卡表里的卡名」逐字一致 —— 两边走同一个
    OVERRIDES 定案，不会出现「聚能炮擊」与「聚能炮击」并存。
    """
    terms = {}
    for src, dst in LOCAL_FIX.items():
        terms[src] = dst
    for src, dst in OVERRIDES.items():
        terms[src] = dst
    g = _read_json(I18N / "glossary.json")
    for section, rows in (g or {}).items():
        if not isinstance(rows, dict) or section in ("brand",):
            continue
        for src in rows:
            if _is_cjk_term(src):
                terms.setdefault(src, None)
    for path, sections in [
        ("cards.json", ("cards",)),
        ("relics.json", ("relics",)),
        ("traps.json", ("traps",)),
        ("levels.json", ("levels",)),
        ("stories.json", ("episodes", "profiles")),
    ]:
        data = _read_json(ROOT / path)
        for section in sections:
            rows = data.get(section, []) if isinstance(data, dict) else []
            for row in rows if isinstance(rows, list) else []:
                name = str(row.get("name", "")) if isinstance(row, dict) else ""
                if _is_cjk_term(name):
                    terms.setdefault(name, None)
    for path, section in [
        ("i18n/noncard_zh_canonical.json", ("relics", "classes")),
        ("i18n/narrative_zh_canonical.json", ("events", "stories", "achievements")),
    ]:
        data = _read_json(ROOT / path)
        for sec in section:
            for key, row in ((data or {}).get(sec, {}) or {}).items():
                if isinstance(row, dict) and _is_cjk_term(key):
                    terms.setdefault(key, None)
    return terms


def _is_cjk_term(text):
    if not text or len(text) < 2 or len(text) > 24:
        return False
    return any("\u4e00" <= ch <= "\u9fff" for ch in text)


def _read_json(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def _ensure_tables():
    global _protect_re
    if _protect_re is not None:
        return
    terms = _collect_protect_terms()
    _protect_terms.clear()
    _protect_terms.update(terms)
    # 长词优先：避免「抽牌」抢在「抽牌库」前面命中
    ordered = sorted(terms, key=lambda s: (-len(s), s))
    pattern = "|".join(re.escape(s) for s in ordered)
    _protect_re = re.compile("(" + pattern + ")")


def to_hant(text):
    """单串转换。占位符 / %s / %d / 换行 / Markdown 标记原样保留。"""
    if not text:
        return text
    _ensure_tables()
    base = len(_HELD)

    def swap(match):
        src = match.group(1)
        dst = OVERRIDES.get(src) or LOCAL_FIX.get(src)
        if dst is not None:
            return _hold(dst)
        # 普通术语 / 专名：整词先锁住，按同一套规则转好再放回占位符
        return _hold(translate_locked(src))

    converted = _TW.convert(_protect_re.sub(swap, text))
    for i in range(base, len(_HELD)):
        converted = converted.replace(_HOLD % i, _HELD[i])
    del _HELD[base:]
    for pattern, repl in POST_FIX:
        converted = re.sub(pattern, repl, converted)
    return converted


def walk_strings(node, sink, path=""):
    """按原结构顺序产出 (path, text)，供构建脚本改写叶子。"""
    if isinstance(node, str):
        sink(path, node)
    elif isinstance(node, list):
        for i, item in enumerate(node):
            walk_strings(item, sink, "%s[%d]" % (path, i))
    elif isinstance(node, dict):
        for key, item in node.items():
            walk_strings(item, sink, "%s.%s" % (path, key))


if __name__ == "__main__":
    for s in ["格挡", "字段", "远程攻击", "普通过关奖励", "生命循环", "点一下循环 1× / 1.5× / 2×",
              "激光炮", "自愈", "全屏", "自定义", "镜像", "麻痹", "操作系统", "抽牌库"]:
        print("%s -> %s" % (s, to_hant(s)))
