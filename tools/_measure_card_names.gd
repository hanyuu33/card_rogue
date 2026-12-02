extends SceneTree
## R956 一次性：量俄语 / 葡语卡名在**真实卡名框**里的字号。
##
## 只做字体测量，不渲染，所以 headless 可跑。判据来自 `CardFace.name_box()` +
## `CardFace.name_layout()`（绘制同一口），量出来的就是玩家实际看到的字号。

const UiTheme = preload("res://scripts/ui_theme.gd")
const FONT_PATH := "res://assets/fonts/SourceHanSansCN-Bold.otf"


func _measure(lang: String, rect: Rect2, label: String) -> Dictionary:
	var raw := FileAccess.get_file_as_string("res://i18n/cards_%s.json" % lang)
	var data: Dictionary = JSON.parse_string(raw).get("cards", {})
	var zh_raw := FileAccess.get_file_as_string("res://i18n/zh_canonical.json")
	var zh: Dictionary = JSON.parse_string(zh_raw).get("cards", {})
	var font := UiTheme.font_bold()
	var sizes := {}
	var worst: Array = []
	for id in data.keys():
		if not zh.has(id):
			continue
		var cd := CardData.from_dict(zh[id])
		var kind := CardFace.art_frame_kind(cd)
		var plate := CardFace.name_box(rect, kind)
		if plate.size.y < 6.0 or plate.size.x < 12.0:
			continue
		var nm: String = str(data[id].get("name", ""))
		var info := CardFace.name_layout(nm, rect, font, plate.size.y,
				maxi(8, roundi(plate.size.y * 0.80)), plate.size.x)
		var sz: int = int(info["sz"])
		sizes[sz] = int(sizes.get(sz, 0)) + 1
		worst.append([sz, float(info["text_w"]) / maxf(1.0, float(info["maxw"])), nm])
	worst.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] > b[1]))
	print("  [%s %s] 字号分布 %s" % [lang, label, sizes])
	for i in mini(6, worst.size()):
		var w: Array = worst[i]
		print("     %2dpx  占宽 %.0f%%  %s" % [w[0], w[1] * 100.0, w[2]])
	return sizes


func _init() -> void:
	print("=== 卡名真实字号（战场 63x76 / 手牌 98.6x119）===")
	for lang in ["zh_canonical", "en", "ru", "pt"]:
		if not FileAccess.file_exists("res://i18n/cards_%s.json" % lang):
			print("  (%s 未生成，跳过)" % lang)
			continue
		_measure(lang, Rect2(Vector2.ZERO, Vector2(63, 76)), "战场")
		_measure(lang, Rect2(Vector2.ZERO, Vector2(98.6, 119)), "手牌")
	quit()
