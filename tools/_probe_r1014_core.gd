extends SceneTree
## R1014 探针：**契约核心的献祭数值**与**木栅栏叠栅栏**在难度削弱档下的实际取值。
## 目的：确认「界面写 +4、结算却 +5」的真因是「读了卡库原型」，且木栅栏一侧是否同病。
## 用法：godot --headless --path . --script res://tools/_probe_r1014_core.gd

var _repo: CardRepo


func _core_case(diff: int, ids: Array[int], src_idx: int, dst_idx: int) -> void:
	RunState.difficulty = diff
	RunState.deck_ids = ids.duplicate()
	RunState.deck_mods = []
	RunState.ensure_deck_mods()
	var proto := GameEngine.spell_first_hit(_repo.get_card(int(ids[src_idx])))
	var face := GameEngine.spell_first_hit(RunState.card_with_mod(_repo, src_idx))
	var res := RunState.core_contract_apply(_repo, src_idx, dst_idx)
	var dst := RunState.card_with_mod(_repo, dst_idx - 1)   # 祭品删掉后下标前移
	print("  难度 %d：卡库原型第一段 %d / 卡面(实例) %d / 结算 dmg %d / 附魔 power %d"
			% [diff, proto, face, int(res.get("dmg", -1)),
			dst.power if dst != null else -999])


func _fence_case(diff: int) -> void:
	## 真实路径：`build_deck()` 出自卡组实例 → 两张叠起来，上限相加。
	RunState.difficulty = diff
	RunState.deck_ids = [8001, 8001, 8002]
	RunState.deck_mods = []
	RunState.ensure_deck_mods()
	var deck: Array[CardData] = RunState.build_deck(_repo)
	var eng := GameEngine.new(FieldState.new(deck, 20, 20, -1, "探针", false))
	eng.ai_enabled = false
	eng.self_relics = [6021]
	eng.start_game()
	var hand_hp := deck[0].health
	var p: Placement = eng.state.place(deck[1], Vector2i(4, 1), GameEngine.SIDE_SELF)
	eng.state.hand = [deck[2]]
	eng.state.hand.append(deck[0])
	eng.state.energy = 9
	var before := p.card.health
	eng.play_from_hand(1, Vector2i(4, 1))
	print("  难度 %d：卡组里木栅栏 %d 血（原型 %d）/ 场上 %d + 手牌 %d → 合并后 %d/%d"
			% [diff, hand_hp, _repo.get_card(8001).health, before, hand_hp,
			p.health, p.card.health])


func _init() -> void:
	RunSave.set_test_mode()
	_repo = CardRepo.load_json()
	print("=== A：契约核心（祭品 攻击 8002 / 接收 攻击 8002）===")
	_core_case(0, [8001, 8002, 8002], 1, 2)
	_core_case(4, [8001, 8002, 8002], 1, 2)
	_core_case(5, [8001, 8002, 8002], 1, 2)
	_core_case(13, [8001, 8002, 8002], 1, 2)

	print("\n=== B：木栅栏叠栅栏（栅栏修复术 6021）===")
	_fence_case(0)
	_fence_case(5)
	_fence_case(13)

	RunState.difficulty = 0
	RunState.deck_ids = []
	RunState.deck_mods = []
	quit()
