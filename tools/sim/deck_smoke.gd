extends SceneTree
## R1032 单元验证：卡组选卡页（篝火「添加柴火」/ 事件「遗忘之泉」）为什么成交不了。
##
## 现场（`probe_death_trace` + `--verbose`，10 局里 1 局）：
##   连续 12 次出现**一模一样的 15 张卡列表**（木栅栏×5、攻击×5…），点哪张都不删，
##   12 次后撞「原地空转」熔断，整局直接判死。
##
## 猜疑点（逐个验）：
##   ① `deck_edit_scene._apply(pick)` 的 `pick` 是**卡组下标**，而 `run_env._deck_opts`
##      过滤掉不可删的卡之后仍用 `di` 当 id —— 两边下标是否同源？
##   ② `_is_remove_mode()` 与 `_mode()` 是否一致（`run_env` 用前者过滤、`_apply` 用后者分支）；
##   ③ `RunState.deck_deletable(i)` 对「木栅栏 / 攻击」这些基础卡是不是 false。
##
## 用法：godot --headless --path . --script res://tools/sim/deck_smoke.gd

var _fails := 0


func _ok(cond: bool, msg: String) -> void:
	if cond:
		print("  ✔ %s" % msg)
	else:
		_fails += 1
		print("  ✘ %s" % msg)


func _initialize() -> void:
	_main()


func _main() -> void:
	await process_frame
	print("=== 卡组选卡页 smoke ===")
	RunState.reset()
	RunState.set_difficulty(0)
	RunState.start_run([], GameLayers.LAYER_DEFAULT, "", 424242)
	# 起手卡组里本来就有 木栅栏×5 / 攻击×5 / 树人×2（trace 里那 15 张的来源）
	print("  卡组 %d 张：%s" % [RunState.deck_ids.size(), str(RunState.deck_ids)])

	# 篝火「添加柴火」走的就是这条待办
	RunState.pending_deck_edit = "delete"

	var ps: PackedScene = load("res://scenes/deck_edit.tscn")
	if ps == null:
		print("✘ 载入 deck_edit.tscn 失败")
		quit(1)
		return
	var sc = ps.instantiate()
	get_root().add_child(sc)
	await process_frame

	var cards: Array = sc.get("_cards")
	print("  [diag] mode=%s remove_mode=%s pending=%r cards=%d deck=%d"
			% [str(sc.call("_mode")), str(sc.call("_is_remove_mode")),
			RunState.pending_deck_edit, cards.size(), RunState.deck_ids.size()])

	_ok(cards.size() == RunState.deck_ids.size(),
		"场景 _cards 与 RunState.deck_ids 等长（下标同源）")

	# ── ① 逐张问「能不能删」，与 `run_env._deck_opts` 的过滤条件一致 ──
	var deletable := 0
	for i in cards.size():
		if RunState.deck_deletable(i):
			deletable += 1
		else:
			print("    第 %d 张（id=%d）不可删：%s"
					% [i, int(cards[i]), str(RunState.remove_block_reason(i))])
	print("  可删 %d / %d" % [deletable, cards.size()])
	_ok(deletable > 0, "至少有一张能删（否则这条待办必然空转）")

	# ── ② 真按第一张能删的卡成交 ──
	var target := -1
	for i in cards.size():
		if RunState.deck_deletable(i):
			target = i
			break
	_ok(target >= 0, "找得到可删下标")
	if target < 0:
		quit(1)
		return
	var n0: int = RunState.deck_ids.size()
	var ids0: Array = RunState.deck_ids.duplicate()
	sc.call("_apply", target)
	await process_frame
	var n1: int = RunState.deck_ids.size()
	print("  _apply(%d) → 卡组 %d→%d，result=%r" % [target, n0, n1, str(sc.get("_result"))])
	_ok(n1 == n0 - 1, "卡组张数 -1")

	# ── ③ 最要紧的一条：不可删的卡必须**从选项里消失**，
	#    否则「点了不生效」就是零变化动作（商店那三个坑的同一种病） ──
	var blocked := -1
	for i in ids0.size():
		if not RunState.deck_deletable(i):
			blocked = i
			break
	if blocked < 0:
		print("  （本卡组所有卡都能删，跳过灰卡项检查）")
	else:
		_ok(not RunState.deck_deletable(blocked), "存在不可删的卡（灰卡）")
		print("  提示：卡组页的灰卡必须由调用方过滤 —— `_apply` 只会弹一句理由然后返回，"
				+ "不成交、不改状态。")

	# ── ④ 鸭血（duplicate）：`_apply(pick)` **没有这个分支**，
	#    真场景是「点卡选中 → 点确定」→ `_on_confirm()` → `_apply_duplicate()`。
	#    整局仿真器原来无条件调 `_apply`，于是这一页点哪张都什么也不发生（12 次→空转）。──
	RunState.pending_deck_edit = ""
	RunState.pending_relic = 6024          # 鸭血
	var sc2 = ps.instantiate()
	get_root().add_child(sc2)
	await process_frame
	_ok(str(sc2.call("_mode")) == "duplicate", "pending_relic=6024 → mode=duplicate")
	var m0: int = RunState.deck_ids.size()
	sc2.call("_apply", 0)                   # 旧路径：什么都不做
	await process_frame
	_ok(RunState.deck_ids.size() == m0, "旧路径 `_apply(0)` 确实什么也不做（复现原缺陷）")
	# ⚠️ `_apply` 走 else 分支时也会把 `_done` 置 true（只是没干别的）——
	#    同一个场景再调 `_on_confirm()` 会被 `if _done: return` 直接挡掉。
	#    必须换一个**干净场景**才能测「选中 → 确定」。
	var sc3 = ps.instantiate()
	get_root().add_child(sc3)
	await process_frame
	_ok(str(sc3.call("_mode")) == "duplicate", "干净场景 mode=duplicate")
	sc3.call("_toggle_sel", 0)
	print("  选中 %d 张，limit=%d" % [(sc3.get("_sel") as Array).size(),
			int(sc3.call("_limit"))])
	sc3.call("_on_confirm")
	await process_frame
	print("  鸭血：卡组 %d→%d，done=%s，result=%s"
			% [m0, RunState.deck_ids.size(), str(sc3.get("_done")),
			str(sc3.get("_result"))])
	_ok(RunState.deck_ids.size() == m0 + 1, "「选中 → 确定」复制成功（卡组 +1）")

	print("=== 失败 %d 项 ===" % _fails)
	quit(1 if _fails > 0 else 0)
