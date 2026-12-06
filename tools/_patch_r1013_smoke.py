# -*- coding: utf-8 -*-
"""R1013：smoke 里钉住「HP 伤害兜底演出 + 践踏穿透线」的入口与顺序。

检查函数本身不便 await（smoke 的 check 是同步调用），所以这里钉**源码契约**：
  · 五个新函数都在；
  · `_hp_auto_fx_tick(n)` 必须在 `_tick_anims()` 的「到点触发」之前（时序是这修法的命门：
    晚了就会「掉下去 → 跳回 → 再掉」地闪）；
  · 兜底里有 `_hp_pending.has(key)` 判据（否则和专属演出重复飘字）；
  · `_draw()` 里真接了 `_draw_pierce_lines()` / `_draw_hp_surge()`（不接等于没画）。
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P = os.path.join(ROOT, "scripts/test_smoke.gd")
raw = open(P, "rb").read()
crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
t = raw.decode("utf-8")
if crlf:
    t = t.replace("\r\n", "\n")


def sub(old, new, tag):
    global t
    n = t.count(old)
    assert n == 1, "%s: count=%d" % (tag, n)
    t = t.replace(old, new, 1)


# ── ① 注册项 ──────────────────────────────────────────────
sub("\t\t\t_check_r836_clock_fx],",
    """\t\t\t_check_r836_clock_fx],
		# R1013（店长报「践踏类伤害缺少特效，尤其对用户 HP；分配伤害类也要」）：
		# 内部口径记作「对玩家 HP」的兜底演出 —— 钉入口与**顺序**，见检查函数。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r1013_hp_fx],""",
    "register")

# ── ② 检查函数 ────────────────────────────────────────────
FUNC = '''func _check_r1013_hp_fx(scene: Variant) -> void:
	## R1013：店长报「践踏类伤害缺少特效，补全（尤其是对玩家 HP），分配伤害类也要」。
	## 探针实测（`tools/_probe_r1013_hp_fx.gd` / `_probe_r1013_ui.gd`）的结论：
	##   * 践踏链本身事件齐全（fx_impact / trample_hit / trample），界面也有演出；
	##   * 真正的缺口是 `_damage_player()` 这个 HP 唯一口**不发表现事件** ——
	##     分配伤害（常数测量员 9260 的 spilled）/ 龙息 / 管风琴 / 金鸭蛋这些调用方
	##     只播报，血数字**瞬间跳**，没有爆点、没有飘字、没有震屏。
	## 修法是界面侧兜底（`_hp_auto_fx_tick`）+ 两条线（格间穿透 / 漏到 HP 的冲击线）。
	## ⚠️ 这里只能钉源码契约（smoke 的检查是同步调用，没法 await 两帧看演出）：
	##    行为侧已用上面两个探针实测过（A 补 / B 不重复 / C 回血不触发 / D 两条线各一）。
	if scene.engine == null:
		_smoke_fail("R1013：战斗场景没建起引擎")
		return
	var src := FileAccess.get_file_as_string("res://scripts/battle_scene.gd")
	if src.is_empty():
		_smoke_fail("R1013：读不到 battle_scene.gd")
		return
	var need: Array[String] = [
		"func _hp_auto_fx_tick(n: int) -> void:",
		"func _hp_surge_push(",
		"func _draw_hp_surge() -> void:",
		"func _pierce_push(",
		"func _draw_pierce_lines() -> void:",
		"\\t_hp_auto_fx_tick(n)",
		"\\t_draw_pierce_lines()",
		"\\t_draw_hp_surge()",
		"var _hp_seen: Dictionary = {}",
	]
	for f in need:
		if not src.contains(f):
			_smoke_fail("R1013：battle_scene.gd 少了「%s」" % f)
			return
	# 顺序：兜底必须排在 `_tick_anims()` 的「到点触发」之前。
	# 晚了这一帧已经按新值画过 → 下一帧冻回旧值 = 数字「掉下去 → 跳回来 → 再掉」。
	var i_tick := src.find("func _tick_anims() -> bool:")
	var i_auto := src.find("_hp_auto_fx_tick(n)", i_tick)
	var i_due := src.find("while true:", i_tick)
	if i_tick < 0 or i_auto < 0 or i_due < 0 or not (i_auto < i_due):
		_smoke_fail("R1013：`_hp_auto_fx_tick()` 必须排在 `_tick_anims()` 的出队之前")
		return
	# 不重复：兜底里必须认「该方已有待扣 = 专属演出在管」，否则同一次掉血演两遍。
	if not src.contains("if _hp_pending.has(key):"):
		_smoke_fail("R1013：兜底缺 `_hp_pending.has(key)` 判据（会和专属演出重复）")
		return
	print("SMOKE OK R1013：HP 伤害兜底（任意路径掉血都有爆点 / 飘字 / 震屏 / 冲击线）")


'''
sub("func _check_r1008_shop_stats(scene: Variant) -> void:", FUNC + "func _check_r1008_shop_stats(scene: Variant) -> void:", "func")

if crlf:
    t = t.replace("\n", "\r\n")
open(P, "wb").write(t.encode("utf-8"))
print("PATCH OK")
