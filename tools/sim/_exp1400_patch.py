"""R1400 隔离树补丁：仅两个环境变量开关，工作区文件不动。

1) SIM_EXP1400_PANEL=<start>  -> 评估面板显式替换为 [start, start+games)
2) SIM_EXP1400_OLD0=1         -> 预算填充后清截断 boot（OLD0 臂）
锚点断言 count==1，写后复核。
"""
from pathlib import Path

P = Path("runs/_exp1400/tree/tools/sim/joint_ppo.py")
src = P.read_text(encoding="utf-8")

A1 = "    validation = [rng.randint(1, 10**9) for _ in range(args.games)]\n"
N1 = (
    "    _panel = os.getenv(\"SIM_EXP1400_PANEL\", \"\")\n"
    "    if _panel:\n"
    "        validation = list(range(int(_panel), int(_panel) + args.games))\n"
    "    else:\n"
    "        validation = [rng.randint(1, 10**9) for _ in range(args.games)]\n"
)

A2 = "        battle_sources = _budgeted_battles(batch, bbuf, battle_step_budget, deck_aux, battle_order_seed)\n"
N2 = (
    A2 +
    "        if os.getenv(\"SIM_EXP1400_OLD0\") == \"1\":\n"
    "            bbuf.boot[:bbuf.n] = 0.0   # OLD0: budget filled, then clear truncation bootstrap\n"
)

for anchor, new in ((A1, N1), (A2, N2)):
    assert src.count(anchor) == 1, (anchor, src.count(anchor))
    src = src.replace(anchor, new)

P.write_text(src, encoding="utf-8")
after = P.read_text(encoding="utf-8")
assert after.count("SIM_EXP1400_PANEL") == 1 and after.count("SIM_EXP1400_OLD0") == 1
assert "\r\n" not in after
print("PATCH_1400_OK bytes=%d" % len(after.encode("utf-8")))
