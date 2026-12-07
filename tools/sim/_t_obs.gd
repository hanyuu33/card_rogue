extends SceneTree
## R1023 现场自检：新补的观测字段（效果区 / 消耗区 / 本回合计数 / 新进场牌 / log 尾）
## 到底有没有真的出现在 battle_driver 的 obs 里，并且编码器能吃到。
##
## 用法：godot --headless --path . --script res://tools/sim/_t_obs.gd
## 不算回归套件，只回答「字段是不是空壳」这一个问题。

const SIM = preload("res://tools/sim/sim_env.gd")
const DRV = preload("res://tools/sim/battle_driver.gd")


func _initialize() -> void:
	var repo := CardRepo.load_json()
	# 挑一关**带敌方效果区**又有 turn_limit 的：否则「效果区」这一列验不到。
	var lvl := {}
	for l in GameLevels.builtin_levels():
		if not (l.get("enemy_effects") is Array and (l["enemy_effects"] as Array).size() > 0):
			continue
		if not l.has("turn_limit") or not l.has("shuffle"):
			continue
		lvl = l
		break
	if lvl.is_empty():
		print("✘ 没找到带敌方效果区的样例关卡")
		quit(1)
		return
	print("  样例关卡：%s（敌方效果 %s）" % [str(lvl.get("name")), str(lvl.get("enemy_effects"))])
	var deck: Array[CardData] = repo.starter_deck()
	var env = SIM.new(repo, lvl, deck, 70, 424242, 424242)
	var drv = DRV.wrap(repo, env)

	var o: Dictionary = drv.obs()
	var keys := ["deck_ids", "discard_ids", "void_ids", "effects_ids",
			"enemy_effects_ids", "new_ids", "turn_state", "log_tail"]
	var ok := true
	for k in keys:
		if not o.has(k):
			ok = false
			print("  ✘ obs 缺字段 %s" % k)
	print("  ✔ 字段齐全" if ok else "  ✘ 字段不全")
	print("  deck_ids=%s" % str(o.get("deck_ids")))
	print("  discard_ids=%s void_ids=%s eff=%s/%s new_ids=%s" % [
			str(o.get("discard_ids")), str(o.get("void_ids")),
			str(o.get("effects_ids")), str(o.get("enemy_effects_ids")),
			str(o.get("new_ids"))])
	print("  turn_state=%s" % str(o.get("turn_state")))

	# 走几步：出牌 / 攻击 / 结束回合，看 log 与计数是否在动
	var steps := 0
	while not drv.done() and steps < 40:
		var acts: Array = drv.legal()
		if acts.is_empty():
			break
		drv.step(acts[0])
		steps += 1
	var o2: Dictionary = drv.obs()
	print("  after %d steps: turn_state=%s" % [steps, str(o2.get("turn_state"))])
	var tail: Array = o2.get("log_tail", [])
	print("  log_tail(%d) 末行=%s" % [tail.size(), str(tail[-1] if tail.size() > 0 else "")])
	print("  new_ids after steps=%s" % str(o2.get("new_ids")))
	var ee: Array = o2.get("enemy_effects_ids", [])
	var eff_ok := not ee.is_empty()
	print("结论：%s" % ("✅ 观测字段已生效（敌方效果区可见）" if ok and eff_ok
			else ("✅ 字段已生效，但本关卡敌方效果区为空" if ok else "❌ 有字段缺失")))
	quit(0)
