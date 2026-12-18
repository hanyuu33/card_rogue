extends SceneTree
## R1001 / R1005：训练用「单场战斗」环境服务（TCP + JSON lines）
##
## ⚠️ R1005 起，**战斗规则全部搬到 `tools/sim/battle_driver.gd`** —— 本文件只剩
##    TCP 壳 + 关卡清单 + 调试探针。原因：整局训练（run_env.gd）也要打战斗，
##    两条链路必须是同一套规则，否则单场训练的评价数字和整局训练对不上号。
##
## 为什么是 TCP 而不是 stdin/stdout：Godot 的 stdout 混着引擎日志与 print，
## 协议会被污染；TCP 干净且 localhost 往返极低。
##
## 协议（一行一个 JSON）：
##   请求 → {"cmd":"reset", "level":"爆炎鸭阵", "seed":123, "hp":70, "deck":"starter"}
##          {"cmd":"step",  "a":[kind, x, y]}       # 见 battle_driver 的 legal()
##          {"cmd":"obs"}
##          {"cmd":"quit"}
##   响应 → {"ok":true, "obs":{...}, "reward":-0.31, "done":false}
##
## 动作 kind（7 种，语义见 battle_driver.gd）：
##   play / spell / effect / attack / move / end / pick
##
## 启动：godot --headless --path . --script res://tools/sim/env_server.gd
## 端口：8791（可用 --port=8792 覆盖）

const DRIVER = preload("res://tools/sim/battle_driver.gd")
const DEFAULT_PORT := 8791

var repo: CardRepo
var levels := {}              # 关卡名 -> Dictionary
var drv = null                # BattleDriver 实例（未开局为 null）
var server: TCPServer
var peer: StreamPeerTCP = null
var buf := PackedByteArray()
var port := DEFAULT_PORT
var _quit_requested := false


func _initialize() -> void:
	for a in OS.get_cmdline_args():
		if a.begins_with("--port="):
			port = int(a.substr(7))
	repo = CardRepo.load_json()
	for l in GameLevels.builtin_levels():
		levels[str(l["name"])] = l
	# 店长 12-08：彩蛋 Boss「恶魔鸭（复仇）」也要能训练。
	# 它刻意不进 builtin_levels()（否则会出现在调试菜单 / 第二层 boss_pool，
	# 「50% 触发」形同虚设）—— 但**单场战斗环境**是隔离的验证用环境，
	# 在这里显式加载它，不影响真游戏的随机池。取用口只有 revenge_boss()。
	var egg := GameLevels.revenge_boss()
	levels[str(egg["name"])] = egg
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
				buf = PackedByteArray()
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
		# R1218-2300：按**字节**攒行、整行再解 UTF-8。旧写法逐块 get_string_from_utf8()，
		# 分片落在多字节字符中间时该字符解成 U+FFFD（实测 9235「留手」→「�手」，留手失效
		# → 回合结束被弃 → 同种子同动作轨迹漂移）；整行字节到位再解码不受分片影响。
		var pb: PackedByteArray = chunk[1]
		buf.append_array(pb)
		while true:
			var i := buf.find(10)
			if i < 0:
				break
			var line_b := buf.slice(0, i)
			buf = buf.slice(i + 1)
			var line := line_b.get_string_from_utf8().strip_edges()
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

func _do_reset(r: Dictionary) -> Dictionary:
	var lname := str(r.get("level", "爆炎鸭阵"))
	if not levels.has(lname):
		return {"ok": false, "err": "没有这个关卡：%s" % lname, "levels": levels.keys()}
	var lvl: Dictionary = levels[lname]
	var hp := int(r.get("hp", 70))
	var seed_v := int(r.get("seed", 1))
	# 卡组：starter / ids 列表 / **实例字典列表**（R1015 起优先用后者）
	var deck: Array[CardData] = []
	if r.has("deck_cards"):
		for d in (r["deck_cards"] as Array):
			if d is Dictionary:
				deck.append(CardData.from_dict(d))
	elif r.has("deck_ids"):
		for cid in (r["deck_ids"] as Array):
			var c := repo.get_card(int(cid))
			if c != null:
				deck.append(c)
	else:
		deck = repo.starter_deck()
	if deck.is_empty():
		return {"ok": false, "err": "卡组为空"}
	# ── R1011 战斗训练保真：把「这一场在整局里是什么」补上 ──
	# 不补这三项，单场环境比真游戏**系统性地更难**，练出来的策略搬不进去：
	#   ① `max_hp`：`SimEnv` 只有 hp>0 才当上限，否则上限=当前值。
	#      整局打到 Boss 时常见 `hp 53 / max 115`，同一发「回复 20% 上限」在
	#      单场环境里只能回 11 点、在整局回 23 点 —— 差一倍。
	#   ② `relics`：`SimEnv` 读 `RunState.active_relics()`，而单场环境从不 start_run，
	#      所以**一件遗物都没有**；整局里到精英时手上通常有 2~3 件。
	#   ③ `difficulty`：敌方按 `RunState.scaled_enemy_card` 缩放。
	# 实测依据见 R1010：同一个权重在整局里 普通战 96% / Boss 60%，
	# 单场（无遗物、上限=当前血）只有 75% / 31%。
	var max_hp := int(r.get("max_hp", 0))
	# ⚠️ 一律**先清空**：不清的话上一局 reset 带进来的遗物会漏到下一局，
	#    训练里就会时不时凭空多一件道具（静默、且只影响部分局）。
	RunState.relics.clear()
	RunState.spent_relics.clear()
	# R1218-2000：单场环境**跨局 RunState 隔离**（同 start_run 的新局初值）。
	# 单场 env_server 从不 start_run，但战斗内的卡会写这些跨战斗全局：
	#   `RunState.add_card`（懊悔 9265 / 音符·其他职业盟友）→ deck_ids 只增不减；
	#   `RunState.grow_card`（击杀成长）→ card_growth；雕像 statue_charge（+1/回合）；
	#   lucky7_turns / crescent_battles（每回合 / 每场计数）；pipe_ready（烟斗领用）。
	# 不清就会随会话累积：实测同一局（启示者_g04）幽深回响伤害 全新 1 → r3 会话 9 → 采样会话 241，
	# 同种子同动作胜负随「此前跑过多少局」改变（r3 记 134 胜，污染进程重评 137 胜）。
	# 只清这些会跨战斗累积的字段；`player_class` / `difficulty` 等下段照旧按请求写。
	RunState.deck_ids.clear()
	RunState.deck_mods.clear()
	RunState.card_growth.clear()
	RunState.statue_charge = 0
	RunState.lucky7_turns = 0
	RunState.crescent_battles = 0
	RunState.pipe_ready = false
	RunState.core_lost = 0
	RunState.core_armed = false
	if r.has("relics"):
		for x in (r["relics"] as Array):
			RunState.relics.append(int(x))
	RunState.difficulty = int(r.get("difficulty", 0))
	drv = DRIVER.new(repo, lvl, deck, hp, seed_v, seed_v, max_hp)
	_noop = 0
	_last_sig = ""
	return {"ok": true, "obs": _obs(), "done": _done()}


# ---------------------------------------------------------------- 动作

## R1029：**空转熔断**。掩码与引擎判据一旦不一致（实测：嘲讽挡住的目标仍在
## 动作列表里，引擎静默拒收），策略会一直选同一个被拒动作，400 步全白烧 ——
## 评估侧表现为「0% 胜、只掉 30% 血、平均 3 回合」，训练侧表现为
## 一条无信息的截断轨迹。这里做最后一道防线：**连续 3 次没有任何状态变化**
## 就替他结束回合，并在 obs 里标 `auto_end`，方便统计还剩多少这类情况。
var _noop := 0
var _last_sig := ""

func _state_sig(o: Dictionary) -> String:
	# 有界滚动哈希：不能直接用 acc*131 累乘（单位一多就溢出 64 位）。
	# ⚠️ 也别写 `o.get("board") or []` —— GDScript 的 `or` 返回 **bool**，
	#    这里踩过一次：签名恒为 null → 熔断几乎每回合都触发、把回合强行结束掉。
	var bd: Array = o.get("board", [])
	var hnd: Array = o.get("hand", [])
	var acc := 7
	for u in bd:
		acc = (acc * 131 + int(u.get("hp", 0)) * 7 + int(u.get("pow", 0)) * 3 \
			+ int(u.get("r", 0)) * 11 + int(u.get("c", 0)) * 13 \
			+ int(u.get("own", 0)) * 17) % 1000003
	return "%s|%s|%s|%s|%s|%d|%d" % [str(o.get("turn")), str(o.get("energy")),
			str(o.get("hp")), str(o.get("hp_opp")), str(o.get("pending_id")),
			acc, hnd.size()]

func _do_step(r: Dictionary) -> Dictionary:
	if drv == null:
		return {"ok": false, "err": "还没 reset"}
	var a: Variant = r.get("a")
	if a == null:
		return {"ok": false, "err": "动作要 [kind, x, y]"}
	var res: Dictionary = drv.step(a as Array)
	if bool(res.get("ok", false)) and not bool(res.get("done", false)):
		# ⚠️ GDScript 的 `or` 返回 **bool**（不是 Python 返回操作数），
		#    写 `res.get("obs") or {}` 会把 Dictionary 赋成 true。
		var o: Dictionary = res.get("obs", {})
		var sig := _state_sig(o)
		if sig == _last_sig:
			_noop += 1
		else:
			_noop = 0
		_last_sig = sig
		if _noop >= 3 and int(drv._pending_id()) < 0:
			_noop = 0
			print("[空转熔断] 连续 3 次动作无状态变化，代替执行「结束回合」")
			var res2: Dictionary = drv.step(["end", 0, 0])
			res2["auto_end"] = true
			_last_sig = _state_sig(res2.get("obs", {}))
			return res2
	return res


func _done() -> bool:
	return drv == null or drv.done()


func _obs() -> Dictionary:
	if drv == null:
		return {"turn": 0, "side": "", "hp": 0, "max_hp": 0, "hp_opp": 0,
				"energy": 0, "hand": [], "board": [], "result": "", "reason": "",
				"pending": "", "pending_id": -1, "pending_opts": [], "actions": []}
	return drv.obs()


# ---------------------------------------------------------------- 调试探针

## ── 仅调试：把局面摆成「需要特定场面才会出现」的待选 ──────────────────────
## ⚠️ **训练路径永不调用**。它直接改 state / 直接挂 pending，不经过任何结算，
##    唯一目的是把 revive / regret / merge / cannonize 这 4 类撞出来 ——
##    随机对局要凑齐「弃牌区有盟友 / 有其他职业卡 / 卡组有素体 / 有量产型代达罗斯」
##    的概率太低，靠随机跑等于不验证。
##    用法：{"cmd":"probe","kind":"revive"} → 返回 obs（pending 已就位），
##    之后照常走 `step(["pick", id, code])`，验证的是同一条真实路径。
func _do_probe(r: Dictionary) -> Dictionary:
	if drv == null or drv.env == null:
		return {"ok": false, "err": "还没 reset"}
	var kind := str(r.get("kind", ""))
	var st = drv.env.state
	var e = drv.env.engine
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
