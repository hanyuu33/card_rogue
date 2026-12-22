class_name UnlockSystem
extends RefCounted
## 发布版解锁体系唯一口（R550）。
##
## 发布版（`GameBuild.is_release()`）才生效的渐进解锁：
##   * **职业**：初始只有森林精魄。累计「见到一层 Boss」1 次 → 暗影刺客；2 次 → 机械之心。
##     判据 = 进入第一层 Boss 战（打赢与否不算），见 `note_boss_seen()`。
##   * **难度**：每个职业独立。用某职业在难度 X「打通 2 层」（击败第二层 Boss）→ 该职业
##     难度上限抬到 X+1。初始各职业难度上限 = 0，见 `note_layer_two_cleared()`。
##   * **随机选择**：随机摇人时难度取「尽可能高」= `global_max_difficulty()`（已解锁职业的
##     最高难度），但**不突破**随到职业自己的上限（`min(global, cap(picked))` —— 因随到的
##     职业必已解锁，`cap ≤ global`，所以实际 = 该职业自己的最高难度）。
##
## 测试版：`is_class_unlocked` 恒 true、`difficulty_cap` 恒 = 最高档，记录照写但不生效。
## 数据实体在 `ProfileData`（unlocked_classes / class_diff / stats.boss_seen），这里只做判定。

## 职业解锁顺序：第 N 个 = 累计「见到一层 Boss」N 次后解锁。
const CLASS_ORDER: Array[String] = [PlayerClass.ROGUE, PlayerClass.MECH]

## R814 试玩版：**只开这两个职业**（机械之心留在选人界面当「未解锁」的招牌，不可选）。
## 与发布版的区别是**不写任何进度**：试玩版里所有 `note_*` 钩子都因为
## `is_release()` 恒 false 而提前返回，玩多久都不会解锁第三个职业。
const DEMO_CLASSES: Array[String] = [PlayerClass.DRUID, PlayerClass.ROGUE]
## R814 试玩版难度上限（含）：0 轻松 + 1 微恙；再往上的档位一律不给。
const DEMO_MAX_DIFFICULTY := 1


# ------------------------------------------------------------ 查询（唯一闸门口）

## R1069 标题画面角色立绘的展示顺序（左→右）：森林精魄 → 暗影刺客 → 机械之心 → 吟游诗人。
## 前三个与解锁链同序（默认只解锁森林精魄）；吟游诗人是隐藏职业，只在特殊版本开关
## 打开时出现在最右。
const TITLE_CAST_ORDER: Array[String] = [PlayerClass.DRUID, PlayerClass.ROGUE,
		PlayerClass.MECH, PlayerClass.BARD]


static func title_cast(unlocked: Array) -> Array[String]:
	## R1069 把「已解锁的职业集合」排成标题画面立绘的固定顺序：
	## 只认 TITLE_CAST_ORDER 里的先后（森林精魄 → 暗影刺客 → 机械之心 → 吟游诗人），
	## 集合里的其它元素一律忽略；缺谁就跳过谁，剩下的保持相对顺序。
	var out: Array[String] = []
	for cid: String in TITLE_CAST_ORDER:
		if unlocked.has(cid):
			out.append(cid)
	return out


static func title_cast_unlocked() -> Array[String]:
	## R1069 标题画面此刻该摆出来的角色（唯一口径）：
	## `PlayerClass.playable_ids()`（可见三职业 + 开关打开时的吟游诗人）逐个过
	## `is_class_unlocked()`，再排成固定顺序。发布版默认只有森林精魄；见到一层 Boss
	## 依次多出暗影刺客 / 机械之心；测试版全解锁。
	var unlocked: Array = []
	for cid: String in PlayerClass.playable_ids():
		if is_class_unlocked(cid):
			unlocked.append(cid)
	return title_cast(unlocked)


static func is_class_unlocked(cid: String) -> bool:
	## 该职业当前是否可选。
	## R761：隐藏职业（吟游诗人）**不参与解锁体系** —— 它没有故事条件、也不该写进
	## 玩家档案的 `unlocked_classes`：开关打开就整份可用，关着根本不上界面。
	# R990：**先判试玩白名单，再判隐藏职业**（三条查询同一个顺序）—— 以前隐藏职业分支在前面，
	# 试玩包只要带 `--bard` 启动参数就能把吟游诗人开出来，而它的卡不在试玩基线里。
	if GameBuild.is_demo():
		return DEMO_CLASSES.has(cid)
	# R814：试玩版走白名单，**不看账号档案** —— 试玩包的 profile 可能来自完整版，
	# 拿它判会让试玩版把机械之心也开出来。
	if PlayerClass.is_hidden_class(cid):
		return PlayerClass.bard_enabled()
	if not GameBuild.is_release():
		return true
	if cid == PlayerClass.DRUID:
		return true                 # 森林精魄是起始职业，恒解锁
	return ProfileData.is_class_unlocked(cid)


static func difficulty_cap(cid: String) -> int:
	## 该职业当前**可选到的最高难度**（含）。
	## R761：隐藏职业不给难度进度留档（它只给店长自测），开关打开即最高档。
	## R990：试玩版先封顶（否则试玩包带 `--bard` 时隐藏职业能拿满档）。
	if GameBuild.is_demo():
		return mini(DEMO_MAX_DIFFICULTY, RunState.DIFFICULTY_COUNT - 1)
	if PlayerClass.is_hidden_class(cid):
		return RunState.DIFFICULTY_COUNT - 1
	if not GameBuild.is_release():
		return RunState.DIFFICULTY_COUNT - 1
	return clampi(ProfileData.class_difficulty(cid), 0, RunState.DIFFICULTY_COUNT - 1)


static func global_max_difficulty() -> int:
	## 已解锁职业中的最高难度上限（随机选择的「尽可能高」目标）。
	## R814：试玩版先截断 —— 否则下面 `not is_release()` 那条会直接把 12 放出去
	## （试玩版 `is_release()` 恒 false，不加这一句随机摇人能摇到最高难度）。
	if GameBuild.is_demo():
		return mini(DEMO_MAX_DIFFICULTY, RunState.DIFFICULTY_COUNT - 1)
	if not GameBuild.is_release():
		return RunState.DIFFICULTY_COUNT - 1
	var m := 0
	for cid: String in PlayerClass.ids():
		if is_class_unlocked(cid):
			m = maxi(m, difficulty_cap(cid))
	return m


static func unlocked_count() -> int:
	## 当前已解锁的职业数（发布版有意义；测试版恒 = 全职业数）。
	var n := 0
	for cid: String in PlayerClass.ids():
		if is_class_unlocked(cid):
			n += 1
	return n


# ------------------------------------------------------------ 事件钩子

static func note_boss_seen(layer: int) -> void:
	## 「见到一层 Boss」→ 累计 + 按顺序解锁职业。幂等（同一局只触发一次由调用方保证）。
	## 测试版直接 return，不写脏玩家档案。
	# R576 Steam 成就：直面恐惧（见到第一层 Boss）。独立于版本闸门 —— 幂等，
	# 未装 GodotSteam 时 SteamAchievements.unlock 内部静默跳过。
	if layer == GameLayers.LAYER_DEFAULT:
		SteamAchievements.note_first_boss()
	if not GameBuild.is_release():
		return
	if layer != GameLayers.LAYER_DEFAULT:
		return
	ProfileData.bump(ProfileData.K_BOSS_SEEN)
	var seen := ProfileData.stat(ProfileData.K_BOSS_SEEN)
	for i in CLASS_ORDER.size():
		if seen >= i + 1:
			ProfileData.unlock_class(CLASS_ORDER[i])
	ProfileData.flush()


static func note_layer_two_cleared() -> void:
	## 「打通 2 层」（击败第二层 Boss）→ 当前职业难度上限 +1（封顶最高档）。
	## 测试版直接 return。幂等：`set_class_difficulty` 只升不降，重复调也只会抬一次。
	# R576 Steam 成就：深入腹地（打通第二层）。独立于版本闸门（幂等）。
	SteamAchievements.note_layer2_clear()
	if not GameBuild.is_release():
		return
	if not RunState.run_active:
		return
	var cid := RunState.player_class
	var cur := RunState.difficulty
	if cur >= RunState.DIFFICULTY_COUNT - 1:
		return
	var nxt := maxi(ProfileData.class_difficulty(cid), cur + 1)
	if ProfileData.set_class_difficulty(cid, nxt):
		ProfileData.flush()
