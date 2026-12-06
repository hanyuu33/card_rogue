extends SceneTree
## R1013 探针：验证界面侧「HP 伤害兜底演出」是否真的会补，且不会和专属演出重复。
##   A) 模拟一笔**没有任何表现事件**的 HP 伤害 → 兜底应补（pending + hp_hit + 冲击线）
##   B) 模拟一笔**已有专属演出**的 HP 伤害（先 _freeze_hp 再扣）→ 兜底应跳过
## 用法：godot --headless --path . --script res://tools/_probe_r1013_ui.gd

func _initialize() -> void:
	_m.call_deferred()


func _setup_run() -> void:
	ProfileData.set_test_mode()
	RunSave.set_test_mode()
	RunState.end_run()
	RunState.reset()
	RunState.pending_rewards = []
	UiGate.reset()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261207
	RunState.start_run(RogueMap.generate(rng))
	RunState.relic_choice = []


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _m() -> void:
	_setup_run()
	RunState.pending_node = {"type": "battle"}
	RunState.pending_level = GameLevels.builtin_levels()[0]
	var sc: Variant = load("res://scenes/battle.tscn").instantiate()
	get_root().add_child(sc)
	await _wait(40)
	if sc.engine == null:
		print("[r1013] FAIL 引擎没建起来")
		quit()
		return
	sc._banner = {}
	sc._grid_intro_t = -1.0
	sc._ee_popup = false
	sc._tutorial = []
	sc._tutorial_finished = true
	await _wait(3)

	# ── A：无表现事件的 HP 伤害（模拟龙息 / 分配溢出这种只播报的路径）
	var a_before: int = sc.engine.state.hp_self
	sc.engine.state.hp_self = a_before - 7
	await _wait(2)
	var a_pend: bool = sc._hp_pending.has("hp_self")
	var a_queue := 0
	for ev: Dictionary in sc._delayed:
		if str(ev.get("kind", "")) == "hp_hit" and str(ev.get("data", {}).get("hpkey", "")) == "hp_self":
			a_queue += 1
	print("[r1013] A 无表现 HP -7 ｜ pending=%s  hp_hit 排队=%d  冲击线=%d" % [
			str(a_pend), a_queue, sc._hp_surge.size()])

	# ── B：有专属演出（trample / hp 那种先冻再扣）→ 兜底应跳过
	await _wait(20)          # 等 A 那笔的 hp_hit 掉完
	var b_before: int = sc.engine.state.hp_self
	sc._freeze_hp("hp_self", 5)
	sc.engine.state.hp_self = b_before - 5
	var b_pend_before: int = sc._hp_pending.size()
	await _wait(2)
	var b_queue := 0
	for ev2: Dictionary in sc._delayed:
		if str(ev2.get("kind", "")) == "hp_hit" and str(ev2.get("data", {}).get("hpkey", "")) == "hp_self":
			b_queue += 1
	print("[r1013] B 已冻 HP -5 ｜ 待扣前后=%s 额外 hp_hit=%d（应为 0）" % [
			str(b_pend_before), b_queue])

	# ── C：回血不该触发
	var c_before: int = sc.engine.state.hp_self
	sc.engine.state.hp_self = c_before + 3
	await _wait(2)
	var c_queue := 0
	for ev3: Dictionary in sc._delayed:
		if str(ev3.get("kind", "")) == "hp_hit":
			c_queue += 1
	print("[r1013] C 回血 +3 ｜ hp_hit 排队=%d（应为 0）" % c_queue)

	# ── D：践踏的两个事件是否压出穿透线 / 冲击线
	sc._pierce_lines.clear()
	sc._hp_surge.clear()
	sc._on_engine_action("trample_hit", {"cell": Vector2i(2, 2), "side": "opponent",
			"amount": 8, "name": "木桩B", "from": Vector2i(1, 2), "atk_name": "践踏者"})
	sc._on_engine_action("trample", {"side": "opponent", "amount": 4,
			"def_name": "木桩B", "atk_name": "践踏者"})
	var d_pierce: int = sc._pierce_lines.size()
	var d_surge: int = sc._hp_surge.size()
	await _wait(2)
	print("[r1013] D 践踏事件 ｜ 穿透线=%d（应 1）  冲击线=%d（应 1）" % [d_pierce, d_surge])
	print("[r1013] DONE")
	quit()
