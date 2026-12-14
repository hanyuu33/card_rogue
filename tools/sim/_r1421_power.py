"""R1421 P0-2：模拟完整预注册判定流程，给出下一版评估预算。

判定流程（与 `_exp1400_prereg.md` §4 一致，不得简化）：
  1. 三面板逐 seed 配对，池化 b/c；
  2. 净正：池化 b > c；
  3. 双侧精确 McNemar p < 0.05；
  4. 至少 2 个面板方向为正（面板内 b_j > c_j）。

模型：真实效应 δ（百分点）在面板间可有异质性 ε_j ~ N(0, τ²)。
不一致率 q 固定；单面板不一致对数 n_d ~ Binomial(N_panel, q)，
其中「A 独胜」比例 θ_j = 0.5 + δ_j/(2q)（由 b−c = N·δ 反解）。

输出：零效应误报率、各效应量通过率、按目标（δ=+2pp 时 ≥80%）推荐的最小预算。
"""
import json
import math
import random
import sys

R = int(sys.argv[1]) if len(sys.argv) > 1 else 1500
random.seed(20261214)

N_TOTALS = [288, 1440, 1728, 2304, 2880, 3456]
QS = [0.04, 0.066, 0.10, 0.15]
DELTAS = [0.0, 0.01, 0.02, 0.04]
TAUS = [0.0, 0.01, 0.02]
PANELS = int(sys.argv[2]) if len(sys.argv) > 2 else 3

_cum_cache = {}


def mcnemar_p(b, c):
    """双侧精确 McNemar：2 * P(X <= min(b,c) | n=b+c, p=.5)，截到 1。"""
    n = b + c
    if n == 0:
        return 1.0
    k = min(b, c)
    cum = _cum_cache.get(n)
    if cum is None:
        # cum[i] = sum_{j<=i} C(n,j) / 2^n
        tot = 0
        arr = []
        for j in range(n + 1):
            tot += math.comb(n, j)
            arr.append(tot / (2 ** n))
        _cum_cache[n] = arr
        cum = arr
    return min(1.0, 2 * cum[k])


def one_trial(n_panel, q, delta, tau):
    b_tot = c_tot = 0
    pos = 0
    for _ in range(PANELS):
        dj = delta + (random.gauss(0.0, tau) if tau > 0 else 0.0)
        theta = 0.5 + dj / (2 * q) if q > 0 else 0.5
        theta = min(1.0, max(0.0, theta))
        nd = 0
        for _ in range(n_panel):
            if random.random() < q:
                nd += 1
        bj = sum(1 for _ in range(nd) if random.random() < theta)
        cj = nd - bj
        b_tot += bj
        c_tot += cj
        if bj > cj:
            pos += 1
    p = mcnemar_p(b_tot, c_tot)
    passed = (b_tot > c_tot) and (p < 0.05) and (pos >= 2)
    return passed


def main():
    rows = []
    for n_tot in N_TOTALS:
        n_panel = n_tot // PANELS
        for q in QS:
            for tau in TAUS:
                for delta in DELTAS:
                    k = sum(1 for _ in range(R) if one_trial(n_panel, q, delta, tau))
                    rate = k / R
                    se = math.sqrt(max(rate * (1 - rate), 1e-9) / R)
                    rows.append(dict(n_pairs=n_tot, q=q, tau=tau, delta=delta,
                                     rate=round(rate, 4), mc_se=round(se, 4)))
    # 主表：τ=0（同质训练根）
    print("=== 通过率（τ=0，无训练根异质性）===")
    head = "  pairs | " + " | ".join(f"q={q:.3f}" for q in QS)
    for delta in DELTAS:
        print(f"  δ={100*delta:+.0f}pp")
        print(head)
        for n_tot in N_TOTALS:
            cells = []
            for q in QS:
                r = next(x for x in rows if x["n_pairs"] == n_tot and x["q"] == q
                         and x["tau"] == 0.0 and x["delta"] == delta)
                cells.append(f"{100*r['rate']:5.1f}%")
            print(f"  {n_tot:5d} | " + " | ".join(cells))

    print("\n=== 训练根异质性影响（q=0.066，δ=+2pp）===")
    for tau in TAUS:
        line = []
        for n_tot in N_TOTALS:
            r = next(x for x in rows if x["n_pairs"] == n_tot and x["q"] == 0.066
                     and x["tau"] == tau and x["delta"] == 0.02)
            line.append(f"{n_tot}:{100*r['rate']:.1f}%")
        print(f"  τ={100*tau:.0f}pp  " + "  ".join(line))

    # 预算推荐：δ=+2pp 且 q=0.10（保守）时通过率 ≥80% 的最小 N
    print("\n=== 预算推荐（δ=+2pp）===")
    for q in QS:
        best = None
        for n_tot in N_TOTALS:
            r = next(x for x in rows if x["n_pairs"] == n_tot and x["q"] == q
                     and x["tau"] == 0.0 and x["delta"] == 0.02)
            if r["rate"] >= 0.80:
                best = (n_tot, r["rate"])
                break
        print(f"  q={q:.3f}: " + (f"{best[0]} 对（通过率 {100*best[1]:.1f}%）"
                                  if best else "四档均不足 80%，需更大预算"))

    print("\n=== 跨根平均零效应误报率（δ=0，目标 ≤5%）===")
    for r in rows:
        if r["delta"] == 0:
            flag = " [!]" if r["rate"] > .05 else ""
            print(f"  n={r['n_pairs']} q={r['q']} tau={r['tau']} "
                  f"FPR={100*r['rate']:.2f}%{flag}")

    path = f"runs/_r1421_power_p{PANELS}_r{R}.json"
    with open(path, "w", encoding="utf-8") as f:
        json.dump(dict(R=R, panels=PANELS, rows=rows), f, ensure_ascii=False, indent=1)
    print(f"\nWROTE {path} (R={R}, MC 标准误上限 {50/math.sqrt(R):.2f}pp)")


if __name__ == "__main__":
    main()
