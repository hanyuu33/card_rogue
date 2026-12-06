extends SceneTree
## R1008 实机截图：商店货架的「盟友 / 工事」数值条 + 描述板数值行。
##
## 用法（**不能加 --headless**）：
##   Godot_v4.3-stable_win64_console.exe --path . --resolution 1280x720 \
##     --script res://tools/_shot_r1008_shop.gd -- --target shop_stats
## ⚠️ **别传 `--screenshot`**：shop_scene._ready 见到它会在 0.6 秒后自拍并 quit()，
##    await 还没回来进程就退了（R1008 踩过，表现为「零输出、rc=0」）。
##
## 货架钉死三张：熊 8004（盟友，4 项）/ 木栅栏 8001（工事，3 项）/
## 攻击 8002（技能，**不该**出条 —— 对照用）。
## 输出 res://_shots/r1008_shop.png 与 res://_shots/r1008_shop_hover.png。

var _target := "shop_stats"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--target")
	if i >= 0 and i + 1 < args.size():
		_target = args[i + 1]
	print("[r1008] init target=%s" % _target)
	_m.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _snap(name: String) -> void:
	var img := get_root().get_texture().get_image()
	img.save_png("res://_shots/r1008_%s.png" % name)
	print("[r1008] SAVED %s %s" % [name, str(img.get_size())])


func _m() -> void:
	DirAccess.make_dir_recursive_absolute("res://_shots")
	ProfileData.set_test_mode()
	RunSave.set_test_mode()
	RunState.end_run()
	RunState.reset()
	RunState.pending_rewards = []
	UiGate.reset()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261206
	RunState.start_run(RogueMap.generate(rng))
	RunState.relic_choice = []
	RunState.run_active = true
	RunState.gold = 500
	RunState.pending_node = {"type": "shop"}
	# 货架钉死（进入商店时 `_restore_shop` 会原样恢复，不重摇）。
	RunState.store_shop_state(RunState.current_node_id,
			{"row1": [[8004, 0, 0], [8001, 0, 0], [8002, 0, 0]],
			"row2": [], "row3": []})
	print("[r1008] run ready, instantiating shop")
	var sc: Variant = load("res://scenes/shop.tscn").instantiate()
	get_root().add_child(sc)
	print("[r1008] added, waiting")
	await _wait(40)
	print("[r1008] row1=%d frames ok" % sc._row1.size())
	_snap("shop")
	# 第二张：「选中查看」第一张（熊）→ 描述板应多出一行「力量 3   生命 14 …」
	if _target == "shop_hover":
		sc._sel_row1 = 0
		sc._hover = sc._row1_base
		sc.queue_redraw()
		await _wait(4)
		_snap("shop_hover")
	else:
		sc._sel_row1 = 0
		sc._hover = sc._row1_base
		sc.queue_redraw()
		await _wait(4)
		_snap("shop_hover")
	quit()
