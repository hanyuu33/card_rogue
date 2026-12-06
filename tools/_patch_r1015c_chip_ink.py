# R1015c：我方 HP 侧的锁血读数改成「横幅内墨色芯片」（原来那块黑牌贴羊皮横幅像外挂件）
import io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCN = os.path.join(ROOT, "scripts", "battle_scene.gd")

s = io.open(SCN, "r", encoding="utf-8", newline="").read().replace("\r\n", "\n")


def patch(old, new, tag):
    global s
    n = s.count(old)
    assert n == 1, "anchor %s hit %d" % (tag, n)
    s = s.replace(old, new)


patch("""	var live: bool = left > 0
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
			Vector2(box.position.x + 28.0, box.get_center().y + 6.0), num_col, -1)""",
"""	## ⚠️ R1015c（实拍后改）：**不铺深色底板** —— 横幅是羊皮纸材质，一块黑板贴上去
	##    像外挂件、也不像「我方生命」的一部分。改成**墨色字 + 琥珀盾环**，
	##    与左边「我方生命」那行同一种「直接写在羊皮上」的读法。
	var live: bool = left > 0
	var ink := Color(0.63, 0.36, 0.06) if live else Color(0.46, 0.45, 0.42)
	var ic := Vector2(box.position.x + 9.0, box.get_center().y)
	draw_arc(ic, 5.6, 0.0, TAU, 20, ink, 1.9)
	draw_circle(ic, 2.0, ink)
	_draw_string_nw(_font_bold, 15, "%d/%d" % [left, cap],
			Vector2(box.position.x + 20.0, box.get_center().y + 6.0), ink, -1)""",
"chip restyle")

io.open(SCN, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))
print("patched ok")
