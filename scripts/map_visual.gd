extends RefCounted
## Shared map material and fog geometry. Room visibility is decided by RunState.
const UiAssets = preload("res://scripts/ui_assets.gd")
const UiTheme = preload("res://scripts/ui_theme.gd")
const PanelMaterial = preload("res://scripts/battle_hud_material.gd")

## 视觉常量。迷雾格只按位置变化，不能暗示房间种类，也不消耗对局随机数。
const FOG_WASH := Color("8fb0b5")
const VISITED_WASH := Color("5c7d4f26")
static var _fog_inset: StyleBoxFlat

static func fog_rect(room: Rect2) -> Rect2:
	return Rect2(room.get_center() - room.size * 0.30, room.size * 0.60)


static func draw_fog(canvas: CanvasItem, room: Rect2, id: int) -> void:
	var box := fog_rect(room)
	var tex := UiAssets.map_fog()
	# 镜像和高低差都由格号确定，主地图和战斗总览共享同一朵雾。
	var drift := sin(float(id) * 2.4)
	var size := box.size * (0.93 + 0.07 * drift)
	var center := box.get_center() + Vector2(0, (box.size.y - size.y) * 0.5 * cos(float(id) * 1.7))
	if tex != null:
		if id % 2 == 1:
			size.x = -size.x
		var at := center - size.abs() * 0.5
		canvas.draw_texture_rect(tex, Rect2(at, size), false)
	else:
		var r := box.size.x * 0.22
		for pos in [Vector2(-1, 0.3), Vector2(0, -0.2), Vector2(1, 0.3)]:
			canvas.draw_circle(center + pos * r, r, UiTheme.PAGE_PAPER)


static func draw_room(canvas: CanvasItem, room: Rect2, known: bool, visited: bool) -> void:
	var box := room.grow(-3)
	PanelMaterial.draw(canvas, box)
	if not known:
		if _fog_inset == null:
			_fog_inset = UiTheme._btn_box(Color(FOG_WASH, 0.52), Color.TRANSPARENT, 0, UiTheme.RADIUS_MD)
		canvas.draw_style_box(_fog_inset, box.grow(-5))
	elif visited:
		canvas.draw_rect(box.grow(-10), VISITED_WASH)
