extends Control
## R1087: palette reveal overlay (relic 6106).
## Shows the rolled reward card + the random enchant stamped onto it, in the
## same visual language as the milk enchant view (R323).
## No class_name on purpose: callers use preload().

const UiTheme = preload("res://scripts/ui_theme.gd")

const CARD_W := 216.0
const CARD_H := 260.0
const CARD_IN_MS := 220        # card fade-in (ms)
const STAMP_MS := 380          # badge drop + stamp (ms)
const DROP_PX := 64.0          # badge drop height
const BADGE_K := 1.9           # badge scale in the reveal
const HOLD_SHOW_MS := 3200.0   # always show Continue after this long
const CARD_SHIFT := 12.0       # rise-in offset

var pin_ms := -1.0             # >= 0: freeze progress at this ms (screenshots)

var _open := false
var _t0 := 0
var _card: CardData = null
var _eid := ""
var _on_close: Callable = Callable()
var _font: Font = null
var _font_bold: Font = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ensure_fonts()
	if _open:
		queue_redraw()


func is_open() -> bool:
	return _open


func _ensure_fonts() -> void:
	if _font == null:
		_font = UiTheme.font()
	if _font_bold == null:
		_font_bold = UiTheme.font_bold()


func open(card_id: int, ench: String, on_close: Callable = Callable()) -> void:
	var base: CardData = CardRepo.load_json().get_card(card_id)
	if base == null:
		if on_close.is_valid():
			on_close.call()
		return
	_ensure_fonts()
	var view := CardData.from_dict(base.to_dict())
	if ench != "":
		RunState._apply_mod(view, RunState.enchant_mod(ench))
		view.enchant = ""
	_card = view
	_eid = ench
	_on_close = on_close
	_t0 = Time.get_ticks_msec()
	_open = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	if is_inside_tree():
		queue_redraw()


func dismiss() -> void:
	if not _open:
		return
	_open = false
	visible = false
	_card = null
	_eid = ""
	if is_inside_tree():
		queue_redraw()
	var cb := _on_close
	_on_close = Callable()
	if cb.is_valid():
		cb.call()


func handle_key(event: InputEvent) -> bool:
	if not _open:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		dismiss()
		return true
	return false


func _process(_delta: float) -> void:
	if _open:
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventMouseButton and event.pressed \
			and (event.button_index == MOUSE_BUTTON_LEFT \
			or event.button_index == MOUSE_BUTTON_RIGHT):
		accept_event()
		dismiss()


func _now_el() -> float:
	if pin_ms >= 0.0:
		return pin_ms
	return float(Time.get_ticks_msec() - _t0)


func _panel_rect() -> Rect2:
	var vs := size
	var pw := minf(vs.x - 72.0, CARD_W + 200.0)
	var ph := minf(vs.y - 64.0, CARD_H + 250.0)
	return Rect2(Vector2((vs.x - pw) / 2.0, (vs.y - ph) / 2.0), Vector2(pw, ph))


func _draw_badge(center: Vector2, r: float, eid: String, alpha: float) -> void:
	if r < 2.0 or alpha <= 0.01:
		return
	var col: Color = CardData.enchant_color(eid)
	var disc: Color = col.darkened(0.74)
	disc.a = 0.94 * alpha
	draw_circle(center, r, disc)
	draw_arc(center, r, 0.0, TAU, 28, Color(col.r, col.g, col.b, alpha),
			maxf(1.2, r * 0.20), true)
	var icon: Texture2D = UiAssets.enchant_icon(eid)
	if icon != null:
		var ir := r * 0.86
		draw_texture_rect(icon, Rect2(center - Vector2(ir, ir), Vector2(ir, ir) * 2.0),
				false, Color(1, 1, 1, alpha))
	else:
		var fs: int = maxi(8, roundi(r * 1.1))
		draw_string(_font_bold, center + Vector2(-fs * 0.5, fs * 0.38),
				CardData.enchant_name(eid).substr(0, 1),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, alpha))


func _draw() -> void:
	if not _open or _card == null:
		return
	var vs := size
	var el := _now_el()
	draw_rect(Rect2(Vector2.ZERO, vs), Color(0.05, 0.045, 0.08, 0.90), true)
	var pr := _panel_rect()
	UiTheme.draw_scroll_bg(self, pr)
	var ink := Color("2f2a20")
	var title := GameI18n.ui("reward", "REWARD_PALETTE_TITLE", "颜料盘 —— 随机奖励")
	var sub := GameI18n.ui("reward", "REWARD_PALETTE_SUBTITLE",
			"随机到一张本职业奖励卡，并贴上了随机附魔（数值已经生效）")
	draw_string(_font_bold, Vector2(pr.position.x, pr.position.y + 46),
			title, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_HEADING, ink)
	draw_string(_font, Vector2(pr.position.x, pr.position.y + 76),
			sub, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	var top := pr.position.y + 112.0
	var x0 := pr.position.x + (pr.size.x - CARD_W) / 2.0
	var rr := Rect2(x0, top, CARD_W, CARD_H)
	var card_u := clampf(el / float(CARD_IN_MS), 0.0, 1.0)
	var ev_in := 1.0 - pow(1.0 - card_u, 3.0)
	var card_rr := Rect2(rr.position + Vector2(0.0, CARD_SHIFT * (1.0 - ev_in)), rr.size)
	if card_u < 1.0:
		draw_rect(card_rr, Color(0.9, 0.88, 0.82, 0.20 * card_u), true)
	CardFace.draw_pick(self, _card, card_rr, _font, _font_bold, false)
	if card_u < 1.0:
		draw_rect(card_rr, Color(0.05, 0.045, 0.08, 0.75 * (1.0 - card_u)), true)
	_draw_finish(pr, rr, el)


func _draw_finish(pr: Rect2, rr: Rect2, el: float) -> void:
	var all_done := el >= float(CARD_IN_MS)
	if _eid != "":
		all_done = _draw_stamp(rr, el)
	_draw_caption(pr, rr, el)
	if all_done or el > HOLD_SHOW_MS:
		_draw_continue_btn(pr)


func _draw_stamp(rr: Rect2, el: float) -> bool:
	var dt := el - float(CARD_IN_MS)
	if dt < 0.0:
		return false
	var eid := _eid
	var u := clampf(dt / float(STAMP_MS), 0.0, 1.0)
	var evu := 1.0 - pow(1.0 - u, 3.0)
	var center := CardFace.enchant_badge_center(rr, CardFace.art_frame_kind(_card))
	var br: float = CardFace.badge_radius(rr) * BADGE_K
	var drop := center + Vector2(0.0, -DROP_PX * (1.0 - evu))
	var ba := clampf(u * 3.0, 0.0, 1.0)
	_draw_badge(drop, br * lerpf(1.25, 1.0, evu), eid, ba)
	if u >= 0.62:
		var k := (u - 0.62) / 0.38
		var col: Color = CardData.enchant_color(eid)
		draw_arc(center, br * (1.0 + 2.4 * k), 0.0, TAU, 28,
				Color(col.r, col.g, col.b, (1.0 - k) * 0.9), 2.5, true)
	return u >= 1.0


func _draw_caption(pr: Rect2, rr: Rect2, el: float) -> void:
	var eid := _eid
	var label := "「%s」" % _card.card_name
	if eid != "":
		label = "「%s」 · %s" % [_card.card_name, CardData.enchant_name(eid)]
	var a := clampf((el - float(CARD_IN_MS) + 90.0) / 180.0, 0.0, 1.0)
	if eid == "":
		a = clampf(el / float(CARD_IN_MS), 0.0, 1.0)
	if a <= 0.01:
		return
	var fs := int(UiTheme.FS_BODY)
	var max_w := pr.size.x - 32.0
	var w := _font_bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if w > max_w and w > 0.0:
		fs = maxi(8, int(floor(float(fs) * max_w / w)))
		w = _font_bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var col: Color = CardData.enchant_color(eid) if eid != "" else Color("2f2a20")
	col.a = a
	var x := pr.position.x + (pr.size.x - w) / 2.0
	draw_string(_font_bold, Vector2(x, rr.end.y + 34.0), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


func _draw_continue_btn(pr: Rect2) -> void:
	var btn := Rect2(pr.position.x + pr.size.x / 2.0 - 70.0, pr.end.y - 40.0, 140.0, 28.0)
	draw_rect(btn, Color("3f8a4f"), true)
	draw_rect(btn, Color("c8f0a0"), false, 1.5)
	draw_string(_font_bold, btn.position + Vector2(0.0, 19.0),
			GameI18n.ui("reward", "REWARD_ENCHANT_CONTINUE", "继 续"),
			HORIZONTAL_ALIGNMENT_CENTER, btn.size.x, UiTheme.FS_CAPTION, Color("0e2010"))
