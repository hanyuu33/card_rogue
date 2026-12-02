extends SceneTree
## R956 一次性：新语言（ru / pt）在引擎里的**真实取数**自检。
## 文件放对了不等于游戏认，所以逐个走公开取数口：
##   L10n.t（骨架） / ui / card_name+card_effect / relic_name+desc /
##   trap_name+desc / source（叙事与术语短词的唯一口）
## 判据：非空、与中文原文不同、不含中日韩字符。

const L10N = preload("res://scripts/l10n.gd")

const LANGS_TO_CHECK := ["ru", "pt"]

const CARD_ID := 9014
const CARD_ZH := "远古虚骨龙"
const RELIC_ID := 6013
const RELIC_ZH := "叠加态的鸭"
const TRAP_ID := 7001
const TRAP_ZH := "炼金炸弹"
const TERM_ZH := "量产型"          # 只在术语表里，不在卡名里
const UI_SCOPE := "reward"
const UI_KEY := "REWARD_RETURN_TITLE"

var cjk := RegEx.create_from_string("[\\x{3040}-\\x{30ff}\\x{3400}-\\x{9fff}]")


func _hit(tag: String, value: String, zh: String) -> bool:
	var ok := true
	if value.strip_edges() == "":
		print("  ✗ %-14s 空" % tag); ok = false
	elif value == zh:
		print("  ✗ %-14s 与中文相同：%s" % [tag, value]); ok = false
	elif cjk.search(value) != null:
		print("  ✗ %-14s 残留中日文：%s" % [tag, value]); ok = false
	else:
		print("  ✓ %-14s %s" % [tag, value])
	return ok


func _init() -> void:
	GameSettings.ensure_loaded()
	var bad := 0
	for code in LANGS_TO_CHECK:
		print("== %s ==" % code)
		GameSettings.language = code
		GameI18n.reset_cache()

		if not _hit("L10n.title", L10N.t("title.start"), "开始对战"): bad += 1
		if not _hit("ui", GameI18n.ui(UI_SCOPE, UI_KEY, "__MISS__"), "返回"): bad += 1
		if not _hit("card_name", GameI18n.card_name(CARD_ID, CARD_ZH), CARD_ZH): bad += 1
		if not _hit("relic_name", GameI18n.relic_name(RELIC_ID, RELIC_ZH), RELIC_ZH): bad += 1
		if not _hit("trap_name", GameI18n.trap_name(TRAP_ID, TRAP_ZH), TRAP_ZH): bad += 1
		if not _hit("glossary", GameI18n.source(TERM_ZH), TERM_ZH): bad += 1

		# 叙事：取事件长文里的一个键，用 source 回读一句中文原文
		var nar: Variant = JSON.parse_string(
			FileAccess.get_file_as_string("res://i18n/narrative_zh_canonical.json"))
		var one_text := ""
		if nar is Dictionary and (nar as Dictionary).has("events"):
			var evs: Dictionary = (nar as Dictionary)["events"]
			var first_key: String = str(evs.keys()[0])
			var ev: Dictionary = evs[first_key]
			var texts: Dictionary = ev.get("texts", {})
			if not texts.is_empty():
				one_text = str(texts[texts.keys()[0]])
		if one_text != "":
			if not _hit("narrative", GameI18n.source(one_text), one_text): bad += 1

		# 事件界面：选项/结果与叙事同走 source 口，但文件独立，必须单独钉
		var eui: Variant = JSON.parse_string(
			FileAccess.get_file_as_string("res://i18n/event_ui_zh_canonical.json"))
		var one_res := ""
		if eui is Dictionary:
			var res_all: Dictionary = (eui as Dictionary).get("results", {})
			var whisper: Dictionary = res_all.get("whisper", {})
			one_res = str(whisper.get("WHISPER_ALREADY_HEARD", ""))
		if one_res != "":
			if not _hit("event_ui", GameI18n.source(one_res), one_res): bad += 1

	print("== 失败 %d ==" % bad)
	quit(0 if bad == 0 else 1)
