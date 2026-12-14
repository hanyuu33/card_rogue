# -*- coding: utf-8 -*-
"""静默重算：`runs/_snapcurve_1915.json` 的配对统计与曲线形状。"""
import json
import os
import sys

SIM = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(SIM, "runs", "_snapcurve_1915.json")
d = json.load(open(F, encoding="utf-8"))


def bits(it, tag):
    return d[str(it)]["per_set"][tag]["bits"]


def mcnemar(b1, b2):
    n10 = sum(1 for a, b in zip(b1, b2) if a == "1" and b == "0")
    n01 = sum(1 for a, b in zip(b1, b2) if a == "0" and b == "1")
    n = n10 + n01
    if n == 0:
        return n10, n01, 1.0
    # exact two-sided binomial
    from math import comb
    k = min(n10, n01)
    p = sum(comb(n, i) for i in range(0, k + 1)) * 2 / (2 ** n)
    return n10, n01, min(1.0, p)


def spearman(x, y):
    def rank(v):
        s = sorted(range(len(v)), key=lambda i: v[i])
        r = [0.0] * len(v)
        for pos, i in enumerate(s):
            r[i] = pos + 1.0
        return r
    rx, ry = rank(x), rank(y)
    n = len(x)
    mx, my = sum(rx) / n, sum(ry) / n
    num = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    den = (sum((a - mx) ** 2 for a in rx) * sum((b - my) ** 2 for b in ry)) ** 0.5
    return num / den if den else 0.0


iters = sorted(int(k) for k in d)
print("iter  V_wins V_pct   F_wins F_pct  lossV  lossF  stepsV stepsF")
for it in iters:
    v = d[str(it)]["per_set"]["V"]
    f = d[str(it)]["per_set"]["F"]
    print("%4d  %6d %5.1f%%  %6d %5.1f%%  %5.1f  %5.1f  %6.1f %6.1f" % (
        it, v["wins"], 100 * v["win_rate"], f["wins"], 100 * f["win_rate"],
        v["loss_mean"], f["loss_mean"], v["steps_mean"], f["steps_mean"]))

print("\n=== 两套 seed 序列的一致性（曲线是否权重属性） ===")
for tag in ("V", "F"):
    ys = [100 * d[str(i)]["per_set"][tag]["win_rate"] for i in iters]
    print(" %s: mean %.1f%%  sd %.1f  min %.1f  max %.1f" % (
        tag, sum(ys) / len(ys), (sum((y - sum(ys) / len(ys)) ** 2 for y in ys) / (len(ys) - 1)) ** 0.5,
        min(ys), max(ys)))
rv = [100 * d[str(i)]["per_set"]["V"]["win_rate"] for i in iters]
rf = [100 * d[str(i)]["per_set"]["F"]["win_rate"] for i in iters]
print(" Spearman(V,F) = %.3f" % spearman(rv, rf))
print(" 两集合计: %.1f%% (V %.1f%% / F %.1f%%)" % (
    (sum(rv) + sum(rf)) / (2 * len(iters)), sum(rv) / len(rv), sum(rf) / len(rf)))

print("\n=== 关键配对（exact McNemar，V 集 / F 集） ===")
pairs = [(20, 50), (50, 200), (190, 200), (110, 200), (10, 200), (90, 130), (20, 130), (100, 200)]
for a, b in pairs:
    for tag in ("V", "F"):
        n10, n01, p = mcnemar(bits(a, tag), bits(b, tag))
        print(" %3d→%3d %s: %2d:%2d  p=%.4g  Δ=%+d 局" % (a, b, tag, n10, n01, p, n10 - n01))
    n10v, n01v, _ = mcnemar(bits(a, "V"), bits(b, "V"))
    n10f, n01f, _ = mcnemar(bits(a, "F"), bits(b, "F"))
    print("   合计 净胜 %+d / %d 局" % ((n10v + n10f) - (n01v + n01f), 80))

print("\n=== 趋势：10..190 的 19 个点（去掉 200 的崩塌） ===")
pre = [i for i in iters if i < 200]
for tag in ("V", "F"):
    ys = [100 * d[str(i)]["per_set"][tag]["win_rate"] for i in pre]
    xs = list(range(len(pre)))
    # 简单最小二乘斜率（pp / 10 iter）
    mx, my = sum(xs) / len(xs), sum(ys) / len(ys)
    den = sum((x - mx) ** 2 for x in xs)
    sl = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / den
    print(" %s 斜率 %+.2f pp/10iter（10→190）" % (tag, sl))

print("\n=== 选点有效性：loss 选点 vs 真刀最优点 ===")
for tag in ("V", "F"):
    best_real = max(pre, key=lambda i: d[str(i)]["per_set"][tag]["wins"])
    print(" %s: 真刀最优 iter=%d (%d/40)，loss 选点 iter=50 (%d/40) 差 %+d 局" % (
        tag, best_real, d[str(best_real)]["per_set"][tag]["wins"],
        d["50"]["per_set"][tag]["wins"],
        d[str(best_real)]["per_set"][tag]["wins"] - d["50"]["per_set"][tag]["wins"]))
n10v, n01v, pv = mcnemar(bits(20, "V"), bits(50, "V"))
n10f, n01f, pf = mcnemar(bits(20, "F"), bits(50, "F"))
print(" iter20 vs iter50（两集合并）: %d:%d 净 %+d/80" % (
    n10v + n10f, n01v + n01f, (n10v + n10f) - (n01v + n01f)))

print("\n=== 步数 vs 胜率（崩塌是否停在「打不动」而非「死得快」） ===")
for tag in ("V", "F"):
    xs = [d[str(i)]["per_set"][tag]["steps_mean"] for i in iters]
    ys = [100 * d[str(i)]["per_set"][tag]["win_rate"] for i in iters]
    print(" %s Spearman(steps, win) = %.3f ; 200 的步数 %.1f vs 均值 %.1f" % (
        tag, spearman(xs, ys), d["200"]["per_set"][tag]["steps_mean"],
        sum(xs[:-1]) / (len(xs) - 1)))
