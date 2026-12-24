class_name GameLevels
extends RefCounted
## 内置关卡（肉鸽版）：「鸭子骑士来袭」——
## 我方用初始卡组（12 张），敌方前排左右各一只鸭子骑士（AI 控制推进）。
##
## 教程系统与多关卡暂时移除；教程引导条相关常量保留，
## battle_scene 的 dormant 代码仍引用它们（tutorial 数组为空即不触发）。
## 未来肉鸽波次模式将替换 builtin_levels。
##
## 标识（key）：每个关卡都带 `"key"` —— **稳定的 ASCII 标识**，与关卡名解耦
## （关卡改名不影响它）。用途：按关卡替换的素材槽位名，例如战斗背景
## `assets/ui/battle_bg_<key>.png`（见 GameLevels.bg_key / UiAssets.battle_bg_name）。
##
## 分层（layer）：每个关卡都带 `"layer"` 字段，标明它属于哪一层。
## 地图只会从「本层内容池」里抽关（见 levels_of_tier / normal_pool 等），
## 内容池由 GameLayers.content_layers 决定：第一层 = [1]（只用第一层关卡），
## 第二层 = [2]（只用第二层关卡，不再混用第一层）。

const CUE_OWN_HALF := "own_half"    # 闪烁我方半场
const CUE_HAND := "hand"            # 闪烁手牌区
const CUE_COST := "cost_zone"       # （旧费用区提示，保留常量兼容）
const CUE_PLAY := "play"            # 闪烁手牌（挑一张可出的）+ 目标空格
const CUE_UNIT := "unit"            # 闪烁某个战场单位
const CUE_TAPPED := "tapped"        # 闪烁横置的我方单位
const CUE_FORT := "own_fort"        # 闪烁我方工事
const CUE_SPELL := "spell"          # 闪烁手牌里的法术
const CUE_NEXT := "btn_next"        # 闪烁引导条「下一步」按钮
const CUE_END := "btn_end"          # 闪烁「回合结束」按钮

const _DUMMY_ID := 9101
const _DUMMY_HEALTH := 4

# ---- 关卡分级 ----
const TIER_NORMAL_EASY := 0    # 普通敌人-简单
const TIER_NORMAL_HARD := 1    # 普通敌人-困难
const TIER_ELITE_EASY := 2     # 精英敌人-简单
const TIER_ELITE_HARD := 3     # 精英敌人-困难
const TIER_BOSS := 4           # Boss
const TIER_NAMES: Array[String] = [
	"普通敌人-简单", "普通敌人-困难", "精英敌人-简单", "精英敌人-困难", "Boss",
]


static func tier_name(tier: int) -> String:
	var idx := clampi(tier, 0, TIER_NAMES.size() - 1)
	var keys := ["TIER_NORMAL_EASY", "TIER_NORMAL_HARD", "TIER_ELITE_EASY", "TIER_ELITE_HARD", "TIER_BOSS"]
	return GameI18n.ui("battle", keys[idx], TIER_NAMES[idx])


static func display_name(lvl: Dictionary) -> String:
	## 显示层按稳定 key 翻译；内部关卡名、AI 与存档字段仍保留权威中文。
	var fallback := str(lvl.get("name", ""))
	var key := str(lvl.get("key", "")).strip_edges().to_upper()
	return GameI18n.ui("battle", "LEVEL_" + key, fallback) if key != "" else fallback


# ---- 敌方 HP：关卡基准值 + 精英 +10 / Boss +20，最后整体 ×2 ----
const ENEMY_HP_ELITE_BONUS := 10
const ENEMY_HP_BOSS_BONUS := 20
const ENEMY_HP_MULTIPLIER := 2


static func enemy_hp_of(lvl: Dictionary) -> int:
	## 关卡实际敌方 HP：基准值（关卡里写的 enemy_hp）+ 精英 +10 / Boss +20，再 ×2。
	## 30 → 普通 60 / 精英 80 / Boss 100。
	var base := int(lvl.get("enemy_hp", 30))
	var bonus := 0
	match int(lvl.get("tier", -1)):
		TIER_ELITE_EASY, TIER_ELITE_HARD:
			bonus = ENEMY_HP_ELITE_BONUS
		TIER_BOSS:
			bonus = ENEMY_HP_BOSS_BONUS
	return (base + bonus) * ENEMY_HP_MULTIPLIER


static func level_names() -> Array[String]:
	## 选关菜单显示名：【分级】关卡名（按分级顺序排列）。
	var out: Array[String] = []
	var lvls := builtin_levels()
	for lvl in lvls:
		out.append("【%s】%s" % [tier_name(int(lvl["tier"])), display_name(lvl)])
	return out


static func builtin_levels() -> Array:
	## 按分级从低到高：普通简单×7（第一层 4 + 第二层 3；R935 百眼动员上调）→ 普通困难×11（第一层 4 + 第二层 7；
	##   R758 计量工坊进二层）→
	## 精英简单×9（第一层 3 + 第二层 6；R937 喷气突袭进二层；R449 哈气骑士团下调一层；R502 执法者的审判进二层；
	##   R506 阿斯克勒庇厄斯的试炼由精英困难下调到精英简单；R541 普罗诺亚之影进二层）→
	## 精英困难×7（第一层 3 + 第二层 4；R506 母舰空袭由精英简单上调到精英困难；
	##   R722 巨炮防线由普通困难上调到精英困难）→
	## Boss×7（第一层 3 + 第二层 3 + 第三层 1）。合计 43 关（R937 喷气突袭 +1、R936 重锤阵线 +1；R758 计量工坊进二层普通困难；
	##   R541 普罗诺亚之影进二层精英简单；
	## R539 巨炮防线进二层；R722 档位由普通困难上调到**精英困难**；
	## R525 叛逃机械进第二层 Boss；
	## R174 百眼动员进第二层普通简单（**R935 上调普通困难**）；
	## R340 永夜鸭群进第一层精英困难；**R356 启示者进第三层**；R451 母舰空袭进第二层精英池；
	## **R502 执法者的审判进第二层精英简单**；**R506 母舰空袭 ↔ 阿斯克勒庇厄斯的试炼互换档位**）。
	## R1049：第二层「赫尔墨斯的试炼」（原精英困难）↔「废料场」（原普通困难）互换档位；各档总数不变。
	## 地图节点从「本层内容池」的对应分级池随机抽关（见 normal_pool / elite_pool / boss_level）。
	return [_encounter(), _familiars(), _archer_knight(), _blaze_pack(),
			_frost_line(), _assembly_line(), _mass_anvil(), _argos_mobilize(),
			_hammer_line(),
		_knight_charge(), _egg_pitcher(), _wizard(), _white_mage_guard(), _night_ducks(),
			_sun_forge(), _hecaton(), _undead_legion(), _twin_cannon(),
			_metrology_works(),
			_laser_line(),
		_captain(), _duck_kiln(), _breath_charge(), _hermes(), _dragon_nest(),
			_enforcer_judgement(), _asclepius(), _pronoia_shadow(), _jet_raid(),
		_captain_wizard(), _legion(), _mech_giant(), _steel_fortress(), _mothership_air_raid(),
		_boss_dragon(), _boss_demon_duck(), _boss_duck_darkside(),
			_mech_duck_boss(), _hephaestus(), _defector_machine(), _scrapyard(),
			_eternal_night(),
			_boss_revelator()]


static func cave_level() -> Dictionary:
	## R467：洞穴 —— **事件专属关卡**（第 38 关，但**不进 `builtin_levels()`**）。
	## 只有「洞穴」事件选「探索」才进这一关，地图的普通 / 精英 / Boss 池永远摇不到它，
	## 所以关卡统计、`all_keys()`、按层内容池的既有口径一字不动。
	##
	## 枭熊（9214）：10 攻 / 100 血 / 程 0 / 速 0。
	##   * **程 0 = 不能进行常规攻击** —— 卡面射程 0 时 `attack_targets` / `hp_targets`
	##     本来就是空的，不需要再加闸门（这是本作既有的「程 0」语义）；
	##   * 它的全部威胁来自「跳跃 + 落地重击」（引擎 `_leap`）：跳到任意空格（含原地），
	##     对落点四邻的**敌方**单位各造成等同于力量的伤害；
	##   * 关卡效果卡「枭熊之怒」9212：半血以上受伤 -1，半血及以下获得践踏。
	## 奖励：传说卡「枭熊」9213（`reward_cards` → 胜利后的奖励页**固定**只给这一张）。
	return {
		"name": "洞穴",
		"key": "cave_owlbear",
		"tier": TIER_ELITE_EASY,
		# R1017：事件已挪到第一层（`GameLayers.LAYERS[1]`）→ 关卡层号跟着走，免得
		# 「一层遇到的事件、关卡却自称二层」。关卡只由事件开、不进内容池，层号仅作元数据。
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		# R468：敌方总血条走 `enemy_hp_of()` = (base + 精英 10) × 2，写 30 只有 80 ——
		# 比枭熊自己的 100 血还少。**打场上的单位不扣这条血条**（只有直击后排 HP 才扣），
		# 所以 80 会让玩家靠攻程 3 直击后排 HP绕过这场硬仗、枭熊还站着就判胜。
		# 50 → (50+10)×2 = 120 > 100：两条路都得真打满 100 点才通关。
		"enemy_hp": 50,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9214, "枭熊", 10, 110, 0, 0, Vector2i(1, 1)],
		],
		"enemy_effects": [9212],
		"reward_cards": [9213],
		"event_only": true,
		"tutorial": [],
	}


static func layer_of(level: Dictionary) -> int:
	## 关卡所属层（未标 layer 的关卡按第一层处理）。
	return int(level.get("layer", GameLayers.LAYER_DEFAULT))


static func bg_key(level: Dictionary) -> String:
	## 该关卡专属战斗背景的槽位名（`assets/ui/battle_bg_<key>.png` 里的那段 key）。
	## 没标 key 的关卡返回空串 → 取图会直接退到「当层背景」。
	return str(level.get("key", ""))


static func level_by_key(key: String) -> Dictionary:
	## 按**稳定标识**取内置关卡（R856）。
	## 给「我明确知道要哪一关」的调用方用 —— 别写 `builtin_levels()[13]` 这种下标：
	## R856 往第一层普通困难插了一关「鸭蛋投手」，百臂工场就从 13 漂到 14，
	## 冒烟测试当场变红（读到的是太阳熔炉的编成）。
	## 找不到返回空字典（调用方自己判 `is_empty()`）。
	for lvl in builtin_levels():
		if str(lvl.get("key", "")) == key:
			return lvl
	return {}


static func all_keys() -> Array[String]:
	## 所有关卡的 key（测试用：查空、查重、查字符集）。
	var out: Array[String] = []
	for lvl in builtin_levels():
		out.append(bg_key(lvl))
	return out


static func levels_of_layer(layer: int) -> Array[Dictionary]:
	## 取属于该层的所有关卡（保持 builtin_levels 顺序）。
	var out: Array[Dictionary] = []
	for lvl in builtin_levels():
		if layer_of(lvl) == layer:
			out.append(lvl)
	return out


static func levels_of_tier(tiers: Array, layer := GameLayers.LAYER_DEFAULT) -> Array[Dictionary]:
	## 取「属于本层内容池」且分级在 tiers 内的所有关卡（保持 builtin_levels 顺序）。
	## 内容池由 GameLayers.content_layers 决定：第二层是 [2]（只用第二层的关卡），
	## 所以第二层的地图只会抽到第二层的专属关卡，不会串到第一层。
	var content := GameLayers.content_layers(layer)
	var out: Array[Dictionary] = []
	for lvl in builtin_levels():
		if content.has(layer_of(lvl)) and int(lvl["tier"]) in tiers:
			out.append(lvl)
	return out


static func normal_pool(layer := GameLayers.LAYER_DEFAULT) -> Array[Dictionary]:
	## 该层普通战斗节点的关卡池（普通敌人-简单/困难）。
	return levels_of_tier([TIER_NORMAL_EASY, TIER_NORMAL_HARD], layer)


static func elite_pool(layer := GameLayers.LAYER_DEFAULT) -> Array[Dictionary]:
	## 该层精英战斗节点的关卡池（精英敌人-简单/困难）。
	return levels_of_tier([TIER_ELITE_EASY, TIER_ELITE_HARD], layer)


static func third_elite_pool() -> Array[Dictionary]:
	## R506b：第三层（5 格直道）的精英节点**只从第二层·精英困难池**抽。
	## 三层没有自己的精英关（本层唯一的关卡是 Boss 启示者），直道第 2 格就是
	## 「进 Boss 前的最后一场硬仗」—— 只该是最硬那档，不该摇到二层的精英简单。
	## 与 `elite_pool(LAYER_THREE)` 的区别：后者按 `content_layers [2, 3]` 摊开第二层
	## **全部** 9 关（简单 4 + 困难 5）；这里收窄到困难 5 关
	## （机甲巨兵 / 钢铁要塞 / 母舰空袭 / R722 巨炮防线 / **R778 计量工坊**），
	## 且不随巧克力强弱判定变化（R778 起精英强弱看当前巧克力）。
	return levels_of_tier([TIER_ELITE_HARD], GameLayers.LAYER_TWO)


static func boss_level(layer := GameLayers.LAYER_DEFAULT) -> Dictionary:
	## 该层 Boss 关：**优先本层专属 Boss**（layer 与关卡自身 layer 匹配），
	## 没有才用内容池里的 Boss（内容池已按层隔离，正常不会抽到别的层的 Boss），
	## 再没有就退回任意 Boss 关。
	##注意：同一层有**多个** Boss 时本函数只返回第一个（确定性的「兜底/默认」）——
	##   真正的随机由 RunState 在开局时从 boss_pool 里摇一次并存在 boss_pick，
	##   地图名牌与实际进入都读那一份，保证「地图上写的就是真会遇到的那只」。
	var pool := levels_of_tier([TIER_BOSS], layer)
	for lvl in pool:
		if layer_of(lvl) == layer:
			return lvl
	if not pool.is_empty():
		return pool[0]
	pool = levels_of_tier([TIER_BOSS])
	return pool[0] if not pool.is_empty() else builtin_levels().back()


static func boss_pool(layer := GameLayers.LAYER_DEFAULT) -> Array[Dictionary]:
	## 该层**所有**可选的 Boss 关卡（按 builtin_levels 顺序）。给RunState 摇 Boss 用。
	##层内专属优先；本层没有专属 Boss 时才用内容池里的。
	var pool := levels_of_tier([TIER_BOSS], layer)
	var own: Array[Dictionary] = []
	for lvl in pool:
		if layer_of(lvl) == layer:
			own.append(lvl)
	if not own.is_empty():
		return own
	return pool


static func deck_for(deck_key: String, repo: CardRepo) -> Array[CardData]:
	## 目前所有关卡都用初始卡组（deck_key == "starter"）。
	return repo.starter_deck()


static func extra_cards(_repo: CardRepo) -> Array[CardData]:
	## 肉鸽版没有教程专属卡。
	return []


static func unit_range_bonus(e: Array) -> int:
	## R366：编成元组**第 8 项**（可选字典）= 这一关单独给该单位的加成。
	## 当前只认 `{"range_bonus": N}` —— 百臂工场把两座量产型赫利俄斯的程 1 提到 2。
	## ⚠️ 元组前六项只是「文档 + 卡库缺卡时的兜底」：卡库里有定义时 `load_level` 一律读
	##    卡库那份（`repo.get_card()` 命中就直接用）。所以**想只加强某一关的某一只，
	##    只能走这里** —— 改 cards.json 会让三关（百臂工场 / 量产流水线 / 百眼动员）一起变。
	if e.size() < 8 or not (e[7] is Dictionary):
		return 0
	return int((e[7] as Dictionary).get("range_bonus", 0))


static func with_unit_override(card: CardData, e: Array) -> CardData:
	## R366：把编成加成套到**副本**上。`card` 本身绝不被修改（返回新实例或原样返回）。
	## ⚠️ 必须复制：卡库命中时传进来的就是 `repo.get_card()` 的**原卡**，`place()` 也直接
	##    引用它 —— 就地 `attack_range += 1` 会把加强烙进卡库（图鉴 / 另外两关跟着变，
	##    而且当局结束也不会还原）。与 R325 `RunState.scaled_enemy_card` 同一条纪律。
	var bonus := unit_range_bonus(e)
	# R952 曾加过 `"power"` / `"health"` **绝对覆盖**（让同一张卡跨关不同数值）；
	#   **R952b 已撤销全部用法** —— 店长口径：数值一律以「单位」为准（改 cards.json），
	#   关卡层只保留 `range_bonus`（程是站位属性，按关调整才是本意）。
	#   这个口留着但**不要再用**：一旦某关单独改力/生，同一只怪就会在两个关里数值不同。
	var ov: Dictionary = {}
	if e.size() > 7 and e[7] is Dictionary:
		ov = e[7]
	var has_ph: bool = ov.has("power") or ov.has("health")
	if card == null or (bonus == 0 and not has_ph):
		return card
	var c := CardData.from_dict(card.to_dict())
	c.attack_range += bonus
	if ov.has("power"):
		c.power = int(ov["power"])
	if ov.has("health"):
		c.health = int(ov["health"])
	return c


static func _encounter() -> Dictionary:
	## 普通敌人-简单：中排左右各一只鸭子骑士（3/30，速 2，击杀成长），AI 推进。
	## enemy_units: [id, 名称, 力, 生, 程, 速, 格子]（第 8 项可选 = 本关专属加成，
	##   只认 `{"range_bonus": N}`；力/生一律读卡库，不在关卡里写例外；见 `unit_range_bonus()` / `with_unit_override()`）
	return {
		"name": "鸭子骑士来袭",
		"key": "duck_knight",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 2)],
		],
		"tutorial": [],
	}


static func _wizard() -> Dictionary:
	## 普通敌人-困难：后排中间鸭子巫师（7/57，程 2，召唤代替行动），
	## 前排中间一只使魔鸭子，AI 推进。
	## 敌方效果卡「使魔之力 9115」：每回合开始使魔鸭子力量 +1（永久）——
	## 巫师本来就会源源补使魔，加上这个成长后越拖越难打。
	return {
		"name": "巫师的召唤",
		"key": "wizard",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9008, "鸭子巫师", 7, 63, 2, 1, Vector2i(1, 1)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 1)],
		],
		"enemy_effects": [9115],
		"tutorial": [],
	}


## 第二层关卡的成长曲线（R123 改口径）：**不再有「开局削减攻击力」的 debuff** ——
## 起始攻击力直接写在卡牌数据里（cards.json 的 power 就是玩家看到的真实值），
## 开局从 0 层起步，之后每 2 个回合 +1，最多 +4，让后期压力一点点涨回来。
const LAYER2_GROWTH := {
	"start_turn": 2,    # 从第 2 回合开始成长
	"period": 2,        # 每 2 个回合
	"inc": 1,           # +1 攻击力
	"cap": 4,           # 累计最多 +4
}

static func _frost_line() -> Dictionary:
	## 第二层·普通敌人-简单「寒冰防线」：后排中央一名冰冻术士（4/24 程3），
	## 前排中央铁壁卫兵（3/40 嘲讽）带队，两翼各一个骷髅兵。
	## 嘲讽会逼停在它面前的敌方单位。
	## 两种来源分工（R464 用户口径「全场的＋力量补到效果卡，冰冻还是术士自己的」）：
	##   * 敌方效果卡「寒霜结界 9210」= **全场的力量成长**（每 2 个回合所有友方单位 +1，
	##     最多累计 +4）。机制就是下面那行 `enemy_growth: LAYER2_GROWTH`，
	##     唯一实现口 `configure_growth` / `_sync_enemy_growth` —— 卡面是它的可见说明。
	##   * 冰冻术士 = **它自己的战吼**：登场后首个回合开始时，冰封我方**本场战斗第一个
	##     入场**的单位（`Placement.entry_seq` 判序，不挑血最少的）。
	return {
		"name": "寒冰防线",
		"key": "frost_line",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"enemy_growth": LAYER2_GROWTH,
		"starting_hand": 0,
		"enemy_units": [
			[1031, "冰冻术士", 4, 26, 3, 1, Vector2i(0, 1)],
			[1011, "铁壁卫兵", 3, 44, 1, 1, Vector2i(2, 1)],
			[1053, "骷髅兵", 2, 11, 1, 1, Vector2i(2, 0)],
			[1054, "骷髅兵", 3, 15, 1, 1, Vector2i(2, 2)],
		],
		"enemy_effects": [9210],
		"tutorial": [],
	}


static func _undead_legion() -> Dictionary:
	## 第二层·普通敌人-困难「亡灵军团」：后排中央亡灵领主（5/55 速2，死亡召唤两个骷髅，一回合行动两次），
	## 前排骷髅兵（嘲讽）+ 腐化尸鬼（4/18 速2，死亡打我方 HP）+ 骷髅兵（死亡召唤一只骷髅）。
	return {
		"name": "亡灵军团",
		"key": "undead_legion",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"enemy_growth": LAYER2_GROWTH,
		"starting_hand": 0,
		"enemy_units": [
			[1051, "亡灵领主", 4, 61, 1, 2, Vector2i(0, 1)],
			[1055, "骷髅兵", 2, 31, 1, 1, Vector2i(2, 0)],
			[1050, "腐化尸鬼", 4, 20, 1, 2, Vector2i(2, 1)],
			[1054, "骷髅兵", 3, 15, 1, 1, Vector2i(2, 2)],
		],
		"tutorial": [],
	}


static func _dragon_nest() -> Dictionary:
	## 第一层·精英敌人-简单「龙族巢穴」（R778：从第二层**整关移到第一层**）：
	## 后排中央灰烬龙（5/45 速 2，一回合行动两次）+ 中排两翼幼龙（5/25 程 2，
	## 死亡召唤龙裔 4/12）。
	## R778 三处改动：① 灰烬龙的「战吼」效果删除（卡面已清空，引擎 `_battlecry()`
	## 里的 ash 分支同步下线）；② 前排中央的铁壁卫兵（1011，嘲讽）移除 ——
	## 这一关现在只有三只龙；③ 不再带 `LAYER2_GROWTH`，按第一层的默认成长走
	## （原来是二层关，成长轴跟着二层）。
	return {
		"name": "龙族巢穴",
		"key": "dragon_nest",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[1013, "灰烬龙", 5, 50, 1, 2, Vector2i(0, 1)],
			[1014, "幼龙", 5, 28, 2, 1, Vector2i(1, 0)],
			[1014, "幼龙", 5, 28, 2, 1, Vector2i(1, 2)],
		],
		"tutorial": [],
	}


static func _mech_giant() -> Dictionary:
	## 第二层·精英敌人-困难「机甲巨兵」：后排中央熔岩巨人（7/69 速2，**受到的技能伤害最多 3 点**，一回合行动两次），
	## 中排两翼爆裂机甲（4/30 程2，死亡对全场单位 8 伤），前排中央铁壁卫兵（嘲讽）。
	return {
		"name": "机甲巨兵",
		"key": "mech_giant",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"enemy_growth": LAYER2_GROWTH,
		"starting_hand": 0,
		"enemy_units": [
			[1071, "熔岩巨人", 7, 76, 1, 2, Vector2i(0, 1)],
			[1061, "爆裂机甲", 4, 33, 2, 1, Vector2i(1, 0)],
			[1061, "爆裂机甲", 4, 33, 2, 1, Vector2i(1, 2)],
			[1011, "铁壁卫兵", 3, 44, 1, 1, Vector2i(2, 1)],
		],
		"tutorial": [],
	}


static func _boss_dragon() -> Dictionary:
	## Boss：后排中间远古虚骨龙（6/200，程 2 速 2，回合开始吐息），
	## 敌方效果卡「鸭子号角」——每 3 个回合召唤一只鸭子骑士。
	return {
		"name": "远古虚骨龙",
		"key": "boss_dragon",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9014, "远古虚骨龙", 6, 220, 2, 2, Vector2i(0, 1)],
		],
		"enemy_effects": [9015],
		"tutorial": [],
	}


static func _boss_demon_duck() -> Dictionary:
	## Boss：后排中间恶魔鸭（9116，5/100，程2 速1，**沉睡 2 回合**——前 2 个回合
	## 完全不行动；受伤会提前 1 回合醒来，醒着再受伤就**反击** 2 点（R953 口径：
	## 打随机一个我方单位，场上没有我方单位则打我 HP —— 原「永久 +1 力量」已移除）。
	## 敌方效果卡「恶魔使魔 9117」——每回合开始：
	##   ① 所有使魔鸭子力量 +1（永久，trait「使魔成长」，与 9115 同一通路）；
	##   ② **每 2 回合**在一个**随机空格**召唤一只使魔鸭子（**玩家后排除外**，
	##      敌方也能直接压到我方半场）。R70 起召唤从「每回合」改为「每 2 回合」，
	##      强度增长（使魔成长）仍是每回合，只是不再每回合都补一只新鸭子。
	## 于是打这场是一场「抢节奏」：要么速攻在它醒来前打死，要么先清使魔鸭群别让它们滚起来。
	## R953（店长口径）：本体被破坏 = **玩家立刻胜利**（`win_on_boss` = 9116）。
	##   必须显式写这一条 —— 恶魔使魔每 2 回合补一只使魔鸭，靠「清场」判胜等于逼玩家
	##   把召唤物也扫干净；题面是「打死这只鸭子」，不是「清空它的召唤阵」。
	return {
		"name": "恶魔鸭",
		"key": "boss_demon_duck",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"intro": "zzZ……（它好像还没睡醒）",
		"player_hp": 20,
		"enemy_hp": 30,
		"win_on_boss": 9116,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9116, "恶魔鸭", 5, 110, 2, 1, Vector2i(0, 1)],
		],
		"enemy_effects": [9117],
		"tutorial": [],
	}


static func _boss_demon_duck_revenge() -> Dictionary:
	## 彩蛋 Boss「恶魔鸭（复仇）」（R73）：**不进 boss_pool** —— 它不是随机池的一员，
	## 而是「第一层摇到恶魔鸭 → 50% 触发」后**顶替第二层 boss** 的那一只。
	##   与第一层「恶魔鸭」关的差异（其余照旧：同一张恶魔使魔 9117、同样后排中央、
	##   同样 5/145 程2 速1 —— R77 把血量从 100 提到 145，因为它同时吃两条挨打变强）：
	##   ① 换成 9118「恶魔鸭（复仇）」—— **没有「沉睡」trait**，所以它**开局就直接行动**，
	##      不再给你「前 2 回合白给」的窗口；
	##   ② 每次受到伤害 → **本回合**力量 +1（可叠加，回合结束清零），**并且力量永久 +1**
	##      （R77：把恶魔鸭 9116 原本那条「越打越强」还回来了）。
	## 于是难度来源完全变了：第一层那只逼你「抢节奏在它睡醒前打死」，
	## 这只逼你「**一回合内**解决战斗」——因为多打一下它就多疼一下，
	## 而它的 5 攻正好够把你的前排敲开。
	## R953：与第一层同一口径 —— 本体被破坏 = 玩家立刻胜利（`win_on_boss` = 9118）。
	return {
		"name": "恶魔鸭（复仇）",
		"key": "boss_demon_duck_revenge",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "「……你还欠我一场。」",
		"player_hp": 20,
		"enemy_hp": 30,
		"win_on_boss": 9118,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9118, "恶魔鸭（复仇）", 5, 160, 2, 1, Vector2i(0, 1)],
		],
		"enemy_effects": [9117],
		"tutorial": [],
	}


static func revenge_boss() -> Dictionary:
	## 彩蛋 Boss 关（恶魔鸭（复仇））的**唯一取用口**。
	## 刻意**不**进 builtin_levels：那样它会同时出现在 ①调试用关卡选择菜单、
	## ②`boss_pool`（第二层就会随机抽到它，50% 触发就形同虚设）。
	## 只由 RunState 在「第一层摇到恶魔鸭且 50% 命中」时显式顶替第二层 boss。
	return _boss_demon_duck_revenge()


static func _mech_duck_boss() -> Dictionary:
	## 第二层 Boss「机械巨鸭」：后排中央一只机械巨鸭（9047，10/150，程 3 速 1），
	## 每个回合开始把场上的发条鸭（9048，4/5 程1 速1）补齐到 2 只。
	## 敌方效果卡「齿轮升腾」——每回合开始时所有敌方单位**永久 +2 力量（无上限）**。
	return {
		"name": "机械巨鸭",
		"key": "mech_duck_boss",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "咔哒…咔哒…",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9047, "机械巨鸭", 10, 165, 3, 1, Vector2i(0, 1)],
		],
		"enemy_effects": [9049],
		"tutorial": [],
	}


static func _defector_machine() -> Dictionary:
	## 第二层 Boss「叛逃机械」（R525，第 37 关；**R1047 三只基础移速 1 → 2**），
	## 三只机械各带一条「己方单位死亡时」成长线：
	##   巴兰-α 9237（5/250 程1 速2）→ 同伴阵亡：**一回合行动两次**（永久，与哈气同一条通道）；
	##   安西-β 9238（8/200 程1 速2）→ 同伴阵亡：攻程 +1、移速 +1（**只触发一次**）→ 程2 速**3**；
	##   塔基尼-γ 9239（10/180 程1 速2）→ 同伴阵亡：获得「猎杀」——己方每个回合开始时
	##     随机破坏一个敌方单位，敌方场上没有单位 → 直击敌方 HP 10 点。
	## R1047（店长口径「所有敌人初始移动速度上调 1，后续效果也在这个基础上加」）：
	##   基础移速写进 **cards.json**（三张都是 1 → 2），不是只改这里的元组 ——
	##   布场时 `repo.get_card()` 命中就用卡库原卡，元组第 5 项（速）会被忽略，
	##   只改元组等于没改。安西-β 的「移速 +1」记在 `Placement.defector_speed`、
	##   由 `effective_speed()` 叠在卡面值上，所以成长后是 **2 + 1 = 3**，正好是
	##   「后续效果也在这个基础上加」。
	## 于是「先杀谁」就是这一关的题面：杀掉任何一只，剩下两只都会变强。
	## 敌方效果卡「通缉令」9240 是**双向**的：
	##   ① 敌方（= 玩家）场上所有单位获得「次元」——离场即消失、不进弃牌区；
	##   ② 第 12 个回合结束时，持卡方（这队机械）场上所有单位自毁
	##      → 触发「敌方场上单位全灭」判胜。玩家因此有两条路：12 回合内强拆，或者撑满 12 回合。
	return {
		"name": "叛逃机械",
		"key": "defector_machine",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "「编号作废。清除。」",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9237, "巴兰-α", 5, 275, 1, 2, Vector2i(2, 1)],
			[9238, "安西-β", 8, 220, 1, 2, Vector2i(1, 0)],
			[9239, "塔基尼-γ", 10, 198, 1, 2, Vector2i(0, 1)],
		],
		"enemy_effects": [9240],
		"tutorial": [],
	}


static func _boss_duck_darkside() -> Dictionary:
	## 第一层 Boss「鸭之暗面」（R111 / R158：血量 150 → 100，并从第二层下调到第一层；
	## R969：**基础生命 +20%（113 → 136）**；R992：**击破即胜**（R969 那版「死亡时敌人获得胜利」全反了，已翻正）：
	## 后排中央一只鸭之暗面（9124，8/136，程1 速1），
	## 敌方效果卡「暗影召唤 9125」——**开局**以及**每 3 个回合**召唤一只鸭子暗杀者（9123，6/30）。
	##   * 鸭之暗面「穿行」= 移动**无视单位阻挡**（可穿过任何单位，不能停在上面）；
	##   * 鸭之暗面「暗影领主」= **每个存活暗杀者** +3 力 +1 速（死了立刻掉）；
	##   * 暗杀者被动：只要场上还有非暗杀单位（= 鸭之暗面还在），它就不能打我方 HP，
	##     但可以**闪现**到任意空格 —— 于是它专门绕后咬你的后排，而不是傻推脸。
	## 打法：暗杀者会自己滚起来，要么尽快点掉暗杀者压住鸭之暗面的成长，
	##   要么直接顶着脸硬拆 136 血 —— **R992 起击破它就立刻通关**（R969 那版写反成
	##   「击破即判负」，等于要求玩家把拳头递给身后那 30 点敌方 HP，已按店长口径翻正）。
	##   ⚠️ 别再把它写成「死亡判负」：它和 `win_on_boss` 是同一个方向。
	return {
		"name": "鸭之暗面",
		"key": "boss_duck_darkside",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"intro": "……别回头看。",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9124, "鸭之暗面", 8, 150, 1, 1, Vector2i(0, 1)],
		],
		"enemy_effects": [9125],
		"tutorial": [],
	}


static func _hephaestus() -> Dictionary:
	## 第二层 Boss「赫菲斯托斯工坊」（R150；R225 上调）：后排中央一只赫菲斯托斯
	## （9135，5/120 程1 速1）。它带 trait「锻造」「践踏」，效果都由引擎在**唯一口**结算：
	##   * **亲手击杀**我方单位 → 在**己方半场随机空格**锻造一只量产型俄倪厄（9131，5/45）
	##     （挂 `_credit_kill`），并**清零**空转计数 —— 它一直在杀就一直不变强；
	##   * **每 1 个我方回合**没能亲手击杀 → 力量 +1、攻击距离 +1（挂 `_forge_tick`，
	##     永久累计、无上限）。R225：周期 3 → 1（用户口径「每三回合改为每回合」）；
	##   * **践踏**（R225）：攻击击杀我方单位时，溢出的伤害沿**同一列**继续打下一个我方
	##     单位，整列打穿后直击我方 HP（挂 `attack()` 的溢出链 `_trample_chain`）。
	## 打法：一味往前顶着送头 = 它一直在生小兵 + 践踏一路穿到脸；缩着完全不接触
	##   = 每回合自己长 1 力 1 程、射程越来越难躲。中间路线是**压住血线但别让它拿到
	##   最后一刀** —— 击杀那一下由别的来源打出（法术 / 陷阱）就不会触发锻造，
	##   但注意践踏只看「它这一下打死人」的溢出，挡在它面前的单位越薄，漏到后方越狠。
	return {
		"name": "赫菲斯托斯工坊",
		"key": "hephaestus_forge",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "……铁砧还热着。",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9135, "赫菲斯托斯", 5, 132, 1, 1, Vector2i(0, 1)],
			# R397（用户口径「给赫菲斯托斯那关也加上两个量产型赫菲斯托斯在后排」）：
			# 后排左右各一只（9138，4/50 程1 速1，带「量产锻造」+「践踏」）。
			# ⚠️ 它们也吃「践踏」——三只都站在 row 0 时，前方同一列的溢出会一路传下去。
			[9138, "量产型赫菲斯托斯", 4, 55, 1, 1, Vector2i(0, 0)],
			[9138, "量产型赫菲斯托斯", 4, 55, 1, 1, Vector2i(0, 2)],
		],
		"tutorial": [],
	}


static func _boss_revelator() -> Dictionary:
	## 第三层 Boss「启示者」（R356）：攻 15 / 血 390（R1091：300→390）/ 程 2 / 速 2，后排中央 (0, 1)。
	## 第三层是一条 5 格直道（起点 → 精英 → 商店 → 篝火 → Boss，见 RogueMap.line_cells），
	## 本关是那条道的终点。
	##   * **敌方 HP 为 ∞**（`enemy_hp_infinite`）：直击打不空，唯一的胜利条件是击破启示者
	##     本体（`win_on_boss`）—— 否则玩家绕开本体、一路糊脸就能跳过整场三阶段；
	##   * **三阶段**（血线 = 最大生命的 2/3、1/3，唯一口 `GameEngine.revelator_gate_hp()`）：
	##     剩余生命降到 2/3、1/3 时各进一阶 → 退回后排中间 (0, 1)（原格有东西就**消灭它**）、
	##     换掉场上效果卡、界面播阶段横幅并重新弹一次敌方效果；
	##   * 阶段效果全部在 GameEngine 一处结算（`_revelator_*` 系列），卡面只是同一口径的文案。
	## ⚠️ `enemy_effects` 只写第一阶段的「舰炮 9201」—— 二、三阶段的 9202 / 9203 由引擎
	##    在阶段转移时换上，不进关卡表（否则开局就会同时启用三张）。
	return {
		"name": "启示者",
		"key": "boss_revelator",
		"tier": TIER_BOSS,
		"layer": GameLayers.LAYER_THREE,
		"deck_key": "starter",
		"intro": "……抬头看。",
		"player_hp": 20,
		"enemy_hp": 30,
		"enemy_hp_infinite": true,
		"win_on_boss": 9200,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9200, "启示者", 15, 390, 2, 2, Vector2i(0, 1)],
		],
		"enemy_effects": [9201],
		"tutorial": [],
	}


static func _scrapyard() -> Dictionary:
	## 第二层·精英敌人-困难（R228「废料场」；R1049 与「赫尔墨斯的试炼」互换档位，由普通困难上调）：后排两只拾荒者（9151，4/35 程1 速1；R449 各 −15 血）
	## + 前排三只废弃机器人（9152，5/40 程1 速1）。
	##   * 拾荒者：**己方回合开始时**，各给一个「拾荒者以外」的己方单位一次改造
	##     （+3 攻 / +5 血，挂 `_scavenger_tick`）；
	##   * 废弃机器人：**每次被改造** → 对所有敌方单位（= 玩家单位）各 1 点伤害
	##     （挂 `_on_unit_upgraded`，所以拾荒者改它一次就响一次）。
	## 题面：拾荒者越改越肥，且多半改到机器人 → 每回合额外 1~2 次全体 1 伤；
	##   先点拾荒者断掉成长链，还是先拆机器人止住群伤，是这关的核心取舍。
	##   （机器人 5/40 顶在前排，拾荒者 4/35 躲在后排 —— 想拆拾荒者得先撬开前排。）
	## ⚠️ 站位按 `Vector2i(行, 列)`（board key 语义，敌方占 row 0~2，row 0 = 最后排）。
	## ⚠️ 数组顺序：拾荒者写在**最前**（成长源先上场，回合开始扫描时一定在场）。
	return {
		"name": "废料场",
		"key": "scrapyard",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "……铁锈味比血还重。",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9151, "拾荒者", 4, 39, 1, 1, Vector2i(0, 0)],
			[9151, "拾荒者", 4, 39, 1, 1, Vector2i(0, 2)],
			[9152, "废弃机器人", 5, 44, 1, 1, Vector2i(2, 0)],
			[9152, "废弃机器人", 5, 44, 1, 1, Vector2i(2, 1)],
			[9152, "废弃机器人", 5, 44, 1, 1, Vector2i(2, 2)],
		],
		"enemy_effects": [],
		"tutorial": [],
	}


static func _legion() -> Dictionary:
	## 精英敌人-困难：鸭子骑士×6（后排 3 + 中排 3），敌方开局启用效果卡
	## 「鸭子之力」——每 2 个回合所有友方力量 +1，最多累计 +4（R1086：去掉开战 +1）。
	## R1085（用户口径「排布改为中排和后排」）：原前排（2 行）三只退到中排（1 行），
	##   不再开场顶在 2 行；后排（0 行）三只不变。
	return {
		"name": "骑士军团",
		"key": "legion",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 1)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 2)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 1)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 2)],
		],
		"enemy_effects": [9013],
		"tutorial": [],
	}


static func _familiars() -> Dictionary:
	## 普通敌人-简单：使魔鸭群——前排 3 只 + 中排左右各 1 只使魔鸭子。
	return {
		"name": "使魔鸭群",
		"key": "familiars",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 0)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 1)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 2)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(1, 0)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(1, 2)],
		],
		"tutorial": [],
	}


static func _egg_pitcher() -> Dictionary:
	## 第一层·普通敌人-困难（R856 新增，补一层普难池 4 → 5）：
	## 后排中央一只鸭蛋投手（9284，6 力 / 55 血 / 程 1 / 速 1），**开场持有金鸭蛋** ——
	## 蛋（9285，0 力 / 3 血 / 程 0 / 速 0）就摆在它正前方一格，`egg_held = true`。
	##
	## ── 两条形态（判据只有一个：场上有没有「属于它、且还挂着的」金鸭蛋）──
	##   ① **持蛋**：整个行动被「扔蛋」替换（`GameEngine._egg_pitcher_act`），不普攻不推进。
	##      蛋沿同一列朝我方推：撞到第一个单位 → 停住并对其造成**投手当前力量**的伤害，
	##      带践踏（溢出沿同列继续穿）；整列没有单位 → 直击我方 HP。
	##   ② **无蛋**：移动速度变 **3**、每个自己回合开始力量 **+3**（无上限成长）。
	##      这一形态才是压力来源 —— 它不再是后排炮台，而是一头冲脸的成长怪。
	##
	## ── 循环（蛋被打死时，见 `GameEngine._golden_egg_death`）──
	##   蛋死 → ① 玩家手卡得一张**随机史诗卡**（补偿 / 诱惑）；
	##          ② 投手**当场重新获得金鸭蛋**（新蛋生成在它正前方一格）；
	##          ③ 投手**在下一个我方回合开始时**随机移动到后排的一列（重新摆炮位，
	##             蛋跟着挪到新炮位正前方）。R944 店长口径：换位只在玩家回合开始结算，
	##             蛋碎的瞬间原地不动（否则玩家在自己回合里会看到它莫名闪走）。
	##   于是「打蛋」不是纯赚：你拿到史诗卡，但投手回到了后排、重新拿到弹药。
	##   不打蛋则要一直面对速 3 / 力 +3 的冲锋形态 —— 这关的取舍就在这一下。
	##
	## ⚠️ 蛋血量**恒为 3**：难度 ≥3 的「敌人生命 +10%」对它不生效
	##    （`RunState.scaled_enemy_card` 里有豁免，卡面也写了「任何难度恒定为 3」）。
	## ⚠️ 蛋摆 row1 而不是 row2：row1 才是「投手正前方一格」= 持有的物理位置；
	##    扔出去之后它才会飞到玩家面前，那时才是玩家能打到的位置。
	return {
		"name": "鸭蛋投手",
		"key": "egg_pitcher",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9284, "鸭蛋投手", 6, 61, 1, 1, Vector2i(0, 1)],
			[9285, "金鸭蛋", 0, 3, 0, 0, Vector2i(1, 1)],
		],
		"tutorial": [],
	}


static func _knight_charge() -> Dictionary:
	## 普通敌人-困难：中排三只鸭子骑士一字排开正面冲锋（3/30，速 2，击杀成长）。
	return {
		"name": "骑士冲锋",
		"key": "knight_charge",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 1)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(1, 2)],
		],
		"tutorial": [],
	}


static func _captain_wizard() -> Dictionary:
	## 精英敌人-困难：后排中间队长坐镇，中排巫师源源召唤使魔，前排使魔护卫。
	## R778：敌方效果卡由「使魔之力 9115」换成「鸭子之力 9013」
	## （每回合开始所有友方单位力量 +1，每个单位最多累计 +4）。
	return {
		"name": "队长与巫师",
		"key": "captain_wizard",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9012, "鸭子队长", 6, 55, 1, 1, Vector2i(0, 1)],
			[9008, "鸭子巫师", 7, 63, 2, 1, Vector2i(1, 1)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 1)],
		],
		"enemy_effects": [9013],
		"tutorial": [],
	}


static func _archer_knight() -> Dictionary:
	## 普通敌人-简单：后排左右各一名鸭子弓手（程 2 远程），后排中间一名鸭子骑士护卫。
	return {
		"name": "弓手与骑士",
		"key": "archer_knight",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9017, "鸭子弓手", 3, 17, 2, 1, Vector2i(0, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 1)],
			[9017, "鸭子弓手", 3, 17, 2, 1, Vector2i(0, 2)],
		],
		"tutorial": [],
	}


static func _blaze_pack() -> Dictionary:
	## 普通敌人-简单：前排中间一只鸭子骑士顶线，前排左右各一只爆炎鸭
	## （5/3，死亡：死亡时对曼哈顿距离 1 的 4 格各造成 10 点伤害，不分敌我），
	## 后排中间一只使魔鸭子压阵。
	## 注意：两只爆炎鸭都与骑士相邻 —— 打死爆炎鸭会把骑士也炸伤。
	return {
		"name": "爆炎鸭阵",
		"key": "blaze_pack",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(0, 1)],
			[9020, "爆炎鸭", 5, 3, 1, 1, Vector2i(2, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(2, 1)],
			[9020, "爆炎鸭", 5, 3, 1, 1, Vector2i(2, 2)],
		],
		"tutorial": [],
	}


static func _white_mage_guard() -> Dictionary:
	## 第一层·普通敌人-困难（R158 从「第二层·普通敌人-简单」上调；**R164 降难度**）：
	## 后排中央一名白魔法鸭（9021，R164 由「白魔法师」改名并下调为 0/30，回合开始治疗
	## 生命值百分比最低的己方单位 5 点；精进——每回合开始力量 +1，无前置条件），
	## **后排**左右各一名鸭子骑士护阵。
	## R164 的两处降难度：① 删掉原来站在前排正中（2,1）的第三只鸭子骑士；
	##   ② 留下的两只鸭子骑士从**前排**（2 行）退到**中排**（1 行）—— 冲进我方半场更慢，
	##   开场有一次从容布置的机会。
	## R428（用户口径「两个鸭子骑士也在后排」）：骑士再由中排（1 行）退到**后排**（0 行），
	##   三只全站在 0 行、占满左中右三列。白魔法鸭的治疗阵彻底不顶线：
	##   骑士要跨两行才够得着我方半场，玩家有整整两回合可以先远程拆阵。
	return {
		"name": "白魔法鸭护阵",
		"key": "white_mage_guard",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9021, "白魔法鸭", 0, 33, 1, 1, Vector2i(0, 1)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 2)],
		],
		"tutorial": [],
	}


static func _night_ducks() -> Dictionary:
	## 第一层·普通敌人-困难（R158 从「第二层·普通敌人-简单」上调；R340 改为**一只**夜鸭）：
	## 中排一只夜鸭（5/35，程 2 速 2，回合开始 +1 攻），前排左右各一只使魔鸭子（4/15，程 1 速 1）护阵，
	## AI 推进。
	return {
		"name": "夜鸭阵",
		"key": "night_ducks",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9027, "夜鸭", 5, 39, 2, 2, Vector2i(1, 0)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 0)],
			[9009, "使魔鸭子", 4, 17, 1, 1, Vector2i(2, 2)],
		],
		"tutorial": [],
	}


static func _eternal_night() -> Dictionary:
	## 第一层·精英敌人-困难（R340）：中排左右各一只夜鸭（5/35，程 2 速 2，回合开始 +1 攻），
	## 敌方开局启用效果卡「永夜」（9178）—— **夜鸭不再虚弱**：奇数回合也不吃「惧光」
	## （既不降攻击距离 / 移动速度，也不减半力量）。
	## 定位：比「夜鸭阵」更硬的双鸭阵 —— 玩家原本可以靠「奇数回合夜鸭够不着 / 打不痛」
	## 拖节奏，带上永夜之后这条窗口彻底关掉，只能硬碰 2 只每回合 +1 攻的夜鸭。
	return {
		"name": "永夜鸭群",
		"key": "eternal_night",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9027, "夜鸭", 5, 39, 2, 2, Vector2i(1, 0)],
			[9027, "夜鸭", 5, 39, 2, 2, Vector2i(1, 2)],
		],
		"enemy_effects": [9178],
		"tutorial": [],
	}


static func _breath_charge() -> Dictionary:
	## 第一层·精英敌人-简单（R449 由第二层下调）：前排三名鸭子骑士一字排开，后排两翼各一名鸭子弓手
	## （程 2 远程压制），敌方开局启用效果卡「哈气」——R479 起改成：**敌方**第 3、5、7 个回合
	## 开始时，各挑一个「现存生命最高、且还没有双动」的单位**永久**获得双动
	## （移动 + 攻击重来一遍；骑士速 2 → 双动那回合最多推进 4 格）。
	## 旧口径（R449）是「第 3 回合起整方每回合行动两次」，压力会在第 3 回合一次性翻倍。
	return {
		"name": "哈气骑士团",
		"key": "breath_charge",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"intro": "我要闹了",   # 关卡开场台词（大字横幅，比回合横幅停留更久）
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9017, "鸭子弓手", 3, 17, 2, 1, Vector2i(0, 0)],
			[9017, "鸭子弓手", 3, 17, 2, 1, Vector2i(0, 2)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(2, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(2, 1)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(2, 2)],
		],
		"enemy_effects": [9024],
		"tutorial": [],
	}


static func _hermes() -> Dictionary:
	## 第二层·普通敌人-困难（R161；R397 后排加两只量产型赫尔墨斯；**R934 由精英敌人-简单上调精英困难，
	## 同轮赫尔墨斯力量 9 → 7；R1049 与「废料场」互换档位，下调回普通困难**）：1 只赫尔墨斯（**7**/80，程 1 速 1）站在**前排中央** (2,1)。
	## 自带「行动力成长」——每过 3 个敌方回合，行动次数 +1，越拖越强。
	## R397（用户口径「后排左方右方新增一个量产型赫尔墨斯」）：(0,0) / (0,2) 各一只
	## **量产型赫尔墨斯**（9188，装甲运输车 5/55 程1 速1）—— 没有「行动力成长」、
	## 不疾行，纯粹是后排的两块厚肉：想直接够到中央那只 9 攻的，得先穿透它们这一列。
	return {
		"name": "赫尔墨斯的试炼",
		"key": "hermes",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9140, "赫尔墨斯", 7, 80, 1, 1, Vector2i(2, 1)],
			[9188, "量产型赫尔墨斯", 5, 61, 1, 1, Vector2i(0, 0)],
			[9188, "量产型赫尔墨斯", 5, 61, 1, 1, Vector2i(0, 2)],
		],
		"tutorial": [],
	}

static func _mothership_air_raid() -> Dictionary:
	## 第二层·精英敌人-困难（R451 进池「母舰空袭」；**R506 由精英简单上调** —— 机制量比同档
	## 另三关重一层：HP ∞ 不能直击后排绕过、环境伤害每轮递增、护甲叠力量、还要 4 次击破）：
	## 空袭效果卡 + 前排两只量产型阿斯克勒庇厄斯
	## + 中排中央一只量产型阿尔戈斯（R639 由量产型赫尔墨斯 9188 换回）+ 后排中央一条母舰。
	##   * 空袭 9209（效果卡）：**玩家回合开始**随机标记 5 格 → **敌方行动前**（敌方回合开始）
	##     标记格上的玩家单位各吃 5 点，每结算一轮 +1（5 / 6 / 7…；R483 由 10/+2 下调）。
	##     标记格上没有单位就**空响**，不转打玩家 HP。
	##   * 量产型阿斯克勒庇厄斯 9207（7/50 程1 速1）×2 顶前排：每回合 +10 护甲；
	##     获得前**已有护甲**则力量 +1 —— 从第 2 个敌方回合起就是「护甲越屯越厚 + 攻击每回合 +1」，
	##     不速拆就越拖越硬（护甲只记 Placement，不写回卡面）。
	##   * 量产型阿尔戈斯 9142（7/35 程2 速2）坐中排中央（R639 由量产型赫尔墨斯 9188 换回）：
	##     射程 2 会绕过第一排挡刀直接够到玩家；攻击命中我方单位时还会在敌方后排召唤一只
	##     量产型俄倪厄（移速 +1，每只只触发一次）—— 每让它打中一次，场上就凭空多一具
	##     45 血的单位，正好是母舰「击破一只补一只」的素材。
	##   * 母舰 9208（0/40 速0 程0）坐后排中央：**免疫所有伤害**，掉血只有一条路 ——
	##     场上每个友方单位被破坏时，在它旁边补一份同款复制并自身生命 -10。
	##     **40 血在任何难度档下都锁定 40**（R483；引擎不按难度缩放敌人生命）。
	##     40 ÷ 10 = 玩家要凑够 **4 次击破**；而每击破一只就补一只，所以「清场速度」就是这关的题面。
	##     **母舰被破坏 = 玩家立刻胜利**（`win_on_boss`），所以敌方 HP 设 ∞（不能靠直击 HP 绕过去）。
	## ⚠️ 站位的键是 `Vector2i(行, 列)`：敌方占 row 0~2，row 0 = 最后排、row 2 = 最前排。
	## ⚠️ 数组顺序：母舰写在最前（复制品要往它旁边落，先上场省得缺格判空）。
	return {
		"name": "母舰空袭",
		"key": "air_raid",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "……警报响了。抬头。",
		"player_hp": 20,
		"enemy_hp": 30,
		"enemy_hp_infinite": true,
		"win_on_boss": 9208,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9208, "母舰", 0, 44, 0, 0, Vector2i(0, 1)],
			[9142, "量产型阿尔戈斯", 7, 39, 2, 2, Vector2i(1, 1)],
			[9207, "量产型阿斯克勒庇厄斯", 7, 55, 1, 1, Vector2i(2, 0)],
			[9207, "量产型阿斯克勒庇厄斯", 7, 55, 1, 1, Vector2i(2, 2)],
		],
		"enemy_effects": [9209],
		"tutorial": [],
	}


static func _enforcer_judgement() -> Dictionary:
	## 第二层·精英敌人-简单（R502）：后排中央**执法者**（9223，10 攻 / 80 血 / 程 2 / 速 1）
	## + 前排两翼各一只**量产型俄倪厄**（9131，5/45 程1 速1）。
	##   * 执法者 ①：自己场上有量产型俄倪厄时，**自身受到的伤害减半**（去尾、至少 1）。
	##     所以「绕开前排直接掏后排」行不通：两只 45 血的盾没清掉之前，它只吃一半伤害，
	##     10 攻程 2 的远程压制会一直挂在那里。
	##   * 执法者 ②：自己场上的量产型俄倪厄**受到伤害**时，本回合力量 +1（可叠加）。
	##     于是「先磨前排」也不是白磨 —— 每打一下俄倪厄，下个敌方回合那只执法者就更疼一下。
	##     两条合起来的正确解法是**攒够伤害一回合内打死一只俄倪厄**（只喂一次），
	##     而不是来回磨血把它的力量喂到 14。
	##   * 量产型俄倪厄自带「破绽」（9131）：自己回合开始往玩家卡组塞一张 2 费诅咒 ——
	##     拖时间等于给自己加废牌，这关逼的是速攻而不是对耗。
	## ⚠️ 故意**不带 `LAYER2_GROWTH`**：这关的成长轴已经是「打小弟 → 喂力量」，
	##    再叠加关卡级攻击成长会双倍膨胀（执法者会从 10 攻滚到 14 攻 + 叠加 buff）。
	##    R161 赫尔墨斯 / R483 母舰空袭 同样不带关卡成长，是这一档的既有先例。
	return {
		"name": "执法者的审判",
		"key": "enforcer_judgement",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "站住。这条路不通行。",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9223, "执法者", 9, 98, 2, 1, Vector2i(0, 1)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 0)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 2)],
		],
		"tutorial": [],
	}


static func _asclepius() -> Dictionary:
	## 第二层·普通敌人-困难（R162 进池；R506 下调到精英简单；**R778 再下调为普通困难**）：
	## 后排中央一只阿斯克勒庇厄斯（9141，12/80 **程2 速2**，带「护甲积攒」）。
	## 每回合开始时获得 **20** 护甲；若获得前已有护甲，则清零护甲并对随机敌方单位
	## 造成等量伤害，之后力量 +1。越拖攻击力越高，且护甲会不断「存爆」。
	##
	## R506 数值调整（用户口径「攻击距离和移动速度加到 2，护甲提升到 20；2 层已经不是早期了」）：
	## 程 1 → 2 / 速 1 → 2 / 护甲 16 → 20。**改档位不是弱化它** —— 它现在第 1 场精英就可能登场，
	## 但二层整体强度已经上台阶，单只单位必须真能压住场面（速 2 也让它追得上玩家单位）。
	return {
		"name": "阿斯克勒庇厄斯的试炼",
		"key": "asclepius",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"enemy_growth": LAYER2_GROWTH,
		"starting_hand": 0,
		"enemy_units": [
			[9141, "阿斯克勒庇厄斯", 12, 88, 2, 2, Vector2i(0, 1)],
		],
		"tutorial": [],
	}

static func _pronoia_shadow() -> Dictionary:
	## 第二层·精英敌人-简单（R541）：后排中央一只**普罗诺亚之影**（9242，7 攻 / 188 血 / 程 1 / 速 1；R1091 四舍五入 171→188）。
	## 题面是「**根据敌人（玩家）的行动改变策略**」—— 它自己不变，变的是它召出来的构装体：
	##   * 每回合开始时统计玩家**上一个回合**打出的卡：盟友 + 工事最多 → 炮击构装体；
	##     技能 + 场地最多 → 护盾构装体；其余（效果 / 诅咒…）最多 → 迅捷构装体；
	##     平手按这个顺序取前面的，**一张都没出 → 保持当前形态**。
	##   * 场上只有它自己 → **损失 10 点生命召唤**一个构装体；已经有构装体 →
	##     把那一只**原地变形**（保留已受的伤害）。
	## 三种构装体都是 50 血，所以「保留受伤」不会因为换血上限而被打死：
	##   * 炮击 9243：15 攻 / 程 2 / 速 1，每回合给一个其他友方单位力量 +1 —— 越拖越疼的远程消耗；
	##   * 护盾 9244：10 攻 / 程 1 / 速 2，其他己方单位受到的伤害减半 —— 2 速能自己贴到前排去挡刀；
	##   * 迅捷 9245：10 攻 / 程 1 / 速 2，一回合行动两次 —— 贴脸的两轮压力。
	## 于是玩家的「最优解」不是无脑铺场：喂它盟友会换来炮击、喂它技能会换来护盾，
	## 而它每召唤一次都要付 10 点自己的血 —— **逼它多召唤**也是一条路（150 血只够 15 次）。
	##
	## enemy_hp 取 50（= (50 + 精英 10) × 2 = 120）：场上总血量是 150 + 50 = 200，
	## 若按标准的 30（→ 80）走，玩家可以靠程 3 直击后排 HP 绕过整套机制 ——
	## 与「洞穴」（R467）同一条理由。
	return {
		"name": "普罗诺亚之影",
		"key": "pronoia_shadow",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "你打出的每一张牌，我都会记住。",
		"player_hp": 20,
		"enemy_hp": 50,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9242, "普罗诺亚之影", 7, 188, 1, 1, Vector2i(0, 1)],
		],
		"tutorial": [],
	}


static func _duck_kiln() -> Dictionary:
	## 第一层·精英敌人-简单（R158 从「第二层·普通敌人-困难」上调）：敌方后排中央一座
	## 鸭子窑（9025，工事 0 力 100 血），自己回合开始时（含首回合）在四周曼哈顿距离为 1
	## 的空格各烧出一只陶瓷鸭（6 力，生命每过 2 回合 +1，程1 速1）。越界/被占用的邻格跳过。
	## 上调理由：第一层精英简单池原本只有「鸭子队长登场」一关（R134 测算的 P0 缺口）。
	return {
		"name": "鸭子窑",
		"key": "duck_kiln",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9025, "鸭子窑", 0, 110, 0, 0, Vector2i(0, 1)],
		],
		"tutorial": [],
	}


static func _sun_forge() -> Dictionary:
	## 第二层·精英敌人-简单（R135 建；R856 从「普通敌人-困难」上调）：
	## 后排中央一座太阳装置「赫利俄斯」（9130，**R969 起改成盟友**：4 力 / **70** 血 /
	## 程 1 / 速 1 —— 会打人、也会挪窝，不再是纯肉靶）。
	## 它在场时，**场上所有「量产型」卡**获得两条光环：
	##   ① 每回合可以行动两次；② 受到的**技能**伤害 -2（最少仍受 1 点）。
	## ⚠️ 两条都**以「赫利俄斯还在场」为前提** —— 先拆掉太阳装置，场上的量产型立刻
	##    回到「每回合 1 次行动、不减伤」。这是这关的核心取舍：
	##    打兵（45×2 血）还是拆塔（**70** 血）。
	## ⚠️ R856 用户口径：血量 50 → 70（拆塔不再白送 —— 原来是「先清兵后拆塔」的最优解，
	##    现在两条路都要付代价），档位上调精英简单（敌方血条随之 60 → 80）。
	## ⚠️ R856 同时**取消**了原来的「每回合结束回复 2 点生命」，换成本条技能减伤：
	##    回血在双动压力下等于逼玩家先拆塔，减伤则让「先清小兵」也成了一条能走的路。
	## ⚠️ 「量产型」判据走 `GameEngine.is_mass_produced()` 唯一口（trait + 名字前缀
	##    双来源）—— 只判 trait 会漏掉 9131 / 9137 那 8 张（它们 trait 里没有「量产型」，
	##    只有名字带前缀）；只判名字则会漏掉将来「挂了 trait 但名字不带前缀」的卡。
	## ⚠️ 摆放顺序：赫利俄斯写**在数组最前**。`place()` 是算完 `acts_left` 才落子，
	##    光环源先上场 → 后面两只俄倪厄上场时就吃到了双动；battle_scene 摆完还会
	##    统一 `apply_extra_actions` 补一次，两条保险都留着（顺序反过来也不会漏）。
	return {
		"name": "太阳熔炉",
		"key": "sun_forge",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9130, "赫利俄斯", 4, 77, 1, 1, Vector2i(0, 1)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 0)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 2)],
		],
		"tutorial": [],
	}


static func _hecaton() -> Dictionary:
	## 第二层·普通敌人-困难（R152「百臂工场」；R397 赫卡同克瑞斯 50→80 血、程 1→2）：
	## 一只赫卡同克瑞斯（9136，8/**80** 程**2** 速1）
	## + 两座量产型赫利俄斯（9137，**工事** 6/30 **程2** 速0 —— 打得到人但不会移动）。
	##
	## 赫卡同克瑞斯（R152）：**回合开始时**若场上没有其他己方单位，获得力量 +2 与
	## 「受到的攻击伤害减半」—— 实时扫场面（`_refresh_hecaton`），塔一倒就生效、
	## 己方再来新单位就失效。两座塔在场时它只是普攻 8 的普通大哥。
	## 量产型赫利俄斯（R152）：在场时**除自己以外**的己方单位「受到的技能伤害减半
	## （向上取整）」—— 实时扫描（`FieldState.has_mass_helios`），塔被打掉立刻失效。
	##
	## 取舍：两座塔各 30 血、打人 6，还压着全场的技能流；拆掉它们大哥就会狂暴
	## （10 攻 + 攻击减半）。先拆塔还是先磨 50 血的大哥，就是这关的核心决策。
	## ⚠️ R969：量产型赫利俄斯多了一条「**场上没有其他盟友时死亡**」——
	##    两座塔自己不算盟友，所以**先点掉赫卡同克瑞斯，两座塔会跟着一起倒**：
	##    这是「先拆塔」之外的第二条捷径，同时也意味着这关的塔不再是独立血条，
	##    而是大哥的「挂件」（`_lonely_mass_helios()` 在回合开始与任意单位离场后各查一次）。
	## ⚠️ 站位按 `Vector2i(行, 列)`（board key 语义，敌方占 row 0~2，row 0 = 最后排）：
	##    大哥 (0,1) 坐镇后排中央，两座塔 **(2,0)/(2,2) 顶到前排**。
	## R366（用户口径「百臂工厂需要加强，让那个敌方工事攻击距离+1且移动到敌方前排
	## (2,0) 和 (2,2)」）：塔从中排挪到前排，程 1 → 2；程的加强写在元组第 8 项
	## `{"range_bonus": 1}`（**只加强这一关**，卡库 9137 仍是程 1）。
	##    距离是**曼哈顿**：塔窝在中排 row 1 程 1 时够得着的只有自家半场，等于纯肉盾；
	##    顶到前排 row 2 程 2 才真能打到我方 (3,0)/(3,1)/(4,0) 一带 —— 这才是「加强」，
	##    同时也把「前排被塔占住、中路 (2,1) 留一个口」的取舍摆到玩家面前。
	## ⚠️ 摆放顺序：赫卡同克瑞斯写在**数组最前**（与 _sun_forge 的赫利俄斯同理 ——
	##    光环源先上场，随后 `_refresh_hecaton` 才能立刻把它算进「唯一单位」判定）。
	return {
		"name": "百臂工场",
		"key": "hecaton",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9136, "赫卡同克瑞斯", 7, 100, 2, 1, Vector2i(0, 1)],
			[9137, "量产型赫利俄斯", 6, 33, 2, 0, Vector2i(2, 0), {"range_bonus": 1}],
			[9137, "量产型赫利俄斯", 6, 33, 2, 0, Vector2i(2, 2), {"range_bonus": 1}],
		],
		"tutorial": [],
	}


static func _assembly_line() -> Dictionary:
	## 第二层·普通敌人-简单（R158「量产流水线」）：前排左右各一只量产型俄倪厄
	## （9131，5/45 程1 速1），后排中央一座量产型赫利俄斯（9137，**工事** 6/30 程1 速0）。
	## 塔在场 → 塔以外的己方单位「受到的技能伤害减半（向上取整）」—— 实时扫描
	## （`FieldState.has_mass_helios`），塔一倒减半**立刻失效**。
	## 取舍：先拆 30 血的塔（好拆，但它一直压着法术流），还是硬吃减半把两只 45 血
	##   的俄倪厄磨掉。塔在后排够不到人，所以「拆塔」几乎不挨打 —— 这关的教学点
	##   就是让你认出「减半是从哪来的」。
	## ⚠️ R969：9137 现在「场上没有其他盟友时死亡」—— 先清掉两只俄倪厄，塔会当场自毁；
	##    反之流水线装配（9147）之后召唤出来的塔如果场上已经没有盟友，也会立刻倒下。
	## R219 效果卡「流水线装配」（9147）：**每过 3 回合**，随机从量产型俄倪厄（9131）
	##   与量产型赫利俄斯（9137）中召唤一个到己方半场空格 —— 这关从此是「拆不完的产线」：
	##   拖得越久，塔（技能减半）与兵（5 攻 45 血）都会越滚越多，逼玩家别再磨、尽快拆塔。
	## ⚠️ 站位按 `Vector2i(行, 列)`：俄倪厄 (2,0)/(2,2) 顶前排，塔 (0,1) 坐后排中央。
	return {
		"name": "量产流水线",
		"key": "assembly_line",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9137, "量产型赫利俄斯", 6, 33, 1, 0, Vector2i(0, 1)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 0)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 2)],
		],
		"enemy_effects": [9147],
		"tutorial": [],
	}


static func _mass_anvil() -> Dictionary:
	## 第二层·普通敌人-简单（R158「量产铁砧」；R397 一只 → **三只**并加践踏）：
	## 后排**一字排开三只**量产型赫菲斯托斯（9138，4/50 程1 速1）。
	##   * 「量产锻造」——**亲自击杀**我方单位时，在**己方半场随机空格**锻造一只
	##     量产型俄倪厄（9131，5/45 程1 速1）（挂 `_credit_kill` + `_mass_heph_kill_forge`，
	##     走引擎 rng → 回放可复现）；
	##   * 「践踏」（R397，与 Boss 版 9135 同一条 `_trample_chain`）——击杀时溢出的伤害
	##     沿**同一列**继续打下一个我方单位，整列打穿后直击我方 HP。
	## 与 Boss 版赫菲斯托斯（9135）的差别：**没有「空转成长」那半边** ——
	##   它不会自己越长越疼，纯粹是「你送一个头它就多一只兵」+ 溢出穿列。
	## 三只同款：题面从「别让它拿到最后一刀」变成「**三条列上都得防溢出**」——
	##   每只只有 4 攻，正面硬顶并不疼，疼的是滚起来的兵和被穿到后排的溢出。
	## ⚠️ 站位按 `Vector2i(行, 列)`（敌方占 row 0~2，row 0 = 最后排）：
	##    三只全放 (0,0)/(0,1)/(0,2) 后排一字 —— 速 1 要走两步才够得着我方，
	##    给玩家留出「先手点掉列头 / 摆薄前排」的决策时间。
	return {
		"name": "量产铁砧",
		"key": "mass_anvil",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9138, "量产型赫菲斯托斯", 4, 55, 1, 1, Vector2i(0, 0)],
			[9138, "量产型赫菲斯托斯", 4, 55, 1, 1, Vector2i(0, 1)],
			[9138, "量产型赫菲斯托斯", 4, 55, 1, 1, Vector2i(0, 2)],
		],
		"tutorial": [],
	}


static func _argos_mobilize() -> Dictionary:
	## 第二层·普通敌人-**困难**（R174「百眼动员」；**R935 由普通敌人-简单上调**）：中排左右各一只量产型阿尔戈斯
	## （9142，**7/35** 程2 **速2**），带「百眼」trait —— **在场时每单位只发动一次**
	## （`Placement.ability_used`，离场再上场算新单位）：**攻击命中单位**时，在
	## **己方后排**（row 0）召唤一只量产型俄倪厄（9131，5/45 程1 速1），并使其
	## **移动速度 +1**（`Placement.summon_haste`，随单位离场消失，不烤进 CardData）；
	## 后排满则退到己方半场随机空格（引擎 rng → 回放可复现）。
	## 取舍：速 2 的中排阿尔戈斯一两步就压到脸上，每只只有一次「攻击换一只 2 速俄倪厄」
	##   —— 是让它们尽早把这一拍打出来（早点召唤、早点多一只咬人的），还是卡射程 /
	##   先点掉一只让它连发动机会都没有，就是这关的决策点。两只**各自独立**计数。
	## ⚠️ 与量产铁砧（9138）的区别：那个要**亲手击杀**才锻造；这个只要**攻击命中**。
	## R219：后排中央 **(0,1)** 再加一座**量产型赫利俄斯**（9137，工事 6/30）——
	##   塔在场 → 塔以外的己方单位「受到的技能伤害减半（向上取整）」，于是两只阿尔戈斯
	##   和被它们召唤出来的俄倪厄全都变硬；拆塔又得先越过中排那两只 7 攻的阿尔戈斯。
	## ⚠️ 站位按 `Vector2i(行, 列)`（board key 语义，敌方占 row 0~2，row 0 = 最后排）：
	##    塔 (0,1) 坐后排中央，两只阿尔戈斯 (1,0)/(1,2) 扎中排左右，给玩家留出一拍反应时间。
	return {
		"name": "百眼动员",
		"key": "argos_mobilize",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
		[9142, "量产型阿尔戈斯", 7, 39, 2, 2, Vector2i(1, 0)],
		[9142, "量产型阿尔戈斯", 7, 39, 2, 2, Vector2i(1, 2)],
			[9137, "量产型赫利俄斯", 6, 33, 1, 0, Vector2i(0, 1)],
		],
		"tutorial": [],
	}


static func _hammer_line() -> Dictionary:
	## 第二层·普通敌人-简单（R936「重锤阵线」，R937 力量 20→15，R939 15→14；
	##   **R995 中排中央补一只量产型赫尔墨斯**，编成 2 → 3）：
	## 中排左右各一只**重锤守卫**（9295，14/80 程1 速1）。两条机制都挂在引擎的唯一出口上：
	##   * 「每次攻击后力量 -1，**最低 5**」（`Placement.hammer_loss` → `effective_power()`）：
	##     第一次挥下来是 14 点，之后 13 / 12 / … / 5 —— 它是**慢性**的，越拖越软；
	##     但掉到 5 就不会再掉（R939 店长口径），所以「拖到它没牙」有个尽头；
	##   * 「生命低于一半时移动速度 +1」（`effective_speed()` 出口，判据 `health*2 < card.health`）：
	##     打残了它反而走得更快，想磨死它就得接受它更快压到脸上。
	## 题面：14 攻压得住前期绝大部分单位（初始卡组最高 8 血的墙也就能挡一下），硬顶仍会连着掉肉；
	##   但只要**拖住不接**（挡刀 / 换位 / 卡住它的推进路线），它会自己越来越弱。
	## ⚠️ 站位按 `Vector2i(行, 列)`（敌方 row 0 = 最后排）：两只都扎中排 (1,0)/(1,2)，
	##   射程 1 意味着要先推进一格才够得着，给玩家留出一拍反应时间。
	## R995（店长口径「中排加一个量产型赫尔墨斯」）：中排中央 **(1,1)** 补一只
	##   **量产型赫尔墨斯**（9188，装甲运输车 5/55 程1 速1）—— 没有「行动力成长」、不疾行，
	##   纯粹是中排的一块厚肉：5 攻不疼，但 55 血把左右两只重锤守卫隔开，
	##   「先点哪一只」变成「要么从中路硬凿穿，要么绕两肋」，也给两只 14 攻的挡出一条缓冲带。
	##   另：中排三格开局全占满，我方从中排突进的路只剩打掉 / 逼走其中一只才开得出来。
	return {
		"name": "重锤阵线",
		"key": "hammer_line",
		"tier": TIER_NORMAL_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
		[9295, "重锤守卫", 14, 88, 1, 1, Vector2i(1, 0)],
		[9295, "重锤守卫", 14, 88, 1, 1, Vector2i(1, 2)],
		[9188, "量产型赫尔墨斯", 5, 61, 1, 1, Vector2i(1, 1)],
		],
		"tutorial": [],
	}


static func _jet_raid() -> Dictionary:
	## 第二层·精英敌人-简单（R937「喷气突袭」；R938 补后排中央）：**后排左右各一只
	## 喷气机甲**（9296，17/127 程1 速1）**＋ 后排中央一只重锤守卫**（9295，14/80 程1 速1）。
	## 两条机制合起来的题面是「站位与节奏」：
	##   * **直线两格推进**：每回合能沿同一条直线走 2 格（卡面「移动 1 格后可以再向同一个
	##     方向移动 1 格」）—— 从后排出发两拍就能压到脸上，但**不能拐弯**：
	##     把单位摆在它那条直线上顶住，或者逼它只能横移，就等于把它钉住；
	##   * **攻击三段**：先**击退 1 格**（若可能）→ 造成伤害 → **眩晕 1 回合** → **自己挨 15 点伤**。
	##     于是「顶上去挡」不是白挡：挨一下的单位会被推开一格、并被定住一个自己回合，
	##     前排阵型会被逐个拆开；而它每挥一次就自损 15 点（R939 取代「力量 -2」）——
	##     120 血够它挥 8 次，**拖到第 8 次它自己就散架了**，所以「龟住不接」在这里是有回报的，
	##     击退方向取「远离攻击者」的主轴 —— 正面对上时被推向我方后排，斜角贴上时被横推，
	##     所以摆位要留出「被推开之后会落到哪」的余量。
	## ⚠️ 站位按 `Vector2i(行, 列)`（敌方 row 0 = 最后排）：两只机甲在**后排 (0,0)/(0,2)**，
	##    重锤守卫在**后排中央 (0,1)**（R938 店长口径）。程 1 意味着必须先推进才够得着，
	##    给玩家两拍反应时间。
	## ⚠️ 后排三格正好是敌方的三个 HP 格：**开局全被占满** → `hp_targets()` 返回空，
	##    玩家的直击 HP 口被这堵墙挡住，必须先打掉 / 逼走其中一只才开得出口。
	return {
		"name": "喷气突袭",
		"key": "jet_raid",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"intro": "……推进器已点火。别站在原地。",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9296, "喷气机甲", 17, 140, 1, 1, Vector2i(0, 0)],
			[9296, "喷气机甲", 17, 140, 1, 1, Vector2i(0, 2)],
			[9295, "重锤守卫", 14, 88, 1, 1, Vector2i(0, 1)],
		],
		"tutorial": [],
	}


static func _twin_cannon() -> Dictionary:
	## 第二层·普通敌人-困难（R158「双机炮阵」）：前排左右各一只量产型俄倪厄
	## （9131，5/45 程1 速1），敌方效果卡「充能巨炮 9139」——
	## **己方每个回合开始时**，随机破坏**一个敌方单位**（= 我方单位，走引擎 rng）。
	## 于是这关的题面是「站不住场」：每回合固定少一个单位，前线迟早被两只俄倪厄压穿。
	## 取舍：铺得越多，炮的期望损失被摊得越薄（但每只都扛不住 5 攻）；
	##   只留少量高质量单位，则每一下都掉肉。玩家要在「数量」和「质量」之间选一边。
	## ⚠️ 破坏走唯一口 `_destroy`（离场记账 / 死亡 / 击杀记功与别处完全一致），
	##   不是另起一套删除；没有可破坏的目标时静默跳过（只打日志）。
	return {
		"name": "双机炮阵",
		"key": "twin_cannon",
		"tier": TIER_NORMAL_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 0)],
			[9131, "量产型俄倪厄", 5, 45, 1, 1, Vector2i(2, 2)],
		],
		"enemy_effects": [9139],
		"tutorial": [],
	}


static func _metrology_works() -> Dictionary:
	## 第二层·精英敌人-困难「计量工坊」（R758；**R778 由普通困难升到精英困难**）：
	## 三个「文职」单位排成一列。
	##   后排 常数测量员 9260（0/60 程1 速1）—— **作为行动的代替**分配 16 点伤害
	##     （`GameEngine._surveyor_act`）：由近及远、打倒一个把剩下的给下一个，
	##     分不完的打到玩家 HP；**这一次没打到 HP 就自己眩晕一回合**。
	##     题面由此成立：「拿一个够厚的单位堵住它」= 它每两回合才动一次；
	##     场上空着 = 每回合 16 点直接糊脸，两回合就送走 20 血的玩家。
	##   中排 精密计算者 9261（6/60 程1 速2）—— 我方**盟友或工事**入场后生命 > 15 就被压到
	##     15（`_compute_cap_tick`，在所有入场增益之后）。高血单位铺场不再是无脑解。
	##   前排 负载增量员 9262（4/60 程1 速1）—— 每回合往我方抽牌库塞一张「攻击」+ 一张
	##     「木栅栏」（`_loader_tick`）：牌库被稀释，木栅栏还会占场。
	## 三只都是 80 血（R778：60 → 80，随档位一起上调）：这关不拼「一口气拆掉后排」，
	## 而是拼「谁去堵、堵多久」。
	return {
		"name": "计量工坊",
		"key": "metrology_works",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"enemy_growth": LAYER2_GROWTH,
		"starting_hand": 0,
		"enemy_units": [
			[9260, "常数测量员", 0, 88, 1, 1, Vector2i(0, 1)],
			[9261, "精密计算者", 6, 88, 1, 2, Vector2i(1, 1)],
			[9262, "负载增量员", 4, 88, 1, 1, Vector2i(2, 1)],
		],
		"tutorial": [],
	}


## 「巨炮防线」专属成长曲线（R539）：**每回合 +1 力量，不封顶**。
## 与 `LAYER2_GROWTH`（第 2 回合起每 2 回合 +1、封顶 +4）刻意不同 —— 这一关只有一门
## 不会移动的巨炮（R540 三合一），压力必须靠「时间」而不是「走位」累积：拖得越久，每一下越疼。
## 与沉睡互不干扰：成长走 `_tick_enemy_growth()`（我方回合开始推进），沉睡走
## `_sleep_tick()`（敌方回合结束 -1）—— 睡着的两回合里力量一样在涨。
const LASER_GROWTH := {
	"start_turn": 1,    # R952：初始力量已写进卡面（5 → 6），第 1 个我方回合再 +1
	"period": 2,        # R952：每 2 回合（原每回合）—— 成长频率减半
	"inc": 1,           # +1 力量
	"cap": 99,          # 不封顶（卡面「每 2 个回合力量 +1」）
}


static func _laser_line() -> Dictionary:
	## 第二层·**精英敌人-困难**「巨炮防线」（R539 三炮版 → R540 三合一 → **R722 抬档 + 改两列**）：
	## 中排正中**一门激光巨炮**
	## （9241，工事 5 力 / 400 血 / 程 0 / 速 0），开局**沉睡 2 回合**（沿用 `沉睡` trait：
	## 回合结束 -1、受到伤害也 -1，与恶魔鸭 9116 同一套）。
	##
	## 题面：它**不能进行常规攻击**（程 0），全部威胁是每回合那一次「齐射」——
	## **随机两列各打一次**（R722）：每列对**该列第一个**敌方单位造成等同于力量的伤害；
	## 哪一列空着，哪一列就直接轰对方 HP（`GameEngine._laser_cannon_act()`，与 attack_hp
	## 同一条 HP 伤害口）。打哪两列在**玩家回合开始**就定下来、界面亮提示线
	## （`_laser_aim_mark` → `state.laser_aim_cols`），玩家有一个完整回合可以挪人/补位。
	## 于是「三列都站满」不再是唯一解：读提示线、把兵放到**这两列**上即可，
	## 但没读对就是两笔 HP —— 这关的强度从「铺满」挪到了「读牌」。
	##
	## 数值：125×3 的血并成 **400**（一门要当三座拆，所以更厚）；每 2 个回合力量 +1
	## （`LASER_GROWTH`，不封顶）。前两回合它在睡，玩家有 2 轮「免费」窗口去抢血 / 铺场；
	## 第 3 个敌方回合起每一下都比上一下重。
	## 正解仍是拆炮（`clear_win`：清光场上单位即胜），而不是靠程 3 直击后排 HP ——
	## 60 点敌方 HP 本来也不该被绕过。
	return {
		"name": "巨炮防线",
		"key": "laser_line",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"enemy_growth": LASER_GROWTH,
		"starting_hand": 0,
		"enemy_units": [
			[9241, "激光巨炮", 6, 440, 0, 0, Vector2i(1, 1)],
		],
		"tutorial": [],
	}


static func _steel_fortress() -> Dictionary:
	## 第二层·精英敌人-困难（R149）：后排左边一只量产型赫卡同克瑞斯（9133，3/35 程1 速1），
	## 前排中间一只俄倪厄（9132，9/89 程1 速1，**自带双动**），
	## 后排中央一座量产型赫利俄斯（9137，**工事** 6/30 程1 速0）。
	##
	## R424（用户口径「厄倪俄太弱了」）：她原先站后排右边、只有 50 血 —— 玩家可以完全
	## 绕开她先拆塔，她连一轮双动都放不满。现在她**顶到前排中间**当肉盾（血 50 → 80），
	## 后排补一座量产型赫利俄斯：**除自己以外**的己方单位受到的**技能伤害减半**，
	## 于是她和赫卡同克瑞斯都硬了一截，「先拆塔、留着她慢慢磨」这条路也不再免费。
	## ⚠️ 9137 的减伤在**承伤那一刻**现查场上（`field_state.mass_helios_on_side`），
	##    不依赖摆放顺序 —— 不同于 9130 赫利俄斯（那双动是 `place()` 时结算、必须写最前）；
	##    这里仍把她写在数组最前，只是沿用同一条阅读习惯。
	##
	## 赫卡同克瑞斯身上带**铸造倒计时**：**我方回合结束** -1，减到 0 时破坏自身、
	## 在**原地**立起一座钢铁要塞（9134，工事 5/100 程2，嘲讽）。
	## ⚠️ 这不是死亡 —— 被玩家提前打掉就什么都不会留下（卡面已写明）。
	## 于是这关的取舍是：**5 个回合内**是先把 35 血的赫卡同克瑞斯拆掉（要塞就永远
	## 不会出现），还是先应付那只每回合打两轮、还往你卡组塞「破绽」的 10 攻俄倪厄（80 血）。
	## 真让要塞立起来，玩家要面对 100 血 + 嘲讽 + 攻程 2 的工事，再往后才轮得到俄倪厄。
	return {
		"name": "钢铁要塞",
		"key": "steel_fortress",
		"tier": TIER_ELITE_HARD,
		"layer": GameLayers.LAYER_TWO,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9137, "量产型赫利俄斯", 6, 33, 1, 0, Vector2i(0, 1)],
			[9133, "量产型赫卡同克瑞斯", 3, 66, 1, 1, Vector2i(0, 0)],
			[9132, "俄倪厄", 9, 122, 1, 3, Vector2i(2, 1)],
		],
		"tutorial": [],
	}


static func _captain() -> Dictionary:
	## 精英敌人-简单：后排中间鸭子队长（6/55，一回合行动两次；R175 8→7 攻、R449 7→6 攻 / 50→55 血），
	## R480：后排左右各一只鸭子骑士护航 —— 原来骑士在中排 (1,0)/(1,2)，现在整条阵线压到最后排一行
	## （骑士(0,0) / 队长(0,1) / 骑士(0,2)），开打时它们要多走一格才够得到我方。
	return {
		"name": "鸭子队长登场",
		"key": "captain",
		"tier": TIER_ELITE_EASY,
		"layer": GameLayers.LAYER_DEFAULT,
		"deck_key": "starter",
		"player_hp": 20,
		"enemy_hp": 30,
		"turn_limit": -1,
		"shuffle": true,
		"enemy_ai": true,
		"starting_hand": 0,
		"enemy_units": [
			[9012, "鸭子队长", 6, 55, 1, 1, Vector2i(0, 1)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 0)],
			[9001, "鸭子骑士", 3, 30, 1, 2, Vector2i(0, 2)],
		],
		"tutorial": [],
	}
