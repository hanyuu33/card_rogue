extends SceneTree
## R1019 实机截图：商店右上角「工具」栏（三格常驻 + 两段式丢弃上膛态）。
##
## 用法（**不能加 --headless**）：
##   Godot_v4.3-stable_win64_console.exe --path . --resolution 1280x720 \
##     --script res://tools/_shot_r1019_traps.gd
## ⚠️ 别传 `--screenshot`（shop_scene._ready 会自拍并 quit，await 回不来）。
##
## 输出 res://_shots/r1019_traps.png      —— 三格常驻
##      res://_shots/r1019_traps_arm.png  —— 第 2 格已上膛（红框 + 「丢弃?」+ 名字条）

var _trap_ids: Array[int] = []


func _initialize() -> void:
	print("[r1019] init")
	_m.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _snap(name: String) -> void:
	var img := get_root().get_texture().get_image()
	img.save_png("res://_shots/r1019_%s.png" % name)
	print("[r1019] SAVED %s %s" % [name, str(img.get_size())])


func _m() -> void:
	DirAccess.make_dir_recursive_absolute("res://_shots")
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
	RunState.run_active = true
	RunState.gold = 500
	RunState.pending_node = {"type": "shop"}
	# 三个工具全塞满 —— 这样栏位是「满的」，才能顺带看出「货架工具被置灰」那条口径。
	var pool: Array = TrapRepo.load_json().shop_traps()
	for k in mini(3, pool.size()):
		var t: TrapData = pool[k]
		_trap_ids.append(int(t.id))
		RunState.gain_trap(int(t.id))
	print("[r1019] traps=%s free=%d" % [str(RunState.traps), RunState.trap_free_slots()])
	RunState.store_shop_state(RunState.current_node_id,
			{"row1": [[8004, 0, 0], [8001, 0, 0], [8002, 0, 0]],
			"row2": [], "row3": []})
	var sc: Variant = load("res://scenes/shop.tscn").instantiate()
	get_root().add_child(sc)
	await _wait(40)
	print("[r1019] scene ok, bar_x=%.1f cell0=%s" % [sc._trap_bar_x(), str(sc._trap_cell_rect(0))])
	_snap("traps")
	# 第二张：把第 2 格上膛（等价于点了一下），红框 + 「丢弃?」+ 名字条都该出现
	sc._trap_arm = 1
	sc._trap_arm_until = Time.get_ticks_msec() + 60000
	sc.queue_redraw()
	await _wait(6)
	_snap("traps_arm")
	# 第三张：真的丢弃第 2 格 → 槽变空、提示出现
	var dropped: int = RunState.discard_trap(1)
	sc._trap_arm = -1
	sc._trap_arm_until = 0
	sc._set_hint("已丢弃（截图用）")
	sc.queue_redraw()
	await _wait(6)
	print("[r1019] dropped=%d traps_now=%s" % [dropped, str(RunState.traps)])
	_snap("traps_dropped")
	quit()
