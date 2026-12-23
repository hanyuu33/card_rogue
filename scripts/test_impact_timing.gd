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
	# 同一格两笔独立伤害，第二笔有专属弹道。
	e._hit_unit(d, 2, "中毒")
	e._hit_unit(d, 3, "弹跳飞刀")
	b._on_engine_action("knife_fly", {"cell": DST, "idx": 0})
	step(16159)
	check(b._show_hp(d, d.health) == 14, "16159 两笔命中前 HP=%d" % b._show_hp(d, d.health))
	step(16160)
	check(b._show_hp(d, d.health) == 12, "16160 中毒独立落地 HP=%d" % b._show_hp(d, d.health))
	step(16240)
	check(b._show_hp(d, d.health) == 9 and b._floaters.size() == 2, "16240 飞刀落地 飘字=%d" % b._floaters.size())
	step(19000)
	e.state.board.clear()
	var guard := e.state.place(b.repo.get_card(8003), DST, GameEngine.SIDE_SELF)
	guard.health = 1
	guard.guarding = true
	e.over = false
	e.state.place(b.repo.get_card(8003), SRC, GameEngine.SIDE_OPPONENT)
	e._absorb_by_guard(3)
	b._on_engine_action("hp", {"src": SRC, "dst": DST, "side": GameEngine.SIDE_OPPONENT, "damage": 0})
	step(19001)
	check(b._show_hp(guard, guard.health) == 1, '19001 代受冻结 HP=%d' % b._show_hp(guard, guard.health))
	step(19000 + hit - 1)
	check(b._dying.size() == 1 and b._show_hp(guard, guard.health) == 1, "19929 致死代受留场 dying=%d" % b._dying.size())
	step(19000 + hit)
	check(not b._hp_pending.has(guard), "19930 代受释放 pending=%s" % b._hp_pending.has(guard))
	step(22000)
	e.state.board.clear()
	var laser := e.state.place(b.repo.get_card(9241), SRC, GameEngine.SIDE_OPPONENT)
	e.state.laser_aim_cols.assign([0, 1])
	var rear := Vector2i(e.back_row(GameEngine.SIDE_SELF), 0)
	e.state.place(b.repo.get_card(8003), rear, GameEngine.SIDE_SELF).health = 1
	e.state.hp_self = 30
	e.state.hp_opponent = 30
	e.over = false
	e._laser_cannon_act(SRC, laser)
	step(22259)
	check(b._show_hp("hp_self", e.state.hp_self) == 30, "22259 光柱前 HP=%d" % b._show_hp("hp_self", e.state.hp_self))
	step(22399)
	check(b._show_hp('hp_self', e.state.hp_self) == 30, '22399 溢出前保留 HP')
	step(22400)
	check(b._show_hp("hp_self", e.state.hp_self) == 31 - laser.effective_power(), "22400 首列溢出 HP=%d" % b._show_hp("hp_self", e.state.hp_self))
	step(22410)
	check(not b._hp_pending.has("hp_self") and e.state.hp_self == 31 - 2 * laser.effective_power(), "22410 第二列直击")
	step(30000)
	check(b._delayed.is_empty() and b._hp_pending.is_empty(), "大步进后无残留")
	e.state.board.clear()
	e.state.enemy_effects.assign([b.repo.get_card(9201)])
	var before := e.state.hp_self
	e._naval_gun(GameEngine.SIDE_OPPONENT)
	step(30179)
	check(e.state.hp_self < before and b._show_hp("hp_self", e.state.hp_self) == before and not b._hp_pending.has("hp_opp"), "30179 舰炮 self=%d opp待扣=%s" % [b._show_hp("hp_self", e.state.hp_self), b._hp_pending.get("hp_opp")])
	step(30180)
	check(not b._hp_pending.has("hp_self"), "30180 舰炮落地")
	step(30319)
	step(33000)
	d = e.state.place(b.repo.get_card(8003), DST, GameEngine.SIDE_SELF)
	d.health = 30
	e._hit_unit(d, 3, "火墙")
	b._on_engine_action("fire_wall_hit", {"cell": DST, "dmg": 3})
	step(33159)
	check(b._show_hp(d, d.health) == 30 and b._floaters.is_empty(), "33159 火墙未抢跑")
	step(33160)
	check(b._floaters.size() == 1 and b._show_hp(d, d.health) == 27, "33160 火墙飘字=%d" % b._floaters.size())
	step(35000)
	for i in 5:
		e._hit_unit(d, 1, "龙息", true, false, -1, i)
	for i in 5:
		step(35160 + i * 150)
		check(b._show_hp(d, d.health) == 26 - i, "龙息第 %d 段" % (i + 1))
	step(38000)
	e._hit_unit(d, 2, "流星雨")
	b._on_engine_action("meteor", {"cell": DST, "unit": d, "dmg": 2})
	step(38279)
	check(b._show_hp(d, d.health) == 22 and b._floaters.is_empty(), "流星落地前")
	step(38280)
	check(b._show_hp(d, d.health) == 20 and b._floaters.size() == 1, "流星只结一次")
	step(41000)
	e.state.place(b.repo.get_card(8003), SRC, GameEngine.SIDE_OPPONENT)
	b._on_engine_action("move", {"src": Vector2i(0, 0), "dst": SRC})
	d.health -= 2
	b._on_engine_action("attack", {"src": SRC, "dst": DST, "damage": 2})
	step(42349)
	check(b._show_hp(d, d.health) == 20, "敌方滑行 420 + 前摇 930")
	step(42350)
	check(b._show_hp(d, d.health) == 18, "敌方移动后命中")
	step(46000)
	check(b._delayed.is_empty() and b._hp_pending.is_empty() and not b._tick_anims(), "演出收尾解除结算阻塞")
	print("Impact timing failures: ", failures)
	quit(1 if failures else 0)
