# -*- coding: utf-8 -*-
"""R956 新增语言译文体检（ru / pt）；R990 起对 en / ja / es 同样适用，并可一次跑五语。

不是替代 codex 侧的逐批校验，而是**合并成正式文件之后**的总账：
    python i18n/_audit_lang.py ru
    python i18n/_audit_lang.py en --full     # 把每一条不符都列出来（不截断）
    python i18n/_audit_lang.py --all         # en / ja / es / ru / pt 依次跑

检查项：
  1. 各域是否齐全（cards / interface / noncard / narrative / event_ui / traps / l10n）；
  2. 键集合与中文底本一一对应（多、少都报）；
  3. 译文里是否残留中日韩字符（日文豁免 —— 日文本来就含汉字，报了没有参考价值）；
  4. 格式符 %d/%s/%% 的数量与顺序；
  5. ** 加粗成对；换行数不同只作提示（译文自带硬换行，是不是排版问题要看截图）；
  6. 界面按钮类（中文 ≤ 8 字）译文长度是否超 14 字符；
  7. 长度膨胀倍数（只报分布，不拦）。

数字漂移的口径（R990）：
  * 中文侧的汉字数字**只在紧跟量词时**折成阿拉伯数字（一张 / 两回合 / 三选一 → 1 / 2 / 3），
    「同一局」「唯一」里的「一」不算数；译文侧把数词（once / two / dos / два / duas …）折成数字。
  * 判定是**单调**的：原始数字集合相等、或归一后相等，任一成立即通过 —— 归一只会减少误报，
    不会把原先通过的条目判红。
  * 确属「数字缺失但语义没丢」的条目写进 NUM_OK，不放宽整条规则。

汇总行同时给出「失败的检查项行数」与「涉及的条目数」—— 行数只是哪几类检查没过，
条目数才是真正要逐条看的规模。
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
LANGS = ("en", "ja", "es", "ru", "pt")

# ---- 数字归一（R990）----
CN_DIGIT = {"零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
            "六": 6, "七": 7, "八": 8, "九": 9}
# 中文：数字 + 量词才算数值。「十分」「同一局」「一定几率」都不该被折成数字。
CN_MEASURE = "张点次个回合层格费倍名只件种条段行位批套份步枚家口阶项堆列类月天人局章样块根场组圈面间下"
# 「下一张 / 下一个」是 next，不是「一张」：先把「下一 + 量词」里的「一」摘掉。
# 不能用负向后行断言 —— 「剩下两样」「放下一个」里的数字是真的。
CN_NEXT = re.compile("下一(?=[" + CN_MEASURE + "])")
# 「另一张」= another（单数，不是计数 1）；数字 + 量词才算数值。
CN_NUM = re.compile("(?<!另)([一二两三四五六七八九十]+)(?=[" + CN_MEASURE + "])")
# 「三选一」「五换一」：两个操作数都是数值。
CN_SWAP = re.compile(r"([一二两三四五六七八九十])([选换])([一二两三四五六七八九十])")
# 「归零 / 清零」= 归 0；「无需费用」= 0 费；「加倍 / 翻倍」= ×2；「前十」= top 10（排行，后面不跟量词）。
CN_ZERO = re.compile(r"[归清]零|无需费用")
CN_DOUBLE = re.compile(r"加倍|翻倍")
CN_TOP = re.compile(r"前([一二两三四五六七八九十]+)$")
# 日文：汉字数字 + 日文量词（1枚 通常已写阿拉伯数字，这里只补汉字写法）。
# 「一度 / 二度」是副词（二度と = 再也不），不算次数，所以不收「度」。
JA_NUM = re.compile("([一二两三四五六七八九十]+)(?=[枚体個回層格費倍名隻件種条個行位番つ])")

# 译文侧的数词 → 数值。只收无歧义的基本数词、序数词与「一次 / 两次 / 加倍」。
WORD_NUM = {
    "en": [(r"\bonce\b", 1), (r"\btwice\b", 2), (r"\ba\b", 1), (r"\ban\b", 1), (r"\bone\b", 1),
           (r"\btwo\b", 2), (r"\bthree\b", 3), (r"\bfour\b", 4), (r"\bfive\b", 5), (r"\bsix\b", 6),
           (r"\bseven\b", 7), (r"\beight\b", 8), (r"\bnine\b", 9), (r"\bten\b", 10),
           (r"\bdoubl\w*", 2), (r"\btripl\w*", 3),
           (r"\bfirst\b", 1), (r"\bsecond\b", 2), (r"\bthird\b", 3)],
    "es": [(r"\buna vez\b", 1), (r"\bdos veces\b", 2), (r"\bun[ao]?\b", 1), (r"\bdos\b", 2),
           (r"\btres\b", 3), (r"\bcuatro\b", 4), (r"\bcinco\b", 5), (r"\bseis\b", 6),
           (r"\bsiete\b", 7), (r"\bocho\b", 8), (r"\bnueve\b", 9), (r"\bdiez\b", 10),
           (r"\bduplic\w*", 2), (r"\bdoble\b", 2), (r"\btriple\b", 3),
           (r"\bprimer[oaos]?\b", 1), (r"\bsegund[oaos]?\b", 2), (r"\btercer[oaos]?\b", 3)],
    "ru": [(r"\bод(?:ин|на|но|ну|ним|ной|ном)\b", 1), (r"\bдв(?:а|е|ух|ум|умя)\b", 2),
           (r"\bтри\b", 3), (r"\bтр[её]х\b", 3), (r"\bчетыр[её]\b", 4), (r"\bпять\b", 5),
           (r"\bшесть\b", 6), (r"\bсемь\b", 7), (r"\bвосемь\b", 8), (r"\bдевять\b", 9),
           (r"\bдесять\b", 10), (r"\bдважды\b", 2), (r"\bдвойн\w*", 2), (r"\bвдво[её]\b", 2),
           (r"\bперв\w*", 1), (r"\bвтор\w*", 2), (r"\bтрет\w*", 3)],
    "pt": [(r"\buma vez\b", 1), (r"\bduas vezes\b", 2), (r"\bum(?:a|as)?\b", 1), (r"\bdois\b", 2),
           (r"\bduas\b", 2), (r"\btr[êe]s\b", 3), (r"\bquatro\b", 4), (r"\bcinco\b", 5),
           (r"\bseis\b", 6), (r"\bsete\b", 7), (r"\boito\b", 8), (r"\bnove\b", 9), (r"\bdez\b", 10),
           (r"\bdobr\w*", 2), (r"\btriplic\w*", 3),
           (r"\bprimeir[oaos]?\b", 1), (r"\bsegund[oaos]?\b", 2), (r"\bterceir[oaos]?\b", 3)],
}


def _cn_int(s):
    if "十" in s:
        a, _, b = s.partition("十")
        return (CN_DIGIT[a] if a else 1) * 10 + (CN_DIGIT[b] if b else 0)
    n = 0
    for ch in s:
        n = n * 10 + CN_DIGIT[ch]
    return n


def _nums(text):
    """抽出文案里的数字；把 `1,5` 归一成 `1.5` —— 俄/葡用小数逗号，
    不归一会被拆成 1 和 5，报成假漂移。"""
    t = re.sub(r"(\d),(\d)", r"\1.\2", str(text))
    return NUM.findall(t)


def _nums_norm(text, lang):
    """归一后的数字集合：中文侧汉字数字 + 量词 → 数字；译文侧数词 → 数字。"""
    t = str(text)
    if CJK.search(t):
        t = re.sub(r"(\d),(\d)", r"\1.\2", t)
        t = CN_NEXT.sub("下", t)
        t = CN_SWAP.sub(lambda m: "%d%s%d" % (CN_DIGIT[m.group(1)], m.group(2), CN_DIGIT[m.group(3)]), t)
        t = CN_NUM.sub(lambda m: str(_cn_int(m.group(1))), t)
        if lang == "ja":
            t = JA_NUM.sub(lambda m: str(_cn_int(m.group(1))), t)
        # 只对中文底本生效的写法（日文不用这些简体词形）
        if lang != "ja":
            t = CN_ZERO.sub("0", t)
            t = CN_DOUBLE.sub("2倍", t)
            t = CN_TOP.sub(lambda m: str(_cn_int(m.group(1))), t)
    for rx, val in WORD_NUM.get(lang, ()):
        t = re.sub(rx, lambda m, v=val: " %d " % v, t, flags=re.I)
    return _nums(t)


# 已人工确认「数字缺失但语义没丢」的条目，写在这里而不是放宽整条规则。
NUM_OK = {
    # 中文「每有 1 层改造」→ 俄语「за каждый уровень」，「每」已含 1，不必再写数字
    ("cards", "9162"),
    # 「三选一 / 二选一」译文把选项显式写成「escolha 1 de 3 / 1 de 2」，语义一致
    ("interface", "reward.REWARD_CARD_GROUP_NAME"),
    ("interface", "reward.REWARD_BONUS_CARD_GROUP_TAG"),
    ("interface", "reward.REWARD_BIG_CHEST_CHOICE_TITLE"),
    ("interface", "reward.REWARD_BIG_CHEST_CHOICE_SUBTITLE"),
    ("interface", "reward.REWARD_STARTING_RELIC_TITLE"),
    # 种子提示「大写字母 / 数字」在 en / es 里写成 A-Z/0-9 记法，带出 0 与 9，不是数值
    ("interface", "shell.SETTINGS_SEED_TIP"),
    ("l10n", "settings.seed_tip"),
    # ↓ R990 逐条读过后的口径差（数字集合不同，但没有任何数值被改）
    # 「每有 1 点」→ for each point / for each：每已含 1
    ("cards", "9113"),
    ("cards", "9156"),
    # 「**超负荷**。」译文内联了关键词定义（含「生命降到 0 以下」）；定义在 scripts/card_data.gd
    ("cards", "8050"),
    ("cards", "8052"),
    ("cards", "8056"),
    ("cards", "9260"),
    # 「伤害变为 2 倍」→ doubled / se duplica（数词）
    ("cards", "9297"),
    # 中文正文留空（靠特性徽章表达）、en / ja 补了「每回合可行动两次」：行动数来自 cards.json 的 actions
    ("cards", "9012"),
    ("cards", "9031"),
    ("cards", "9245"),
    # ja 补了基础行动数「毎ターン2回行動可能」（actions = 2）
    ("cards", "9140"),
    # 「每回合」→ ja「1ターンに」
    ("cards", "9188"),
    # 「将另一张随机音符加入」→ ja「別の…音符1枚」
    ("cards", "9278"),
    # 「二选一 / 三选一」→「Choose 1: A or B」/「2択」/「elige 1: A o B」
    ("interface", "reward.REWARD_BIG_CHEST_TAG"),
    ("interface", "reward.REWARD_RELIC_OR_KEY_NAME"),
    # 「逐个升级」→ ja「1枚ずつ」
    ("noncard", "classes/机械之心/desc"),
    # 「计数归零」→ when they reach 0（译文多出的 1 来自 an item）
    ("noncard", "relics/6041/desc"),
    # 「一点余温」→ わずかな熱 / faintly warm（虚指，不是数值）
    ("narrative", "events/flyer/texts/FLYER_DESC"),
    # 「立着一只落了锁的大箱子」→ 箱が置かれ（无计数词）
    ("narrative", "events/card_merchant/texts/MERCHANT_DESC"),
    # 「第二层兑付」→ Layer 2 / nivel 2；多出的 1 来自 once destroyed / una vez destruidas
    ("narrative", "events/delivery/texts/DELIVERY_TAKEN_DESC"),
    # 「每经过一个营地…一次比一次」→ every camp / each copy（虚指）
    ("narrative", "stories/profile5/text/2"),
    # 「第二层的第一个事件房」→ 最初のイベント部屋（first）
    ("event_ui", "results/delivery/DELIVERY_ACCEPTED_RESTORE"),
    ("event_ui", "results/delivery/DELIVERY_ACCEPTED"),
    # 「开出卡牌奖励」→ choose 1 / 1枚選んで / elige 1（奖励本就是选一张）
    ("event_ui", "results/treasure/TREASURE_CARD_REWARD_PENDING"),
    # 「开出道具「%s」」→ es「Has encontrado 1 Reliquia」
    ("event_ui", "results/relic_chest/RELIC_CHEST_REWARD_PENDING"),
    # 「三场战斗必定掉落工具」→ 3 battles … a tool / una herramienta（虚指）
    ("event_ui", "options/statue/PRAY"),
}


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


def main(argv):
    full = "--full" in argv
    langs = LANGS if "--all" in argv else [a for a in argv if not a.startswith("-")]
    if not langs:
        langs = ["ru"]
    grand_lines = 0
    grand_entries = 0
    grand_nl = 0
    for lang in langs:
        lines, entries, nl = audit(lang, full)
        grand_lines += lines
        grand_entries += entries
        grand_nl += nl
    if len(langs) > 1:
        print("\n五语合计：失败检查项 %d 行，涉及条目 %d 条；换行提示 %d 条"
              % (grand_lines, grand_entries, grand_nl))
    return 0 if grand_entries == 0 else 1


def audit(lang, full):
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

    total_lines = 0
    total_entries = 0
    total_nl = 0
    for name, z, t in pairs:
        # 角色名在中文底本里就是键本身（classes/机械之心/…），译文文件另存一个 name
        # 字段供 PlayerClass.display_name_of 取数 —— 不算「多出来的键」。
        allowed_extra = (lambda k: name == "noncard" and re.fullmatch(r"classes/[^/]+/name", k) is not None)
        miss = [k for k in z if k not in t]
        extra = [k for k in t if k not in z and not allowed_extra(k)]
        num_bad, fmt_bad, bold_bad, nl_bad, empty_bad, same_bad = [], [], [], [], [], []
        cjk = [] if lang == "ja" else [k for k in t if CJK.search(str(t[k]))]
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
                ma = sorted(set(_nums_norm(a, "zh")))
                mb = sorted(set(_nums_norm(b, lang)))
                if ma != mb:
                    num_bad.append("%s %s->%s" % (k, na, nb))
            # 与中文一字不差 = 没翻；卡名 / 专名可能本就同形，只报不拦。
            if a.strip() and a == b and CJK.search(a):
                same_bad.append(k)
        errs = []
        if miss:
            errs.append(("缺", miss, "缺 %d 条" % len(miss)))
        if extra:
            errs.append(("多", extra, "多 %d 条 %s" % (len(extra), extra[:4])))
        if cjk:
            errs.append(("残留中日文", cjk, "残留中日文 %d 条 %s" % (len(cjk), cjk[:3])))
        for label, lst, detail in (("格式符", fmt_bad, None), ("加粗", bold_bad, None),
                                   ("空译", empty_bad, None),
                                   ("数字漂移", num_bad, None)):
            if lst:
                errs.append((label, lst, "%s不符 %d 条 %s" % (label, len(lst), lst[:4])))
        entries = sum(len(lst) for _, lst, _ in errs)
        if same_bad:
            print("  ! 与中文完全相同 %d 条 %s" % (len(same_bad), same_bad[:4]))
        # 换行数不同：译文自带硬换行（中文底本没有）。是排版差异还是真问题要看截图，
        # 所以单列为提示、单独计数，不进失败项。
        if nl_bad:
            total_nl += len(nl_bad)
            print("  ⚠ 换行不符 %d 条（译文自带硬换行，需截图确认排版）%s" % (len(nl_bad), nl_bad[:4]))
            if full:
                for k in nl_bad:
                    print("     · [换行] %s\n         zh: %s\n         %s: %s"
                          % (k, str(z[k]).replace("\n", "⏎"), lang, str(t[k]).replace("\n", "⏎")))
        # 长度
        ratios = [len(str(t[k])) / max(1, len(str(z[k]))) for k in z
                  if k in t and str(z[k]).strip()]
        avg = sum(ratios) / max(1, len(ratios))
        print("\n[%s] 条数 %d / %d  长度倍率 平均 %.2f 最大 %.1f  换行差异 %d"
              % (name, len(t), len(z), avg, max(ratios) if ratios else 0, len(nl_bad)))
        if errs:
            total_lines += len(errs)
            total_entries += entries
            for label, lst, detail in errs:
                print("  ✗ " + detail)
            if full:
                for label, lst, _ in errs:
                    for k in lst:
                        key = k.split(" ")[0] if label == "数字漂移" else k
                        if label == "数字漂移" and key in z and key in t:
                            print("     · %s\n         zh: %s\n         %s: %s"
                                  % (k, str(z[key]).replace("\n", "⏎"), lang,
                                     str(t[key]).replace("\n", "⏎")))
                        else:
                            print("     · [%s] %s" % (label, k))
        else:
            print("  ✓ 通过")

    # ---- 界面按钮长度
    if tr_if:
        zh_if = flat_iface(load("interface_zh_canonical.json"))
        long_btn = [(k, zh_if.get(k, {}).get("zh", ""), v)
                    for k, v in tr_if.items()
                    if isinstance(v, str) and len(zh_if.get(k, {}).get("zh", "")) <= 8
                    and len(v) > BTN_LIMIT]
        print("\n[按钮] 中文≤8字但译文>%d字符：%d 条" % (BTN_LIMIT, len(long_btn)))
        for k, a, b in long_btn[:10]:
            print("   %-28s %s -> %s (%d)" % (k, a, b, len(b)))

    print("\n[%s] 合计：失败检查项 %d 行，涉及条目 %d 条；换行提示 %d 条"
          % (lang, total_lines, total_entries, total_nl))
    return total_lines, total_entries, total_nl


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
