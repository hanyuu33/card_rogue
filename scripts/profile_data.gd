class_name ProfileData
extends RefCounted
## 玩家档案（R346）—— 跨局的**账号级**进度：成就统计 / 剧情解锁 / 卡牌与道具解锁 / 禁卡表。
##
## 与 RunSave 的分工（别混）：
##   * `RunSave` = **这一局**的存档（`user://run_save.sav`）：开新局就作废；
##   * `ProfileData` = **这个玩家**的存档（`user://profile.json`）：开新局、结束、通关、失败，
##     进度都留着 —— 剧情解锁、卡牌/道具解锁、禁卡表全在这里。
##
## 数据形状（一个 JSON 对象，`__format__` 是版本号）：
##   stats            成就统计计数器 {stat_key: int}
##   unlocked_stories 条件已达成、可以在故事界面查看的剧情 id
##   read_stories     已经**点开看过**的剧情 id（看过的才会发放卡牌 / 道具）
##   unlocked_cards   已解锁的卡牌 id（这些卡才会进奖励池）
##   unlocked_relics  已解锁的道具 id（这些道具才会进奖励池）
##   seen_cards       **见过**的卡牌 id（R642：图鉴解锁判据）
##                    ⚠️ 与 `unlocked_cards` 是**两件事**，别混：
##                      · unlocked = 剧情解锁 → 进奖励池；
##                      · seen     = 玩家亲眼见过卡面 → 图鉴里列出来。
##   banned_by_class  玩家禁掉的卡牌 id，**按职业分组**（R352）：{职业: [卡 id]}
##                    —— 一张公用卡在三个职业的奖励池里都会出现，所以每个职业各要一个名额
##
## ── 统计键（新加统计**只在这里登记**，别在各处散着拼字符串）──
##   `boss_kill:<关卡名>`   击败该 Boss 的次数
##   `elite_kill:<关卡名>`  击败该精英关卡的次数（R597：档案 2「量产型」的判据）
##   `clear:<职业>:<难度>`  用该职业通关该难度的次数（结局那一下才记）
##   `card_play:<卡 id>`    累计使用该卡的次数
##   `kind_play:<卡类>`     累计使用该类卡的次数（盟友 / 技能 / 工事 / 效果 / 场地）
##   `relic_got:<道具 id>`  获得该道具的次数（首次 = 1，「首次获得」判据就是 >= 1）
##   `battle_win` / `elite_win` / `boss_win` / `run_win`   各类胜场
##   `run_start`            开局次数（R352：故事 1「进行任意一局游戏」的判据）
##   `run_start:<职业>`     用该职业开局的次数（R580：故事 3「用暗影刺客进行一局游戏」的判据）
##   `boss_seen:layer2`     见到第二层 Boss 的次数（R586：故事 5「在第二层见到 boss」的判据；
##                         进入 Boss 战那一刻记一次，打赢与否不算；与一层 `boss_seen` 互不相干）
##
## ⚠️ **写盘纪律**：`bump()` 只改内存 + 置脏，`flush()` 才落盘 —— 战斗中每打一张牌都写文件
##    太浪费。`flush()` 的调用点 = 战斗结算 / 剧情解锁 / 禁卡变更 / 回标题。
## ⚠️ **测试与出图必须 `set_test_mode()`**：否则会把玩家真实进度写脏（见 test_engine 顶部）。

const PATH := "user://profile.json"
const TEST_PATH := "user://profile_test.json"
const FORMAT := 1

## 统计键前缀（与上方注释同源，代码里拼键时用这些常量）
const K_BOSS_KILL := "boss_kill:"
const K_ELITE_KILL := "elite_kill:"
const K_CLEAR := "clear:"
const K_CARD_PLAY := "card_play:"
const K_KIND_PLAY := "kind_play:"
const K_RELIC_GOT := "relic_got:"
const K_BATTLE_WIN := "battle_win"
const K_ELITE_WIN := "elite_win"
const K_BOSS_WIN := "boss_win"
const K_RUN_WIN := "run_win"
const K_RUN_START := "run_start"     # R352：开局次数（故事 1 的判据）
const K_RUN_START_CLASS := "run_start:"  # R580：按职业记开局次数（故事 3 的判据）
## R550（发布版解锁）：累计「见到一层 Boss」的次数 —— 职业解锁的判据。
## 只统计「进入第一层 Boss 战」那一刻（打赢与否不算），见 `UnlockSystem.note_boss_seen()`。
const K_BOSS_SEEN := "boss_seen"
## R586（故事 5）：累计「见到第二层 Boss」的次数 —— 进入第二层 Boss 战那一刻记一次。
## ⚠️ 与 K_BOSS_SEEN（一层、仅发布版）互不相干，别混用。
const K_BOSS_SEEN_TWO := "boss_seen:layer2"

static var stats: Dictionary = {}
static var unlocked_stories: Array[String] = []
static var read_stories: Array[String] = []
static var unlocked_cards: Array[int] = []
static var unlocked_relics: Array[int] = []
## R642：见过的卡牌（图鉴解锁判据）。形状与 `unlocked_cards` 同（id 数组），
## 另配一张 `_seen_set` 做热路径 O(1) 判定 —— 卡面每帧都在画，不能每帧线性扫数组。
static var seen_cards: Array[int] = []
static var _seen_set: Dictionary = {}
## R550（发布版解锁）：已解锁的职业 id（森林精魄是起始职业，**恒视为已解锁**，不写进这里）。
## 测试版无视此表（全部职业直接可用）。
static var unlocked_classes: Array[String] = []
## R550（发布版解锁）：各职业**已解锁的最高难度** {职业: int}。缺省 = 0（初始只提供难度 0）。
## 测试版无视此表（难度 0~11 全部可用）。
static var class_diff: Dictionary = {}
## R352：禁卡表**按职业分组**（原来是扁平 Array[int]）—— 用户口径
## 「每获得一张卡新增一个 ban 位（公用卡则是每个职业一个 ban 位）」，
## 公用卡会在三个职业的奖励池里都出现，所以要 ban 三次，各职业各一个名额。
static var banned_by_class: Dictionary = {}
## R744：新手教程的「已看过」标记。
## 教程**绑初次体验、不绑关卡**（关卡数据里那套 `tutorial` 数组是休眠的），
## 所以判据只能存在玩家档案里：同一个 id 只弹一次，之后永久跳过。
## 换新档 / 清空进度才会重新看到 —— 这正是「初次玩」的字面意思。
static var tutorial_seen: Array[String] = []

static var _loaded := false
static var _dirty := false
static var _path := PATH


# ------------------------------------------------------------ 生命周期

static func set_test_mode() -> void:
	## 测试 / 出图专用：换成独立文件、从零开始，**全程不碰玩家真实进度**。
	## ⚠️ 必须在测试脚本入口第一行调用 —— 引擎里的 `bump()` 会在跑用例途中就触发。
	_path = TEST_PATH
	_loaded = true
	_dirty = false
	clear_memory()
	if FileAccess.file_exists(TEST_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))


static func clear_memory() -> void:
	## 只清内存（不删文件）—— 测试里「清空后重新加载」用。
	stats = {}
	unlocked_stories = []
	read_stories = []
	unlocked_cards = []
	unlocked_relics = []
	seen_cards = []           # R642
	_seen_set.clear()         # R642
	unlocked_classes = []     # R550
	class_diff = {}           # R550
	banned_by_class = {}
	tutorial_seen = []         # R744
	_dirty = false


static func reset_all() -> void:
	## 真的把档案清空（设置页的「清空进度」与测试用）。文件也删掉。
	clear_memory()
	_loaded = true
	if FileAccess.file_exists(_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_path))


static func ensure_loaded() -> void:
	## 首次访问时读盘。没有档案 / 档案损坏 / 版本不符 → 一律按**空档案**处理（不崩）。
	if _loaded:
		return
	_loaded = true
	clear_memory()
	if not FileAccess.file_exists(_path):
		return
	var root: Variant = JSON.parse_string(FileAccess.get_file_as_string(_path))
	if not (root is Dictionary):
		push_warning("ProfileData：档案解析失败，按空档案处理")
		return
	var d: Dictionary = root
	if int(d.get("__format__", 0)) != FORMAT:
		push_warning("ProfileData：档案版本 %d 与 %d 不符，按空档案处理"
				% [int(d.get("__format__", 0)), FORMAT])
		return
	var st: Variant = d.get("stats", {})
	if st is Dictionary:
		for k: Variant in (st as Dictionary).keys():
			stats[str(k)] = int((st as Dictionary)[k])
	unlocked_stories = _str_array(d.get("unlocked_stories", []))
	read_stories = _str_array(d.get("read_stories", []))
	unlocked_cards = _int_array(d.get("unlocked_cards", []))
	unlocked_relics = _int_array(d.get("unlocked_relics", []))
	# R642：老档案没有 `seen_cards` → 空（图鉴从零开始）。这里**不做补偿推断**
	# （别拿 `card_play:*` 统计去反推「见过」：统计只记打出去的卡，会漏掉一堆
	# 玩家明明在奖励三选一里见过的卡，补出来反而不准）。
	seen_cards = _int_array(d.get("seen_cards", []))
	_seen_set.clear()
	for sid: int in seen_cards:
		_seen_set[sid] = true
	unlocked_classes = _str_array(d.get("unlocked_classes", []))   # R550
	tutorial_seen = _str_array(d.get("tutorial_seen", []))         # R744
	# R550：class_diff 是 {职业: int} —— JSON 数字读回来是 float，逐个 int()。
	var cd: Variant = d.get("class_diff", {})
	if cd is Dictionary:
		for k: Variant in (cd as Dictionary).keys():
			class_diff[str(k)] = int((cd as Dictionary)[k])
	# R352：禁卡表按职业分组。老档案（R346~R351）是扁平数组 `banned_cards` →
	# 视为「三个职业都禁过同样的卡」迁移过来，别把玩家的设置丢掉。
	var bb: Variant = d.get("banned_by_class", {})
	if bb is Dictionary and not (bb as Dictionary).is_empty():
		for k: Variant in (bb as Dictionary).keys():
			banned_by_class[str(k)] = _int_array((bb as Dictionary)[k])
	else:
		var old_bans := _int_array(d.get("banned_cards", []))
		if not old_bans.is_empty():
			for cls: String in PlayerClass.ids():
				banned_by_class[cls] = old_bans.duplicate()

	# R862：难度表在 11 档插入了「初始卡削弱」→ 老档案的已解锁档位整体 +1
	#（原 11 上锁 / 12 昂贵，现在分别是 12 / 13）。这是历史迁移，别删。
	# R869：档位重排（削弱→5、上锁→10）不改变总档数，class_diff 存的是「最高解锁档」，
	# 玩家仍玩得到全部 14 档 → 无需再迁移；进行中的局按新表解释难度数字。
	# ⚠️ 必须放在 **ensure_loaded 的最后**：下面 `save()` 会按内存状态整份重写，
	#    提前调用会把还没解析的禁卡表 / 教程标记冲成空。
	# ⚠️ 必须**立刻落盘**：`diff_schema` 是写在 `save()` 里的，不写就会每次读档都 +1。
	if int(d.get("diff_schema", 1)) < 2:
		var shifted := false
		for k2: Variant in class_diff.keys():
			# 11 = RunState.DIFF_STARTER_WEAK_FROM（这里不引用 RunState，避免静态类循环依赖）
			if int(class_diff[k2]) >= 11:
				class_diff[k2] = int(class_diff[k2]) + 1
				shifted = true
		if shifted:
			print("[ProfileData] R862 难度表插档：已解锁难度整体 +1")
		save()


static func save() -> bool:
	ensure_loaded()
	var root := {
		"__format__": FORMAT,
		"stats": stats,
		"unlocked_stories": unlocked_stories,
		"read_stories": read_stories,
		"unlocked_cards": unlocked_cards,
		"unlocked_relics": unlocked_relics,
		"seen_cards": seen_cards,               # R642
		"unlocked_classes": unlocked_classes,   # R550
		"class_diff": class_diff,               # R550
		"banned_by_class": banned_by_class,
		"tutorial_seen": tutorial_seen,         # R744
		"diff_schema": 2,                       # R862：11 档插档迁移标记（<2 = 还没迁移）
	}
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		push_warning("ProfileData：无法写入档案 " + _path)
		return false
	f.store_string(JSON.stringify(root, "\t"))
	f.close()
	_dirty = false
	return true


static func flush() -> void:
	## 有改动才落盘（战斗结算等关键节点调用一次即可）。
	if _dirty:
		save()


# ------------------------------------------------------------ 统计

static func bump(key: String, n := 1) -> void:
	## 统计计数器 +n（n 可以为负，但界面里只有加）。
	if key == "" or n == 0:
		return
	ensure_loaded()
	stats[key] = int(stats.get(key, 0)) + n
	_dirty = true


static func set_stat_max(key: String, v: int) -> void:
	## 「历史最高」类统计（最高单场伤害等）：只往上抬，不往下压。
	if key == "":
		return
	ensure_loaded()
	if v <= int(stats.get(key, 0)):
		return
	stats[key] = v
	_dirty = true


static func stat(key: String) -> int:
	ensure_loaded()
	return int(stats.get(key, 0))


static func stat_sum(prefix: String, suffix_min: int = -1) -> int:
	## 前缀合计：`boss_kill:` 这类「任意一只 Boss」的判据。
	## R596：suffix_min >= 0 时只计「前缀 + 整数后缀」且后缀达标的键；用于难度 1 以上通关。
	## ⚠️ 必须前缀**精确匹配** —— `card_play:80` 不该把 `card_play:8001` 算进来，
	## 所以键一律写成 `前缀 + 主键 + 结束`，比较时逐键 starts_with 即可（键本身含分隔符）。
	ensure_loaded()
	if prefix == "":
		return 0
	var total := 0
	for k: Variant in stats.keys():
		if not str(k).begins_with(prefix):
			continue
		if suffix_min >= 0:
			var suffix := str(k).substr(prefix.length())
			if not suffix.is_valid_int() or int(suffix) < suffix_min:
				continue
		total += int(stats[k])
	return total


static func stat_of(key: String, prefix: String, suffix_min: int = -1) -> int:
	## 成就条件的统一取值口：有精确键就用精确键，否则用前缀合计（可选数值后缀下限）。
	return stat(key) if key != "" else stat_sum(prefix, suffix_min)


# ------------------------------------------------------------ 剧情

static func unlock_story(id: String) -> bool:
	if id == "":
		return false
	ensure_loaded()
	if unlocked_stories.has(id):
		return false
	unlocked_stories.append(id)
	_dirty = true
	return true


static func is_story_unlocked(id: String) -> bool:
	## 测试版（默认）所有剧情恒解锁 —— 含后续新增的段，无需达成成就；
	## 正式版才走 `unlocked_stories` 白名单判定（R550b）。
	## R814：试玩版**一律不解锁**（用户口径「不可解锁剧情」）—— 这一条同时挡住两件事：
	##   ① 剧情段本身不可领（`claim_story` 会用同一判据拒绝）；
	##   ② 剧情锁卡（`cards.json` 的 `locked`，如鹅 9187 / 黑暗嵌合 9191）永远不进奖励池。
	ensure_loaded()
	if GameBuild.is_demo():
		return false
	if not GameBuild.is_release():
		return true
	return unlocked_stories.has(id)


static func mark_story_read(id: String) -> bool:
	if id == "":
		return false
	ensure_loaded()
	if read_stories.has(id):
		return false
	read_stories.append(id)
	_dirty = true
	return true


static func is_story_read(id: String) -> bool:
	ensure_loaded()
	return read_stories.has(id)


# ------------------------------------------------------------ 新手教程标记（R744）
#
# 教程绑「初次体验」而不是「某一关」：关卡数据里那套 `tutorial` 数组（含
# `GameLevels.CUE_*` 与战斗页的引导条）是 R5x 时代按关卡挂的休眠代码，一条都没启用。
# 这里的判据只有一句：这个 id 在档案里出现过没有。

static func mark_tutorial_seen(id: String) -> bool:
	## 记「这个教程已经讲过」。已存在 → 返回 false（幂等）。
	if id == "":
		return false
	ensure_loaded()
	if tutorial_seen.has(id):
		return false
	tutorial_seen.append(id)
	_dirty = true
	return true


static func is_tutorial_seen(id: String) -> bool:
	## 测试版也**照常**判：教程只看「看过没」，跟解锁体系无关。
	ensure_loaded()
	return tutorial_seen.has(id)


# ------------------------------------------------------------ 卡牌 / 道具解锁
#
# R355：解锁 = **进奖励池**，不是发放到手（唯一判据见 `claim_episode()` 的注释）。
# 消费端只有两处闸门：`CardRepo.obtainable_cards()` 与 `RelicRepo._drop_locked()`。

static func unlock_card(id: int) -> bool:
	ensure_loaded()
	if id <= 0 or unlocked_cards.has(id):
		return false
	unlocked_cards.append(id)
	_dirty = true
	return true


static func unlock_relic(id: int) -> bool:
	ensure_loaded()
	if id <= 0 or unlocked_relics.has(id):
		return false
	unlocked_relics.append(id)
	_dirty = true
	return true


static func is_card_unlocked(id: int) -> bool:
	## R817：试玩版恒 false —— 「不可解锁剧情」的完整语义不只是剧情段领不到，
	## 而是**剧情锁卡一张都不可得**。原先只挡了 `is_story_unlocked`，`unlocked_cards`
	## 是「曾经解锁过」的存档记录：一份来自完整版的档案会让鹅 9187 这类卡直接进试玩版
	## 奖励池（实测本机档案就带 9187 / 9191），试玩的卡池大小因玩家而异。
	if GameBuild.is_demo():
		return false
	ensure_loaded()
	return unlocked_cards.has(id)


static func is_relic_unlocked(id: int) -> bool:
	## R817：同上 —— 试玩版不解锁剧情，剧情锁道具（竖琴 6052 / 骑士剑 6053 等）
	## 也就永远拿不到，别让完整版档案把它们带进来。
	if GameBuild.is_demo():
		return false
	ensure_loaded()
	return unlocked_relics.has(id)


# ------------------------------------------------------------ R642 图鉴「见过」解锁
#
# 店长口径：**发布版**图鉴只列**见过**的卡 —— 没见过的连条目都没有、搜也搜不到；
# 全卡开（测试版）时全部位置都排出来，没见过的画成一张通用的「未解锁」图。
#
# 「见过」的唯一语义 = **卡面真的在玩家眼前被画出来过**。记账口因此只有两处：
# `CardFace.draw()` 与 `CardFace.draw_pick()`（所有卡面绘制的两个总口）。
#   · 好处：手牌 / 场上单位 / 牌库查看 / 商店陈列 / 奖励三选一 / 组合候选 /
#     事件发卡 / 提示浮窗…… 一处不漏，也不用在每个界面各埋一个记账调用；
#   · ⚠️ 图鉴自己画卡面时必须传 `record_seen = false`，否则一开图鉴就全解锁。
#
# 与 `unlocked_cards` 的分工：那张表是「剧情解锁 → 进奖励池」，与「见过」无关；
# 一张卡可以见过但没解锁（敌人卡、事件卡），也可以解锁但从没见过。

static func mark_card_seen(id: int) -> bool:
	## 记一次「玩家见过这张卡」。返回是否**这次新解锁**（已在表里 → false）。
	## ⚠️ 热路径：卡面每帧都在画，所以先用 `_seen_set` 挡掉重复调用，
	## 命中就 return，不再走任何落盘逻辑。
	if id <= 0:
		return false
	if not _loaded:
		ensure_loaded()
	if _seen_set.has(id):
		return false
	_seen_set[id] = true
	seen_cards.append(id)
	_dirty = true
	return true


static func is_card_seen(id: int) -> bool:
	## 图鉴解锁判据（唯一口）。
	if not _loaded:
		ensure_loaded()
	return _seen_set.has(id)


static func seen_count() -> int:
	## 已见过的张数（图鉴「已收集 X / Y」用）。
	if not _loaded:
		ensure_loaded()
	return seen_cards.size()


# ------------------------------------------------------------ R550 发布版解锁（职业 / 难度）
#
# 数据只在这里存取；**判定是否生效**走 `UnlockSystem`（它包一层 `GameBuild.is_release()`）。
# 测试版照常写这些字段，但 `UnlockSystem` 会无视它们（全部放行），所以写脏也无副作用。

static func is_class_unlocked(cid: String) -> bool:
	## 该职业是否已解锁（**不含**「森林精魄恒解锁」那条 —— 那是 UnlockSystem 的规则）。
	ensure_loaded()
	return unlocked_classes.has(cid)


static func unlock_class(cid: String) -> bool:
	ensure_loaded()
	if cid == "" or unlocked_classes.has(cid):
		return false
	unlocked_classes.append(cid)
	_dirty = true
	return true


static func class_difficulty(cid: String) -> int:
	## 该职业已解锁的最高难度（缺省 0）。
	ensure_loaded()
	return int(class_diff.get(cid, 0))


static func set_class_difficulty(cid: String, d: int) -> bool:
	## 抬高该职业的难度上限（只升不降）。返回是否真的变了。
	ensure_loaded()
	if cid == "" or d <= int(class_diff.get(cid, 0)):
		return false
	class_diff[cid] = d
	_dirty = true
	return true


# ------------------------------------------------------------ 成就 → 剧情

static func check_achievements(repo: StoryRepo) -> Array[String]:
	## 遍历全部成就定义：条件达成且还没解锁 → 解锁它挂的剧情。
	## 返回**本次新解锁**的剧情 id。幂等，随便多调。
	##
	## R739：右下角那张「新故事解锁」卡就挂在这一个函数里 —— 它是**全游戏唯一**的
	## 批量解锁出口（战斗结算 / 地图 / 故事页 / 百科页四个调用点都从它拿数据），
	## 所以「无论在哪个界面都能弹」是结构保证的，不用在每个界面各写一行。
	## ⚠️ 别把 `notify()` 挪到各调用点去：以后新增界面会漏，而且会漏得无声无息。
	var out: Array[String] = []
	if repo == null:
		return out
	# R990：试玩版**不写也不弹**「新故事解锁」—— 试玩版里 `is_story_unlocked` 恒 false，
	# 以前这里照样把 unlocked_stories 写进档案并弹卡，点进故事页却是锁着的。
	if GameBuild.is_demo():
		return out
	ensure_loaded()
	for ach: Dictionary in repo.achievements:
		if not _ach_done(ach):
			continue
		for ep: Variant in (ach.get("episodes", []) as Array):
			var eid := str(ep)
			if unlock_story(eid):
				out.append(eid)
	if not out.is_empty():
		# 空正文段不报（见 `unlocked_ids_with_content`）；单段报章节名，多段报数量。
		var shown := repo.unlocked_ids_with_content(out)
		if not shown.is_empty():
			var body := repo.episode_label(repo.episode(shown[0])) if shown.size() == 1 else ""
			StoryUnlockToast.notify(body, shown.size())
	return out


static func _ach_done(ach: Dictionary) -> bool:
	var need := int(ach.get("min", 1))
	var got := stat_of(str(ach.get("stat", "")), str(ach.get("stat_prefix", "")),
			int(ach.get("stat_suffix_min", -1)))
	return got >= need


static func achievement_progress(ach: Dictionary) -> int:
	return stat_of(str(ach.get("stat", "")), str(ach.get("stat_prefix", "")),
			int(ach.get("stat_suffix_min", -1)))


static func claim_episode(repo: StoryRepo, episode_id: String) -> Dictionary:
	## 「在故事界面点开看完」→ 标记已读 + **把这一段的卡牌 / 道具解锁进奖励池**。
	## 返回 `{ok, cards: Array[int], relics: Array[int], reason}`
	## （cards / relics = **本次新解锁的** id，也就是「刚进池的」，已解锁过的不重复返回）。
	##
	## ⚠️ **这里不是发放（R355 用户口径）**：解锁 = 让这些东西**可以从游戏里获得**。
	##    所以在解锁之前它们根本不属于奖励池（`CardRepo.reward_pool()` /
	##    `RelicRepo.reward_ids()` 会按住它们），解锁之后才进池。
	##    本函数只往 `unlocked_cards` / `unlocked_relics` 两个白名单里记 id ——
	##    **不许碰 `RunState.relics`、不许往卡组塞卡、不许产生待领奖励**。
	##
	## ⚠️ **只有看过才解锁**（用户口径：解锁时点查看故事，之后才解锁卡牌/道具）——
	##    所以 `mark_story_read()` 和白名单写入必须在同一处，不能拆开。
	var res := {"ok": false, "cards": [], "relics": [], "reason": ""}
	if repo == null:
		res["reason"] = GameI18n.ui("shared", "PROFILE_STORY_DATA_MISSING", "剧情数据缺失")
		return res
	# R359：没写正文的段落不能领 —— 界面已经不给点（`episode_state` 恒 locked），
	# 这里是**纵深防御**：万一路径漏判，也不许把空段落的奖励记账写进档案。
	if not repo.has_content(episode_id):
		res["reason"] = GameI18n.ui("shared", "PROFILE_EPISODE_EMPTY", "这一段还没有内容")
		return res
	if not is_story_unlocked(episode_id):
		res["reason"] = GameI18n.ui("shared", "PROFILE_REQUIREMENT_UNMET", "条件还没达成")
		return res
	if is_story_read(episode_id):
		res["reason"] = GameI18n.ui("shared", "PROFILE_EPISODE_ALREADY_READ", "已经看过了")
		return res
	var ep := repo.episode(episode_id)
	if ep.is_empty():
		res["reason"] = GameI18n.ui("shared", "PROFILE_EPISODE_MISSING", "没有这一段")
		return res
	ensure_loaded()
	var cards: Array[int] = []
	var relics: Array[int] = []
	var g: Variant = ep.get("grants", {})
	if g is Dictionary:
		for v: Variant in ((g as Dictionary).get("cards", []) as Array):
			var cid := int(v)
			if unlock_card(cid):
				cards.append(cid)
		for v2: Variant in ((g as Dictionary).get("relics", []) as Array):
			var rid := int(v2)
			if unlock_relic(rid):
				relics.append(rid)
	mark_story_read(episode_id)
	flush()
	res["ok"] = true
	res["cards"] = cards
	res["relics"] = relics
	return res


# ------------------------------------------------------------ 禁卡
#
# R352 用户口径：「每获得一张卡，新增一个 ban 位（公用卡则是每个职业一个 ban 位），
# 玩家可以在 ban 卡界面选择同等稀有度的卡，将其禁用，使其不会出现在奖励池。」
#
# 于是禁卡 = **(职业, 稀有度)** 二元额度：
#   * 一张**职业卡**解锁 → 只给该职业 1 个该档名额；
#   * 一张**公用卡**（class 为空）解锁 → **每个职业各** 1 个该档名额
#     （它在三个职业的奖励池里都会出现，所以要 ban 三次）。
# 存档形状：`banned_by_class = {职业 id: Array[int]}`。

static func bans_of(cls: String) -> Array[int]:
	## 该职业的禁用表（局外编辑用）。空职业 → 空数组。
	if cls == "":
		return []
	ensure_loaded()
	var v: Variant = banned_by_class.get(cls, [])
	return _int_array(v)


static func is_banned_for(card_id: int, cls: String) -> bool:
	ensure_loaded()
	return bans_of(cls).has(card_id)


static func is_banned_any(card_id: int) -> bool:
	## 局外兜底判据：**任意职业**禁过就算禁。
	## 只有「不在局内」的读取方（图鉴 / 演示 / 测试）才该用它 ——
	## 局内一律走 `RunState.is_card_banned()`（读开局快照）。
	ensure_loaded()
	for k: Variant in banned_by_class.keys():
		if _int_array(banned_by_class[k]).has(card_id):
			return true
	return false


static func ban_quota_for(repo: CardRepo, cls: String) -> Dictionary:
	## 该职业的禁卡额度，按稀有度分档 {0/1/2: int}。
	## = 「这个职业拿得到、且已通过剧情解锁」的卡牌张数；公用卡对每个职业都算一张。
	var out := {0: 0, 1: 0, 2: 0}
	if repo == null or cls == "":
		return out
	ensure_loaded()
	for id: int in unlocked_cards:
		var c := repo.get_card(id)
		if c == null or c.rarity > 2:
			continue
		if c.card_class != "" and c.card_class != cls:
			continue
		out[c.rarity] = int(out.get(c.rarity, 0)) + 1
	return out


static func banned_by_rarity_for(repo: CardRepo, cls: String) -> Dictionary:
	var out := {0: 0, 1: 0, 2: 0}
	if repo == null or cls == "":
		return out
	for id: int in bans_of(cls):
		var c := repo.get_card(id)
		if c == null:
			continue
		out[c.rarity] = int(out.get(c.rarity, 0)) + 1
	return out


static func can_ban_for(card_id: int, repo: CardRepo, cls: String) -> bool:
	## 能不能再禁这一张：卡在该职业能拿到的范围里、还没禁、该档还有剩余名额。
	if repo == null or cls == "":
		return false
	var c := repo.get_card(card_id)
	if c == null or c.rarity > 2 or c.traits.has("测试"):
		return false
	# 不是这个职业能拿到的卡，禁了也没有意义（公用卡 class 为空，两边都算）
	if c.card_class != "" and c.card_class != cls:
		return false
	if is_banned_for(card_id, cls):
		return false
	var quota := ban_quota_for(repo, cls)
	var used := banned_by_rarity_for(repo, cls)
	return int(used.get(c.rarity, 0)) < int(quota.get(c.rarity, 0))


static func toggle_ban_for(card_id: int, repo: CardRepo, cls: String) -> bool:
	## 点一下切禁 / 取消禁。返回**操作后**是否处于「已禁」。
	## 取消禁永远允许（不占额度）；加禁要走额度判定。
	ensure_loaded()
	if cls == "":
		return false
	var cur := bans_of(cls)
	if cur.has(card_id):
		cur.erase(card_id)
		banned_by_class[cls] = cur
		_dirty = true
		flush()
		return false
	if not can_ban_for(card_id, repo, cls):
		return false
	cur.append(card_id)
	banned_by_class[cls] = cur
	_dirty = true
	flush()
	return true


static func clear_bans(cls: String = "") -> void:
	## 清空某一个职业的禁用（`cls` 为空 = 三个职业全清）。
	ensure_loaded()
	if cls == "":
		if banned_by_class.is_empty():
			return
		banned_by_class = {}
	else:
		if not banned_by_class.has(cls):
			return
		banned_by_class.erase(cls)
	_dirty = true
	flush()


static func ban_summary_for(repo: CardRepo, cls: String) -> String:
	## 禁卡额度的一行摘要（禁卡界面标题下 + 无额度时的说明都读它）。
	## 口径写成「已禁 / 名额」：两个数字同档比较时，先说已用多少、再说总共多少。
	var quota := ban_quota_for(repo, cls)
	var used := banned_by_rarity_for(repo, cls)
	var parts: Array[String] = []
	for r in [0, 1, 2]:
		parts.append(GameI18n.ui("shared", "PROFILE_BAN_SUMMARY_PART", "%s 已禁 %d / 名额 %d") % [CardData.RARITY_NAMES[r],
				int(used.get(r, 0)), int(quota.get(r, 0))])
	return " · ".join(parts)


static func ban_total_quota_for(repo: CardRepo, cls: String) -> int:
	var quota := ban_quota_for(repo, cls)
	return int(quota.get(0, 0)) + int(quota.get(1, 0)) + int(quota.get(2, 0))


static func ban_total_quota_all(repo: CardRepo) -> int:
	## 三个职业合计 —— 角色选择页的按钮只有一行位置，那里显示总数。
	var total := 0
	for cls: String in PlayerClass.ids():
		total += ban_total_quota_for(repo, cls)
	return total


static func ban_total_used_all() -> int:
	ensure_loaded()
	var total := 0
	for k: Variant in banned_by_class.keys():
		total += _int_array(banned_by_class[k]).size()
	return total


# ------------------------------------------------------------ 工具

static func _int_array(a: Variant) -> Array[int]:
	var out: Array[int] = []
	if a is Array:
		for v: Variant in a:
			out.append(int(v))
	return out


static func _str_array(a: Variant) -> Array[String]:
	var out: Array[String] = []
	if a is Array:
		for v: Variant in a:
			out.append(str(v))
	return out
