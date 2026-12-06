# -*- coding: utf-8 -*-
"""R1010：① 幽深回响 9002 的伤害表现；② 事件选项按钮里「第二条提及」点不到。

① 幽深回响
   - `_echo_tick` 每下 `_hit_unit(..., seg = i)`：X 下打同一格时，界面「同格 700ms 只演
     一次」会把后几发吞掉（用户报「缺少伤害动画」）。
   - 表现事件从 `echo`（9102 回响的专属 payload：cell/card/amount）改为 `deep_echo`，
     逐下带 `{cell, dmg, seg}`。原来 9002 发的是 `{times,dmg,side}`，界面按 9102 解读
     → 在无效格上画波纹 + 飘假字「力量 -0」。
   - battle_scene 新增 `deep_echo` 分支：施法图 + 音效（数字 / 波纹归 fx_impact）。

② 契约核心选项 1
   - `_ref_btn_hits` 原来每条提及都用**整块按钮** rect，命中「取第一条」→ 「咒缚」永远
     赢、「代偿」点不到。
   - 新增 `btn_mention_layout()`：按 `Mention.split_text()` 累加每段宽度，交出每段自己的
     横向区间；命中优先用它，量不出来时退回整块。
"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

def load(p):
    raw = open(p, "rb").read()
    crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
    t = raw.decode("utf-8")
    if crlf:
        t = t.replace("\r\n", "\n")
    return t, crlf

def save(p, t, crlf):
    if crlf:
        t = t.replace("\r\n", "\n").replace("\n", "\r\n")
    open(p, "wb").write(t.encode("utf-8"))

def rep(p, pairs):
    t, crlf = load(p)
    for old, new in pairs:
        n = t.count(old)
        if n != 1:
            print("!! %s count=%d :: %r" % (p, n, old[:60]))
            sys.exit(1)
        t = t.replace(old, new, 1)
    save(p, t, crlf)
    print("ok", p, len(pairs))

# ------------------------------------------------------------ 1) game_engine.gd
rep("scripts/game_engine.gd", [
(
'''		_hit_unit(p, dmg, "幽深回响")
		_log("幽深回响：第 %d/%d 下 → %s 受 %d 点伤害" % [i + 1, n, p.card.card_name, dmg])
		hits += 1
		_destroy_dead()
	if hits > 0:
		action.emit("echo", {"times": hits, "dmg": dmg, "side": side})''',
'''		# R1010：带 `seg = i` —— X 下打在**同一格**时，界面那条「同格 700ms 只演一次」
		# 会把后面几发全吞掉（用户报「缺少伤害动画」的直接原因）。带 seg 就逐段错开 150ms。
		_hit_unit(p, dmg, "幽深回响", true, false, -1, i)
		_log("幽深回响：第 %d/%d 下 → %s 受 %d 点伤害" % [i + 1, n, p.card.card_name, dmg])
		# R1010：逐下发**自己的**表现事件。
		# ⚠️ 不能再用 `echo` —— 那个事件名是 9102「回响」的专属 payload（cell/card/amount），
		#    本卡原来发 `{times,dmg,side}`，界面按 9102 解读会在**无效格**上画波纹、
		#    还飘一句假的「力量 -0」。事件名分开，两边各读各的。
		action.emit("deep_echo", {"cell": t, "dmg": dmg, "side": side, "seg": i})
		hits += 1
		_destroy_dead()'''
),
])

# ----------------------------------------------------------- 2) battle_scene.gd
rep("scripts/battle_scene.gd", [
(
'''		"dodge":
			# 闪躲（9103，R846）：敌方单位力量 -X —— 与敲晕 / 威慑同一条降力表现（紫字 + 暗影图）。''',
'''		"deep_echo":
			# R1010 幽深回响（9002）：回合开始按效果区张数打 X 下，每下一记独立。
			# 数字与波纹归 `fx_impact`（那边带 `seg` 逐段错开）；这里只补**施法图 + 音效**，
			# 让每一下都看得出是这张效果卡打的 —— 不再飘字（会和 `-8` 叠成两行）。
			var de_cell := data.get("cell", Vector2i(-1, -1))
			if de_cell is Vector2i and (de_cell as Vector2i).x >= 0:
				sfx.play("spell")
				_fx_push_cell(FxArt.SKILL_SHADOW, de_cell,
						n + int(data.get("seg", 0)) * FX_SEG_HIT_GAP_MS, 480, 140.0)
		"dodge":
			# 闪躲（9103，R846）：敌方单位力量 -X —— 与敲晕 / 威慑同一条降力表现（紫字 + 暗影图）。'''
),
])

# ----------------------------------------------------------- 3) event_scene.gd
rep("scripts/event_scene.gd", [
# 3a 新增几何函数（挂在 _ref_button_hits 之前）
(
'''func _ref_button_hits() -> void:''',
'''static func btn_mention_layout(text: String, box: Rect2, font: Font, fs: int,
		align: int) -> Array:
	## R1010：把按钮文本按 `Mention.split_text()` 切成片段，交出**每一段自己的**横向区间。
	## 为什么需要：原来每条提及都登记整块按钮矩形，命中又是「取第一条」—— 选项 1
	## 「订立契约（「咒缚」+ 一张「代偿」）」里「咒缚」永远赢，「代偿」根本点不到。
	## 返回 [{name, kind, id, rect, tagged}]；`tagged` = 原文里带「」/ « » / ** 的片段。
	## 量不出来（文字被 `clip_text` 裁掉 / 字体缺）→ 返回空数组，调用方退回整块矩形。
	var out: Array = []
	if font == null or text == "":
		return out
	var full_w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if full_w <= 0.0 or full_w > box.size.x - 2.0:
		return out
	var pen := box.position.x
	if align == HORIZONTAL_ALIGNMENT_RIGHT:
		pen = box.end.x - full_w
	elif align == HORIZONTAL_ALIGNMENT_CENTER:
		pen += (box.size.x - full_w) * 0.5
	for piece: Dictionary in Mention.split_text(text):
		var ptxt := str(piece.get("text", ""))
		var pw := font.get_string_size(ptxt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var prec := Rect2(pen, box.position.y, pw, box.size.y)
		pen += pw
		var prf: Dictionary = piece.get("ref", {})
		if prf.is_empty():
			continue
		out.append({"name": str(piece.get("name", "")),
				"kind": str(prf.get("kind", "")), "id": int(prf.get("id", -1)),
				"rect": prec,
				"tagged": ptxt.begins_with("「") or ptxt.begins_with("«")
						or ptxt.begins_with("**")})
	return out


func _ref_button_hits() -> void:'''
),
# 3b 收集时同时留 rect
(
'''		var btn_tagged: Array = []
		var btn_plain: Array = []
		for piece: Dictionary in Mention.split_text(b.text):
			var prf: Dictionary = piece.get("ref", {})
			if prf.is_empty():
				continue
			var tok := str(piece["text"])
			var row := {"name": str(piece["name"]), "kind": str(prf["kind"]),
					"id": int(prf["id"])}
			btn_plain.append(row)
			if tok.begins_with("「") or tok.begins_with("«") or tok.begins_with("**"):
				btn_tagged.append(row)
		var btn_refs: Array = btn_tagged if not btn_tagged.is_empty() else btn_plain
		var btn_seen := {}
		for m: Dictionary in btn_refs:''',
'''		# R1010：每条提及各自的命中区（见 `btn_mention_layout()`)。
		# 量得出来就用它；量不出来（文字被裁 / 字体缺）退回整块按钮 —— 宁可粗，不能错位。
		var bgr := b.get_global_rect()
		var bfont: Font = b.get_theme_font("font")
		var bfs: int = b.get_theme_font_size("font_size")
		var layout := btn_mention_layout(b.text, bgr, bfont, bfs, int(b.alignment))
		var btn_tagged: Array = []
		var btn_plain: Array = []
		for row: Dictionary in layout:
			btn_plain.append(row)
			if bool(row.get("tagged", false)):
				btn_tagged.append(row)
		var use_tagged := not btn_tagged.is_empty()
		var btn_refs: Array = btn_tagged if use_tagged else btn_plain
		var btn_seen := {}
		for m: Dictionary in btn_refs:'''
),
# 3c 登记时带上 hit
(
'''			_ref_btn_hits.append({"rect": b.get_global_rect(), "ring": ring,
					"corner": cr, "ref": bref})''',
'''			# `rect` = 整块按钮（画悬停环用）；`hit` = 这一段文字自己的区间（命中用）。
			var bhit: Rect2 = bgr
			if m.get("rect") is Rect2:
				bhit = m["rect"]
			_ref_btn_hits.append({"rect": bgr, "hit": bhit, "ring": ring,
					"corner": cr, "ref": bref})'''
),
# 3d 命中检测用 hit
(
'''		if ref.is_empty():
			# R168：选项按钮上的提及（按钮整块都算命中区，好点）
			for hb: Dictionary in _ref_btn_hits:
				if hb["rect"].has_point(mp):
					ref = hb["ref"]
					break''',
'''		if ref.is_empty():
			# R168：选项按钮上的提及。R1010：命中区 = **那一段文字**（不再是整块按钮）——
			# 否则一个选项里有两条提及（「咒缚」+「代偿」）时永远只有第一条能点。
			for hb: Dictionary in _ref_btn_hits:
				if (hb.get("hit", hb["rect"]) as Rect2).has_point(mp):
					ref = hb["ref"]
					break'''
),
# 3e 演示锁定锚点用 hit
(
'''			for hb: Dictionary in _ref_btn_hits:
				if str(hb["ref"].get("name", "")) == _tip_demo:
					ref = hb["ref"]
					_tip_anchor = (hb["rect"] as Rect2).position + Vector2(0, 24)
					break''',
'''			for hb: Dictionary in _ref_btn_hits:
				if str(hb["ref"].get("name", "")) == _tip_demo:
					ref = hb["ref"]
					# R1010：锚点跟着**那一段文字**走（一个按钮里可能锁的是第二条提及）
					var dbr: Rect2 = hb.get("hit", hb["rect"])
					_tip_anchor = dbr.position + Vector2(0, 24)
					break'''
),
])

print("PATCHED")
