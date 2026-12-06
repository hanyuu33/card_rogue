extends SceneTree
## R1000：引擎吞吐基线（headless 直跑，不经场景树）
##
## 目的只有一个 —— 回答「同一份 game_engine.gd 不开界面能跑多快」。
## 结论出来后，才决定要不要另写一份 Python 模拟器。
##
## ⚠️ 这里**不是**训练器的策略，只是「能不能跑、跑多快」的量具：
##    我方用最笨的贪心（有费就放空位），敌方用引擎自带 AI（ai_action_queue /
##    run_ai_unit 本来就是引擎内方法，battle_scene 只是驱动器）。
##    跑得快慢与策略无关 —— 量的是引擎本身。

const SEED_BASE := 20251206
const MAX_TURNS := 60


func _initialize() -> void:
	var repo := CardRepo.load_json()
	var base_deck: Array[CardData] = repo.starter_deck()
	print("[bench] starter_deck = %d 张" % base_deck.size())

	# 先跑 1 场看通不通，再跑批量测速（避免一上来跑 50 场才发现报错）
	var t0 := Time.get_ticks_usec()
	var turns1 := run_one(base_deck, 0)
	var ms1 := float(Time.get_ticks_usec() - t0) / 1000.0
	print("[bench] 单场：%d 回合，%.1f ms" % [turns1, ms1])

	var n := 20
	var t1 := Time.get_ticks_usec()
	var total := 0
	for i in range(n):
		total += run_one(base_deck, i + 1)
	var dt := float(Time.get_ticks_usec() - t1) / 1000000.0
	print("[bench] %d 场 / %.3f s → %.1f 场/秒　平均 %d 回合/场　%.3f ms/回合" % [
		n, dt, float(n) / maxf(dt, 0.001), total / n, dt * 1000.0 / maxi(1, total)])

	# 换算成训练口径：一场真实对局 ≈ 一层 12 步 + 战斗，粗估 20 场战斗
	print("[bench] 折算：%.0f 场战斗/分钟" % (float(n) / maxf(dt, 0.001) * 60.0))
	quit(0)


func run_one(base_deck: Array[CardData], si: int) -> int:
	var deck: Array[CardData] = []
	for c in base_deck:
		deck.append(c)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED_BASE + si
	# 血量给足，让这场能打久一点 —— 我们要量的是「完整一局的成本」，不是「几回合就死」
	var st := FieldState.new(deck, 90, 45, -1, "bench", true, rng)
	var e := GameEngine.new(st)
	e.ai_enabled = true
	e.start_game(5, 50, true)

	var turns := 0
	while not e.over and turns < MAX_TURNS:
		my_play(e, st)
		my_attack(e, st)
		if e.over:
			break
		e.end_turn()
		drive_enemy(e)
		turns += 1
	return turns


## 我方攻击：只求「这场能真打完」，所以见到射程内目标就打。
func my_attack(e: GameEngine, st: FieldState) -> void:
	for r in range(FieldState.BOARD_ROWS):
		for c in range(FieldState.BOARD_COLS):
			var cell := Vector2i(r, c)
			var u = st.unit_at(cell)
			if u == null or u.owner != GameEngine.SIDE_SELF or u.tapped:
				continue
			var tg: Array = e.attack_targets(cell, GameEngine.SIDE_SELF, u.card)
			if tg.is_empty():
				continue
			e.attack(cell, tg[0], GameEngine.SIDE_SELF)
			if e.over:
				return


## 我方：贪心把能出的单位摆出去。**只为把引擎推起来**，不代表好的打法。
func my_play(e: GameEngine, st: FieldState) -> void:
	var guard := 0
	while guard < 30:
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
			if GameEngine.card_may_enter_board(c) or c.is_field():
				var cell := free_own_cell(st)
				if cell.x >= 0:
					e.play_from_hand(i, cell)
					did = true
					break
		if not did:
			break


func free_own_cell(st: FieldState) -> Vector2i:
	# 我方半场 = 下面三行；从靠后排往前排找空位
	for r in range(FieldState.BOARD_ROWS - 1, FieldState.BOARD_ROWS / 2 - 1, -1):
		for c in range(FieldState.BOARD_COLS):
			var v := Vector2i(r, c)
			if not st.board.has(v):
				return v
	return Vector2i(-1, -1)


## 敌方：把引擎自带 AI 一次走完（battle_scene._ai_step 的等价循环）
func drive_enemy(e: GameEngine) -> void:
	var guard := 0
	while not e.over and guard < 300:
		guard += 1
		var q: Array = e.ai_action_queue()
		if q.is_empty():
			e.end_turn()
			return
		e.run_ai_unit(q[0])
