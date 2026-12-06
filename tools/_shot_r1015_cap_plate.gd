extends SceneTree
## R1015 实机图：锁血剩余量读数（战场格缝 / 我方 HP 横幅右侧）是不是真的看得懂。
## 三张：① 满额 20/20；② 挨了 8 点后 12/20；③ 吃满 0/20（转灰但仍在）。
##
## 用法（**不能加 --headless**，也不加 --screenshot —— 加了会被 battle 的自拍逻辑抢走）：
##   Godot --path . --resolution 1280x720 --script res://tools/_shot_r1015_cap_plate.gd
## 结果：_shots/r1015_cap_{full,left,zero}.png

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
	# 应急装甲 6074：玩家 HP 侧「每回合最多受 20 点」→ 血条右边那块牌
	RunState.relics = [GameEngine.EMERGENCY_ARMOR_RELIC_ID]
	# 教程弹层会盖住战场上半场（出图必须关掉）：四条 battle 教程全部标记已读。
	for tid: String in [TutorialScript.ID_BATTLE_BASIC, TutorialScript.ID_BATTLE_ALLY,
			TutorialScript.ID_TOOL_PLACE, TutorialScript.ID_TOOL_USE]:
		ProfileData.mark_tutorial_seen(tid)


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _drive(sc: Variant, frames: int) -> void:
	for i in frames:
		sc._advance_clock(1.0 / 60.0)
		sc._tick_anims()
		sc.queue_redraw()
		await process_frame


func _snap(name: String) -> void:
	var img := get_root().get_texture().get_image()
	img.save_png("res://_shots/r1015_cap_%s.png" % name)
	print("[r1015] SAVED %s %s" % [name, str(img.get_size())])


func _m() -> void:
	DirAccess.make_dir_recursive_absolute("res://_shots")
	_setup_run()
	RunState.pending_node = {"type": "battle"}
	RunState.pending_level = GameLevels.builtin_levels()[0]
	var sc: Variant = load("res://scenes/battle.tscn").instantiate()
	get_root().add_child(sc)
	await _wait(44)
	if sc.engine == null:
		print("[r1015] FAIL 引擎没建起来")
		quit()
		return
	sc._banner = {}
	sc._grid_intro_t = -1.0
	sc._ee_popup = false
	sc._tutorial = []
	sc._tutorial_finished = true
	sc._bubbles = []
	sc._shot_pending = false
	await _wait(3)

	# 我方：赫尔墨斯 9140（吃 20 点上限）；旁边放一张普通盟友当对照（不该出现读数）
	var repo := CardRepo.load_json()
	var hermes := CardData.from_dict(repo.get_card(GameEngine.HERMES_ID).to_dict())
	sc.engine.state.place(hermes, Vector2i(4, 1), GameEngine.SIDE_SELF)
	var ally := CardData.from_dict(repo.get_card(9019).to_dict())
	sc.engine.state.place(ally, Vector2i(3, 1), GameEngine.SIDE_SELF)
	var foe := CardData.from_dict(repo.get_card(GameEngine.HERMES_ID).to_dict())
	sc.engine.state.place(foe, Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
	var r1015_relics: Array[int] = [GameEngine.EMERGENCY_ARMOR_RELIC_ID]
	sc.engine.self_relics = r1015_relics
	var p_hermes: Placement = sc.engine.state.unit_at(Vector2i(4, 1))
	print("[r1015] 单位侧剩余 %d / 玩家侧剩余 %d"
			% [sc.engine.damage_cap_left(p_hermes), sc.engine.player_damage_cap_left()])
	await _drive(sc, 6)
	_snap("full")

	# 单位吃 8 点、玩家 HP 吃 8 点 → 两块牌都该变成 12/20
	sc.engine._cap_turn_damage(p_hermes, 8)
	sc.engine._emergency_armor_cap(8)
	print("[r1015] 各吃 8 点后：单位 %d / 玩家 %d"
			% [sc.engine.damage_cap_left(p_hermes), sc.engine.player_damage_cap_left()])
	await _drive(sc, 6)
	sc._floaters = []          # 把「免伤 N」飘字清掉，只看读数块本身
	sc._banner = {}
	await _drive(sc, 2)
	_snap("left")

	# 吃满 → 0/20（整块转灰，但读数仍在）
	sc.engine._cap_turn_damage(p_hermes, 40)
	sc.engine._emergency_armor_cap(40)
	print("[r1015] 吃满后：单位 %d / 玩家 %d"
			% [sc.engine.damage_cap_left(p_hermes), sc.engine.player_damage_cap_left()])
	await _drive(sc, 6)
	sc._floaters = []
	sc._banner = {}
	await _drive(sc, 2)
	_snap("zero")
	print("[r1015] DONE")
	quit()
