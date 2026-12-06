extends SceneTree
## R1005 探针 2：在 `--script` 模式下，`SceneFx.goto()` 到底会不会真的换场景？
##
## 关心这件事的原因：局外环境要点「真实事件场景」的按钮。按钮按下后场景会调用
## `SceneFx.goto(next)`；如果它真把下一个场景实例化进 root，那么每次事件决策都会
## 顺带装载一次 map / battle（battle.tscn 两万行），既慢又可能改 RunState。
##
## 三种可能，探针要给出答案：
##   ① 换场景成功 → 我在下一帧把 current_scene 释放掉即可（成本 = 一次实例化）；
##   ② 没有 current_scene 时换场景静默失败 → 最理想，什么都不用做；
##   ③ 走动画路径（SceneFx 实例 phase=1）→ 只要及时 free 掉那个实例，就永远不会换。
##
## 启动：
##   godot --headless --path . --script res://tools/sim/probe_goto.gd
##   （另跑一次不带 --headless、带 --display-driver dummy 对比）

var _stage := 0
var _t0 := 0


func _initialize() -> void:
	print("[goto] display=%s" % DisplayServer.get_name())


func _process(_d: float) -> bool:
	_stage += 1
	if _stage == 1:
		_t0 = Time.get_ticks_msec()
		print("[goto] 调 goto(map.tscn)")
		SceneFx.goto("res://scenes/map.tscn")
		var fx = SceneFx._inst
		if fx != null:
			print("[goto] SceneFx 实例存在 phase=%d target=%s" % [fx._phase, fx._target])
		else:
			print("[goto] SceneFx 实例不存在（走了 instant 分支）")
		return false
	if _stage <= 4:
		var cs = current_scene
		print("[goto] 帧 %d current_scene=%s  root子节点=%d"
				% [_stage, (cs.name if cs != null else "null"), root.get_child_count()])
		return false
	# 第 5 帧：收尾 —— 把 SceneFx 实例与换进来的场景都清掉，确认能回到干净状态
	if SceneFx._inst != null and is_instance_valid(SceneFx._inst):
		SceneFx._inst.free()
		SceneFx._inst = null
	if current_scene != null:
		current_scene.queue_free()
		current_scene = null
	print("[goto] 清理后 root子节点=%d 耗时=%dms"
			% [root.get_child_count(), Time.get_ticks_msec() - _t0])
	print("[goto] DONE")
	quit(0)
	return false
