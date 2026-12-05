extends RefCounted
## 运行时语言与界面文案（R660）。
##
## 只负责**界面骨架**：标题页 / 设置页 / 首次语言选择。卡牌、道具、事件正文仍由
## `i18n/*.json` 的翻译流水线处理，本文件**不读也不改**那些文件，避免和并行翻译互相覆盖。
##
## 新增语言要改三处（R994 起）：
##   1. `LANGUAGES` 加一条 `{code, native, en}`（列表顺序就是界面顺序）；
##   2. `TEXT` 里给需要的 key 补该语言的译文，**或者**放一份 `i18n/l10n_<code>.json`
##      （`t()` 先查外置文件，繁中就走外部文件，免得往 260 行的表里塞一整列）；
##   3. `GameI18n.LANGS` 与 `_lang_chain()` —— 内容层（卡牌 / 道具 / 事件）的语言链在那边。
##      缺译自动回退 en → zh → key，所以语言可以先出现在选择列表里再补文案，不会崩、不会空白。
##      **同文字变体（繁中）例外**：缺条目回退简中而不是英文，见 `t()` 里的注释。
##
## 为什么不用 Godot `tr()`：当前翻译正文是运行时 JSON，不是 `.translation` 资源；
## 这里用显式 key 查表，既方便逐条核对，也避免 `TranslationServer` 在本版本被空表拖成全空。

const DEFAULT_LANG := "zh"
const FALLBACK_LANG := "en"

## 语言注册表（唯一来源）。`native` 用该语言自己的写法，永远不翻译。
## 顺序即界面顺序：繁中必须紧跟简中（店长 2026-12-05 定），方便中文玩家一眼看到。
const LANGUAGES := [
	{"code": "zh", "native": "中文", "en": "Chinese (Simplified)"},
	{"code": "zh_hant", "native": "繁體中文", "en": "Chinese (Traditional)"},
	{"code": "en", "native": "English", "en": "English"},
	{"code": "ja", "native": "日本語", "en": "Japanese"},
	{"code": "es", "native": "Español", "en": "Spanish"},
	{"code": "ru", "native": "Русский", "en": "Russian"},
	{"code": "pt", "native": "Português (Brasil)", "en": "Portuguese (Brazil)"},
]

const TEXT := {
	# ---- 标题页 ----
	"title.start": {"zh": "开始对战", "en": "Start Run", "ja": "冒険を始める"},
	"title.continue": {"zh": "继续游戏", "en": "Continue", "ja": "続きから"},
	"title.continue_short": {"zh": "继续", "en": "Resume", "ja": "続ける"},
	"title.codex": {"zh": "百科", "en": "Compendium", "ja": "図鑑"},
	"title.records": {"zh": "对战记录", "en": "Run History", "ja": "対戦記録"},
	"title.settings": {"zh": "设置", "en": "Settings", "ja": "設定"},
	"title.credits": {"zh": "鸣谢", "en": "Credits", "ja": "クレジット"},
	"title.quit": {"zh": "退出", "en": "Quit", "ja": "終了"},
	"title.tip_records": {"zh": "每局的最终结果（通关 / 失败 / 中断）",
			"en": "Final result of each run (victory / defeat / abandoned)",
			"ja": "各冒険の最終結果（クリア／敗北／中断）"},
	"title.tip_settings": {"zh": "音效 / 音乐 / 全屏 / 语言",
			"en": "Sound / music / fullscreen / language",
			"ja": "効果音／音楽／全画面／言語"},
	"title.tip_credits": {"zh": "引擎 / 音乐署名（PeriTune）",
			"en": "Engine / music credits (PeriTune)",
			"ja": "エンジン／音楽クレジット（PeriTune）"},
	"title.footer_godot": {"zh": "Godot 4.3 自包含副本",
			"en": "Godot 4.3 self-contained build",
			"ja": "Godot 4.3 同梱ビルド"},
	# R763：正式版页脚不再显示开发标签；键位保留只为不打断旧翻译表行号。
	"title.footer_dev": {"zh": "版本", "en": "Version", "ja": "バージョン"},

	# ---- R757 匿名对局数据（发布版首次启动询问 + 设置页开关）----
	"privacy.title": {"zh": "可以发送匿名对局数据吗？",
			"en": "Send anonymous run data?",
			"ja": "匿名の対戦データを送ってもいい？",
			"es": "¿Enviar datos anónimos de partida?"},
	"privacy.body": {"zh": "这个版本会记录卡牌与战斗的统计，用来调整平衡。只发卡牌选择、对战结果与敌人信息 —— 不含存档、账号、IP 或任何能识别到个人的内容。之后可以在设置里随时关掉。",
			"en": "This build records card and battle statistics to tune balance. It sends only card picks, battle outcomes and enemy data — no save files, no account, no IP, nothing that identifies you. You can turn it off in Settings at any time.",
			"ja": "このビルドはバランス調整のため、カードと戦闘の統計を記録します。送るのはカード選択・戦闘結果・敵の情報だけです。セーブデータ、アカウント、IP、個人を特定できる情報は含みません。設定からいつでも切れます。",
			"es": "Esta versión registra estadísticas de cartas y combates para ajustar el equilibrio. Solo envía elecciones de cartas, resultados y datos de enemigos: sin partidas guardadas, sin cuenta, sin IP, nada que te identifique. Puedes desactivarlo en Ajustes cuando quieras."},
	"privacy.agree": {"zh": "同意发送", "en": "Sure, send it", "ja": "送ってもいい",
			"es": "Sí, enviar"},
	"privacy.decline": {"zh": "不用了", "en": "No thanks", "ja": "やめておく",
			"es": "No, gracias"},
	"privacy.thanks": {"zh": "谢谢，这会让下一次更新更准。",
			"en": "Thank you — the next balance pass will be sharper for it.",
			"ja": "ありがとう、次の調整がもっと正確になります。",
			"es": "Gracias: el próximo ajuste será más preciso."},
	"settings.telemetry": {"zh": "匿名对局数据",
			"en": "Anonymous Run Data",
			"ja": "匿名の対戦データ",
			"es": "Datos anónimos"},
	"settings.telemetry_desc": {"zh": "只发卡牌与战斗统计，用来调整平衡（可随时关）",
			"en": "Card and battle stats only, used to tune balance (switch off anytime)",
			"ja": "カードと戦闘の統計のみ。バランス調整に使用（いつでも切れます）",
			"es": "Solo estadísticas de cartas y combates para el equilibrio (se puede desactivar)"},

	# ---- 设置页 ----
	"settings.title": {"zh": "设 置", "en": "SETTINGS", "ja": "設 定"},
	"settings.autosave": {"zh": "所有设置自动保存", "en": "All settings save automatically",
			"ja": "設定は自動保存されます"},
	"settings.back_title": {"zh": "返回标题", "en": "Back to Title", "ja": "タイトルへ"},
	"settings.back_battle": {"zh": "返回战斗", "en": "Back to Battle", "ja": "戦闘に戻る"},
	"settings.sfx": {"zh": "音效", "en": "Sound Effects", "ja": "効果音"},
	"settings.sfx_desc": {"zh": "点击 / 出牌 / 攻击等提示音",
			"en": "Clicks, cards, attacks and other cues",
			"ja": "クリック・カード・攻撃などの通知音"},
	"settings.sfx_vol": {"zh": "音效音量", "en": "SFX Volume", "ja": "効果音の音量"},
	"settings.sfx_vol_desc": {"zh": "点 − / + 调整", "en": "Use − / + to adjust",
			"ja": "− / + で調整"},
	"settings.music": {"zh": "音乐", "en": "Music", "ja": "音楽"},
	"settings.music_desc": {"zh": "背景音乐（标题 / 地图 / 战斗各自换曲）",
			"en": "Background music (title / map / battle)",
			"ja": "BGM（タイトル・マップ・戦闘で切り替え）"},
	"settings.music_vol": {"zh": "音乐音量", "en": "Music Volume", "ja": "音楽の音量"},
	"settings.music_vol_desc": {"zh": "点 − / + 调整", "en": "Use − / + to adjust",
			"ja": "− / + で調整"},
	"settings.fullscreen": {"zh": "全屏", "en": "Fullscreen", "ja": "全画面"},
	"settings.fullscreen_desc": {"zh": "关掉则使用窗口模式（默认窗口）",
			"en": "Off uses windowed mode (default)",
			"ja": "オフでウィンドウ表示（既定）"},
	"settings.on": {"zh": "开", "en": "On", "ja": "オン"},
	"settings.off": {"zh": "关", "en": "Off", "ja": "オフ"},
	"settings.language": {"zh": "语言", "en": "Language", "ja": "言語"},
	"settings.language_changed": {"zh": "语言已切换", "en": "Language changed",
			"ja": "言語を切り替えました"},
	# ---- 设置页按类分页（R660c）----
	"settings.tab_audio": {"zh": "音频", "en": "Audio", "ja": "オーディオ"},
	"settings.tab_display": {"zh": "画面", "en": "Display", "ja": "画面"},
	"settings.tab_language": {"zh": "语言", "en": "Language", "ja": "言語"},
	"settings.tab_run": {"zh": "对局", "en": "Run", "ja": "プレイ"},
	# ---- 模组页（R818）----
	"settings.tab_mod": {"zh": "模组", "en": "Mods", "ja": "MOD"},
	"settings.mod_empty": {"zh": "还没有安装模组", "en": "No mods installed",
			"ja": "MODはまだありません"},
	"settings.mod_hint": {"zh": "创意工坊订阅的模组会出现在这里",
			"en": "Mods you subscribe to on the Workshop show up here",
			"ja": "ワークショップで購読したMODがここに表示されます"},
	"settings.mod_footer": {"zh": "关闭的模组不参与游戏内容",
			"en": "Disabled mods are left out of the game content",
			"ja": "オフのMODはゲーム内容に含まれません"},
	"settings.mod_next_run": {"zh": "本局进行中，改动在下一局生效",
			"en": "Run in progress — changes apply next run",
			"ja": "プレイ中です。変更は次のプレイから反映されます"},
	"settings.mod_problems": {"zh": "%s 个模组未能加载",
			"en": "%s mod(s) failed to load",
			"ja": "%s 件のMODを読み込めませんでした"},
	"settings.language_note": {"zh": "点一行立刻生效，整页文字跟着换。",
			"en": "Pick a row to apply it at once — this page switches with it.",
			"ja": "行を選ぶとすぐ反映され、この画面の表示も切り替わります。"},
	"settings.foe_speed": {"zh": "敌人行动速度", "en": "Enemy Speed",
			"ja": "敵の行動速度"},
	"settings.foe_speed_desc": {"zh": "点一下循环 1× / 1.5× / 2×，和战斗里那个按钮同一份设置",
			"en": "Tap to cycle 1× / 1.5× / 2× (same as the battle button)",
			"ja": "タップで 1× / 1.5× / 2× を循環（戦闘中と同じ設定）"},
	"settings.copy": {"zh": "复制", "en": "Copy", "ja": "コピー"},
	"settings.copied": {"zh": "已复制种子 %s", "en": "Seed copied: %s",
			"ja": "シードをコピーしました %s"},
	"settings.no_seed": {"zh": "还没有可复制的种子：先开一局，或在下面填「下一局种子」",
			"en": "No seed to copy yet. Start a run or enter a Next Run Seed below.",
			"ja": "コピーできるシードがありません。冒険を始めるか、下の「次のシード」に入力してください。"},
	"settings.seed_title": {"zh": "随机种子", "en": "Random Seed", "ja": "ランダムシード"},
	"settings.seed_current": {"zh": "本局种子：%s", "en": "Current run seed: %s",
			"ja": "今回のシード：%s"},
	"settings.seed_none": {"zh": "本局种子：—（当前没有进行中的对局）",
			"en": "Current run seed: — (no run in progress)",
			"ja": "今回のシード：—（進行中の冒険なし）"},
	"settings.seed_next": {"zh": "下一局种子", "en": "Next Run Seed", "ja": "次のシード"},
	"settings.seed_current_random": {"zh": "当前：随机", "en": "Current: random",
			"ja": "現在：ランダム"},
	"settings.seed_current_code": {"zh": "当前：%s", "en": "Current: %s", "ja": "現在：%s"},
	"settings.seed_placeholder": {"zh": "留空 = 随机（10 位）",
			"en": "Blank = random (10 chars)", "ja": "空欄＝ランダム（10桁）"},
	"settings.seed_tip": {"zh": "留空 = 每局随机；填入 10 位大写字母 / 数字 → 下一局用同一种子（用一次自动清空）",
			"en": "Blank = random. 10 A-Z/0-9 = fixed next seed (cleared after use).",
			"ja": "空欄＝ランダム。大文字英字 / 数字 10 桁で次のシードを固定（1回で消去）。"},
	# ---- R763：本地诊断包（Steam A8）----
	"settings.diag_export": {"zh": "导出诊断包", "en": "Export Diagnostics",
			"ja": "診断パックを出力", "es": "Exportar diagnóstico"},
	"settings.diag_desc": {"zh": "设置 / 战绩 / 存档 / 日志打包到本机 zip（不上传）",
			"en": "Settings, saves, logs → local zip only",
			"ja": "設定・セーブ・ログをローカル zip に保存",
			"es": "Ajustes, partidas y logs en zip local"},
	"settings.diag_ok": {"zh": "诊断包已保存：%s", "en": "Diagnostics saved: %s",
			"ja": "診断パックを保存しました：%s", "es": "Diagnóstico guardado: %s"},
	"settings.diag_fail": {"zh": "诊断包导出失败：%s", "en": "Diagnostics failed: %s",
			"ja": "診断パックの出力に失敗：%s", "es": "Error al exportar diagnóstico: %s"},
	"settings.seed_footer": {"zh": "提示：种子决定整局的地图 / 掉落 / 摇卡；同一种子新开一局可复现同一局。",
			"en": "Tip: the seed fixes the map, drops and card rolls. Start a new run with the same seed to replay it.",
			"ja": "ヒント：シードはマップ・ドロップ・カード抽選を固定します。同じシードで同じ冒険を再現できます。"},

	# ---- 首次语言选择 ----
	"language.kicker": {"zh": "LANGUAGE", "en": "LANGUAGE", "ja": "LANGUAGE"},
	"language.title": {"zh": "选择语言", "en": "Choose Your Language",
			"ja": "言語を選択"},
	"language.subtitle": {"zh": "游戏内文字会立刻切换", "en": "In-game text updates immediately",
			"ja": "ゲーム内の表示がすぐに切り替わります"},
	"language.confirm": {"zh": "进入游戏", "en": "Enter Game", "ja": "ゲームを始める"},
	"language.note": {"zh": "之后可以随时在设置里更改",
			"en": "You can change this anytime in Settings",
			"ja": "あとから設定でいつでも変更できます"},
	"language.scroll_hint": {"zh": "滚轮或拖动浏览更多语言",
			"en": "Scroll or drag to browse more languages",
			"ja": "スクロールまたはドラッグで他の言語を表示"},
}


static func has_language(code: String) -> bool:
	for d: Dictionary in LANGUAGES:
		if str(d.get("code", "")) == code:
			return true
	return false


static func normalize(code: String) -> String:
	## 未知 / 空 code 一律回默认中文；设置文件被手改也不会让界面空掉。
	var c := code.strip_edges().to_lower()
	return c if has_language(c) else DEFAULT_LANG


static func language_entry(code: String) -> Dictionary:
	for d: Dictionary in LANGUAGES:
		if str(d.get("code", "")) == code:
			return d
	return LANGUAGES[0]


static func native_name(code: String) -> String:
	return str(language_entry(normalize(code)).get("native", "中文"))


static func english_name(code: String) -> String:
	return str(language_entry(normalize(code)).get("en", "Chinese (Simplified)"))


static func system_language() -> String:
	## 首次启动的默认高亮：系统是日文就日文、中文就中文，其余先给英文。
	## 不自动落盘 —— 玩家点「进入游戏」才算完成首次选择。
	## R994：繁中系统（zh_TW / zh_HK / zh_Hant）高亮繁中行，而不是简中。
	var loc := OS.get_locale().to_lower()
	if loc.begins_with("ja"):
		return "ja"
	if loc.begins_with("zh"):
		if loc.contains("hant") or loc.contains("tw") or loc.contains("hk") or loc.contains("mo"):
			return "zh_hant"
		return "zh"
	if loc.begins_with("es"):
		return "es"
	return "en"


static func current() -> String:
	GameSettings.ensure_loaded()
	return normalize(GameSettings.language)


static func t(key: String, lang := "") -> String:
	## 查表：指定语言 → 该语言 → en → zh → key。`lang` 为空时用当前设置。
	## 显式指定但未注册的 code（例如未来语言先加了列表、文案还没补）→ 英文兜底；
	## 设置文件里存到未知值时 `current()` 会回落到中文，保证界面永远有字。
	## R994：zh_hant 是中文的另一种写法，缺条目回退**简中**而不是英文 ——
	## 繁体玩家宁可看到简体，也不该看到一句英文跳出来。
	var code := current()
	if lang != "":
		code = lang.strip_edges().to_lower()
		if not has_language(code):
			code = FALLBACK_LANG
	if code != DEFAULT_LANG:
		var external := GameI18n.skeleton(key, "", code)
		if external != "":
			return external
	var row: Dictionary = TEXT.get(key, {})
	if row.has(code):
		return str(row[code])
	if code == "zh_hant" and row.has(DEFAULT_LANG):
		return str(row[DEFAULT_LANG])
	if row.has(FALLBACK_LANG):
		return str(row[FALLBACK_LANG])
	if row.has(DEFAULT_LANG):
		return str(row[DEFAULT_LANG])
	return key


static func tf(key: String, args: Array, lang := "") -> String:
	## 带 `%s` 的文案统一走这里，避免调用方自己拼语言分支。
	return t(key, lang) % args
