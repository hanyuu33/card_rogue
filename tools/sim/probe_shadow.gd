extends SceneTree
## R1005 探针 3：能不能**拦下** `change_scene_to_file`？
##
## 上一步实测（probe_goto）：`--headless` 下 `SceneFx.goto()` 会立即换场景，而且代价
## 极高 —— 一帧里装载 battle.tscn 花了 **3.5 秒**。局外环境要点真实事件的按钮，
## 如果每次决策都顺带装载一次场景，「整局训练」根本跑不动。
##
## 思路：本脚本就是 SceneTree 本身。若在脚本里定义同名方法，GDScript 的方法会
## **遮蔽**原生方法（`call_deferred` 按名字查找也走同一条路），于是转场会被我们截住，
## 还能顺便记下「场景想去哪儿」—— 这正是驱动状态机需要的信息。
##
## ⚠️ 这只是验证遮蔽是否生效；真正的 run_env 会在这个位置记录目标路径并直接返回。
##
## 启动：godot --headless --path . --script res://tools/sim/probe_shadow.gd

var _stage := 0
var _asked := []


## 遮蔽原生方法：拦下路径式转场。
## ⚠️ 引擎会警告「native_method_override」—— 它说的是**C++ 内部调用**不会走这里；
##    而 `SceneFx._swap_now` 用的是 `tree.change_scene_to_file.call_deferred(path)`
##    （按名字动态查方法），那条路会走脚本方法。这个探针就是要确认这一点。
@warning_ignore("native_method_override")
func change_scene_to_file(path: String) -> int:
	_asked.append(path)
	print("[shadow] 截住 change_scene_to_file → %s" % path)
	return OK


## 同一个接口的另一半（SceneWarm 命中时会走这条）。
@warning_ignore("native_method_override")
func change_scene_to_packed(ps: PackedScene) -> int:
	print("[shadow] 截住 change_scene_to_packed")
	return OK


func _initialize() -> void:
	print("[shadow] 启动")


func _process(_d: float) -> bool:
	_stage += 1
	if _stage == 1:
		SceneFx.goto("res://scenes/map.tscn")
		print("[shadow] goto 返回，已记录 %d 条" % _asked.size())
		return false
	if _stage <= 3:
		var cs = current_scene
		print("[shadow] 帧 %d current_scene=%s root子节点=%d 记录=%s"
				% [_stage, (cs.name if cs != null else "null"), root.get_child_count(),
						str(_asked)])
		return false
	print("[shadow] 结论：%s"
			% ("遮蔽成功，转场被拦下" if current_scene == null and _asked.size() == 1
					else "遮蔽无效，仍然换了场景"))
	print("[shadow] DONE")
	quit(0)
	return false
