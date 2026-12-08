extends RefCounted
## R1005：战斗驱动器 —— 从 env_server.gd 抽出来的「单场战斗」全部逻辑。
##
## 为什么抽：局外环境（run_env.gd）也要打战斗。原来的实现全在 env_server 里
## （`_legal` / `_do_step` / `_do_pick` / `_obs` 共 500 余行），复制一份必然漂移 ——
## 而这两条链路（单场训练 / 整局训练）**必须是同一套规则**，否则整局训练出的策略
## 在单场评估里对不上号，反过来也一样。
##
## 用法：
##     var d := BattleDriver.new(repo, level, deck, hp, seed)
##     d.legal()            # [[kind, x, y], ...]
##     d.step(["play", 0, 7]) -> {"ok", "obs", "reward", "done", "exec"}
##     d.obs() / d.done() / d.pending_id()
##
## ⚠️ 动作语义与 env_server 协议**逐字相同**（play/spell/effect/attack/move/end/pick）——
##    battle_driver 是唯一实现，env_server 现在只是它的 TCP 壳。

const SIM = preload("res://tools/sim/sim_env.gd")
## ⚠️ 不是 class_name，必须自己 preload（与 game_engine.gd / assemble_overlay.gd 同路径）。
const AssembleRules = preload("res://scripts/assemble_rules.gd")
const MAX_ACTIONS := 400      # 单次枚举上限，防止极端局面把一帧拖爆

## 战斗内奖励：以损血为主 + 输赢（对应 reward.py 的 COMBAT 口径）
## R1034：0.10 → 0.07。原因见下面 `FOE_HP_PER_POINT` 的新比例 ——
## 单看「掉血」太贵，模型学成了「不打人、只上墙」。
const HP_LOSS_PER_PCT := 0.07
const WIN_BONUS := 2.0
const LOSE_PENALTY := -3.0
## R1014：**敌方掉血也给稠密奖励**。原来只有「我方掉血」和「终局输赢」两笔，
## 而「打死一只敌人」在回报里是**零** —— 一场 50~60 步的战斗里，
## 中间 40 步几乎拿不到任何反馈，信用分配只能靠终局反向传播。
## 实测代价：混合五类训练在 0.50 加权胜率上横了 100 多轮，曲线只剩噪声。
## 权重 0.02/点：全清 60 点血 ≈ +1.2，约为胜负分（±2/−3）的一半 ——
## 推进算学分，但不至于盖过「赢」这件事。
##
## ⚠️ R1034：0.02 太小，0.10 的掉血罚太大，两者一夹，模型学成了**龟缩**。
## 对拍证据（`probe_elite_act.py`，同一 seed / 同卡组 / 同血量，模型 vs 启发式）：
##   三个精英局里模型的第一处分叉**全是「放着攻击不打、去上木栅栏」**
##   （`play 手牌3` 而不是 `spell 手牌0`），其中一局磨到 **228 手**才死。
## 算术上这完全理性：木栅栏挡 8 点 = +0.8；打死一只 5 血的单位 = +0.1。
## 于是「防守」在回报里是「进攻」的 8 倍价钱 —— 而游戏是靠打死对面赢的。
## 改成 0.05（全清 60 点 = +3.0，与 `WIN_BONUS` 同量级）+ 掉血降到 0.07：
## 挡 8 点 = +0.56、杀 5 血 = +0.25，比例从 8:1 收回到 2.2:1。
const FOE_HP_PER_POINT := 0.05
## ── R1038：击杀加成（按「被清掉单位的攻击力」计价） ──
##
## 为什么必须单独有这一项：`FOE_HP_PER_POINT` 打死一只 5 血单位只给 +0.25，
## 与「打掉 5 点血」**完全同价** —— 但打死它还**永久消掉了它之后每回合的输出**。
## 上面那句注释「剩下的血一次性也算进来，等于击杀加成」是**假的**：那只是同一把尺子
## 量剩余血量，量不到「未来每回合少挨多少」。
##
## 实测代价（`eval_by_level`，同卡组 `decks_macro_s15`，普通·难 + 精英·易 各 114 局，
## 模型 `ppo_v12` vs 六行贪心）：
##   骑士冲锋   100%/22.5 血  vs  100%/**9.9** 血
##   夜鸭阵      83%/30.3 血  vs  **100%**/9.6 血
##   白魔法鸭护阵 67%/46.7 血  vs  **100%**/16.4 血
##   鸭子窑      33%/15.6 血  vs  **100%**/4.5 血
##   → 合计 47% vs 54%。**模型不是赢不了，是每场多花 10~30 血**；
##     而六行贪心的全部智慧就是「斩杀 → 出牌 → 打最脆 → 靠近 → end」——
##     它根本不防守，反而更省血，因为**打得快就不会挨打**。
##
## 在「上限检查」的整局里这是致命的：多花 20 血 ≈ 少买 4 次「+5 上限」（200 金）。
##
## 计价：敌方场上单位攻击力总和在一步内的**净下降** × 0.15。
##   杀一个 4 攻单位 = +0.6，与「格挡 8 点」(8/70×100×0.07 = +0.56) 同量级 ——
##   于是「清威胁」和「挡一下」终于平起平坐，而不是 2.2:1 偏向防守。
##   ⚠️ 用「净下降」而不是「单位数减少」：敌方补召唤会抵消，
##      这正好是想要的语义（清场又被填满 = 没有净收益）。
##   ⚠️ 上限检查：一个典型关 3 单位 × 4 攻 = 12 攻，全清 +1.8，
##      略低于 `WIN_BONUS`(2.0) —— 清场是赢的前奏，但不能替代赢。
##   ⚠️ 降攻类卡也会因此得分（降 4 攻 = +0.6）。这是对的：降攻真的省血。
const KILL_PER_POW := 0.15
## 每一步的小额成本（见 `step()` 里的说明）：正常对局 30~40 手 ≈ -0.12~-0.16，
## 而「磨 200+ 手」≈ -0.8 —— 拖延在回报里从「免费」变成「亏」。
##
## ⚠️ R1036：-0.004 → -0.010。R1034 那个量级**不够**，实拍已经证明：
##   `probe_elite_act` 在「鸭子窑」（对面只有一座 0 攻 / 100 血的产卵建筑）
##   第一手就分叉 —— 启发式出「树人 3 费 3/8」，模型出「木栅栏 2 费 0/8」，
##   然后磨 **236 手**磨到 0 血，启发式 81 手赢、剩 52 血。
##   为什么 0.004 压不住：这两手在**当步**完全同分（都不掉血、敌方也不掉血，
##   只剩 -0.004），分水岭要等后面几十个回合才体现 —— 而 155 手的差
##   在 0.004 下只值 0.62 分，只有 `WIN_BONUS`(2.0) 的三成，埋在价值噪声里。
##   0.010 之后：80 手赢 = -0.8、236 手 = -2.36，差值 1.56 ≈ WIN_BONUS 的 78%，
##   「磨」第一次在回报上真的比「速攻」差一大截。
##   ⚠️ 别再加了：40 手正常局就已经 -0.4，超过 0.015 会开始教「急躁」
##   （该补刀 / 该等 combo 的时候提前结束回合），那是另一个坑。
const STEP_COST := -0.010

const PK_NONE := -1
const PK_NAMES := [
	"assemble_combo", "foresight_mode", "foresight_pick", "eliminate", "energy_matter",
	"overhaul", "revive", "shadow_step", "crow", "whale", "regret", "focus",
	"wish", "merge", "recruit", "creation", "cannonize", "surprise",
	"endless", "rebirth", "paint",
]
## 组合页的三槽：动作 code = 槽号 * 10000 + 卡下标；90000 提交、90001 取消。
const COMBO_COMMIT := 90000
const COMBO_CANCEL := 90001

var repo: CardRepo
var env = null                # SimEnv 实例
# R1023（店长口径 22:29）：本场「有没有牌被塞进未知位置」——
#   生成 / 洗入牌库随机位 / 从弃牌区回抽，都会让某个区里冒出**本场没见过的卡**。
#   这里只记「见过 / 没见过」的 id 集合，**顺序永远不给**（给了就是作弊）。
var _seen_ids := {}
var _new_ids := []
var _primed := false


func _init(repo_: CardRepo, lvl: Dictionary, deck: Array[CardData], player_hp: int,
		shuffle_seed: int = 0, rng_seed: int = 0, max_hp: int = 0,
		run_ctx: Dictionary = {}) -> void:
	repo = repo_
	env = SIM.new(repo, lvl, deck, player_hp, shuffle_seed, rng_seed, max_hp, run_ctx)


## ── 整局（run）口径的工厂：一处把「这一场战斗在整局里是什么」全部写进引擎 ──
##
## 为什么必须有它：真游戏 `battle_scene.load_level()` 在 run 里有 8 项状态不是关卡自带
## 的，而是从 `RunState` / `pending_node` 读出来的（生命上限、战斗种子、战斗类型、
## 水晶骰子、不锈钢盆、鸭语耳环、复活概率、道具表）。单场环境只喂关卡参数，
## 走不到这些 —— 于是同一个引擎在两条链路里跑出**不同规则**。
## 整局训练必须走这条路；单场评估仍用 `new()`（retro 单关入口，与真游戏单关一致）。
##
## `repo` / `lvl` / `deck` / `hp` / `seed` 全部由调用方给出（run_env 负责从
## RunState 取），本函数只负责「对齐字段」，不做 RunState 读写 —— 便于回放与单测。
static func new_from_run(repo_: CardRepo, lvl: Dictionary, deck: Array[CardData],
		player_hp: int, max_hp_: int, battle_seed: int) -> RefCounted:
	var ctx := {
		"dice_battle": RunState.run_active and bool(RunState.pending_node.get("hidden", false)),
		"basin_charge": RunState.basin_charge,
		"duck_revive_chance": RunState.duck_revive_chance,
	}
	var d = load("res://tools/sim/battle_driver.gd").new(
			repo_, lvl, deck, player_hp, battle_seed, battle_seed, max_hp_, ctx)
	return d


## 已有 SimEnv 实例时（例如要接续某个局面）直接包一层。
static func wrap(repo_: CardRepo, sim) -> RefCounted:
	var d = load("res://tools/sim/battle_driver.gd").new(repo_, {}, [] as Array[CardData], 0)
	d.env = sim
	return d


# ---------------------------------------------------------------- 对外

func done() -> bool:
	return env == null or env.engine.over


func obs() -> Dictionary:
	return _obs()


func legal() -> Array:
	return _legal()


func pending_id() -> int:
	return _pending_id()


## 敌方「总血」= 敌方英雄血量 + 场上所有敌方单位的血量。
## 用于 R1014 的稠密奖励：这个值的净减少就是「这一手打掉了多少」。
func _foe_hp_sum() -> int:
	if env == null:
		return 0
	var st = env.state
	var s: int = int(st.hp_opponent)
	for cell in st.board:
		var u: Placement = st.board[cell]
		if u.owner != GameEngine.SIDE_SELF:
			s += maxi(0, int(u.health))
	return s


## 敌方**场上单位**的攻击力总和（不含敌方英雄本体）。
## 用于 R1038 的击杀加成：一步内这个数的净下降 = 被清掉 / 被降攻掉的威胁。
## ⚠️ 用 `effective_power()` 而不是某个字段 —— `Placement` **没有** `pow` 成员，
##   攻击力是「卡面 + 增益 − 减益 + 成长曲线」算出来的（`placement.gd:340`）。
##   这也正好让「降攻」类卡自然得分（降 4 攻 = +0.6），且是真实省下的血。
## ⚠️ 只算 board，不算 `hp_opp` —— 打 Boss 本体的血由 `FOE_HP_PER_POINT` 计价，
##   否则「打 Boss」会被重复计两次。
func _foe_pow_sum() -> int:
	if env == null:
		return 0
	var st = env.state
	var s := 0
	for cell in st.board:
		var u: Placement = st.board[cell]
		if u.owner != GameEngine.SIDE_SELF:
			s += maxi(0, int(u.effective_power()))
	return s


## 走一步。返回 {"ok", "obs", "reward", "done", "exec"}；动作非法时 ok=false + err。
func step(arr: Array) -> Dictionary:
	if env == null:
		return {"ok": false, "err": "还没开局"}
	if arr.size() < 3:
		return {"ok": false, "err": "动作要 [kind, x, y]"}
	var kind := str(arr[0])
	var x := int(arr[1])
	var y := int(arr[2])
	var e = env.engine
	var st = env.state
	var pid := _pending_id()
	if pid >= 0 and kind != "pick":
		return {"ok": false, "err": "有待选（%s），必须先选完" % PK_NAMES[pid], "pending": PK_NAMES[pid]}
	var hp_before: int = st.hp_self
	var foe_before: int = _foe_hp_sum()
	var foe_pow_before: int = _foe_pow_sum()

	var executed := true
	match kind:
		"pick":
			if pid < 0:
				return {"ok": false, "err": "现在没有待选"}
			if x != pid:
				return {"ok": false, "err": "待选类型不符：当前 %s(%d)，动作给的是 %d" % [PK_NAMES[pid], pid, x]}
			var pv: Variant = _do_pick(pid, y)
			if typeof(pv) == TYPE_STRING:
				return {"ok": false, "err": pv, "pending": PK_NAMES[pid]}
			executed = bool(pv)
			# 兜底：引擎拒收这次选择、且待选还是同一类 → 会原地转圈。
			# 与引擎 `_auto_resolve_one()` 同口径：就地收掉，绝不把智能体留在面板上。
			if not executed and _pending_id() == pid:
				var forced := _do_skip(pid)
				if not forced:
					forced = _force_clear(pid)
				_drain_deferred()
				# 待选同样可能造成敌方掉血（炮决 / 合并 / 役使等），奖励口径必须一致，
				# 否则「靠选卡打出来的伤害」在回报里是零。
				var pcut: int = maxi(0, foe_before - _foe_hp_sum())
				var prew: float = float(pcut) * FOE_HP_PER_POINT
				# R1038：选卡/待选也可能清掉单位（炮决、役使），击杀加成同口径。
				var ppow_cut: int = maxi(0, foe_pow_before - _foe_pow_sum())
				prew += float(ppow_cut) * KILL_PER_POW
				if e.over:
					prew += WIN_BONUS if e.result == "胜利" else LOSE_PENALTY
				return {"ok": true, "obs": _obs(), "reward": prew, "done": _done(),
						"exec": false, "forced": forced}
		"end":
			e.end_turn()
			# 敌方回合在引擎内一次走完（battle_scene._ai_step 的等价循环）
			env.drive_enemy()
		"play":
			var p = e.play_from_hand(x, Vector2i(y / 3, y % 3))
			executed = p != null
		"spell":
			var s = e.use_spell(x, Vector2i(y / 3, y % 3))
			executed = not ("失败" in s or s == "")
		"effect":
			var s2 = e.use_effect(x)
			executed = not ("失败" in s2)
		"attack":
			e.attack(Vector2i(x / 3, x % 3), Vector2i(y / 3, y % 3), GameEngine.SIDE_SELF)
		"move":
			e.move(Vector2i(x / 3, x % 3), Vector2i(y / 3, y % 3), GameEngine.SIDE_SELF)
		_:
			return {"ok": false, "err": "未知动作 %s" % kind}

	var dmg: int = maxi(0, hp_before - st.hp_self)
	var rew := -float(dmg) / float(maxi(1, st.max_hp_self)) * 100.0 * HP_LOSS_PER_PCT
	# R1034：**每步都有极小的价格**。整局那边早就有 `R_STEP`（R1025），战斗这边没有，
	# 于是「磨」是免费的：228 手慢慢死的局和 30 手利落赢的局，中间过程几乎同分。
	# 40 手 ≈ -0.16（不影响正常对局），228 手 ≈ -0.91（足够让拖延变亏）。
	rew += STEP_COST
	_drain_deferred()
	# 敌方总血（含场上单位与敌方英雄）的净减少 → 稠密奖励。
	# 打死单位时它剩下的血一次性也算进来，等于「击杀加成」，不需要额外计击杀数。
	var foe_cut: int = maxi(0, foe_before - _foe_hp_sum())
	rew += float(foe_cut) * FOE_HP_PER_POINT
	# R1038：击杀加成 —— 敌方**场上攻击力总和**的净下降（见顶部 `KILL_PER_POW`）。
	var foe_pow_cut: int = maxi(0, foe_pow_before - _foe_pow_sum())
	rew += float(foe_pow_cut) * KILL_PER_POW
	if e.over:
		rew += WIN_BONUS if e.result == "胜利" else LOSE_PENALTY
	return {"ok": true, "obs": _obs(), "reward": rew, "done": _done(), "exec": executed}


## 把「延后结算」的两个队列推到底 —— 真游戏是**场景动画**在推，headless 里没人推。
##
## ⚠️ 这是 R1006 才补上的，漏了它的后果很隐蔽：
##    `sim_env` 照 battle_scene 设了 `defer_death_effects` / `defer_primal_effects = true`，
##    于是死亡效果进 `_death_effects`、原生效果进 `primal_queue`；而
##    `_check_game_over()` 开头第一句就是 `if has_pending_primal_effects(): return false`。
##    没人推 → 队列永不为空 → **判胜整条失效**：实测「鸭蛋投手」场上敌人清空、
##    hp_opp=0 之后仍继续走到 145 回合，最后被当成战斗失败。表现就是「整局怎么都过不去」。
##
## 顺序按真游戏的时序：投射先落地（`resolve_primal_hit` 内部会补判胜），
## 再结算死亡效果（召唤 / 加卡会重新让「清场」不成立，必须晚于落地）。
func _drain_deferred() -> int:
	if env == null:
		return 0
	var e = env.engine
	var guard := 0
	while guard < 256:
		guard += 1
		var did := false
		if e.has_pending_primal_effects():
			if not e.has_active_primal():
				var hit: Dictionary = e.next_primal_hit()
				if hit.is_empty() and not e.has_active_primal():
					pass
			if e.has_active_primal():
				e.resolve_primal_hit()
				did = true
		if e.has_pending_death_effects():
			e.flush_all_death_effects()
			did = true
		if not did:
			break
	return guard


func _done() -> bool:
	return env == null or env.engine.over


# ---------------------------------------------------------------- 待选卡
##
## 引擎里「必须先选完才能继续」的待办。真游戏里这些会被 UI 面板挡住，
## headless 若不管就会**静默跳过选择**，轨迹直接错。
##
## ⚠️ R1001 的版本只列了 9 条，**漏了 12 条**（组合 / 淘汰 / 能量物质 / 回炉 / 复活 /
##    影步 / 合体 / 许愿 / 创造 / 加农 / 惊奇）—— 漏的那些 `_legal()` 不会枚举、
##    `_do_step` 也不挡，动作照常执行但选择被静默跳过，轨迹与真游戏分叉。
##
## 现在改为**单一判据口**：直接问引擎 `has_pending_player_choice()`（battle_scene /
##    探针 / 回归共用的那一个），再按 `_auto_resolve_one()` 的**完全相同顺序**认领
##    当前该处理哪一类。顺序不一致会让「同时挂两个待办」时选错分支。
func _pending_id() -> int:
	if env == null:
		return PK_NONE
	var e = env.engine
	if not e.has_pending_player_choice():
		return PK_NONE
	# 顺序必须与 game_engine._auto_resolve_one() 逐条一致。
	if e.assemble_combo_pending: return 0
	if e.foresight_mode: return 1
	if e.foresight_pick: return 2
	if e.eliminate_pending: return 3
	if e.energy_matter_pending: return 4
	if e.overhaul_pending: return 5
	if e.revive_pending: return 6
	if e.shadow_step_pending: return 7
	if e.crow_pending: return 8
	if e.whale_pending: return 9
	if e.regret_pending: return 10
	if e.focus_pending: return 11
	if e.wish_pending: return 12
	if e.merge_pending: return 13
	if e.recruit_pending: return 14
	if e.creation_pending: return 15
	if e.cannonize_pending: return 16
	if e.surprise_pending: return 17
	if e.endless_pending: return 18
	if e.rebirth_pending: return 19
	if e.paint_pending: return 20
	return PK_NONE


## 候选列表。元素是**引擎自己的值**（卡组/弃牌区下标、手牌下标、格子），
## 不是「选项序号」——训练动作里的 code 是这个数组的下标。
func _pending_opts(id: int) -> Array:
	var e = env.engine
	match id:
		0: return e.assemble_combo_cards()
		1: return [1, 2]
		2: return e.foresight_options()
		3: return e.eliminate_options()
		4: return e.energy_matter_options()
		5: return e.overhaul_options()
		6: return e.revive_options()
		7: return e.shadow_step_options()
		8: return e.crow_options()
		9: return e.whale_options()
		10: return e.regret_options()
		11: return e.focus_options()
		12: return e.wish_options()
		13: return e.merge_deck_options()
		14: return e.recruit_cards()
		15: return e.creation_options()
		16: return e.cannonize_options()
		17: return e.surprise_options()
		18: return e.endless_options()
		19: return e.rebirth_options()
		20: return e.paint_options()
	return []


## 这个待选能不能「放弃」。能放弃的才有 code = -1 这个动作。
func _can_skip(id: int) -> bool:
	return id in [0, 3, 4, 9, 11, 12, 13, 14, 18, 20]


## 把引擎里那个「值」翻译成人能看的一行，进 obs 供调试与可视化。
## ⚠️ 不同待选给的「值」类型不同（卡组/弃牌区/手牌下标、格子、卡对象），
##    统一按 id 分派；取卡一律走 `_pool_label()` 带越界保护 —— 候选列表与
##    取卡之间隔了一次 pending 变化，越界过一次就整段脚本报错（R1002 踩过）。
func _pool_label(pool: Array, i: int, tag: String) -> String:
	if i < 0 or i >= pool.size():
		return "%s%d（越界）" % [tag, i]
	var c: CardData = pool[i]
	return "%s（%s%d）" % [c.card_name if c != null else "?", tag, i]


func _opt_label(id: int, opt) -> String:
	var st = env.state
	match id:
		0, 14:
			var c: CardData = opt as CardData
			return c.card_name if c != null else "?"
		1:
			return "①弃牌区取0费技能" if int(opt) == 1 else "②卡组随机取"
		2, 5, 6, 7, 8, 9, 10:
			return _pool_label(st.discard, int(opt), "弃牌区")
		3, 4, 11, 12, 13, 17:
			return _pool_label(st.deck, int(opt), "卡组")
		15, 18, 19:
			return _pool_label(st.hand, int(opt), "手牌")
		16:
			return "手牌%d" % int(opt)
		20:
			var v: Vector2i = opt as Vector2i
			var u: Placement = st.unit_at(v)
			return "格%d,%d %s" % [v.x, v.y, (u.card.card_name if u != null else "空")]
	return str(opt)


## 执行一次选择。code < 0 = 放弃（只有 _can_skip 的能放弃）。
## 返回 true 表示这一步确实推进了。
func _do_pick(id: int, code: int) -> Variant:
	var e = env.engine
	# ── 组合页：三槽，动作编码与前 20 类不同（它有槽位，不是单选索引）
	if id == 0:
		if code == COMBO_CANCEL:
			e.assemble_combo_cancel()
			return true
		if code == COMBO_COMMIT:
			return bool(e.assemble_combo_commit())
		var slot_i := code / 10000
		var idx := code % 10000
		if slot_i < 0 or slot_i > 2 or idx < 0:
			return "组合动作编码无效（code=%d）" % code
		var slot: String = ["attr", "upper", "lower"][slot_i]
		e.assemble_combo_set_slot(slot, idx)
		return true
	if code < 0:
		# 放弃 / 收掉待办。先走引擎自带的 cancel 口；没有 cancel 口的那些
		# （复活 / 回炉 / 影步 / 乌鸦 / 懊悔 / 创造 / 加农 / 惊奇 / 新生）
		# 在候选为空时也必须能出去，否则整局死在面板上 —— 与引擎
		# `_auto_resolve_one()` 的「候选为空就地收掉 pending」同一口径。
		if _do_skip(id):
			return true
		return _force_clear(id)
	var opts := _pending_opts(id)
	if code >= opts.size():
		return "选项越界：%s 只有 %d 个候选（code=%d）" % [PK_NAMES[id], opts.size(), code]
	var opt = opts[code]
	match id:
		1: return bool(e.foresight_choose(int(opt)))
		2: return bool(e.foresight_pick_card(int(opt)))
		3: return bool(e.eliminate_pick(int(opt)))
		4: return int(e.energy_matter_pick([int(opt)])) > 0
		5: return bool(e.overhaul_recall(int(opt)))
		6: return bool(e.revive_recall(int(opt)))
		7: return bool(e.shadow_step_recall(int(opt)))
		8: return bool(e.crow_recall(int(opt)))
		9: return bool(e.whale_pick(int(opt)))
		10: return bool(e.regret_pick(int(opt)))
		11: return bool(e.focus_pick(int(opt)))
		12: return bool(e.wish_pick(int(opt)))
		13: return bool(e.merge_pick(int(opt)))
		14: return bool(e.recruit_pick(int(code)))   # recruit_pick 吃的是**候选下标**
		15: return bool(e.creation_pick(int(opt)))
		16: return bool(e.cannonize_pick(int(opt)))
		17: return bool(e.surprise_pick(int(opt)))
		18: return bool(e.endless_pick(int(opt)))
		19: return bool(e.rebirth_pick(int(opt)))
		20: return bool(e.paint_pick(opt as Vector2i))
	return "未实现的待选：%s" % PK_NAMES[id]


func _do_skip(id: int) -> bool:
	var e = env.engine
	match id:
		0: e.assemble_combo_cancel()
		3: e.eliminate_cancel()
		4: e.energy_matter_cancel()
		9: e.whale_skip()
		11: e.focus_cancel()
		12: e.wish_cancel()
		13: e.merge_cancel()
		14: e.recruit_cancel()
		18: e.endless_abort()
		20: e.paint_cancel()
		_: return false
	return true


## 没有 cancel 口的待选：候选为空时把标志就地收掉（引擎 `_auto_resolve_one()` 同做法）。
## ⚠️ 只在「候选为空」这种无路可走时才会被 `-1` 撞到；正常局面 `_legal()` 不会给 -1。
func _force_clear(id: int) -> bool:
	var e = env.engine
	match id:
		1: e.foresight_mode = false
		2: e.foresight_pick = false
		5:
			e.overhaul_pending = false
			e.overhaul_remaining = 0
		6:
			e.revive_pending = false
			e.revive_remaining = 0
		7:
			e.shadow_step_pending = false
			e.shadow_step_remaining = 0
		8: e.crow_pending = false
		10: e.regret_pending = false
		15:
			e.creation_pending = false
			e.creation_remaining = 0
		16:
			e.cannonize_pending = false
			e.cannonize_remaining = 0
		17:
			e.surprise_pending = false
			e.surprise_remaining = 0
		19:
			e.rebirth_pending = false
			e.rebirth_remaining = 0
		_: return false
	return true


# ---------------------------------------------------------------- 观测

## 局面指纹：用来判断「这一步到底有没有改变局面」。
## ⚠️ 只比 turn/hp/hand 数/board 数**不够** —— 专注（9122）每选一次只从卡组移除 1 张，
##    手牌与场上都没变、回合也没变，上一版就把它误判成「假成功死循环」。
##    这里把卡组张数与手牌/场上的具体数值一起算进去。
func _sig() -> int:
	var st = env.state
	var e = env.engine
	var h := [e.turn_number, st.hp_self, st.hp_opponent, st.energy, e.current_side,
			st.hand.size(), st.board.size(), st.deck.size(), st.discard.size(), _pending_id()]
	# 组合页的三个槽：填槽只改引擎里的 _combo_* ，手牌/卡组/场上都不动 ——
	# 不算进来的话「填槽 → 提交」这段会被当成连续无变化（R1002 踩过）。
	h.append(e._combo_attr)
	h.append(e._combo_upper)
	h.append(e._combo_lower)
	for c: CardData in st.hand:
		h.append(c.id)
		h.append(c.power)
		h.append(c.health)
	for cell in st.board:
		var u: Placement = st.board[cell]
		h.append(u.card.id)
		h.append(cell.x)
		h.append(cell.y)
		h.append(u.effective_power())
		h.append(u.health)
		h.append(1 if u.tapped else 0)
	# 卡组只取前 24 张：足够分辨「移除的是哪一张」，又不让每次 obs 都摊整副牌。
	for i in mini(st.deck.size(), 24):
		h.append(st.deck[i].id)
	return hash(str(h))


# ------------------------------------------------------------ R1022：决策上下文
## 店长口径（2026-12-07 21:58）：局内「完整卡组 / 弃掉 / 消耗」都看得到 → 进观测不算偷看；
## **抽牌顺序**未知 → 只给多重集计数，绝不给顺序。局外还要给道具、职业、巧克力、
## 层数、下一格选项、本层 Boss —— 凡是玩家屏幕上能查到的，都该进参考。

## 牌的 id 列表（只取身份）。兼容 CardData / Dictionary / 裸 id 三种存法。
static func _ids_of(arr: Array) -> Array:
	var out := []
	for c in arr:
		if c == null:
			continue
		if c is CardData:
			out.append(int((c as CardData).id))
		elif c is Dictionary:
			out.append(int((c as Dictionary).get("id", 0)))
		elif c is int or c is float:
			out.append(int(c))
	return out


static var _boss_by_layer: Dictionary = {}


## 本层 Boss 的单位 id（关卡表里 tier=Boss 且同层的第一只）。按层缓存，别每步重建关卡表。
static func _layer_boss_unit_id(layer: int) -> int:
	if _boss_by_layer.has(layer):
		return int(_boss_by_layer[layer])
	var fid := 0
	for l in GameLevels.builtin_levels():
		if int(l.get("tier", -1)) != GameLevels.TIER_BOSS:
			continue
		if int(l.get("layer", -1)) != layer:
			continue
		var eu_v = l.get("enemy_units")
		var eu: Array = eu_v if eu_v is Array else []
		if not eu.is_empty() and eu[0] is Array and (eu[0] as Array).size() >= 1:
			fid = int((eu[0] as Array)[0])
		break
	_boss_by_layer[layer] = fid
	return fid


## 下一格可选的房间类型（当前格所有门；类型未知记 "?"）。
static func _next_kinds() -> Array:
	var out := []
	var cells: Array = RunState.map_cells
	var i := RunState.current_node_id
	if i < 0 or i >= cells.size():
		return out
	for nb in (cells[i] as Dictionary).get("doors", []):
		var j := int(nb)
		if j < 0 or j >= cells.size():
			continue
		var t := str((cells[j] as Dictionary).get("type", ""))
		out.append(t if t != "" else "?")
	return out


func _ctx_obs() -> Dictionary:
	var d := {"cls": "", "choco": 0, "layer": GameLayers.LAYER_DEFAULT,
		"gold": 0, "node": -1, "boss": 0, "tools": [], "next": []}
	if not RunState.run_active:
		return d
	d["cls"] = RunState.player_class
	d["choco"] = RunState.chocolate
	d["layer"] = RunState.current_layer
	d["gold"] = RunState.gold
	d["node"] = RunState.current_node_id
	d["tools"] = RunState.active_relics()   # 工具 = 道具（洞窟绳 / 鹰哨这类），同一本账
	d["boss"] = _layer_boss_unit_id(RunState.current_layer)
	d["next"] = _next_kinds()
	return d


func _obs() -> Dictionary:
	if env == null:
		return {"turn": 0, "side": "", "hp": 0, "max_hp": 0, "hp_opp": 0, "max_hp_opp": 0,
				"energy": 0, "hand": [], "board": [], "result": "", "reason": "",
				"pending": "", "pending_id": -1, "pending_opts": [], "actions": [],
				"deck_size": 0, "discard_size": 0, "relics": [],
				"deck_ids": [], "discard_ids": [], "void_ids": [], "ctx": {}}
	var e = env.engine
	var st = env.state
	_scan_new(st)
	var pid := _pending_id()
	var popts := []
	if pid >= 0:
		var raw := _pending_opts(pid)
		for i in mini(raw.size(), 60):
			popts.append({"i": i, "label": _opt_label(pid, raw[i])})
	var hand := []
	for c: CardData in st.hand:
		hand.append({
			"id": c.id, "name": c.card_name, "kind": c.kind, "cost": c.cost,
			"pow": c.power, "hp": c.health, "rng": c.attack_range, "spd": c.move_speed,
			"payable": e.can_play_from_hand(st.hand.find(c)),
		})
	var board := []
	for cell in st.board:
		var u: Placement = st.board[cell]
		board.append({
			"r": cell.x, "c": cell.y, "own": 1 if u.owner == GameEngine.SIDE_SELF else 0,
			"id": u.card.id, "name": u.card.card_name,
			"pow": u.effective_power(), "hp": u.health,
			"tap": 1 if u.tapped else 0, "moved": 1 if u.moved else 0,
			"fort": 1 if u.card.is_fort() else 0,
			# R1003：观测编码要用 —— 远程单位的射程与速度不能靠卡名去猜。
			"rng": u.card.attack_range if u.card is CardData else 0,
			"spd": u.effective_speed() if u.has_method("effective_speed") else u.card.move_speed,
			"max_hp": u.card.health,
			# R1023（店长口径 22:29）：**战场徽标上的状态**原来一个都没进观测 ——
			#   被冰封的单位打不出手、挂嘲讽的单位强制被优先打、中毒到下回合还要掉血，
			#   这些在界面上是**光环 / 徽标**，在策略眼里却和普通单位一模一样。
			"frozen": 1 if u.frozen else 0,
			"rooted": u.rooted,
			"poison_l": u.poison_left, "poison_d": u.poison_dmg,
			"abuff": u.atk_buff, "adebuff": u.atk_debuff,
			"guard": 1 if u.guarding else 0,
			"acts": u.acts_left,
			# 词缀（字段）名：嘲讽 / 次元 / 护盾 / 沉睡 ……
			"affixes": u.card.affixes if u.card is CardData else [],
		})
	return {
		"turn": e.turn_number, "side": e.current_side,
		"hp": st.hp_self, "max_hp": st.max_hp_self, "hp_opp": st.hp_opponent,
		"max_hp_opp": st.max_hp_opponent,
		"energy": st.energy, "hand": hand, "board": board,
		# R1003：观测编码需要的规模量（不进 obs 的话编码侧只能恒填 0）
		"deck_size": st.deck.size(), "discard_size": st.discard.size(),
		# R1022（店长口径 21:58）：**牌库/弃牌/消耗区的「构成」是玩家本来就掌握的信息**
		#   —— 完整卡组、打掉的牌、被消耗（次元）的牌，界面里都查得到，所以进观测不算偷看；
		#   而**抽牌顺序**是未知的，绝不进观测（`st.deck` 原样给的是顺序，这里只给多重集计数）。
		"deck_ids": _ids_of(st.deck), "discard_ids": _ids_of(st.discard),
		"void_ids": _ids_of(st.void_cards),
		# R1023：**效果区**（我方 / 敌方）在引擎里是「正面朝上、持续生效」的牌，
		#   原来一个字节都没进观测 —— 对面挂着一张「每回合 +2 攻」和空场，
		#   在策略眼里是同一个状态。这是和「看不见牌库构成」同一类的盲区。
		"effects_ids": _ids_of(st.effects), "enemy_effects_ids": _ids_of(st.enemy_effects),
		# R1023：**完整卡组**（手牌 + 牌库 + 弃牌 + 消耗 + 效果区 + 我方场上）
		#   —— 三个区各自一份多重集时，网络要「加三次」才能回答「我到底有没有这张」；
		#   给一份合计，组合判断才有现成的入口。
		"full_ids": _full_ids(st),
		# R1023：**本回合计数**栈 —— 一批卡的效果是「本回合第 N 张」「下回合 +N 费」
		#   「下一张盟友 -N 费」，这些量都在 FieldState 里，但界面上只能用战斗 log 读出来。
		#   log 是给人看的字符串，喂不进网络，所以这里把它的**数值内核**结构化送过去。
		"turn_state": {
			"card_plays": st.self_card_plays, "skill_plays": st.self_skill_plays,
			"effect_plays": st.self_effect_plays, "energy_spent": st.self_energy_spent,
			"next_energy": st.self_next_energy, "next_draw": st.self_next_draw,
			"cost_cut": st.self_cost_reduction, "ally_cut": st.self_ally_cost_reduction,
			"next_ally_cut": st.self_next_ally_reduction,
			"next_effect_cut": st.self_next_effect_reduction,
			"opp_energy": st.opp_energy, "opp_card_plays": st.opp_card_plays,
			"void_count": st.void_count,
		},
		# R1023：新进场的牌（生成 / 洗入 / 回抽）。**顺序不给**，只给「是哪些」。
		"new_ids": _new_ids.duplicate(),
		# 战斗 log 原文只给尾巴 8 行：给人排查用，也给 BC 录制留下现场；
		#   网络吃的是上面的 `turn_state` 数值，不吃字符串。
		"log_tail": _log_tail(e, 8),
		# 局外上下文（道具/职业/巧克力/层数/下一格选项/本层 Boss）——见 `_ctx_obs()`
		"ctx": _ctx_obs(),
		# R1021：遗物必须进观测 —— 否则「带回血/增伤遗物」的局与裸装局在策略眼里
		#   是同一个状态，等于拿随机噪声去污染策略。取 active（灰掉的已不生效）。
		"relics": RunState.active_relics(),
		"result": e.result, "reason": e.result_reason,
		"pending": PK_NAMES[pid] if pid >= 0 else "",
		"pending_id": pid,
		"pending_opts": popts,
		"sig": _sig(),
		"actions": _legal(),
	}


## 合法动作枚举。返回 [[kind, x, y], ...]，语义与 step 完全对应。
## ⚠️ 用引擎自己的判据（can_play_from_hand / attack_targets / move_path），
##    不另写一套 —— 否则训练出来的策略会在真游戏里打出非法动作。
func _legal() -> Array:
	var e = env.engine
	var st = env.state
	var out := []
	if e.over:
		return out
	# 有待选时**唯一合法动作就是选卡**（真游戏里面板挡住出牌，同口径）。
	var pid := _pending_id()
	if pid >= 0:
		return _legal_picks(pid)

	# ① 出牌：可支付的手牌 × 可放格
	for i in range(st.hand.size()):
		if not e.can_play_from_hand(i):
			continue
		var c: CardData = st.hand[i]
		if c.is_effect():
			out.append(["effect", i, 0])
			continue
		if c.is_spell():
			# 技能：对每个敌方单位格各一个动作（打不到就算了）
			for cell in _enemy_cells(st):
				out.append(["spell", i, cell.x * 3 + cell.y])
			continue
		if GameEngine.card_may_enter_board(c) or c.is_field():
			for cell in _place_cells(st, c):
				out.append(["play", i, cell.x * 3 + cell.y])
		if out.size() > MAX_ACTIONS:
			return out

	# ② 攻击 / 移动：每个未横置的我方单位
	for cell in _own_cells(st):
		var u: Placement = st.unit_at(cell)
		if u == null or u.owner != GameEngine.SIDE_SELF or u.tapped:
			continue
		# ⚠️ R1029：**嘲讽**必须在这里就过滤掉。
		#   引擎的 `attack()` 里有一句 `_taunt_ok(src, side, card, dst)`：
		#   射程内有嘲讽单位时，除它以外的目标一律拒绝（只写日志、不改状态）。
		#   而 `attack_targets()` 只按射程/朝向算，**不管嘲讽** —— 于是动作列表里
		#   混进「射程内但被嘲讽挡住」的攻击，掩码说合法、引擎静默丢弃：
		#   实测「机甲巨兵」一局里策略反复提交 ['attack', 11, 8]（我方树人打爆裂机甲，
		#   而旁边 r3c1 站着铁壁卫兵），状态一动不动 400 步 → 判成「空结局」，
		#   在评估里显示成「0% 胜、只掉 30% 血」，看起来像策略问题，其实是动作集坏了。
		var tnt: Array = e._taunt_targets(cell, GameEngine.SIDE_SELF, u.card)
		for dst in e.attack_targets(cell, GameEngine.SIDE_SELF, u.card):
			if not tnt.is_empty() and not tnt.has(dst):
				continue
			out.append(["attack", cell.x * 3 + cell.y, dst.x * 3 + dst.y])
		if not u.card.is_fort() and not u.moved:
			for dst in _move_cells(e, cell, GameEngine.SIDE_SELF):
				out.append(["move", cell.x * 3 + cell.y, dst.x * 3 + dst.y])
		if out.size() > MAX_ACTIONS:
			return out

	out.append(["end", 0, 0])
	return out


## 待选时的合法动作：[\"pick\", 待选id, code]。
## code 的语义见 `_do_pick()`：普通待选 = 候选下标（-1 = 放弃），
## 组合页 = 槽号*10000 + 卡下标（另有 COMBO_COMMIT / COMBO_CANCEL）。
## ⚠️ 组合页的槽位判据与 UI 同一个口（`AssembleRules.valid_upper / valid_lower`），
##    不在这里另写一份「哪张能当上半/下半」。
func _legal_picks(id: int) -> Array:
	var e = env.engine
	var out := []
	if id == 0:
		var cards: Array = e.assemble_combo_cards()
		var locked := bool(e.combo_force_attr)
		var attr_i: int = e._combo_attr
		var upper_i: int = e._combo_upper
		var lower_i: int = e._combo_lower
		# 按 ①→②→③ 顺序**单步**推进，一次只放一个槽。
		# ⚠️ 不能把所有「槽 × 卡」都枚举出来：已填的槽允许被覆盖，会产生
		#    「反复把同一张卡放回同一个槽」这种状态零变化的空转动作（R1002 踩过）。
		if not locked and attr_i < 0:
			for i in cards.size():
				out.append(["pick", 0, i])                     # 槽①（属性底座）
			return out
		if upper_i < 0:
			for i in cards.size():
				if i == attr_i:
					continue
				if AssembleRules.valid_upper((cards[i] as CardData).upper_effect):
					out.append(["pick", 0, 10000 + i])         # 槽②（上半）
			if out.is_empty():
				out.append(["pick", 0, COMBO_CANCEL])
			return out
		if lower_i < 0:
			for i in cards.size():
				if i == attr_i:
					continue
				if AssembleRules.valid_lower((cards[i] as CardData).lower_effect):
					out.append(["pick", 0, 20000 + i])         # 槽③（下半）
			if out.is_empty():
				out.append(["pick", 0, COMBO_CANCEL])
			return out
		# 三槽都填了 → 只剩提交；拼不出产物（理论上过滤后不会）→ 只能取消
		if e.assemble_combo_preview() != null:
			out.append(["pick", 0, COMBO_COMMIT])
		else:
			out.append(["pick", 0, COMBO_CANCEL])
		return out
	var opts := _pending_opts(id)
	for i in opts.size():
		out.append(["pick", id, i])
	# 候选为空 → 必须给一个出路，否则整局死在面板上（引擎同样就地收掉待办）。
	if _can_skip(id) or opts.is_empty():
		out.append(["pick", id, -1])
	return out


func _own_cells(st: FieldState) -> Array:
	var o := []
	for cell in st.board:
		if (st.board[cell] as Placement).owner == GameEngine.SIDE_SELF:
			o.append(cell)
	return o


func _enemy_cells(st: FieldState) -> Array:
	var o := []
	for cell in st.board:
		if (st.board[cell] as Placement).owner == GameEngine.SIDE_OPPONENT:
			o.append(cell)
	return o


## 单位可落格：自己半场的空格（引擎侧还有更细的闸门，这里只做粗筛，非法会被 step 拒）
func _place_cells(st: FieldState, c: CardData) -> Array:
	var o := []
	var rows := [FieldState.BOARD_ROWS - 1, FieldState.BOARD_ROWS - 2, FieldState.BOARD_ROWS / 2]
	for r in rows:
		for col in range(FieldState.BOARD_COLS):
			var v := Vector2i(r, col)
			if st.board.has(v):
				continue
			if GameEngine.hand_place_allowed_for(v, GameEngine.SIDE_SELF, c):
				o.append(v)
	return o


## 可达格：用引擎的 move_path（返回非空即为可走）
func _move_cells(e: GameEngine, src: Vector2i, side: String) -> Array:
	var o := []
	var u: Placement = e.state.unit_at(src)
	if u == null:
		return o
	var reach := maxi(1, u.effective_speed()) if u.has_method("effective_speed") else 1
	for r in range(FieldState.BOARD_ROWS):
		for col in range(FieldState.BOARD_COLS):
			var v := Vector2i(r, col)
			if v == src:
				continue
			if e.state.board.has(v):
				continue
			if not GameEngine.hand_place_allowed_for(v, side, u.card):
				continue
			var path: Array = e.move_path(src, v, side)
			if not path.is_empty() and path.size() <= reach + 1:
				o.append(v)
	return o


# ------------------------------------------------------------ R1023：信息完备性辅助
## 扫描全部牌区，把「本场第一次出现」的卡 id 记下来。
##
## 为什么要它：生成 token / 「洗入牌库随机位置」/ 「从弃牌区回抽」都会让某个区
## 冒出新牌 —— 玩家能从战斗 log 看到，但网络只拿到**当前快照**，分不清
## 「这张本来就在」和「这张刚被塞进来」。快照本身已经够算抽牌概率，
## 这里补的是**因果**：这一手之前，牌库里被动过。
## ⚠️ 顺序依然不给：st.deck 是有序的，但只导出多重集（见 _obs 注释）。
func _scan_new(st) -> void:
	var all := []
	all.append_array(st.hand)
	all.append_array(st.deck)
	all.append_array(st.discard)
	all.append_array(st.void_cards)
	all.append_array(st.effects)
	all.append_array(st.enemy_effects)
	for c in all:
		var cid := -1
		if c is CardData:
			cid = int((c as CardData).id)
		elif c is Dictionary:
			cid = int((c as Dictionary).get("id", -1))
		if cid < 0 or _seen_ids.has(cid):
			continue
		_seen_ids[cid] = true
		# 第一次扫描是开局：开局就有的牌不算「新进场」。
		if _primed and _new_ids.size() < 12 and not _new_ids.has(cid):
			_new_ids.append(cid)
	_primed = true


## 战斗 log 的尾巴（ 是 Array[String]）。
static func _log_tail(e, n: int) -> Array:
	var out := []
	var lg: Array = e.log
	var i := maxi(0, lg.size() - n)
	while i < lg.size():
		out.append(str(lg[i]))
		i += 1
	return out


## 完整卡组的多重集（我方视角）：手牌 + 牌库 + 弃牌 + 消耗 + 效果区 + 场上单位。
func _full_ids(st) -> Array:
	var out := []
	out.append_array(_ids_of(st.hand))
	out.append_array(_ids_of(st.deck))
	out.append_array(_ids_of(st.discard))
	out.append_array(_ids_of(st.void_cards))
	out.append_array(_ids_of(st.effects))
	for cell in st.board:
		var u = st.board[cell]
		if u != null and u.owner == GameEngine.SIDE_SELF and u.card != null:
			out.append(int(u.card.id))
	return out
