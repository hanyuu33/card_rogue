extends SceneTree
## 单场诊断：打印每回合双方场上单位、血量、我方能否攻击

func _initialize() -> void:
	var repo := CardRepo.load_json()
	var base_deck: Array[CardData] = repo.starter_deck()
	print("卡组：")
	for c in base_deck:
		print("   %-10s %-4s cost=%d pow=%d hp=%d range=%d speed=%d traits=%s" % [
			c.card_name, c.kind, c.cost, c.power, c.health, c.attack_range, c.move_speed, str(c.traits)])

	var deck: Array[CardData] = []
	for c in base_deck:
		deck.append(c)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20251206
	var st := FieldState.new(deck, 90, 45, -1, "diag", true, rng)
	var e := GameEngine.new(st)
	e.ai_enabled = true
	e.start_game(5, 50, true)

	for t in range(8):
		print("\n── 回合 %d  我方力=%d  敌血=%d  我血=%d" % [e.turn_number, st.energy, st.hp_opponent, st.hp_self])
		print("   手牌：%s" % str(_hand_names(st)))
		print("   我方场上：%s" % str(_board(st, GameEngine.SIDE_SELF)))
		print("   敌方场上：%s" % str(_board(st, GameEngine.SIDE_OPPONENT)))
		if e.over:
			print("   over=%s (%s)" % [e.result, e.result_reason])
			break
		# 尝试出牌
		for i in range(st.hand.size()):
			var c: CardData = st.hand[i]
			if not e.can_play_from_hand(i):
				continue
			if c.is_effect():
				e.use_effect(i)
			elif GameEngine.card_may_enter_board(c) or c.is_field():
				var cell := _free(st)
				if cell.x >= 0:
					e.play_from_hand(i, cell)
			break
		# 尝试攻击
		var atk_n := 0
		for r in range(6):
			for col in range(3):
				var cell2 := Vector2i(r, col)
				var u = st.unit_at(cell2)
				if u == null or u.owner != GameEngine.SIDE_SELF or u.tapped:
					continue
				var tg: Array = e.attack_targets(cell2, GameEngine.SIDE_SELF, u.card)
				if tg.size() > 0:
					e.attack(cell2, tg[0], GameEngine.SIDE_SELF)
					atk_n += 1
		if atk_n == 0:
			print("   ⚠ 我方本回合 0 次攻击")
		e.end_turn()
		var g := 0
		while not e.over and g < 200:
			g += 1
			var q: Array = e.ai_action_queue()
			if q.is_empty():
				e.end_turn()
				break
			e.run_ai_unit(q[0])
	print("\n结束：over=%s result=%s (%s)" % [e.over, e.result, e.result_reason])
	quit(0)


func _hand_names(st: FieldState) -> Array:
	var o := []
	for c in st.hand:
		o.append("%s(%d费%s)" % [c.card_name, c.cost, "" if not c.unplayable else "×"])
	return o


func _board(st: FieldState, side: String) -> Array:
	var o := []
	for cell in st.board:
		var p = st.board[cell]
		if p.owner == side:
			o.append("%s@%s %d/%d%s" % [p.card.card_name, str(cell), p.effective_power(), p.health, " T" if p.tapped else ""])
	return o


func _free(st: FieldState) -> Vector2i:
	for r in range(5, 2, -1):
		for c in range(3):
			var v := Vector2i(r, c)
			if not st.board.has(v):
				return v
	return Vector2i(-1, -1)
