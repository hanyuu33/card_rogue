extends SceneTree
## R1082 敌方 AI 协调回归（由第 11 项 AI 优化的专项测试转正）：
##   ① 击杀收益持有者遇到「能一击打死」的目标时排到队列最前（让刀）；
##   ② 打死目标确实记到它名下（鸭子骑士 +2 永久攻）；
##   ③ 同场景但只能打残（5 血）时，先由不持有收益的同伴垫到 1 血、持有者再收尾；
##   ④ 持有者已横置 → 不把残血目标留给它，同伴直接击杀；
##   ⑤ 目标带护甲导致看似能杀、实际打不死 → `_ai_finisher_target` 返回 null。
## 只用真实卡与引擎结算，不 mock；失败返回非零退出码。

const F = GameEngine.SIDE_OPPONENT
const K = Vector2i(1, 0)   # 鸭子骑士 9001（击杀收益持有者）
const H = Vector2i(2, 1)   # 使魔鸭子 9009（无击杀收益的同伴）
const T = Vector2i(2, 0)   # 目标：玩家侧单位 8003
var repo = CardRepo.load_json()
var failures = 0
var passed = 0


func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if ok:
		passed += 1
	else:
		failures += 1


func scenario(hp: int) -> GameEngine:
	var s = FieldState.new()
	var e = GameEngine.new(s)
	e.current_side = F
	e.ai_enabled = true
	e.rng.seed = 47
	s.place(repo.get_card(9001), K, F)
	s.place(repo.get_card(9009), H, F)
	s.place(repo.get_card(8003), T, GameEngine.SIDE_SELF)
	s.unit_at(T).health = hp
	return e


func _solo(id: int, cell: Vector2i) -> GameEngine:
	var e := GameEngine.new(FieldState.new())
	e.current_side = F
	e.ai_enabled = true
	e.rng.seed = 47
	e.state.place(repo.get_card(id), cell, F)
	return e


func _movement_checks() -> void:
	var src := Vector2i(1, 1)
	var e := _solo(9014, src)
	var dragon := e.state.unit_at(src)
	dragon.speed_cap = 1
	# 左右都能侧移，但左、中两路的玩家后排没有直击空位。
	e.state.place(repo.get_card(8001), Vector2i(2, 1), F)
	for col in [0, 1]:
		e.state.place(repo.get_card(8001), Vector2i(5, col), GameEngine.SIDE_SELF)
	# 只有右侧可以接近空后排，但该位置挡住了待行动的队友。侧移兜底也应让路。
	e.state.place(repo.get_card(9009), Vector2i(0, 2), F)
	check(e._ai_ranged_step(src, dragon) == null, "fallback sidestep leaves the ally lane open")
	e.state.unit_at(Vector2i(0, 2)).tapped = true
	check(e._ai_ranged_step(src, dragon) == Vector2i(1, 2), "tapped ally no longer needs the lane")

	e.run_ai_unit(src)
	check(e.state.unit_at(Vector2i(1, 2)) == dragon, "ranged unit heads toward the open back-row lane")

	# 落点还是空格时也要用行动者锻造后的射程。封锁格不能被当成可达射击位。
	src = Vector2i(2, 1)
	e = _solo(9009, src)
	var forged := e.state.unit_at(src)
	forged.speed_cap = 1
	forged.forge_range = 1
	check(e._ai_can_press_hp(src, forged) and e._ai_hp_distances(forged).get(src) == 1,
			"forged range applies to a future firing position")
	e.state.seal_cell(Vector2i(3, 1), 1)
	check(not e._ai_can_press_hp(src, forged) and e._ai_hp_distances(forged).get(src) == 2,
			"sealed firing position requires a detour")

	src = Vector2i(3, 1)
	var target := Vector2i(3, 0)
	e = _solo(9009, src)
	e.state.place(repo.get_card(8003), target, GameEngine.SIDE_SELF)
	e.state.trap_fields[Vector2i(4, 1)] = 7015
	e.run_ai_unit(src)
	check(e.state.unit_at(src) != null and e.state.trap_fields.is_empty()
			and e.state.unit_at(target).health == 4, "puffer rebound attacks from actual landing cell")
	e = _solo(9009, src)
	var duck := e.state.unit_at(src)
	duck.acts_left = 2
	e.state.trap_fields[Vector2i(4, 1)] = 7015
	e.run_ai_unit(src)
	check(not duck.tapped and duck.acts_left == 1 and e.state.unit_at(src) == duck,
			"rebound without target spends only one action")
	e = _solo(9009, src)
	e.state.unit_at(src).rooted = 1
	e.state.place(repo.get_card(8003), target, GameEngine.SIDE_SELF)
	e.run_ai_unit(src)
	check(e.state.unit_at(src).tapped and e.state.unit_at(target).health == 4,
			"rooted unit attacks instead of attempting a move")


func _initialize() -> void:
	var e = scenario(3)
	check(e.ai_action_queue()[0] == K, "knight before lethal helper")
	e.run_ai_unit(e.ai_action_queue()[0])
	check(e.state.unit_at(K).atk_buff == GameEngine.KNIGHT_KILL_BUFF, "knight credited")
	e = scenario(5)
	check(e.ai_action_queue()[0] == H, "nonlethal helper first")
	e.run_ai_unit(H)
	check(e.state.unit_at(T) != null and e.state.unit_at(T).health == 1, "leave one hp")
	e.run_ai_unit(K)
	check(e.state.unit_at(K).atk_buff == GameEngine.KNIGHT_KILL_BUFF, "second hit credited")
	e = scenario(3)
	e.state.unit_at(K).tapped = true
	e.run_ai_unit(H)
	check(e.state.unit_at(T) == null, "do not reserve for tapped ally")
	e = scenario(3)
	e.state.unit_at(T).armor = 3
	check(e._ai_finisher_target(K, e.state.unit_at(K)) == null, "armor prevents false lethal")
	e = scenario(5)
	e.state.unit_at(T).armor = 2
	check(e._ai_setup_target(H, e.state.unit_at(H)) == T and e.state.unit_at(T).armor == 2,
			"one shared armor pool for two hits, no mutation during preview")
	e.run_ai_unit(e.ai_action_queue()[0])
	e.run_ai_unit(e.ai_action_queue()[0])
	check(e.state.unit_at(K).atk_buff == GameEngine.KNIGHT_KILL_BUFF, "armor break into knight kill")
	e = scenario(5)
	e.state.unit_at(T).armor = 3
	check(e._ai_setup_target(H, e.state.unit_at(H)) == null, "combined damage insufficient against armor")
	e = scenario(1)
	e.state.unit_at(T).first_hit_shield = true
	var open := Vector2i(2, 2)
	e.state.place(repo.get_card(8003), open, GameEngine.SIDE_SELF)
	var candidates: Array[Vector2i] = [T, open]
	check(e._ai_pick_card_target(candidates, e.state.unit_at(H)) == open, "prefer a damaging hit to a shielded decoy")
	_movement_checks()
	print("AI_COORD === 结束：%d 通过 / %d 失败 ===" % [passed, failures])
	quit(failures)
