extends SceneTree
## 静态仓库重复加载成本探针；不参与导出（export_presets 排除 tools/*）。

func _init() -> void:
	for i in 5:
		var t0 := Time.get_ticks_usec()
		var repo := CardRepo.load_json()
		var t1 := Time.get_ticks_usec()
		print("[RepoCost] %d load=%.3fms cards=%d instance=%d" % [
			i, (t1 - t0) / 1000.0, repo.all_cards().size(), repo.get_instance_id()])
	var before := CardRepo.load_json()
	DataPaths.reset_root()
	var after := CardRepo.load_json()
	print("[RepoCost] reset_root_invalidates=", before != after)
	quit()
