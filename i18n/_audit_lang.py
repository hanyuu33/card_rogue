# -*- coding: utf-8 -*-
"""R956 新增语言译文体检（ru / pt）。

不是替代 codex 侧的逐批校验，而是**合并成正式文件之后**的总账：
    python i18n/_audit_lang.py ru
    python i18n/_audit_lang.py pt

检查项：
  1. 五个域是否齐全（cards / interface / noncard / narrative / event_ui）；
  2. 键集合与中文底本一一对应（多、少都报）；
  3. 译文里是否残留中日韩字符；
  4. 格式符 %d/%s/%% 的数量与顺序；
  5. ** 加粗成对、换行数；
  6. 界面按钮类（中文 ≤ 8 字）译文长度是否超 14 字符；
  7. 长度膨胀倍数（只报分布，不拦）。
"""
import io
import json
import os
import re
import sys

ROOT = r"E:\work\card_rogue"
I18N = os.path.join(ROOT, "i18n")
CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]")
# 排除「前面是数字」的百分号：`100% de chance` 里的 % 是字面百分号，
# 不是 `% d` 格式符。空格从 flags 里拿掉同理（本项目不用 space flag）。
FMT = re.compile(r"(?<!\d)%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?[diouxXeEfFgGcrs%]")
BTN_LIMIT = 14
NUM = re.compile(r"\d+(?:\.\d+)?")


def load(name):
    return json.load(io.open(os.path.join(I18N, name), encoding="utf-8"))


def flat_cards(d):
    return {k: v for k, v in d["cards"].items()}


def flat_iface(d):
    out = {}
    for s, rows in d["scopes"].items():
        for k, v in rows.items():
            out["%s.%s" % (s, k)] = v
    return out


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
    return out


def section_flat(path, sections):
    d = load(path)
    out = {}
    for s in sections:
        flatten(d.get(s, {}), s, out)
    return out


def _nums(text):
    """抽出文案里的数字；把 `1,5` 归一成 `1.5` —— 俄/葡用小数逗号，
    不归一会被拆成 1 和 5，报成假漂移。"""
    t = re.sub(r"(\d),(\d)", r"\1.\2", str(text))
    return NUM.findall(t)


# 已人工确认「数字缺失但语义没丢」的条目，写在这里而不是放宽整条规则。
NUM_OK = {
    # 中文「每有 1 层改造」→ 俄语「за каждый уровень」，「每」已含 1，不必再写数字
    ("cards", "9162"),
    # 「三选一 / 二选一」葡语写成「escolha 1 de 3 / 1 de 2」（俄语写「одна из трёх」）：
    # 中文用汉字省略了数字，葡语把它显式化，语义一致。
    ("interface", "reward.REWARD_CARD_GROUP_NAME"),
    ("interface", "reward.REWARD_BONUS_CARD_GROUP_TAG"),
    ("interface", "reward.REWARD_BIG_CHEST_CHOICE_TITLE"),
    ("interface", "reward.REWARD_BIG_CHEST_CHOICE_SUBTITLE"),
    ("interface", "reward.REWARD_STARTING_RELIC_TITLE"),
}


def main():
    lang = sys.argv[1] if len(sys.argv) > 1 else "ru"
    print("=" * 60)
    print("语言：%s" % lang)

    def need(name):
        """文件还没产出时跳过该域，而不是整个体检崩掉。"""
        p = os.path.join(I18N, name)
        if not os.path.exists(p):
            print("  (跳过 %s：文件未生成)" % name)
            return None
        return load(name)

    pairs = []

    # ---- cards
    if need("cards_%s.json" % lang) and need("zh_canonical.json"):
        src = flat_cards(load("zh_canonical.json"))
        tr = flat_cards(load("cards_%s.json" % lang))
        pairs.append(("cards",
                      {k: v["name"] + "\x00" + v["effect_text"] for k, v in src.items()},
                      {k: v["name"] + "\x00" + v["effect_text"] for k, v in tr.items()}))

    # ---- interface
    tr_if = {}
    if need("interface_%s.json" % lang):
        zh_if = flat_iface(load("interface_zh_canonical.json"))
        tr_if = flat_iface(load("interface_%s.json" % lang))
        pairs.append(("interface", {k: v.get("zh", "") for k, v in zh_if.items()},
                      {k: (v if isinstance(v, str) else v.get("zh", "") or v.get("text", ""))
                       for k, v in tr_if.items()}))

    # ---- 长文三域
    for dom, secs in (("noncard", ("relics", "classes")),
                      ("narrative", ("events", "stories", "achievements")),
                      ("event_ui", ("options", "results", "pickers", "rest_dynamic"))):
        if need("%s_%s.json" % (dom, lang)):
            pairs.append((dom,
                          section_flat("%s_zh_canonical.json" % dom, secs),
                          section_flat("%s_%s.json" % (dom, lang), secs)))

    # ---- traps（源在根目录 traps.json 的列表里，按 id 对齐）
    if need("traps_%s.json" % lang):
        src_traps = json.load(io.open(os.path.join(ROOT, "traps.json"), encoding="utf-8"))["traps"]
        tr_traps = load("traps_%s.json" % lang)["traps"]
        pairs.append(("traps",
                      {str(r["id"]): r["name"] + "\x00" + r.get("desc", "") for r in src_traps},
                      {k: v.get("name", "") + "\x00" + v.get("desc", "") for k, v in tr_traps.items()}))

    # ---- l10n 骨架（源是从 l10n.gd 导出的 _l10n_zh.json，扁平键值）
    if need("l10n_%s.json" % lang):
        pairs.append(("l10n", load("_l10n_zh.json"), load("l10n_%s.json" % lang)))

    total_err = 0
    for name, z, t in pairs:
        errs = []
        miss = [k for k in z if k not in t]
        extra = [k for k in t if k not in z]
        if miss:
            errs.append("缺 %d 条 %s" % (len(miss), miss[:4]))
        if extra:
            errs.append("多 %d 条 %s" % (len(extra), extra[:4]))
        cjk = [k for k in t if CJK.search(str(t[k]))]
        if cjk:
            errs.append("残留中日文 %d 条 %s" % (len(cjk), cjk[:3]))
        fmt_bad, bold_bad, nl_bad, empty_bad, num_bad, same_bad = [], [], [], [], [], []
        for k in z:
            if k not in t:
                continue
            a, b = str(z[k]), str(t[k])
            if FMT.findall(a) != FMT.findall(b):
                fmt_bad.append(k)
            if a.count("**") != b.count("**"):
                bold_bad.append(k)
            if a.count("\n") != b.count("\n"):
                nl_bad.append(k)
            if a.strip() and not b.strip():
                empty_bad.append(k)
            # 数字漂移：文案里的数字就是游戏数值，改一个都是真 bug。
            # 只比「出现过的数字集合」，不比个数（俄语补 ед. 之类会多出量词）。
            na = sorted(set(_nums(a)))
            nb = sorted(set(_nums(b)))
            if na != nb and (name, k) not in NUM_OK:
                num_bad.append("%s %s->%s" % (k, na, nb))
            # 与中文一字不差 = 没翻；卡名/专名可能本就同形，只报不拦。
            if a.strip() and a == b and CJK.search(a):
                same_bad.append(k)
        for label, lst in (("格式符", fmt_bad), ("加粗", bold_bad),
                           ("空译", empty_bad), ("数字漂移", num_bad)):
            if lst:
                errs.append("%s不符 %d 条 %s" % (label, len(lst), lst[:4]))
        if same_bad:
            print("  ! 与中文完全相同 %d 条 %s" % (len(same_bad), same_bad[:4]))
        # 长度
        ratios = [len(str(t[k])) / max(1, len(str(z[k]))) for k in z
                  if k in t and str(z[k]).strip()]
        avg = sum(ratios) / max(1, len(ratios))
        print("\n[%s] 条数 %d / %d  长度倍率 平均 %.2f 最大 %.1f  换行差异 %d"
              % (name, len(t), len(z), avg, max(ratios) if ratios else 0, len(nl_bad)))
        if errs:
            total_err += len(errs)
            for e in errs:
                print("  ✗ " + e)
        else:
            print("  ✓ 通过")

    # ---- 界面按钮长度
    if tr_if:
        long_btn = [(k, zh_if.get(k, {}).get("zh", ""), v)
                    for k, v in tr_if.items()
                    if isinstance(v, str) and len(zh_if.get(k, {}).get("zh", "")) <= 8
                    and len(v) > BTN_LIMIT]
        print("\n[按钮] 中文≤8字但译文>%d字符：%d 条" % (BTN_LIMIT, len(long_btn)))
        for k, a, b in long_btn[:10]:
            print("   %-28s %s -> %s (%d)" % (k, a, b, len(b)))

    print("\n合计错误：%d" % total_err)
    return 0 if total_err == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
