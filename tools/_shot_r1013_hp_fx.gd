extends SceneTree
## R1013 实机图：一笔「没有任何表现事件」的 HP 伤害（模拟分配溢出 / 龙息的路径）
## 是否会被兜底补成「爆点 + 飘字 + 震屏 + 冲进横幅的冲击线」，且血条数字先冻住再掉。
##
## 用法（**不能加 --headless**，也不加 --screenshot —— 加了会被 battle 的自拍逻辑抢走）：
##   Godot --path . --resolution 1280x720 --script res://tools/_shot_r1013_hp_fx.gd
## 结果：_shots/r1013_hp_fx_a.png（命中瞬间）/ _b.png（数字落下后）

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


func _drive(sc: Variant, frames: int) -> void:
	## 截图环境（`--script` + 手动 add_child）里战斗场景的 `_process` / 演出时钟不推进，
	## 动画全靠这里手动催：advance_clock → tick_anims（出队 / 兜底）→ redraw。
	for i in frames:
		sc._advance_clock(1.0 / 60.0)
		sc._tick_anims()
		sc.queue_redraw()
		await process_frame


func _snap(name: String) -> void:
	var img := get_root().get_texture().get_image()
	img.save_png("res://_shots/r1013_%s.png" % name)
	print("[r1013] SAVED %s %s" % [name, str(img.get_size())])


func _m() -> void:
	DirAccess.make_dir_recursive_absolute("res://_shots")
	_setup_run()
	RunState.pending_node = {"type": "battle"}
	RunState.pending_level = GameLevels.builtin_levels()[0]
	var sc: Variant = load("res://scenes/battle.tscn").instantiate()
	get_root().add_child(sc)
	await _wait(44)
	if sc.engine == null:
		print("[r1013] FAIL 引擎没建起来")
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

	var before: int = sc.engine.state.hp_self
	# 走**真实唯一口**：`_damage_player()` 自己不 emit 任何表现事件（正是本轮要兜的路径），
	# 与「常数测量员分配溢出 / 龙息 / 管风琴」落到界面时的情形完全一致。
	sc.engine._damage_player(GameEngine.SIDE_SELF, 7, "测试溢出")
	# 演示脚本里 _process 可能被教程 / 出图流程挂起 —— 手动催一拍，保证兜底与出队真跑过
	print("[r1013] HP %d → %d（_damage_player，无任何表现事件）" % [before, sc.engine.state.hp_self])
	await _drive(sc, 10)
	await _wait(1)
	await process_frame
	await process_frame
	_snap("hp_fx_a")          # 命中瞬间：冲击线 + 爆点 + 飘字，数字还冻在 20
	await _drive(sc, 30)
	await _wait(1)
	await process_frame
	await process_frame
	_snap("hp_fx_b")          # 掉完之后：数字落到 13
	print("[r1013] DONE")
	quit()
