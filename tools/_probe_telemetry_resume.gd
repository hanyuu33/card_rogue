extends SceneTree
## R1046 探针：续档局的事件流能不能落盘。
##
## 背景：2026-12-07 实测本机 1748 条 run_start 只配 30 条 run_end（98% 缺），
## 而 profile.json 记着 3 次通关 —— 续档进来的局，Telemetry._run 是空串，
## offer/pick/battle/run_end 全被守卫挡掉，玩家的真实通关在事件流里是隐形的。
##
## 本探针断言四件事：
##   1. 新局（begin_run）收尾照旧，`run_end` 不带 `resumed`；
##   2. 续档局（resume_run）能落 `run_resume`，且后续 `battle` / `run_end` 都不再丢；
##   3. 续档局的 `run_end` 带 `resumed: true` / `secs_partial: true`（分析端才不会误用）；
##   4. `resume_run` 幂等：同一进程里第二次调用不新增行。
##
## 跑法（必须带 --telemetry，否则 _on() 在开发版下为假、一行都不写）：
##   godot --headless --path . --script res://tools/_probe_telemetry_resume.gd -- --telemetry

var _ok := 0
var _bad := 0


func _check(name: String, cond: bool, extra := "") -> void:
	if cond:
		_ok += 1
		print("  [OK] ", name, " ", extra)
	else:
		_bad += 1
		print("  [BAD] ", name, " ", extra)


func _initialize() -> void:
	var p := "user://_probe_tel.jsonl"
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Telemetry.set_test_mode(false)
	Telemetry._path = p
	print("telemetry_enabled=", Telemetry.is_enabled())

	# 1) 普通新局
	Telemetry.begin_run(111, "森林精魄", 0, 0)
	Telemetry.end_run(true, {"cls": "森林精魄", "diff": 0})

	# 2) 续档局：补登记上下文（连调两次验幂等）→ 一场战斗 → 收尾
	Telemetry.resume_run(222, "森林精魄", 13, 2)
	Telemetry.resume_run(222, "森林精魄", 13, 2)
	Telemetry.note_battle_start({"key": "boss_x", "name": "鸭之暗面", "tier": 4,
			"enemy_units": [[9001, 1]]}, 120, 120, 20, 3)
	Telemetry.note_battle_end(true, {"turns": 9, "hp1": 40, "dmg_in": 80})
	Telemetry.end_run(true, {"cls": "森林精魄", "diff": 13})

	var lines: Array = []
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		print("[BAD] 文件没生成")
		quit(1)
		return
	while not f.eof_reached():
		var l := f.get_line().strip_edges()
		if l != "":
			lines.append(l)
	f.close()

	var evs: Array = []
	for l: String in lines:
		var v: Variant = JSON.parse_string(l)
		if v is Dictionary:
			evs.append(v)
	print("lines=", evs.size())
	for e: Dictionary in evs:
		print("   ", JSON.stringify(e))

	var kinds: Array = []
	for e: Dictionary in evs:
		kinds.append(str(e.get("ev", "")))
	_check("事件序列", kinds == ["run_start", "run_end", "run_resume", "battle", "run_end"],
			str(kinds))

	var first_end: Dictionary = evs[1] if evs.size() > 1 else {}
	_check("新局 run_end 不带 resumed", not bool(first_end.get("resumed", false)))

	var resume_ev: Dictionary = evs[2] if evs.size() > 2 else {}
	_check("run_resume 记了 seed/diff", int(resume_ev.get("seed", 0)) == 222
			and int(resume_ev.get("diff", -1)) == 13)

	var bat: Dictionary = evs[3] if evs.size() > 3 else {}
	_check("续档后的 battle 落盘", str(bat.get("ev", "")) == "battle"
			and str(bat.get("name", "")) == "鸭之暗面" and bool(bat.get("win", false)))
	_check("battle 的 layer 来自 resume_run", int(bat.get("layer", -1)) == 3)

	var last: Dictionary = evs[4] if evs.size() > 4 else {}
	_check("续档 run_end 带 resumed", bool(last.get("resumed", false))
			and bool(last.get("secs_partial", false)))
	_check("续档 run_end 记下 win/layer", bool(last.get("win", false))
			and int(last.get("layer", 0)) == 3)
	_check("resume_run 幂等（没多写行）", evs.size() == 5)

	print("PROBE %s ok=%d bad=%d" % ["PASS" if _bad == 0 else "FAIL", _ok, _bad])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	quit(0 if _bad == 0 else 1)
