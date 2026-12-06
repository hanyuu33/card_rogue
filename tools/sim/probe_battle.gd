extends SceneTree
## R1005 探针 4：整局环境里的战斗为什么「几步就输」？
##
## 怀疑点：`BattleDriver.step()` 一直返回 `ok:false`（动作被拒），循环空转 4000 次
## 后被我当成「没打完 = 输」。这个探针把一局战斗逐步打印出来，看真实情况。
##
## 启动：godot --headless --path . --script res://tools/sim/probe_battle.gd

const DRIVER = preload("res://tools/sim/battle_driver.gd")

var _stage := 0


func _initialize() -> void:
	print("[pb] 启动")


func _process(_d: float) -> bool:
	if _stage > 0:
		return false
	_stage = 1
	_run()
	return false


func _run() -> void:
	var repo := CardRepo.load_json()
	RunState.set_records_test_mode()
	ProfileData.set_test_mode()
	RunState.reset()
	RunState.set_difficulty(0)
	RunState.start_run([], GameLayers.LAYER_DEFAULT, "", 500000)
	print("[pb] hp=%d/%d deck=%d" % [RunState.hp, RunState.max_hp, RunState.deck_ids.size()])

	# 取一张普通关：走 RogueMap 找到第一张 battle 格
	var cell := {}
	for c: Dictionary in RunState.map_cells:
		if str(c.get("type", "")) == "battle":
			cell = c
			break
	RunState.pending_node = cell
	var lvl: Dictionary = RunState.next_level(cell)
	print("[pb] 关卡 %s tier=%d" % [str(lvl.get("name", "?")), int(lvl.get("tier", -1))])

	var deck := RunState.build_deck(repo)
	var seed_v := RunState.next_battle_seed()
	var d = DRIVER.new_from_run(repo, lvl, deck, RunState.hp, RunState.max_hp, seed_v)
	print("[pb] 开局 hp=%d/%d hand=%d 敌兵=%d"
			% [d.env.state.hp_self, d.env.state.max_hp_self,
					d.env.state.hand.size(), d.env.state.board.size()])

	var bad := 0
	var n := 0
	while not d.done() and n < 400:
		n += 1
		var acts: Array = d.legal()
		if acts.is_empty():
			print("[pb] 第 %d 步：合法动作为空！over=%s result=%s"
					% [n, str(d.env.engine.over), str(d.env.engine.result)])
			break
		var a: Array = acts[0]
		var r: Dictionary = d.step(a)
		if not bool(r.get("ok", true)):
			bad += 1
			if bad <= 5:
				print("[pb] 第 %d 步被拒：%s -> %s" % [n, str(a), str(r.get("err", ""))])
		if n <= 12 or bad <= 3:
			print("[pb] %2d %-28s hp=%d/%d 敌=%d 手=%d 回合=%d ok=%s"
					% [n, str(a), d.env.state.hp_self, d.env.state.max_hp_self,
							d.env.state.hp_opponent, d.env.state.hand.size(),
							d.env.engine.turn_number, str(r.get("ok", true))])
	print("[pb] 结束：步=%d 被拒=%d over=%s result=%s hp=%d"
			% [n, bad, str(d.env.engine.over), str(d.env.engine.result), d.env.state.hp_self])
	print("[pb] DONE")
	quit(0)


func _quit_after(_n: int) -> void:
	pass
