# -*- coding: utf-8 -*-
"""R1009：魔像术 9079 —— 减费「本回合 -1」改「本局 -1」，并新增「保存」。

改动面：
  1) cards.json            9079 effect_text 改口径 + 加 affixes: ["保存"]
  2) field_state.gd        新增 golem_cut_turn（回合号幂等表）
  3) game_engine.gd        _spell_play_tick 改记 card_discount；新增 _golem_cut_this_turn；
                           _migrate_card_state 搬家；若干注释同步
  4) test_engine.gd        断言改口径 + 新增「换回合不减回 / 下一回合再 -1 / 保存」
  5) i18n 六语             effect_text 同步
"""
import io, os, sys, json

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

def load(p):
    raw = open(p, "rb").read()
    crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
    txt = raw.decode("utf-8")
    if crlf:
        txt = txt.replace("\r\n", "\n")   # 锚点一律按 LF 写
    return txt, crlf

def save(p, txt, crlf):
    if crlf:
        txt = txt.replace("\r\n", "\n").replace("\n", "\r\n")
    open(p, "wb").write(txt.encode("utf-8"))

def rep(p, pairs):
    txt, crlf = load(p)
    for old, new in pairs:
        n = txt.count(old)
        if n != 1:
            print("!! %s : count=%d for chunk starting %r" % (p, n, old[:70]))
            sys.exit(1)
        txt = txt.replace(old, new, 1)
    save(p, txt, crlf)
    print("ok", p, "chunks", len(pairs))

# ---------------------------------------------------------------- 1) cards.json
rep("cards.json", [
(
'''      "traits": [
        "魔像"
      ],
      "effect_text": "在己方半场召唤一个魔像。每回合第一次使用技能卡时，手牌的这张卡本回合费用 -1。",''',
'''      "traits": [
        "魔像"
      ],
      "affixes": [
        "保存"
      ],
      "effect_text": "在己方半场召唤一个魔像。每回合第一次使用技能卡时，手牌的这张卡本局费用 -1。",'''
),
])

# ------------------------------------------------------------ 2) field_state.gd
rep("scripts/field_state.gd", [
(
'var turn_card_discount := {}    # CardData -> int：本回合这张**手卡**费用 -N（魔像术 9079；回合结束清空）',
'''var turn_card_discount := {}    # CardData -> int：本回合这张**手卡**费用 -N（影魔 8007 / 报废 8071 等；回合结束清空）
## R1009：魔像术（9079）「每回合第一次用技能卡 → 本局 -1」的**幂等表**。
## CardData -> int = 上次触发时的**己方回合号**（读 `state.self_turn_no`）。
## ⚠️ 减费本身记 `card_discount`（本场一直累减、回合结束不清）；本表只管
##    「这一回合触发过没有」，所以不参与 `cost_of` 的计算。
## ⚠️ 用回合号幂等而不是「回合结束清零」：续档 / 演示重放丢钩子也不会多送一次
##    （口径同 `haste_pick_turn_self` / 传承记忆 `legacy_turn`）。
var golem_cut_turn := {}'''
),
])

# ----------------------------------------------------------- 3) game_engine.gd
rep("scripts/game_engine.gd", [
# 3a 常量注释
(
'# 魔像术（9079 技能）：在己方半场召唤魔像；每用一张技能，手卡里这张本回合 -1。',
'''# 魔像术（9079 技能，R1009）：在己方半场召唤魔像；每回合**第一次**用技能卡，手卡里这张
# **本局 -1**（记 `card_discount`，本场累减、回合结束不清）；卡本身带「保存」。
# ⚠️ R1009 之前是「本回合 -1」（`turn_card_discount`，回合结束随表清空）—— 别改回去。'''
),
# 3b _spell_play_tick 说明
(
'''	##   * 魔像术 9079：每用一张技能卡本回合 -1（回合结束清空）—— 与伤害段数**无关**，
	##     它自己召唤不造成伤害，也照样 -1。''',
'''	##   * 魔像术 9079（R1009）：每回合**第一次**用技能卡 → 本局 -1（记 `card_discount`，
	##     本场战斗内一直累减、不随回合清空）—— 与伤害段数**无关**，
	##     它自己召唤不造成伤害，也照样 -1。'''
),
# 3c 写入逻辑
(
'''		# R624：魔像术本回合**只减一次**（第二张技能不再往上叠），与「同一张卡一回合一次」同口径。
		if c.id == GOLEM_SPELL_ID and not _turn_discount_taken(c):
			state.turn_card_discount[c] = int(state.turn_card_discount.get(c, 0)) + 1''',
'''		# R1009（店长口径）：「本回合 -1」→「本局 -1」。减费改记实例级 `card_discount`
		#（本场一直累加、回合结束不清 —— 与陨石术 9077 / La 9282 同一条路）。
		# R624 的「一回合只减一次」保留，判据换成 `golem_cut_turn`（按己方回合号幂等）。
		# ⚠️ 别再用 `_turn_discount_taken()` —— 它读的是 turn 表，本卡已不再往里写。
		if c.id == GOLEM_SPELL_ID and not _golem_cut_this_turn(c):
			state.golem_cut_turn[c] = state.self_turn_no
			state.card_discount[c] = int(state.card_discount.get(c, 0)) + 1'''
),
# 3d 搬家
(
'''	_move_key(state.turn_card_discount, old_card, new_card)
	var tk: int = state.turn_keep.find(old_card)''',
'''	_move_key(state.turn_card_discount, old_card, new_card)
	_move_key(state.golem_cut_turn, old_card, new_card)   # R1009 魔像术的「本回合触发过」标记
	var tk: int = state.turn_keep.find(old_card)'''
),
# 3e 回合结束清空处说明
(
'''		# 魔像术（9079）的本回合手卡减费同样只在当回合有效
		if not state.turn_card_discount.is_empty():''',
'''		# ⚠️ 魔像术（9079）自 R1009 起改「本局 -1」，**不再进这张表**（走 card_discount）；
		# 这张表现在只服务影魔 8007 / 报废 8071 / 取牌类，照旧清空。
		if not state.turn_card_discount.is_empty():'''
),
# 3f _turn_instance_discount 注释
(
'''	## 本回合这张**手卡**的减费（魔像术 9079：每用一张技能 -1；我方回合结束清空）。''',
'''	## 本回合这张**手卡**的减费（影魔 8007 / 报废 8071 / 取牌类；我方回合结束清空）。
	## ⚠️ 魔像术 9079 自 R1009 起改「本局 -1」，已搬去 `card_discount`，不在本表。'''
),
# 3g _turn_discount_taken 列表
(
'	##   * `turn_card_discount` —— 魔像术 9079 / 影魔 8007 / 报废 8071 / 取牌类；',
'	##   * `turn_card_discount` —— 影魔 8007 / 报废 8071 / 取牌类（魔像术 9079 R1009 已搬走）；'
),
# 3h 新增判据函数（挂在 _turn_instance_discount 之后）
(
'''func _turn_discount_taken(card: CardData) -> bool:''',
'''func _golem_cut_this_turn(card: CardData) -> bool:
	## R1009 魔像术（9079）：「每回合第一次用技能卡」的幂等判据。
	## 减费本身是**本局累减**（`state.card_discount`），但触发仍限每回合一次 ——
	## 所以另用 `golem_cut_turn` 记「上次触发时的己方回合号」。
	## ⚠️ 按回合号而不是「回合结束清零」：续档 / 演示重放丢钩子也不会多送一次
	##    （口径同 `haste_pick_turn_self` / 传承记忆 `legacy_turn`）。
	if card == null:
		return false
	return int(state.golem_cut_turn.get(card, -1)) == state.self_turn_no


func _turn_discount_taken(card: CardData) -> bool:'''
),
])

# ----------------------------------------------------------- 4) test_engine.gd
rep("scripts/test_engine.gd", [
(
'''	mv_e.use_spell(1, null)

	check(mv_e.cost_of(mv_e.state.hand[0]) == 3, "魔像术：本回合用过 1 张技能 → 3 费")''',
'''	var gs_c: CardData = mv_e.state.hand[0]

	mv_e.use_spell(1, null)

	check(mv_e.cost_of(gs_c) == 3, "魔像术：本回合用过 1 张技能 → 3 费")'''
),
(
'''	check(mv_e.cost_of(mv_e.state.hand[0]) == 3,

			"R624：魔像术用过 2 张技能仍是 3 费（同一张卡一回合只减一次）")

	check(mv_e.state.turn_card_discount.size() == 1 and mv_e.state.card_discount.is_empty(),

			"魔像术：减费记在「本回合减费」表（不污染永久表）")

	mv_e.state.energy = 20

	mv_e.end_turn()

	check(mv_e.state.turn_card_discount.is_empty(), "魔像术：回合结束后本回合减费清空")''',
'''	check(mv_e.cost_of(gs_c) == 3,

			"R624：魔像术用过 2 张技能仍是 3 费（同一张卡一回合只减一次）")

	# R1009：减费从「本回合」改「本局」—— 记 card_discount，回合表一行都不写。
	check(mv_e.state.turn_card_discount.is_empty()
			and int(mv_e.state.card_discount.get(gs_c, 0)) == 1,

			"R1009：魔像术减费记「本局」实例表（card_discount），回合表不写")

	check(gs_c.has_affix("保存"), "R1009：魔像术自带「保存」")

	mv_e.state.energy = 20

	mv_e.end_turn(true)   # 跳过敌方，立刻回到新的我方回合（不跑 AI 干扰手牌）

	check(mv_e.state.hand.has(gs_c), "R1009：带「保存」→ 回合结束仍在手牌")

	check(mv_e.cost_of(gs_c) == 3, "R1009：换回合后仍 3 费（本局减费不清回原价）")

	mv_e.state.energy = 20

	mv_e.state.hand.append(repo.get_card(8002))

	mv_e.use_spell(mv_e.state.hand.size() - 1, null)

	check(mv_e.cost_of(gs_c) == 2, "R1009：新回合第一次用技能 → 再 -1（累计本局 -2）")'''
),
])

# --------------------------------------------------------------- 5) i18n 六语
i18n_new = {
    "i18n/cards_en.json": "Summon a Golem in your half of the field. The first time you use a Skill card each turn, this card in your Hand costs 1 less this battle.",
    "i18n/cards_ja.json": "自陣にゴーレムを1体召喚する。毎ターン最初にスキルカードを使用した時、手札にあるこのカードはこの戦闘中コスト-1。",
    "i18n/cards_es.json": "Invoca un Gólem en tu mitad del campo. La primera vez que uses una carta de Habilidad cada turno, esta carta de la mano cuesta 1 menos este combate.",
    "i18n/cards_ru.json": "Призвать голема на свою половину поля. При первом розыгрыше навыка за ход стоимость этой карты в руке снижена на 1 до конца партии.",
    "i18n/cards_pt.json": "Invoque um Golem na sua metade do campo. Ao usar a primeira Habilidade de cada turno, esta carta recebe Custo -1 nesta partida se estiver na Mão.",
    "i18n/zh_canonical.json": "在己方半场召唤一个魔像。每回合第一次使用技能卡时，手牌的这张卡本局费用 -1。",
    "i18n/cards_zh_hant.json": "在己方半場召喚一個魔像。每回合第一次使用技能卡時，手牌的這張卡本局費用 -1。",
}
old_texts = {
    "i18n/cards_en.json": "this card in your Hand costs -1 this turn.",
    "i18n/cards_ja.json": "このカードはこのターン、コスト-1。",
    "i18n/cards_es.json": "cuesta -1 este turno.",
    "i18n/cards_ru.json": "стоимость этой карты в руке -1 до конца хода.",
    "i18n/cards_pt.json": "Custo -1 neste turno se estiver na Mão.",
    "i18n/zh_canonical.json": "手牌的这张卡本回合费用 -1。",
    "i18n/cards_zh_hant.json": "手牌的這張卡本回合費用 -1。",
}
for p, new in i18n_new.items():
    txt, crlf = load(p)
    old = old_texts[p]
    if txt.count(old) != 1:
        print("!! %s count=%d" % (p, txt.count(old)))
        sys.exit(1)
    txt = txt.replace(old, new, 1)
    save(p, txt, crlf)
    print("ok", p)

print("\nALL PATCHED")
