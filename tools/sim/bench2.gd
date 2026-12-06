extends SceneTree
## R1000：真实关卡吞吐基线（headless，经 SimEnv 装载真实敌方编成）
##
## 与 bench.gd 的区别：bench.gd 是空场（敌人没编成，量的是「循环开销」）；
## 这里是**真关卡**，敌人按 enemy_units 站位、带 AI、会移动会打 —— 量的才是
## 「一场真实战斗要多久」。

const SIM = preload("res://tools/sim/sim_env.gd")
const SEED_BASE := 20251206
const MAX_TURNS := 40


func _initialize() -> void:
	var repo := CardRepo.load_json()
	var lvls := GameLevels.builtin_levels()
	print("[bench2] 关卡数 %d" % lvls.size())

	# 取第一层普通 / 精英 / Boss 各一关，看不同规模的战斗成本
	var targets := [
		["普通·遭遇战", lvls[0]],
		["普通·使魔鸭群", lvls[1]],
		["精英·鸭子队长", _find(lvls, "队长")],
		["Boss·虚骨龙", _find(lvls, "虚骨")],
	]

	for t in targets:
		var label: String = t[0]
		var lvl: Dictionary = t[1]
		if lvl.is_empty():
			print("[bench2] %-12s 未找到关卡" % label)
			continue
		var deck: Array[CardData] = repo.starter_deck()
		var n := 10
		var turns_total := 0
		var wins := 0
		var hp_loss := 0
		var t0 := Time.get_ticks_usec()
		for i in range(n):
			var env = SIM.new(repo, lvl, deck, 80, SEED_BASE + i, SEED_BASE + i)
			turns_total += play(env)
			if env.engine.result == "胜利":
				wins += 1
			hp_loss += 80 - maxi(0, env.state.hp_self)
		var dt := float(Time.get_ticks_usec() - t0) / 1000000.0
		print("[bench2] %-12s %d 场 / %5.2fs → %6.1f 场/秒 │ 平均 %d 回合 │ 胜率 %d/%d │ 平均掉血 %d" % [
			label, n, dt, float(n) / maxf(dt, 0.001),
			turns_total / n, wins, n, hp_loss / n])

	quit(0)


func _find(lvls: Array, kw: String) -> Dictionary:
	for lvl in lvls:
		if kw in str(lvl["name"]):
			return lvl
	return {}


## 打一场：出牌 → 技能 → 单位攻击 → 敌方 AI。返回回合数。
func play(env) -> int:
	var e = env.engine
	var st = env.state
	var turns := 0
	while not e.over and turns < MAX_TURNS:
		turns += 1
		_my_play(env)
		if e.over:
			break
		_my_attack(env)
		if e.over:
			break
		e.end_turn()
		env.drive_enemy()
	return turns


func _my_play(env) -> void:
	var e = env.engine
	var st = env.state
	var guard := 0
	while guard < 25:
		guard += 1
		var did := false
		for i in range(st.hand.size()):
			if not e.can_play_from_hand(i):
				continue
			var c: CardData = st.hand[i]
			if c.is_effect():
				e.use_effect(i)
				did = true
				break
			if c.is_spell():
				# 技能要选目标：打第一个能打到的敌人
				var tgt = _first_enemy(st)
				if tgt != null:
					e.use_spell(i, _cell_of(st, tgt))
					did = true
					break
				continue
			if GameEngine.card_may_enter_board(c) or c.is_field():
				var cell = env.free_own_cell()
				if cell.x >= 0:
					e.play_from_hand(i, cell)
					did = true
					break
		if not did:
			break


func _my_attack(env) -> void:
	var e = env.engine
	var st = env.state
	for r in range(FieldState.BOARD_ROWS):
		for c in range(FieldState.BOARD_COLS):
			var cell = Vector2i(r, c)
			var u = st.unit_at(cell)
			if u == null or u.owner != GameEngine.SIDE_SELF or u.tapped:
				continue
			var tg: Array = e.attack_targets(cell, GameEngine.SIDE_SELF, u.card)
			if tg.is_empty():
				continue
			e.attack(cell, tg[0], GameEngine.SIDE_SELF)
			if e.over:
				return


func _first_enemy(st: FieldState):
	for r in range(FieldState.BOARD_ROWS):
		for c in range(FieldState.BOARD_COLS):
			var u = st.unit_at(Vector2i(r, c))
			if u != null and u.owner == GameEngine.SIDE_OPPONENT:
				return u
	return null


func _cell_of(st: FieldState, unit) -> Vector2i:
	for cell in st.board:
		if st.board[cell] == unit:
			return cell
	return Vector2i(-1, -1)
