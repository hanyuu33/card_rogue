extends Control
## 起点道具三选一 —— 新 run 在起点获得一次选择初始道具的机会：
## RunState.relic_choice 里是 3 个随机不重复的初始道具，选 1 个收下。
## 即时道具需要再选卡的（源数之力 / 失忆药水）→ 转交卡组编辑场景。

const UiTheme = preload("res://scripts/ui_theme.gd")

const CARD_W := 264.0
const CARD_H := 336.0
const GAP := 56.0
const AREA_Y := 168.0
const LIFT := 12.0

var _font: Font
var _font_bold: Font
var sfx: Sfx
var _menu: UiMenu = null      # Esc 主菜单（R148）
var _hover := -1
var _picked := false

@onready var title_label: Label = $TopBar/TitleLabel


func _ready() -> void:
	UiTheme.attach_stage(self)   # R519：宽屏下内容居中，背景溢出铺满两侧
	UiTheme.stretch_topbar($TopBar)   # R519b：顶栏通屏宽，右侧按钮组贴窗口右缘
	_font = UiTheme.font()
	_font_bold = UiTheme.font_bold()
	sfx = Sfx.new()
	add_child(sfx)
	# 牌库任何时候都可以查看（无论在哪个界面）
	DeckViewer.attach(self)
	RelicViewer.attach(self, Vector2(1044, 6))
	title_label.text = GameI18n.ui("reward", "REWARD_STARTING_RELIC_TITLE", "选择你的%s起始道具（三选一）") % GameLayers.layer_name(RunState.current_layer)
	# -- --layer2：演示第二层起始道具三选一（截图验证用）
	if "--layer2" in OS.get_cmdline_user_args():
		RunState.current_layer = GameLayers.LAYER_TWO
		RunState.relic_choice = []
		title_label.text = "选择你的%s起始道具（三选一）" % GameLayers.layer_name(RunState.current_layer)
	# -- --toolbox：演示用 —— 候选里摆出「工具箱」6068（截图验证道具浮窗与图标）。
	# 出图：`relic_pick.tscn -- --screenshot --toolbox`
	if "--toolbox" in OS.get_cmdline_user_args():
		RunState.relic_choice = [6068, 6030, 6047]
	if RunState.relic_choice.is_empty():
		# 直接打开（调试/截图）：临时给一组候选（本层起始道具池的前 3 个）
		var pool: Array[int] = RelicRepo.load_json().start_ids_for_layer(RunState.current_layer)
		RunState.relic_choice = pool.slice(0, mini(3, pool.size()))
	# -- --screenshot：自动截图退出（视觉验证用）
	if "--screenshot" in OS.get_cmdline_user_args():
		var t := Timer.new()
		t.wait_time = 0.6
		t.one_shot = true
		t.timeout.connect(func():
			var img := get_viewport().get_texture().get_image()
			img.save_png(ProjectSettings.globalize_path("screenshot_relic_pick.png"))
			get_tree().quit())
		add_child(t)
		t.start()
	queue_redraw()
	# R148：Esc 主菜单
	_menu = UiMenu.attach(self, _menu_items, {
		"back": GameI18n.ui("reward", "REWARD_STARTING_RELIC_MENU_BACK", "继续选道具"),
		"sub": GameI18n.ui("reward", "REWARD_STARTING_RELIC_MENU_SUBTITLE", "选择起始道具"),
	})


func _card_rect(i: int) -> Rect2:
	var total := 3 * CARD_W + 2 * GAP
	var x0 := (size.x - total) / 2.0
	return Rect2(x0 + i * (CARD_W + GAP),
			AREA_Y - (LIFT if i == _hover and not _picked else 0.0), CARD_W, CARD_H)


func _draw() -> void:
	# 背景（根节点自绘在子节点之下，BG 色块会盖住 _draw，故在这里画）
	draw_rect(UiTheme.bleed_rect(self), UiTheme.SCREEN_BG)   # R154：墨蓝夜色锚点（清单 §2.6）；R519 铺满窗口
	if _picked:
		return
	var repo := RelicRepo.load_json()
	draw_string(_font, Vector2(0, 120), GameI18n.ui("reward", "REWARD_STARTING_RELIC_FLAVOR", "起点处的一位行商愿意送你一件随身之物……"),
			HORIZONTAL_ALIGNMENT_CENTER, size.x, UiTheme.FS_BODY, UiTheme.INK_300)
	for i in RunState.relic_choice.size():
		var rel := repo.get_relic(RunState.relic_choice[i])
		if rel == null:
			continue
		var rect := _card_rect(i)
		if i == _hover:
			draw_rect(rect.grow(10.0), Color(1, 1, 1, 0.10), true)
		# 面板：深色底 + 来源色边框（初始白/奖励黄/事件紫）
		draw_rect(rect, UiTheme.PANEL_DARK, true)   # R154：暗底锚点
		draw_rect(rect, rel.badge_color(), false, 2.5)
		# 顶部来源色带 + 类别名
		var band := Rect2(rect.position, Vector2(rect.size.x, 34))
		draw_rect(band, Color(rel.badge_color(), 0.30), true)
		draw_string(_font_bold, band.position + Vector2(0, 23), GameI18n.ui("reward", "REWARD_STARTING_RELIC_KIND", "道具 · %s") % rel.kind,
				HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, UiTheme.FS_BODY, rel.badge_color())
		# 名称
		# R577b：三选一卡片也用那件道具的图标（缺图就不画，名字 / 说明照旧）。
		var ptex := UiAssets.relic_icon(int(RunState.relic_choice[i]))
		if ptex != null:
			draw_texture_rect(ptex,
					Rect2(rect.position + Vector2((rect.size.x - 56.0) * 0.5, 40.0),
							Vector2(56.0, 56.0)), false)
		# R343：传奇道具名走亮金（面板是深底）。
		draw_string(_font_bold, rect.position + Vector2(0, 112), rel.relic_name,
				HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, UiTheme.FS_HEADING,
				rel.name_color(Color("f2ead0")))
		# 描述（R631：**严格限定在卡片内**）
		# 原来字号写死 15、行距写死 24、**没有任何高度上限**：描述一长就画到卡片框外。
		# 现在 折行 → 放不下缩字号（FS_BODY → 11）→ 缩到底才截断补「…」，绝不越框。
		var desc_w: float = rect.size.x - 40.0
		var desc_top := 150.0
		var desc_h: float = rect.size.y - desc_top - 18.0
		var fit := CardFace.fit_text_lines(_font, rel.desc_display(), desc_w, desc_h,
				UiTheme.FS_BODY, 11, 99, true)
		var dfs: int = int(fit["fs"])
		var dlh: float = float(fit["line_h"]) + 2.0
		var dlines: Array = fit["lines"]
		var shown: int = mini(dlines.size(), maxi(0, int(floor(desc_h / dlh))))
		var y := desc_top
		for li in shown:
			var ln: String = str(dlines[li])
			if li == shown - 1 and dlines.size() > shown:
				ln = CardFace.ellipsize(_font, ln + "…", desc_w, dfs)
			# width 传 -1：`draw_string` 的 width 会把超出部分裁掉（贴边的字凭空消失）。
			draw_string(_font, rect.position + Vector2(20, y + dfs * 0.92), ln,
					HORIZONTAL_ALIGNMENT_LEFT, -1, dfs, Color("cfcabb"))
			y += dlh


func _wrap_text(text: String, max_w: float, px: int) -> Array[String]:
	## 折行唯一口 = `TextWrap.wrap_plain`（R292）。
	## R244 的安全边距保留并显式传下去：`draw_string(..., width)` 会按 width 裁剪，
	## 而 `get_string_size` 的度量比实际绘制略窄 → 贴边那颗字会被整颗吃掉
	## （老道具「类固醇」的「（」就这么丢了很多轮）。实测安全宽度 ≈ 14px。
	return TextWrap.wrap_plain(_font, text, max_w, px, 14.0)


func _menu_items() -> Array:
	## 本界面的 Esc 菜单项（R148）。⚠️ 每次打开菜单都会重新调用（见 UiMenu.attach 注释），
	## 所以音效这类随状态变的文案永远是最新的。
	return [
		{"text": func(): return GameI18n.ui("reward", "REWARD_SOUND_ON", "音效：开") if sfx.enabled else GameI18n.ui("reward", "REWARD_SOUND_OFF", "音效：关"),
			"fn": _toggle_sound, "keep_open": true},
		{"text": GameI18n.ui("reward", "REWARD_RETURN_TITLE", "返回标题"), "fn": _on_back_to_title},
	]


func _toggle_sound() -> void:
	sfx.enabled = not sfx.enabled
	if sfx.enabled:
		sfx.play("click")


func _on_back_to_title() -> void:
	## R167：回标题 = **保留本局**（只复位内存状态，续档留着）。
	if RunState.run_active:
		RunState.end_run(false)
	SceneFx.goto("res://scenes/title.tscn")


func _unhandled_input(event: InputEvent) -> void:
	# R148：Esc = 主菜单（菜单开着时它自己关掉自己）
	if _menu != null and _menu.handle_esc(event):
		return


func _gui_input(event: InputEvent) -> void:
	if _picked:
		return
	if event is InputEventMouseMotion:
		var idx := _index_at(event.position)
		if idx != _hover:
			_hover = idx
			queue_redraw()   # R186：悬停变化才重绘（原来靠 _process 每帧重绘）
	elif event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		var pick := _index_at(event.position)
		if pick >= 0:
			_choose(RunState.relic_choice[pick])


func _index_at(pos: Vector2) -> int:
	for i in RunState.relic_choice.size():
		if _card_rect(i).grow(6.0).has_point(pos):
			return i
	return -1


func _choose(id: int) -> void:
	_picked = true
	sfx.play("click")
	RunState.choose_start_relic(id)
	if RunState.pending_relic > 0:
		# 即时道具需要再选一张卡（源数之力 / 失忆药水）
		SceneFx.goto("res://scenes/deck_edit.tscn")
	else:
		SceneFx.goto("res://scenes/map.tscn")
