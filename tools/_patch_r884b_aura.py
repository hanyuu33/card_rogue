# -*- coding: utf-8 -*-
"""R884b：就绪光环 正圆 → 贴卡椭圆（battle_scene.gd，CRLF 精确替换）。

正圆半径取卡对角线一半（≈52）再外扩，直径 110+ 必然溢出格子高 88：
最上/最下排被战场边框压，同一列相邻两张互相咬。改成椭圆后整环落在格子内。
"""
import io
import sys

P = "scripts/battle_scene.gd"
src = io.open(P, "r", encoding="utf-8", newline="").read()

old = (
    "func _draw_ready_aura(center: Vector2, w: float, h: float) -> void:\n"
    "\t## R165：「可行动」就绪光环（敌我同标）—— 取代被移除的「横置」表现。\n"
    "\t## 亮青脉动双环 + 光晕，和黄绿「可发动 F」主动技环区分开（「还能动」≠「能发动技能」）。\n"
    "\t## 画在其它状态环之前 → 在最底层。要**明显**（用户口径）：亮、粗、带光晕，\n"
    "\t## 在绿色战场底上也一眼能认出「这张还能动」。\n"
    "\tvar t := float(_now()) / 1000.0\n"
    "\tvar pulse := (sin(t * 3.2) + 1.0) * 0.5\n"
    "\tvar base := Vector2(w, h).length() * 0.5\n"
    "\tvar r1 := base + 3.0 + pulse * 3.0\n"
    "\tdraw_arc(center, r1, 0.0, TAU, 48,\n"
    "\t\t\tColor(COL_READY.r, COL_READY.g, COL_READY.b, 0.46 + pulse * 0.44), 4.0)\n"
    "\tvar r2 := r1 + 5.5 + pulse * 2.5\n"
    "\tdraw_arc(center, r2, 0.0, TAU, 48,\n"
    "\t\t\tColor(COL_READY.r, COL_READY.g, COL_READY.b, 0.16 + pulse * 0.20), 2.5)\n"
    "\tdraw_arc(center, base + 1.5, 0.0, TAU, 48,\n"
    "\t\t\tColor(0.85, 0.97, 1.0, 0.20 + pulse * 0.30), 1.5)\n"
)

new = (
    "func _draw_ready_aura(center: Vector2, rx: float, ry: float) -> void:\n"
    "\t## R165：「可行动」就绪光环（敌我同标）—— 取代被移除的「横置」表现。\n"
    "\t## 亮青脉动环 + 内侧亮线，和黄黄绿「可发动 F」主动技环区分开（「还能动」≠「能发动技能」）。\n"
    "\t##\n"
    "\t## ⚠️ R884（店长口径：「蓝色光圈会被战场边缘和黑色数值条压住」）：原来是**正圆**，\n"
    "\t##    半径取卡的对角线一半（`Vector2(w,h).length()*0.5` ≈ 52）再逐圈外扩 ——\n"
    "\t##    直径 110+ 已经超过格子高 88，纵向必然溢出：最上/最下排被战场边框切，\n"
    "\t##    同一列相邻两张的环互相咬成一片。\n"
    "\t##    正圆在这个格子里**没有解**（缩到不溢出就会切掉卡的四角），所以改**椭圆**：\n"
    "\t##    `rx`/`ry` 由 `_draw_board_ready_auras()` 按「包住卡 + 落在格子内」推出来，\n"
    "\t##    整环不越界、不与邻格相咬；体量仍是环绕卡面的一圈，读法不变。\n"
    "\t##    线宽靠 `draw_polyline` 自己给 —— `draw_arc` 只能画正圆。\n"
    "\tvar t := float(_now()) / 1000.0\n"
    "\tvar pulse := (sin(t * 3.2) + 1.0) * 0.5\n"
    "\t_ellipse_ring(center, rx + 0.8 + pulse * 1.6, ry + 0.8 + pulse * 1.6, 4.0,\n"
    "\t\t\tColor(COL_READY.r, COL_READY.g, COL_READY.b, 0.46 + pulse * 0.44))\n"
    "\t_ellipse_ring(center, rx - 2.2, ry - 2.2, 1.5,\n"
    "\t\t\tColor(0.85, 0.97, 1.0, 0.20 + pulse * 0.30))\n"
    "\n"
    "\n"
    "func _ellipse_ring(c: Vector2, rx: float, ry: float, width: float, col: Color) -> void:\n"
    "\t## 自绘椭圆环（`draw_arc` 只有正圆）。56 段在 66×80 的卡上已看不出折线。\n"
    "\t## ⚠️ 不能用 `draw_set_transform` 缩放一个正圆：线宽会跟着被压成椭圆宽\n"
    "\t##    （竖线 4px、横线 2.2px），一眼看出粗细不匀。\n"
    "\tvar pts := PackedVector2Array()\n"
    "\tvar n := 56\n"
    "\tfor i in n + 1:\n"
    "\t\tvar a := TAU * float(i) / float(n)\n"
    "\t\tpts.append(c + Vector2(cos(a) * rx, sin(a) * ry))\n"
    "\tdraw_polyline(pts, col, width, true)\n"
)

E = [(old, new, "ready_aura 椭圆化")]

old2 = (
    "\t\t_draw_ready_aura(_display_center(p, pair[0]), BOARD_CARD_W, BOARD_CARD_H)\n"
)
new2 = (
    "\t\t# 椭圆半径：横向包住卡（66/2=33）再多留 13px 光晕空间，纵向贴到格子内沿\n"
    "\t\t# （88/2 - 1 = 43，卡高 80/2 = 40 → 环在卡上下各露 3px）。\n"
    "\t\t# 两个数都小于格子半宽/半高，整环落在格内 —— 不与邻格相咬、不被边框压。\n"
    "\t\t_draw_ready_aura(_display_center(p, pair[0]),\n"
    "\t\t\t\tBOARD_CARD_W * 0.5 + 13.0, CELL * 0.5 - 1.0)\n"
)
E.append((old2, new2, "调用点改椭圆半径"))

for o, n, tag in E:
    if "\r\n" in src:
        o = o.replace("\n", "\r\n")
        n = n.replace("\n", "\r\n")
    if src.count(o) != 1:
        sys.exit("[FAIL] %s 锚点命中 %d 次" % (tag, src.count(o)))
    src = src.replace(o, n)

io.open(P, "w", encoding="utf-8", newline="").write(src)
print("OK 2 处替换完成")
