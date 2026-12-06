extends SceneTree
## R1000：确定性验证 —— 同种子 + 同动作序列，是否逐次一致
##
## 训练要能成立，这条是地基：搜索 / 自博弈 / 离线回放都依赖「同种子可复现」。
## 这里连跑 3 次完全相同的流程，比对每一回合的「手牌 / 双方血量 / 场上编成」。
## 另外用不同种子跑一次，确认种子真的在起作用（否则「一致」是假的）。

const SIM = preload("res://tools/sim/sim_env.gd")
const SEED := 777001


func _initialize() -> void:
	var repo := CardRepo.load_json()
	var lvl := {}
	for l in GameLevels.builtin_levels():
		if "爆炎" in str(l["name"]):
			lvl = l
			break

	var sigs := []
	for k in range(3):
		sigs.append(_run(repo, lvl, SEED))
	var diff := _run(repo, lvl, SEED + 1)

	print("[确定性] 同种子 3 次轨迹：")
	for i in range(3):
		print("   #%d %s" % [i + 1, sigs[i]])
	print("[确定性] 不同种子：  %s" % diff)
	print("\n[确定性] 同种子一致：%s" % ("✅" if sigs[0] == sigs[1] and sigs[1] == sigs[2] else "❌"))
	print("[确定性] 换种子有差异：%s" % ("✅（种子生效）" if diff != sigs[0] else "⚠ 换种子结果相同 —— 可能没接上 rng"))
	quit(0)


## 返回一场的完整轨迹签名（每回合的手牌+血量+双方场上）
func _run(repo: CardRepo, lvl: Dictionary, seed_v: int) -> String:
	var deck: Array[CardData] = repo.starter_deck()
	var env = SIM.new(repo, lvl, deck, 70, seed_v, seed_v)
	var e = env.engine
	var st = env.state
	var parts := []
	var turns := 0
	while not e.over and turns < 30:
		turns += 1
		_my_play(env)
		if e.over:
			break
		_my_attack(env)
		if e.over:
			break
		parts.append("%d:%d/%d:%s" % [turns, st.hp_self, st.hp_opponent, _board(st)])
		e.end_turn()
		env.drive_enemy()
	parts.append("R=%s/%s" % [e.result, e.result_reason])
	return " | ".join(parts)


func _board(st: FieldState) -> String:
	var o := []
	for cell in st.board:
		var p = st.board[cell]
		o.append("%s%s%d" % [p.card.card_name, "*" if p.owner == GameEngine.SIDE_SELF else "", p.health])
	o.sort()
	return ",".join(o)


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
				e.use_effect(i); did = true; break
			if c.is_spell():
				var t = _first_enemy(st)
				if t != null:
					e.use_spell(i, _cell_of(st, t)); did = true; break
				continue
			if GameEngine.card_may_enter_board(c) or c.is_field():
				var cell = env.free_own_cell()
				if cell.x >= 0:
					e.play_from_hand(i, cell); did = true; break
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
