extends SceneTree
## R994 繁中语言页实机截图（**不能 --headless**，要真窗口）。
## 用途：确认「繁體中文」排在「中文」正下方、列表第 7 行出现滚动提示、界面文字随语言切换。
## 用法：
##   godot --path . --script res://tools/_shot_r994_lang.gd -- --page=settings --tab=language --lang=zh_hant
##   godot --path . --script res://tools/_shot_r994_lang.gd -- --page=pick --lang=zh_hant
## 输出：_review/r994_<page>_<lang>.png

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	ProfileData.set_test_mode()
	RunSave.set_test_mode()
	var page := "settings"
	var lang := "zh"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--page="):
			page = a.substr(7).strip_edges()
		elif a.begins_with("--lang="):
			lang = a.substr(7).strip_edges()
	GameSettings.ensure_loaded()
	GameSettings.language = lang
	root.size = Vector2i(1600, 900)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	var scene := "res://scenes/%s.tscn" % ("settings" if page == "settings" else "language_pick")
	change_scene_to_file(scene)
	await process_frame
	await create_timer(1.2).timeout
	if current_scene != null:
		current_scene.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	var out := "res://_review/r994_%s_%s.png" % [page, lang]
	var img := root.get_texture().get_image()
	if img == null:
		printerr("NO IMAGE")
		quit(1)
		return
	img.save_png(ProjectSettings.globalize_path(out))
	print("R994 SHOT OK ", page, " ", lang, " ", img.get_size())
	quit()
