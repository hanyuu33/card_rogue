# -*- coding: utf-8 -*-
"""R986：事件页悬浮件支持「工具」ref（kident=tool）。

原来只有两条路：kind == "relic" → 道具浮窗，其余一律当卡牌 → 工具会掉进
`_draw_card_tip()`，`Mention.card_for()` 拿不到卡就什么也不画（等于没有悬浮）。
"""
import io

P = "scripts/event_scene.gd"
src = io.open(P, "r", encoding="utf-8", newline="").read()


def sub(old, new, tag):
    global src
    assert src.count(old) == 1, "[%s] 锚点命中 %d 次" % (tag, src.count(old))
    src = src.replace(old, new)


# ---- 1) 分派：卡牌以外一律走「名称 + 类型 + 说明」 ----
sub(
    "\tif _hover_ref[\"kind\"] == \"relic\":\n"
    "\t\t_draw_relic_tip()\n"
    "\telse:\n"
    "\t\t_draw_card_tip()\n",
    "\t# R986：卡牌以外（道具 / 工具）都走「名称 + 类型 + 说明」那一款。\n"
    "\tif str(_hover_ref[\"kind\"]) == \"card\":\n"
    "\t\t_draw_card_tip()\n"
    "\telse:\n"
    "\t\t_draw_relic_tip()\n",
    "dispatch",
)

# ---- 2) 道具浮窗兼容工具 ----
sub(
    "func _draw_relic_tip() -> void:\n"
    "\t## 道具 → 名称 + 「类型 · 来源」+ 完整说明。R168：改用共享的 `Mention.draw_tip()`，\n"
    "\t## 并把说明里提到的卡 / 道具摘要附在下方（一个边框框住）。\n"
    "\tvar rel: RelicData = RelicRepo.load_json().get_relic(int(_hover_ref[\"id\"]))\n"
    "\tif rel == null:\n"
    "\t\treturn\n"
    "\tvar sz := Mention.tip_size(_font, _hover_ref)\n"
    "\tvar bh := Mention.block_height(_font, _font_bold, rel.desc_display(), "
    "sz.x - Mention.PAD * 2.0)\n"
    "\tvar frame := _tip_place(sz.x, sz.y + bh)\n"
    "\tMention.draw_tip(_tip_layer, _font, _font_bold, _hover_ref, frame.position, bh,\n"
    "\t\t\trel.desc_display())\n",
    "func _draw_relic_tip() -> void:\n"
    "\t## 道具 / 工具 → 名称 + 类型 + 完整说明。R168：改用共享的 `Mention.draw_tip()`，\n"
    "\t## 并把说明里提到的卡 / 道具摘要附在下方（一个边框框住）。\n"
    "\t## R986：工具（奇异雕像的「石头」7012）走同一条路，正文从 traps.json 取 ——\n"
    "\t## 原来 `kind == relic` 之外一律当卡牌，工具就什么也画不出来。\n"
    "\tvar body := \"\"\n"
    "\tif str(_hover_ref.get(\"kind\", \"\")) == \"tool\":\n"
    "\t\tvar td: TrapData = Mention.tool_of(int(_hover_ref[\"id\"]))\n"
    "\t\tif td == null:\n"
    "\t\t\treturn\n"
    "\t\tbody = td.desc_display() if td.has_method(\"desc_display\") else td.desc\n"
    "\telse:\n"
    "\t\tvar rel: RelicData = RelicRepo.load_json().get_relic(int(_hover_ref[\"id\"]))\n"
    "\t\tif rel == null:\n"
    "\t\t\treturn\n"
    "\t\tbody = rel.desc_display()\n"
    "\tvar sz := Mention.tip_size(_font, _hover_ref)\n"
    "\tvar bh := Mention.block_height(_font, _font_bold, body, sz.x - Mention.PAD * 2.0)\n"
    "\tvar frame := _tip_place(sz.x, sz.y + bh)\n"
    "\tMention.draw_tip(_tip_layer, _font, _font_bold, _hover_ref, frame.position, bh, body)\n",
    "relic_tip",
)

# ---- 3) 名字右侧的小图标：道具用 relic_icon，工具用 trap_icon ----
sub(
    "\t\t# R577b：这条提及指向道具时，名字右侧紧跟那件道具的小图标。\n"
    "\t\t# 只画在浮层上，**不动 Label 排版**（R122 以来的老契约）。\n"
    "\t\tif str(h[\"ref\"].get(\"kind\", \"\")) == \"relic\":\n"
    "\t\t\tvar itex := UiAssets.relic_icon(int(h[\"ref\"].get(\"id\", 0)))\n"
    "\t\t\tif itex != null:\n"
    "\t\t\t\tvar isz := float(dfs) * 0.9\n"
    "\t\t\t\t_tip_layer.draw_texture_rect(itex,\n"
    "\t\t\t\t\t\tRect2(rr.end.x + 3.0,\n"
    "\t\t\t\t\t\t\t\trr.position.y + (rr.size.y - isz) * 0.5,\n"
    "\t\t\t\t\t\t\t\tisz, isz), false)\n",
    "\t\t# R577b：这条提及指向道具 / 工具时，名字右侧紧跟那件东西的小图标。\n"
    "\t\t# 只画在浮层上，**不动 Label 排版**（R122 以来的老契约）。\n"
    "\t\tvar _rk := str(h[\"ref\"].get(\"kind\", \"\"))\n"
    "\t\tif _rk == \"relic\" or _rk == \"tool\":\n"
    "\t\t\tvar _rid := int(h[\"ref\"].get(\"id\", 0))\n"
    "\t\t\tvar itex := UiAssets.trap_icon(_rid) if _rk == \"tool\" \\\n"
    "\t\t\t\t\telse UiAssets.relic_icon(_rid)\n"
    "\t\t\tif itex != null:\n"
    "\t\t\t\tvar isz := float(dfs) * 0.9\n"
    "\t\t\t\t_tip_layer.draw_texture_rect(itex,\n"
    "\t\t\t\t\t\tRect2(rr.end.x + 3.0,\n"
    "\t\t\t\t\t\t\t\trr.position.y + (rr.size.y - isz) * 0.5,\n"
    "\t\t\t\t\t\t\t\tisz, isz), false)\n",
    "icon",
)

io.open(P, "w", encoding="utf-8", newline="").write(src)
print("OK patched", P)
