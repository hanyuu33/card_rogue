extends SceneTree
## godot --headless --path . --script res://scripts/test_impact_timing.gd -- --level 0 --nomusic

var failures := 0
var b
const SRC := Vector2i(1, 0)
const DST := Vector2i(1, 1)


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1
	else:
		print("✓ ", label)


func step(ms: int) -> void:
	b._clock_ms = float(ms)
	b._tick_anims()


func _run() -> void:
	b = load("res://scenes/battle.tscn").instantiate()
	root.add_child(b)
	b.set_process(false)
	var e: GameEngine = b.engine
	e.ai_enabled = false
	e.state.board.clear()
	e.state.effects.clear()
	var total: int = b._standalone_deck.size()
	check(total > 0 and b._run_deck_cards().size() == total and e.standalone_deck_size == total, "完整卡组保留已抽手牌")
	e.state.effects.append(b.repo.get_card(9002))
	e.state.hp_opponent = 30
	e._echo_tick(GameEngine.SIDE_SELF)
	check(e.state.hp_opponent == 29 - 2 * int(total / 10.0), "幽深回响按完整构筑计伤")
	e.state.effects.clear()
	var a := e.state.place(b.repo.get_card(8003), SRC, GameEngine.SIDE_SELF)
	var d := e.state.place(b.repo.get_card(8003), DST, GameEngine.SIDE_OPPONENT)
	d.health = 1
	d.armor = 1
	b._clock_ms = 0.0
	e.attack(SRC, DST)
	var hit := int(b.ATK_IMPACT_T * b.ATK_DUR_MS)
	step(hit - 1)
	check(not b._dying.is_empty() and b._show_hp(d, d.health) == 1 and b._shown_armor(d) == 1, "致死攻击命中前保留生命与护甲")
	check(b._floaters.is_empty(), "命中前没有伤害飘字")
	step(hit)
	check(not b._hp_pending.has(d) and b._shown_armor(d) == 0 and not b._floaters.is_empty(), "命中当帧扣血破甲并飘字")
	step(5000)
	e.state.hp_opponent = 1
	a.tapped = false
	e.attack_hp(SRC, Vector2i(0, 0))
	step(5000 + hit - 1)
	check(e.state.hp_opponent == 0 and b._show_hp("hp_opp", 0) == 1, "直击溢伤不虚增命中前血量")
	step(5000 + hit)
	check(b._show_hp("hp_opp", 0) == 0, "直击落地扣血")
	step(10000)
	d = e.state.place(b.repo.get_card(8003), DST, GameEngine.SIDE_OPPONENT)
	d.health = 20
	for i in 3:
		d.health -= 2
		b._on_engine_action("attack", {"src": SRC, "dst": DST, "damage": 2})
	for i in 3:
		var start: int = 10000 + i * b.ATK_DUR_MS
		step(start + hit - 1)
		check(b._visible_attack(a, b._now()).start == start and b._show_hp(d, d.health) == 20 - 2 * i, "连击 %d 保留前摇" % (i + 1))
		step(start + hit)
		check(b._show_hp(d, d.health) == 18 - 2 * i, "连击 %d 落地扣血" % (i + 1))
	step(16000)
	check(b._attacks.is_empty() and b._hp_pending.is_empty(), "队列清空")
	print("Impact timing failures: ", failures)
	quit(1 if failures else 0)
