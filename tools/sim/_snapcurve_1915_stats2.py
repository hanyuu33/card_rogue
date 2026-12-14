# -*- coding: utf-8 -*-
"""快照曲线统计 v2（按 codex 19:40 裁决修正）。

修正点：
  1. Spearman 用**平均秩**处理并列（v1 用位置秩，并列被拆成不同名次，会偏高或偏低）。
  2. McNemar 同时给「两集合并」与「分集」两行，合并 p 用 exact 二项双侧。
  3. 加入 iter 0（起点 `_ckpt_w070c50/best`）与预先固定的 0→20 / 0→50 / 0→190 配对。
  4. 三种量分开报：训练 PPO loss（日志里的 loss）、虚拟命评测掉血（eval loss）、真刀胜率。
"""
import json
import os
import sys
from math import comb

SIM = os.path.dirname(os.path.abspath(__file__))
CURVE = os.path.join(SIM, "runs", "_snapcurve_1915.json")
ITER0 = os.path.join(SIM, "runs", "_snapcurve_iter0.json")

curve = json.load(open(CURVE, encoding="utf-8"))
i0 = json.load(open(ITER0, encoding="utf-8"))

ITERS = sorted(int(k) for k in curve)


def bits(it, tag):
    return curve[str(it)]["per_set"][tag]["bits"]


def bits0(tag):
    return i0["per_set"][tag]["bits"]


def mcnemar(b1, b2):
    if len(b1) != len(b2) or not b1 or set(b1+b2) - set("01"):
        raise ValueError("invalid paired bits")
    n10 = sum(1 for a, b in zip(b1, b2) if a == "1" and b == "0")
    n01 = sum(1 for a, b in zip(b1, b2) if a == "0" and b == "1")
    n = n10 + n01
    if n == 0:
        return n10, n01, 1.0
    k = min(n10, n01)
    p = min(1.0, sum(comb(n, i) for i in range(0, k + 1)) * 2 / (2 ** n))
    return n10, n01, p


def avg_rank(v):
    """平均秩（并列取均值）。"""
    order = sorted(range(len(v)), key=lambda i: v[i])
    r = [0.0] * len(v)
    i = 0
    while i < len(order):
        j = i
        while j + 1 < len(order) and v[order[j + 1]] == v[order[i]]:
            j += 1
        avg = (i + j) / 2.0 + 1.0
        for k in range(i, j + 1):
            r[order[k]] = avg
        i = j + 1
    return r


def spearman(x, y):
    rx, ry = avg_rank(x), avg_rank(y)
    n = len(x)
    mx, my = sum(rx) / n, sum(ry) / n
    num = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    den = (sum((a - mx) ** 2 for a in rx) * sum((b - my) ** 2 for b in ry)) ** 0.5
    return num / den if den else 0.0


print("=== iter 0（起点 `_ckpt_w070c50/best`，自身 iter 35）与曲线前段 ===")
for tag in ("V", "F"):
    s = i0["per_set"][tag]
    print(" iter0 %s: %d/40 (%.1f%%) 掉血 %.1f 步 %.1f" % (
        tag, s["wins"], 100 * s["win_rate"], s["loss_mean"], s["steps_mean"]))
print(" 合计 iter0: %d/80" % sum(i0["per_set"][t]["wins"] for t in ("V", "F")))

print("\n=== 预先固定的配对（codex 19:40 指定：0→20、0→50、0→190）===")
for target in (20, 50, 190):
    rows = []
    for tag in ("V", "F"):
        n10, n01, p = mcnemar(bits0(tag), bits(target, tag))
        rows.append((tag, n10, n01, p))
    n10a = sum(r[1] for r in rows)
    n01a = sum(r[2] for r in rows)
    b0 = bits0("V") + bits0("F")
    b1 = bits(20 if target == 20 else target, "V") + bits(20 if target == 20 else target, "F")
    _, _, pall = mcnemar(b0, b1)
    print(" 0→%3d  V %2d:%-2d p=%.5g | F %2d:%-2d p=%.5g | 合并 %d:%d 净%+d/80 p=%.5g" % (
        target, rows[0][1], rows[0][2], rows[0][3], rows[1][1], rows[1][2], rows[1][3],
        n10a, n01a, n01a - n10a, pall))

print("\n=== 其余配对（合并口径 + 分集）===")
for a, b in [(10, 20), (20, 50), (50, 110), (110, 190), (190, 200), (20, 200)]:
    ba = bits(a, "V") + bits(a, "F")
    bb = bits(b, "V") + bits(b, "F")
    n10, n01, p = mcnemar(ba, bb)
    v = mcnemar(bits(a, "V"), bits(b, "V"))
    f = mcnemar(bits(a, "F"), bits(b, "F"))
    print(" %3d→%3d 合并 %2d:%-2d 净%+3d/80 p=%.5g | V %d:%d p=%.4g | F %d:%d p=%.4g" % (
        a, b, n10, n01, n01 - n10, p, v[0], v[1], v[2], f[0], f[1], f[2]))

print("\n=== 选点有效性（前段 10–190，排除 200 崩塌） ===")
pre = [i for i in ITERS if i < 200]
for tag in ("V", "F"):
    best_real = max(pre, key=lambda i: curve[str(i)]["per_set"][tag]["wins"])
    print(" %s 真刀最优 iter=%d (%d/40)；loss 选点 iter=50 (%d/40)；差 %+d" % (
        tag, best_real, curve[str(best_real)]["per_set"][tag]["wins"],
        curve["50"]["per_set"][tag]["wins"],
        curve[str(best_real)]["per_set"][tag]["wins"] - curve["50"]["per_set"][tag]["wins"]))

print("\n=== 平均秩 Spearman ===")
rv = [100 * curve[str(i)]["per_set"]["V"]["win_rate"] for i in ITERS]
rf = [100 * curve[str(i)]["per_set"]["F"]["win_rate"] for i in ITERS]
print(" V/F 全 20 点: %.3f" % spearman(rv, rf))

# 训练日志里的评测掉血（虚拟命口径）与真刀胜率
EVAL_LOSS = {10: 7.7, 20: 8.4, 30: 11.1, 40: 9.3, 50: 5.7, 60: 9.3, 70: 9.5, 80: 7.1, 90: 6.3,
             100: 6.6, 110: 9.9, 120: 14.2, 130: 7.7, 140: 6.0, 150: 10.8, 160: 14.4,
             170: 12.8, 180: 12.8, 190: 9.7, 200: 13.4}
for lo, hi, label in [(10, 110, "10–110"), (10, 190, "10–190"), (10, 200, "全 20 点")]:
    xs = [EVAL_LOSS[i] for i in ITERS if lo <= i <= hi]
    ys = [100 * (curve[str(i)]["per_set"]["V"]["win_rate"] + curve[str(i)]["per_set"]["F"]["win_rate"]) / 2
          for i in ITERS if lo <= i <= hi]
    print(" 评测掉血 vs 真刀胜率 %s: Spearman %+.3f（n=%d）" % (label, spearman(xs, ys), len(xs)))

print("\n=== 逐局位图（供报告内嵌，可脱离本机 runs 复算） ===")
print("iter0 V %s" % bits0("V"))
print("iter0 F %s" % bits0("F"))
for it in ITERS:
    print("iter%3d V %s" % (it, bits(it, "V")))
    print("iter%3d F %s" % (it, bits(it, "F")))

print("独赢前:后，净增后减前。以下为探索性延伸，不计入原曲线相关系数。")
probe = os.path.join(SIM, "runs", "_probe_vf_b250.json")
if os.path.exists(probe):
    with open(probe, encoding="utf-8") as f:
        ext = json.load(f)
    last = ext["b250_last"]["per_set"]
    for tag, seed in (("V", 173003), ("F", 191003)):
        for record in (last[tag], ext["b250_best140"]["per_set"][tag]):
            if record["seed0"] != seed or len(record["bits"]) != 40 or record["wins"] != record["bits"].count("1"):
                raise ValueError(tag)
        if ext["b250_best140"]["per_set"][tag]["bits"] != bits(140, tag):
            raise ValueError("best != snap140")
        print("iter250", tag, last[tag]["bits"])
    for a in (0, 50, 140, 190, 200):
        before = [(bits(a,t) if a else bits0(t)) for t in "VF"]
        after = [last[t]["bits"] for t in "VF"]
        x,y,p = mcnemar("".join(before), "".join(after))
        print(a, "→250", x,y,y-x,p,[mcnemar(u,v) for u,v in zip(before,after)])
