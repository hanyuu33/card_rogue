extends Node
## R151：米白纸底 + 细暖棕线，仅绕中心缩放，静止即休眠。
## 从常态悬停放大到 1.03（120ms），按下缩至 0.97（100ms）。
## apply_button / apply_chip 共用，按钮销毁时一同释放。

const RATE_HOVER := 0.25
const RATE_DOWN := 0.30

var _btn: Button = null
var _t := 1.0
var _down := false
var _hover := false
var _raised := false
var _original_z := 0


static func attach(btn: Button) -> void:
	if btn == null or btn.has_node("__UiPressFx"):
		return
	var fx = load("res://scripts/ui_press_fx.gd").new()
	fx.name = "__UiPressFx"
	fx._btn = btn
	fx.set_process(false)
	btn.add_child(fx)
	btn.mouse_entered.connect(fx._on_hover.bind(true))
	btn.mouse_exited.connect(fx._on_hover.bind(false))
	btn.button_down.connect(fx._on_down)
	btn.button_up.connect(fx._on_up)


func _on_hover(inside: bool) -> void:
	_hover = inside
	set_process(true)


func _on_down() -> void:
	_down = true
	set_process(true)


func _on_up() -> void:
	_down = false
	set_process(true)


func _process(delta: float) -> void:
	if not is_instance_valid(_btn):
		queue_free()
		return
	var target := 0.97 if _down else (1.03 if _hover else 1.0)
	var rate := RATE_DOWN if _down else RATE_HOVER
	_t = move_toward(_t, target, rate * delta)
	if is_equal_approx(_t, target):
		_t = target
	_btn.pivot_offset = _btn.size * 0.5
	_btn.scale = Vector2.ONE * _t
	if _t > 1.0 and not _raised:
		_original_z = _btn.z_index
		_btn.z_index = 1
		_raised = true
	elif _t <= 1.0 and _raised:
		_btn.z_index = _original_z
		_raised = false
	if _t == target:
		set_process(false)
