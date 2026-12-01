extends SceneTree
## R957k 探针：列出所有关卡的战斗背景（key / 层 / tier / 图片路径 / 是否真的能加载 / 尺寸）。
##
## 用来做「Boss 关背景改夜间」的现状盘点：先确认哪些关是 Boss、各自属于第几层、
## 背景图是不是独占一张（`battle_bg_<key>.png`），避免照名字猜。

const UiAssets = preload("res://scripts/ui_assets.gd")
const GameLevels = preload("res://scripts/game_levels.gd")
const GameLayers = preload("res://scripts/game_layers.gd")


func _init() -> void:
	var tiers := {0: "普通", 1: "精英", 2: "Boss"}
	print("key\tlayer\ttier\tbg_key\tbattle_bg_path\texists\tsize")
	var counts := {0: 0, 1: 0, 2: 0}
	for lvl: Dictionary in GameLevels.builtin_levels():
		var tier: int = int(lvl.get("tier", 0))
		counts[tier] = int(counts.get(tier, 0)) + 1
		var layer: int = int(lvl.get("layer", GameLayers.LAYER_DEFAULT))
		var bk: String = GameLevels.bg_key(lvl)
		var path := UiAssets.battle_bg_path(bk, layer)
		var exists := FileAccess.file_exists(path)
		var size := "-"
		var tex := UiAssets.battle_bg(bk, layer) if exists else null
		if tex != null:
			size = "%dx%d" % [tex.get_width(), tex.get_height()]
		print("%s\t%d\t%s\t%s\t%s\t%s\t%s" % [
			str(lvl.get("key", "?")), layer, str(tiers.get(tier, tier)),
			bk, path, "Y" if exists else "N", size])
	print("--- 统计 ---")
	print("普通 %d / 精英 %d / Boss %d" % [counts[0], counts[1], counts[2]])

	# 三层专属：第三层有没有 Boss 关、借的是谁
	print("--- 第三层 ---")
	for lvl2: Dictionary in GameLevels.levels_of_layer(GameLayers.LAYER_THREE):
		print("  %s  tier=%d  bg_key=%s" % [
			str(lvl2.get("key", "?")), int(lvl2.get("tier", 0)),
			GameLevels.bg_key(lvl2)])

	# assets/ui 下实际存在的 battle_bg_* 文件
	print("--- assets/ui/battle_bg_*.png ---")
	var names: Array[String] = []
	var dir := DirAccess.open("res://assets/ui")
	if dir != null:
		for f in dir.get_files():
			if f.begins_with("battle_bg_") and f.ends_with(".png"):
				names.append(f)
	names.sort()
	for n in names:
		print("  " + n)
	print("共 %d 张" % names.size())
	quit()
