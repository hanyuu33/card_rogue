# -*- coding: utf-8 -*-
"""R884：把「格底数值条」与「就绪光环」提到战场最上层（battle_scene.gd，CRLF 精确替换）。"""
import io
import sys

P = "scripts/battle_scene.gd"
src = io.open(P, "r", encoding="utf-8", newline="").read()

E = []

# ① `_draw_board_unit` 里不再画就绪环
old1 = (
    "\t# R165：移除「横置」视觉——不再把卡转横。改用青色**就绪光环**标明「可行动」：\n"
    "\t# 凡本回合还有行动权（未横置）的单位都亮脉动环（敌我同标），以此区分不能动的卡。\n"
    "\tif not p.tapped:\n"
    "\t\t_draw_ready_aura(center, w, h)\n"
)
new1 = (
    "\t# R165：青色**就绪光环**（「还能动」）—— 敌我同标，取代被移除的「横置」表现。\n"
    "\t# ⚠️ R884（店长口径：「蓝色光圈会被战场边缘和黑色数值条压住」）：**不在这一层画**。\n"
    "\t#    环原来跟着卡一起画，随后绘制的格底数值条与战场边框会把它切成一段一段；\n"
    "\t#    现在统一由 `_draw_board_ready_auras()` 在所有战场特效之后补画（见 `_draw()`）。\n"
)
E.append((old1, new1, "ready_aura 调用"))

# ② `_draw_board_unit` 里不再画数值条
old2 = (
    "\tCardFace.draw_cell_stats(self, p.card, _cell_rect(cell), _font_bold,\n"
    "\t\t\t_show_hp(p, p.health), p.effective_power(), p.effective_speed(),\n"
    "\t\t\tp.effective_range(), p.armor,\n"
    "\t\t\tCOL_OWN_FRAME if p.owner == GameEngine.SIDE_SELF else COL_ENEMY_FRAME,\n"
    "\t\t\tCELL_STATS_H)\n"
)
new2 = (
    "\t# ⚠️ R884：格底数值条**不在这里画**了 —— 见 `_draw_board_stats()`。\n"
    "\t#    这一层之上还有燃烧 / 转阶段 / 光带 / 龙息等战场特效，半透明火舌一过，\n"
    "\t#    黑条上的数字就糊掉（店长口径：「场地的燃烧等等效果不要影响到看黑色数值部分的数值」）。\n"
)
E.append((old2, new2, "cell_stats 调用"))

# ③ 新增两个「最后一趟」绘制函数
anchor3 = "func _draw_board_unit(cell: Vector2i, p: Placement) -> void:\n"
new3 = (
    "func _draw_board_stats() -> void:\n"
    "\t## R884：格底数值条**统一最后一趟画**（店长口径：「场地的燃烧等等效果不要影响到\n"
    "\t## 看黑色数值部分的数值」）。\n"
    "\t## 原来这条和卡面一起画在 `_draw_board_unit()` 里 —— 之后任何战场特效\n"
    "\t## （燃烧 `_draw_flames` / 转阶段 `_draw_rev_fx` / 光带 `_draw_cues` / 龙息 `_draw_breaths`）\n"
    "\t## 都会盖上来，半透明火舌一过，黑底上的数字就糊掉。数值是**读数**、不是装饰，\n"
    "\t## 必须永远在任何特效应之下、任何特效之上。\n"
    "\t## 数值取生效值（`effective_*`），染色对比卡库原型 —— 与 R387 同一口径。\n"
    "\tfor pair: Array in engine.state.iter_board():\n"
    "\t\tvar cell: Vector2i = pair[0]\n"
    "\t\tvar p: Placement = pair[1]\n"
    "\t\tCardFace.draw_cell_stats(self, p.card, _cell_rect(cell), _font_bold,\n"
    "\t\t\t\t_show_hp(p, p.health), p.effective_power(), p.effective_speed(),\n"
    "\t\t\t\tp.effective_range(), p.armor,\n"
    "\t\t\t\tCOL_OWN_FRAME if p.owner == GameEngine.SIDE_SELF else COL_ENEMY_FRAME,\n"
    "\t\t\t\tCELL_STATS_H)\n"
    "\n"
    "\n"
    "func _draw_board_ready_auras() -> void:\n"
    "\t## R884：青色就绪光环（「还能动」）—— 压在战场边框 / 格底数值条 / 所有战场特效之上。\n"
    "\t## ⚠️ 必须排在 `_draw_board_stats()` **之后**：环是 4px 细弧，压过黑条只遮住一点点，\n"
    "\t##    反过来（环在下）会被黑条切成一段一段，看着像环断了。\n"
    "\t## ⚠️ 平移动画（滑动 / 攻击突进 / 击退 / 眩晕摇晃）沿用 `_display_center`，\n"
    "\t##    与卡面、徽标同一口 —— 用 `_cell_center` 环会脱离卡牌。\n"
    "\tfor pair: Array in engine.state.iter_board():\n"
    "\t\tvar p: Placement = pair[1]\n"
    "\t\tif p.tapped:\n"
    "\t\t\tcontinue\n"
    "\t\t_draw_ready_aura(_display_center(p, pair[0]), BOARD_CARD_W, BOARD_CARD_H)\n"
    "\n"
    "\n"
    + anchor3
)
E.append((anchor3, new3, "新增函数"))

# ④ `_draw()` 里插入调用（在护盾特效之后、战场标题之前）
old4 = (
    "\t_draw_shield_fx()        # R434：电磁屏障被击中（护盾球 + 电弧）\n"
    "\t_draw_grid_caption()\n"
)
new4 = (
    "\t_draw_shield_fx()        # R434：电磁屏障被击中（护盾球 + 电弧）\n"
    "\t# R884：战场读数层 —— 数值条与就绪光环**最后画**，任何特效、任何边框都盖不住。\n"
    "\t#   坐标回放一次棋盘变换（震动 + 开场缩放），画完复位回当前的屏幕空间（只留震动）。\n"
    "\t_begin_board_transform(_shake_cur)\n"
    "\t_draw_board_stats()\n"
    "\t_draw_board_ready_auras()\n"
    "\tdraw_set_transform(_shake_cur, 0.0, Vector2.ONE)\n"
    "\t_draw_grid_caption()\n"
)
E.append((old4, new4, "_draw 插入"))

for old, new, tag in E:
    if "\r\n" in src:
        # 本文件是 CRLF：脚本里写的锚点一律是 LF，匹配前统一转换（否则一个都命中不了）
        old = old.replace("\n", "\r\n")
        new = new.replace("\n", "\r\n")
    if src.count(old) != 1:
        sys.exit("[FAIL] %s 锚点命中 %d 次（应为 1）" % (tag, src.count(old)))
    src = src.replace(old, new)

io.open(P, "w", encoding="utf-8", newline="").write(src)
print("OK 4 处替换完成")
