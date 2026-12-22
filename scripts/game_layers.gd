class_name GameLayers
extends RefCounted
## 「层」定义 —— 地图的大章节（第一层 / 第二层 ……），内容按层隔离、可显式混用。
##
## 一张地图必定属于某一层（`RogueMap.generate(rng, layer)`）；
## 该地图上出现的战斗关卡（GameLevels 里带 layer 的关卡）与事件
## （LAYERS 里 events 表列出的子类型），都只从「本层的内容池」里取。
##
## 内容池由 content_layers 决定（战斗关卡与事件都取自这些层）：
##   * 第一层 = [1]      —— 只用第一层自己的内容；
##   * 第二层 = [2]      —— 只用第二层自己的内容（专属关卡 + 专属事件）；
##   * 未配置的层 = []    —— 拿不到任何内容（不会顺手继承第一层）。
## 各层内容互不串层：第二层地图不会出现第一层的关卡/事件，反之亦然。
##
## 新增一层：
##   1) 在 LAYERS 里加一条 {name, content_layers, events}；
##   2) 给该层的关卡打上 `"layer": <层号>`，事件写进该层的 events 表。
##
## 层内字段：
##   * name            层名（地图标题栏显示）
##   * content_layers  本层内容池包含哪些层（决定关卡/事件从哪几层取；
##                     第三层 = [2, 3]：关卡借第二层、Boss 是自己的）
##   * events          事件节点子类型的权重（相对权重，本层内归一化；0 = 本层不出现）
##
## 「全层通用」的事件写进**每一层**的 events 表（如遗忘之泉 oblivion）。
## 内容仍按层隔离 —— 没有「继承上一层事件」这种隐式行为，都要显式登记。

const LAYER_DEFAULT := 1      # 第一层
const LAYER_TWO := 2          # 第二层
## R309（用户口径）：第三层**先把事件登记上**，不影响当前游玩 ——
## 它的战斗关卡还没做，所以 `next_layer()` 里加了「下一层必须有战斗关卡才算数」的判据，
## 打完第二层 Boss 仍然是整局通关。等第三层关卡落地时，这一层的事件自动就位。
const LAYER_THREE := 3        # 第三层（R356：5 格直道 + 启示者；关卡借第二层精英）

const LAYERS := {
	1: {
		"name": "第一层",
		"content_layers": [1],
		# 事件子类型权重（相对权重，本层内归一化；0 = 本层不出现）。
		# 「鸭之凝视 / 一袋米抗几楼」已挪到第二层 —— 本层不再出 gaze。
		# R128：**事件房间不再遭遇战斗** —— 原先的 "monster"（遭遇怪物）条目已移除。
		# R514（用户口径）：**鸭鸭低语不再单独作为事件** —— 原 "whisper": 27 已删，
		#   改为第二层起点「卷卷三选一」的一个候选（`RelicRepo.layer2_ids()` 加 6010）。
		#   `event_scene` 的 whisper 分支保留，只服务旧存档 / `--whisper` 演示。
		"events": {
			"struggle": 18,   # 挣扎（失去生命换金属龙）
			"arcane": 18,     # 奥秘之泉（第一层专属）：奥秘护符 / 随机效果或技能牌三选一
			"oblivion": 14,   # 遗忘之泉（全层通用）：可从卡组删一张卡，或离开
			"smith": 12,       # 鸭鸭工匠（R110，全层通用）：把卡组里一张卡变成「2 费铁栅栏」
			# R512（用户口径）：`treasure`「卡牌宝箱」已从事件池移除 ——
			# 事件房不再发卡牌奖励（奖励页已经有卡牌奖励，事件房重复）。
			# `event_scene` 的 treasure 分支保留，只为旧存档 / `--treasure` 演示。
			"delivery": 20,  # 运送委托（R200，第一层专属）：选 1~6 张「货物」入卡组
			"lake_lady": 16,  # 湖中仙女（R305，第一层专属）：谎言删一张初始卡 / 诚实得随机史诗卡
			"divination": 14,  # 占卜室（R308）：占卜后随机 4 种幻象，每种两个解读（卡 / 道具）
			"snow_leopard": 14,  # 雪豹出现（R446）：雪豹闭嘴得「烟斗」/ 投喂芝士得卡「雪豹」
			"adventurer": 14,  # 冒险家的遗物（R447）：看笔记得「冒险笔记」/ 拿工具得「燧石」
			"martial": 16,  # 武术大师（R473，第一 / 二层共用）：乱打 / 飞踢 / 冲拳 三选一
			# R763d（用户口径「改为一层事件」）：奇异雕像从第二层挪来。
			# 祭拜 → 接下来三场战斗必定掉落工具；摧毁 → 工具栏用「石头」填满。
			"statue": 16,
			# R793（店长口径「新增一层事件」）：林中的剑 —— 拔剑失去 13 点最大生命，
			# 换道具「圣剑」（每场战斗使用的第一个盟友 +10 力量）/ 转身离开。
			# 与「挣扎」同属第一层「拿血换强度」那一类，代价走 `RunState.lose_max_hp()`。
			"sword": 16,
			# R842（店长口径「新增一层事件 龙石板」）：溪边苔上一块刻着翼龙的土黄石板 ——
			# 把它当「强力的龙」→ 一张盟友 / 工事附魔「力量 +5」（事件独有附魔 brawn，R1066 由 +8 下调）；
			# 当「尊贵的龙」→ 道具「稀有价值」6090（同名卡削到 3 张，每因此效果删一张失 5 点
			# 生命；会当场致死时这个选项不可选）。与「林中的剑」同属「石板 / 图腾」那一类。
			"dragon_slab": 16,
			# R1017（店长口径「洞穴（枭熊）改为 1 层事件」）：从第二层挪来 —— 唯一一个
			# **会打架**的事件房：探索 → 进事件专属关卡「洞穴」（枭熊）→ 胜利后固定领
			# 传说卡「枭熊」；离开 → 什么都不发生。关卡不进 builtin_levels，只由这个事件开。
			"cave": 16,
		},
	},
	2: {
		"name": "第二层",
		# 专属内容：只用第二层自己的关卡与事件（不再混用第一层）
		# 本层专属事件：鸭梨山大（pear，获得道具「鸭梨」）
		#               绝赞五换一（hero，随机删 5 张不同名的卡 → 得「英雄」）
		# R573：蓝色大肥鱼（bluefish）事件已删除，不再登记，别照旧文档补回来。
		# 从第一层挪来的：鸭之凝视（gaze，获得道具「一袋米抗几楼」）
		"content_layers": [2],
		"events": {
			"pear": 20,       # 鸭梨山大（第二层专属事件）
			"hero": 20,       # 绝赞五换一（第二层专属）：随机删 5 张不同名的卡 → 得「英雄」
			"gaze": 18,       # 鸭之凝视（原第一层事件，现归第二层）：获得「一袋米抗几楼」
			"apple_doctor": 18,  # 苹果与医生（R244，第二层专属）：收下苹果（+7 最大生命并回满）或放弃
			"oblivion": 14,   # 遗忘之泉（全层通用）：可从卡组删一张卡，或离开
			"smith": 12,       # 鸭鸭工匠（R110，全层通用）：把卡组里一张卡变成「2 费铁栅栏」
			# R305：卡片商人（第二层）。R309 起第三层也登记了（见 LAYERS[3]）。
			"card_merchant": 16,
			# R308：占卜室（R309 起第三层也登记了，见 LAYERS[3]）。
			"divination": 12,
			# R351 赏月（第二层专属）：失去全部金币换「月亮」，或直接拿「硬币」。
			"moon": 20,
			# R454 熔炉（第二层专属）：投一件身上的道具进炉子 → 换回随机道具（传奇换两件）。
			"furnace": 18,
			# R458 契约的核心（第二层专属）：订立契约得道具「咒缚」/
			# 取走核心 → 献祭一张伤害技能牌，把它的第一段伤害变成附魔。
			"core_contract": 16,
			# R1017（店长口径「洞穴（枭熊）改为 1 层事件」）：**已挪到 LAYERS[1]**。
			# 不要照旧文档补回来 —— 第二层现在 15 种子类型。
			# R473 武术大师（第一 / 二层共用）：学点简单的（当场得「乱打」）/
			# 学点真本事（2 场战斗后得「飞踢」）/ 要学绝技（2 场精英或 Boss 后得「冲拳」）。
			"martial": 16,
			# R555 飞行器（第二层专属）：使用飞行器 → 在地图上任选一格没走过的房间传送过去
			# / 不移动。R575：**不消耗巧克力**；巧克力见底（入夜）时遇不到这个事件。
			# 事件格子生成时不预定内容，进房那一刻才按当下的巧克力决定
			# （唯一口 `RunState.resolve_event_kind()`，判据见 FLYER_MIN_CHOCOLATE）。
			"flyer": 16,
			# R794（店长口径「新增二层事件」）：巧克力工厂 —— 选项 1 可以连点四次：
			#   免费 1 巧克力 / 失 5 上限 1 块 / 失 15 上限 1 块 / 失 25 上限得卡「巧克力工厂」。
			# 「巧克力」是行动力资源（RunState.chocolate），发放走 `RunState.add_chocolate()`；
			# 上限代价走 `RunState.lose_max_hp()`（与林中的剑同一口）。
			"factory": 16,
			# R807（店长口径「新增事件 诡异洋房」）：一栋不该有人住却亮着灯的洋房。
			#   探索 → 当场开一次奖励页（一件随机**传奇**道具 + 一组**史诗**卡牌，
			#   走 `pending_rewards` / `RewardPanel`，**不挂战斗胜利面板**）
			#   ＋ 强制塞一张诅咒「诅咒娃娃」9276 进卡组；
			#   离开 → 什么都不发生。
			#   收益是全场最高的那一档（传奇道具 + 必定史诗），代价是**贯穿整局**的持续掉血，
			#   所以只在第二层登记。
			"haunted_house": 16,
			# R754 奇异雕像：原登记在本层（R763d 用户口径「改为一层事件」→ 已挪到 LAYERS[1]）。
			# **不要照旧文档补回来** —— 第二层现在 15 种子类型（R1017 洞穴也挪走了）。
		},
	},
	3: {
		"name": "第三层",
		# R356：本层的战斗关卡=**启示者**（唯一一个，layer 3），精英节点按用户口径
		# **沿用第二层**（直道第 2 格固定是精英战斗）→ `content_layers` 写 [2, 3]：
		#   关卡池 = 第二层的普通 / 精英 + 本层的 Boss；
		#   **R506b：精英节点只取第二层的困难档**（`GameLevels.third_elite_pool()`，
		#   3 关），不是 content_layers 摊开的全部 7 关；
		#   `boss_pool(3)` 仍只认「本层专属 Boss」，所以摇到的必然是启示者。
		# R792（用户口径「事件不再注册到第三层」）：**整张 events 表已删除**。
		#   第三层地图只有 5 个固定格、没有事件节点，登记在这里的四种事件本来就
		#   一次都抽不到；留着只会让 `event_weights(3)` 报一份假的可遇清单。
		#   `has_events(3)` 现在恒为 false —— 事件池只有第一 / 第二层。
		"content_layers": [2, 3],
	},
}

# 事件子类型 → 显示名（日志 / 界面用）。
# relic_chest 不是随机事件，而是 event_scene 里「开箱得道具」的固定分支。
# R128：5×7 格子地图里它由「大宝箱房」（固定两角）触发，不再有「整层宝箱」的概念。
const EVENT_NAMES := {
	"whisper": "鸭鸭低语",
	"struggle": "挣扎",
	"gaze": "鸭之凝视",
	"pear": "鸭梨山大",
	"hero": "绝赞五换一",
	"apple_doctor": "苹果与医生",
	"arcane": "奥秘之泉",
	"oblivion": "遗忘之泉",
	"smith": "鸭鸭工匠",
	"card_merchant": "卡片商人",
	"lake_lady": "湖中仙女",
	"divination": "占卜室",
	"moon": "赏月",
	"furnace": "熔炉",
	"core_contract": "契约的核心",
	"cave": "洞穴",
	"snow_leopard": "雪豹出现",
	"adventurer": "冒险家的遗物",
	"martial": "武术大师",
	"flyer": "飞行器",
	"statue": "奇异雕像",
	"sword": "林中的剑",
	"dragon_slab": "龙石板",
	"factory": "巧克力工厂",
	"haunted_house": "诡异洋房",
	"delivery": "运送委托",
	"delivery_done": "委托完成",
	"treasure": "卡牌宝箱",
	"relic_chest": "宝箱层",
}


static func exists(layer: int) -> bool:
	## 该层是否已实现（有配置）。
	return LAYERS.has(layer)


static func layer_name(layer: int) -> String:
	## 层名（未配置时退回「第 N 层」）。
	var cfg: Variant = LAYERS.get(layer, null)
	return GameI18n.source(str(cfg["name"])) if cfg != null else GameI18n.ui("shared", "LAYER_FALLBACK_NAME", "第 %d 层") % layer


static func content_layers(layer: int) -> Array[int]:
	## 本层「内容池」包含的层号：地图上的关卡/事件从这些层里取。
	## 未配置的层返回空数组 —— 内容按层隔离，别的层不会顺手拿到第一层的内容。
	var cfg: Variant = LAYERS.get(layer, null)
	if cfg == null:
		return []
	var out: Array[int] = []
	for x in cfg.get("content_layers", [layer]):
		out.append(int(x))
	return out


static func next_layer(layer: int) -> int:
	## 本层的下一层；0 = 没有下一层（打完本层 Boss 即整局通关）。
	## ⚠️ R309：还要**真的有战斗关卡**才算「有下一层」——
	##    第三层目前只登记了事件表（没有关卡），若只判 `LAYERS.has()`，
	##    打完第二层 Boss 会把玩家送进一张没有任何战斗的地图。
	var nxt := layer + 1
	if not LAYERS.has(nxt):
		return 0
	if GameLevels.levels_of_layer(nxt).is_empty():
		return 0
	return nxt


static func event_weights(layer: int) -> Dictionary:
	## 本层事件子类型的权重表 = 本层「内容池」里所有层的 events 表相加
	## （内容已按层隔离：第二层只用 [2]，所以只出第二层的专属事件）。
	## **未配置的层返回空表** —— 内容按层隔离：别的层不会顺手拿到第一层的事件。
	var out := {}
	for cl in content_layers(layer):
		var cfg: Variant = LAYERS.get(cl, null)
		if cfg == null or not cfg.has("events"):
			continue
		var ev: Dictionary = cfg["events"]
		for k in ev:
			# R817：试玩版只出基线内的事件（新事件默认不进试玩）。
			# `event_kinds()` / `has_events()` / 地图生成全读本函数，一处收口。
			if GameBuild.is_demo() and not DemoScope.allows_event(str(k)):
				continue
			out[k] = int(out.get(k, 0)) + int(ev[k])
	return out


static func has_events(layer: int) -> bool:
	## 本层是否有事件内容（没有则地图不生成事件节点）。
	var w := event_weights(layer)
	var total := 0
	for k in w:
		total += int(w[k])
	return total > 0


static func event_kinds(layer: int) -> Array[String]:
	## 本层会出现的事件子类型（不含宝箱层 relic_chest）。
	var out: Array[String] = []
	for k in event_weights(layer):
		out.append(str(k))
	return out


static func event_name(kind: String) -> String:
	return GameI18n.source(str(EVENT_NAMES.get(kind, kind)))


## R575（用户口径）：飞行器**不消耗巧克力**；巧克力见底（入夜）时根本遇不到这个事件。
## 1 块的来历：巧克力按「走进新房间」逐格扣，扣到 0 就入夜；见底时飞行器不再刷出。
## 刷出来之后飞过去也不再额外收费 —— 门槛在「遇不遇得到」，不在「用不用得起」。
const FLYER_MIN_CHOCOLATE := 1


static func event_kind_available(kind: String, chocolate: int) -> bool:
	## 该事件子类型在「当前巧克力」下能不能被遇到 —— 唯一判据口。
	## R575：只在**触发（进房）那一刻**由 `RunState.resolve_event_kind()` 使用；
	## 生成期不预定事件，别在 UI / 地图生成里另写一份 `chocolate < 1`。
	if kind == "flyer":
		return chocolate >= FLYER_MIN_CHOCOLATE
	return true


static func roll_event_kind(layer: int, rng: RandomNumberGenerator,
		used: Dictionary = {}, chocolate: int = -1) -> String:
	## 按本层权重抽一个事件子类型（权重 ≤ 0 的不会被抽到）。
	##
	## **一局只出一次（R374，R445 复核保留）**：`used` = **本局**已经出过的子类型集合
	## （`RunState.event_kinds_used`，跨层共用同一份）。在 `used` 里的子类型不再参与抽取；
	## **池子抽空了不会清空重来** —— 直接返回 `""`，由调用方把那格降级成一般战斗
	## （R575：唯一处理点 = `RunState.resolve_event_kind()`，即触发那一刻）。
	## R445（用户口径「这一局不会再出现占卜事件，除非事件用尽」）：占卜室跟其它事件走
	## **同一本账**，所以第一轮里只会撞见一次；用尽之后那格变成一般战斗，不会重开。
	## `used` 是**就地修改**的（Dictionary 传引用）。
	## ⚠️ 每层各建一份 `used` = 回到「层内不重复、换层又撞」的老毛病 —— 必须跨层共用。
	## 不传 `used`（默认空表）= 纯按权重抽、允许重复（测试 / 工具用）。
	## R575：`chocolate >= 0` 时按 `event_kind_available()` 过滤候选 —— 这是「触发时决定事件」
	## 的唯一口径（进房由 `RunState.resolve_event_kind()` 传入当下的巧克力）。
	## 传 -1（默认）= 不按巧克力过滤，保持测试 / 工具原有行为。
	var w := event_weights(layer)
	if w.is_empty():
		# R512：没有事件池就不再硬塞一张卡牌宝箱，交回空串由调用方降级
		return ""
	# 本轮候选 = 池子里权重 > 0、按当前巧克力可用、且还没被 used 占掉的
	var cand := {}
	for k in w:
		if int(w[k]) > 0 and (chocolate < 0 or event_kind_available(str(k), chocolate)):
			cand[k] = int(w[k])
	for k in used.keys():
		cand.erase(str(k))
	# R374：本局的池子已经空了 → **不重开**，交回空串让调用方降级（一局只出一次）
	# R445 复核（用户口径「这一局不会再出现占卜事件」）：**确认不清空账本**。
	# ⚠️ 试过「用尽时 `used.clear()` 重开一轮」—— 当场被 engine 断言打回：
	#    清账本 = 第一轮的记录作废 → 同一张图后半段 / 换层后又会抽到第一层出过的
	#    事件（实测「账本 3 种 / 图上 15 种」）。「跨层不重复」比「用尽后重开」重要，
	#    所以这里仍旧返回空串，由 `RogueMap._make_cells` 把那格降级成一般战斗 ——
	#    占卜室因此在一局里绝不会出现第二次。
	if cand.is_empty():
		return ""
	var total := 0
	for k in cand:
		total += int(cand[k])
	if total <= 0:
		return ""
	var roll := rng.randi_range(1, total)
	for k in cand:
		roll -= int(cand[k])
		if roll <= 0:
			used[str(k)] = true
			return str(k)
	return ""
