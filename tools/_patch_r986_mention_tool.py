# -*- coding: utf-8 -*-
"""R986：把「工具」纳入提及机制（奇异雕像的「石头」悬浮不出来）。

事件文案会写「石头」7012 / 「烤肉」7007，但 `Mention.index()` 只建了卡 + 道具 →
`「石头」` 解析不到，点上去没有任何反应（用户报「奇异雕像没有正确关联到石头」）。

两个纪律：
  ① 工具进名字表，**但只在「」标记里生效**（不进裸名表）——「石头 / 锤子 / 大蒜」
     在正文里多半是普通名词，全标成金色就是满屏噪音。
  ② 浮窗沿用道具那套「名称 + 类型 + 说明」版式，不新造第二种。
"""
import io

P = "scripts/mention.gd"
src = io.open(P, "r", encoding="utf-8", newline="").read()


def sub(old, new, tag):
    global src
    assert src.count(old) == 1, "[%s] 锚点命中 %d 次" % (tag, src.count(old))
    src = src.replace(old, new)


# ---- 1) 缓存位 ----
sub(
    "static var _relics := {}     # id -> RelicData\n",
    "static var _relics := {}     # id -> RelicData\n"
    "static var _tools := {}      # id -> TrapData（R986：事件文案里的「石头」这类工具）\n",
    "var",
)

sub(
    "\t_index = {}\n\t_cards = {}\n\t_relics = {}\n\t_built = false\n",
    "\t_index = {}\n\t_cards = {}\n\t_relics = {}\n\t_tools = {}\n\t_built = false\n",
    "reset",
)

# ---- 2) index()：工具入表（排在卡 / 道具之后，同名以卡、道具为准） ----
sub(
    "\t## 名字 → {kind:\"card\"|\"relic\", id:int}。懒建 + 缓存。\n",
    "\t## 名字 → {kind:\"card\"|\"relic\"|\"tool\", id:int}。懒建 + 缓存。\n",
    "index-doc",
)

sub(
    "\t\tif original_name != \"\" and not idx.has(original_name):\n"
    "\t\t\tidx[original_name] = {\"kind\": \"relic\", \"id\": r.id}\n"
    "\t\trmap[r.id] = r\n"
    "\t_index = idx\n"
    "\t_cards = cmap\n"
    "\t_relics = rmap\n",
    "\t\tif original_name != \"\" and not idx.has(original_name):\n"
    "\t\t\tidx[original_name] = {\"kind\": \"relic\", \"id\": r.id}\n"
    "\t\trmap[r.id] = r\n"
    "\t# R986：**工具也进名字表** —— 事件文案会写到具体工具（奇异雕像「石头」7012 /\n"
    "\t# 休息处「烤肉」7007）。它们排在卡与道具**之后**，同名以卡面 / 道具为准。\n"
    "\t# ⚠️ 但工具**不进裸名表**（见 `_bare_table()`）：石头 / 锤子 / 大蒜这类词在正文里\n"
    "\t# 多半是普通名词，全标成金色就是满屏噪音 —— 只有写成「」才算提及。\n"
    "\tvar tmap := {}\n"
    "\tfor t: TrapData in TrapRepo.load_json().all_traps():\n"
    "\t\tif t.trap_name == \"\":\n"
    "\t\t\tcontinue\n"
    "\t\tif not idx.has(t.trap_name):\n"
    "\t\t\tidx[t.trap_name] = {\"kind\": \"tool\", \"id\": t.id}\n"
    "\t\tvar t_orig := GameI18n.original(t.trap_name)\n"
    "\t\tif t_orig != \"\" and not idx.has(t_orig):\n"
    "\t\t\tidx[t_orig] = {\"kind\": \"tool\", \"id\": t.id}\n"
    "\t\tvar t_local := GameI18n.trap_name(t.id, t.trap_name)\n"
    "\t\tif t_local != \"\" and not idx.has(t_local):\n"
    "\t\t\tidx[t_local] = {\"kind\": \"tool\", \"id\": t.id}\n"
    "\t\ttmap[t.id] = t\n"
    "\t_index = idx\n"
    "\t_cards = cmap\n"
    "\t_relics = rmap\n"
    "\t_tools = tmap\n",
    "index-body",
)

# ---- 3) tool_of() ----
sub(
    "static func relic_of(id: int) -> RelicData:\n"
    "\tindex()\n"
    "\treturn _relics.get(id)\n",
    "static func relic_of(id: int) -> RelicData:\n"
    "\tindex()\n"
    "\treturn _relics.get(id)\n"
    "\n"
    "\n"
    "static func tool_of(id: int) -> TrapData:\n"
    "\t## R986：工具（traps.json）。事件页的「石头」/ 奖励页的工具胶囊都从这里取。\n"
    "\tindex()\n"
    "\treturn _tools.get(id)\n",
    "tool_of",
)

# ---- 4) 裸名表跳过工具 ----
sub(
    "\tfor nm: String in idx:\n"
    "\t\tif nm.length() < BARE_MIN_LEN or BARE_SKIP.has(nm):\n"
    "\t\t\tcontinue\n",
    "\tfor nm: String in idx:\n"
    "\t\tif nm.length() < BARE_MIN_LEN or BARE_SKIP.has(nm):\n"
    "\t\t\tcontinue\n"
    "\t\t# R986：工具只在「」标记里生效 —— 裸名匹配留给卡与道具。\n"
    "\t\tif str((idx[nm] as Dictionary).get(\"kind\", \"\")) == \"tool\":\n"
    "\t\t\tcontinue\n",
    "bare",
)

# ---- 5) label_of / kind_label ----
sub(
    "static func label_of(ref: Dictionary) -> String:\n"
    "\t## 人类可读的名字（找不到就返回空串）。\n"
    "\tif str(ref.get(\"kind\", \"\")) == \"card\":\n"
    "\t\tvar c := card_of(int(ref.get(\"id\", -1)))\n"
    "\t\treturn GameI18n.card_name(c.id, c.card_name) if c != null else \"\"\n"
    "\tvar r := relic_of(int(ref.get(\"id\", -1)))\n"
    "\treturn r.relic_name if r != null else \"\"\n",
    "static func label_of(ref: Dictionary) -> String:\n"
    "\t## 人类可读的名字（找不到就返回空串）。\n"
    "\tvar kid := int(ref.get(\"id\", -1))\n"
    "\tmatch str(ref.get(\"kind\", \"\")):\n"
    "\t\t\"card\":\n"
    "\t\t\tvar c := card_of(kid)\n"
    "\t\t\treturn GameI18n.card_name(c.id, c.card_name) if c != null else \"\"\n"
    "\t\t\"tool\":\n"
    "\t\t\tvar t := tool_of(kid)\n"
    "\t\t\treturn GameI18n.trap_name(t.id, t.trap_name) if t != null else \"\"\n"
    "\tvar r := relic_of(kid)\n"
    "\treturn r.relic_name if r != null else \"\"\n",
    "label_of",
)

sub(
    "static func kind_label(ref: Dictionary) -> String:\n"
    "\treturn GameI18n.ui(\"shared\", \"MENTION_KIND_CARD\", \"卡牌\") "
    "if str(ref.get(\"kind\", \"\")) == \"card\" "
    "else GameI18n.ui(\"shared\", \"MENTION_KIND_RELIC\", \"道具\")\n",
    "static func kind_label(ref: Dictionary) -> String:\n"
    "\tmatch str(ref.get(\"kind\", \"\")):\n"
    "\t\t\"card\":\n"
    "\t\t\treturn GameI18n.ui(\"shared\", \"MENTION_KIND_CARD\", \"卡牌\")\n"
    "\t\t\"tool\":\n"
    "\t\t\treturn GameI18n.ui(\"shared\", \"MENTION_KIND_TOOL\", \"工具\")\n"
    "\treturn GameI18n.ui(\"shared\", \"MENTION_KIND_RELIC\", \"道具\")\n",
    "kind_label",
)

# ---- 6) tip_size：道具 / 工具共用「名称 + 类型 + 说明」 ----
sub(
    "\tvar rel := relic_of(int(ref.get(\"id\", -1)))\n"
    "\tvar w := RELIC_W\n"
    "\tvar lines: Array[String] = []\n"
    "\tvar extra := 0.0\n"
    "\tif rel != null:\n"
    "\t\tlines = CardFace.wrap_text(font, rel.desc_display(), w - RELIC_PAD * 2.0, UiTheme.FS_LABEL)\n"
    "\t\t# R476：会加卡的道具多留一块「获得卡牌」\n"
    "\t\tif rel.granted_card() > 0:\n"
    "\t\t\textra = RELIC_CARD_HEAD_H + RELIC_CARD_H + 20.0\n"
    "\tvar m := relic_tip_metrics(font, UiTheme.font_bold(), lines.size())\n"
    "\treturn Vector2(w, float(m[\"h\"]) + extra)\n",
    "\t# R986：**工具**与道具共用同一套版式（名称 + 类型 + 说明），只是正文来自 traps.json、\n"
    "\t# 也没有「获得卡牌」那一块。\n"
    "\tvar w := RELIC_W\n"
    "\tvar body := \"\"\n"
    "\tvar extra := 0.0\n"
    "\tif str(ref.get(\"kind\", \"\")) == \"tool\":\n"
    "\t\tvar td := tool_of(int(ref.get(\"id\", -1)))\n"
    "\t\tif td != null:\n"
    "\t\t\tbody = td.desc\n"
    "\telse:\n"
    "\t\tvar rel := relic_of(int(ref.get(\"id\", -1)))\n"
    "\t\tif rel != null:\n"
    "\t\t\tbody = rel.desc_display()\n"
    "\t\t\t# R476：会加卡的道具多留一块「获得卡牌」\n"
    "\t\t\tif rel.granted_card() > 0:\n"
    "\t\t\t\textra = RELIC_CARD_HEAD_H + RELIC_CARD_H + 20.0\n"
    "\tvar lines: Array[String] = CardFace.wrap_text(font, body, w - RELIC_PAD * 2.0,\n"
    "\t\t\tUiTheme.FS_LABEL)\n"
    "\tvar m := relic_tip_metrics(font, UiTheme.font_bold(), lines.size())\n"
    "\treturn Vector2(w, float(m[\"h\"]) + extra)\n",
    "tip_size",
)

# ---- 7) draw_tip：同上 ----
sub(
    "\tvar rel := relic_of(int(ref.get(\"id\", -1)))\n"
    "\tif rel == null:\n"
    "\t\treturn 0.0\n"
    "\tvar p := RELIC_PAD\n"
    "\tvar inner := RELIC_W - p * 2.0\n"
    "\tvar lines := CardFace.wrap_text(font, rel.desc_display(), inner, UiTheme.FS_LABEL)\n"
    "\tvar m := relic_tip_metrics(font, font_bold, lines.size())\n"
    "\t# R343：名字色 = 徽章色的「传奇提亮版」（普通道具仍是徽章色，观感不变）。\n"
    "\tcanvas.draw_string(font_bold, Vector2(frame.position.x + p,\n"
    "\t\t\tframe.position.y + float(m[\"name_base\"])),\n"
    "\t\t\trel.relic_name, HORIZONTAL_ALIGNMENT_LEFT, inner,\n"
    "\t\t\tUiTheme.FS_SUBHEAD, UiTheme.PAGE_INK)\n"
    "\tcanvas.draw_string(font, Vector2(frame.position.x + p,\n"
    "\t\t\tframe.position.y + float(m[\"tag_base\"])),\n"
    "\t\t\trel.tag_line(), HORIZONTAL_ALIGNMENT_LEFT,\n"
    "\t\t\tinner, UiTheme.FS_CAPTION, UiTheme.PAGE_MUTED)\n",
    "\t# R986：道具与工具同一条画法（工具没有「获得卡牌」块）。\n"
    "\tvar rel: RelicData = null\n"
    "\tvar title := \"\"\n"
    "\tvar tag := \"\"\n"
    "\tvar body := \"\"\n"
    "\tif str(ref.get(\"kind\", \"\")) == \"tool\":\n"
    "\t\tvar td := tool_of(int(ref.get(\"id\", -1)))\n"
    "\t\tif td == null:\n"
    "\t\t\treturn 0.0\n"
    "\t\ttitle = GameI18n.trap_name(td.id, td.trap_name)\n"
    "\t\ttag = kind_label(ref)\n"
    "\t\tbody = td.desc\n"
    "\telse:\n"
    "\t\trel = relic_of(int(ref.get(\"id\", -1)))\n"
    "\t\tif rel == null:\n"
    "\t\t\treturn 0.0\n"
    "\t\ttitle = rel.relic_name\n"
    "\t\ttag = rel.tag_line()\n"
    "\t\tbody = rel.desc_display()\n"
    "\tvar p := RELIC_PAD\n"
    "\tvar inner := RELIC_W - p * 2.0\n"
    "\tvar lines := CardFace.wrap_text(font, body, inner, UiTheme.FS_LABEL)\n"
    "\tvar m := relic_tip_metrics(font, font_bold, lines.size())\n"
    "\t# R343：名字色 = 徽章色的「传奇提亮版」（普通道具仍是徽章色，观感不变）。\n"
    "\tcanvas.draw_string(font_bold, Vector2(frame.position.x + p,\n"
    "\t\t\tframe.position.y + float(m[\"name_base\"])),\n"
    "\t\t\ttitle, HORIZONTAL_ALIGNMENT_LEFT, inner,\n"
    "\t\t\tUiTheme.FS_SUBHEAD, UiTheme.PAGE_INK)\n"
    "\tcanvas.draw_string(font, Vector2(frame.position.x + p,\n"
    "\t\t\tframe.position.y + float(m[\"tag_base\"])),\n"
    "\t\t\ttag, HORIZONTAL_ALIGNMENT_LEFT,\n"
    "\t\t\tinner, UiTheme.FS_CAPTION, UiTheme.PAGE_MUTED)\n",
    "draw_tip",
)

# 工具没有「获得卡牌」块 —— 只在 rel 存在时画
sub(
    "\t# R476：这件道具会加进卡组的那张卡（没有就什么都不多出来）\n"
    "\t_draw_relic_card(canvas, font, font_bold, rel, frame, y)\n",
    "\t# R476：这件道具会加进卡组的那张卡（没有就什么都不多出来）\n"
    "\tif rel != null:\n"
    "\t\t_draw_relic_card(canvas, font, font_bold, rel, frame, y)\n",
    "draw_relic_card",
)

# ---- 8) summary_lines：工具摘要 ----
sub(
    "\telse:\n"
    "\t\tvar r := relic_of(int(ref.get(\"id\", -1)))\n"
    "\t\tif r == null:\n"
    "\t\t\treturn out\n"
    "\t\tbody = \"%s；%s\" % [r.tag_line(),\n"
    "\t\t\t\tCardText.naturalize(r.desc).replace(\"\\n\", \" \").strip_edges()]\n",
    "\telse:\n"
    "\t\tif str(ref.get(\"kind\", \"\")) == \"tool\":\n"
    "\t\t\tvar t := tool_of(int(ref.get(\"id\", -1)))\n"
    "\t\t\tif t == null:\n"
    "\t\t\t\treturn out\n"
    "\t\t\tbody = \"%s；%s\" % [kind_label(ref),\n"
    "\t\t\t\t\tCardText.naturalize(t.desc).replace(\"\\n\", \" \").strip_edges()]\n"
    "\t\telse:\n"
    "\t\t\tvar r := relic_of(int(ref.get(\"id\", -1)))\n"
    "\t\t\tif r == null:\n"
    "\t\t\t\treturn out\n"
    "\t\t\tbody = \"%s；%s\" % [r.tag_line(),\n"
    "\t\t\t\t\tCardText.naturalize(r.desc).replace(\"\\n\", \" \").strip_edges()]\n",
    "summary",
)

io.open(P, "w", encoding="utf-8", newline="").write(src)
print("OK patched", P)
