# -*- coding: utf-8 -*-
"""R884c：给两个「最后一趟」绘制函数补空单位判定（battle_scene.gd，CRLF 精确替换）。"""
import io
import sys

P = "scripts/battle_scene.gd"
s = io.open(P, "r", encoding="utf-8", newline="").read()
crlf = "\r\n" in s

pairs = [
    ("stats 判空",
     "\t\tvar p: Placement = pair[1]\n"
     "\t\tCardFace.draw_cell_stats(self, p.card, _cell_rect(cell), _font_bold,\n",
     "\t\tvar p: Placement = pair[1]\n"
     "\t\tif p == null:\n"
     "\t\t\tcontinue   # 空格子（`iter_board` 不过滤空值，与 `_draw_board_cards` 同一层）\n"
     "\t\tCardFace.draw_cell_stats(self, p.card, _cell_rect(cell), _font_bold,\n"),
    ("aura 判空",
     "\t\tvar p: Placement = pair[1]\n"
     "\t\tif p.tapped:\n"
     "\t\t\tcontinue\n",
     "\t\tvar p: Placement = pair[1]\n"
     "\t\tif p == null or p.tapped:\n"
     "\t\t\tcontinue\n"),
]

for tag, o, n in pairs:
    if crlf:
        o = o.replace("\n", "\r\n")
        n = n.replace("\n", "\r\n")
    c = s.count(o)
    if c != 1:
        sys.exit("[FAIL] %s 命中 %d 次" % (tag, c))
    s = s.replace(o, n)

io.open(P, "w", encoding="utf-8", newline="").write(s)
print("OK 两处判空已加（crlf=%s）" % crlf)
