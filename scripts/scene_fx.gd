class_name SceneFx
extends CanvasLayer
## 场景转场唯一口（R151 批 1 · P0-5，动效设计 §三-5）——
## 全工程的场景切换一律 `SceneFx.goto(path)`，不再直接 `change_scene_to_file`。
##
## 主方案 = **硬边斜切 wipe**（INK_900 色块沿 45° 斜线扫过，日漫过场感），
## 淡出淡入是同一条擦除的进/退两段；自绘 + `_process`，不用 Tween（工程纪律：0 个 create_tween）。
##
## 两条安全闸：
##   * headless / 出图探针（--screenshot / --demo）→ **立即切换**（不播动画），
##     否则烟测时序与 --shotframe 钉帧全被打乱；
##   * `instant = true` → 立即切换（给「本不该被看见」的中转场景用，如 map → relic_pick 重定向）。
##
## R767（安卓「选标准模式进去卡一段时间」）：换场景不再一律同步 `change_scene_to_file`。
##   * 那条路会主线程阻塞几百毫秒；更要命的是原来的擦入计时起点记在**卡之前**，
##     回来时 `IN_MS + SETTLE_MS` 早已走完 → 擦入动画整个被吞，画面「啪」地蹦出来。
##   * 现在：`_begin()` 当场把下一站交给 `SceneWarm` 后台读；擦出满 220ms 时若没读完，
##     就在**已经全黑**的画面上再等最多 `WARM_WAIT_MS`；换场景走 `_swap_now()`，
##     优先取预加载成品 `change_scene_to_packed`。
##   * 擦入一律从「新场景真的出现那一帧」起表（`_t0 = -1` 哨兵），动画不再因加载被吃。
##   * 换场景实测超过 `SLOW_MS` 打一条 `[SceneFx] 慢切换 …` 日志，方便下次直接看数字。
##
## 实现要点：class_name + 懒实例（不是 autoload —— `--headless --script` 跑烟测时
## autoload 不加载，懒实例靠 `Engine.get_main_loop().root` 自建，两条路都活）。
## layer = 100：压所有场景内覆盖层（奖励悬浮窗 18 之上）；鼠标 IGNORE：不锁输入（纪律⑤）。

const OUT_MS := 220        # 擦出（盖住旧场景）
const IN_MS := 220         # 擦入（揭开新场景）
const SETTLE_MS := 80      # 切完多压一拍纯黑，等新场景首帧 ready
const STUCK_MS := 1500     # R167 防卡死：转场卡住超过它就强制接上，不再吞掉后续 goto
## R767：擦出已经全黑，但下一站还在后台读 —— 最多为它多黑这么久再回退同步加载。
## 宁可多黑一会儿，也别让主线程卡到把擦入动画整个吞掉（安卓「黑屏后画面突变」的病因）。
## R945：900 → 1600。`battle_scene.gd` 21003 行，冷编译实测 1322ms，900ms 的上限够不着它，
## 结果每次都退回同步加载、把整整 1.3s 砸在主线程上（教程首战黑屏的真凶）。
## 这里等的是**已经黑掉的画面**，多等不产生可见抖动；退回同步加载才是真的冻住。
## 正常情况（地图页已预热 battle.tscn）根本走不到这条等待分支。
const WARM_WAIT_MS := 1600
const SLOW_MS := 400       # 换场景实际耗时超过它就打一条观测日志
const WIPE_COL := Color("1a1c22")   # INK_900（不 preload ui_theme：越早越轻，少依赖）

static var _inst: SceneFx = null

var _phase := 0            # 0 闲 / 1 擦出 / 2 擦入
var _t0 := 0               # 当前段起点；R767：phase 2 用 -1 表示「新场景还没出现，别起表」
var _begin_ms := 0         # 本次转场发起时刻（STUCK_MS 判定用，不能拿 _t0）
var _last_path := ""       # 只给慢切换日志看
var _target := ""
## R392（用户报「安卓上菜单返回标题后无法继续游戏」的根因）：
## 转场途中再来的 `goto()` 以前是**直接 return 丢掉** —— 玩家手快一点（返回标题的擦除还没
## 走完就点「继续游戏」），那一下就等于没点，而且**不会重试**：表现是「按钮点了没反应，
## 再点也进不去」。安卓上尤其容易撞（触摸抬手后紧跟第二下）。
## 现在分两种情况收下：phase 1（还没提交目标）→ **改目的地**，省掉一个中间场景；
## phase 2（目标已提交、屏幕正在揭开）→ 记在 `_pending`，揭开完立刻接着走。
var _pending := ""
var _fx := "wipe"           # R551：本次转场模式（"wipe" 斜切 / "eye" 闭眼黑屏）
var _cv: Control = null


static func goto(path: String, instant := false, fx := "wipe") -> void:
	## 唯一入口。重复调用（转场途中）直接忽略 —— 双击 / 连点防护。
	## R551：`fx` 选转场模式，`"eye"` = 失败结算的「闭眼黑屏」。
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return   # 没有场景树（纯逻辑测试）：放弃切换，别崩
	if instant or _skip_fx():
		_swap_now(tree, path)
		return
	# R167：实例被释放 / 被移出树（转场途中出意外）→ 直接重建，别拿着死引用继续吞 goto。
	if _inst == null or not is_instance_valid(_inst) or not _inst.is_inside_tree():
		_inst = load("res://scripts/scene_fx.gd").new()
		tree.root.add_child(_inst)
	if _inst._phase != 0:
		# 上一次转场还在走。**不许丢**（R392）：丢了就是「点了没反应」。
		if Time.get_ticks_msec() - _inst._begin_ms < STUCK_MS:
			_inst.absorb_goto(path)       # R392：收下，**绝不丢**
			return
		# 卡太久（被暂停 / 掉帧 / 出意外）→ 接手，别拿死相位继续吞
		_inst._phase = 0
		_inst._pending = ""
		_inst._cv.queue_redraw()
	_inst._fx = fx               # R551：设本次转场模式
	_inst._begin(path)


static func _swap_now(tree: SceneTree, path: String) -> void:
	## R767：换场景的唯一收口。预热到的 PackedScene 直接实例化 —— 省掉主线程里那次
	## 「读盘 + 解析」（安卓上是几百毫秒）；没预热到才回退同步加载。
	var ps := SceneWarm.take(path) as PackedScene
	if ps != null:
		tree.change_scene_to_packed.call_deferred(ps)
	else:
		tree.change_scene_to_file.call_deferred(path)


func absorb_goto(path: String) -> bool:
	## R392（用户报「安卓上菜单返回标题后无法继续游戏」的根因，可单测的那一半）：
	## 转场途中又来了一个切换请求 —— **不许丢**。丢了就是「按钮点了没反应，再点也进不去」。
	##   * phase 1（擦出中，目标还没提交）→ **改目的地**，最后一个赢，省掉一个中间场景；
	##   * phase 2（目标已提交、屏幕正在揭开）→ 记进 `_pending`，揭开完立刻接着走。
	## 返回 true = 已收下，调用方不要再 `_begin()`。
	if _phase == 1:
		_target = path
		SceneWarm.warm(path)      # R767：改目的地就把新目的地也送去后台读
		return true
	if _phase == 2:
		_pending = path
		return true
	return false


static func _skip_fx() -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	var args := OS.get_cmdline_user_args()
	return "--screenshot" in args or "--demo" in args


func _ready() -> void:
	layer = 100
	_cv = Control.new()
	_cv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cv.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cv.draw.connect(_on_cv_draw)
	add_child(_cv)


func _begin(path: String) -> void:
	_target = path
	_last_path = path
	_phase = 1
	_begin_ms = Time.get_ticks_msec()
	_t0 = _begin_ms
	SceneWarm.warm(path)   # R767：擦出的这 220ms 就够后台把它读完，别等主线程去卡


func _process(_delta: float) -> void:
	if _phase == 0:
		return
	var n := Time.get_ticks_msec()
	if _phase == 1:
		if n - _t0 < OUT_MS:
			_cv.queue_redraw()
			return
		# 擦出已满 —— 屏幕此刻是全黑，正是换场景的唯一窗口。
		# R767：如果下一站还在后台读，就在这里多等一会儿（最多 WARM_WAIT_MS）。
		# 等的是「已经黑掉的画面」，卡不到玩家眼睛；反过来若让主线程在这里同步加载，
		# 那一下会把下面的擦入计时整个推过期，动画就没了。
		if SceneWarm.is_pending(_target) and not SceneWarm.is_ready(_target) \
				and n - _t0 < OUT_MS + WARM_WAIT_MS:
			_cv.queue_redraw()
			return
		var p := _target
		_target = ""
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			_swap_now(tree, p)
		_phase = 2
		_t0 = -1        # R767：擦入从**新场景真的出现那一帧**起表，不在卡之前起表
		_cv.queue_redraw()
		return
	# phase 2
	if _t0 < 0:
		_t0 = n         # 新场景已经就位（call_deferred 在本帧尾部执行完毕），现在才开始算
		var cost := _t0 - _begin_ms
		if cost >= SLOW_MS:
			print("[SceneFx] 慢切换 %dms → %s" % [cost, _last_path])
	if n - _t0 >= IN_MS + SETTLE_MS:
		_phase = 0
		if _pending != "":
			# R392：转场途中被收下的那次切换 —— 揭开完立刻补上
			var q := _pending
			_pending = ""
			_begin(q)
	_cv.queue_redraw()


func _on_cv_draw() -> void:
	if _phase == 0:
		return
	var n := Time.get_ticks_msec()
	var p: float
	if _phase == 1:
		p = clampf(float(n - _t0) / OUT_MS, 0.0, 1.0)
		p = p * p * (3.0 - 2.0 * p)              # smoothstep：起步缓、合拢快
	elif _t0 < 0:
		# R767：擦出已满、下一站还没换上来 —— 这一帧必须**保持全黑**。
		# 拿 -1 当起点去算 p 会得到 ≈0，等于把旧场景又露出来闪一下。
		p = 1.0
	else:
		var q := clampf(float(n - _t0 - SETTLE_MS) / IN_MS, 0.0, 1.0)
		q = q * q * (3.0 - 2.0 * q)
		p = 1.0 - q
	_draw_wipe(p)


func _draw_wipe(p: float) -> void:
	## R551：`_fx == "eye"` 走「闭眼黑屏」（上下眼皮合拢），否则走斜切擦除。
	if _fx == "eye":
		_draw_eye(p)
		return
	## 斜切擦除：{x + y <= E} 的一侧已被 INK_900 盖住；E 随 p 从 -1 扫到 W+H+1。
	var vp := _cv.size
	if vp.x <= 0.0 or vp.y <= 0.0:
		vp = Vector2(1280, 720)
	var w := vp.x
	var h := vp.y
	var e := lerpf(-1.0, w + h + 1.0, p)
	var pts := PackedVector2Array()
	if e <= 0.0:
		return
	if e >= w + h:
		pts = PackedVector2Array([Vector2.ZERO, Vector2(w, 0), Vector2(w, h), Vector2(0, h)])
	elif e <= h:
		pts = PackedVector2Array([Vector2.ZERO, Vector2(e, 0), Vector2(0, e)])
	elif e <= w:
		pts = PackedVector2Array([Vector2.ZERO, Vector2(e, 0), Vector2(e - h, h), Vector2(0, h)])
	else:
		pts = PackedVector2Array([Vector2.ZERO, Vector2(w, 0), Vector2(w, e - h),
				Vector2(e - h, h), Vector2(0, h)])
	_cv.draw_colored_polygon(pts, WIPE_COL)


func _draw_eye(p: float) -> void:
	## R551：闭眼黑屏 —— 上下两片「眼皮」从上下往中间合拢，p 0=睁眼 / 1=闭眼。
	## 内沿带一点弧度（眼皮的曲线），中心比两侧多探出；合到 p=1 时两片在中线
	## 互相咬合（重叠），不留缝。曲率随合拢程度增大 —— p=0 时无眼皮、画面全露。
	var vp := _cv.size
	if vp.x <= 0.0 or vp.y <= 0.0:
		vp = Vector2(1280, 720)
	var w := vp.x
	var h := vp.y
	var half := h * 0.5
	var cover := half * p                 # 每片遮到离各自边缘 cover 远
	var arc := cover * 0.25               # 内沿弧度幅度（中心多探出这么多）
	_cv.draw_colored_polygon(_lid_poly(w, h, cover, arc, true), WIPE_COL)
	_cv.draw_colored_polygon(_lid_poly(w, h, cover, arc, false), WIPE_COL)


func _lid_poly(w: float, h: float, cover: float, arc: float, top: bool) -> PackedVector2Array:
	## 一片眼皮的多边形。上眼皮：上沿贴顶（y=0），下沿是带弧的曲线；下眼皮镜像。
	## 弧线用正弦近似（中心最深），steps 段折线 —— 直线上没有可见毛边。
	var pts := PackedVector2Array()
	var steps := 16
	if top:
		pts.append(Vector2(0, 0))
		pts.append(Vector2(w, 0))
		for i in range(steps, -1, -1):
			var t := float(i) / steps
			pts.append(Vector2(w * t, cover + arc * sin(PI * t)))
	else:
		for i in range(steps + 1):
			var t := float(i) / steps
			pts.append(Vector2(w * t, h - cover - arc * sin(PI * t)))
		pts.append(Vector2(w, h))
		pts.append(Vector2(0, h))
	return pts
