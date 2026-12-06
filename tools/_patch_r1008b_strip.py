# -*- coding: utf-8 -*-
"""R1008b：商店数值条太薄 → 加厚（实机图里 12px 条压出来的字只有 7px，读不出）。

`draw_cell_stats()` 的字号由**条高**决定（0.72），战场格子 124 宽配 12px 时数字是
9px，够看；但商店卡是 150 宽、卡高 181，同样 12px 只有 9px 字，四格里还夹着
两位数（生命 14）→ 实际被缩到 7px。条厚改 17px：字号 12px，四格各 36px 放得下。
"""
import sys

P = "scripts/shop_scene.gd"
OLD = (
    "\t# 条厚与战场同档：150 宽卡 = 12px（战场格宽 124 也是 12px），随卡宽等比。\n"
    "\tvar strip: float = clampf(round(12.0 * (rr.size.x / 150.0)), 10.0, 14.0)\n"
)
NEW = (
    "\t# 条厚按**卡宽**取 17px（150 宽卡），不是照抄战场那 12px —— 实机图上 12px 条\n"
    "\t# 的字只有 7px，四格里一夹两位数就糊成一条。17px → 字号 12px、每格 36px。\n"
    "\tvar strip: float = clampf(round(17.0 * (rr.size.x / 150.0)), 12.0, 19.0)\n"
)

raw = open(P, "rb").read()
if raw.count(b"\r\n") != raw.count(b"\n"):
    print("FAIL 行尾混合")
    sys.exit(1)
text = raw.decode("utf-8").replace("\r\n", "\n")
if text.count(OLD) != 1:
    print("FAIL 锚点 %d 次" % text.count(OLD))
    sys.exit(1)
text = text.replace(OLD, NEW, 1)
open(P, "wb").write(text.replace("\n", "\r\n").encode("utf-8"))
print("ok 条厚 12 -> 17")
