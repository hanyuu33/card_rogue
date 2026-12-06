extends SceneTree
## R1010 探针：① 幽深回响 9002 的表现事件（seg / deep_echo）；② 按钮提及几何布局。


func _init() -> void:
	var repo := CardRepo.load_json()

	print("=========== ① 幽深回响 9002 ===========")
	var st := FieldState.new([], 30, 30, -1, "测试", false)
	var eng := GameEngine.new(st)
	eng.ai_enabled = false
	eng.start_game(1)
	var bag := CardData.new()
	bag.id = 9405
	bag.card_name = "沙包甲"
	bag.kind = "盟友"
	bag.cost = 0
	bag.power = 0
	bag.health = 60
	bag.attack_range = 5
	bag.move_speed = 5
	st.place(bag, Vector2i(1, 0), GameEngine.SIDE_OPPONENT)
	st.effects.append(repo.get_card(9002))
	st.effects.append(repo.get_card(9002))

	var log: Array = []
	eng.action.connect(func(kind: String, data: Dictionary) -> void:
		if kind == "fx_impact" or kind == "echo" or kind == "deep_echo":
			log.append([kind, data]))

	eng.end_turn()
	eng.end_turn()

	print("表现事件条数：", log.size())
	for row: Array in log:
		print("  ", row[0], " → ", row[1])

	print("=========== ② 按钮提及几何 ===========")
	var ES := load("res://scripts/event_scene.gd")
	var lay: Array = ES.btn_mention_layout("订立契约（「咒缚」+ 一张「代偿」）",
			Rect2(100, 200, 600, 44), ThemeDB.fallback_font, 16,
			HORIZONTAL_ALIGNMENT_CENTER)
	print("片段数：", lay.size())
	for row: Dictionary in lay:
		print("  ", row["name"], " kind=", row["kind"], " id=", row["id"],
				" tagged=", row["tagged"], " rect=", row["rect"])
	if lay.size() == 2:
		var r0: Rect2 = lay[0]["rect"]
		var r1: Rect2 = lay[1]["rect"]
		print("  两段不重叠：", r1.position.x >= r0.end.x - 0.01)
		print("  都在按钮内：", r0.position.x >= 100.0 and r1.end.x <= 700.0 + 0.01)
	quit()
