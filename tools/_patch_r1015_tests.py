# R1015：锁血剩余量读数的回归（engine 语义 + smoke 源码契约）
import io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TENG = os.path.join(ROOT, "scripts", "test_engine.gd")
TSMK = os.path.join(ROOT, "scripts", "test_smoke.gd")


def load(p):
    return io.open(p, "r", encoding="utf-8", newline="").read().replace("\r\n", "\n")


def save(p, s):
    io.open(p, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))


def patch(s, old, new, tag):
    n = s.count(old)
    assert n == 1, "anchor %s hit %d" % (tag, n)
    return s.replace(old, new)


# ── ① engine：读数口语义 ────────────────────────────────────────────
e = load(TENG)
anchor = """\t# ---- R1014：契约核心的献祭数值必须读**卡组实例**（难度削弱后的卡面数）----"""
body = """\t# ---- R1015：锁血剩余量的唯一读数口（战场格缝那块牌 / 我方血条芯片都读它）----
\t# 店长口径：「每回合最多受到 X 点伤害的效果，需要显示本回合还能受到多少伤害」。
\t# 这里钉语义：满额 = 上限、挨打后 = 上限 − **实际扣掉的血**、吃满 = 0、换回合回满、
\t# 没道具 = -1（界面据此不画）。两块牌的位置与画法在 smoke 里钉。

\tvar r1015_sv_relics: Array = RunState.relics.duplicate()

\tRunState.relics = [GameEngine.EMERGENCY_ARMOR_RELIC_ID]

\tvar r1015_e := _new_engine([], 40, 40, -1, false)

\tr1015_e.start_game()

\tcheck(r1015_e.player_damage_cap_left() == GameEngine.EMERGENCY_ARMOR_CAP,

\t\t\t"R1015 玩家侧锁血：开局满额 %d" % r1015_e.player_damage_cap_left())

\tcheck(r1015_e._emergency_armor_cap(8) == 8 and r1015_e.player_damage_cap_left() == 12,

\t\t\t"R1015 玩家侧锁血：挨 8 点后剩 12（读数 = 上限 − 实际扣血，实得 %d）"

\t\t\t% r1015_e.player_damage_cap_left())

\tcheck(r1015_e._emergency_armor_cap(99) == 12 and r1015_e.player_damage_cap_left() == 0,

\t\t\t"R1015 玩家侧锁血：吃满后读数归 0、超出部分全免（实得 %d）"

\t\t\t% r1015_e.player_damage_cap_left())

\t# 换回合：只用 `turn_number` 失配复位，不扫状态（结算口与读数口同一把 key）
\tr1015_e.turn_number += 1

\tcheck(r1015_e.player_damage_cap_left() == GameEngine.EMERGENCY_ARMOR_CAP,

\t\t\t"R1015 玩家侧锁血：换回合额度自动回满（实得 %d）"

\t\t\t% r1015_e.player_damage_cap_left())

\tRunState.relics = []

\tcheck(r1015_e.player_damage_cap_left() == -1,

\t\t\t"R1015 玩家侧锁血：没有应急装甲 6074 → -1（界面不画读数）")

\tRunState.relics = r1015_sv_relics

\t# 单位侧：赫尔墨斯 9140 / 量产型 9188 —— 同一块牌读 `damage_cap_left()`，口径必须一致
\tvar r1015_u_e := _new_engine([], 40, 40, -1, false)

\tr1015_u_e.start_game()

\tvar r1015_hermes := CardData.from_dict(
\t\t\tCardRepo.load_json().get_card(GameEngine.HERMES_ID).to_dict())

\tvar r1015_p: Placement = r1015_u_e.state.place(r1015_hermes, Vector2i(4, 1),
\t\t\tGameEngine.SIDE_SELF)

\tcheck(r1015_u_e.damage_cap_left(r1015_p) == GameEngine.HERMES_DMG_CAP,

\t\t\t"R1015 单位侧锁血：赫尔墨斯开局满额 %d" % r1015_u_e.damage_cap_left(r1015_p))

\tr1015_u_e._cap_turn_damage(r1015_p, 8)

\tcheck(r1015_u_e.damage_cap_left(r1015_p) == GameEngine.HERMES_DMG_CAP - 8,

\t\t\t"R1015 单位侧锁血：挨 8 点后剩 %d（与引擎封顶同一口）"

\t\t\t% r1015_u_e.damage_cap_left(r1015_p))

\tr1015_u_e._cap_turn_damage(r1015_p, 99)

\tcheck(r1015_u_e.damage_cap_left(r1015_p) == 0,

\t\t\t"R1015 单位侧锁血：吃满后读数归 0")

\tcheck(GameEngine.is_damage_capped(8001) == false

\t\t\tand GameEngine.is_damage_capped(GameEngine.HERMES_ID)

\t\t\tand GameEngine.is_damage_capped(GameEngine.HERMES_MASS_ID),

\t\t\t"R1015 名单仍只在 `is_damage_capped()` 一处（木栅栏不算）")

\t# ---- R1014：契约核心的献祭数值必须读**卡组实例**（难度削弱后的卡面数）----"""
e = patch(e, anchor, body, "engine test")
save(TENG, e)

# ── ② smoke：源码契约（接了没接、排在哪一层、读数是不是唯一口）────────
s = load(TSMK)
anchor2 = """\t\t\t_check_r1013_hp_fx],"""
new2 = """\t\t\t_check_r1013_hp_fx],
\t\t# R1015（店长口径）：「每回合最多受到 X 点伤害」要能看见**本回合还剩多少**，
\t\t# 位置在卡片右侧那条格缝。只有真场景能验「画在那儿 / 接进了 `_draw()`」。
\t\t["res://scenes/battle.tscn", func():
\t\t\t\t_reset()
\t\t\t\tRunState.start_run(_map())
\t\t\t\tRunState.pending_node = {"type": "battle"}
\t\t\t\tRunState.pending_level = RunState.next_level({"type": "battle"}),
\t\t\t_check_r1015_cap_plate],"""
s = patch(s, anchor2, new2, "smoke list")

anchor3 = """func _check_r1013_hp_fx(scene: Variant) -> void:"""
body3 = """func _check_r1015_cap_plate(scene: Variant) -> void:
\t## R1015：锁血剩余量读数（战场格缝 / 我方血条内）。
\t## ⚠️ smoke 的检查是同步调用，画得对不对只能靠实拍（`tools/_shot_r1015_cap_plate.gd`
\t##    出了 full / left / zero 三张），这里钉的是**接线与口径**：
\t##    · 读数只认引擎的 `damage_cap_left()` / `player_damage_cap_left()`，不许界面再算一遍；
\t##    · 战场那块排在「状态环之后、复位棋盘变换之前」（压在环上、跟着棋盘滚动）；
\t##    · HP 芯片排在 `_draw_hp_surge()` 之后（不被冲击线盖）；
\t##    · 几何必须落在格子右侧空缝里（不压卡、不叠到邻格）。
\tif scene.engine == null:
\t\t_smoke_fail("R1015：战斗场景没建起引擎")
\t\treturn
\tvar src := FileAccess.get_file_as_string("res://scripts/battle_scene.gd")
\tif src.is_empty():
\t\t_smoke_fail("R1015：读不到 battle_scene.gd")
\t\treturn
\tvar need: Array[String] = [
\t\t"func _draw_board_damage_caps() -> void:",
\t\t"func _draw_cap_plate(box: Rect2, left: int, cap: int) -> void:",
\t\t"func _draw_cap_chip(box: Rect2, left: int, cap: int) -> void:",
\t\t"func _draw_hp_damage_cap_plate() -> void:",
\t\t"var left: int = engine.damage_cap_left(p)",
\t\t"var left: int = engine.player_damage_cap_left()",
\t\t"\\t_draw_board_damage_caps()",
\t\t"\\t_draw_hp_damage_cap_plate()",
\t]
\tfor f in need:
\t\tif not src.contains(f):
\t\t\t_smoke_fail("R1015：battle_scene.gd 少了「%s」" % f)
\t\t\treturn
\t# 顺序：战场块必须在状态环之后、`draw_set_transform(_shake_cur…)` 复位之前
\tvar i_aura := src.find("\\t_draw_board_state_auras()")
\tvar i_cap := src.find("\\t_draw_board_damage_caps()")
\tvar i_reset := src.find("\\tdraw_set_transform(_shake_cur, 0.0, Vector2.ONE)", i_aura)
\tif i_aura < 0 or i_cap < 0 or i_reset < 0 or not (i_aura < i_cap and i_cap < i_reset):
\t\t_smoke_fail("R1015：战场读数块必须排在状态环之后、棋盘变换复位之前")
\t\treturn
\t# HP 芯片排在冲击线之后（否则漏血时数字被线糊掉）
\tvar i_surge := src.find("\\t_draw_hp_surge()")
\tvar i_hpcap := src.find("\\t_draw_hp_damage_cap_plate()")
\tif i_surge < 0 or i_hpcap < 0 or not (i_surge < i_hpcap):
\t\t_smoke_fail("R1015：HP 侧读数必须排在 `_draw_hp_surge()` 之后")
\t\treturn
\t# 引擎侧读数口存在且只读（不许在读数里写 `_armor_turn_key`）
\tvar esrc := FileAccess.get_file_as_string("res://scripts/game_engine.gd")
\tvar i_acc := esrc.find("func player_damage_cap_left() -> int:")
\tif i_acc < 0:
\t\t_smoke_fail("R1015：引擎缺 `player_damage_cap_left()`")
\t\treturn
\tvar tail := esrc.substr(i_acc, 900)
\tif tail.contains("_armor_turn_key ="):
\t\t_smoke_fail("R1015：读数口不许写 `_armor_turn_key`（会把本回合已受洗成 0）")
\t\treturn
\t# 几何：格子右侧空缝 —— 板宽 + 右边距必须小于「格宽 − 卡宽」的一半
\tvar gutter: float = (scene.CELL_W - scene.BOARD_CARD_W) * 0.5
\tif scene.CAP_PLATE_W + 2.0 > gutter:
\t\t_smoke_fail("R1015：读数板宽 %.1f 塞不进格缝 %.1f（会压卡或越格）"
\t\t\t\t% [scene.CAP_PLATE_W, gutter])
\t\treturn
\tprint("SMOKE OK R1015：锁血剩余量（格缝牌 + 我方血条芯片，读数唯一口）")


func _check_r1013_hp_fx(scene: Variant) -> void:"""
s = patch(s, anchor3, body3, "smoke func")
save(TSMK, s)
print("patched ok")
