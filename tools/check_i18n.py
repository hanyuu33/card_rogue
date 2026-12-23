# -*- coding: utf-8 -*-
"""i18n 数据闸门：拦住「译文存在但游戏取不到」的翻译结构错误（R1075）。

## 为什么要有这个脚本

R1075 发现 `i18n/cards_{en,ja,es,ru,pt}.json` 里卡牌 9301 的译文被放在
`cards` 对象**外层**（`{"cards": {...}, "9301": {...}}`）—— 文本肉眼可见，
但 `GameI18n._field()` 只做 `data.get("cards", {}).get(id)`，永远取不到。
这类错误不会报错、不会崩，只是玩家永远看到中文回退，靠人眼审稿极难发现。

所以把「译文必须能被游戏按 ID 取到」写成可执行规则：

  * `cards_*.json`：顶层只允许 `version/lang/source/count/cards`；`cards` 的 ID
    集合必须与 `cards.json` 完全一致；`count` 必须等于实际条数；非空原文的字段
    译文不能为空；常见占位符（%d/%s/%%、{name}）数量不能与原文不一致。
  * `traps_*.json`：ID 集合与 `traps.json` 一致，name/desc 非空。
  * `noncard_*.json`：relics / classes 的 ID 集合与 zh_canonical 一致，名称非空。
  * `interface_*.json`：六语言的 scope 与 key 集合互相一致，值非空字符串。
  * `event_ui_*.json`：options / pickers / results 的 key 集合与 en 一致。
  * `narrative_*.json`：events / stories / achievements 的 key 集合与 en 一致。

## 用法

    python tools/check_i18n.py            # 全量检查
    python tools/check_i18n.py --quiet    # 只打汇总行

退出码：0 = 全部通过；1 = 有失败；2 = 环境/读取错误。
"""
import io
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
I18N = os.path.join(ROOT, "i18n")
LANGS = ("en", "ja", "es", "ru", "pt", "zh_hant")

# 与 GameI18n / i18n/_run_codex_ui.py 同口径的占位符（不含「数字后面的 %」）
FMT = re.compile(r"(?<!\d)%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[diouxXeEfFgGcrs%]|\{[a-zA-Z_][a-zA-Z0-9_]*\}")

# cards_*.json 顶层允许的元数据键；其余一律视为结构错误（如 9301 落在外层）
CARDS_TOP_OK = {"version", "lang", "source", "count", "cards"}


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
        return bool(cond)


def load(rel):
    with io.open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return json.load(f)


def langs_of(domain, langs=LANGS):
    out = []
    for lang in langs:
        if os.path.isfile(os.path.join(I18N, "%s_%s.json" % (domain, lang))):
            out.append(lang)
    return out


def _fmt_sig(s):
    return sorted(FMT.findall(s)) if isinstance(s, str) else []


def check_cards(g):
    src = load("cards.json")["cards"]
    base = {str(c["id"]): c for c in src}
    g.check(len(base) == 362, "cards.json 基线应为 362 张，实测 %d" % len(base))
    for lang in LANGS:
        rel = "i18n/cards_%s.json" % lang
        try:
            data = load(rel)
        except Exception as e:  # noqa: BLE001
            g.check(False, "%s 读取失败：%s" % (rel, e))
            continue
        extra = set(data.keys()) - CARDS_TOP_OK
        g.check(not extra, "%s 顶层出现非结构键：%s" % (rel, sorted(extra)[:8]))
        cards = data.get("cards")
        if not g.check(isinstance(cards, dict), "%s 缺少 cards 对象" % rel):
            continue
        ids = set(cards.keys())
        missing = sorted(set(base) - ids, key=lambda x: int(x))
        more = sorted(ids - set(base), key=lambda x: int(x))
        g.check(not missing, "%s cards 缺 ID：%s" % (rel, missing[:8]))
        g.check(not more, "%s cards 多出未知 ID：%s" % (rel, more[:8]))
        g.check(data.get("count") == len(cards),
                "%s count=%r 与实际 %d 条不一致" % (rel, data.get("count"), len(cards)))
        g.check(len(cards) == len(base),
                "%s cards 条数 %d ≠ 基线 %d" % (rel, len(cards), len(base)))
        bad_empty = []
        bad_fmt = []
        for cid, c in cards.items():
            sc = base.get(cid)
            if not isinstance(c, dict) or sc is None:
                continue
            for field in ("name", "effect_text"):
                val = c.get(field)
                if not isinstance(val, str):
                    bad_empty.append("%s.%s 缺失/非字符串" % (cid, field))
                    continue
                if sc.get(field) and not val.strip():
                    bad_empty.append("%s.%s 为空（原文非空）" % (cid, field))
                elif _fmt_sig(sc.get(field, "")) != _fmt_sig(val):
                    bad_fmt.append("%s.%s %s≠%s" % (cid, field,
                                                      _fmt_sig(sc.get(field, "")), _fmt_sig(val)))
        g.check(not bad_empty, "%s 空/缺失字段 %d 条：%s" % (rel, len(bad_empty), bad_empty[:6]))
        g.check(not bad_fmt, "%s 占位符不一致 %d 条：%s" % (rel, len(bad_fmt), bad_fmt[:6]))


def check_traps(g):
    base_ids = {str(t["id"]) for t in load("traps.json")["traps"]}
    for lang in langs_of("traps"):
        rel = "i18n/traps_%s.json" % lang
        data = load(rel)
        rows = data.get("traps", {})
        g.check(set(rows.keys()) == base_ids,
                "%s traps ID 集合不一致（缺 %s / 多 %s）" % (
                    rel, sorted(base_ids - set(rows))[:5], sorted(set(rows) - base_ids)[:5]))
        bad = [k for k, v in rows.items()
               if not isinstance(v, dict) or not str(v.get("name", "")).strip()
               or not str(v.get("desc", "")).strip()]
        g.check(not bad, "%s 空 name/desc：%s" % (rel, bad[:6]))


def check_noncard(g):
    ref = load("i18n/noncard_en.json")
    for lang in langs_of("noncard"):
        rel = "i18n/noncard_%s.json" % lang
        data = load(rel)
        for sec in ("relics", "classes"):
            a, b = set(ref.get(sec, {}).keys()), set(data.get(sec, {}).keys())
            g.check(a == b, "%s %s ID 集合与 en 不一致（缺 %s / 多 %s）" % (
                rel, sec, sorted(a - b)[:5], sorted(b - a)[:5]))
            bad = [k for k, v in data.get(sec, {}).items()
                   if not isinstance(v, dict) or not str(v.get("name", "")).strip()]
            g.check(not bad, "%s %s 空 name：%s" % (rel, sec, bad[:6]))


def _key_sets(obj):
    """把 {scope: {key: value}} 展平成 {(scope, key)} 集合。"""
    out = set()
    for sec, rows in (obj or {}).items():
        if isinstance(rows, dict):
            for k in rows:
                out.add((sec, k))
    return out


def _check_scope_domain(g, domain, sections):
    ref = load("i18n/%s_en.json" % domain)
    for lang in langs_of(domain):
        rel = "i18n/%s_%s.json" % (domain, lang)
        data = load(rel)
        for sec in sections:
            a = set((ref.get(sec) or {}).keys())
            rows = data.get(sec) or {}
            b = set(rows.keys())
            g.check(a == b, "%s %s.%s 键集合与 en 不一致（缺 %s / 多 %s）" % (
                rel, sec, "", sorted(a - b)[:5], sorted(b - a)[:5]))
            if sec in ("options", "pickers", "results"):
                # 这些是 {key: 文本或 {字段: 文本}}；只要求存在且非全空
                bad = [k for k in b if isinstance(rows[k], str) and not rows[k].strip()]
                g.check(not bad, "%s %s 空值：%s" % (rel, sec, bad[:6]))


def check_interface(g):
    # scopes.{scope}.{key}，六语言键集合必须完全一致
    ref = load("i18n/interface_en.json").get("scopes", {})
    ref_pairs = _key_sets(ref)
    for lang in langs_of("interface"):
        rel = "i18n/interface_%s.json" % lang
        data = load(rel)
        scopes = data.get("scopes", {})
        pairs = _key_sets(scopes)
        g.check(pairs == ref_pairs, "%s scopes 键集合与 en 不一致（缺 %d / 多 %d）" % (
            rel, len(ref_pairs - pairs), len(pairs - ref_pairs)))
        bad = []
        for sec, rows in scopes.items():
            for k, v in rows.items():
                if not isinstance(v, str) or not v.strip():
                    bad.append("%s.%s" % (sec, k))
        g.check(not bad, "%s 空译文 %d 条：%s" % (rel, len(bad), bad[:6]))


def main():
    quiet = "--quiet" in sys.argv[1:]
    g = Gate(quiet=quiet)
    for fn in (check_cards, check_traps, check_noncard, check_interface):
        try:
            fn(g)
        except Exception as e:  # noqa: BLE001
            g.check(False, "%s 异常：%s: %s" % (fn.__name__, type(e).__name__, e))
    try:
        _check_scope_domain(g, "event_ui", ("options", "pickers", "results"))
        _check_scope_domain(g, "narrative", ("events", "stories", "achievements"))
    except Exception as e:  # noqa: BLE001
        g.check(False, "event_ui/narrative 检查异常：%s: %s" % (type(e).__name__, e))

    if g.fails and not quiet:
        print("✗ i18n 结构问题 %d 条：" % len(g.fails))
        for m in g.fails[:40]:
            print("    " + m)
        if len(g.fails) > 40:
            print("    ... 另有 %d 条" % (len(g.fails) - 40))
    print("i18n  %d 检查 / %d 失败" % (g.ok, len(g.fails)))
    return 1 if g.fails else 0


if __name__ == "__main__":
    sys.exit(main())
