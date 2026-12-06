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
## ⚠️ 动作全部**走引擎同一个口**（play_from_hand / use_spell / use_effect /
##    attack / move / end_turn），不另写一套规则 —— 这是「零偏差」的前提。
##
## 启动：godot --headless --path . --script res://tools/sim/env_server.gd
## 端口：8791（可用 --port=8792 覆盖）

const SIM = preload("res://tools/sim/sim_env.gd")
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
			out = {"ok": true, "levels": levels.keys()}
		_:
			out = {"ok": false, "err": "unknown cmd %s" % cmd}
	_send(out)


func _send(d: Dictionary) -> void:
	if peer == null:
		return
	peer.put_data((JSON.stringify(d) + "\n").to_utf8_buffer())


# ---------------------------------------------------------------- 开局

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
	var pk := _pending_kind()
	if pk != "" and kind != "pick":
		return {"ok": false, "err": "有待选卡（%s），必须先选完" % pk, "pending": pk}
	var hp_before: int = st.hp_self

	var executed := true
	match kind:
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


## 引擎里「必须先选完才能继续」的待办。真游戏里这些会被 `_on_end_turn` 挡住，
## headless 若不管就会**静默跳过选择**，轨迹直接错 —— 所以这里显式暴露。
## ⚠️ 目前只做「检测 + 拒绝推进」，真正的选卡动作待补（见记忆 §7.6）。
func _pending_kind() -> String:
	var e = env.engine
	if e.crow_pending: return "crow"
	if e.regret_pending: return "regret"
	if e.whale_pending: return "whale"
	if e.endless_pending: return "endless"
	if e.rebirth_pending: return "rebirth"
	if e.recruit_pending: return "recruit"
	if e.focus_pending: return "focus"
	if e.paint_pending: return "paint"
	if e.foresight_mode or e.foresight_pick: return "foresight"
	return ""


# ---------------------------------------------------------------- 观测

func _obs() -> Dictionary:
	var e = env.engine
	var st = env.state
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
		})
	return {
		"turn": e.turn_number, "side": e.current_side,
		"hp": st.hp_self, "max_hp": st.max_hp_self, "hp_opp": st.hp_opponent,
		"energy": st.energy, "hand": hand, "board": board,
		"result": e.result, "reason": e.result_reason,
		"pending": _pending_kind(),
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
