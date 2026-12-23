extends SceneTree
## UI 基线（R1080）—— 7 种语言 × 两档视口 × 13 个真实场景的文案/布局度量回归。
##
## 为什么要有这个套件
## 现有回归都在 headless 下跑：smoke 只抓「实例化/绘制时有没有脚本报错」，
## 抓不到「俄语/葡语太长把按钮文字撑出边框」「非中文界面残留中文」「宽视口下控件跑出屏幕」
## 这类文案与布局问题（P0-H-07）。这里有界但可自动化的一层：
##   * 语言：zh（源）+ zh_hant / en / ja / es / ru / pt 六种译文（L10n.LANGUAGES 顺序）
##   * 视口：1280x720（标准舞台）与 1920x1080（大视口；stretch=canvas_items/expand 下
##     逻辑舞台仍居中 1280x720，这档验证放大视口不会让控件越界或跑偏）
##   * 场景：主流程真实场景 + 真实开局状态（固定种子地图），全部实例化在 SubViewport 里 ——
##     ⚠️ 不能直接挂到 root：headless 下 root 的可见矩形是 1280x1280（窗口 100x100 的
##     expand 结果），布局会整体下移 280px，量出来是假的。
## 每个 (语言, 视口, 场景) 统计三个数并与 tools/ui_baseline_expect.json 比较：
##   overflow  文本控件按当前语言实际字体度量超出自身矩形（Label 非换行横向 / Button / Label 行数截断 / RichTextLabel 高度）
##   oob       文本/交互控件矩形越出视口边界（排除被裁剪容器内的元素）
##   cjk       非中文语言（en/es/ru/pt）下控件文本里出现汉字或中文标点（语言名 native 白名单除外）
## 判定：任一项**高于**基线 → 该测点失败（+1 失败）；相等=通过；更低=通过并提示可更新基线。
## 缺失基线文件 / 基线里没有的新测点 → 失败（新增场景必须显式写基线）。
##
## 用法：
##   Godot_v4.3_console.exe --headless --path . --script res://scripts/test_ui_baseline.gd
##   Godot_v4.3_console.exe --headless --path . --script res://scripts/test_ui_baseline.gd -- --write-baseline
##   （或环境变量 UIBASE_WRITE=1；重写基线前请确认新增项都是有意为之）
## 真实像素级的两分辨率截图验收另见 tools/run_ui_shots.py（不进 _verify，发版前手动跑）。

const L10n = preload("res://scripts/l10n.gd")
const BASELINE_PATH := "res://tools/ui_baseline_expect.json"
const FRAMES := 4

## 这些语言本来就用汉字/中文标点，不做 cjk 残留判定（ja 的汉字是正常内容）
const CJK_CHECK_LANGS := ["en", "es", "ru", "pt"]
## 语言选择页要列语言自己的名字（中文 / 繁體中文），它们出现在非中文界面是设计使然
const CJK_OK := ["中文", "繁體中文"]

const SCENES := [
	["title", "res://scenes/title.tscn"],
	["language_pick", "res://scenes/language_pick.tscn"],
	["mode_select", "res://scenes/mode_select.tscn"],
	["class_pick", "res://scenes/class_pick.tscn"],
	["map", "res://scenes/map.tscn"],
	["battle", "res://scenes/battle.tscn"],
	["shop", "res://scenes/shop.tscn"],
	["event_rest", "res://scenes/event.tscn"],
	["settings", "res://scenes/settings.tscn"],
	["gallery", "res://scenes/gallery.tscn"],
	["deck_edit", "res://scenes/deck_edit.tscn"],
	["relic_pick", "res://scenes/relic_pick.tscn"],
	["run_summary", "res://scenes/run_summary.tscn"],
]

const VIEWPORTS := [Vector2i(1280, 720), Vector2i(1920, 1080)]

var _ok := 0
var _bad := 0
var _write := false
var _expect: Dictionary = {}
var _langs: Array = []


func _initialize() -> void:
	GameSettings.ensure_loaded()
	# 同 smoke：绝不许写玩家真实档案 / 存档 / 战绩 / 每日次数
	ProfileData.set_test_mode()
	RunSave.set_test_mode()
	RunRecord.set_test_mode()
	DailyChallenge.set_test_mode()
	for row in L10n.LANGUAGES:
		_langs.append(str(row["code"]))
	_write = "--write-baseline" in OS.get_cmdline_user_args() \
			or OS.get_environment("UIBASE_WRITE") == "1"
	if not _write:
		var raw := FileAccess.get_file_as_string(BASELINE_PATH)
		var parsed: Variant = JSON.parse_string(raw) if raw != "" else null
		if not (parsed is Dictionary):
			print("UIBASE FAIL 缺基线文件 %s（先跑：…--script res://scripts/test_ui_baseline.gd -- --write-baseline）" % BASELINE_PATH)
			print("UI_BASELINE === 结束：0 通过 / 1 失败 ===")
			quit(1)
			return
		_expect = parsed.get("cases", {})
	_run_all()


func _run_all() -> void:
	print("UI_BASELINE === 开始（%d 语言 × %d 视口 × %d 场景）===" % [
			_langs.size(), VIEWPORTS.size(), SCENES.size()])
	var new_cases: Dictionary = {}
	if not await _self_test():
		_bad += 1
	for lang in _langs:
		_set_lang(str(lang))
		for vp in VIEWPORTS:
			for entry in SCENES:
				var scene_key := str(entry[0])
				var key := "%s|%dx%d|%s" % [str(lang), vp.x, vp.y, scene_key]
				var got: Dictionary = await _measure_case(str(lang), vp, scene_key, str(entry[1]))
				new_cases[key] = got
				var verdict := _judge(key, got)
				if verdict == "OK":
					_ok += 1
				elif verdict == "IMPROVED":
					_ok += 1
					print("· %s 改善（可更新基线）：%s" % [key, _brief(got)])
				elif verdict == "FAIL_LOAD":
					_bad += 1
					print("✗ %s 场景加载/实例化失败" % key)
				else:
					_bad += 1
					print("✗ %s %s | %s" % [key, verdict, _brief(got)])
	if _write:
		var out := {
			"version": 1,
			"note": "R1080 UI 基线（scripts/test_ui_baseline.gd 生成；字段 overflow/oob/cjk 为计数，samples 仅供人看）",
			"langs": _langs,
			"viewports": [[VIEWPORTS[0].x, VIEWPORTS[0].y], [VIEWPORTS[1].x, VIEWPORTS[1].y]],
			"scenes": _scene_keys(),
			"cases": new_cases,
		}
		var f := FileAccess.open(BASELINE_PATH, FileAccess.WRITE)
		if f == null:
			print("UIBASE FAIL 写不了基线文件 %s" % BASELINE_PATH)
			_bad += 1
		else:
			f.store_string(JSON.stringify(out, "  "))
			f.close()
			print("UI_BASELINE 基线已写入 %s（%d 条测点）" % [BASELINE_PATH, new_cases.size()])
	print("UI_BASELINE === 结束：%d 通过 / %d 失败 ===" % [_ok, _bad])
	quit(1 if _bad > 0 else 0)


func _self_test() -> bool:
	## 套件自检（R1080）：人为造一个「中文残留 + 文本溢出 + 越界」的 Label，
	## _scan 必须三类各抓 ≥1 —— 防「检测逻辑悄悄失效 → 182 条永远全绿」。
	var sv := SubViewport.new()
	sv.size = Vector2i(400, 300)
	sv.gui_disable_input = true
	root.add_child(sv)
	var box := Control.new()
	box.size = Vector2(400, 300)
	sv.add_child(box)
	# Label 会被引擎自动撑到最小尺寸（实测 size=(40,10) → (40,864)），不会溢出自身；
	# 真正会被固定尺寸截断的是 RichTextLabel（fit_content=false 时 size 保持，内容高度超出）。
	var lb := RichTextLabel.new()
	lb.bbcode_enabled = false
	lb.text = "这是一段绝对放不下的超长文本，用来验证溢出与中文残留检测是否还活着"
	lb.fit_content = false
	lb.position = Vector2(395, 290)
	lb.size = Vector2(60, 12)
	box.add_child(lb)
	await process_frame
	await process_frame
	var out := {"overflow": 0, "oob": 0, "cjk": 0, "texts": 0, "controls": 0,
			"samples": {"overflow": [], "oob": [], "cjk": []}}
	_scan(box, Vector2i(400, 300), "en", out, false)
	sv.queue_free()
	await process_frame
	var good := int(out["overflow"]) >= 1 and int(out["oob"]) >= 1 and int(out["cjk"]) >= 1
	if good:
		_ok += 1
	else:
		print("✗ 套件自检失败：人为造的溢出/越界/中文残留未被检出（%s）" % _brief(out))
	return good


func _scene_keys() -> Array:
	var out: Array = []
	for e in SCENES:
		out.append(str(e[0]))
	return out


func _set_lang(lang: String) -> void:
	# 直接赋字段（不走 set_language）：后者会 save 玩家设置文件
	GameSettings.language = lang
	GameI18n.reset_cache()


func _judge(key: String, got: Dictionary) -> String:
	if bool(got.get("load_fail", false)):
		return "FAIL_LOAD"
	if _write:
		return "OK"
	var base: Variant = _expect.get(key, null)
	if not (base is Dictionary):
		return "NEW_CASE（基线里没有，先确认后重写基线）"
	var worse := ""
	var better := false
	for k in ["overflow", "oob", "cjk"]:
		var b: int = int((base as Dictionary).get(k, 0))
		var g: int = int(got.get(k, 0))
		if g > b:
			worse += "%s %d→%d；" % [k, b, g]
		elif g < b:
			better = true
	if worse != "":
		return "WORSE " + worse
	return "IMPROVED" if better else "OK"


func _brief(got: Dictionary) -> String:
	return "overflow=%d oob=%d cjk=%d texts=%d" % [
			int(got.get("overflow", 0)), int(got.get("oob", 0)),
			int(got.get("cjk", 0)), int(got.get("texts", 0))]


func _reset_state() -> void:
	# 同 test_smoke._reset()：场景之间互不污染（待领奖励 / 覆盖层 / 暂停态）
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
	## 与 test_smoke._plan 相同的「进入该场景所需的最小真实状态」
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
				"class": PlayerClass.ROGUE,
				"difficulty": 3,
				"layer": GameLayers.LAYER_THREE,
				"damage": 9876,
				"seconds": 3725,
				"battles": 17,
				"elites": 4,
			}
		_:
			pass


func _measure_case(lang: String, vp: Vector2i, scene_key: String, scene_path: String) -> Dictionary:
	_reset_state()
	_prep_scene(scene_key)
	var out := {
		"overflow": 0, "oob": 0, "cjk": 0, "texts": 0, "controls": 0,
		"samples": {"overflow": [], "oob": [], "cjk": []},
	}
	var sv := SubViewport.new()
	sv.size = vp
	sv.disable_3d = true
	sv.gui_disable_input = true
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(sv)
	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		out["load_fail"] = true
		sv.queue_free()
		await process_frame
		return out
	var inst: Node = packed.instantiate()
	if inst == null:
		out["load_fail"] = true
		sv.queue_free()
		await process_frame
		return out
	sv.add_child(inst)
	for i in FRAMES:
		await process_frame
	_scan(inst, vp, lang, out, false)
	sv.queue_free()
	await process_frame
	return out


func _scan(node: Node, vp: Vector2i, lang: String, out: Dictionary, clipped: bool) -> void:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return
	if node is Control:
		var c := node as Control
		out["controls"] = int(out["controls"]) + 1
		var child_clipped := clipped or c.clip_contents or (c is ScrollContainer)
		_scan_control(c, vp, lang, out, clipped)
		for ch in node.get_children():
			_scan(ch, vp, lang, out, child_clipped)
		return
	for ch in node.get_children():
		_scan(ch, vp, lang, out, clipped)


func _scan_control(c: Control, vp: Vector2i, lang: String, out: Dictionary, clipped: bool) -> void:
	if not c.is_visible_in_tree():
		return
	var is_text := c is Label or c is Button or c is RichTextLabel or c is LineEdit \
			or c is LinkButton or c is TextEdit
	var tv: Variant = c.get("text")
	var text := str(tv) if tv != null else ""
	if is_text:
		out["texts"] = int(out["texts"]) + 1
	# ---- 1) CJK 残留（非中文语言）----
	if is_text and text != "" and CJK_CHECK_LANGS.has(lang) and not CJK_OK.has(text):
		if _has_cjk(text):
			out["cjk"] = int(out["cjk"]) + 1
			_add_sample(out, "cjk", "%s「%s」" % [c.name, text.substr(0, 28)])
	# ---- 2) 文本溢出 ----
	var over := ""
	if c is Label:
		var lb := c as Label
		if lb.autowrap_mode == TextServer.AUTOWRAP_OFF:
			if not lb.clip_text and lb.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING \
					and text != "" and lb.size.x > 0.5:
				var tw := _text_w(lb, text)
				if tw > lb.size.x + 1.0:
					over = "%s 横 %.0f>%.0f" % [lb.name, tw, lb.size.x]
		elif lb.size.y > 0.5 and lb.get_line_count() > maxi(1, lb.get_visible_line_count()):
			over = "%s 行 %d>%d" % [lb.name, lb.get_line_count(), lb.get_visible_line_count()]
	elif c is Button:
		var bt := c as Button
		if text != "" and not _bool_prop(c, "clip_text") and bt.size.x > 0.5:
			var tw2 := _text_w(bt, text)
			if tw2 > bt.size.x + 1.0:
				over = "%s 横 %.0f>%.0f" % [bt.name, tw2, bt.size.x]
	elif c is RichTextLabel:
		var rt := c as RichTextLabel
		if text != "" and not rt.fit_content and rt.size.y > 0.5 \
				and float(rt.get_content_height()) > rt.size.y + 2.0:
			over = "%s 高 %d>%.0f" % [rt.name, rt.get_content_height(), rt.size.y]
	if over != "":
		out["overflow"] = int(out["overflow"]) + 1
		_add_sample(out, "overflow", over)
	# ---- 3) 越界（只算文本/交互控件；被裁剪容器里的不算）----
	if not clipped and (c is BaseButton or c is Label or c is RichTextLabel or c is LineEdit
			or c is TextEdit or c is ItemList or c is TabBar):
		if c.size.x > 0.5 and c.size.y > 0.5:
			var r := c.get_global_rect()
			if r.position.x < -1.0 or r.position.y < -1.0 \
					or r.end.x > float(vp.x) + 1.0 or r.end.y > float(vp.y) + 1.0:
				out["oob"] = int(out["oob"]) + 1
				_add_sample(out, "oob", "%s %s" % [c.name, str(r)])


func _text_w(c: Control, text: String) -> float:
	var f: Font = c.get_theme_font("font")
	var fs: int = c.get_theme_font_size("font_size")
	if f == null:
		return 0.0
	var wmax := 0.0
	for line in text.split("\n"):
		wmax = maxf(wmax, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	return wmax


func _bool_prop(o: Object, prop: String) -> bool:
	var v: Variant = o.get(prop)
	return v is bool and bool(v)


func _add_sample(out: Dictionary, kind: String, s: String) -> void:
	var arr: Array = (out["samples"] as Dictionary).get(kind, [])
	if arr.size() < 3:
		arr.append(s)
		(out["samples"] as Dictionary)[kind] = arr


func _has_cjk(s: String) -> bool:
	for i in s.length():
		var cp := s.unicode_at(i)
		if (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0x3400 and cp <= 0x4DBF) \
				or (cp >= 0xF900 and cp <= 0xFAFF):
			return true
		if cp == 0x3001 or cp == 0x3002 or cp == 0x300C or cp == 0x300D or cp == 0xFF0C \
				or cp == 0xFF1A or cp == 0xFF1B or cp == 0xFF1F or cp == 0xFF01 \
				or cp == 0xFF08 or cp == 0xFF09:
			return true
	return false
