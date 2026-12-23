class_name Mention
extends RefCounted
## 「文本里提到另一张卡牌 / 一件道具」的**统一机制**（R168 · 规范 §4.38）。
##
## 契约（写文案的人只需要记住这一条）：
##   文案里把名字用 **「」括起来**（历史写法 `**…**` 也认）→ 只要这个名字命中**名字表**，
##   它就成了「提及」：**自动换色**、**鼠标悬浮看详情**、**命中矩形**由本模块交出。
##   对不上卡库 / 道具库的写法（纯引用、普通强调）一律原样保留 —— 宁可少标，
##   也不要标出一堆点开是空的「假链接」（规范 §4.10 纪律 4）。
##
## 给调用方的三件事：
##   ① 解析：`index()` / `resolve()` / `scan()`
##   ② 着色 + 命中矩形：`text_color()`，以及 `CardText.mark_mentions()` +
##      `CardText.draw_wrapped_hits()`（提及自动换色、交出 `hits` 数组）
##   ③ 画悬浮件：`tip_size()` / `draw_tip()`（卡牌画**真实卡面**、道具画名称+来源+完整说明），
##      以及 `draw_reference_block()`（「这条文案里提到的：…」附带块，
##      把被提及的卡 / 道具的名字 + 摘要一并列出来）
##
## 名字表**全工程只建一次**（卡 200+ / 道具 40+，每帧重建太浪费）；卡牌优先 ——
## 万一某张卡与某件道具同名，以卡面为准（与 R122 的既有口径一致）。

## ⚠️ UiTheme 有意不写 class_name（见 ui_theme.gd 顶部说明）→ 消费方必须 preload。
const UiTheme = preload("res://scripts/ui_theme.gd")

const PAD := 24.0            # 卡面浮窗内边距：必须 ≥ 徽章半径 20.24（规范 §4.10 纪律 3）
const CARD_SCALE := 2.4      # 卡面浮窗缩放（与事件页原口径一致）
## R303（用户口径）：**浮窗不能只给一张卡面** —— 战斗内卡面只剩卡名（`name_only`），
## 光看卡面读不到任何效果。现在浮窗 = 上半卡面（只作视觉识别）+ 下半**详细描述**：
## 「种类 · 费用 · 稀有度 / 数值 / 效果正文 / 每个字段的名字+解释 / 附魔」。
const TIP_W := 348.0         # 浮窗宽度（描述整宽折行，比原来 199 的窄条好读）
const TIP_PAD := 14.0
const TIP_CARD_H := 128.0    # 浮窗里那张卡面的高度（宽按卡面比例 63:76）
const TIP_INFO_GAP := 20.0   # 卡面与文字区之间（留出数值徽章外溢的余量）
const RELIC_W := 352.0       # 道具浮窗宽度
const RELIC_PAD := 14.0
## R476：道具浮窗底部「获得卡牌」块（关联卡 = relics.json 的 `card` 字段）。
## 尺寸与 `tip_size()` / `draw_tip()` 共用 —— 量法与画法不许各写一套。
const RELIC_CARD_HEAD_H := 26.0   # 分隔线 + 标题行占位
const RELIC_CARD_H := 84.0        # 卡面缩略高度（宽按卡面比例 63:76 收）
const BLOCK_HEAD := "这条文案里提到的"   # 附带块标题
const BLOCK_MAX_LINES := 3               # 每个被提及项最多列几行摘要
## R206：附带块行距**唯一口** —— `draw_reference_block()` 与 `block_height()` 共用，
## 两边各写一份数字就是「预算 90px、实画 110px」的经典错位来源。
const BLOCK_HEAD_H := 24.0     # 标题行 + 与第一项的间隔
const BLOCK_ITEM_H := 18.0     # 每项「· 种类「名字」」行占位
const BLOCK_LINE_H := 15.0     # 摘要每行
const BLOCK_GAP := 6.0         # 项与项之间
## R708：**裸名兜底** —— 文案里提到另一张卡时忘了加「」（R619 补过鸭窝一处，
## 幽光「回合开始时，将一张荧光草加入你的手卡」又漏一处），提及机制就认不到 →
## 奖励页 / 选卡界面那几个字点不出卡面。逐条补文案是补一处漏一处，所以在解析层兜底：
## 标记扫完之后，再把**裸出现的名字**按名字表认一遍。守两条纪律：
##   ① **最长优先** —— 「量产型俄倪厄」不许被「俄倪厄」抢先，「骷髅兵」不许被「骷髅」吃掉；
##   ② **歧义名跳过**（`BARE_SKIP`）—— 卡名本身就是日常动词的，正文里绝大多数是当普通词用：
##      「攻击力 +1」（攻击 8002）、「被标记的敌人」（标记 9224）、「击退 1 格」（击退 9004）。
##      标出来是满屏噪音，违背 §4.10 纪律 4「宁可少标」。**新增卡名若也是日常动词/通用词，
##      把它加进这张表**，否则那张卡的正文会被自己刷成一片金色。
const BARE_SKIP := ["攻击", "标记", "击退"]
const BARE_MIN_LEN := 2        # 单字名不参与裸名匹配（太容易蹭到正文里的常用字）

static var _index := {}      # name -> {kind, id}
static var _cards := {}      # id -> CardData
static var _relics := {}     # id -> RelicData
static var _tools := {}      # id -> TrapData（R986：事件文案里的「石头」这类工具）
static var _built := false
## R708：裸名表 —— `[[名字, ref], …]` 按**名字长度降序**（最长优先），懒建一次。
static var _bare := []
static var _bare_built := false
static var _bare_by_head := {}   # 首字符 → `_bare` 里的下标数组（同桶内仍按长度降序）
## R187 性能：`scan` 是纯函数（文案 → 提及列表），悬浮窗/附带块每次重绘都调。
## 缓存命中只剩字典查询；返回浅副本（条目 Dictionary 请勿原地改写）。
const SCAN_CACHE_MAX := 256
static var _scan_cache := {}


static func reset_cache() -> void:
	## 换过卡库 / 道具库数据后（正常流程不需要）可手动清一次。
	_index = {}
	_cards = {}
	_relics = {}
	_tools = {}
	_built = false
	_scan_cache = {}   # R187：名字表变了，文案扫描结果也一并作废
	_bare = []         # R708：裸名表跟着名字表一起作废
	_bare_built = false
	_bare_by_head = {}


static func index() -> Dictionary:
	## 名字 → {kind:"card"|"relic"|"tool", id:int}。懒建 + 缓存。
	if _built:
		return _index
	_built = true
	var idx := {}
	var cmap := {}
	var rmap := {}
	# R986：**同名卡别让敌方那张顶掉玩家那张** —— 枭熊 9213（玩家·传说）/ 9214（敌方单位）
	# 同名，原来是「后写覆盖」：顺序一变，洞穴事件「胜利后获得传说卡「枭熊」」的悬浮就
	# 弹成敌方单位。规则只在**已被玩家卡占名**时拦下敌方卡，其余保持原来的覆盖行为
	# （骷髅兵 1053/1054/1055 全为敌方单位，既有断言钉的是 1055，不许被这条规则改掉）。
	for c: CardData in CardRepo.load_json().all_cards():
		cmap[c.id] = c
		if c.card_name == "":
			continue
		if idx.has(c.card_name):
			var prev_ref: Dictionary = idx[c.card_name]
			var prev_card: CardData = cmap.get(int(prev_ref.get("id", -1)))
			var is_player_block := str(prev_ref.get("kind", "")) == "card" and prev_card != null and prev_card.group == "player" and c.group != "player"
			if is_player_block:
				continue
		var cur_ref := {"kind": "card", "id": c.id}
		idx[c.card_name] = cur_ref
		idx[GameI18n.card_name(c.id, c.card_name)] = cur_ref
	for r: RelicData in RelicRepo.load_json().all_relics():
		if r.relic_name != "" and not idx.has(r.relic_name):
			idx[r.relic_name] = {"kind": "relic", "id": r.id}
		var original_name := GameI18n.original(r.relic_name)
		if original_name != "" and not idx.has(original_name):
			idx[original_name] = {"kind": "relic", "id": r.id}
		rmap[r.id] = r
	# R986：**工具也进名字表** —— 事件文案会写到具体工具（奇异雕像「石头」7012 /
	# 休息处「烤肉」7007）。它们排在卡与道具**之后**，同名以卡面 / 道具为准。
	# ⚠️ 但工具**不进裸名表**（见 `_bare_table()`）：石头 / 锤子 / 大蒜这类词在正文里
	# 多半是普通名词，全标成金色就是满屏噪音 —— 只有写成「」才算提及。
	var tmap := {}
	for t: TrapData in TrapRepo.load_json().all_traps():
		if t.trap_name == "":
			continue
		if not idx.has(t.trap_name):
			idx[t.trap_name] = {"kind": "tool", "id": t.id}
		var t_orig := GameI18n.original(t.trap_name)
		if t_orig != "" and not idx.has(t_orig):
			idx[t_orig] = {"kind": "tool", "id": t.id}
		var t_local := GameI18n.trap_name(t.id, t.trap_name)
		if t_local != "" and not idx.has(t_local):
			idx[t_local] = {"kind": "tool", "id": t.id}
		tmap[t.id] = t
	_index = idx
	_cards = cmap
	_relics = rmap
	_tools = tmap
	return _index


static func resolve(name: String) -> Dictionary:
	var clean := name.strip_edges()
	var direct: Dictionary = index().get(clean, {})
	if not direct.is_empty():
		return direct
	return index().get(GameI18n.original(clean), {})


static func card_of(id: int) -> CardData:
	index()
	return _cards.get(id)


static func card_for(ref: Dictionary) -> CardData:
	## R488：引用可以**绑到卡组里的某一张实例**（可选键 `deck_index`）。
	## 为什么需要：同名卡在卡组里可能一张带附魔 / 本局成长、另一张是白板，
	## 只按 id 取到的是**卡库原卡**（附魔与成长全丢）——「湖中仙女 · 谎言」要显示的
	## 正是「即将失去的那一张」，必须原样带出来。越界 / 无实例 → 退回卡库原卡。
	if ref.has("deck_index"):
		var di := int(ref["deck_index"])
		if di >= 0:
			var inst := RunState.card_with_mod(CardRepo.load_json(), di)
			if inst != null:
				return inst
	return card_of(int(ref.get("id", -1)))


static func relic_of(id: int) -> RelicData:
	index()
	return _relics.get(id)


static func tool_of(id: int) -> TrapData:
	## R986：工具（traps.json）。事件页的「石头」/ 奖励页的工具胶囊都从这里取。
	index()
	return _tools.get(id)


static func scan(text: String) -> Array:
	## 文案里出现过的（已登记的）提及：去重、按首次出现顺序。
	## 返回 [{name, token, kind, id}]；`token` 是原文里那一段（带标记的「名字」/ **名字**，
	## 或 R708 的裸名字）。切分本身交给 `split_text()` —— 见那里的两条纪律。
	## ⚠️ R187：返回缓存的**浅副本** —— 条目 Dictionary 请勿原地改写。
	if _scan_cache.has(text):
		return (_scan_cache[text] as Array).duplicate()
	var out: Array = []
	var seen := {}
	for part: Dictionary in split_text(text):
		var nm := str(part["name"])
		if nm == "" or seen.has(nm):
			continue
		seen[nm] = true
		var ref: Dictionary = part["ref"]
		out.append({"name": nm, "token": str(part["text"]),
				"kind": str(ref["kind"]), "id": int(ref["id"])})
	if _scan_cache.size() >= SCAN_CACHE_MAX:
		_scan_cache.clear()
	_scan_cache[text] = out
	return out.duplicate()


static func split_text(text: String) -> Array:
	## R708：把一段文案切成「普通文字 / 提及」交替的片段：`[{text, name, ref}]`
	## （`name` 为空 = 普通文字）。**全工程唯一的提及切分口** —— `scan()` 与
	## `CardText.mark_mentions()` 都走这里；两边各自扫一遍，才会出现「能看见颜色却点不出卡」。
	## 顺序：先认**带标记**的（「名字」/ «名字» / **名字**），再在剩下的文字里认**裸名**。
	var out: Array = []
	var buf := ""
	var i := 0
	var n := text.length()
	while i < n:
		var hit := _marked_at(text, i)
		if hit.is_empty():
			hit = _bare_at(text, i)
		if hit.is_empty():
			buf += text[i]
			i += 1
			continue
		if buf != "":
			out.append({"text": buf, "name": "", "ref": {}})
			buf = ""
		out.append({"text": text.substr(i, int(hit["end"]) - i),
				"name": str(hit["name"]), "ref": hit["ref"]})
		i = int(hit["end"])
	if buf != "":
		out.append({"text": buf, "name": "", "ref": {}})
	return out


static func _marked_at(text: String, i: int) -> Dictionary:
	## `i` 处是不是一个**带标记**的提及：「名字」/ «名字» / **名字**。
	## 标记里写的东西对不上名字表 → 原样留着（不当提及，也不在里面再找裸名）。
	var n := text.length()
	var nm := ""
	var end := -1
	if text[i] == "「" or text[i] == "«":
		var closer := "」" if text[i] == "「" else "»"
		var j := text.find(closer, i + 1)
		if j < 0:
			return {}
		nm = text.substr(i + 1, j - i - 1)
		end = j + 1
	elif text[i] == "*" and i + 1 < n and text[i + 1] == "*":
		var k := text.find("**", i + 2)
		if k < 0:
			return {}
		nm = text.substr(i + 2, k - i - 2)
		end = k + 2
	else:
		return {}
	var ref := resolve(nm)
	if nm == "" or ref.is_empty():
		return {}
	return {"start": i, "end": end, "name": nm, "ref": ref}


static func _bare_table() -> void:
	## R708：裸名表懒建 —— 名字长度降序（最长优先）+ 首字符分桶（省掉整表遍历）。
	if _bare_built:
		return
	_bare_built = true
	var idx := index()
	var rows: Array = []
	for nm: String in idx:
		if nm.length() < BARE_MIN_LEN or BARE_SKIP.has(nm):
			continue
		# R986：工具只在「」标记里生效 —— 裸名匹配留给卡与道具。
		if str((idx[nm] as Dictionary).get("kind", "")) == "tool":
			continue
		rows.append([nm, idx[nm]])
	rows.sort_custom(func(a, b): return String(a[0]).length() > String(b[0]).length())
	_bare = rows
	_bare_by_head = {}
	for k in rows.size():
		var head: String = String(rows[k][0]).substr(0, 1)
		if not _bare_by_head.has(head):
			_bare_by_head[head] = []
		(_bare_by_head[head] as Array).append(k)


static func _bare_at(text: String, i: int) -> Dictionary:
	## R708：`i` 处能匹配到的**最长**裸名（同位置按长度降序排过，第一个命中即最长）。
	_bare_table()
	var heads: Array = _bare_by_head.get(text[i], [])
	if heads.is_empty():
		return {}
	var rest := text.length() - i
	for k: int in heads:
		var row: Array = _bare[k]
		var nm: String = String(row[0])
		if rest >= nm.length() and text.substr(i, nm.length()) == nm:
			return {"start": i, "end": i + nm.length(), "name": nm, "ref": row[1]}
	return {}


static func text_color(base: Color) -> Color:
	## 提及名在**当前底色**上的强调色：浅底 / 暗底都是金黄 ——
	## R1089 店长口径：可关联到卡和道具的文本统一改成金黄色（浅底 #d4a017 配深褐描边保可读）。
	## 保证「提到名字」永远比正文醒目、而且两种底色上都读得清。
	return UiTheme.MENTION_ON_LIGHT if base.get_luminance() > 0.45 else UiTheme.MENTION_ON_DARK


static func text_color_on(bg: Color) -> Color:
	## R206：按**真实底色**挑提及强调色（浅底金黄 / 暗底亮金；R1089 起浅底也走金黄）。
	## ⚠️ `text_color()` 的判据看的是**正文色**亮度 —— 只在「正文色与底色明暗相反」时才对。
	## 羊皮纸面板上正文用深蓝 `#2a5a8a`，会被误判成暗底 → 亮金 `#f2c14e` 画在奶油色上
	## 只剩 1.6:1：「这条文案里提到的」那行与提及名几乎看不见（R206 用户反馈）。
	## 只要有明确底色，一律走这里。
	return UiTheme.MENTION_ON_LIGHT if bg.get_luminance() > 0.45 else UiTheme.MENTION_ON_DARK


static func same(a: Dictionary, b: Dictionary) -> bool:
	## 两个引用是不是同一张卡 / 同一件道具（悬浮高亮判定用）。
	if a.is_empty() != b.is_empty():
		return false
	if a.is_empty():
		return true
	return str(a.get("kind", "")) == str(b.get("kind", "")) \
			and int(a.get("id", -1)) == int(b.get("id", -1))


static func label_of(ref: Dictionary) -> String:
	## 人类可读的名字（找不到就返回空串）。
	var kid := int(ref.get("id", -1))
	match str(ref.get("kind", "")):
		"card":
			var c := card_of(kid)
			return GameI18n.card_name(c.id, c.card_name) if c != null else ""
		"tool":
			var t := tool_of(kid)
			return GameI18n.trap_name(t.id, t.trap_name) if t != null else ""
	var r := relic_of(kid)
	return r.relic_name if r != null else ""


static func kind_label(ref: Dictionary) -> String:
	match str(ref.get("kind", "")):
		"card":
			return GameI18n.ui("shared", "MENTION_KIND_CARD", "卡牌")
		"tool":
			return GameI18n.ui("shared", "MENTION_KIND_TOOL", "工具")
	return GameI18n.ui("shared", "MENTION_KIND_RELIC", "道具")


static func relic_tip_metrics(font: Font, font_bold: Font, n_lines: int) -> Dictionary:
	## R394（用户报「道具弹窗名字和效果重叠」，占卜室的泉水 / 思想钢印都能看到）：
	## 道具浮窗的**唯一版式**，`tip_size()` 与 `draw_tip()` 共用 —— 量法与画法不再各写一套。
	##
	## ⚠️ 根因：`draw_string(pos)` 的 pos 是**基线**（不是顶边）。旧代码按「顶边」排三行：
	##   名称基线 p+16（20px）、类型基线 p+34（12px）、正文基线 p+45（14px）——
	##   正文顶边 ≈ p+31，正好压在类型行（基线 p+34、字身 p+25~p+38）上。
	## 现在一律用字体的 ascent / descent 往下推：谁的字号变了，间距自己跟着变。
	var p := RELIC_PAD
	var asc_n := font_bold.get_ascent(UiTheme.FS_SUBHEAD)
	var dsc_n := font_bold.get_descent(UiTheme.FS_SUBHEAD)
	var asc_t := font.get_ascent(UiTheme.FS_CAPTION)
	var dsc_t := font.get_descent(UiTheme.FS_CAPTION)
	var asc_d := font.get_ascent(UiTheme.FS_LABEL)
	var dsc_d := font.get_descent(UiTheme.FS_LABEL)
	var name_base := p + asc_n
	var tag_base := name_base + dsc_n + 5.0 + asc_t
	var desc_base := tag_base + dsc_t + 8.0 + asc_d
	# R631：行距取字体真实行高（写死的 19 配 FS_LABEL 会叠字）；量法与画法共用这一个数。
	var line: float = maxf(font.get_height(UiTheme.FS_LABEL), 19.0)
	var h := desc_base + maxf(0.0, float(n_lines - 1)) * line + dsc_d + p
	return {"name_base": name_base, "tag_base": tag_base, "desc_base": desc_base,
			"line": line, "h": h}


static func tip_size(font: Font, ref: Dictionary) -> Vector2:
	## 悬浮件尺寸（不含位置）。
	if str(ref.get("kind", "")) == "card":
		var card := card_for(ref)
		if card == null:
			return Vector2(TIP_W, TIP_PAD * 2.0)
		var h := TIP_PAD * 2.0 + TIP_CARD_H + TIP_INFO_GAP \
				+ _blocks_h(font, _card_tip_blocks(card), TIP_W - TIP_PAD * 2.0)
		return Vector2(TIP_W, h)
	# R986：**工具**与道具共用同一套版式（名称 + 类型 + 说明），只是正文来自 traps.json、
	# 也没有「获得卡牌」那一块。
	var w := RELIC_W
	var body := ""
	var extra := 0.0
	if str(ref.get("kind", "")) == "tool":
		var td := tool_of(int(ref.get("id", -1)))
		if td != null:
			body = GameI18n.trap_desc(td.id, td.desc)
	else:
		var rel := relic_of(int(ref.get("id", -1)))
		if rel != null:
			body = rel.desc_display()
			# R476：会加卡的道具多留一块「获得卡牌」
			if rel.granted_card() > 0:
				extra = RELIC_CARD_HEAD_H + RELIC_CARD_H + 20.0
	var lines: Array[String] = CardFace.wrap_text(font, body, w - RELIC_PAD * 2.0,
			UiTheme.FS_LABEL)
	var m := relic_tip_metrics(font, UiTheme.font_bold(), lines.size())
	return Vector2(w, float(m["h"]) + extra)


static func block_height(font: Font, font_bold: Font, text: String, w: float,
		head_h := 32.0) -> float:
	## 「提到的卡 / 道具」附带块需要多高（0 = 这条文案没有提及）。
	## 调用方拿它去算悬浮窗总高，好让**一个**边框把摘要一起框住。
	## `head_h`：标题那一行的占位 —— 悬浮窗预留 **32**（= `BLOCK_HEAD_H` 24 + 8px 间距），
	## 面板内要跟 `draw_reference_block()` 的行距**严格同源**就传 `BLOCK_HEAD_H`（R206）。
	## ⚠️ 每项 / 摘要 / 项间距一律用上面的 `BLOCK_*` 常量，别再写字面量。
	var refs := scan(text)
	if refs.is_empty():
		return 0.0
	var h := head_h
	for r: Dictionary in refs:
		h += BLOCK_ITEM_H + float(summary_lines(font, r, w - 14.0).size()) * BLOCK_LINE_H \
				+ BLOCK_GAP
	return h


static func draw_tip(canvas: CanvasItem, font: Font, font_bold: Font,
		ref: Dictionary, top_left: Vector2, extra_bottom := 0.0,
		block_text := "") -> float:
	## 在 `top_left` 处画**整套**悬浮件：暗底 + 金边（与事件页 / 奖励悬浮窗同一语言）。
	## 卡牌 → 真实卡面（与图鉴 / 战场同一套 `CardFace`，所见即所得）；
	## 道具 → 名称 + 「类型 · 来源」+ 完整说明（按面板宽折行）。
	var sz := tip_size(font, ref)
	var frame := Rect2(top_left, Vector2(sz.x, sz.y + extra_bottom))
	UiTheme.draw_info_card(canvas, frame)
	if str(ref.get("kind", "")) == "card":
		var card := card_for(ref)
		if card == null:
			return 0.0
		# 卡面居中、只画卡名与数值徽章（效果写在下半，不挤在一张小卡上）
		var cw := TIP_CARD_H * 63.0 / 76.0
		var cx := frame.position.x + (sz.x - cw) * 0.5
		CardFace.draw(canvas, card, Rect2(Vector2(cx, frame.position.y + TIP_PAD),
				Vector2(cw, TIP_CARD_H)), card.health, false, false, font, font_bold,
				-1, false, false, true)
		_draw_card_tip_body(canvas, font, font_bold, card, frame,
				frame.position.y + TIP_PAD + TIP_CARD_H + TIP_INFO_GAP)
		return _draw_tip_block(canvas, font, font_bold, frame, sz, extra_bottom, block_text)
	# R986：道具与工具同一条画法（工具没有「获得卡牌」块）。
	var rel: RelicData = null
	var title := ""
	var tag := ""
	var body := ""
	if str(ref.get("kind", "")) == "tool":
		var td := tool_of(int(ref.get("id", -1)))
		if td == null:
			return 0.0
		title = GameI18n.trap_name(td.id, td.trap_name)
		tag = kind_label(ref)
		body = GameI18n.trap_desc(td.id, td.desc)
	else:
		rel = relic_of(int(ref.get("id", -1)))
		if rel == null:
			return 0.0
		title = rel.relic_name
		tag = rel.tag_line()
		body = rel.desc_display()
	var p := RELIC_PAD
	var inner := RELIC_W - p * 2.0
	var lines := CardFace.wrap_text(font, body, inner, UiTheme.FS_LABEL)
	var m := relic_tip_metrics(font, font_bold, lines.size())
	# R343：名字色 = 徽章色的「传奇提亮版」（普通道具仍是徽章色，观感不变）。
	canvas.draw_string(font_bold, Vector2(frame.position.x + p,
			frame.position.y + float(m["name_base"])),
			title, HORIZONTAL_ALIGNMENT_LEFT, inner,
			UiTheme.FS_SUBHEAD, UiTheme.PAGE_INK)
	canvas.draw_string(font, Vector2(frame.position.x + p,
			frame.position.y + float(m["tag_base"])),
			tag, HORIZONTAL_ALIGNMENT_LEFT,
			inner, UiTheme.FS_CAPTION, UiTheme.PAGE_MUTED)
	var y := frame.position.y + float(m["desc_base"])
	for t: String in lines:
		canvas.draw_string(font, Vector2(frame.position.x + p, y), t,
				HORIZONTAL_ALIGNMENT_LEFT, inner, UiTheme.FS_LABEL, UiTheme.PAGE_INK)
		y += float(m["line"])
	# R476：这件道具会加进卡组的那张卡（没有就什么都不多出来）
	if rel != null:
		_draw_relic_card(canvas, font, font_bold, rel, frame, y)
	return _draw_tip_block(canvas, font, font_bold, frame, sz, extra_bottom, block_text)


static func _card_tip_blocks(card: CardData) -> Array:
	## 卡牌浮窗下半段的**文字块**（R303）。顺序 = 基本信息 → 效果 → 字段 → 附魔。
	## ⚠️ 文案与配色全部读数据层（`CardData` 的字段 / 附魔表），界面里不写特例。
	var out: Array = []
	out.append({"segs": [{"text": GameI18n.ui("shared", "MENTION_CARD_TIP_META", "%s · %d 费 · %s") % [card.kind, card.cost,
			card.rarity_name()]}],
			"col": UiTheme.PAGE_MUTED, "size": UiTheme.FS_CAPTION, "line": 17.0, "gap": 0.0})
	if card.kind == "盟友" or card.kind == "工事":
		out.append({"segs": [{"text": CardFace.stats_line(card)}],
				"col": UiTheme.PAGE_MUTED, "size": UiTheme.FS_CAPTION, "line": 17.0, "gap": 2.0})
	out.append({"segs": [{"text": GameI18n.ui("shared", "MENTION_SECTION_EFFECT", "效果"), "bold": true}], "col": UiTheme.ADVENTURE_FOREST,
			"size": UiTheme.FS_CAPTION, "line": 16.0, "gap": 9.0})
	out.append({"segs": CardText.parse_card(card), "col": UiTheme.PAGE_INK,
			"size": UiTheme.FS_LABEL, "line": 19.0, "gap": 3.0})
	if not card.affixes.is_empty():
		out.append({"segs": [{"text": GameI18n.ui("shared", "MENTION_SECTION_AFFIX", "字段"), "bold": true}], "col": UiTheme.ADVENTURE_FOREST,
				"size": UiTheme.FS_CAPTION, "line": 16.0, "gap": 10.0})
		for a: String in card.affixes:
			out.append({"segs": [{"text": CardData.affix_label(a), "bold": true},
					{"text": "：" + CardData.affix_desc(a)}],
					"col": UiTheme.PAGE_INK, "size": UiTheme.FS_CAPTION, "line": 17.0, "gap": 4.0})
	if card.has_enchant():
		out.append({"segs": [
				{"text": GameI18n.ui("shared", "MENTION_ENCHANT_WITH_DESC", "附魔 · %s：%s") % [
						CardData.enchant_title(card), CardData.enchant_desc(card.enchant)], "bold": true}],
				"col": UiTheme.ADVENTURE_FOREST, "size": UiTheme.FS_CAPTION,
				"line": 17.0, "gap": 8.0})
	return out


static func _blocks_h(font: Font, blocks: Array, w: float) -> float:
	## 文字块总高 —— 与 `_draw_card_tip_body()` **共用同一个折行口**
	## （`CardText.wrap_segments`），测量与绘制不会各算一套（那是「字戳出框」的老病根）。
	var fb := UiTheme.font_bold()
	var h := 0.0
	for b: Dictionary in blocks:
		var size := int(b["size"])
		var n := CardText.wrap_segments(font, fb, b["segs"], w, size).size()
		h += float(b["gap"]) + float(n) * float(b["line"])
	return h


static func _draw_card_tip_body(canvas: CanvasItem, font: Font, font_bold: Font,
		card: CardData, frame: Rect2, y: float) -> float:
	## 画下半段文字（逐块推进 y）。提及名在暗底上用亮金（`bg_col` 传浮窗底色，
	## 别让它拿正文色去猜亮度 —— R206 的老坑）。
	var x := frame.position.x + TIP_PAD
	var w := frame.size.x - TIP_PAD * 2.0
	for b: Dictionary in _card_tip_blocks(card):
		var size := int(b["size"])
		y += float(b["gap"])
		var asc := float(font.get_ascent(size))
		var res := CardText.draw_wrapped_hits(canvas, font, font_bold, b["segs"], x, y + asc,
				w, size, float(b["line"]), b["col"], -1.0, -1.0, UiTheme.PAGE_PAPER)
		y = float(res.get("y", y + asc)) - asc
	return y


static func _draw_relic_card(canvas: CanvasItem, font: Font, font_bold: Font,
		rel: RelicData, frame: Rect2, y0: float) -> void:
	## R476：道具浮窗底部「获得卡牌」—— 左卡面缩略、右卡名 / 数值 / 效果。
	## `y0` = 说明正文最后一行之后的基线（调用方刚 `y += line` 的位置）。
	## 关系唯一来源 = `RelicData.granted_card()`（relics.json 的 `card` 字段）。
	var cid := rel.granted_card()
	if cid <= 0:
		return
	var card := card_of(cid)
	if card == null:
		return
	var p := RELIC_PAD
	var ix := frame.position.x + p
	var iw := RELIC_W - p * 2.0
	var head_base := y0 + RELIC_CARD_HEAD_H - 8.0
	canvas.draw_line(Vector2(ix, head_base - 15.0), Vector2(ix + iw, head_base - 15.0),
			UiTheme.ADVENTURE_BRASS, 1.0)
	canvas.draw_string(font, Vector2(ix, head_base), GameI18n.ui("shared", "MENTION_GRANTED_CARD_HEAD", "获得卡牌"),
			HORIZONTAL_ALIGNMENT_LEFT, iw, UiTheme.FS_CAPTION, UiTheme.ADVENTURE_FOREST)
	var cw: float = RELIC_CARD_H * 63.0 / 76.0
	# +10（不是 +6）：数值徽章会外溢卡框，贴太近会压到上面那行标题。
	var cpos := Vector2(ix, head_base + 18.0)
	CardFace.draw(canvas, card, Rect2(cpos, Vector2(cw, RELIC_CARD_H)), card.health,
			false, false, font, font_bold, -1, false, false, true)
	var tx: float = cpos.x + cw + 12.0
	var tw: float = iw - cw - 12.0
	var ty: float = cpos.y + 14.0
	canvas.draw_string(font_bold, Vector2(tx, ty), card.card_name,
			HORIZONTAL_ALIGNMENT_LEFT, tw, UiTheme.FS_LABEL, UiTheme.PAGE_INK)
	ty += 19.0
	canvas.draw_string(font, Vector2(tx, ty), GameI18n.ui("shared", "MENTION_GRANTED_CARD_META", "%s · %d 费 · %s") % [card.kind,
			card.cost, CardFace.stats_line(card)], HORIZONTAL_ALIGNMENT_LEFT, tw,
			UiTheme.FS_CAPTION, UiTheme.PAGE_MUTED)
	ty += 17.0
	var bottom: float = cpos.y + RELIC_CARD_H - 2.0
	for ln: String in CardFace.wrap_text(font, card.effect_text, tw, UiTheme.FS_CAPTION):
		if ty > bottom:
			break
		canvas.draw_string(font, Vector2(tx, ty), ln, HORIZONTAL_ALIGNMENT_LEFT, tw,
				UiTheme.FS_CAPTION, UiTheme.PAGE_INK)
		# 行距走 `BLOCK_LINE_H`：mention.gd 里不许再出现行距字面量（R206 的守卫会报）。
		ty += BLOCK_LINE_H


static func _draw_tip_block(canvas: CanvasItem, font: Font, font_bold: Font,
		frame: Rect2, sz: Vector2, extra_bottom: float, block_text: String) -> float:
	## 悬浮窗底部那段「提到的卡 / 道具」摘要（extra_bottom > 0 才有位置）。
	if extra_bottom <= 0.0 or block_text == "":
		return 0.0
	var blk := draw_reference_block(canvas, font, font_bold, block_text,
			frame.position.x + PAD, frame.position.y + sz.y + 16.0,
			sz.x - PAD * 2.0, UiTheme.PAGE_INK)
	return float(blk["y"])


static func summary_lines(font: Font, ref: Dictionary, max_w: float, max_lines := BLOCK_MAX_LINES) -> Array:
	## 一处提及的摘要（折好行、最多 max_lines 行，超出以「…」收尾）。
	var out: Array = []
	var body := ""
	if str(ref.get("kind", "")) == "card":
		var c := card_for(ref)
		if c == null:
			return out
		var stats := CardFace.stats_line(c)
		var eff := CardText.naturalize_card(c).replace("\n", " ").strip_edges()
		body = GameI18n.ui("shared", "MENTION_CARD_SUMMARY_META", "%s · %d 费 · %s%s") % [c.kind, c.cost, stats,
				("；" + eff) if eff != "" else ""]
	else:
		if str(ref.get("kind", "")) == "tool":
			var t := tool_of(int(ref.get("id", -1)))
			if t == null:
				return out
			body = "%s；%s" % [kind_label(ref),
					CardText.naturalize(GameI18n.trap_desc(t.id, t.desc)).replace("\n", " ").strip_edges()]
		else:
			var r := relic_of(int(ref.get("id", -1)))
			if r == null:
				return out
			body = "%s；%s" % [r.tag_line(),
					CardText.naturalize(r.desc).replace("\n", " ").strip_edges()]
	var lines: Array[String] = CardFace.wrap_text(font, body, max_w, UiTheme.FS_CAPTION)
	for i in lines.size():
		if i >= max_lines:
			break
		var t: String = lines[i]
		if i == max_lines - 1 and lines.size() > max_lines:
			t = t + "…"
		out.append(t)
	return out


static func draw_reference_block(canvas: CanvasItem, font: Font, font_bold: Font,
		text: String, x: float, y: float, w: float, base_col: Color,
		draw_head := true, max_y := -1.0, bg_col := Color(0, 0, 0, 0)) -> Dictionary:
	## 「这条文案里提到的：…」附带块 —— 把被提及的卡 / 道具**名字 + 摘要**一并列出来
	## （用户口径 R168：卡片文本提到另一张卡牌时，看这张卡的详情要能顺带看到那张卡）。
	## 返回 `{y: 画完后的基线, hits: [{rect, name, kind, id}]}`，`hits` 交给悬浮层即可。
	var refs := scan(text)
	var res := {"y": y, "hits": []}
	if refs.is_empty():
		return res
	var ty := y
	var hits: Array = []
	var mcol := text_color(base_col)
	if bg_col.a > 0.0:
		mcol = text_color_on(bg_col)   # R206：有真实底色就按底色挑，别拿正文色猜
	if draw_head:
		canvas.draw_line(Vector2(x, ty - 7.0), Vector2(x + w, ty - 7.0),
				Color(base_col.r, base_col.g, base_col.b, 0.22), 1.0)
		if max_y >= 0.0 and ty + 22.0 > max_y:
			return res
		canvas.draw_string(font_bold, Vector2(x, ty + 6.0), GameI18n.ui("shared", "MENTION_BLOCK_HEAD", BLOCK_HEAD),
				HORIZONTAL_ALIGNMENT_LEFT, w, UiTheme.FS_CAPTION, base_col)
		ty += BLOCK_HEAD_H
	for r: Dictionary in refs:
		if max_y >= 0.0 and ty + 16.0 > max_y:
			break
		var nm := str(r["name"])
		var head := "· %s「%s」" % [kind_label(r), nm]
		var hw: float = font_bold.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1,
				UiTheme.FS_CAPTION).x
		var hrect := Rect2(x - 3.0, ty - 12.0, hw + 6.0, 18.0)
		canvas.draw_rect(hrect, Color(mcol.r, mcol.g, mcol.b, 0.14), true)
		canvas.draw_string(font_bold, Vector2(x, ty), head,
				HORIZONTAL_ALIGNMENT_LEFT, w, UiTheme.FS_CAPTION, mcol)
		# R206：这里原来还画一条下划线，压着 12 号字的字底（底衬底边也在同一高度）
		# → 两重装饰叠成「文字被上下夹住」；底衬已足够表达「这里能悬浮看详情」，删掉。
		hits.append({"rect": hrect,
				"name": nm, "kind": str(r["kind"]), "id": int(r["id"])})
		ty += BLOCK_ITEM_H
		for line: String in summary_lines(font, r, w - 14.0):
			if max_y >= 0.0 and ty > max_y:
				break
			canvas.draw_string(font, Vector2(x + 12.0, ty), line,
					HORIZONTAL_ALIGNMENT_LEFT, w - 12.0, UiTheme.FS_CAPTION,
					Color(base_col.r, base_col.g, base_col.b, 0.78))
			ty += BLOCK_LINE_H
		ty += BLOCK_GAP
	res["y"] = ty
	res["hits"] = hits
	return res
