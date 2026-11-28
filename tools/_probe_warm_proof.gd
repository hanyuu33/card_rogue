extends SceneTree
## 三次探针：证明「后台线程预读」能把 battle.tscn 的 1.3s 从主线程挪走。
## 用法：godot --path . --headless --script _probe_warm_proof.gd

func _ms() -> float:
	return float(Time.get_ticks_usec()) / 1000.0


func _initialize() -> void:
	var path := "res://scenes/battle.tscn"

	# ---- 后台读（等价 SceneWarm 的做法）----
	var t0 := _ms()
	var err := ResourceLoader.load_threaded_request(path)
	print("[P3] load_threaded_request 返回 %d，耗时 %.1f ms" % [err, _ms() - t0])

	var waited := 0.0
	while true:
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			break
		if st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			print("[P3] 后台读失败 st=%d" % st)
			quit()
			return
		waited = _ms() - t0
		if waited > 20000.0:
			print("[P3] 超时")
			quit()
			return
		OS.delay_msec(2)
	print("[P3] 后台读完成，总耗时 %.1f ms（这段时间主线程是自由的）" % (_ms() - t0))

	# ---- 主线程取成品：这才是玩家真正卡住的部分 ----
	t0 = _ms()
	var ps: Resource = ResourceLoader.load_threaded_get(path)
	print("[P3] load_threaded_get（主线程卡顿）   %8.2f ms" % (_ms() - t0))

	t0 = _ms()
	var n: Node = (ps as PackedScene).instantiate()
	print("[P3] instantiate                       %8.2f ms" % (_ms() - t0))
	if n != null:
		n.free()
	quit()
