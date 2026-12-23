extends SceneTree
## 实机截图验收（R1080）—— 真实窗口渲染下的两分辨率 / 多语言截图 + 基线像素差异。
## 不进 _verify（需要真实窗口，且耗时数十秒）；发版前或 UI 改动后由 tools/run_ui_shots.py 调起。
##
## 用法（一般通过 python tools/run_ui_shots.py，参数同义）：
##   godot --path . --script res://tools/ui_shots.gd -- --out <dir>
##         [--langs zh,en,...] [--res 1280x720,1920x1080] [--scenes title,battle,...] [--frames 12]
##   godot --headless --path . --script res://tools/ui_shots.gd -- --compare <base_dir> <new_dir> [--threshold 0.01]
## 说明：
##   * 采集必须真实窗口（headless 的 get_image() 拿不到渲染结果）；--compare 可以 headless（CPU 解码 PNG）。
##   * 状态准备与 scripts/test_ui_baseline.gd 同源：固定种子地图 + 各场景真实进入状态。
##   * 截图落盘：<out>/<lang>/<WxH>/<scene>.png，窗口多大图就多大（1920x1080 档测的是 1.5 倍缩放渲染）。
##   * 比较为抽样逐像素（步长 4，RGB 任一通道差 > 24 记差异像素），输出超阈值的图与比例；
##     阈值默认 0.01（1% 采样像素）—— 动画/粒子会让比率有小幅抖动，基线应在本机稳定环境采集。

const BASELINE_SCENES := ["title", "class_pick", "map", "battle", "shop", "event_rest", "gallery", "settings"]
const LANGS := ["zh", "zh_hant", "en", "ja", "es", "ru", "pt"]
const RES := ["1280x720", "1920x1080"]
const STEP := 4
const CH_DIFF := 24

var _langs: Array = []
var _res: Array = []
var _scenes: Array = []
var _frames := 12


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var kv := _parse_args(args)
	if kv.has("compare"):
		# --compare <base> <new>
		var pos := _positionals(args, "--compare")
		if pos.size() < 2:
			print("UI_SHOTS FAIL：--compare 需要 <base_dir> <new_dir>")
			quit(2)
			return
		var thr := float(str(kv.get("threshold", "0.01")))
		var bad := _compare_dirs(str(pos[0]), str(pos[1]), thr)
		quit(1 if bad > 0 else 0)
		return
	if DisplayServer.get_name() == "headless":
		print("UI_SHOTS FAIL：采集需要真实窗口（不要加 --headless）")
		quit(2)
		return
	GameSettings.ensure_loaded()
	ProfileData.set_test_mode()
	RunSave.set_test_mode()
	RunRecord.set_test_mode()
	DailyChallenge.set_test_mode()
	var out_dir := str(kv.get("out", "user://ui_shots"))
	_langs = str(kv.get("langs", ",".join(LANGS))).split(",", false)
	_res = str(kv.get("res", ",".join(RES))).split(",", false)
	_scenes = str(kv.get("scenes", ",".join(BASELINE_SCENES))).split(",", false)
	_frames = int(str(kv.get("frames", "12")))
	_capture(out_dir)


func _parse_args(args: PackedStringArray) -> Dictionary:
	var kv := {}
	var i := 0
	while i < args.size():
		var a := str(args[i])
		if a.begins_with("--"):
			var k := a.substr(2)
			if k == "list":
				kv[k] = "1"
			elif k == "compare":
				kv[k] = "1"
				i += 2   # 跳过 <base> <new>（它们由 _positionals 读取）
				continue
			elif i + 1 < args.size():
				kv[k] = str(args[i + 1])
				i += 2
				continue
		i += 1
	return kv


func _positionals(args: PackedStringArray, after: String) -> Array:
	var out: Array = []
	var idx := -1
	for i in args.size():
		if str(args[i]) == after:
			idx = i
			break
	if idx >= 0:
		for j in range(idx + 1, args.size()):
			if not str(args[j]).begins_with("--"):
				out.append(str(args[j]))
	return out


func _capture(out_dir: String) -> void:
	print("UI_SHOTS === 开始：%d 语言 × %d 分辨率 × %d 场景 → %s ===" % [
			_langs.size(), _res.size(), _scenes.size(), out_dir])
	DirAccess.make_dir_recursive_absolute(out_dir)
	var n := 0
	for lang in _langs:
		GameSettings.language = str(lang)
		GameI18n.reset_cache()
		for rstr in _res:
			var parts := str(rstr).split("x")
			var wh := Vector2i(int(parts[0]), int(parts[1]))
			DisplayServer.window_set_size(wh)
			await process_frame
			await process_frame
			var dir := "%s/%s/%dx%d" % [out_dir, str(lang), wh.x, wh.y]
			DirAccess.make_dir_recursive_absolute(dir)
			for sc in _scenes:
				var path := "%s/%s.png" % [dir, str(sc)]
				var got := await _shoot_one(str(sc), wh, path)
				if got:
					n += 1
	print("UI_SHOTS === 采集完成：%d 张 → %s ===" % [n, out_dir])


func _shoot_one(scene_key: String, wh: Vector2i, path: String) -> bool:
	_reset_state()
	_prep_scene(scene_key)
	var scene_path := _scene_path(scene_key)
	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		print("UI_SHOTS FAIL 加载失败：%s" % scene_path)
		return false
	var inst: Node = packed.instantiate()
	root.add_child(inst)
	for i in _frames:
		await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		print("UI_SHOTS FAIL 空图：%s" % path)
		root.remove_child(inst)
		inst.queue_free()
		return false
	if img.get_width() != wh.x or img.get_height() != wh.y:
		print("UI_SHOTS WARN 尺寸不符 %s：图 %dx%d，期望 %dx%d" % [
				path, img.get_width(), img.get_height(), wh.x, wh.y])
	var err := img.save_png(path)
	print("UI_SHOTS %s %s (%dx%d)" % ["OK" if err == OK else "FAIL", path, img.get_width(), img.get_height()])
	root.remove_child(inst)
	inst.queue_free()
	_reset_state()
	await process_frame
	return err == OK


func _scene_path(scene_key: String) -> String:
	match scene_key:
		"title": return "res://scenes/title.tscn"
		"language_pick": return "res://scenes/language_pick.tscn"
		"mode_select": return "res://scenes/mode_select.tscn"
		"class_pick": return "res://scenes/class_pick.tscn"
		"map": return "res://scenes/map.tscn"
		"battle": return "res://scenes/battle.tscn"
		"shop": return "res://scenes/shop.tscn"
		"event_rest": return "res://scenes/event.tscn"
		"settings": return "res://scenes/settings.tscn"
		"gallery": return "res://scenes/gallery.tscn"
		"deck_edit": return "res://scenes/deck_edit.tscn"
		"relic_pick": return "res://scenes/relic_pick.tscn"
		"run_summary": return "res://scenes/run_summary.tscn"
		_: return "res://scenes/%s.tscn" % scene_key


func _reset_state() -> void:
	RunState.end_run()
	RunState.reset()
	RunState.pending_rewards = []
	UiGate.reset()
	paused = false


func _map() -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260928
	return RogueMap.generate(rng)


func _prep_scene(scene_key: String) -> void:
	match scene_key:
		"map":
			RunState.start_run(_map())
			RunState.relic_choice = []
		"battle":
			RunState.start_run(_map())
			RunState.pending_node = {"type": "battle"}
			RunState.pending_level = RunState.next_level({"type": "battle"})
		"shop":
			RunState.run_active = true
			RunState.start_run(_map())
			RunState.gold = 500
			RunState.pending_node = {"type": "shop"}
		"event_rest":
			RunState.start_run(_map())
			RunState.pending_node = {"type": "rest"}
		"deck_edit":
			RunState.start_run(_map())
			RunState.relics = [6004]
			RunState.pending_relic = 6004
		"relic_pick":
			RunState.start_run(_map())
			RunState.relic_choice = [6001, 6002, 6004]
		"run_summary":
			RunState.run_active = true
			RunState.run_finished = true
			RunState.player_class = PlayerClass.ROGUE
			RunState.difficulty = 3
			RunState.run_summary = {
				"class": PlayerClass.ROGUE, "difficulty": 3, "layer": GameLayers.LAYER_THREE,
				"damage": 9876, "seconds": 3725, "battles": 17, "elites": 4,
			}
		_:
			pass


func _files_in(dir: String) -> Array:
	var out: Array = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	da.list_dir_begin()
	var f := da.get_next()
	while f != "":
		if not da.current_is_dir() and f.ends_with(".png"):
			out.append(f)
		f = da.get_next()
	da.list_dir_end()
	out.sort()
	return out


func _subdirs(dir: String) -> Array:
	var out: Array = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	da.list_dir_begin()
	var f := da.get_next()
	while f != "":
		if da.current_is_dir() and not f.begins_with("."):
			out.append(f)
		f = da.get_next()
	da.list_dir_end()
	out.sort()
	return out


func _compare_dirs(base_dir: String, new_dir: String, thr: float) -> int:
	## 返回超阈值数量（0 = 通过）。
	var total := 0
	var bad := 0
	var missing := 0
	var worst := 0.0
	for lang in _subdirs(base_dir):
		for rdir in _subdirs("%s/%s" % [base_dir, lang]):
			for f in _files_in("%s/%s/%s" % [base_dir, lang, rdir]):
				var pa := "%s/%s/%s/%s" % [base_dir, lang, rdir, f]
				var pb := "%s/%s/%s/%s" % [new_dir, lang, rdir, f]
				if not FileAccess.file_exists(pb):
					missing += 1
					print("UI_SHOTS MISSING %s/%s/%s" % [lang, rdir, f])
					continue
				total += 1
				var ratio := _diff_ratio(pa, pb)
				if ratio < 0.0:
					missing += 1
					print("UI_SHOTS SIZE-MISMATCH %s/%s/%s" % [lang, rdir, f])
					continue
				worst = maxf(worst, ratio)
				if ratio > thr:
					bad += 1
					print("UI_SHOTS DIFF %.4f > %.4f  %s/%s/%s" % [ratio, thr, lang, rdir, f])
	print("UI_SHOTS === 比较：%d 张 / 超阈值 %d / 缺失或尺寸不符 %d / 最大 %.4f（阈值 %.4f）===" % [
			total, bad, missing, worst, thr])
	return bad + missing


func _diff_ratio(pa: String, pb: String) -> float:
	var ia := Image.load_from_file(pa)
	var ib := Image.load_from_file(pb)
	if ia == null or ib == null or ia.is_empty() or ib.is_empty():
		return -1.0
	if ia.get_width() != ib.get_width() or ia.get_height() != ib.get_height():
		return -1.0
	var da := ia.get_data()
	var db := ib.get_data()
	var w := ia.get_width()
	var h := ia.get_height()
	var stride := w * 4
	var diff := 0
	var total := 0
	var y := 0
	while y < h:
		var x := 0
		while x < w:
			var i := y * stride + x * 4
			total += 1
			if absi(int(da[i]) - int(db[i])) > CH_DIFF \
					or absi(int(da[i + 1]) - int(db[i + 1])) > CH_DIFF \
					or absi(int(da[i + 2]) - int(db[i + 2])) > CH_DIFF:
				diff += 1
			x += STEP
		y += STEP
	return float(diff) / maxf(1.0, float(total))
