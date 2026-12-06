# -*- coding: utf-8 -*-
"""R1008：商店（货架 / 选卡页 / 描述板）看不到盟友·工事的力·程·速·生。

背景：R863 店长口径把四项数值从卡面搬到「战场格子底部」(`CardFace.draw_cell_stats`)。
图鉴 R978 已经补过一次（把卡 rect 当虚拟格子），**商店漏了** —— 商店既没有格子，
也没有 `stats_line()` 的文本行（图鉴 / 牌库 / 奖励三处都有），于是单位卡在商店里
一个数都读不到。

改法（只改 scripts/shop_scene.gd，不碰训练线的文件）：
  ① 新增 `_draw_card_stats()`：卡 rect 当虚拟格子，复用 `CardFace.draw_cell_stats()`。
  ② `_draw_row1()`：画完卡面补这条（售罄的卡不画，反正要盖黑罩）。
  ③ `_draw_pick_overlay()`：可选中的候选卡也补（附魔挑卡要看数值）。
  ④ `_draw_desc_plate()`：盟友 / 工事补一行 `stats_line()` 文本 —— 与图鉴 / 牌库 /
     奖励同一口径；小卡缩到读不出数字时由这行兜底。

用法：python tools/_patch_r1008_shop_stats.py
"""
import io
import sys

P = "scripts/shop_scene.gd"

NEW_FUNC = '''func _draw_card_stats(card: CardData, rr: Rect2) -> void:
	## R1008：商店里**没有格子**，而 R863 起力 / 程 / 速 / 生只在「战场格子底部」
	## （`CardFace.draw_cell_stats()`）才画 —— 于是货架上的盟友 / 工事一个数都读不到。
	## 修法：把卡面 rect 直接当**虚拟格子**喂给同一个绘制口，条贴在卡内下沿；
	## 取数、染色（受伤红 / 上限被削黄 / X 费写 X）、字号自适应全走原口径，不写第二套
	## （R301 / R387 都栽在「两套取数」上，别再分一份）。
	## 非单位卡（技能 / 效果 / 诅咒）由 `cell_stats_values()` 回空 → 这里什么都不画。
	## ⚠️ 卡宽 < 110 时不画：选卡页最多缩到 0.45（67px 宽），每格只剩 15px，
	##    数字会缩成 2px 的糊点 —— 那个尺寸下由描述板那行文字兜底（`_draw_desc_plate`）。
	if card == null or rr.size.x < 110.0:
		return
	# 条厚与战场同档：150 宽卡 = 12px（战场格宽 124 也是 12px），随卡宽等比。
	var strip: float = clampf(round(12.0 * (rr.size.x / 150.0)), 10.0, 14.0)
	CardFace.draw_cell_stats(self, card, rr, _font_bold, card.health, -1, -1, -1, 0,
			Color(0, 0, 0, 0), strip)


'''

# ── ① 插函数 ─────────────────────────────────────────────────────────
ANCHOR_FUNC = "func _draw_row1() -> void:\n"
REPL_FUNC = NEW_FUNC + ANCHOR_FUNC

# ── ② 货架第一行：卡面之后补数值条 ───────────────────────────────────
ANCHOR_ROW1 = (
    "\t\tCardFace.draw(self, card, rr, card.health, hovered or picked, false, _font, _font_bold,\n"
    "\t\t\t\t-1, false, false, true)\n"
    "\t\tvar off := bool(e.get(\"off\", false))\n"
)
REPL_ROW1 = (
    "\t\tCardFace.draw(self, card, rr, card.health, hovered or picked, false, _font, _font_bold,\n"
    "\t\t\t\t-1, false, false, true)\n"
    "\t\t# R1008：单位卡补格底数值条（售罄的不用画 —— 后面那层黑罩会盖掉）。\n"
    "\t\tif not sold:\n"
    "\t\t\t_draw_card_stats(card, rr)\n"
    "\t\tvar off := bool(e.get(\"off\", false))\n"
)

# ── ③ 选卡覆盖层：可选中的候选卡补数值条 ─────────────────────────────
ANCHOR_PICK = (
    "\t\tif ok:\n"
    "\t\t\tCardFace.draw(self, d[\"card\"], rr, int(d[\"card\"].health), hovered, false,\n"
    "\t\t\t\t\t_font, _font_bold, -1, false, false, true)\n"
    "\t\telse:\n"
)
REPL_PICK = (
    "\t\tif ok:\n"
    "\t\t\tCardFace.draw(self, d[\"card\"], rr, int(d[\"card\"].health), hovered, false,\n"
    "\t\t\t\t\t_font, _font_bold, -1, false, false, true)\n"
    "\t\t\t# R1008：附魔 / 删除挑卡时也要看得到四项数值（不可选的卡留暗，不画）。\n"
    "\t\t\t_draw_card_stats(d[\"card\"], rr)\n"
    "\t\telse:\n"
)

# ── ④ 描述板：盟友 / 工事补一行数值文本 ─────────────────────────────
ANCHOR_DESC = (
    "\tvar eff: String = CardText.naturalize(card.effect_text).replace(\"\\n\", \" \").strip_edges()\n"
    "\tvar lines := TextWrap.wrap_plain(_font, eff, width - 32.0, 18)\n"
    "\tvar rr := _desc_plate_rect(anchor, lines.size())\n"
    "\t# 行数上限由几何口给出（板子高度已按屏幕夹过），多出来的行砍掉、末行补省略号。\n"
    "\tvar room: int = int((rr.size.y - 54.0) / 25.0)\n"
    "\tif lines.size() > room:\n"
    "\t\tlines = lines.slice(0, room)\n"
)
REPL_DESC = (
    "\tvar eff: String = CardText.naturalize(card.effect_text).replace(\"\\n\", \" \").strip_edges()\n"
    "\tvar lines := TextWrap.wrap_plain(_font, eff, width - 32.0, 18)\n"
    "\t# R1008：盟友 / 工事的四项数值 —— 图鉴、牌库、奖励三处都有 `stats_line()` 文本，\n"
    "\t# 只有商店两头都缺（没格子、也没这行字）。技能 / 效果卡不加：它们本来就没有\n"
    "\t# 这四项，`stats_line()` 会回「直接使用」那种噪音。\n"
    "\tvar st := \"\"\n"
    "\tif card.kind == \"盟友\" or card.kind == \"工事\":\n"
    "\t\tst = CardFace.stats_line(card)\n"
    "\tvar st_h: float = 25.0 if st != \"\" else 0.0\n"
    "\tvar rr := _desc_plate_rect(anchor, lines.size() + (1 if st != \"\" else 0))\n"
    "\t# 行数上限由几何口给出（板子高度已按屏幕夹过），多出来的行砍掉、末行补省略号。\n"
    "\tvar room: int = int((rr.size.y - 54.0 - st_h) / 25.0)\n"
    "\tif lines.size() > room:\n"
    "\t\troom = maxi(1, room)\n"
    "\t\tlines = lines.slice(0, room)\n"
)

ANCHOR_DESC_DRAW = (
    "\tdraw_string(_font_bold, rr.position + Vector2(16, 26),\n"
    "\t\t\t\"%s   %s\" % [card.card_name, meta],\n"
    "\t\t\tHORIZONTAL_ALIGNMENT_LEFT, rr.size.x - 32.0, 18, UiTheme.PAGE_INK)\n"
    "\tfor i in lines.size():\n"
    "\t\tdraw_string(_font, rr.position + Vector2(16, 52 + i * 25), str(lines[i]),\n"
)
REPL_DESC_DRAW = (
    "\tdraw_string(_font_bold, rr.position + Vector2(16, 26),\n"
    "\t\t\t\"%s   %s\" % [card.card_name, meta],\n"
    "\t\t\tHORIZONTAL_ALIGNMENT_LEFT, rr.size.x - 32.0, 18, UiTheme.PAGE_INK)\n"
    "\t# R1008：数值行排在标题下、正文上（正文整体下移一格，高度已在几何口里加过）。\n"
    "\tvar body_y: float = 52.0\n"
    "\tif st != \"\":\n"
    "\t\tdraw_string(_font_bold, rr.position + Vector2(16, 52), st,\n"
    "\t\t\t\tHORIZONTAL_ALIGNMENT_LEFT, rr.size.x - 32.0, 16, UiTheme.PAGE_INK)\n"
    "\t\tbody_y += 25.0\n"
    "\tfor i in lines.size():\n"
    "\t\tdraw_string(_font, rr.position + Vector2(16, body_y + i * 25), str(lines[i]),\n"
)


def apply(text: str) -> str:
    pairs = [
        ("插入 _draw_card_stats", ANCHOR_FUNC, REPL_FUNC),
        ("货架第一行补条", ANCHOR_ROW1, REPL_ROW1),
        ("选卡覆盖层补条", ANCHOR_PICK, REPL_PICK),
        ("描述板几何 + 取文本", ANCHOR_DESC, REPL_DESC),
        ("描述板绘制数值行", ANCHOR_DESC_DRAW, REPL_DESC_DRAW),
    ]
    for name, old, new in pairs:
        n = text.count(old)
        if n != 1:
            print("FAIL %s：锚点命中 %d 次（应为 1）" % (name, n))
            sys.exit(1)
        text = text.replace(old, new, 1)
        print("ok  %s" % name)
    return text


def main() -> None:
    raw = open(P, "rb").read()
    crlf = raw.count(b"\r\n")
    lf = raw.count(b"\n")
    if crlf != lf:
        print("FAIL 行尾是混合的：CRLF %d / LF %d，先查清楚再改" % (crlf, lf))
        sys.exit(1)
    text = raw.decode("utf-8").replace("\r\n", "\n")
    text = apply(text)
    out = text.replace("\n", "\r\n").encode("utf-8")
    open(P, "wb").write(out)
    print("written %s  %d -> %d bytes" % (P, len(raw), len(out)))


if __name__ == "__main__":
    main()
