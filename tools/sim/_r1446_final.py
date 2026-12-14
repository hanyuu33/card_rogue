"""R1446 决赛格复核：对候选设计跑 50000 次，给出 95% 置信上下界。

codex R1445 的验收口径：零效应误报率 95% 上界 ≤5%、+2pp 通过率 95% 下界 ≥80%。
本脚本只跑决赛格（k=12 / 8，n=480 / 960，τ=1/2pp），减少一次性计算量。
"""
import math
import random
import sys

import _r1446_roots as R

TRIALS = 50000
CELLS = [(12, 480), (12, 960), (8, 960)]
TAUS = [0.01, 0.02]


def main():
    print(f"trials={TRIALS}  MC 95% 半宽≈±{100*1.96*0.5/math.sqrt(TRIALS):.2f}pp（p=.5）")
    print("k  n   τ     δ     pooled        ttest          sign")
    out = []
    for k, n in CELLS:
        R.N_PANEL = n
        for tau in TAUS:
            for delta in (0.0, 0.02):
                random.seed(90000 + k * 100 + n // 10 + int(tau * 1000) + int(delta * 1000))
                a = b = c = 0
                for _ in range(TRIALS):
                    p1, p2, p3 = R.rules(R.draw_roots(k, delta, tau))
                    a += p1
                    b += p2
                    c += p3
                vals = []
                for cnt in (a, b, c):
                    p = cnt / TRIALS
                    se = math.sqrt(max(p * (1 - p), 1e-9) / TRIALS)
                    vals.append((p, p - 1.96 * se, p + 1.96 * se))
                out.append(dict(k=k, n=n, tau=tau, delta=delta,
                                pooled=vals[0], ttest=vals[1], sign=vals[2]))
                fmt = "  ".join(f"{100*p:5.1f}[{100*lo:5.1f},{100*hi:5.1f}]" for p, lo, hi in vals)
                print(f"{k:2d} {n:4d} {100*tau:>3.0f}pp {100*delta:+.0f}pp  {fmt}")
    # 判定：零效应上界 ≤5%，+2pp 下界 ≥80%
    print("\n=== 验收判定（ttest）===")
    for k, n in CELLS:
        f0 = next(x for x in out if x["k"] == k and x["n"] == n and x["tau"] == 0.02 and x["delta"] == 0.0)
        f2 = next(x for x in out if x["k"] == k and x["n"] == n and x["tau"] == 0.02 and x["delta"] == 0.02)
        fpr_hi = f0["ttest"][2]
        pow_lo = f2["ttest"][1]
        verdict = "PASS" if (fpr_hi <= 0.05 and pow_lo >= 0.80) else "FAIL"
        print(f"  k={k:2d} n={n:4d} τ=2pp: FPR上界={100*fpr_hi:.2f}% "
              f"功效下界={100*pow_lo:.2f}% -> {verdict}")


if __name__ == "__main__":
    main()
