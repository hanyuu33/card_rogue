extends Node
## R747：桌面端限帧（`Engine.max_fps`）。
##
## 为什么需要它：手机的画面由系统合成器钉在 60 / 120，而**电脑版不锁帧**——
## 本机实测地图界面跑到 **300fps**（`DisplayServer.window_get_vsync_mode()` 报 1，
## 说明有些驱动上垂直同步并不生效）。地图是一整块自绘画布，**每一帧都要把
## 整屏背景 + 所有格子 + 图标 + 迷雾重画一遍**，300fps 等于把显存带宽按 5 倍消耗：
## 强显卡看不出来，老显卡 / 集显会被打满，帧间隔开始漂 → 玩家看到的就是
## 「手机不卡、电脑版卡」。把上限钉到显示器刷新率，一秒的重画量立刻回到手机同档。
##
## ⚠️ 上限取「刷新率 + 2」而不是正好刷新率：垂直同步真的生效时，若限帧与刷新
##    完全相等，帧预算和呈现时刻会互相顶到边界，个别驱动会掉成半帧率（60 → 30）。
##    多给 2 帧让垂直同步当主节拍，限帧只作兜底。
##
## R749（店长口径）：桌面端最高约 100fps。R956 把「固定 99」改成按刷新周期对齐：
## 300Hz 屏上 99fps 会以 3/4 个刷新周期交替呈现（10.0/13.3ms），数值高但仍会细微顿挫；
## 取「刷新率 ÷ 整数周期」后 300Hz=100、240Hz=80、144Hz=72，呈现节拍稳定。
## 只有刷新率本身低于上限时才用「刷新率 + 2」，让垂直同步当主节拍、限帧只作兜底。

const DESKTOP_MAX_FPS := 100

# 性能取证开关：只有显式带 `-- --perf-monitor` 才逐帧采样，正常玩家零开销。
# 用法示例：`godot --path . scenes/battle.tscn --quit-after 600 -- --level 0 --perf-monitor`
var _perf_enabled := false
var _perf_frames := 0
var _perf_elapsed := 0.0
var _perf_frame_max := 0.0
var _perf_process_max := 0.0
var _perf_draw_max := 0
var _perf_process_sum := 0.0
var _perf_draw_sum := 0
var _perf_frame_times: Array[float] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_perf_enabled = "--perf-monitor" in OS.get_cmdline_user_args()
	set_process(_perf_enabled)
	# 无头（回归 / 出图流水线）不干预。
	if DisplayServer.get_name() == "headless":
		return
	# 手机 / 掌机由系统合成器限帧，别插手。
	if OS.has_feature("mobile"):
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	var hz := 60
	var r := DisplayServer.screen_get_refresh_rate()
	if r > 1.0:
		hz = int(round(r))
	hz = clampi(hz, 30, 300)
	if hz > DESKTOP_MAX_FPS:
		var refresh_cycles := maxi(1, ceili(float(hz) / DESKTOP_MAX_FPS))
		Engine.max_fps = maxi(30, int(round(float(hz) / refresh_cycles)))
	else:
		Engine.max_fps = hz + 2
	# 诊断时临时覆盖上限，不改正式默认：`-- --perf-monitor --perf-fps 100`。
	var perf_args := OS.get_cmdline_user_args()
	var perf_fps_i := perf_args.find("--perf-fps")
	if perf_fps_i >= 0 and perf_fps_i + 1 < perf_args.size():
		Engine.max_fps = clampi(int(str(perf_args[perf_fps_i + 1])), 30, 300)
	print("[PerfBoot] 刷新率 %.1f → max_fps=%d，vsync=%d"
			% [r, Engine.max_fps, DisplayServer.window_get_vsync_mode()])


func _process(delta: float) -> void:
	if not _perf_enabled:
		return
	_perf_frames += 1
	_perf_elapsed += delta
	_perf_frame_max = maxf(_perf_frame_max, delta * 1000.0)
	_perf_process_max = maxf(_perf_process_max,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	var process_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var draws := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	_perf_draw_max = maxi(_perf_draw_max, draws)
	_perf_process_sum += process_ms
	_perf_draw_sum += draws
	_perf_frame_times.append(delta * 1000.0)
	if _perf_elapsed < 2.0:
		return
	_perf_frame_times.sort()
	var p95 := _perf_frame_times[mini(_perf_frame_times.size() - 1,
			int(floor(_perf_frame_times.size() * 0.95)))]
	print("[Perf] frames=%d avg=%.1ffps frame_p95=%.1fms frame_max=%.1fms process_avg=%.2fms process_max=%.1fms draw_avg=%.1f draw_max=%d nodes=%d objects=%d"
			% [_perf_frames, _perf_frames / _perf_elapsed, p95, _perf_frame_max,
			_perf_process_sum / _perf_frames, _perf_process_max,
			float(_perf_draw_sum) / _perf_frames, _perf_draw_max,
			int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
			int(Performance.get_monitor(Performance.OBJECT_COUNT))])
	_perf_frames = 0
	_perf_elapsed = 0.0
	_perf_frame_max = 0.0
	_perf_process_max = 0.0
	_perf_draw_max = 0
	_perf_process_sum = 0.0
	_perf_draw_sum = 0
	_perf_frame_times.clear()
