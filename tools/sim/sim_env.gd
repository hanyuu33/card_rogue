class_name SimEnv
extends RefCounted
## R1000：无界面战斗环境 —— 把 battle_scene.load_level() 的装载流程抽出来，只留规则。
##
## 为什么要有这东西：
##   `game_engine.gd` 是**纯逻辑**（全文件 0 个 await / get_tree / Timer），敌方 AI 也在引擎里
##   （`ai_action_queue()` / `run_ai_unit()`）。battle_scene 只是「驱动器 + 演出」。
##   所以同一个引擎可以直接在 headless 里跑，不需要重写一份 Python —— 零规则偏差。
##   实测（bench.gd）：约 0.6 ms / 回合，26~29 场 / 秒。
##
## ⚠️ 与 battle_scene 的唯一差别：这里**不接** `engine.action` 信号（那是给演出用的）。
##    任何依赖 `action` 副作用的逻辑都不会执行 —— 规则本身不依赖它，但新加机制时要注意。
##
## 用法：
##     var env := SimEnv.new(repo, level, deck, hp, shuffle_seed, rng_seed)
##     env.engine.can_play_from_hand(i) / play_from_hand(i, cell) / attack(a, b) ...
##     env.drive_enemy()   # 把敌方回合走完（等价于 battle_scene._ai_step 的循环）

var repo: CardRepo
var level: Dictionary
var state: FieldState
var engine: GameEngine
var deck: Array[CardData] = []


func _init(repo_: CardRepo, lvl: Dictionary, deck_: Array[CardData], player_hp: int,
		shuffle_seed: int = 0, rng_seed: int = 0) -> void:
	repo = repo_
	level = lvl
	for c in deck_:
		deck.append(c)

	var srng := RandomNumberGenerator.new()
	srng.seed = shuffle_seed
	state = FieldState.new(deck, player_hp, GameLevels.enemy_hp_of(lvl),
			int(lvl["turn_limit"]), str(lvl["name"]), bool(lvl["shuffle"]), srng)
	state.max_hp_self = player_hp

	engine = GameEngine.new(state)
	# 与 battle_scene 同步：死亡 / 原生效果延后结算（headless 下由 drive_enemy 收尾）
	engine.defer_death_effects = true
	engine.defer_primal_effects = true
	if rng_seed != 0:
		engine.rng.seed = rng_seed
	engine.ai_enabled = bool(lvl["enemy_ai"])
	engine.self_relics = RunState.active_relics()
	engine.battle_kind = _battle_kind(lvl)
	engine.enemy_hp_infinite = bool(lvl.get("enemy_hp_infinite", false))
	engine.win_on_boss = int(lvl.get("win_on_boss", 0))

	_deploy_enemies()
	state.apply_extra_actions(GameEngine.SIDE_OPPONENT)
	engine.configure_growth(lvl.get("enemy_growth", {}))
	# 关卡有敌方单位 → 清场即胜（与 battle_scene 同口径）
	state.clear_win = not (lvl["enemy_units"] as Array).is_empty()
	_enable_enemy_effects()
	engine.apply_battle_start_relics(repo)
	engine.start_game(int(lvl["starting_hand"]))


## 复制 battle_scene.load_level() 里的敌方编成循环（逐行对齐，去 UI）
func _deploy_enemies() -> void:
	for e: Array in level["enemy_units"]:
		var card := CardData.new()
		var from_repo := repo.get_card(int(e[0]))
		if from_repo != null:
			card = from_repo
		else:
			card.id = int(e[0])
			card.card_name = str(e[1])
			card.kind = "盟友"
			card.cost = 1
			card.power = int(e[2])
			card.health = int(e[3])
			# 元组第 4 项是加成后的实际程，先减回基础值，加成统一由 with_unit_override 套
			card.attack_range = int(e[4]) - GameLevels.unit_range_bonus(e)
			card.move_speed = int(e[5])
		card = GameLevels.with_unit_override(card, e)
		card = RunState.scaled_enemy_card(card)
		state.place(card, e[6], GameEngine.SIDE_OPPONENT)


func _enable_enemy_effects() -> void:
	var cards: Array[CardData] = []
	for eid in level.get("enemy_effects", []):
		var ecard := repo.get_card(int(eid))
		if ecard != null:
			cards.append(ecard)
	engine.enable_enemy_effects(cards)


func _battle_kind(lvl: Dictionary) -> String:
	var t := int(lvl.get("tier", GameLevels.TIER_NORMAL_EASY))
	if t == GameLevels.TIER_BOSS:
		return "boss"
	if t == GameLevels.TIER_ELITE_EASY or t == GameLevels.TIER_ELITE_HARD:
		return "elite"
	return "normal"


# ---------------------------------------------------------------- 驱动

func is_over() -> bool:
	return engine.over


## 把敌方回合走完。返回实际执行了多少次单位行动。
func drive_enemy(max_units: int = 300) -> int:
	var n := 0
	while not engine.over and n < max_units:
		var q: Array = engine.ai_action_queue()
		if q.is_empty():
			engine.end_turn()
			return n
		engine.run_ai_unit(q[0])
		n += 1
	return n


## 敌方是否仍是当前行动方（用于外部循环判断）
func enemy_turn() -> bool:
	return engine.current_side == GameEngine.SIDE_OPPONENT and not engine.over


func hand_size() -> int:
	return state.hand.size()


func free_own_cell() -> Vector2i:
	for r in range(FieldState.BOARD_ROWS - 1, FieldState.BOARD_ROWS / 2 - 1, -1):
		for c in range(FieldState.BOARD_COLS):
			var v := Vector2i(r, c)
			if not state.board.has(v):
				return v
	return Vector2i(-1, -1)
