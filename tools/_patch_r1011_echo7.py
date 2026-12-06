# -*- coding: utf-8 -*-
"""R1011（店长口径）：幽深回响 9002 伤害 8 → 7。

连带：
  - cards.json value / effect_text
  - 六语 + 简繁文案
  - game_engine `_echo_tick` 的兜底默认值 6 → 7 + 注释
  - test_engine：卡面数值 / 血量结果 / 文案串
  - R1010 改结构后 R986 的源码锁（`Mention.split_text(b.text)` 已搬进 `btn_mention_layout`）
"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

def load(p):
    raw = open(p, "rb").read()
    crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
    t = raw.decode("utf-8")
    if crlf:
        t = t.replace("\r\n", "\n")
    return t, crlf

def save(p, t, crlf):
    if crlf:
        t = t.replace("\r\n", "\n").replace("\n", "\r\n")
    open(p, "wb").write(t.encode("utf-8"))

def rep(p, pairs):
    t, crlf = load(p)
    for old, new in pairs:
        n = t.count(old)
        if n != 1:
            print("!! %s count=%d :: %r" % (p, n, old[:70]))
            sys.exit(1)
        t = t.replace(old, new, 1)
    save(p, t, crlf)
    print("ok", p, len(pairs))

rep("cards.json", [
(
'''      "effect_text": "使用时，将一张「幽深回响」加入抽牌库。回合开始时，对随机敌人造成 8 点伤害，重复 X 次。X 为本卡在效果区的张数。",
      "target_mode": "none",
      "value": 8,''',
'''      "effect_text": "使用时，将一张「幽深回响」加入抽牌库。回合开始时，对随机敌人造成 7 点伤害，重复 X 次。X 为本卡在效果区的张数。",
      "target_mode": "none",
      "value": 7,'''
),
])

rep("scripts/game_engine.gd", [
(
'''	## 幽深回响（9002）：**回合开始时**，对随机敌人造成 `value`（现为 6）点伤害，重复 X 次。''',
'''	## 幽深回响（9002）：**回合开始时**，对随机敌人造成 `value`（现为 7）点伤害，重复 X 次。'''
),
(
'''	var dmg:= 6
	for c: CardData in zone:
		if c.traits.has(ECHO_TRAIT):''',
'''	var dmg:= 7       # R1011：兜底值跟卡面走（8 → 7）
	for c: CardData in zone:
		if c.traits.has(ECHO_TRAIT):'''
),
])

rep("scripts/test_engine.gd", [
(
'''			and echo_card.rarity == 1 and echo_card.traits.has("幽深回响") and echo_card.value == 8''',
'''			and echo_card.rarity == 1 and echo_card.traits.has("幽深回响") and echo_card.value == 7'''
),
(
'''			"幽深回响（R688 取代迅捷；R692 伤害 6→8）：稀有 2 费效果卡，trait 幽深回响 value=8，文案「加入抽牌库」+「重复 X 次」")''',
'''			"幽深回响（R688 取代迅捷；R692 6→8；R1011 8→7）：稀有 2 费效果卡，trait 幽深回响 value=7，文案「加入抽牌库」+「重复 X 次」")'''
),
(
'''	check(echo_hp1 == 52,

			"幽深回响（R692 改成 8 点）：回合开始按效果区 1 张 → 打 1 下 8 点（60 → 52，实际 %d）" % echo_hp1)''',
'''	check(echo_hp1 == 53,

			"幽深回响（R1011 改成 7 点）：回合开始按效果区 1 张 → 打 1 下 7 点（60 → 53，实际 %d）" % echo_hp1)'''
),
(
'''	check(echo_e2.state.unit_at(Vector2i(1, 0)).health == 44,

			"幽深回响：效果区 2 张 → 本回合打 2 下 × 8 点（60 → 44）")''',
'''	check(echo_e2.state.unit_at(Vector2i(1, 0)).health == 46,

			"幽深回响：效果区 2 张 → 本回合打 2 下 × 7 点（60 → 46）")'''
),
(
'''	check(echo_foe_hp == 22,

			"幽深回响：场上没有敌方单位 → 直击对方 HP（30 → 22，实际 %d）" % echo_foe_hp)''',
'''	check(echo_foe_hp == 23,

			"幽深回响：场上没有敌方单位 → 直击对方 HP（30 → 23，实际 %d）" % echo_foe_hp)'''
),
(
'''	check_src("var btn_tagged: Array = []" in r985_ev_src

			and 'begins_with("「")' in r985_ev_src

			and "Mention.split_text(b.text)" in r985_ev_src,

			"R986 按钮命中：只登记引号里的名字（动作词撞卡名不再抢走奖励）")''',
'''	check_src("var btn_tagged: Array = []" in r985_ev_src

			and 'begins_with("「")' in r985_ev_src

			and "Mention.split_text(text)" in r985_ev_src

			and "btn_mention_layout(b.text, bgr, bfont, bfs, int(b.alignment))" in r985_ev_src,

			"R986 按钮命中：只登记引号里的名字（动作词撞卡名不再抢走奖励）—— R1010 起切分搬进 `btn_mention_layout()`")'''
),
])

# i18n：整句替换，保证 old/new 同粒度
i18n = [
("i18n/cards_en.json",
 "At the start of your turn, deal 8 damage to a random enemy X times.",
 "At the start of your turn, deal 7 damage to a random enemy X times."),
("i18n/cards_ja.json",
 "ターン開始時、ランダムな敵に8ダメージをX回与える。",
 "ターン開始時、ランダムな敵に7ダメージをX回与える。"),
("i18n/cards_es.json",
 "Al comienzo de tu turno, inflige 8 de daño a un enemigo aleatorio X veces.",
 "Al comienzo de tu turno, inflige 7 de daño a un enemigo aleatorio X veces."),
("i18n/cards_ru.json",
 "В начале хода нанести 8 урона случайному противнику X раз.",
 "В начале хода нанести 7 урона случайному противнику X раз."),
("i18n/cards_pt.json",
 "No início do turno, cause 8 de dano a um inimigo aleatório.",
 "No início do turno, cause 7 de dano a um inimigo aleatório."),
("i18n/zh_canonical.json",
 "使用时，将一张「幽深回响」加入抽牌库。回合开始时，对随机敌人造成 8 点伤害，重复 X 次。",
 "使用时，将一张「幽深回响」加入抽牌库。回合开始时，对随机敌人造成 7 点伤害，重复 X 次。"),
("i18n/cards_zh_hant.json",
 "使用時，將一張「幽深迴響」加入抽牌庫。回合開始時，對隨機敵人造成 8 點傷害，重複 X 次。",
 "使用時，將一張「幽深迴響」加入抽牌庫。回合開始時，對隨機敵人造成 7 點傷害，重複 X 次。"),
]
for p, old, new in i18n:
    t, crlf = load(p)
    n = t.count(old)
    if n != 1:
        print("!! %s count=%d" % (p, n))
        sys.exit(1)
    save(p, t.replace(old, new, 1), crlf)
    print("ok", p)

print("PATCHED")
