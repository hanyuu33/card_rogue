# -*- coding: utf-8 -*-
"""R1013：践踏类 / 分配伤害类的表现补全（尤其「对玩家 HP」）

根因（探针实测 tools/_probe_r1013_hp_fx.gd）：
  · 践踏链本身**有**事件（fx_impact / trample_hit / trample），界面也有演出；
  · 但 `_damage_player()` 这个 HP 唯一口**不发任何表现事件**，界面只能靠各调用方
    自己顺手演。分配伤害里「常数测量员 9260」的溢出（survey_beam.spilled）只播报，
    不冻横幅 → 血数字瞬间跳、没有爆点/飘字/震屏。
  · 同类还有龙息 / 管风琴 / 金鸭蛋 / 诅咒娃娃 / 恶魔反击…

改法：
  ① 界面侧**兜底**：每帧比对实际 HP 与上一帧，掉了且该方没有待扣（= 没有专属演出
     在管）→ 冻回旧值 + 排一条 hp_hit（爆点 / 飘字 / 震屏 / 音效）。所有路径一次覆盖。
  ② 践踏击穿：补一条格间穿透线（棋盘空间）。
  ③ 溢出到 HP / 分配溢出：补一条「冲进 HP 横幅」的冲击线（屏幕空间）。
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(rel):
    p = os.path.join(ROOT, rel)
    raw = open(p, "rb").read()
    crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
    txt = raw.decode("utf-8")
    if crlf:
        txt = txt.replace("\r\n", "\n")
    return p, txt, crlf


def save(p, txt, crlf):
    if crlf:
        txt = txt.replace("\n", "\r\n")
    open(p, "wb").write(txt.encode("utf-8"))


def sub(txt, old, new, tag):
    n = txt.count(old)
    assert n == 1, "%s: count=%d" % (tag, n)
    return txt.replace(old, new, 1)


p, t, crlf = load("scripts/battle_scene.gd")

# ── ① 变量 ────────────────────────────────────────────────
t = sub(t,
        "var _hp_pending: Dictionary = {}",
        """var _hp_pending: Dictionary = {}
## R1013：上一帧看到的「实际 HP」（缺键 = 还没对齐过）。HP 兜底演出的唯一判据。
## `_hp_pending` 非空 = 这一方已有专属演出（trample / hp / meteor / naval_gun / 攻击）
## 冻过这一笔 → 兜底直接跳过，绝不重复飘字。
var _hp_seen: Dictionary = {}
## R1013：格间穿透线（践踏击穿下一个单位）—— **棋盘空间**，与格心一起随滚动。
var _pierce_lines: Array = []
## R1013：「漏到 HP」冲击线 —— **屏幕空间**（HP 横幅在棋盘外，不能跟着棋盘缩放）。
var _hp_surge: Array = []""",
        "vars")

# ── ② 三个新函数（插在 _draw_bursts 之前）──────────────────
NEW_FUNCS = """func _hp_auto_fx_tick(n: int) -> void:
	## R1013：**对玩家 HP 的伤害兜底演出**。
	## `_damage_player()` 是 HP 伤害的唯一口，但它不发任何表现事件 —— 界面只靠各调用方
	## 自己在 `action.emit(...)` 里顺手演。分配伤害（常数测量员 9260 溢出）/ 龙息 /
	## 管风琴 / 金鸭蛋 / 诅咒娃娃 … 这些调用方只播报、不冻横幅 → 血数字**瞬间跳**，
	## 屏幕上没有爆点、没有飘字、没有震屏（店长报「尤其是对玩家 HP」）。
	## 这里改成界面侧兜底：任何路径掉血都一样有演出，以后新增的路径也不会再漏。
	## ⚠️ 时序：必须在 `_tick_anims()` 出队**之前**、任何 `_draw` 之前跑 ——
	##    否则这一帧已经按新值画过，下一帧再冻回旧值会「掉下去 → 跳回来 → 再掉」地闪。
	## ⚠️ `_hp_pending` 非空 = 专属演出已经冻过这一笔 → 跳过（不重复）。
	##    已核对的专属路径都是**收到事件当场**冻（trample 13390 / hp 13239 /
	##    meteor 14965 / naval_gun 15831 / attack 13180），所以这里不会打架。
	if engine == null:
		return
	var pairs := [["hp_self", engine.state.hp_self],
			["hp_opp", engine.state.hp_opponent]]
	for pr: Array in pairs:
		var key := str(pr[0])
		var actual := int(pr[1])
		if not _hp_seen.has(key):
			_hp_seen[key] = actual       # 第一帧只对齐，不补演
			continue
		var seen := int(_hp_seen[key])
		if actual >= seen:
			_hp_seen[key] = actual       # 回血也照常同步
			continue
		var lost := seen - actual
		_hp_seen[key] = actual
		if _shot_pending:
			continue                     # 截图 / 演示：只同步数字，不排演出
		if _hp_pending.has(key):
			continue                     # 专属演出在管这一笔
		_freeze_hp(key, lost)
		var banner_y := GRID_Y + 22.0 if key == "hp_self" else GRID_Y + GRID_H - 20.0
		var who := "我方" if key == "hp_self" else "敌方"
		_delayed.append({"at": n + 140, "kind": "hp_hit",
				"data": {"pos": Vector2(GRID_X + GRID_W + 46, banner_y),
						"dmg": lost, "label": "-%d" % lost, "hpkey": key,
						"say": "💥 %s HP -%d" % [who, lost]}})
		_hp_surge_push(Vector2(GRID_X + GRID_W + 6.0, banner_y - 16.0),
				Vector2(GRID_X + GRID_W + 46.0, banner_y), n, Color("ff5252"))


func _hp_surge_push(from: Vector2, to: Vector2, start: int, col: Color) -> void:
	## R1013：HP 横幅受击的冲击线（屏幕空间）。`dur` 与 `hp_hit` 的 140ms 延迟对齐。
	_hp_surge.append({"from": from, "to": to, "start": start, "dur": 320, "col": col})


func _draw_hp_surge() -> void:
	## 画在 `_draw_hp_banner()` **之后**：线要从横幅边缘冲进去，被横幅盖住就白画了。
	if _hp_surge.is_empty():
		return
	var n := _now()
	for sg: Dictionary in _hp_surge:
		var t := float(n - int(sg.start)) / float(sg.dur)
		if t < 0.0 or t > 1.0:
			continue
		var col: Color = sg.get("col", Color("ff5252"))
		var f: Vector2 = sg.from
		var to: Vector2 = sg.to
		var head := f.lerp(to, clampf(t * 1.9, 0.0, 1.0))
		var fade := 1.0 - t
		draw_line(f, head, Color(col.r, col.g, col.b, 0.26 * fade), 7.0)
		draw_line(f, head, Color(col.r, col.g, col.b, 0.86 * fade), 2.5)
		draw_circle(head, 3.0 + 4.5 * fade, Color(col.r, col.g, col.b, 0.9 * fade))


func _pierce_push(from: Vector2, to: Vector2, start: int, col: Color) -> void:
	## R1013：践踏「击穿下一个单位」的格间穿透线（**棋盘空间**，跟着格心滚动）。
	_pierce_lines.append({"from": from, "to": to, "start": start, "dur": 300, "col": col})


func _draw_pierce_lines() -> void:
	## 画在 `_draw_bursts()` 之后：爆点在落点，线从上一具尸体穿进来，先线后爆才读得通。
	if _pierce_lines.is_empty():
		return
	var n := _now()
	for ln: Dictionary in _pierce_lines:
		var t := float(n - int(ln.start)) / float(ln.dur)
		if t < 0.0 or t > 1.0:
			continue
		var col: Color = ln.get("col", Color("ff8a3c"))
		var f: Vector2 = ln.from
		var to: Vector2 = ln.to
		var head := f.lerp(to, clampf(t * 1.7, 0.0, 1.0))
		var fade := 1.0 - t
		draw_line(f, head, Color(col.r, col.g, col.b, 0.30 * fade), 6.0)
		draw_line(f, head, Color(col.r, col.g, col.b, 0.90 * fade), 2.5)
		draw_circle(head, 3.0 + 3.5 * fade, Color(col.r, col.g, col.b, 0.95 * fade))


func _draw_bursts() -> void:"""
t = sub(t, "func _draw_bursts() -> void:", NEW_FUNCS, "new funcs")

# ── ③ _tick_anims：兜底要在出队之前跑；末尾收线 ────────────
t = sub(t,
        """func _tick_anims() -> bool:
	## 清理过期动画，返回是否仍有活动动画。
	var n := _now()
	var any := false""",
        """func _tick_anims() -> bool:
	## 清理过期动画，返回是否仍有活动动画。
	var n := _now()
	# R1013：必须在下面「到点触发」之前 —— 兜底排的 hp_hit 要吃到同一帧的时钟，
	# 而「先冻后画」也靠它抢在任何 _draw 之前（见 `_hp_auto_fx_tick` 的时序说明）。
	_hp_auto_fx_tick(n)
	var any := false""",
        "tick head")

t = sub(t,
        "\t_battle_fx = _battle_fx.filter(func(f): return n - int(f[\"start\"]) < int(f[\"dur\"]))",
        """	_battle_fx = _battle_fx.filter(func(f): return n - int(f["start"]) < int(f["dur"]))
	# R1013：穿透 / 冲击线按自己的时长收掉（和上面几条同理：不收会把 busy 钉死）。
	_pierce_lines = _pierce_lines.filter(func(ln): return n - int(ln.start) < int(ln.dur))
	_hp_surge = _hp_surge.filter(func(sg): return n - int(sg.start) < int(sg.dur))""",
        "tick reap")

# ── ④ 三处 clear 同步 ─────────────────────────────────────
t = t.replace("""	_battle_fx.clear()
	_hp_pending.clear()""",
              """	_battle_fx.clear()
	_hp_pending.clear()
	_hp_seen.clear()
	_pierce_lines.clear()
	_hp_surge.clear()""")
assert t.count("_hp_seen.clear()") == 2, t.count("_hp_seen.clear()")

# ── ⑤ trample_hit：格间穿透线 ─────────────────────────────
t = sub(t,
        """			_say("⚡ 践踏！溢出伤害沿同列传给 %s（-%d）" % [
					data.get("name", "?"), th_dmg])""",
        """			_say("⚡ 践踏！溢出伤害沿同列传给 %s（-%d）" % [
					data.get("name", "?"), th_dmg])
			# R1013：补一条**格间穿透线** —— 原来只有落点爆点，看不出「从上一具尸体穿过来」。
			# 起点取 `from`（被击破的上一格），终点本格；线随命中那一下一起亮。
			var th_from = data.get("from")
			if th_from is Vector2i and (th_from as Vector2i).x >= 0:
				_pierce_push(_cell_center(th_from), _cell_center(th_cell),
						maxi(th_at, n), Color("ff8a3c"))""",
        "trample_hit")

# ── ⑥ trample：漏到 HP 的冲击线 ───────────────────────────
t = sub(t,
        """					_say("💥 溢出伤害：%d 点越过 %s 直击%s HP！" % [tr_amt,
							data.get("def_name", "?"), tr_side_cn])""",
        """					_say("💥 溢出伤害：%d 点越过 %s 直击%s HP！" % [tr_amt,
							data.get("def_name", "?"), tr_side_cn])
				# R1013：B 案（没有攻击者的批量击杀收尾）原来只播报；补一条冲进横幅的线。
				_hp_surge_push(Vector2(GRID_X + GRID_W + 6.0, tr_y - 16.0),
						Vector2(GRID_X + GRID_W + 46.0, tr_y), maxi(tr_at, n),
						Color("ff7043"))""",
        "trample")

# ── ⑦ survey_beam：分配伤害溢出到 HP 的冲击线 ─────────────
t = sub(t,
        """			if sb_stun:
				sb_msg += " → 没打到 HP，自己眩晕一回合"
			_say(sb_msg)""",
        """			if sb_stun:
				sb_msg += " → 没打到 HP，自己眩晕一回合"
			_say(sb_msg)
			# R1013：分配伤害的**溢出段**原来只有一句播报 —— 玩家 HP 掉了却毫无表现。
			# 数字 / 爆点 / 震屏交给 `_hp_auto_fx_tick()` 的兜底（它会在这一帧末尾补上），
			# 这里只补一条从测量员指向横幅的漏伤线，把「哪一笔漏过来的」讲清楚。
			if sb_spill > 0:
				var sb_from := _cell_center(Vector2i(data.get("cell", Vector2i(0, 0))))
				var sb_key2 := "hp_self"
				if str(data.get("side", "")) != GameEngine.SIDE_SELF:
					sb_key2 = "hp_opp"
				var sb_by := GRID_Y + 22.0 if sb_key2 == "hp_self" else GRID_Y + GRID_H - 20.0
				_pierce_push(sb_from, Vector2(GRID_X + GRID_W, sb_by), n + 90,
						Color("ffd166"))""",
        "survey_beam")

# ── ⑧ HP 横幅之后画冲击线；爆点之后画穿透线 ───────────────
t = sub(t,
        "\t_draw_bursts()",
        "\t_draw_bursts()\n\t_draw_pierce_lines()   # R1013：践踏的格间穿透线（棋盘空间）",
        "draw pierce")

t = sub(t,
        "\t_draw_hp_banner()",
        "\t_draw_hp_banner()\n\t_draw_hp_surge()        # R1013：漏到 HP 的冲击线（屏幕空间，压在横幅上）",
        "draw surge")

save(p, t, crlf)
print("PATCH OK")
