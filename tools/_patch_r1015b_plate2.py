# R1015b：锁血读数第二版 —— 战场块加粗加高（盾环做成实心可辨）、我方 HP 侧改成横幅内横向芯片
import io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCN = os.path.join(ROOT, "scripts", "battle_scene.gd")

s = io.open(SCN, "r", encoding="utf-8", newline="").read().replace("\r\n", "\n")


def patch(old, new, tag):
    global s
    n = s.count(old)
    assert n == 1, "anchor %s hit %d" % (tag, n)
    s = s.replace(old, new)


patch("""const CAP_PLATE_W := 25.0
const CAP_PLATE_H := 52.0""",
"""const CAP_PLATE_W := 26.0
const CAP_PLATE_H := 58.0
## 我方 HP 横幅内部的**横向芯片**（横幅 338×48，卡名与数值之间那段空着的位置）。
const CAP_CHIP_W := 78.0
const CAP_CHIP_H := 26.0""", "consts")

patch("""		var box := Rect2(cr.end.x - CAP_PLATE_W - 3.0,
				cr.position.y + (CELL - CAP_PLATE_H) * 0.5, CAP_PLATE_W, CAP_PLATE_H)""",
"""		var box := Rect2(cr.end.x - CAP_PLATE_W - 2.0,
				cr.position.y + (CELL - CAP_PLATE_H) * 0.5, CAP_PLATE_W, CAP_PLATE_H)""",
"board box")

patch("""	var r := _hp_banner_rect(true)
	var box := Rect2(r.end.x + 10.0, r.position.y + (r.size.y - CAP_PLATE_H) * 0.5,
			CAP_PLATE_W, CAP_PLATE_H)
	_draw_cap_plate(box, left, GameEngine.EMERGENCY_ARMOR_CAP)""",
"""	# ⚠️ R1015b：**不能贴在横幅右边** —— 那块被右侧资源列（陷阱计数 / 抽牌库）占着，
	#    叠上去像一块没人认领的黑牌。改到横幅**内部**：卡名「我方生命」与数值之间的空位。
	var r := _hp_banner_rect(true)
	var box := Rect2(r.position.x + 138.0, r.get_center().y - CAP_CHIP_H * 0.5,
			CAP_CHIP_W, CAP_CHIP_H)
	_draw_cap_chip(box, left, GameEngine.EMERGENCY_ARMOR_CAP)""", "hp chip")

patch("""func _draw_cap_plate(box: Rect2, left: int, cap: int) -> void:""",
"""func _draw_cap_chip(box: Rect2, left: int, cap: int) -> void:
	## 横向芯片（只给我方 HP 横幅内部用）：`[盾环] 12/20`。
	## 与战场格缝那块**同一套符号**（盾环 + 分数），只是排成一行 —— 方块读「还剩多少」，
	## 长条读「这一行是什么」，两种形状共用一眼就懂的同一组元素。
	## ⚠️ 分数是 `剩余/上限`，不是 `已受/上限`：挨打后数字**变小**才对。
	var live: bool = left > 0
	var edge := Color(1.0, 0.84, 0.36) if live else Color(0.62, 0.60, 0.56)
	draw_rect(box, Color(0.055, 0.048, 0.052, 0.80), true)
	draw_rect(box, Color(edge.r, edge.g, edge.b, 0.46), false, 1.0)
	# 盾环（与卡面「免伤」槽位同一符号，只是这里线更粗 —— 4px 的环在浅底上看不见）
	var ic := Vector2(box.position.x + 15.0, box.get_center().y)
	draw_circle(ic, 8.0, Color(0.13, 0.11, 0.05, 0.92))
	draw_arc(ic, 5.6, 0.0, TAU, 20, edge, 1.8)
	draw_circle(ic, 2.0, edge)
	var num_col := Color(1.0, 0.96, 0.86) if live else Color(0.76, 0.74, 0.70)
	_draw_string_nw(_font_bold, 14, "%d/%d" % [left, cap],
			Vector2(box.position.x + 28.0, box.get_center().y + 6.0), num_col, -1)


func _draw_cap_plate(box: Rect2, left: int, cap: int) -> void:""", "add chip")

patch("""	# 底板与格底数值条同一块深墨 —— 这块是「读数」，不是装饰。
	draw_rect(box, Color(0.055, 0.048, 0.052, 0.86), true)
	draw_rect(box, Color(edge.r, edge.g, edge.b, 0.42), false, 1.0)""",
"""	# 底板与格底数值条同一块深墨 —— 这块是「读数」，不是装饰。
	draw_rect(box, Color(0.055, 0.048, 0.052, 0.86), true)
	draw_rect(box, Color(edge.r, edge.g, edge.b, 0.42), false, 1.0)
	# 顶沿一道琥珀（与格底数值条同一种「这一格属于我」的读法）
	draw_line(box.position + Vector2(1.0, 1.0), Vector2(box.end.x - 1.0, box.position.y + 1.0),
			Color(edge.r, edge.g, edge.b, 0.55), 1.6)""", "top accent")

patch("""	# 免伤环（`immune` 与卡面「免伤」槽位同一符号）+ 剩余数 + 上限
	var icx: float = box.position.x + 16.0
	CardInfoBoxes.draw_glyph(self, Vector2(icx, box.position.y + 13.0), 4.4, "immune", edge)
	var num_col := Color(1.0, 0.96, 0.86) if live else Color(0.74, 0.72, 0.68)
	_draw_string_center(_font_bold, 15, str(left),
			Vector2(icx, box.position.y + 27.0), num_col, -1)
	_draw_string_center(_font_bold, 9, "/%d" % cap,
			Vector2(icx, box.position.y + 43.0), Color(edge.r, edge.g, edge.b, 0.9), -1)""",
"""	# 盾环：手工画（`CardInfoBoxes.draw_glyph` 的 `immune` 是给 14px 圆槽用的，
	# 4.4 半径下那圈 1.6px 的线在战场背景上直接消失 —— R1015b 实拍）。
	# 形状仍是「粗环 + 中心实点」，与卡面右上角的「免伤」槽位一致。
	var icx: float = box.position.x + 16.5
	var icy: float = box.position.y + 14.0
	draw_arc(Vector2(icx, icy), 5.4, 0.0, TAU, 20, edge, 2.0)
	draw_circle(Vector2(icx, icy), 2.2, edge)
	var num_col := Color(1.0, 0.96, 0.86) if live else Color(0.76, 0.74, 0.70)
	_draw_string_center(_font_bold, 16, str(left),
			Vector2(icx, box.position.y + 31.0), num_col, -1)
	_draw_string_center(_font_bold, 10, "/%d" % cap,
			Vector2(icx, box.position.y + 48.0), Color(edge.r, edge.g, edge.b, 0.92), -1)""",
"icon+layout")

io.open(SCN, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))
print("patched ok")
