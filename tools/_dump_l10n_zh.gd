extends SceneTree
## R956 一次性：从 L10n.TEXT 导出中文底本到 i18n/_l10n_zh.json。
## 用引擎解析常量表，避免正则啃多行字符串出偏差。

const L10n = preload("res://scripts/l10n.gd")

func _init() -> void:
	var out := {}
	for k in L10n.TEXT.keys():
		var row: Dictionary = L10n.TEXT[k]
		out[str(k)] = str(row.get("zh", ""))
	var f := FileAccess.open("res://i18n/_l10n_zh.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, " ", false))
	f.close()
	print("exported ", out.size())
	quit()
