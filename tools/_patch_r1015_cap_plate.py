# R1015：「每回合最多受到 N 点伤害」的锁血剩余量读数（战场格缝 + 我方 HP 横幅右侧）
import io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENG = os.path.join(ROOT, "scripts", "game_engine.gd")
SCN = os.path.join(ROOT, "scripts", "battle_scene.gd")


def load(p):
    s = io.open(p, "r", encoding="utf-8", newline="").read()
    return s.replace("\r\n", "\n")


def save(p, s):
    io.open(p, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))


def patch(s, old, new, tag):
    n = s.count(old)
    assert n == 1, "anchor %s hit %d" % (tag, n)
    return s.replace(old, new)


# ── ① 引擎：玩家 HP 侧锁血额度的只读口 ──────────────────────────────
e = load(ENG)
anchor = """\treturn left


func _wild_form_first_hit(attacker: Placement, raw: int) -> int:"""
new = """\treturn left


func player_damage_cap_left() -> int:
\t## R1015（店长口径）：「每回合最多受到 N 点伤害」这类**锁血**效果，界面必须有剩余量读数。
\t## 玩家 HP 侧的实现是应急装甲 6074（`_emergency_armor_cap()`），这里只负责**读**。
\t## 返回 -1 = 没这件道具（界面不画读数）；0 = 本回合额度已吃满（打不进血）。
\t## 回合口径与结算口同一把 key（`turn_number`）：换回合后 key 失配 → 额度自动归零。
\t## ⚠️ **只读**：绝不在这里写 `_armor_turn_key` / `_armor_turn_taken` ——
\t##    结算口是按 key 自复位，这里抢先写 key 会把「本回合已受」洗成 0（额度白送）。
\tif not RunState.has_relic(EMERGENCY_ARMOR_RELIC_ID):
\t\treturn -1
\tvar taken: int = _armor_turn_taken if _armor_turn_key == turn_number else 0
\treturn maxi(0, EMERGENCY_ARMOR_CAP - taken)


func _wild_form_first_hit(attacker: Placement, raw: int) -> int:"""
e = patch(e, anchor, new, "engine accessor")
save(ENG, e)

# ── ② 界面 ────────────────────────────────────────────────────────
s = load(SCN)

# 2a. 血条矩形收成唯一口（绘制与读数共用）
s = patch(s, """func _draw_hp_banner() -> void:
\tvar x := GRID_X + GRID_W + 18
\tfor own in [false, true]:
\t\tvar r := Rect2(x, GRID_Y + GRID_H - 48 if own else GRID_Y + 40, 338, 48)""",
"""func _hp_banner_rect(own: bool) -> Rect2:
\t## R1015：血条横幅矩形 —— `_draw_hp_banner()` 与「锁血剩余量」读数共用这一口
\t## （读数贴在横幅右侧，布局一改两边同时跟，不会各写一份 338/48 漂开）。
\treturn Rect2(GRID_X + GRID_W + 18, GRID_Y + GRID_H - 48 if own else GRID_Y + 40, 338, 48)


func _draw_hp_banner() -> void:
\tfor own in [false, true]:
\t\tvar r := _hp_banner_rect(own)""", "hp banner rect")

# 2b. 新增读数：常量 + 三个函数（挂在 `_draw_board_stats()` 前面，同属战场读数层）
s = patch(s, """func _draw_board_stats() -> void:""",
"""## R1015（店长口径）：「每回合最多受到 N 点伤害」的锁血效果要能看见**本回合还剩多少**。
## 位置 = 格子**卡片右侧那条空缝**（格宽 124 − 卡宽 66.3 ≈ 29px）：不压卡图、
## 不压格底数值条、不溢出到邻格；玩家读「这张卡 → 右边那块牌」是一个视线动作。
## 形状固定（战场格缝与「我方 HP」横幅右侧**同一块**）：免伤环图标 + 剩余数 + `/上限`。
## ⚠️ 钉在**格子**上（`_cell_rect`），不跟卡的位移 / 击退 / 落下动画 —— 与 R884 数值条
##    同一条纪律：读数是钉在格位上的，不是贴在卡上的。
const CAP_PLATE_W := 25.0
const CAP_PLATE_H := 52.0


func _draw_board_damage_caps() -> void:
\t## 战场单位侧：赫尔墨斯 9140 / 量产型 9188 的「每回合最多 20 点」。
\t## 判据与剩余量一律读引擎 `damage_cap_left()`（`-1` = 不吃这条上限 → 不画）。
\t## ⚠️ 额度吃满（== 0）时**照样画 0/20**：玩家要读得到「没额度了」。
\t##    卡面的力场与「免伤」槽位说的是「打不动」，这块牌说的是「为什么 / 还剩多少」。
\tif engine == null:
\t\treturn
\tfor pair: Array in engine.state.iter_board():
\t\tvar cell: Vector2i = pair[0]
\t\tvar p: Placement = pair[1]
\t\tif p == null:
\t\t\tcontinue
\t\tvar left: int = engine.damage_cap_left(p)
\t\tif left < 0:
\t\t\tcontinue
\t\tvar cr := _cell_rect(cell)
\t\tvar box := Rect2(cr.end.x - CAP_PLATE_W - 3.0,
\t\t\t\tcr.position.y + (CELL - CAP_PLATE_H) * 0.5, CAP_PLATE_W, CAP_PLATE_H)
\t\t_draw_cap_plate(box, left, GameEngine.HERMES_DMG_CAP)


func _draw_hp_damage_cap_plate() -> void:
\t## 玩家 HP 侧：应急装甲 6074 的「每回合最多 20 点」（`player_damage_cap_left()`）。
\t## 贴在我方血条横幅的**右**边（右下角那块本来就空着）——与战场格缝那块同形，
\t## 于是玩家只要见过一次，就知道「这个盾环牌 = 本回合还能吃多少」。
\tif engine == null:
\t\treturn
\tvar left: int = engine.player_damage_cap_left()
\tif left < 0:
\t\treturn
\tvar r := _hp_banner_rect(true)
\tvar box := Rect2(r.end.x + 10.0, r.position.y + (r.size.y - CAP_PLATE_H) * 0.5,
\t\t\tCAP_PLATE_W, CAP_PLATE_H)
\t_draw_cap_plate(box, left, GameEngine.EMERGENCY_ARMOR_CAP)


func _draw_cap_plate(box: Rect2, left: int, cap: int) -> void:
\t## 锁血剩余量（R1015）的唯一画法 —— 战场格缝 / 我方 HP 横幅右侧共用。
\t## 读法：**盾环 + 剩余数 + /上限**；左侧那条竖条是额度表 —— **从下往上**填剩余，
\t## 挨打时条子往下退，「还能吃这么多」在空间上就成立了，不必只靠数字。
\t## ⚠️ 数字是**剩余**，不是已受、也不是「免伤量」（`damage_capped` 飘字那个才是已挡）。
\t## ⚠️ 剩余 0 时整块转灰、但**照常显示 `0/上限`**：静默消失等于让玩家以为效果没了。
\tvar t: float = float(_now()) / 1000.0
\tvar ratio: float = 0.0 if cap <= 0 else clampf(float(left) / float(cap), 0.0, 1.0)
\tvar live: bool = left > 0
\tvar pulse: float = (sin(t * 2.4) + 1.0) * 0.5
\tvar edge := Color(1.0, 0.84, 0.36) if live else Color(0.56, 0.54, 0.51)
\tedge.a = (0.74 + 0.22 * pulse) if live else 0.60
\t# 底板与格底数值条同一块深墨 —— 这块是「读数」，不是装饰。
\tdraw_rect(box, Color(0.055, 0.048, 0.052, 0.86), true)
\tdraw_rect(box, Color(edge.r, edge.g, edge.b, 0.42), false, 1.0)
\t# 额度表（左缘竖条）：底槽常暗，剩余从下往上填。
\tvar bar_h: float = box.size.y - 8.0
\tvar bar := Rect2(box.position + Vector2(3.0, 4.0), Vector2(4.0, bar_h))
\tdraw_rect(bar, Color(0.0, 0.0, 0.0, 0.5), true)
\tvar fill_h: float = bar_h * ratio
\tif fill_h > 0.5:
\t\tdraw_rect(Rect2(Vector2(bar.position.x, bar.end.y - fill_h), Vector2(4.0, fill_h)),
\t\t\t\tedge, true)
\t# 免伤环（`immune` 与卡面「免伤」槽位同一符号）+ 剩余数 + 上限
\tvar icx: float = box.position.x + 16.0
\tCardInfoBoxes.draw_glyph(self, Vector2(icx, box.position.y + 13.0), 4.4, "immune", edge)
\tvar num_col := Color(1.0, 0.96, 0.86) if live else Color(0.74, 0.72, 0.68)
\t_draw_string_center(_font_bold, 15, str(left),
\t\t\tVector2(icx, box.position.y + 27.0), num_col, -1)
\t_draw_string_center(_font_bold, 9, "/%d" % cap,
\t\t\tVector2(icx, box.position.y + 43.0), Color(edge.r, edge.g, edge.b, 0.9), -1)


func _draw_board_stats() -> void:""", "cap plate funcs")

# 2c. 接线：战场读数层末尾 + 血条横幅之后
s = patch(s, """\t_draw_board_state_auras()   # R884d：状态环压在就绪环之上（状态比「还能动」更紧急）
\tdraw_set_transform(_shake_cur, 0.0, Vector2.ONE)""",
"""\t_draw_board_state_auras()   # R884d：状态环压在就绪环之上（状态比「还能动」更紧急）
\t_draw_board_damage_caps()   # R1015：锁血剩余量（压在环之上 —— 它是数字）
\tdraw_set_transform(_shake_cur, 0.0, Vector2.ONE)""", "wire board")

s = patch(s, """\t_draw_hp_surge()        # R1013：漏到 HP 的冲击线（屏幕空间，压在横幅上）""",
"""\t_draw_hp_surge()        # R1013：漏到 HP 的冲击线（屏幕空间，压在横幅上）
\t_draw_hp_damage_cap_plate()   # R1015：玩家 HP 侧锁血剩余量（排在冲击线之后，读数不被盖）""",
"wire hp")

save(SCN, s)
print("patched ok")
