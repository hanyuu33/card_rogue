# -*- coding: utf-8 -*-
"""R1008 文档：HANDOFF 的「数值下沉」小节补一条「没有格子的场景要自己补」口径。"""
import sys

P = "HANDOFF.md"
OLD = ("- 力量跳字也搬到格底线第一格 —— 卡面属性栏没了，旧坐标会飞到卡外。\n")
NEW = ("- 力量跳字也搬到格底线第一格 —— 卡面属性栏没了，旧坐标会飞到卡外。\n"
       "- ⚠️ **没有格子的场景要自己补这一条**（R863 之后最容易漏的地方）：\n"
       "  图鉴 = R978，商店 = R1008。做法同一套 —— 把卡 rect 当「虚拟格子」喂\n"
       "  `draw_cell_stats()`，条贴在**卡内下沿**（不是卡外，否则压层板）。\n"
       "  商店条厚按卡宽取 **17px**（150 宽卡）：照抄战场 12px 时字只有 7px，\n"
       "  四格里一夹两位数就糊成一条。卡宽 < 110 不画条，交给描述板那行\n"
       "  `stats_line()` 文本兜底（商店 / 牌库 / 奖励 / 图鉴都走这一个口）。\n")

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
print("ok HANDOFF +5 行")
