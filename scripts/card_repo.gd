class_name CardRepo
extends RefCounted
## 卡牌库（肉鸽版）：从 cards.json 加载全部卡。
## 初始卡组由代码引用 json 里的 8001~8003（rarity=初始），怪物卡留在 json 里（rarity=怪物）。

var _cards := {}  # id -> CardData

## R956：cards.json 是静态规则表，不应在每次出牌 / 悬停 / 校验时重新解析建库。
## 实测单次 JSON 3ms + 357 张 CardData 建表 5ms；全工程仅 GameEngine 就有 73 个调用点。
## 卡库原卡按既有约定只读；进手牌 / 上场 / 附魔时走 CardData.from_dict 做独立副本。
## mod / 热更根变化由 DataPaths.content_revision() 作废旧缓存，不把热更新卡在旧表里。
static var _shared: Dictionary = {}       # path -> CardRepo
static var _shared_revision := -1


static func clear_cache() -> void:
	_shared.clear()
	_shared_revision = DataPaths.content_revision()


static func load_json(path: String = "res://cards.json") -> CardRepo:
	var revision := DataPaths.content_revision()
	if revision != _shared_revision:
		_shared.clear()
		_shared_revision = revision
	if _shared.has(path):
		return _shared[path] as CardRepo
	var repo := CardRepo.new()
	## R789：`content/` 覆盖优先（热更），缺失或损坏时回落 pck 基线。
	var data: Variant = DataPaths.read_json(path, "cards")
	if data == null:
		push_error("cards.json 缺失或解析失败")
		return repo
	var list: Array = data if data is Array else data.get("cards", [])
	for d: Dictionary in list:
		var card := CardData.from_dict(d)
		repo._cards[card.id] = card
	_shared[path] = repo
	return repo


func get_card(id: int) -> CardData:
	return _cards.get(id)


func all_cards() -> Array[CardData]:
	## 图鉴用：cards.json 全部卡（按 id 升序）。
	var out: Array[CardData] = []
	for id: int in _cards.keys():
		out.append(_cards[id])
	out.sort_custom(func(a: CardData, b: CardData): return a.id < b.id)
	return out


func by_group(g: String) -> Array[CardData]:
	## 图鉴分组：player = 玩家卡牌图鉴 / enemy = 敌人图鉴（含敌方关卡效果）。
	var out: Array[CardData] = []
	for c: CardData in _cards.values():
		if c.group == g:
			out.append(c)
	out.sort_custom(func(a: CardData, b: CardData): return a.id < b.id)
	return out


func player_cards() -> Array[CardData]:
	return by_group("player")


func enemy_cards() -> Array[CardData]:
	return by_group("enemy")


static func demo_allows(c: CardData) -> bool:
	## R814/R817：这张卡在当前版本**存不存在**（试玩版裁掉的那批不存在）。
	## 与奖励池、图鉴、商店同源 —— 判据只在这里，不许各处再写白名单。两道闸：
	##   ① `no_demo`   = 显式否决（R814 逐张标的那 13 张，留着当「为什么裁它」的记录）；
	##   ② `DemoScope` = **准入白名单**（R817）—— 新卡默认不在基线里，所以默认不进试玩。
	##      店长口径：「修复跟着走、新增不跟着走」：改老卡的数据自动同步，新卡要进试玩
	##      必须显式加进 demo_scope.json。
	## 完整版 / 测试版恒 true（`GameBuild.is_demo()` 为假），老逻辑一行都没变。
	if c == null:
		return false
	if not GameBuild.is_demo():
		return true
	if c.no_demo:
		return false
	# 基线管的是「**奖励池可获得**的那一层」（rarity 0~2）。初始卡 / 怪物卡 / 事件专属卡
	# 本来就不进奖励池，图鉴与卡面照样要画得出来 —— 别把它们判成「不存在」。
	if c.rarity > 2:
		return true
	return DemoScope.allows_card(c.id)


func obtainable_cards(include_hidden := false) -> Array[CardData]:
	## 「可获得池」= 奖励池去掉**禁卡**那一层（R346）。
	## 为什么要单独一个口：禁卡界面必须**列出已被禁的卡**，否则玩家一点它就消失、
	## 再也点不回来（取消禁卡都做不到）。所以：
	##   * 本函数：稀有度 0~2 + 过剧情锁（不含禁卡过滤）→ 禁卡界面的列表口径；
	##   * `reward_pool()`：在本函数之上再摘掉禁卡 → 真正的随机池。
	ProfileData.ensure_loaded()
	var out: Array[CardData] = []
	for c: CardData in _cards.values():
		if c.rarity > 2 or c.traits.has("测试"):
			continue
		if c.locked and not ProfileData.is_card_unlocked(c.id):
			continue
		# R509c：event_only（事件/关卡专属，如洞穴枭熊 9213）不该进可获得池——
		# 不进随机奖励池（reward_pool 已拦），更不该出现在禁卡表里可被 ban。
		if c.event_only:
			continue
		# R814：试玩切片 —— 打了 `no_demo` 的卡不进任何可获得池（奖励 / 商店 / 事件 /
		# 禁卡表 / 图鉴都由这里或 `demo_allows()` 收口）。完整版无视这个标记。
		if not demo_allows(c):
			continue
		# R761：隐藏职业（吟游诗人）的卡**默认不进任何玩家可见的池** ——
		# 随机奖励 / 商店 / 事件 / 禁卡表全读这里，一处拦死。
		# `include_hidden=true` 只给「用吟游诗人本人开局」那条路（见 reward_pool_for）。
		if not include_hidden and PlayerClass.is_hidden_class(c.card_class):
			continue
		out.append(c)
	out.sort_custom(func(a: CardData, b: CardData): return a.id < b.id)
	return out


func reward_pool(include_hidden := false) -> Array[CardData]:
	## 肉鸽卡牌奖励的候选池：只有 普通/稀有/史诗（rarity 0~2）能通过奖励获得；
	## 初始（3）、怪物（4）与事件卡（5）排除。
	## R346 起再按玩家的**账号进度**过闸（唯一口 —— 商店 / 事件 / 奖励全都读这里）：
	##   ① 剧情锁定：`locked = true` 且还没在故事界面解锁 → 不进池（在 `obtainable_cards` 里）；
	##   ② 玩家禁卡：走 `RunState.is_card_banned()`（R352：局内 = 开局快照，
##      局外 = 账号表任意职业禁过都算）→ 不进池（就是下面这一段）。
	## 两道闸都默认「空」，所以老存档 / 新玩家看到的池子与以前完全一致。
	var out: Array[CardData] = []
	for c: CardData in obtainable_cards(include_hidden):
		if RunState.is_card_banned(c.id):
			continue
		# R467：`event_only` = 只该从事件 / 关卡奖励拿到的卡（洞穴的枭熊 9213）→ 不进随机池。
		if c.event_only:
			continue
		out.append(c)
	return out


func reward_pool_for(cid: String) -> Array[CardData]:
	## 按角色过滤后的奖励池（R47）：在 reward_pool() 的基础上**排除其他角色的卡**，
	## 避免暗影刺客摇到森林精魄的身份卡（实机曾摇到 9082 风元素）、反之亦然。
	## 结果（R757 口径）：森林精魄 **71** 张（+漩涡 9186 解除剧情锁）/ 暗影刺客 **62** 张；
	## 剧情解锁卡（locked）未解锁时不进池，episode3 看过之后暗影刺客再 +2。
	## ⚠️ 数字变了就顺手更新这一行，别再逐版往上堆历史 ——
	##    旧版在这里记过 R50~R55 的陷阱卡批次，那批卡已于 R503 全部删除。
	## cid 留空 → 不过滤（返回完整奖励池，演示 / 测试用）。
	if cid == "":
		return reward_pool()
	# R761：隐藏职业（吟游诗人）没有「本职业卡池」这一说 —— 它的玩法就是借别职业的
	# 盟友（招募）与道具（诗），所以给**含隐藏卡的完整池**（它自己那两张也在里面）。
	if PlayerClass.is_hidden_class(cid):
		return reward_pool(true)
	var out: Array[CardData] = []
	for c: CardData in reward_pool():
		if is_own_class_card(c, cid):
			out.append(c)
	return out


func is_own_class_card(c: CardData, cid: String) -> bool:
	## 该卡是否属于 cid 角色的奖励可选卡 = 本角色卡 ∪ 通用卡。
	## 通用卡 = class 字段留空（卡库现状：每张卡都有明确角色归属，暂无通用卡；
	## 将来要加通用卡，把 class 留空即可 —— 两边都能摇到）。
	return c.card_class == "" or c.card_class == cid


## 肉鸽初始卡组（13 张）：木栅栏×5 + 攻击×5 + 两张「基础盟友」+ 1 张角色专属卡。
## 基础盟友与专属卡都按角色走 PlayerClass.start_deck_ids()
## （森林精魄：树人 / 熊；暗影刺客：幽影 / 突袭）。
func starter_deck(cid := "") -> Array[CardData]:
	## cid 留空时用当前 run 的角色（RunState.player_class）。
	var cards: Array[CardData] = []
	var cls := cid if cid != "" else RunState.player_class
	for i in PlayerClass.start_deck_ids(cls):
		cards.append(_card_by_id(i))
	return cards


func _card_by_id(id: int) -> CardData:
	var c := get_card(id)
	if c == null:
		push_error("初始卡缺定义：%d" % id)
		c = CardData.new()
	return c
