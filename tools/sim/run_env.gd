extends SceneTree
## R1005：局外（整局）环境服务 —— TCP + JSON lines，端口 8792。
##
## ── 它解决什么问题 ─────────────────────────────────────────────
## 单场环境（env_server / battle_driver）只能回答「这一场怎么打」。店长要的是
## 「**整局**怎么决策」：选路 / 选卡 / 商店买什么 / 事件拿哪个 / 火堆休息还是锻造。
## 这些决策的目标不是「少掉血」，而是「把这一局打通」—— 所以必须有一个能把
## 一整局跑完、并在每个**局外决策点**停下来问策略的环境。
##
## ── 三条设计原则（每一条都是踩过坑才定下来的）─────────────────
## ① **规则只有一份**。地图进房分流、战斗结算、奖励队列、事件效果、商店货架 —— 全部
##    调用真游戏的同一批函数（`RunState.*` / `battle_driver` / 真实场景脚本），
##    本文件只做「状态机 + 协议」，不重新实现任何规则。
## ② **事件效果用真实场景跑**。`event_scene.gd` 4227 行、35 种子事件，效果全写在选项
##    闭包里 —— 抄一份必然漂移。所以直接实例化 `scenes/event.tscn`，点它自己的按钮
##    （4 个固定动作：主选项 / 烤肉 / 第三选项 / 离开）。零偏差。
## ③ **拦下场景转场**。真实场景点完按钮会 `SceneFx.goto(...)`；`--headless` 下它是
##    立即换场景（实测一帧装了 3.5 秒的 battle.tscn）。本脚本**就是 SceneTree**，
##    这里遮蔽 `change_scene_to_file` / `change_scene_to_packed`，把目标路径记下来
##    直接返回 —— 既不装载场景，又白拿到「这个场景想去哪」这条状态机需要的信息。
##    （GDScript 方法会遮蔽原生方法；`call_deferred` 按名字查方法，走的就是这条。）
##
## ── 协议（一行一个 JSON）──────────────────────────────────────
##   reset  {"cmd":"reset", "difficulty":13, "seed":12345, "cls":""}
##   obs    {"cmd":"obs"}
##   step   {"cmd":"step", "a":3}                  # 选第 3 个选项（见 obs.opts）
##   levels {"cmd":"levels"}                       # 本局可用关卡清单（调试）
##   ping / quit
##
## ── 观测（每个局外决策点）────────────────────────────────────
##   {"scene": "map|reward|deck|event|shop|relic|over",
##    "opts": [{"i","kind","label","id","type","cost","price",...}],
##    "run": {layer, hp, max_hp, gold, deck, relics[], keys, chocolate, difficulty},
##    "reward", "done", "result", "step"}
##
## 启动：godot --headless --path . --script res://tools/sim/run_env.gd [--port=8792]

const DRIVER = preload("res://tools/sim/battle_driver.gd")
const DEFAULT_PORT := 8792

## ── 奖励口径（店长 R1005 定案：「局外以输赢为主，附带类别加权战斗损血」）──
## 每一步战斗都按「掉血百分比 × 房间权重」给一点负奖励，让局外策略知道
## 「这条路线打得很难看」；真正的学分来自终局输赢。
const R_HP_PER_PCT := 0.10
const ROOM_WEIGHT := {"battle": 1.0, "elite": 0.6, "boss": 0.4, "event": 1.0, "chest": 0.0}
const R_LAYER_STEP := 10.0      ## 每推进一层
const R_CLEAR := 50.0           ## 三层通关
const R_NEAR := 8.0             ## 打通二层但三层上锁 / 信物不齐（结算标题「胜利？」）
const R_LOSE := -3.0

var repo: CardRepo
var server: TCPServer
var peer: StreamPeerTCP = null
var buf := ""
var port := DEFAULT_PORT
var _quit_requested := false

var sc := "over"            ## 当前决策场景
var opts: Array = []        ## [{i, kind, label, ...}]
var done := true
var result := ""
var step_i := 0
var ret := 0.0              ## 本回合累计奖励（reset 时清零）

## 真实场景实例（事件 / 商店 / 卡组编辑）—— 决策期间常驻，离开时释放。
var _ev = null
var _shop = null
var _deck = null
## 被拦截的转场目标（"这个场景点完想去哪"）—— 状态机用它确认意图。
var _goto_target := ""

## 战斗驱动器（自动求解，不在局外暴露逐动作）
var _drv = null
var _battle_policy := "greedy"      ## greedy = 合法动作里取第一个（= 先出牌再攻击）
var _rng := RandomNumberGenerator.new()
## 一局的决策步上限。**不是为了赢**，是因为「在同一批已走过的格子里来回走」是合法动作
## 但永远不会推进（巧克力只在**新**格子扣）—— 没有上限的话，一个来回走的策略能
## 无限跑下去，训练里就是一整条 rollout 全在空转。
const MAX_DECISIONS := 300
var _battles := 0
var _battles_won := 0
var _last_battle := ""


# ══════════════════════════════════════════════════════════════ 转场拦截
## ⚠️ 这两个是**故意遮蔽**原生方法。引擎会警告 native_method_override，但
##    `SceneFx._swap_now` 走的是 `tree.change_scene_to_file.call_deferred(path)`
##    （按名字动态查方法）→ 会落到脚本方法上。probe_shadow.gd 已实测确认。
@warning_ignore("native_method_override")
func change_scene_to_file(path: String) -> int:
	_goto_target = path
	return OK


@warning_ignore("native_method_override")
func change_scene_to_packed(_ps: PackedScene) -> int:
	_goto_target = "<packed>"
	return OK


# ══════════════════════════════════════════════════════════════ 服务
func _initialize() -> void:
	for a in OS.get_cmdline_args():
		if a.begins_with("--port="):
			port = int(a.substr(7))
	repo = CardRepo.load_json()
	# 训练进程绝不碰玩家档案：战斗记录 / ProfileData 都改写测试文件。
	RunState.set_records_test_mode()
	ProfileData.set_test_mode()
	server = TCPServer.new()
	var err := server.listen(port, "127.0.0.1")
	print("[run] 端口 %d 监听 %s" % [port, "成功" if err == OK else "失败 %d" % err])
	Engine.max_fps = 0


func _process(_delta: float) -> bool:
	if _quit_requested:
		return true
	if peer == null:
		if server.is_connection_available():
			peer = server.take_connection()
			peer.set_no_delay(true)
			buf = ""
			print("[run] 客户端接入")
		return false
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		print("[run] 客户端断开")
		peer = null
		return false
	var n: int = peer.get_available_bytes()
	if n <= 0:
		return false
	var chunk: Array = peer.get_partial_data(n)
	if int(chunk[0]) != OK:
		return false
	buf += (chunk[1] as PackedByteArray).get_string_from_utf8()
	while buf.find("\n") >= 0:
		var cut := buf.find("\n")
		var line := buf.substr(0, cut).strip_edges()
		buf = buf.substr(cut + 1)
		if line != "":
			_handle(line)
	return false


func _handle(line: String) -> void:
	var req: Variant = JSON.parse_string(line)
	if not (req is Dictionary):
		_send({"ok": false, "err": "不是 JSON 对象"})
		return
	var cmd := str(req.get("cmd", ""))
	match cmd:
		"reset":
			_send(_do_reset(req))
		"obs":
			_send({"ok": true, "obs": _obs()})
		"step":
			_send(_do_step(int(req.get("a", -1))))
		"levels":
			_send({"ok": true, "levels": _level_names()})
		"ping":
			_send({"ok": true})
		"quit":
			_send({"ok": true})
			_quit_requested = true
		_:
			_send({"ok": false, "err": "未知命令 %s" % cmd})


func _send(d: Dictionary) -> void:
	if peer == null:
		return
	peer.put_data((JSON.stringify(d) + "\n").to_utf8_buffer())


# ══════════════════════════════════════════════════════════════ 开局
func _do_reset(req: Dictionary) -> Dictionary:
	_release_scenes()
	var diff := int(req.get("difficulty", 0))
	var seed_v := int(req.get("seed", 0))
	if seed_v == 0:
		seed_v = randi()
	var cls := str(req.get("cls", ""))
	_rng.seed = seed_v
	RunState.reset()
	RunState.set_difficulty(diff)
	RunState.start_run([], GameLayers.LAYER_DEFAULT, cls, seed_v)
	# 起点回满（真游戏 start_run 的 max_hp/hp 已按难度算好，这里不用动）
	done = false
	result = ""
	step_i = 0
	ret = 0.0
	_battles = 0
	_battles_won = 0
	_last_battle = ""
	sc = "map"
	_refresh()
	return {"ok": true, "obs": _obs(), "reward": 0.0, "done": done}


func _level_names() -> Array:
	var out := []
	for l: Dictionary in GameLevels.builtin_levels():
		out.append(str(l["name"]))
	return out


# ══════════════════════════════════════════════════════════════ 决策推进
func _do_step(idx: int) -> Dictionary:
	if done or idx < 0 or idx >= opts.size():
		return {"ok": false, "err": "无效选项 %d（共 %d）" % [idx, opts.size()],
				"obs": _obs(), "reward": 0.0, "done": done}
	var o: Dictionary = opts[idx]
	var r0 := ret
	ret = 0.0
	_apply(o)
	step_i += 1
	_refresh()
	if not done and step_i >= MAX_DECISIONS:
		_finish("cut", "超步数截断（%d 次决策）" % step_i)
	return {"ok": true, "obs": _obs(), "reward": ret, "done": done,
			"took": o.get("label", ""), "acc": r0}


## 推进到「下一个需要决策的点」。
##
## 为什么是一个**循环**而不是一条直线：很多动作不产生决策，只产生「新的自动流程」
## —— 走进宝箱 → 入队奖励 → 要给选项；打完一场 → 可能掉道具/卡 → 要给选项；
## Boss 打完 → 换层 → 又要选开局道具。一次 `step` 之后可能连跑三四段。
## 每一轮由 `_resolve_once()` 判断「现在就停 / 还要继续」，停不下来就收局兜底。
func _refresh() -> void:
	_release_scenes_if_idle()
	for _pass in 80:
		if _resolve_once():
			return
	_finish("lose", "状态机无法推进（80 轮没有停在决策点）")


## 返回 true = 已经停在决策点（opts 就绪）；false = 又推进了一步，需要再跑一轮。
func _resolve_once() -> bool:
	if done:
		sc = "over"
		opts = []
		return true
	if not RunState.run_active:
		_finish("lose", "整局已结束")
		return true
	# ① 待领奖励（战斗 / 宝箱 / 事件入队的都在这里）—— R340：本批没处理完不许跳场景
	if RunState.pending_reward_count() > 0:
		sc = "reward"
		opts = _reward_opts()
		if not opts.is_empty():
			return true
		RunState.clear_pending_rewards()
		return false
	# ② 待选卡的即时道具 / 事件卡组操作（R216 的唯一判据口）
	if RunState.waiting_pick_scene() != "":
		sc = "deck"
		opts = _deck_opts()
		if not opts.is_empty():
			return true
		# 一张都删不了 / 没有候选项 → 与真场景同口径：就地收掉待办
		RunState.pending_deck_edit = ""
		RunState.pending_relic = -1
		return false
	# ③ 开局 / 换层的道具三选一
	if not RunState.relic_choice.is_empty():
		sc = "relic"
		opts = _relic_opts()
		if not opts.is_empty():
			return true
		RunState.relic_choice = []
		return false
	# ④ 本层 Boss 已打完 → 换层 / 终局
	# ⚠️ 先判「还有没有下一层」：三层 Boss 打完 = 通关；二层打完但三层上锁 = 胜利？
	if RunState.boss_beaten:
		var nxt := GameLayers.next_layer(RunState.current_layer)
		if nxt <= 0:
			_finish("clear", "通关")
			return true
		_next_layer()
		return false
	# ⑤ 巧克力见底 → 入夜 Boss 战（真游戏在回地图后触发，这里同样在回地图时做）
	if RunState.boss_pending and RunState.chocolate <= 0 \
			and RunState.current_layer != GameLayers.LAYER_THREE:
		RunState.boss_pending = false
		RunState.pending_level = RunState.boss_level()
		RunState.pending_node = {"type": "boss"}
		_run_battle_now()
		return false
	# ⑥ 已经停在真实场景里（事件 / 商店）—— 保持当前选项，别被地图覆盖
	if sc == "event" and _ev != null and not opts.is_empty():
		return true
	if sc == "shop" and _shop != null and not opts.is_empty():
		return true
	# ⑦ 常规地图
	_enter_map()
	return not opts.is_empty()


func _enter_map() -> void:
	sc = "map"
	opts = []
	# 第三层起点 = 补给点（走到起点格就回满，真游戏同口径）
	if RunState.current_layer == GameLayers.LAYER_THREE:
		var cell0 := RunState.current_node()
		if str(cell0.get("type", "")) == "start":
			RunState.heal(RunState.max_hp - RunState.hp)
	for c: Dictionary in RunState.available_nodes():
		var id := int(c.get("id", -1))
		var dt := RogueMap.display_type(c)
		var known := RunState.known_node(id)
		opts.append({
			"i": opts.size(), "kind": "move", "id": id, "type": dt,
			"revealed": 1 if bool(c.get("revealed", false)) else 0,
			"hidden": 1 if bool(c.get("hidden", false)) else 0,
			"known": 1 if known else 0,
			"row": int(c.get("row", 0)), "col": int(c.get("col", 0)),
			"cleared": 1 if RunState.cleared_ids.has(id) else 0,
			"label": "走进 %s" % _type_cn(dt),
		})
	if opts.is_empty():
		# 无路可走（生成约束下不该发生）→ 直接结算，别把智能体钉死
		_finish("lose", "原地无路可走")


func _type_cn(t: String) -> String:
	return str(RogueMap.TYPE_LABELS.get(t, t))


# ────────────────────────────────────────────────────────────── 选项执行
func _apply(o: Dictionary) -> void:
	match str(o.get("kind", "")):
		"move":
			_enter_node(int(o["id"]))
		"reward":
			_do_reward(o)
		"deck":
			_do_deck(int(o["id"]))
		"relic":
			RunState.choose_start_relic(int(o["id"]))
			RunState.relic_choice = []
		"event":
			_do_event(str(o["act"]))
		"shop":
			_do_shop(o)
		_:
			push_error("[run] 未知选项 %s" % str(o.get("kind", "")))


## 走进一格：逐个照抄 `map_scene._commit_enter` + `_dispatch_node` 的判定顺序。
func _enter_node(id: int) -> void:
	var cell := RunState.cell_of(id)
	if cell.is_empty():
		return
	var res := RunState.advance(id)
	if not bool(res.get("ok", false)):
		return
	if not bool(res.get("is_new", false)):
		return                       # 原路返回：什么都不发生（真游戏同口径）
	cell = RunState.resolve_event_kind(cell)
	var dk := RunState.delivery_override_kind()
	if dk != "" and str(cell.get("type", "")) == "event":
		cell = cell.duplicate()
		cell["event_kind"] = dk
	RunState.pending_node = cell
	var dt := RogueMap.display_type(cell)
	match dt:
		"battle", "elite", "boss":
			RunState.pending_level = RunState.next_level(cell)
			_run_battle_now()
		"rest", "event":
			_open_event()
		"chest":
			RunState.gain_gold(50)
			RunState.queue_card_reward("normal")
		"bigchest":
			RunState.grant_bigchest()
		"shop":
			_open_shop()
		"start":
			pass
		_:
			# 未知房：`advance` 已揭示真实类型 —— 再走一次分流
			RunState.complete_current()


# ────────────────────────────────────────────────────────────── 战斗
func _run_battle_now() -> void:
	var lvl: Dictionary = RunState.pending_level
	if lvl.is_empty():
		RunState.complete_current()
		return
	var deck := RunState.build_deck(repo)
	var seed_v := RunState.next_battle_seed()
	_drv = DRIVER.new_from_run(repo, lvl, deck, RunState.hp, RunState.max_hp, seed_v)
	var hp0: int = RunState.hp
	var max0: int = maxi(1, RunState.max_hp)
	var guard := 0
	while not _drv.done() and guard < 4000:
		guard += 1
		var acts: Array = _drv.legal()
		if acts.is_empty():
			break
		_drv.step(_pick_battle_action(acts))
	var eng = _drv.env.engine
	var win: bool = bool(eng.over and eng.result == "胜利")
	var hp1: int = maxi(0, eng.state.hp_self)
	var max1: int = int(eng.state.max_hp_self)
	# 战斗奖励：按掉血百分比 × 房间类别权重（店长定案口径）
	var w: float = float(ROOM_WEIGHT.get(str(RunState.pending_node.get("type", "")), 1.0))
	ret += -float(hp0 - hp1) / float(max0) * 100.0 * R_HP_PER_PCT * w
	_battles += 1
	if win:
		_battles_won += 1
	_last_battle = "%s %s(%d)" % ["胜" if win else "负", str(lvl.get("name", "?")), hp1]
	_after_battle(win, hp1, max1, int(eng.state.self_hp_damage_taken))
	_drv = null


## 战斗内的临时策略（`--battle=greedy`）。
## ⚠️ 这**不是**训练目标，只是「把整局跑得下去」的兜底策略：局外环境必须能打完整局，
##    才谈得上训练局外决策。真正的战斗策略是 R1004 那个 PPO（或以后的搜索），
##    接进来的方式见记忆 §8（外部求解器钩子）。
##
## 比纯「取第一个」多做一件事：**攻击目标选择** —— 优先能一击斩杀的目标，
## 其次血量最低的目标。纯索引策略永远打「第一个敌人格」，对多单位局面明显吃亏。
func _pick_battle_action(acts: Array) -> Array:
	if str(acts[0][0]) == "pick":
		return acts[0]
	var attacks := []
	var plays := []
	var moves := []
	for a: Array in acts:
		match str(a[0]):
			"attack": attacks.append(a)
			"play", "spell", "effect": plays.append(a)
			"move": moves.append(a)
			"end": pass
	# ① 免费且立即见效：能斩杀就先斩杀
	var lethal: Variant = _lethal_attack(attacks)
	if lethal != null:
		return lethal
	# ② 出牌（建立场面 / 抽牌 / 上增益）
	if not plays.is_empty():
		return plays[0]
	# ③ 攻击：打最容易被清掉的那只
	if not attacks.is_empty():
		return _weakest_attack(attacks)
	# ④ 没得打就靠近（近战才需要），否则结束回合
	if not moves.is_empty():
		return moves[0]
	return ["end", 0, 0]


func _target_of(a: Array):
	var dst := Vector2i(int(a[2]) / 3, int(a[2]) % 3)
	return _drv.env.state.unit_at(dst)


func _lethal_attack(attacks: Array) -> Variant:
	for a: Array in attacks:
		var u = _target_of(a)
		if u == null:
			continue
		var src := Vector2i(int(a[1]) / 3, int(a[1]) % 3)
		var me = _drv.env.state.unit_at(src)
		if me == null:
			continue
		if me.effective_power() >= u.health:
			return a
	return null


func _weakest_attack(attacks: Array) -> Array:
	var best: Array = attacks[0]
	var best_hp := 1 << 30
	for a: Array in attacks:
		var u = _target_of(a)
		if u == null:
			continue
		if u.health < best_hp:
			best_hp = u.health
			best = a
	return best


## 战后落账：照抄 `battle_scene._show_over()` 的 run 分支（去掉演出 / 存档 / 成就）。
## ⚠️ 有意省略三件事，都不影响规则：① `RunState.record_battle`（每场重写整份
##    战斗记录文件，训练里纯统计）② `RunRecord` 局记录 ③ 成就 / 解锁计数。
func _after_battle(win: bool, hp1: int, max1: int, taken: int) -> void:
	var lvl: Dictionary = RunState.pending_level
	var tier := int(lvl.get("tier", -1))
	var node_type := str(RunState.pending_node.get("type", ""))
	if not win:
		RunState.hp = 0
		_finish("lose", "战斗失败：%s" % str(lvl.get("name", "?")))
		return
	RunState.hp = maxi(0, hp1)
	RunState.heal(RunState.battle_win_heal())
	# 鸭梨（6019）等会在战斗内抬高上限 —— 写回 run（真游戏同口径）
	RunState.max_hp = maxi(RunState.max_hp, max1)
	# 止血绷带（6029）：本场受伤合计 > 阈值 → 本层下次休息额外回血
	if RunState.has_relic(RunState.BANDAGE_RELIC_ID) and taken > RunState.BANDAGE_THRESHOLD:
		RunState.bandage_add(RunState.BANDAGE_HEAL)
	RunState.on_battle_won(node_type)
	var boss := tier == GameLevels.TIER_BOSS
	var gold := RunState.gold_for_tier(tier)
	if gold > 0:
		RunState.gain_gold(gold)
	var rabbit := RunState.rabbit_foot_gold()
	if rabbit > 0:
		RunState.gain_gold(rabbit)
	var deck_gold := RunState.battle_end_card_gold(repo)
	if deck_gold > 0:
		RunState.gain_gold(deck_gold)
	RunState.reward_type = "boss" if boss else "normal"
	var dropped := RunState.offer_relic_drop(node_type)
	if dropped > 0:
		RunState.queue_relic_reward(dropped)
	var tool := RunState.roll_battle_tool_drop()
	if tool > 0:
		RunState.queue_tool_reward(tool)
	# 第二层 Boss + 三层上锁 → 那组普通卡牌奖励换成信物「完美螺钉」
	if boss and RunState.current_layer == GameLayers.LAYER_TWO and RunState.third_layer_locked():
		RunState.gain_key(RunState.SCREW_RELIC_ID)
	else:
		RunState.queue_battle_card_rewards(RunState.reward_type, str(lvl.get("kind", "battle")))
	if node_type == "elite" and not boss:
		RunState.queue_elite_bonus()
	if boss:
		RunState.queue_card_reward("epic")
		RunState.mark_boss_beaten()
	RunState.complete_current()


# ────────────────────────────────────────────────────────────── 奖励
func _reward_opts() -> Array:
	var out := []
	for idx in RunState.pending_rewards.size():
		var e: Dictionary = RunState.pending_rewards[idx]
		if str(e.get("state", RunState.REWARD_PENDING)) != RunState.REWARD_PENDING:
			continue
		var kind := str(e.get("kind", ""))
		if kind == "cards":
			var cands: Array = e.get("candidates", [])
			for ci in cands.size():
				var cid := int(cands[ci])
				var c := repo.get_card(cid)
				out.append({
					"i": out.size(), "kind": "reward", "op": "pick",
					"entry": idx, "card": cid, "rarity": int(c.rarity) if c != null else 0,
					"label": "选卡「%s」" % (c.card_name if c != null else str(cid)),
				})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃这组卡"})
		elif kind == "deck_delete":
			for di in RunState.deck_ids.size():
				if not RunState.deck_deletable(di):
					continue
				var dc := repo.get_card(int(RunState.deck_ids[di]))
				out.append({
					"i": out.size(), "kind": "reward", "op": "delete",
					"entry": idx, "deck": di,
					"label": "删掉「%s」" % (dc.card_name if dc != null else "?"),
				})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃删卡"})
		elif kind == "relic":
			var rid := int(e.get("id", 0))
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"relic": rid, "label": "领取道具「%s」" % RunState.relic_display_name(rid)})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃「%s」" % RunState.relic_display_name(rid)})
		elif kind == "tool":
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"label": "领取工具"})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃工具"})
		elif kind == "relic_or_key":
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"label": "领取（道具 / 信物二选一）"})
		else:
			# 金币 / 最大生命 / 核心兑换等：点开就是领
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"label": "领取「%s」" % kind})
	if out.is_empty():
		# 队列里全是已处理条目 → 清空，回到地图
		RunState.clear_pending_rewards()
	return out


func _do_reward(o: Dictionary) -> void:
	var idx := int(o.get("entry", -1))
	match str(o.get("op", "")):
		"pick":
			RunState.pick_pending_card(idx, int(o.get("card", 0)))
		"delete":
			RunState.claim_deck_delete_reward(idx, int(o.get("deck", 0)))
		"claim":
			RunState.claim_pending_reward(idx)
		"skip":
			RunState.skip_pending_reward(idx)
	if RunState.pending_reward_count() == 0:
		RunState.clear_pending_rewards()


# ────────────────────────────────────────────────────────────── 卡组编辑（即时道具 / 事件）
## 用真实 `deck_edit.tscn` 的 `_apply(pick)`：四种模式（遗忘 / 锻造 / 旧换新 / 以卡易物）
## 加三种即时道具（鸭血 6024 / 源数之力 6002 / 失忆药水 6004）的落点全在那一个函数里。
## `_cards` 与 `RunState.deck_ids` 一一对应，所以选项下标 = 卡组下标。
func _deck_opts() -> Array:
	if _deck == null:
		var ps = load("res://scenes/deck_edit.tscn")
		if ps == null:
			return []
		_deck = ps.instantiate()
		root.add_child(_deck)
	var out := []
	var n := RunState.deck_ids.size()
	var remove_mode := bool(_deck.call("_is_remove_mode"))
	for di in n:
		if remove_mode and not RunState.deck_deletable(di):
			continue
		var c := repo.get_card(int(RunState.deck_ids[di]))
		out.append({
			"i": out.size(), "kind": "deck", "id": di,
			"label": "选「%s」" % (c.card_name if c != null else "?"),
		})
	return out


func _do_deck(di: int) -> void:
	if _deck == null:
		return
	_deck.call("_apply", di)
	# `_apply` 末尾会挂一个 Timer 等 1.4~2.1s 再转场 —— 这里立刻释放场景，
	# Timer 跟着消失，转场不会发生（状态机自己继续）。
	_release_scenes()


# ────────────────────────────────────────────────────────────── 事件 / 火堆
## 4 个固定动作按钮（真场景里就这 4 个：主选项 / 烤肉 / 第三选项 / 离开）。
## 只把**可见的**进选项 —— 隐藏按钮在真游戏里玩家也点不到。
func _open_event() -> void:
	var ps = load("res://scenes/event.tscn")
	if ps == null:
		RunState.complete_current()
		return
	_ev = ps.instantiate()
	root.add_child(_ev)
	sc = "event"
	opts = []
	var pairs := [["main", "Center/RestBtn", "_ui_main"], ["bbq", "Center/BBQBtn", "_ui_bbq"],
			["alt", "Center/AltBtn", "_ui_alt"], ["leave", "Center/LeaveBtn", "_ui_leave"]]
	for p: Array in pairs:
		var b: Button = _ev.get_node_or_null(str(p[1])) as Button
		# 看不见 / 点不动 = 玩家也点不到 —— 一律不进选项（否则会把「不可选」当成「可选」）
		if b == null or not b.visible or b.disabled:
			continue
		opts.append({
			"i": opts.size(), "kind": "event", "act": str(p[0]),
			"label": b.text,
		})
	if opts.is_empty():
		_ev.queue_free()
		_ev = null
		RunState.complete_current()


func _do_event(act: String) -> void:
	if _ev == null:
		return
	_goto_target = ""
	if act == "leave":
		# 与 `_on_leave()` 逐字等价，但不触发转场（它本来也只是「标记完成 + 回地图」）。
		RunState.complete_current()
	else:
		_ev.call("_ui_%s" % act)
	_release_scenes()


# ────────────────────────────────────────────────────────────── 商店
func _open_shop() -> void:
	var ps = load("res://scenes/shop.tscn")
	if ps == null:
		RunState.complete_current()
		return
	_shop = ps.instantiate()
	root.add_child(_shop)
	sc = "shop"
	opts = []
	# 第一行：本职业奖励卡（3~5 张）
	var row1: Array = _shop.get("_row1")
	for i in row1.size():
		var e: Dictionary = row1[i]
		if bool(e.get("sold", false)):
			continue
		var c: CardData = e["card"]
		var price := int(_shop.call("_row1_price", e))
		opts.append({"i": opts.size(), "kind": "shop", "op": "card", "row": 1, "slot": i,
				"price": price, "card": c.id,
				"label": "买卡「%s」%d 金" % [c.card_name, price]})
	# 第二行：附魔（左 3）+ 陷阱（右 2）
	var row2: Array = _shop.get("_row2")
	for i in row2.size():
		var e2: Dictionary = row2[i]
		if bool(e2.get("sold", false)):
			continue
		if str(e2.get("kind", "")) == "trap":
			var t: TrapData = e2["trap"]
			var p2 := int(_shop.call("_shelf_price", int(t.price)))
			opts.append({"i": opts.size(), "kind": "shop", "op": "trap", "row": 2, "slot": i,
					"price": p2, "trap": int(t.id),
					"label": "买工具「%s」%d 金" % [t.trap_name, p2]})
		else:
			var nm := str(_shop.call("_ench_name", e2))
			opts.append({"i": opts.size(), "kind": "shop", "op": "ench", "row": 2, "slot": i,
					"label": "附魔「%s」" % nm})
	# 第三行：固定服务（删卡 / 最大生命 / 巧克力 / 屠戮匕首=信物）
	var row3: Array = _shop.get("_row3")
	for k in row3.size():
		var e3: Dictionary = row3[k]
		if bool(e3.get("sold", false)):
			continue
		var key := str(e3.get("key", ""))
		var p3 := int(_shop.call("_shelf_price", int(e3["price"]), key == "dagger"))
		opts.append({"i": opts.size(), "kind": "shop", "op": "service", "row": 3, "slot": k,
				"price": p3, "key": key,
				"label": "%s（%d 金）" % [str(e3.get("name", key)), p3]})
	opts.append({"i": opts.size(), "kind": "shop", "op": "leave", "label": "离开商店"})


func _do_shop(o: Dictionary) -> void:
	if _shop == null:
		return
	var op := str(o.get("op", ""))
	var slot := int(o.get("slot", -1))
	match op:
		"card":
			_shop.call("_buy_card", slot)
		"trap":
			_shop.call("_buy_trap", slot)
		"ench":
			# 附魔要在店里再选一张卡：走真场景的选卡页入口，把状态机切到 shop_pick
			_shop.call("_start_enchant", slot)
			_refresh_shop_pick("ench", slot)
			return
		"service":
			var key := str(o.get("key", ""))
			if key == "delete":
				_shop.call("_buy_row3", slot)
				if bool(_shop.get("_deleting")):
					_refresh_shop_pick("delete", slot)
					return
			else:
				_shop.call("_buy_row3", slot)
		"leave":
			RunState.complete_current()
			_release_scenes()
			sc = "map"
			opts = []
			return


## 附魔 / 删卡的第二步：选一张卡组里的卡。
## ⚠️ 这一步**暂不进选项**（真场景靠点坐标成交，headless 下没有布局尺寸）。
##    环境会把状态收起来直接离开，等于「放弃这次附魔 / 删卡」—— 这是当前的已知缺口，
##    会在下一步把 `_on_pick_click` 的成交段抽成 `_commit_pick(idx)` 之后补上。
func _refresh_shop_pick(_why: String, _slot: int) -> void:
	_shop.set("_enchanting", -1)
	_shop.set("_deleting", false)


func _relic_opts() -> Array:
	var out := []
	for rid in RunState.relic_choice:
		out.append({"i": out.size(), "kind": "relic", "id": int(rid),
				"label": "开局道具「%s」" % RunState.relic_display_name(int(rid))})
	return out


# ────────────────────────────────────────────────────────────── 换层 / 终局
func _next_layer() -> void:
	var nxt := GameLayers.next_layer(RunState.current_layer)
	if nxt == GameLayers.LAYER_THREE and not RunState.can_enter_third_layer():
		# 二层打完、三层上锁且信物不齐：真游戏的结算标题是「胜利？」
		_finish("near", "胜利？（三层未开放：信物 %d/3）" % RunState.key_relics.size())
		return
	RunState.advance_layer(nxt)
	ret += R_LAYER_STEP
	sc = "map"
	opts = []


## 结束整局。`kind` 决定终局学分与结果串，别用字符串匹配去猜（旧写法就这么错了一次）。
func _finish(kind: String, text: String) -> void:
	done = true
	result = text
	sc = "over"
	opts = []
	match kind:
		"clear":
			ret += R_CLEAR
		"near":
			ret += R_NEAR
		"cut":
			pass              # 截断不是输：不额外扣分（rollout 边界由训练侧当「未完成」处理）
		_:
			ret += R_LOSE
	RunState.run_active = false


# ══════════════════════════════════════════════════════════════ 观测
func _release_scenes_if_idle() -> void:
	## 保留钩子：真实场景只在它自己的决策态里常驻，切到别的态就该释放。
	## 目前释放统一走 `_release_scenes()`（每次决策后立即调用），这里只做兜底。
	if sc != "event" and _ev != null:
		_ev.queue_free()
		_ev = null
	if sc != "shop" and _shop != null:
		_shop.queue_free()
		_shop = null
	if sc != "deck" and _deck != null:
		_deck.queue_free()
		_deck = null


func _release_scenes() -> void:
	for n in [_ev, _shop, _deck]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	_ev = null
	_shop = null
	_deck = null
	if current_scene != null:
		current_scene.queue_free()
		current_scene = null


func _obs() -> Dictionary:
	var run := {
		"layer": RunState.current_layer,
		"hp": RunState.hp, "max_hp": RunState.max_hp,
		"gold": RunState.gold, "deck": RunState.deck_ids.size(),
		"chocolate": RunState.chocolate, "difficulty": RunState.difficulty,
		"keys": RunState.key_relics.size(), "keys_all": 1 if RunState.has_all_keys() else 0,
		"third_open": 1 if RunState.can_enter_third_layer() else 0,
		"relics": RunState.active_relics(),
		"battles": RunState.battle_wins, "elites": RunState.elite_wins,
		"n_battles": _battles, "n_won": _battles_won, "last_battle": _last_battle,
	}
	return {
		"scene": sc, "opts": opts, "run": run,
		"reward": ret, "done": done, "result": result, "step": step_i,
		"pending_rewards": RunState.pending_reward_count(),
	}
