extends SceneTree
## R884 特效验收出图：一次运行跑多组，每组只铺少量卡，环和数值条都看得清。
## 用法（**不能加 --headless**）：
##   Godot_v4.3-stable_win64_console.exe --path . --resolution 1280x720 \
##     --script res://tools/_shot_r884_fx.gd -- --fx states
##   `--fx` 可选 states / activate / field / combat，缺省 = 全跑。
## 输出：_shots/r884fx_<group>.png

var _sc: Variant = null
var _repo: CardRepo = null
var _only := ""


func _initialize() -> void:
	_only = _arg("--fx", "")
	_m.call_deferred()


func _arg(key: String, dflt: String) -> String:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i] == key and i + 1 < a.size():
			return a[i + 1]
	return dflt


func _setup_run() -> void:
	ProfileData.set_test_mode()
	# R744 新手教程认档案里的「看过没」，首次进战斗必弹（盖掉半个屏幕）
	# 六条教程全部标成已看（id 见 `tutorial_script.gd` 顶部常量）——
	# 只标 battle_basic 挡不住工具类那两条，弹层会从 `_tutorial_poll` 里自己长出来。
	ProfileData.tutorial_seen = ["map_walk", "map_choco", "battle_basic",
			"battle_ally", "tool_place", "tool_use"]
	RunSave.set_test_mode()
	RunState.end_run()
	RunState.reset()
	RunState.pending_rewards = []
	UiGate.reset()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261124
	RunState.start_run(RogueMap.generate(rng))
	RunState.relic_choice = []


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _kill_tut(n: Node) -> void:
	## R744 教程弹层是独立 CanvasLayer，可能挂在场景树任意一层；出图一律先清掉。
	for c in n.get_children():
		if c is TutorialOverlay:
			c.visible = false
			c.set_process(false)
			for k in c.get_children():
				k.visible = false
		else:
			_kill_tut(c)


func _snap(name: String) -> void:
	# 教程条会在 `_tut_update_bar()` 里被重新点亮 —— 每次出图前强制压下去
	_kill_tut(get_root())
	if _sc._tut_bar != null:
		_sc._tut_bar.visible = false
	_sc._banner = {}
	_sc.status_text = ""
	_sc.queue_redraw()
	await _wait(6)
	var img := get_root().get_texture().get_image()
	img.save_png("res://_shots/r884fx_%s.png" % name)
	print("[r884fx] SAVED %s %s" % [name, str(img.get_size())])


func _put(cell: Vector2i, id: int, side := GameEngine.SIDE_OPPONENT) -> Placement:
	var p: Placement = _sc.engine.state.place(_repo.get_card(id), cell, side)
	if p == null:
		push_error("[r884fx] place 失败 %d @ %s" % [id, str(cell)])
	return p


func _clear_board() -> void:
	_sc.engine.state.board.clear()
	_sc.engine.state.trap_fields.clear()
	_sc.engine.state.sealed_cells.clear()
	_sc.engine.state.field_effects.clear()
	_sc.engine.state.field_owner.clear()
	_sc.engine.state.air_raid_cells.clear()
	_sc.engine.state.laser_aim_cols.clear()
	_sc._flames.clear()
	_sc._breaths.clear()
	_sc._bursts.clear()
	_sc._shield_fx = {}


func _m() -> void:
	DirAccess.make_dir_recursive_absolute("res://_shots")
	_setup_run()
	RunState.pending_node = {"type": "battle"}
	RunState.pending_level = GameLevels.builtin_levels()[0]
	_sc = load("res://scenes/battle.tscn").instantiate()
	get_root().add_child(_sc)
	await _wait(48)
	_sc._banner = {}
	_sc._grid_intro_t = -1.0
	_sc._ee_popup = false
	_sc._tutorial = []
	_sc._tutorial_finished = true
	if _sc._tut_bar != null:
		_sc._tut_bar.visible = false
	_sc._show_scroll_hint = false
	_sc.status_text = ""
	_repo = CardRepo.load_json()
	for g in ["states", "activate", "field", "combat"]:
		if _only != "" and _only != g:
			continue
		await call("_group_" + g)
	print("[r884fx] DONE")
	quit()


func _group_states() -> void:
	## 八种状态环同屏：嘲讽 / 冰封 / 眩晕 / 沉睡 / 铸造 / 免伤 / 屏障 / 禁足 / 承伤。
	_clear_board()
	# 敌侧 row0~1（3 列 × 2 行 = 6）+ 我侧 row3（3 格）= 9 格
	var taunt := _put(Vector2i(0, 0), 1011)                       # 铁壁卫兵：自带嘲讽
	var frozen := _put(Vector2i(0, 1), 1013)
	frozen.frozen = true
	var stun := _put(Vector2i(0, 2), 1050)
	stun.stun_left = 3
	var sleep := _put(Vector2i(1, 0), 9116)                       # 恶魔鸭：沉睡
	if sleep != null:
		sleep.sleep_left = 2
	var fuse := _put(Vector2i(1, 1), 9133)                        # 量产型赫卡：铸造倒计时
	if fuse != null:
		fuse.fuse_left = 3
	var cap := _put(Vector2i(1, 2), 9140)                         # 赫尔墨斯：免伤力场
	if cap != null:
		cap.turn_dmg_taken = 20
		cap.turn_dmg_key = _sc.engine.turn_number
	var barrier := _put(Vector2i(3, 0), 8060, GameEngine.SIDE_SELF)   # 能量屏障（一次性护盾）
	if barrier != null:
		barrier.first_hit_shield = true
	var rooted := _put(Vector2i(3, 1), 8005, GameEngine.SIDE_SELF)
	rooted.rooted = 2
	var guard := _put(Vector2i(3, 2), 8074, GameEngine.SIDE_SELF)     # 替 HP 承伤（绿环）
	if guard != null:
		guard.guarding = true
	_sc.queue_redraw()
	await _snap("states")


func _group_activate() -> void:
	## 可发动（F）+ 可发动徽标 + 点击选中后的放大态。
	_clear_board()
	var bear := _put(Vector2i(3, 1), 8004, GameEngine.SIDE_SELF)   # 熊：回春（可发动）
	var bear2 := _put(Vector2i(3, 0), 8001, GameEngine.SIDE_SELF)
	var bear3 := _put(Vector2i(3, 2), 8018, GameEngine.SIDE_SELF)
	for p in [bear, bear2, bear3]:
		if p != null:
			p.tapped = false
	_sc.queue_redraw()
	await _snap("activate")
	if bear != null:
		_sc.selection = ["board", Vector2i(3, 1)]
		_sc.queue_redraw()
		await _snap("activate_sel")


func _group_field() -> void:
	## 场地类标记：陷阱 / 封锁（大蒜）/ 场地效果 / 空袭准星 / 激光瞄准列。
	_clear_board()
	for c: Vector2i in [Vector2i(0, 0), Vector2i(0, 1), Vector2i(0, 2)]:
		_sc.engine.state.trap_fields[c] = 7002                     # 冰冻陷阱（TrapArt id 是 7xxx，不是卡 id 80xx）
	_sc.engine.state.trap_fields[Vector2i(1, 1)] = 7001            # 炼金炸弹
	_sc.engine.state.seal_cell(Vector2i(1, 0), 3)                   # 大蒜 7017 封格
	var field_card: CardData = _repo.get_card(8028)                 # 清泉：持续型场地
	if field_card != null:
		_sc.engine.state.set_field(field_card, Vector2i(1, 2), GameEngine.SIDE_SELF)
	_sc.engine.state.air_raid_cells.append(Vector2i(2, 0))
	_sc.engine.state.air_raid_cells.append(Vector2i(2, 1))
	_sc.engine.state.laser_aim_cols.clear()
	_sc.engine.state.laser_aim_cols.append(2)
	_put(Vector2i(2, 2), 1013)
	_put(Vector2i(2, 0), 9241)                     # 激光巨炮：整列瞄准提示要靠它在场才画
	_sc.queue_redraw()
	await _snap("field")


func _group_combat() -> void:
	## 战斗特效：燃烧 / 龙息 / 电磁屏障被击中 —— 重点看「特效会不会糊住格底数值」。
	_clear_board()
	_put(Vector2i(0, 1), 1013)
	_put(Vector2i(1, 1), 1031)
	var tgt := _put(Vector2i(2, 1), 1051)
	_put(Vector2i(2, 0), 1061)
	# ⚠️ 必须用演出时钟 `_now()`（= `_clock_ms`），不是 `Time.get_ticks_msec()`：
	#    `_draw_flames()` / `_draw_breaths()` 都拿 `_now()` 算 t，两个基准差出几百万毫秒，
	#    火焰会当场被判成「早烧完了」而一个都不画。
	var t0: int = _sc._now()
	# 燃烧（张开到最大、即将淡出那一帧）
	for fc: Vector2i in [Vector2i(0, 1), Vector2i(1, 1)]:
		_sc._flames.append({"pos": _sc._cell_center(fc), "start": t0 - 900,
				"dur": 4000, "size": 120.0, "seed": fc.x * 31 + fc.y,
				"sc": _sc._grid_scroll})
	# 龙息：从 (0,1) 喷到 (2,1)，落在中间主目标身上
	_sc._breaths.append({"from": Vector2i(0, 1), "to": Vector2i(2, 1),
			"start": t0 - 420, "dur": 1400, "sc": _sc._grid_scroll})
	# 电磁屏障被击中：tgt 有屏障，被打
	if tgt != null:
		_sc.engine.state.board[Vector2i(2, 1)].first_hit_shield = true
	_sc._shield_fx = {"cell": Vector2i(2, 1), "src": Vector2i(0, 1),
			"start": t0 - 160, "dur": 900, "land": t0 + 120}
	_sc.queue_redraw()
	await _snap("combat")
	# 第二拍：通用技能演出（发动脉冲 + 指向光带 + 落点环 + 卡名），单独一张
	_sc._flames.clear()
	_sc._breaths.clear()
	_sc._shield_fx = {}
	_sc._cues.clear()
	_sc._cues.append({"cells": [Vector2i(2, 1)], "rows": [2], "label": "灼热喷吐",
			"col": Color(1.0, 0.55, 0.22), "at": _sc._now(), "src": Vector2i(0, 1)})
	_sc.queue_redraw()
	await _wait(8)
	await _snap("combat_cue")
