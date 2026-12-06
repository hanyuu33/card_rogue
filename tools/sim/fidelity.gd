extends SceneTree
## R1000：保真度对拍 —— headless 构造 vs 真游戏（桥接读数）是否逐项一致
##
## 比对的是**与随机无关**的部分：关卡敌人编成（名字 / 格子 / 血量 / 攻击）。
## 手牌顺序取决于战斗种子，这一轮不比（种子在真游戏里由 RunState.next_battle_seed() 派生）。
##
## 真游戏实测值（/json, 使魔鸭群 @ n24, 我方 70 血）：
##   使魔鸭子 (0,1) 15/4 · 爆炎鸭 (2,0) 3/5 · 鸭子骑士 (2,1) 30/3 · 爆炎鸭 (2,2) 3/5

const SIM = preload("res://tools/sim/sim_env.gd")


func _initialize() -> void:
	var repo := CardRepo.load_json()
	var lvl := {}
	for l in GameLevels.builtin_levels():
		if "爆炎" in str(l["name"]):
			lvl = l
			break
	if lvl.is_empty():
		print("未找到使魔鸭群关卡"); quit(1); return
	print("[对拍] 关卡：%s（tier=%d, 敌HP=%d）" % [lvl["name"], lvl["tier"], GameLevels.enemy_hp_of(lvl)])

	var deck: Array[CardData] = repo.starter_deck()
	var env = SIM.new(repo, lvl, deck, 70, 12345, 12345)
	var st = env.state

	var got := []
	for cell in st.board:
		var p = st.board[cell]
		if p.owner == GameEngine.SIDE_OPPONENT:
			got.append([p.card.card_name, [cell.x, cell.y], p.health, p.effective_power()])
	got.sort()

	var want := [
		["使魔鸭子", [0, 1], 15, 4],
		["爆炎鸭", [2, 0], 3, 5],
		["鸭子骑士", [2, 1], 30, 3],
		["爆炎鸭", [2, 2], 3, 5],
	]
	want.sort()

	print("[对拍] headless 编成：")
	for g in got:
		print("   %s" % str(g))
	print("[对拍] 真游戏编成：")
	for w in want:
		print("   %s" % str(w))

	var same := str(got) == str(want)
	print("\n[对拍] 结论：%s" % ("✅ 完全一致（规则同源）" if same else "❌ 有偏差，装载流程需修"))
	print("[对拍] 我方 HP=%d  敌方 HP=%d  手牌 %d 张：%s" % [
		st.hp_self, st.hp_opponent, st.hand.size(), str(_names(st))])
	quit(0 if same else 2)


func _names(st: FieldState) -> Array:
	var o := []
	for c in st.hand:
		o.append(c.card_name)
	return o
