# -*- coding: utf-8 -*-
"""R1008b 测试同步：smoke 里那条几何断言也要按 17px 条厚算，否则口径分叉。"""
import sys

P = "scripts/test_smoke.gd"
OLD = "\tvar strip: float = clampf(round(12.0 * (rr.size.x / 150.0)), 10.0, 14.0)\n"
NEW = "\tvar strip: float = clampf(round(17.0 * (rr.size.x / 150.0)), 12.0, 19.0)\n"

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
print("ok smoke 条厚口径 -> 17")
