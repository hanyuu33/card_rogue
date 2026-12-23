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
	print("AI_COORD === 结束：%d 通过 / %d 失败 ===" % [passed, failures])
	quit(failures)
