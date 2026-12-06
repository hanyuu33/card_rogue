extends SceneTree
## R1001：训练用环境服务（TCP + JSON lines）
##
## 为什么是 TCP 而不是 stdin/stdout：Godot 的 stdout 混着引擎日志与 print，
## 协议会被污染；TCP 干净且 localhost 往返极低。
##
## 协议（一行一个 JSON）：
##   请求 → {"cmd":"reset", "level":"爆炎鸭阵", "seed":123, "hp":70, "deck":"starter"}
##          {"cmd":"step",  "a":[kind, x, y]}       # 见 _legal() 产出的三元组
##          {"cmd":"obs"}
##          {"cmd":"quit"}
##   响应 → {"ok":true, "obs":{...}, "reward":-0.31, "done":false}
##
## 动作 kind（R1002 起共 7 种）：
##   play   [x=手牌序号, y=格号(r*3+c)]   从手牌打出
##   spell  [x=手牌序号, y=格号]          技能对目标
##   effect [x=手牌序号, y=0]             效果牌
##   attack [x=源格号, y=目标格号]        攻击
##   move   [x=源格号, y=目标格号]        移动
##   end    [0,0]                         结束回合（含敌方整回合）
##   pick   [x=待选id, y=code]            **选卡**，见 _do_pick()
##          · 普通待选：code = 候选下标；-1 = 放弃（仅 `_can_skip` 的待选）
##          · 组合页：code = 槽号*10000 + 卡下标；90000 提交、90001 取消
##          · 有待选时 `_legal()` **只**返回 pick —— 与真游戏面板挡出牌同口径
##
## ⚠️ 动作全部**走引擎同一个口**（play_from_hand / use_spell / use_effect /
##    attack / move / end_turn），不另写一套规则 —— 这是「零偏差」的前提。
##
## 启动：godot --headless --path . --script res://tools/sim/env_server.gd
## 端口：8791（可用 --port=8792 覆盖）

const SIM = preload("res://tools/sim/sim_env.gd")
## ⚠️ 不是 class_name，必须自己 preload（与 game_engine.gd / assemble_overlay.gd 同路径）。
const AssembleRules = preload("res://scripts/assemble_rules.gd")
const DEFAULT_PORT := 8791
const TARGET_FPS := 2000
const MAX_ACTIONS := 400      # 单次枚举上限，防止极端局面把一帧拖爆

var repo: CardRepo
var levels := {}              # 关卡名 -> Dictionary
var env = null                # SimEnv 实例（未开局为 null）
var server: TCPServer
var peer: StreamPeerTCP = null
var buf := ""
var port := DEFAULT_PORT
var _quit_requested := false


func _initialize() -> void:
	for a in OS.get_cmdline_args():
		if a.begins_with("--port="):
			port = int(a.substr(7))
	repo = CardRepo.load_json()
	for l in GameLevels.builtin_levels():
		levels[str(l["name"])] = l
	# ⚠️ 关键：SceneTree 的 _process 是按帧驱动的，默认帧率会把每个请求拖到
	# 「等下一帧」——实测 6.9 ms/次（≈ 144Hz 的等待），比计算本身高一个数量级。
	# 关掉限帧后主循环不再空等，往返降到亚毫秒级。
	Engine.max_fps = 0
	server = TCPServer.new()
	var err := server.listen(port, "127.0.0.1")
	print("[env] 端口 %d 监听 %s（关卡 %d 个）" % [port, "成功" if err == OK else "失败 %d" % err, levels.size()])
	_serve()
	quit(0)


func _serve() -> void:
	## ⚠️ 不用 `_process`：实测主循环被 vsync 钉在 **145 Hz**（`Engine.max_fps=2000` 也压不动），
	## 每个请求平均要等半帧 ≈ 6.9 ms —— 比计算本身高一个数量级。
	## 这里在 `_initialize` 里自驱动轮询，延迟降到亚毫秒（忙等 200µs 一次）。
	while not _quit_requested:
		if peer == null:
			if server.is_connection_available():
				peer = server.take_connection()
				peer.set_no_delay(true)
				buf = ""
				print("[env] 客户端接入")
			else:
				continue
		peer.poll()
		if peer.get_status() == StreamPeerTCP.STATUS_NONE:
			print("[env] 客户端断开")
			peer = null
			continue
		var n: int = peer.get_available_bytes()
		if n <= 0:
			# ⚠️ **不许 sleep**：实测 Windows 的 delay_usec 实际睡约 1ms，
			# 往返会被顶到 1.9ms（纯 ping 就是 1.89ms，计算只占 0.09ms）。
			# 这里纯忙等吃满一个核 —— 训练场景本来就该跑满，延迟换吞吐值得。
			continue
		var chunk: Array = peer.get_partial_data(n)
		if int(chunk[0]) != OK:
			continue
		buf += (chunk[1] as PackedByteArray).get_string_from_utf8()
		while buf.find("\n") >= 0:
			var i := buf.find("\n")
			var line := buf.substr(0, i).strip_edges()
			buf = buf.substr(i + 1)
			if line != "":
				_reply(line)


func _reply(line: String) -> void:
	var req: Variant = JSON.parse_string(line)
	if req == null or typeof(req) != TYPE_DICTIONARY:
		_send({"ok": false, "err": "bad json"})
		return
	var r: Dictionary = req
	var cmd := str(r.get("cmd", ""))
	if cmd == "quit":
		_send({"ok": true, "bye": true})
		peer = null
		_quit_requested = true
		return

	var out := {}
	match cmd:
		"reset":
			out = _do_reset(r)
		"step":
			out = _do_step(r)
		"obs":
			out = {"ok": true, "obs": _obs(), "done": _done()}
		"ping":
			out = {"ok": true, "t": Time.get_ticks_usec()}
		"levels":
			out = {"ok": true, "levels": _level_info()}
		"probe":
			out = _do_probe(r)
		_:
			out = {"ok": false, "err": "unknown cmd %s" % cmd}
	_send(out)


func _send(d: Dictionary) -> void:
	if peer == null:
		return
	peer.put_data((JSON.stringify(d) + "\n").to_utf8_buffer())


## 关卡清单（带 tier / 敌方血量 / 单位数）—— 训练要按**类别**采样，
## 光有名字没法分层（普通 / 精英 / Boss 的掉血基线差一个量级）。
const TIER_NAMES := ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]


func _level_info() -> Array:
	var out := []
	for l in GameLevels.builtin_levels():
		var t := int(l.get("tier", -1))
		out.append({
			"name": str(l["name"]),
			"tier": t,
			"tier_name": TIER_NAMES[t] if t >= 0 and t < TIER_NAMES.size() else str(t),
			"enemy_hp": GameLevels.enemy_hp_of(l),
			"units": (l["enemy_units"] as Array).size(),
			"turn_limit": int(l.get("turn_limit", 0)),
		})
	return out


# ---------------------------------------------------------------- 开局

## ── 仅调试：把局面摆成「需要特定场面才会出现」的待选 ──────────────────────
## ⚠️ **训练路径永不调用**。它直接改 state / 直接挂 pending，不经过任何结算，
##    唯一目的是把 revive / regret / merge / cannonize 这 4 类撞出来 ——
##    随机对局要凑齐「弃牌区有盟友 / 有其他职业卡 / 卡组有素体 / 有量产型代达罗斯」
##    的概率太低，靠随机跑等于不验证。
##    用法：{"cmd":"probe","kind":"revive"} → 返回 obs（pending 已就位），
##    之后照常走 `step(["pick", id, code])`，验证的是同一条真实路径。
func _do_probe(r: Dictionary) -> Dictionary:
	if env == null:
		return {"ok": false, "err": "还没 reset"}
	var kind := str(r.get("kind", ""))
	var st = env.state
	var e = env.engine
	if e.over:
		return {"ok": false, "err": "对局已结束，先 reset"}
	var note := ""
	match kind:
		"revive":
			var ally := _first_card_of_kind("盟友")
			if ally == null:
				return {"ok": false, "err": "卡池里找不到盟友卡"}
			st.discard.append(ally)
			e.revive_pending = true
			e.revive_remaining = 1
			note = "弃牌区塞入 %s" % ally.card_name
		"regret":
			var other := _first_other_class_card()
			if other == null:
				return {"ok": false, "err": "找不到其他职业的卡"}
			st.discard.append(other)
			e.regret_pending = true
			note = "弃牌区塞入其他职业卡 %s" % other.card_name
		"merge":
			var body: CardData = repo.get_card(GameEngine.PROTO_ID)
			if body == null:
				return {"ok": false, "err": "卡池里找不到素体"}
			st.deck.append(body)
			e.merge_pending = true
			note = "卡组塞入素体"
		"cannonize":
			if st.hand.is_empty():
				var filler := _first_card_of_kind("盟友")
				if filler == null:
					return {"ok": false, "err": "卡池里找不到盟友卡"}
				st.hand.append(filler)
			e._start_cannonize(1, "probe")
			note = "开一组「手卡变聚能炮击」待选"
		_:
			return {"ok": false, "err": "未知 probe kind：%s" % kind}
	return {"ok": true, "note": note, "obs": _obs()}


func _first_card_of_kind(k: String) -> CardData:
	for c: CardData in repo.all_cards():
		if c.kind == k:
			return CardData.from_dict(c.to_dict())   # 独立副本，别改到卡池原型
	return null


func _first_other_class_card() -> CardData:
	var me := RunState.player_class
	for c: CardData in repo.all_cards():
		if c.kind == "盟友" and not repo.is_own_class_card(c, me):
			return CardData.from_dict(c.to_dict())
	return null

func _do_reset(r: Dictionary) -> Dictionary:
	var lname := str(r.get("level", "爆炎鸭阵"))
	if not levels.has(lname):
		return {"ok": false, "err": "没有这个关卡：%s" % lname, "levels": levels.keys()}
	var lvl: Dictionary = levels[lname]
	var hp := int(r.get("hp", 70))
	var seed_v := int(r.get("seed", 1))
	# 卡组：starter 或 ids 列表（训练后期要换卡组）
	var deck: Array[CardData] = []
	if r.has("deck_ids"):
		for cid in (r["deck_ids"] as Array):
			var c := repo.get_card(int(cid))
			if c != null:
				deck.append(c)
	else:
		deck = repo.starter_deck()
	if deck.is_empty():
		return {"ok": false, "err": "卡组为空"}
	env = SIM.new(repo, lvl, deck, hp, seed_v, seed_v)
	return {"ok": true, "obs": _obs(), "done": _done()}


# ---------------------------------------------------------------- 动作

func _do_step(r: Dictionary) -> Dictionary:
	if env == null:
		return {"ok": false, "err": "还没 reset"}
	var a: Variant = r.get("a")
	if a == null or (a as Array).size() < 3:
		return {"ok": false, "err": "动作要 [kind, x, y]"}
	var arr: Array = a
	var kind := str(arr[0])
	var x := int(arr[1])
	var y := int(arr[2])
	var e = env.engine
	var st = env.state
	var pid := _pending_id()
	if pid >= 0 and kind != "pick":
		return {"ok": false, "err": "有待选（%s），必须先选完" % PK_NAMES[pid], "pending": PK_NAMES[pid]}
	var hp_before: int = st.hp_self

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
				return {"ok": true, "obs": _obs(), "reward": 0.0, "done": _done(),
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

	# 战斗内奖励：以损血为主 + 输赢（对应 reward.py 的 COMBAT 口径）
	var dmg: int = maxi(0, hp_before - st.hp_self)
	var rew := -float(dmg) / float(maxi(1, st.max_hp_self)) * 100.0 * 0.10
	if e.over:
		rew += 2.0 if e.result == "胜利" else -3.0
	return {"ok": true, "obs": _obs(), "reward": rew, "done": _done(), "exec": executed}


func _done() -> bool:
	return env == null or env.engine.over


## ── 待选卡（R1002）────────────────────────────────────────────────────
## 引擎里「必须先选完才能继续」的待办。真游戏里这些会被 UI 面板挡住，
## headless 若不管就会**静默跳过选择**，轨迹直接错。
##
## ⚠️ R1001 的版本只列了 9 条（crow/regret/whale/endless/rebirth/recruit/focus/paint/
##    foresight），**漏了 12 条**（组合 / 淘汰 / 能量物质 / 回炉 / 复活 / 影步 / 合体 /
##    许愿 / 创造 / 加农 / 惊奇）—— 漏的那些 `_legal()` 不会枚举、`_do_step` 也不挡，
##    动作照常执行但选择被静默跳过，轨迹与真游戏分叉。
##
## 现在改为**单一判据口**：直接问引擎 `has_pending_player_choice()`（battle_scene /
##    探针 / 回归共用的那一个），再按 `_auto_resolve_one()` 的**完全相同顺序**认领
##    当前该处理哪一类。顺序不一致会让「同时挂两个待办」时选错分支。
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


func _obs() -> Dictionary:
	if env == null:
		return {"turn": 0, "side": "", "hp": 0, "max_hp": 0, "hp_opp": 0,
				"energy": 0, "hand": [], "board": [], "result": "", "reason": "",
				"pending": "", "pending_id": -1, "pending_opts": [], "actions": []}
	var e = env.engine
	var st = env.state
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
		})
	return {
		"turn": e.turn_number, "side": e.current_side,
		"hp": st.hp_self, "max_hp": st.max_hp_self, "hp_opp": st.hp_opponent,
		"energy": st.energy, "hand": hand, "board": board,
		# R1003：观测编码需要的规模量（不进 obs 的话编码侧只能恒填 0）
		"deck_size": st.deck.size(), "discard_size": st.discard.size(),
		"result": e.result, "reason": e.result_reason,
		"pending": PK_NAMES[pid] if pid >= 0 else "",
		"pending_id": pid,
		"pending_opts": popts,
		"sig": _sig(),
		"actions": _legal(),
	}


## 合法动作枚举。返回 [[kind, x, y], ...]，语义与 _do_step 完全对应。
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
		for dst in e.attack_targets(cell, GameEngine.SIDE_SELF, u.card):
			out.append(["attack", cell.x * 3 + cell.y, dst.x * 3 + dst.y])
		if not u.card.is_fort() and not u.moved:
			for dst in _move_cells(e, cell, GameEngine.SIDE_SELF):
				out.append(["move", cell.x * 3 + cell.y, dst.x * 3 + dst.y])
		if out.size() > MAX_ACTIONS:
			return out

	out.append(["end", 0, 0])
	return out


## 待选时的合法动作：[[\"pick\", 待选id, code], ...]。
## code 的语义见 _do_pick()：普通待选 = 候选下标（-1 = 放弃），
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


## 单位可落格：自己半场的空格（引擎侧还有更细的闸门，这里只做粗筛，非法会被 _do_step 拒）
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
