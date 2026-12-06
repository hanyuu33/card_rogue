extends SceneTree
## R1005 可行性探针：headless 下能不能实例化**真实事件场景**并枚举它的按钮？
##
## 为什么值得单独验：事件的效果全部写在 `event_scene.gd` 的选项闭包里（4227 行、
## 35 种子类型）。想在局外环境里「零偏差」地复刻事件，只有两条路：
##   ① 抄一份逻辑 → 必然漂移，而且每加一个事件就得同步一次；
##   ② 直接把真场景挂进 headless 的 SceneTree，点它自己的按钮 → 零偏差。
## 这个探针只验 ② 能不能跑起来（不写任何业务），跑得通就按 ② 做。
##
## ⚠️ 不能在 `_initialize` 里 `await process_frame`：那时候主循环还没开始跑，
##    等帧 = 永远不返回（整进程挂住，stdout 缓冲也一起丢掉，看起来像「无输出失败」）。
##    所以真正的活挪到第一帧的 `_process` 里。
##
## 启动：godot --headless --path . --script res://tools/sim/probe_scene.gd

const EVENT_SCENE := "res://scenes/event.tscn"

var _stage := 0


func _initialize() -> void:
	print("[probe] 启动")


func _process(_delta: float) -> bool:
	if _stage > 0:
		return false
	_stage = 1
	_run()
	return false


func _run() -> void:
	var repo := CardRepo.load_json()
	print("[probe] repo %s" % ("ok" if repo != null else "空"))
	RunState.reset()
	RunState.set_difficulty(0)
	RunState.start_run([], GameLayers.LAYER_DEFAULT, "", 123456789)
	print("[probe] 开局 ok 层=%d 地图格=%d 生命=%d/%d 金=%d"
			% [RunState.current_layer, RunState.map_cells.size(), RunState.hp,
					RunState.max_hp, RunState.gold])

	var picked := {}
	for c: Dictionary in RunState.map_cells:
		if str(c.get("type", "")) == "event":
			picked = c
			break
	if picked.is_empty():
		for c2: Dictionary in RunState.map_cells:
			if str(c2.get("type", "")) == "rest":
				picked = c2
				break
	print("[probe] 样本 type=%s kind=%s"
			% [picked.get("type", "-"), picked.get("event_kind", "-")])
	RunState.pending_node = picked

	var ps = load(EVENT_SCENE)
	print("[probe] 场景资源 %s" % ("ok" if ps != null else "载入失败"))
	if ps == null:
		quit(0)
		return
	var inst = ps.instantiate()
	print("[probe] 实例化 %s" % ("ok" if inst != null else "失败"))
	root.add_child(inst)

	var btns := []
	_collect_buttons(inst, btns)
	print("[probe] 按钮 %d 个" % btns.size())
	for n in btns:
		print("   · %s" % n)
	print("[probe] DONE")
	quit(0)


func _collect_buttons(n: Node, out: Array) -> void:
	if n is Button:
		var b := n as Button
		out.append("%s | %s | vis=%s dis=%s" % [b.name, b.text, str(b.visible), str(b.disabled)])
	for ch in n.get_children():
		_collect_buttons(ch, out)
