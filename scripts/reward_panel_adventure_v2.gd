extends "res://scripts/reward_panel.gd"
## Additive adventure variant. Original RewardPanel and layered assets remain intact.

func _layer_image(key: String, rect: Rect2) -> void:
	var name := "reward_adventure_v2/" + key
	var tex := UiAssets.get_tex(name)
	if tex == null:
		tex = UiAssets.get_tex("reward_layered/" + key)
	if tex == null:
		return
	_root.draw_texture_rect(tex, rect, false)


func _draw_reward_heading(pr: Rect2) -> void:
	# R1063（店长：「卡牌奖励」四个字没有居中）：
	# 这张题签素材就是**一整块圆角横幅**（量过 alpha：可见区 0.2%..99.8%，左右对称），
	# 旧写法却按「34%..94% 的可见主体」居中 —— 中心被推到 64% 处，字自然偏右。
	# 现在直接对整块 rr 居中；浅色水彩底上改用 PAGE_INK 深棕字（与地图「冒险地图」标题同款），
	# 原来的 f1ddb1 淡奶金在这块浅绿底上对比度太低。
	var rr := Rect2(pr.position.x - 18, pr.position.y - 54, 340, 104)
	_layer_image("01", rr)
	var fs := 30
	var text := GameI18n.ui("reward", "REWARD_CARD_HEADING", "卡牌奖励")
	var baseline := rr.get_center().y + (_font_bold.get_ascent(fs) - _font_bold.get_descent(fs)) * 0.5
	_root.draw_string(_font_bold, Vector2(rr.position.x, baseline), text,
			HORIZONTAL_ALIGNMENT_CENTER, rr.size.x, fs, UiTheme.PAGE_INK)


func _draw_card_detail(cands: Array) -> void:
	## R502：按店长的 GPT 参考稿重排 —— 奶油圆角详情盒、左侧棕色卡名题签、
	## 右侧青色「效果」胶囊。信息口径不变：编号 / 种类 / 费用 / 稀有度 / 数值 /
	## 完整效果与提及命中全部保留；悬停优先，触屏读已点选。
	var idx := _hover_card if _hover_card >= 0 else _pick_sel
	if idx < 0 or idx >= cands.size():
		return
	var card: CardData = _repo_cards.get_card(int(cands[idx]))
	if card == null:
		return
	var pr2 := _cards_panel_rect()
	var bw := minf(880.0, pr2.size.x - 120.0)
	var bx := pr2.get_center().x - bw / 2.0
	var top := _cards_y() + CARD_H + 40.0       # 让开卡下的稀有度胶囊
	var pad := 12.0
	var col_w := 194.0
	var ex := bx + pad + col_w + 28.0
	var ew := bx + bw - pad - ex
	var bg := REWARD_DETAIL
	var ink := Color("465a54")
	var stats := CardFace.stats_line(card)
	var segs := CardText.parse(card.effect_text)
	var stat_lines := 0
	if stats != "":
		stat_lines = CardFace.wrap_text(_font, stats, col_w, UiTheme.FS_CAPTION).size()
	var eff_lines: int = CardText.wrap_segments(_font, _font_bold, segs, ew, 13).size()
	var right_h := 48.0 + float(eff_lines) * 19.0
	# R632：关键字行也占高度（最多两行）→ 详情盒跟着长高，否则最后一行会被盒底裁掉（右侧效果文短的时候，左栏就是最高的一列）。
	var kw_lines := CardFace.keyword_line_count(_font, card, col_w)
	var left_h := 64.0 + float(stat_lines) * 17.0 + float(kw_lines) * 17.0
	var avail := _btn_confirm_rect().position.y - top - 16.0         # 下方胶囊按钮与留白
	var box_h := clampf(maxf(left_h, right_h) + pad, minf(128.0, avail), minf(DETAIL_STRIP_H, avail))
	var box := Rect2(bx, top, bw, box_h)
	_layer_image("08", box)
	var sx := bx + pad + col_w + 12.0
	_root.draw_line(Vector2(sx, box.position.y + 14.0),
			Vector2(sx, box.end.y - 14.0), Color(0.35, 0.30, 0.20, 0.22), 1.0, true)
	# 左栏：棕色斜切题签 + 元信息 + 数值。
	var lx := bx + pad
	var name_w := clampf(_font_bold.get_string_size(card.card_name,
			HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_SUBHEAD).x + 42.0, 126.0, col_w)
	var ny := box.position.y + 10.0
	_root.draw_string(_font_bold, Vector2(lx, ny + 22.0), card.card_name,
			HORIZONTAL_ALIGNMENT_CENTER, name_w - 12.0, UiTheme.FS_SUBHEAD, REWARD_TEXT)
	var ly := ny + 44.0
	_root.draw_string(_font, Vector2(lx, ly),
			"%s · %d 费 · %s" % [card.kind, card.cost, card.rarity_name()],
			HORIZONTAL_ALIGNMENT_LEFT, col_w, UiTheme.FS_CAPTION, UiTheme.INK_600)
	ly += 19.0
	if stats != "":
		for t: String in CardFace.wrap_text(_font, stats, col_w, UiTheme.FS_CAPTION):
			_root.draw_string(_font, Vector2(lx, ly), t,
					HORIZONTAL_ALIGNMENT_LEFT, col_w, UiTheme.FS_CAPTION, UiTheme.INK_600)
			ly += 17.0
	# R632：关联关键字（特性 / 字段 / 机制词条）—— 卡面只留卡名，这里补上「这张卡挂着什么」。
	# 最多两行、装不下以「…」收尾；悬停卡面时 `_draw_affix_index()` 给可解释词的说明。
	ly += 3.0
	CardFace.draw_keyword_line(_root, _font, card, lx, ly, col_w, 2,
			box.end.y - pad, UiTheme.INK_800)
	# 右栏：青色标签 + 效果全文（提及仍由 CardText 统一上色与命中）。
	_round_box(Rect2(ex, box.position.y + 11.0, 64.0, 22.0), 11.0,
			Color("4a5672"), Color(0, 0, 0, 0), false)
	_root.draw_string(_font_bold, Vector2(ex, box.position.y + 27.0), "效果",
			HORIZONTAL_ALIGNMENT_CENTER, 64.0, UiTheme.FS_CAPTION, Color("ffffff"))
	var res := CardText.draw_wrapped_hits(_root, _font, _font_bold, segs, ex,
			box.position.y + 51.0, ew, 13, 19.0, ink, box.end.y - pad, -1.0, bg)
	_mention_hits = res["hits"]




func _draw_entry_icon(e: Dictionary, center: Vector2) -> void:
	# R1095（店长：道具奖励直接用道具图标、工具奖励直接用工具图标）：
	# 这两类之前只贴通用类别图（reward_icons/relic、reward_icons/tool），
	# 现在优先取**那件道具/工具自己的**图标（与详情标题、商店格同一个取图口），
	# 取得到就直接贴；取不到才退回原来的通用类别图 / 色盾。
	if str(e.get("kind", "")) == "relic":
		var rtex := UiAssets.relic_icon(int(e.get("id", 0)))
		if rtex != null:
			_root.draw_texture_rect(rtex, Rect2(center - Vector2(32, 32), Vector2(64, 64)), false)
			return
	if str(e.get("kind", "")) == "tool":
		var ttex := UiAssets.trap_icon(int(e.get("id", 0)))
		if ttex != null:
			_root.draw_texture_rect(ttex, Rect2(center - Vector2(32, 32), Vector2(64, 64)), false)
			return
	var key := str(e.get("kind", "cards"))
	if key == "cards" and bool(e.get("legendary", false)):
		key = "legendary"
	# R674：大宝箱二选一（relic_or_key）没有专属图，原来退化成金盾色盾 —— 与同一列表里
	# 普通道具条目的图标风格打架。改用低难度大宝箱（kind = relic）那个图标。
	if key == "relic_or_key":
		key = "relic"
	var tex := UiAssets.small_icon("reward_icons/" + key, 64)
	if tex == null:
		super._draw_entry_icon(e, center)
		return
	_root.draw_texture_rect(tex, Rect2(center - Vector2(32, 32), Vector2(64, 64)), false)
