extends SceneTree
## R1013 探针：践踏 / 分配伤害的**表现事件**到底发了哪几条。
## 目的：确认「缺少特效」是「引擎没发事件」还是「界面没消费」。
## 用法：godot --headless --path . --script res://tools/_probe_r1013_hp_fx.gd

var log_lines: Array[String] = []


func _mk(id: int, nm: String, kind: String, cost: int, pw: int, hp: int,
		rng := 1, spd := 1, traits: Array = []) -> CardData:
	var c := CardData.new()
	c.id = id
	c.card_name = nm
	c.kind = kind
	c.cost = cost
	c.power = pw
	c.health = hp
	c.attack_range = rng
	c.move_speed = spd
	for t in traits:
		c.traits.append(str(t))
	return c


func _watch(eng: GameEngine, tag: String) -> void:
	eng.action.connect(func(k: String, d: Dictionary) -> void:
		var keys: Array[String] = []
		for key in d.keys():
			keys.append(str(key))
		var extra := ""
		for key in ["amount", "damage", "dmg", "side", "cell", "seg", "seq", "total",
				"spilled", "hits", "src", "name", "source", "atk_name", "def_name"]:
			if d.has(key):
				extra += " %s=%s" % [key, str(d[key])]
		log_lines.append("  [%s] %-18s%s" % [tag, k, extra]))


func _new_eng(hp_me := 40, hp_foe := 40) -> GameEngine:
	var st := FieldState.new([], hp_me, hp_foe, -1, "probe", false)
	var eng := GameEngine.new(st)
	eng.ai_enabled = false
	eng.start_game(1)
	return eng


func _init() -> void:
	print("=== A：践踏穿列（我方攻击 → 敌方单位 → 敌方 HP）===")
	var a := _new_eng()
	_watch(a, "A")
	var a_atk := _mk(9001, "践踏者", "盟友", 0, 12, 20, 1, 1, ["践踏"])
	a.state.place(a_atk, Vector2i(2, 2), GameEngine.SIDE_SELF)
	var a_def := _mk(9002, "木桩A", "盟友", 0, 0, 4, 1, 1)
	a.state.place(a_def, Vector2i(1, 2), GameEngine.SIDE_OPPONENT)
	var a_def2 := _mk(9003, "木桩B", "盟友", 0, 0, 4, 1, 1)
	a.state.place(a_def2, Vector2i(0, 2), GameEngine.SIDE_OPPONENT)
	a.attack(Vector2i(2, 2), Vector2i(1, 2))
	print("\n".join(log_lines))
	print("  我方 HP %d / 敌方 HP %d" % [a.state.hp_self, a.state.hp_opponent])

	log_lines.clear()
	print("\n=== B：敌方践踏打我方 → 溢出到我方 HP ===")
	var b := _new_eng()
	_watch(b, "B")
	var b_foe := _mk(9004, "敌方践踏者", "盟友", 0, 12, 20, 1, 1, ["践踏"])
	b.state.place(b_foe, Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
	var b_me := _mk(9005, "我方木桩", "盟友", 0, 0, 4, 1, 1)
	b.state.place(b_me, Vector2i(3, 2), GameEngine.SIDE_SELF)
	var b_me2 := _mk(9006, "我方后排", "盟友", 0, 0, 4, 1, 1)
	b.state.place(b_me2, Vector2i(FieldState.BOARD_ROWS - 1, 2), GameEngine.SIDE_SELF)
	b.attack(Vector2i(2, 2), Vector2i(3, 2), GameEngine.SIDE_OPPONENT)
	print("\n".join(log_lines))
	print("  我方 HP %d / 敌方 HP %d" % [b.state.hp_self, b.state.hp_opponent])

	log_lines.clear()
	print("\n=== C：土元素入场分配（只打单位，不漏 HP）===")
	var c := _new_eng()
	_watch(c, "C")
	var c_el_card := _mk(9235, "土元素", "盟友", 8, 5, 13, 1, 1, ["留手", "嘲讽"])
	var c_el: Placement = c.state.place(c_el_card, Vector2i(3, 2), GameEngine.SIDE_SELF)
	var c_f1 := _mk(9007, "敌方前排", "盟友", 0, 0, 3, 1, 1)
	c.state.place(c_f1, Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
	var c_f2 := _mk(9008, "敌方后排", "盟友", 0, 0, 3, 1, 1)
	c.state.place(c_f2, Vector2i(1, 2), GameEngine.SIDE_OPPONENT)
	c._earth_primal_enter(c_el)
	print("\n".join(log_lines))

	log_lines.clear()
	print("\n=== D：常数测量员分配 16（单位吃不完 → 漏我方 HP）===")
	var d := _new_eng()
	_watch(d, "D")
	var d_sv_card := _mk(9260, "常数测量员", "盟友", 0, 0, 40, 1, 1)
	var d_sv: Placement = d.state.place(d_sv_card, Vector2i(0, 2), GameEngine.SIDE_OPPONENT)
	var d_t := _mk(9009, "我方厚块", "盟友", 0, 0, 5, 1, 1)
	d.state.place(d_t, Vector2i(4, 2), GameEngine.SIDE_SELF)
	var d_t2 := _mk(9010, "我方后排块", "盟友", 0, 0, 4, 1, 1)
	d.state.place(d_t2, Vector2i(FieldState.BOARD_ROWS - 1, 2), GameEngine.SIDE_SELF)
	d._surveyor_act(Vector2i(0, 2), d_sv)
	print("\n".join(log_lines))
	print("  我方 HP %d / 敌方 HP %d" % [d.state.hp_self, d.state.hp_opponent])

	log_lines.clear()
	print("\n=== E：飞踢击杀溢出（沿列穿到 HP）===")
	var e := _new_eng()
	_watch(e, "E")
	var e_foe := _mk(9011, "敌方厚桩", "盟友", 0, 0, 18, 1, 1)
	e.state.place(e_foe, Vector2i(1, 2), GameEngine.SIDE_OPPONENT)
	var e_foe2 := _mk(9012, "敌方木桩", "盟友", 0, 0, 4, 1, 1)
	e.state.place(e_foe2, Vector2i(0, 2), GameEngine.SIDE_OPPONENT)
	e._flying_kick(GameEngine.SIDE_SELF, Vector2i(1, 2), e._mk(9216, "飞踢", "技能", 2, 0, 0))
	print("\n".join(log_lines))
	print("  敌方 HP %d" % e.state.hp_opponent)

	quit()
