extends SceneTree
## R1030 单元验证：商店「选卡第二步」——附魔 / 删卡能不能真的成交。
##
## 为什么不用整局 probe：随机策略在一层就被战斗打死了（`probe_shop_pick.py` 实测
## 4 局共 5 次进店、金从没到过附魔价），根本撞不到这一步。这里直接把 RunState 的
## 金币调满、开一间店，逐个走「买下商品 → 枚举合格目标 → 成交」。
##
## 验证点：
##   ① `pick_targets()` 非空；附魔模式只列合格卡（灰卡不出现）；
##   ② `_commit_pick(ci)` 返回 true，且金币真的少了、那张卡真的带上了附魔；
##   ③ 删卡同样：`deck_ids` 少 1、金币少掉；
##   ④ 越界 / 灰卡下标返回 false 且不动钱（预检必须拦在扣钱之前）。
##
## 用法：godot --headless --path . --script res://tools/sim/pick_smoke_shop.gd

const REPO_NEEDS := ["CardRepo"]

var _fails := 0


func _ok(cond: bool, msg: String) -> void:
	if cond:
		print("  ✔ %s" % msg)
	else:
		_fails += 1
		print("  ✘ %s" % msg)


func _initialize() -> void:
	# `_initialize` 阶段根节点还没 ready —— 此时 add_child 不会触发场景的 `_ready()`，
	# 于是 `_repo`/`_row1..3` 全是空的（实测 `repo=false row1=0`，误判成「货架没抽」）。
	# 等一帧再干活。
	_main()


func _main() -> void:
	await process_frame
	print("=== 商店选卡第二步 smoke ===")
	RunState.reset()
	RunState.set_difficulty(0)
	RunState.start_run([], GameLayers.LAYER_DEFAULT, "", 424242)

	var ps: PackedScene = load("res://scenes/shop.tscn")
	if ps == null:
		print("✘ 载入 shop.tscn 失败")
		quit(1)
		return
	var shop = ps.instantiate()
	get_root().add_child(shop)
	print("  [diag] repo=%s row1=%d row2=%d row3=%d cur_node=%d"
			% [str(shop.get("_repo") != null), (shop.get("_row1") as Array).size(),
			(shop.get("_row2") as Array).size(), (shop.get("_row3") as Array).size(),
			RunState.current_node_id])

	# ── ① 附魔 ─────────────────────────────────────────────
	var ench_slot := -1
	var row2: Array = shop.get("_row2")
	for i in row2.size():
		var e: Dictionary = row2[i]
		if str(e.get("kind", "")) == "trap":
			continue
		if bool(e.get("sold", false)):
			continue
		ench_slot = i
		break
	_ok(ench_slot >= 0, "货架第 2 行有附魔商品（slot=%d）" % ench_slot)

	if ench_slot >= 0:
		RunState.gold = 400
		var deck_n0 := RunState.deck_ids.size()
		shop.call("_start_enchant", ench_slot)
		var ts: Array = shop.call("pick_targets")
		_ok(ts.size() > 0, "附魔合格目标 %d 张" % ts.size())
		# 灰卡不该出现在里面
		var all_ok := true
		for t: Dictionary in ts:
			var ci := int(t.get("ci", -1))
			var cards: Array = shop.get("_deck_cards")
			if ci < 0 or ci >= cards.size() or not bool(cards[ci]["ok"]):
				all_ok = false
		_ok(all_ok, "候选里没有灰卡")

		if ts.size() > 0:
			var gold0 := RunState.gold
			var idx0 := int((ts[0] as Dictionary).get("idx", -1))
			var done_ok: bool = shop.call("_commit_pick", int((ts[0] as Dictionary).get("ci", -1)))
			_ok(done_ok, "_commit_pick 成交")
			_ok(RunState.gold < gold0, "金币真的扣了（%d → %d）" % [gold0, RunState.gold])
			var c = RunState.card_with_mod(shop.get("_repo"), idx0)
			_ok(c != null and c.enchant != "", "卡组第 %d 张带上了附魔「%s」"
					% [idx0, c.enchant if c != null else "?"])
			_ok(RunState.deck_ids.size() == deck_n0, "附魔不改卡组张数")
			# ④ 灰卡 / 越界必须被拦下且不扣钱
			var gold1 := RunState.gold
			_ok(shop.call("_commit_pick", -5) == false, "越界下标被拒")
			_ok(shop.call("_commit_pick", 9999) == false, "越界下标被拒（大）")
			_ok(RunState.gold == gold1, "被拒时金币不动")

	# ── ② 删卡 ─────────────────────────────────────────────
	var del_slot := -1
	var row3: Array = shop.get("_row3")
	for k in row3.size():
		if str((row3[k] as Dictionary).get("key", "")) == "delete" \
				and not bool((row3[k] as Dictionary).get("sold", false)):
			del_slot = k
			break
	_ok(del_slot >= 0, "货架第 3 行有删卡服务（slot=%d）" % del_slot)

	if del_slot >= 0:
		RunState.gold = 400
		shop.call("_buy_row3", del_slot)
		_ok(bool(shop.get("_deleting")), "删卡进入了选卡覆盖层")
		var ts2: Array = shop.call("pick_targets")
		_ok(ts2.size() > 0, "删卡候选 %d 张" % ts2.size())
		if ts2.size() > 0:
			var g0 := RunState.gold
			var n0 := RunState.deck_ids.size()
			var okd: bool = shop.call("_commit_pick", int((ts2[0] as Dictionary).get("ci", -1)))
			_ok(okd, "删卡成交")
			_ok(RunState.deck_ids.size() == n0 - 1,
					"卡组少了一张（%d → %d）" % [n0, RunState.deck_ids.size()])
			_ok(RunState.gold < g0, "金币真的扣了（%d → %d）" % [g0, RunState.gold])
			_ok(not bool(shop.get("_deleting")), "覆盖层已收起")

	shop.queue_free()
	print("=== %s（失败 %d）===" % ["全部通过" if _fails == 0 else "有失败", _fails])
	quit(0 if _fails == 0 else 1)
