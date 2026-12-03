extends RefCounted

const BLACKLIST := ["card_played", "kill"]
const DEFERRED := ["random_gained"]
## R716：下半 `note` 里的**时机制** —— 拼装拆掉的只是「上半那个扳机」，下半那句时机是
## **效果自身的结算时点**，不能当描述前缀吞掉（用户口径：「拆掉了使用时板机，剩下应该
## 依然保持回合结束才结算」）。
##   · 黑暗领主 8021 的零件 = 「在本回合结束时回复5点费用」；拼到「攻击后」上时，
##     攻击那一刻只该**记账**，真正加费等到本方回合结束（且按母卡口径优先结算）。
##   · 之前把 note 当纯描述 → 攻击后立刻 +5：卡面写「回合结束」、实际立刻到账，
##     显示与结算打架（正是这一条测试 R567 当年把错口径锁住了）。
##   · 主扳机**本来就是**该时机（`turn_end`）时不另走一遍，当场结算即可。
const NOTE_DEFER := {"在本回合结束时": "turn_end"}

static func defer_of(note: String) -> String:
	## 下半 note 对应的**延后时机**（"" = 纯描述，跟着上半扳机立刻结算）。
	## 判据唯一口：引擎 `_assemble_execute` 与测试都走这一份，不许各写一套。
	return str(NOTE_DEFER.get(note.strip_edges(), ""))
## R589：三条新扳机 ——
##   · `use_after`「使用后」：母卡原文写「使用后」的那批（小精灵 9074 / 巨鼠 9046 /
##     乌鸦 9039 / 斑鸠 9052）。结算时机与 `use` 同处（打出结算完立刻），区别只在卡面文案 ——
##     所以引擎里两者走**同一个分发点**，不另开一条时序（另开会变成「说使用后、实际使用时」）。
##   · `active`「主动发动」：玩家点单位、花掉这次行动（之后横置），每单位在场只能发动一次。
##     规则句见 `TRIGGER_RULES`，与 `can_activate` / `activate` 的实现在同一条口径上。
##   · `lethal`「每次生命降到 0 或更低」：**跨越**判定（扣血前 > 0 且扣血后 <= 0）。
##     超负荷让单位负血留在场上，按「处于」判会每挨一下都再触发一次（忒修斯 9222 的老坑）。
const TRIGGERS := ["use", "use_after", "enter", "death", "upgraded", "turn_end", "turn_start",
	"attack", "attacked", "damaged", "effect_played", "turn_first_play", "after_draw", "action_end",
	"active", "lethal"]
const LABELS := {"use": "使用时", "enter": "入场时", "death": "死亡时", "upgraded": "每次被改造时", "turn_end": "回合结束时", "turn_start": "回合开始时", "attack": "攻击后", "attacked": "被攻击时", "damaged": "受伤后", "effect_played": "使用效果卡后", "turn_first_play": "回合首次使用卡后", "after_draw": "抽牌后", "action_end": "行动结束时",
	"use_after": "使用后", "active": "主动发动", "lethal": "每次生命降到 0 或更低"}
## R589：带**固有规则**的扳机 —— 规则句印在效果后面，且和结算同源：
## `active` 的「之后横置 / 在场只能发动一次」就是 `can_activate` + `activate` 的实现口径。
## 别在卡面另写一份（写了就会和引擎漂移：卡面说只能一次、实际能按两次）。
const TRIGGER_RULES := {"active": "，之后横置。在场只能发动一次。"}

static func valid_effect(fx: Variant) -> bool:
	if not fx is Dictionary or fx.get("type", "") not in CardData.ASSEMBLE_EFFECT_TYPES:
		return false
	# R583：absorb_linked 是「破坏一批卡并把属性加到自身」，没有数值字段。
	if fx.type in ["shield", "taunt", "freeze", "stun", "absorb_linked",
			"fetch_cheapest_ally", "recall_ally_from_discard",
			# R775：fetch_skill（无减费从卡组取技能卡）/ self_destruct（自毁）都无数值字段。
			# R949：paint_ally_random_mech（选一个友方单位变成随机机械之心单位）同样无 value。
			"fetch_skill", "self_destruct", "paint_ally_random_mech"]:
		return true
	if fx.type == "summon":
		return (fx.get("value") is int or fx.get("value") is float) and int(fx.get("value")) > 0
	# R570：`buff_per_energy` 没有 `value` —— 它的数值是「每点剩余费用换多少」，两个分量。
	# 两个都是 0 就等于一个空动作（卡面会印出一句不打折扣的话），判废。
	if fx.type == "buff_per_energy":
		for key: String in ["atk", "hp"]:
			var rv: Variant = fx.get(key, 0)
			if not rv is int and not rv is float:
				return false
			if float(rv) < 0 or float(rv) != int(rv):
				return false
		return int(fx.get("atk", 0)) > 0 or int(fx.get("hp", 0)) > 0
	if not fx.get("value") is int and not fx.get("value") is float:
		return false
	if float(fx.value) < 0 or float(fx.value) != int(fx.value):
		return false
	if fx.type == "damage":
		return fx.get("target", "nearest") in ["nearest", "all", "random"]
	# R584：add_card 带 card_id（目标卡）+ value（数量），两者都必须有效，
	# 否则产物会印出「将0张衍生物加入你的手牌」这种空动作。
	if fx.type == "add_card":
		var ac_id: Variant = fx.get("card_id", 0)
		if not ac_id is int and not ac_id is float:
			return false
		# R585：from 只能是 "deck"（从卡组捞）；别的来源一律判废，避免编出不存在的口径。
		if fx.has("from") and str(fx.get("from", "")) != "deck":
			return false
		# R970：到手后的费用修饰只认这两种写法。写歪了（负费用 / 字符串）判废 ——
		# 否则产物卡面会印出一句根本不生效的「费用为 0」。
		if fx.has("cost"):
			var ac_cost_v: Variant = fx.get("cost")
			if not (ac_cost_v is int or ac_cost_v is float) or int(ac_cost_v) < 0:
				return false
		if fx.has("free_in_hand") and not (fx.get("free_in_hand") is bool):
			return false
		return int(ac_id) > 0 and int(fx.value) >= 1
	# R585：往抽牌库加指定卡（集束炮台入场句）。card_id + value 都必须有效。
	if fx.type == "add_card_to_deck":
		var ad_id: Variant = fx.get("card_id", 0)
		if not ad_id is int and not ad_id is float:
			return false
		return int(ad_id) > 0 and int(fx.value) >= 1
	# R589：「从抽牌库将一张效果卡加入手牌，费用减少 N」。R690 起水元素改用 add_card
	# （抓漩涡），这条动作暂无卡使用，但仍是合法素材。
	# 两个分量都要查：0 张 = 空动作；discount 缺省 0 是合法的（只取牌不减费）。
	if fx.type == "add_effect_from_deck":
		if not fx.get("value") is int and not fx.get("value") is float:
			return false
		var aed_d: Variant = fx.get("discount", 0)
		if not aed_d is int and not aed_d is float:
			return false
		return int(fx.value) >= 1 and int(aed_d) >= 0
	# R569：「加卡 / 减费 / 改造」三个动作的数值必须 ≥1 —— 0 张 / 减 0 费 / 改造 +0
	# 等于一个空动作，卡面却会写出来，玩家会以为自己拿到了东西。
	if fx.type in ["add_random_effect", "hand_discount", "hand_upgrade",
			"buff_per_ally", "damage_per_energy", "draw_random_skill",
			"hand_cost_raise", "add_copy", "buff_allies_atk",
			# R589：减 0 费 / 每张 +0 生命同样是空动作。
			"next_effect_discount", "next_ally_discount",
			"hand_skill_discount", "hp_per_zero_skill",
			# R775：堡垒「每拥有一层改造 +N 生命」—— N 必须 ≥1，否则是空动作。
			"bonus_hp_per_upgrade",
			# R980：聚能机兵「本次对战每用过一张聚能炮击 → +N 力量」—— N 必须 ≥1。
			"buff_per_cannon"]:
		return int(fx.value) >= 1
	return true

static func valid_passive(pv: Variant) -> bool:
	## R568：上半可带**永续段**（`passive`）—— 犀牛「受到伤害减少 1 点，但至少仍要受到 1 点」。
	## 它**没有扳机、永远生效**，所以不能塞进 `effects`（那是跟着扳机结算的）。
	##   · `text`     ：逐字取自原卡 `effect_text` 的描述（测试里有保真锁，编不出来）
	##   · `reduce`   ：可结算的数值部分（减伤点数），缺省 = 0 = 纯描述
	##   · `source_trait`：这条永续来自原卡的哪个 trait（犀牛 9016 = "犀牛"）。
	##     承载体本身就是那张卡时，它的常驻能力已经由 trait 生效，build 会据此把 `reduce`
	##     清零只留文本 —— 否则同一机制被算两次（减 2 而不是 1）。
	if not pv is Dictionary:
		return false
	if not pv.get("text", "") is String:
		return false
	if str(pv.get("text", "")).strip_edges() == "":
		return false
	if not pv.get("source_trait", "") is String:
		return false
	if pv.has("reduce"):
		var rd: Variant = pv.get("reduce")
		if not rd is int and not rd is float:
			return false
		if float(rd) < 0 or float(rd) != int(rd):
			return false
	# R970b：费用类永续段（老虎「弃牌区每个盟友 -1」/ 水元素「场上每张效果卡 -1」）。
	# 倍率必须是**正整数** —— 0 等于一个空动作，卡面却会印出「费用 -0」，直接判废。
	for ck: String in ["cost_per_discard_ally", "cost_per_self_effect"]:
		if pv.has(ck):
			var cv: Variant = pv.get(ck)
			if not cv is int and not cv is float:
				return false
			if float(cv) != int(cv) or int(cv) < 1:
				return false
	return true


static func valid_upper(part: Variant) -> bool:
	## R571：上半半边的合法性 —— 从 `valid_pool` 抽出来的**唯一口**。
	## 组合页去掉「取消组合」之后没有退路，填槽时必须当场判断「这张卡能不能当②」，
	## 判据不许在 UI 里另写一份（另写就会跟 build 判废的口径漂移，玩家被锁死在页面上）。
	## 上半：必须有合法扳机；效果**可以为空**（空钩子，用户口径「上半只有钩子也无所谓」）；
	## `passive` 永续段可选（R568，下半不允许带）。
	if not part is Dictionary:
		return false
	if not part.get("effects", []) is Array:
		return false
	if part.get("trigger", "") not in TRIGGERS:
		return false
	for fx in part.get("effects", []):
		if not valid_effect(fx):
			return false
	# R585：独立入场段不挂主扳机，但每条动作仍要过同一份白名单校验。
	if not part.get("enter_effects", []) is Array:
		return false
	for fx in part.get("enter_effects", []):
		if not valid_effect(fx):
			return false
	# R775：独立回合开始段（幽灵「自己回合开始时自毁」）—— 与入场段同源，不挂主扳机。
	if not part.get("turn_start_effects", []) is Array:
		return false
	for fx in part.get("turn_start_effects", []):
		if not valid_effect(fx):
			return false
	for affix in part.get("extra_affixes", []):
		if not CardData.AFFIX_DEFS.has(str(affix)):
			return false
	if part.has("passive") and not valid_passive(part.get("passive", {})):
		return false
	return true


static func valid_lower(part: Variant) -> bool:
	## R571：下半半边的合法性（与 `valid_upper` 同源共用，理由同上）。
	## R567（用户口径）：「下半不应该是完整效果，需要裁掉上半部分 —— 扳机是在上半的，
	## 不应该也分发到下半」。所以下半**结构上不允许有 trigger**：有就是数据写错了，直接判废。
	## 下半只承载「效果」+ 可选的 `note`（如「在本回合结束时」—— R716 起它**是结算时点**，
	## 见 `NOTE_DEFER` / `defer_of()`，不是纯文案），
	## 且至少要有一条效果 —— 一句效果都没有的下半等于什么都没兑现。
	if not part is Dictionary:
		return false
	if not part.get("effects", []) is Array:
		return false
	if part.has("trigger") or part.has("extra_affixes"):
		return false
	if part.get("effects", []).is_empty():
		return false
	for fx in part.get("effects", []):
		if not valid_effect(fx):
			return false
	if not part.get("note", "") is String:
		return false
	return true


static func valid_pool(upper: Array, lower: Array) -> bool:
	if upper.is_empty() or lower.is_empty():
		return false
	for part in upper:
		if not valid_upper(part):
			return false
	for part in lower:
		if not valid_lower(part):
			return false
	return true

static func effect_text(fx: Dictionary) -> String:
	var n := int(fx.get("value", 0))
	match str(fx.type):
		"draw": return "抽%d张牌" % n
		"buff": return "获得+%d力量/+%d生命" % [n, n]
		"damage":
			var dmg_label := "全体敌人" if fx.get("target", "nearest") == "all" else ("随机敌人" if fx.get("target", "nearest") == "random" else "最近敌人")
			return "对%s造成%d点伤害" % [dmg_label, n]
		"heal": return "回复%d点生命" % n
		"shield": return "获得护盾"
		"taunt": return "获得嘲讽"
		# R583：逐字取自嵌合暴君 8047 的 effect_text（保真锁查两个特征串）。
		"absorb_linked": return "破坏所有与这张卡接通的己方卡，并将那些卡的力量与生命加到这张卡上"
		# R584：逐字对应「将一张「升级」加入你的手牌」/「把一张「聚能炮击」加入手牌」。
		"add_card":
			# R970：母卡原句自带「到手后 0 费」那半句（水元素 9068「其费用变为 0」/
			# 无限装甲 8038「那张牌在手牌里费用为 0」）。产物文案必须照样印出来 ——
			# 少了这半句，卡面写的和实际结算的差一条，玩家看不出这张牌为什么便宜。
			# 两种口径分开写：「本体 0 费」与「只在手牌里 0 费，离手恢复」是两回事。
			var ac_txt := ""
			if str(fx.get("from", "")) == "deck":
				ac_txt = "从抽牌库把%d张「%s」加入手牌" % [maxi(1, n), card_label(int(fx.get("card_id", 0)))]
			else:
				ac_txt = "将%d张「%s」加入你的手牌" % [maxi(1, n), card_label(int(fx.get("card_id", 0)))]
			if bool(fx.get("free_in_hand", false)):
				ac_txt += "，那张牌在手牌里费用为 0"
			elif int(fx.get("cost", -1)) == 0:
				ac_txt += "，其费用变为 0"
			return ac_txt
		"add_card_to_deck": return "将%d张「%s」加入抽牌库" % [maxi(1, n), card_label(int(fx.get("card_id", 0)))]
		# ── R589：七条「母卡已有实现」的动作。文案逐字对着原卡 effect_text 写，
		#    `test_assemble._fx_in_text()` 有保真锁 —— 改这里必须连判据一起改。
		#    小精灵 9074：「使用后，你使用的下一张效果卡费用减少 2」
		"next_effect_discount": return "你使用的下一张效果卡费用减少 %d" % n
		# 斑鸠 9052：「使用后，本回合使用下一个盟友时，费用 -1」
		"next_ally_discount": return "本回合使用下一个盟友时，费用 -%d" % n
		# 「从抽牌库将 N 张效果卡加入手牌，费用减少 X」（R690 起暂无卡使用）
		"add_effect_from_deck": return "从抽牌库将%d张效果卡加入手牌，费用减少 %d" % [
				maxi(1, n), int(fx.get("discount", 0))]
		# 影魔 8007 前半：「手牌中所有技能牌本回合费用 -1」
		"hand_skill_discount": return "手牌中所有技能牌本回合费用 -%d" % n
		# 影魔 8007 后半：「手牌每有一张费用为 0 的技能卡，这张卡获得 +3 生命」
		"hp_per_zero_skill": return "手牌每有一张费用为 0 的技能卡，这张卡获得 +%d 生命" % n
		# 巨鼠 9046：「使用后从抽牌库将一张费用最低的盟友加入手牌」
		"fetch_cheapest_ally": return "从抽牌库将一张费用最低的盟友加入手牌"
		# 乌鸦 9039：「使用后选择弃牌区中一张盟友回到手牌」
		"recall_ally_from_discard": return "选择弃牌区中一张盟友回到手牌"
		"summon": return "召唤%d个%s" % [int(fx.get("count", 1)), card_label(int(fx.get("value", 0)))]
		"upgrade": return "获得改造：+%d力量/+%d生命" % [n, n]
		"energy": return "回复%d点费用" % n
		"knockback": return "将最近敌人击退%d格" % n
		"freeze": return "冰封最近敌人"
		"stun": return "眩晕最近敌人"
		"range": return "攻击距离 +%d" % n
		"purge_curse":
			return "清除你的抽牌库、手牌、弃牌区中的所有诅咒；每清除 1 张，对随机一个敌人造成 %d 点伤害" % n
		"add_random_effect":
			var ae_src := "从抽牌库" if str(fx.get("from", "")) == "deck" else ""
			return "%s随机将%d张效果卡加入你的手牌" % [ae_src, maxi(1, n)]
		"hand_upgrade":
			return "手牌中的盟友获得改造：生命 +%d" % n
		"hand_discount":
			return "随机一张手牌本回合费用 -%d" % n
		# ── R570：六条「母卡已有实现」的动作。文案全部逐字对着原卡写，
		#    改这里之前先回去看那张卡的 effect_text（测试有保真锁，编不出来）。
		"buff_per_ally":
			return "自己场上每有一个其他盟友，获得 +%d 力量" % n
		"buff_per_energy":
			return "剩余费用每有 1 点，这张卡获得 %d 点力量和 %d 点生命" % [
					int(fx.get("atk", 0)), int(fx.get("hp", 0))]
		"damage_per_energy":
			# R845：夜蚀 8062 改成群体伤害后，这条跟着换 —— 文案对着新卡面写。
			return "对所有敌人造成 X 点伤害，X 为自己剩余费用（每 1 点剩余费用造成 %d 点伤害）" % n
		"draw_random_skill":
			return "从抽牌库随机抽取一张技能牌，该卡本回合费用 -%d" % n
		"hand_cost_raise":
			return "本回合手牌中所有卡费用 +%d" % n
		"add_copy":
			return "手牌增加一张此卡的「短暂复制」"
		"buff_allies_atk":
			return "自己场上其他盟友力量 +%d" % n
		# R775：三条新动作。文案逐字对原卡写，保真锁 `_fx_in_text` 有对应分支。
		"bonus_hp_per_upgrade":
			return "每拥有一层改造，这张卡获得 +%d 生命" % n
		"fetch_skill":
			return "从抽牌库将一张随机技能卡加入手牌"
		"draw_if_third":
			# R846：影子猫 8006 的下半句。3 = GameEngine.SHADOW_CAT_NEED（这里不能 preload
			# 引擎，静态类会成环）—— 改常量时连这里一起改，`_test_r846` 有对应源码锁。
			return "若本回合已经使用过 3 张其他卡，抽%d张牌" % n
		"self_destruct":
			return "这张卡破坏"
		# R949：涂装机器人 8080 的下半句 —— 逐字对原卡 `effect_text`，只裁掉「入场时，」那半句
		#   （扳机由上半提供，下半不印时机）。`_fx_in_text` 有对应保真判据。
		"paint_ally_random_mech":
			return "选场上其他一个友方单位：将其变成随机机械之心单位"
		# R980：聚能机兵 8073 的下半句 —— 逐字对原卡 `effect_text`，只裁掉「入场时，」
		#   那半句（扳机由上半提供）。`_fx_in_text` 有对应保真判据。
		"buff_per_cannon":
			return "本次对战中你每使用过一张「聚能炮击」，这张卡获得 +%d 力量" % n
	return ""


static var _card_name_cache: Dictionary = {}

static func card_label(card_id: int) -> String:
	if not _card_name_cache.has(card_id):
		var repo := CardRepo.load_json()
		var c := repo.get_card(card_id)
		_card_name_cache[card_id] = c.card_name if c != null else "衍生物"
	return str(_card_name_cache[card_id])

static func effects_text(fx_list: Array) -> String:
	var texts: Array[String] = []
	for fx in fx_list:
		texts.append(effect_text(fx))
	return "，".join(texts)


static func body_text(part: Dictionary) -> String:
	## 只出「效果本身」，**永远不带扳机**（下半槽位用它 —— 扳机由上半那张卡提供）。
	## R567：用户口径「下半不应该是完整效果，需要裁掉上半部分」。这里不再有任何
	## 「跨时机就补扳机前缀」的分支 —— 那种补法会让下半重新变成整句，
	## 而且产物卡面写 A 时机、实际按 B 时机结算，显示与结算必然打架。
	## `note` 是**效果自身的结算时点**（如黑暗领主的「在本回合结束时」，R716 起由引擎
	## 延后到那一刻结算，见 `defer_of()`），不是上半的扳机，也不带冒号。
	var body := effects_text(part.get("effects", []))
	return str(part.get("note", "")) + body


static func assembled_text(asm: Dictionary) -> String:
	## 组合卡的效果文本 = 独立段（入场 / 永续，不跟扳机）+ **一个扳机** + 上半效果 + 下半效果。
	## 上半可以是**空钩子**（只提供扳机、没有效果，用户口径「上半只有钩子也无所谓」）。
	## 下半的 `lower_note` 是**结算时点**（黑暗领主 =「在本回合结束时获得5点费用」；
	## R716 起引擎按 `defer_of()` 延后到那一刻，主扳机那一刻只记账）。
	var t := str(asm.get("trigger", ""))
	var s1 := effects_text(asm.get("effects", []))
	var s2 := str(asm.get("lower_note", "")) + effects_text(asm.get("lower_effects", []))
	var out := ""
	if s1 != "":
		out = s1
	if s2 != "":
		out = s2 if out == "" else (out + "。" + s2)
	var pv := str((asm.get("passive", {}) as Dictionary).get("text", ""))
	# R585：上半的独立入场段 —— 不挂主扳机，印在最前面（原卡语序：入场句 → 钩子句）。
	var es := effects_text(asm.get("enter_effects", []))
	if es != "":
		es = "入场时，" + es + "。"
	# R775：独立回合开始段（幽灵自毁）—— 印在入场段之后、主扳机之前。
	var ts := effects_text(asm.get("turn_start_effects", []))
	if ts != "":
		ts = "自己回合开始时，" + ts + "。"
	var head := pv + es + ts
	# R568 / R585：只有永续段、入场段而没有扳机效果时，产物文本就是那半句（不硬凑空冒号）。
	if out == "":
		return head
	# R589：扳机的固有规则句（目前只有 `active`）跟着产物一起印 —— 卡面写了才敢这么结算。
	var one := str(LABELS.get(t, "")) + "：" + out + str(TRIGGER_RULES.get(t, ""))
	return head + one if head != "" else one


static func passive_text(part: Dictionary) -> String:
	## 上半永续段的描述文本（没有就是空串）。
	var pv: Dictionary = part.get("passive", {}) if part.get("passive", {}) is Dictionary else {}
	return str(pv.get("text", ""))


static func fragment_text(part: Dictionary) -> String:
	## 上半槽的文案 = 永续段 + 扳机 + 效果。
	## R568：犀牛的「受到伤害减少 1 点，但至少仍要受到 1 点」没有扳机、永远生效，
	## 印在扳机**前面**（原卡也是这个语序）。永续句自带句号，不再补分隔符。
	var texts: Array[String] = []
	for fx in part.get("effects", []):
		texts.append(effect_text(fx))
	var prefix := str(LABELS.get(part.get("trigger", ""), ""))
	var body := (prefix + "：" if prefix != "" else "") + "，".join(texts)
	# R585：独立入场段印在扳机前面（原卡语序），不跟着扳机结算。
	var es := effects_text(part.get("enter_effects", []))
	if es != "":
		body = "入场时，" + es + "。" + body
	# R775：独立回合开始段印在入场段之后、主扳机之前（原卡语序）。
	var ts := effects_text(part.get("turn_start_effects", []))
	if ts != "":
		body = "自己回合开始时，" + ts + "。" + body
	var pv := passive_text(part)
	if pv != "":
		return pv + body
	return body

static func build(base: CardData, upper: Dictionary, lower: Dictionary, reverse: bool = false) -> CardData:
	if not valid_pool([upper], [lower]):
		return null
	var result := CardData.from_dict(base.to_dict())
	# ── R637：属性槽**只给身材与外观**，不给效果 ──
	# 用户实测：赤狐 9034 当第①张 → 产物上场又「从卡组取一张技能牌，本回合费用 -1」。
	# 根因是产物从 `base.to_dict()` 整份复制：id / traits / 各种效果字段全带了过来，
	# 引擎里按 `card.id` 派发的那一整套母卡入场效果照旧命中。
	# 产物 = 身材（费用/攻/血/程/速）+ 卡名卡图 + 种类/职业 + `assemble` 那一段；
	# `art_id` 只给卡面取图 / 染色基准用，不参与任何结算。
	result.art_id = base.id
	result.id = 0
	# R637：产物印记在生成口就打上（`CardData.from_dict` 的旧存档兜底靠它认「这是产物」）。
	result.combine_mark = true
	result.strip_inherited_effects()
	var first: Dictionary = lower if reverse else upper
	var second: Dictionary = upper if reverse else lower
	# R567：产物只有**一个扳机** —— 就是上半那张卡的（valid_pool 保证上半一定有）。下半的
	# 效果挂在同一个扳机上一起结算，`note` 只影响文案，不改变触发时机。
	var pv: Dictionary = {}
	if upper.get("passive", {}) is Dictionary:
		pv = (upper.get("passive", {}) as Dictionary).duplicate(true)
	# R568：承载体本身就是那张卡（犀牛做第①张）时，它的常驻减伤**已经由 traits 生效**，
	# 这里把 `reduce` 清零、只留文本 —— 否则同一机制被算两次（减 2 而不是 1）。
	var src_trait := str(pv.get("source_trait", ""))
	if src_trait != "" and base != null and base.traits.has(src_trait):
		pv.erase("reduce")
	result.assemble = {
		"trigger": str(upper.get("trigger", "")),
		"effects": (first.get("effects", []) as Array).duplicate(true),
		"lower_effects": (second.get("effects", []) as Array).duplicate(true),
		"lower_note": str(second.get("note", "")),
		"passive": pv,
		"extra_affixes": (first.get("extra_affixes", []) as Array).duplicate(true),
		# R585：独立入场段只来自上半（reverse 时也不跟着换），不挂主扳机。
		"enter_effects": (upper.get("enter_effects", []) as Array).duplicate(true),
		# R775：独立回合开始段（幽灵自毁）—— 同样只来自上半，不挂主扳机。
		"turn_start_effects": (upper.get("turn_start_effects", []) as Array).duplicate(true),
	}
	for affix in result.assemble.extra_affixes:
		result.add_affix(str(affix))
	result.effect_text = assembled_text(result.assemble)
	return result
