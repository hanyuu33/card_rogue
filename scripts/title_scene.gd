extends Control
## 标题界面（肉鸽版）—— 开始冒险 / 继续 / 百科 / 对战记录 / 设置 / 鸣谢 / 退出。
## R58：移除了「卡牌奖励（演示）」「事件：休息（演示）」两个入口（开发调试用，正式流程已覆盖）。
## R590（用户口径「主界面太挤了」）：「卡牌图鉴」「查看故事」都收进 `codex.tscn`（百科），
##      主界面只留一个「百科」入口；有已达成、还没点开看过的故事时，按钮上亮提示点。

const UiTheme = preload("res://scripts/ui_theme.gd")
const UiBadge = preload("res://scripts/ui_badge.gd")
const L10n = preload("res://scripts/l10n.gd")

var _bg_tex: Texture2D
var _font: Font
var _font_bold: Font
var sfx: Sfx
var _t := 0.0
var _petals: Array = []         # {x, y, spd, ph, sc, rot, kind}  R154 飘落花瓣 / 光尘（换掉漂浮白方块）
var _cont_btn: Button = null    # 「继续游戏」按钮（R359：读档失败时要能立刻藏掉 + 提示）
## R958：续局按钮的轮询间隔。`RunSave.has_save()` 每次都要开文件（受保护档还会读全文），
## 以前挂在 `_process` 里就是每秒 60 次。标题页停留期间的可见性变化，半秒足够。
const CONT_POLL_SEC := 0.5
var _cont_t := 0.0
var _toast := ""                # 底部一次性提示（读档失败）
var _toast_t := 0.0
var _title_fs := GameBrand.TITLE_FONT_SIZE   # R578：大标题实际字号（名字长时自动缩）
var _has_art := false            # R604：主视觉已含标题字（true 时隐藏文字标题与金线）

## R1069 标题画面角色立绘（透明底水彩立绘，按解锁情况叠在主视觉上）：
##   · 人选 / 顺序唯一口 = UnlockSystem.title_cast_unlocked()
##     （森林精魄 → 暗影刺客 → 机械之心 → 吟游诗人，只取已解锁者）；
##   · 整组以 CHAR_CENTER_FX 为水平中心、按 CHAR_GAP_FRAC 等距横排（1 人时单独居中于该点）；
##   · 高度 = 主视觉高度 × CHAR_H_FRAC，脚底落在 CHAR_BOTTOM_FRAC；全部用 bleed 比例，
##     窗口不是 16:9 时也跟着背景一起缩放，不会和背景脱节。
const CHAR_H_FRAC := 0.46
const CHAR_GAP_FRAC := 0.102
const CHAR_CENTER_FX := 0.565
const CHAR_BOTTOM_FRAC := 0.985



func _ready() -> void:
	UiTheme.attach_stage(self)   # R519：宽屏下内容居中，背景溢出铺满两侧
	# R578：游戏名统一走 GameBrand（改名只改 scripts/game_brand.gd）。
	# 窗口标题显式覆盖：开发用的引擎是 debug 构建，默认会在标题后加「(DEBUG)」，
	# 打包成独立版后同样如此。headless 下跳过。
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title(GameBrand.window_title())
	# R604：主界面主视觉（16:9，标题字已烘焙在图里）优先；缺图回退 R154 的晨光小镇 +
	# 文字标题，再退战斗背景 → 纯色（_draw 里的 BOARD_BG）。三级兜底，缺任何一张都不黑屏。
	# R660：非中文不用这张烘焙了中文标题的主视觉 —— 否则英文/日文界面顶着一行中文大字，
	# 语言切换看起来像没生效。
	# R854：非中文改走**英文版主视觉**（QUACKILL 已烘焙，与中文版同一套奶油立体字）。
	# 仍然是**一行**主标题 —— R607「全游戏不设副标题」不变，图里没有第二行小字。
	# R1073：主视觉按构建选 —— 试玩版（森林精魄＋暗影刺客）用夜景版，其余仍日间版；
	# 选择与缺图回退统一在 `UiAssets.title_art_for()`。
	var lang := L10n.current()
	_bg_tex = UiAssets.title_art_for(lang, GameBuild.is_demo())
	_has_art = _bg_tex != null
	if _bg_tex == null:
		_bg_tex = UiAssets.title_bg()
	if _bg_tex == null:
		_bg_tex = DataPaths.load_texture("res://assets/battle_bg.png")
	_font = UiTheme.font()
	_font_bold = UiTheme.font_bold()
	_apply_brand()
	sfx = Sfx.new()
	add_child(sfx)
	# R176：标题页 BGM（Holy_Place）；选人 / 地图 / 战斗各自在进入时换曲。
	Bgm.play("title")
	# R767：玩家在标题页停留的时间足够长，顺手把「开始游戏 → 模式选择 → 选人页」这条链
	# 送去后台读。安卓上这几步原来是同步加载，点下去要黑屏卡一阵。
	SceneWarm.warm_all([
		"res://scenes/mode_select.tscn",
		"res://scenes/class_pick.tscn",
	])
	# R576：Steam 成就初始化（未装 GodotSteam 时静默跳过，见 steam_achievements.gd）。
	SteamAchievements.init()
	$Buttons/Row1/StartBtn.text = L10n.t("title.start")
	$Buttons/Row1/CodexBtn.text = L10n.t("title.codex")
	$Buttons/Row2/QuitBtn.text = L10n.t("title.quit")
	$Buttons/Row1/StartBtn.pressed.connect(_on_start)
	$Buttons/Row1/CodexBtn.pressed.connect(_on_codex)
	$Buttons/Row2/QuitBtn.pressed.connect(_on_quit)
	# R215：「录像回放」整块删掉（回放机制不再维护），换成只记结果的「对战记录」；
	# 同时补上原来缺失的「设置」入口。两者都插在「退出」之前。
	var rec_btn := Button.new()
	rec_btn.text = L10n.t("title.records")
	rec_btn.tooltip_text = L10n.t("title.tip_records")
	$Buttons/Row1.add_child(rec_btn)
	rec_btn.pressed.connect(_on_records)
	var set_btn := Button.new()
	set_btn.text = L10n.t("title.settings")
	set_btn.tooltip_text = L10n.t("title.tip_settings")
	$Buttons/Row2.add_child(set_btn)
	set_btn.pressed.connect(_on_settings)
	# R576：鸣谢页（纯黑底滚动字）—— 引擎 / 音乐署名 / 特别鸣谢。
	var credit_btn := Button.new()
	credit_btn.text = L10n.t("title.credits")
	credit_btn.tooltip_text = L10n.t("title.tip_credits")
	$Buttons/Row2.add_child(credit_btn)
	credit_btn.pressed.connect(_on_credits)
	# R590：这里原来还挂着「查看故事」按钮 —— 已收进百科（codex.tscn），
	# 主界面不再单独占一行（8 个竖排按钮挤到上下贴边）。
	# 续档入口（"继续游戏"）：有本地存档才显示，放在「开始」之后。
	var cont_btn := Button.new()
	cont_btn.text = L10n.t("title.continue")
	$Buttons/Row1.add_child(cont_btn)
	cont_btn.pressed.connect(_on_continue)
	# R486b：先探一次盘 —— 「来自更新版本的档」会让按钮消失，玩家没点过任何东西，
	# 不给说明就成了「进度凭空不见」。探测只读不写（见 `RunSave.probe_newer_save`）。
	RunSave.probe_newer_save()
	cont_btn.visible = RunSave.has_save()
	_cont_btn = cont_btn
	# 顺序固定 —— 上排：开始 / 继续 / 百科 / 记录；下排：设置 / 鸣谢 / 退出。
	# 「继续游戏」有存档才可见，所以上排是 4 个（无存档时 3 个），下排恒 3 个。
	$Buttons/Row1.move_child(cont_btn, 1)
	$Buttons/Row2.move_child($Buttons/Row2/QuitBtn, 2)
	for b: Button in [$Buttons/Row1/StartBtn, $Buttons/Row1/CodexBtn,
			$Buttons/Row2/QuitBtn, cont_btn, rec_btn, set_btn, credit_btn]:
		b.pressed.connect(func(): sfx.play("click"))
		# R1061：标题页按钮改用专用水彩按钮底（250×52，与 title_btn_*.png 原生像素 1:1）。
		b.custom_minimum_size = Vector2(250, 52)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	# R113 按钮主次：**一屏只有一个主按钮**（开始对战）。规格全部来自 UiTheme，
	# R1061：标题页走 `apply_title_button`（水彩贴图底）；其它界面仍用 `apply_button`。
	UiTheme.apply_title_button($Buttons/Row1/StartBtn, true)
	UiTheme.apply_title_button($Buttons/Row1/CodexBtn, false)
	UiTheme.apply_title_button(cont_btn, false)
	UiTheme.apply_title_button($Buttons/Row2/QuitBtn, false)
	UiTheme.apply_title_button(rec_btn, false)
	UiTheme.apply_title_button(set_btn, false)
	UiTheme.apply_title_button(credit_btn, false)
	# R166：难度档位不再在标题页选 —— 挪到角色选择界面（class_pick_scene）。
	# R215：设置（音效 / 音乐 / 全屏）按上次保存的值套上；上次启动留下的「没打完的一局」
	# 在这里补记成「中断」（关窗口 / 崩溃都算）。
	# R635：⚠️ 这里**不能**强制落值 —— 窗口已经是全屏时（F11 / `--fullscreen` /
	# 系统层面进的全屏，设置里没有）要跟着现状走，否则每次回主界面都被打回窗口。
	GameSettings.ensure_loaded()
	GameSettings.apply_display()
	RunRecord.recover()
	# R590：百科入口的「有新东西」提示 —— 已达成、但还没点开看过的故事有几段。
	# 判定唯一口 = StoryRepo.ready_count()（内部就是 episode_state() == READY），
	# 界面不另写一份；check_achievements 幂等，先把「刚达成、还没记账」的补上，
	# 免得玩家刚通关回主界面却看不到提示。
	var sr := StoryRepo.load_json()
	ProfileData.check_achievements(sr)
	UiBadge.attach($Buttons/Row1/CodexBtn, sr.ready_count())
	# R154：飘落花瓣 + 光尘（替换「漂浮白方块」—— 浅色卡背贴在浅底上只剩一个灰色占位块，
	# UI 检视报告点名它像没删干净的占位符）。花瓣缓慢下落、横向轻摆；光尘微微闪烁。
	for i in 14:
		_petals.append({
			"x": randf() * 1280.0,
			"y": randf() * 720.0,
			"spd": randf_range(14.0, 34.0),
			"ph": randf() * TAU,
			"sc": randf_range(0.7, 1.5),
			"rot": randf() * TAU,
			"kind": (1 if i % 4 == 0 else 0),   # 1/4 光尘，其余花瓣
		})
	# R757：发布版首次进标题页 —— 问一次「能不能发匿名对局数据」，顺带把上次攒下的
	# 存量发出去。测试版两者都是空操作（`GameBuild.is_release()` 那一道闸）。
	# ⚠️ 出图时**不弹**：`--screenshot` 那张图是核对标题页版式的，被对话框挡住就白拍。
	if not ("--screenshot" in OS.get_cmdline_user_args()):
		TelemetryConsent.maybe_ask()
	TelemetryUploader.maybe_start()
	# 命令行 -- --screenshot：打开后自动截图退出（视觉验证用）
	if "--screenshot" in OS.get_cmdline_user_args():
		var t := Timer.new()
		t.wait_time = 0.6
		t.one_shot = true
		t.timeout.connect(func():
			var img := get_viewport().get_texture().get_image()
			img.save_png(ProjectSettings.globalize_path("res://screenshot_title.png"))
			get_tree().quit())
		add_child(t)
		t.start()


func _notification(what: int) -> void:
	## R958：窗口重新拿到焦点（切回游戏 / 从别的程序回来）立刻自查一次。
	## 只靠半秒轮询的话，「另一台机器同步了档 / 另一个实例刚退出」要等半拍按钮才亮，
	## 玩家会以为进度没了。
	if what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		_cont_t = 0.0
		_refresh_continue()


func _refresh_continue() -> void:
	## R359：「继续游戏」只在**真的有可用档**时出现。
	## 存档可能被别处清掉（坏档自愈 / 开新局），别让一个旧状态挂在屏幕上。
	if _cont_btn != null:
		var has := RunSave.has_save()
		if _cont_btn.visible != has:
			_cont_btn.visible = has


func _process(delta: float) -> void:
	_t += delta
	# R958：续局按钮改成**低频轮询**，不再每帧开档。
	# 首帧由 `_ready()` 里那次 `has_save()` 兜住，所以按钮不会先闪一下再出现。
	_cont_t += delta
	if _cont_t >= CONT_POLL_SEC:
		_cont_t = 0.0
		_refresh_continue()
	if _toast_t > 0.0:
		_toast_t = maxf(0.0, _toast_t - delta)
		if _toast_t <= 0.0:
			_toast = ""
	for f: Dictionary in _petals:
		f.y += float(f.spd) * delta
		if float(f.y) > 770.0:
			f.y = -30.0
			f.x = randf() * 1280.0
	queue_redraw()


func _draw() -> void:
	# R519：背景与罩层都铺**整个窗口**（bleed），宽屏下舞台两侧才不是空底
	var bleed := UiTheme.bleed_rect(self)
	if _bg_tex != null:
		draw_texture_rect(_bg_tex, bleed, false)
		# 半透明白色罩层，让按钮和标题更清晰
		draw_rect(bleed, UiTheme.OVERLAY_TITLE)
	else:
		draw_rect(bleed, UiTheme.BOARD_BG)
	# R1069：角色立绘叠在主视觉白罩**之后**（保持水彩饱满，不被罩层洗淡）、花瓣之前。
	_draw_title_cast(bleed)
	# R154：飘落花瓣（两瓣错开的扁椭圆）+ 光尘（四点小星、明灭）。低透明度，可全屏飘。
	for f: Dictionary in _petals:
		var pos := Vector2(float(f.x) + sin(_t * 0.8 + float(f.ph)) * 16.0, float(f.y))
		var sc := float(f.sc)
		var rot := float(f.rot) + sin(_t * 0.9 + float(f.ph)) * 0.35
		if int(f.kind) == 1:
			# 光尘：四点小星，alpha 呼吸
			var a := 0.28 + 0.22 * sin(_t * 2.2 + float(f.ph))
			var col := Color(1.0, 0.95, 0.75, a)
			var r := 3.2 * sc
			draw_colored_polygon(PackedVector2Array([
				pos + Vector2(0, -r * 1.6), pos + Vector2(r * 0.55, 0),
				pos + Vector2(0, r * 1.6), pos + Vector2(-r * 0.55, 0)]), col)
		else:
			var col: Color = PETAL_COLORS[int(f.ph * 7.0) % PETAL_COLORS.size()]
			draw_set_transform(pos, rot, Vector2(sc, sc * 0.58))
			draw_circle(Vector2.ZERO, 7.0, col)
			draw_set_transform(pos + Vector2(cos(rot), sin(rot)) * 4.5 * sc, rot + 0.9,
					Vector2(sc * 0.7, sc * 0.42))
			draw_circle(Vector2.ZERO, 6.0, Color(col, col.a * 0.85))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# R154：标题两侧的金线卷草（程序画）—— 描金标题在 title.tscn 用 font_outline 做。
	if not _has_art:
		_draw_title_ornaments()
	# 底部信息
	# R763：版本串只走 GameBrand.footer_text()，不再在这里拼「开发版」后缀。
	# 否则 GameBrand.FOOTER 改了、标题页仍显示旧标签，B1 的名实一致就是假完成。
	var ver := GameBrand.footer_text()
	draw_string(_font, Vector2(size.x - 250, size.y - 16), ver,
			HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_CAPTION, UiTheme.INK_500)
	draw_string(_font, Vector2(14, size.y - 16), L10n.t("title.footer_godot"),
			HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_CAPTION, UiTheme.INK_500)
	# R486b：**常驻**说明（不是 6 秒 toast）。这类档文件还在、只是本版本读不懂，
	# 玩家需要知道「进度没丢、升级游戏能接着打」；只把按钮藏掉 = 进度凭空蒸发。
	# ⚠️ 必须带自己的底板：第一版直接写在 size.y-76，正好糊在「退出」按钮上（出图当场看见）。
	# 底板落在按钮列下沿与底部版本号之间的空白带，左右两个角标（左下 / 右下）都不碰。
	if RunSave.protects_save():
		var raw_note := RunSave.last_error
		if raw_note == "":
			raw_note = "存档来自更新的版本，本版本不能使用"
		raw_note += "（文件已保留，升级后可继续）"
		var note := GameI18n.ui("shell", "TITLE_NEWER_SAVE_NOTICE", raw_note)
		var fs := UiTheme.FS_LABEL
		var nw := _font.get_string_size(note, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var panel := Rect2(Vector2((size.x - nw) * 0.5 - 18.0, size.y - 58.0),
				Vector2(nw + 36.0, 30.0))
		draw_rect(panel, Color(1.0, 1.0, 1.0, 0.84))
		draw_rect(panel, Color(0.69, 0.23, 0.23, 0.5), false, 1.0)
		draw_string(_font, panel.position + Vector2(18.0, 21.0), note,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("b03a3a"))
	# R359：读档失败的提示（只在失败后 6 秒内出现）—— 浅底面板上 outline = -1
	# R486b：这条和上面的常驻说明抢同一块地方，而「来自更新版本」时按钮是藏起来的、
	# 根本点不出 toast —— 两者同时为真的情况下让常驻说明优先。
	if _toast != "" and _toast_t > 0.0 and not RunSave.protects_save():
		var tw := _font.get_string_size(_toast, HORIZONTAL_ALIGNMENT_LEFT, -1,
				UiTheme.FS_LABEL).x
		draw_string(_font, Vector2((size.x - tw) * 0.5, size.y - 52), _toast,
				HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_LABEL, Color("b03a3a"))


func _draw_title_cast(bleed: Rect2) -> void:
	## R1069 按解锁情况把角色立绘摆进主视觉：顺序 / 人选走
	## `UnlockSystem.title_cast_unlocked()`（森林精魄 → 暗影刺客 → 机械之心 → 吟游诗人）。
	## 缺图（素材没导入 / 被删）时跳过该角色，不报错也不留空位。
	var cast: Array[String] = UnlockSystem.title_cast_unlocked()
	if cast.is_empty():
		return
	var n := cast.size()
	for i in n:
		var tex: Texture2D = UiAssets.title_char(cast[i])
		if tex == null or tex.get_height() <= 0:
			continue
		var h: float = bleed.size.y * CHAR_H_FRAC
		var w: float = h * float(tex.get_width()) / float(tex.get_height())
		var cx: float = bleed.position.x + bleed.size.x * (CHAR_CENTER_FX \
				+ (float(i) - float(n - 1) * 0.5) * CHAR_GAP_FRAC)
		var by: float = bleed.position.y + bleed.size.y * CHAR_BOTTOM_FRAC
		draw_texture_rect(tex, Rect2(cx - w * 0.5, by - h, w, h), false)


const PETAL_COLORS: Array[Color] = [
	Color(1.00, 0.83, 0.86, 0.52),   # 樱粉
	Color(1.00, 0.93, 0.80, 0.48),   # 奶油
	Color(0.98, 0.87, 0.68, 0.44),   # 淡金
]


func _apply_brand() -> void:
	## R578：标题 / 副标题文字从 GameBrand 注入，并按宽度**自动缩字号** ——
	## 换成长名字或英文名时不会溢出屏幕；金线卷草的排布跟着实际字号走。
	## ⚠️ 只改 GameBrand 就够，别在这里另写一份文案。
	## R579：副标题整段移除（店长口径）—— 标题下直接就是按钮列，别再补回去。
	## R660：非中文用英文品牌名（标题主视觉是无字背景），字号逻辑完全复用。
	var tl := get_node_or_null("TitleLabel") as Label
	if _has_art:
		# R604：主视觉里已经排好标题字，Label 只作缺图兜底 —— 别两套字叠在一起
		if tl != null:
			tl.visible = false
		return
	var t := GameBrand.title_text_localized()
	var fs := GameBrand.TITLE_FONT_SIZE
	if tl != null and _font != null:
		# 左右各留 138（30 间距 + 96 金线 + 12 边距），缩到放得下为止；
		# 最低 28 —— 再小就不像标题了，宁可让金线整段不画。
		var avail := UiTheme.STAGE_W - 276.0
		while fs > 28 and _font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > avail:
			fs -= 2
		tl.text = t
		tl.add_theme_font_override("font", _font_bold)
		tl.add_theme_font_size_override("font_size", fs)
	_title_fs = fs


func _draw_title_ornaments() -> void:
	## 标题两侧的金线卷草：金线 + 外端小菱 + 内端小珠，左右对称。
	## R578：文字 / 字号 / 中心线都从**实际渲染的 Label** 取（换名字自动跟随）；
	## 名字长到没地方放金线时整段跳过 —— 绝不画到屏幕外、也不糊到标题上。
	var tl := get_node_or_null("TitleLabel") as Label
	var cy := 205.0
	var tw := 0.0
	if tl != null and _font != null:
		cy = tl.position.y + tl.size.y * 0.5
		tw = _font.get_string_size(tl.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				tl.get_theme_font_size("font_size")).x
	var arm := 96.0
	# 外端要留在屏幕内（留 12 边距）；放不下就整段不画。
	if tw * 0.5 + 30.0 + arm + 12.0 > size.x * 0.5:
		return
	var gold := Color("c8951c")
	var gold_soft := Color(0.784, 0.584, 0.11, 0.55)
	for side: float in [-1.0, 1.0]:
		var xi: float = size.x * 0.5 + side * (tw * 0.5 + 30.0)   # 内端（贴标题）
		var xo: float = xi + side * arm                           # 外端
		draw_line(Vector2(xi, cy), Vector2(xo, cy), gold_soft, 4.0)
		draw_line(Vector2(xi, cy), Vector2(xo, cy), gold, 1.6)
		# 外端小菱
		var d := Vector2(xo, cy)
		draw_colored_polygon(PackedVector2Array([
			d + Vector2(0, -5.5), d + Vector2(4.0, 0),
			d + Vector2(0, 5.5), d + Vector2(-4.0, 0)]), gold)
		# 内端小珠
		draw_circle(Vector2(xi, cy), 2.6, gold)


func _on_start() -> void:
	## 开始肉鸽 run：先选角色（角色决定初始卡组追加卡 + 战斗赠品道具）→
	## 满血 + 初始卡组 + 生成 14 层地图（第一层，含第 6 层宝箱层 + 第 9 层固定休息层）→ 进冒险地图。
	## 地图层级决定本局出现的战斗关卡与事件（见 GameLayers）。
	## R623（用户报「关闭游戏窗口后重启没有继续游戏按钮」的根因）：**不再提前删旧档**。
	## 旧档由新局写下的第一个检查点（curtain / map 的 `save_run()`）自然覆盖即可。
	## 以前这里立刻 `clear_save()`，可新局在「选人页」阶段 `run_active` 还是 false、
	## 一个检查点都没写 —— 玩家这时关窗 / 崩溃，旧档已删、新档未写，重启后 `has_save()`
	## 变假、「继续游戏」按钮消失，**上一局的进度就这么没了**。留着旧档：窗口期关窗 =
	## 回上一局；一旦新局真正落盘 = 旧局被新局替换（这才是「开新局」的预期）。
	# R762：先选标准 / 每日；标准模式仍由原选人页开局，不在标题页再堆一个按钮。
	SceneFx.goto("res://scenes/mode_select.tscn")


func _on_continue() -> void:
	## 继续游戏：读本地存档恢复当前局 → 进冒险地图（地图场景按存档状态自行路由）。
	if not RunSave.load_run():
		# R359：**不能静默留在标题** —— 玩家点了没反应 = 以为按钮坏了。
		# R377：不再 `clear_save()` —— `load_run()` 已经把出问题的档**隔离**成
		# `run_save.sav.bad`（那是唯一能事后查证的现场，删了就永远不知道当时档里是什么）。
		# R486：文案不再是「读取失败」四个字 —— **为什么不能用**由 `RunSave.last_error`
		# 统一给出（版本太新 / 太旧 / 卡组里有已下架的卡 / 地图坏了），三个读档入口同一句。
		push_warning("RunSave：继续游戏读档失败 —— " + RunSave.last_error)
		_refresh_continue()
		_toast = GameI18n.ui("shell", "TITLE_LOAD_FAILED", "存档读取失败（已备份为 run_save.sav.bad）")
		if RunSave.last_error != "":
			_toast = RunSave.last_error
			# 「来自更新版本」的档**没有**被隔离（要留给新版游戏），别骗玩家说备份了
			if RunSave.last_error_kind != "version_new":
				_toast = GameI18n.ui("shell", "TITLE_LOAD_ERROR_BACKUP", "%s（原件已备份为 .bad）") % RunSave.last_error
		# 4 秒太短：玩家常在这几秒里还在找按钮，回过神来字已经没了。
		_toast_t = 6.0
		return
	RunRecord.resume()   # 这一局接着打 → 保证有开始时间（对战记录收尾时才写得出来）
	# R323：存档若停在**一场没打完的战斗**里 → 直接回那一场；
	# 回地图的话，那一格早在进战斗时就被标成「已走过」，这场就永远打不到了。
	if not RunState.resume_battle.is_empty():
		SceneFx.goto("res://scenes/battle.tscn")
		return
	SceneFx.goto("res://scenes/map.tscn")


func _on_codex() -> void:
	## R590：百科 —— 卡牌图鉴 / 查看故事 都收在里面（主界面只留这一个入口）。
	SceneFx.goto("res://scenes/codex.tscn")


func _on_quit() -> void:
	## 还有一局没结束就退出 → 对战记录立刻补一条「中断」（不留到下次启动再猜）。
	RunRecord.finish("interrupted")
	get_tree().quit()


func _on_records() -> void:
	SceneFx.goto("res://scenes/record_list.tscn")



func _on_settings() -> void:
	SceneFx.goto("res://scenes/settings.tscn")


func _on_credits() -> void:
	## R576：鸣谢页（纯黑底滚动字）。
	SceneFx.goto("res://scenes/credits.tscn")
