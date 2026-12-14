"""R1446：跨训练根推断校准 —— 池化 McNemar vs 以根为单位的检验。

问题（codex R1445 复核）：当训练根之间存在真实效应异质性 τ 时，同根内配对结果相关，
池化 McNemar 把它们当独立样本 → 方差低估 → 零效应误报率从 ~2% 膨胀到 15–19%。

本脚本比较三种判定规则在同一模拟数据上的误报率与功效：
  A. pooled   ：现行预注册口径（池化 b/c 精确 McNemar + 净正 + ≥2 根方向为正）
  B. ttest    ：以根为单位，对每根配对差 d_j=(b_j-c_j)/n 做单样本 t 检验（双侧 α=.05）
  C. sign     ：以根为单位，符号检验（根间方向一致性，双侧 α=.05，需 k≥6 才有分辨力）

参数扫描：根数 k ∈ {3,4,6,8,12}，τ ∈ {0,1,2}pp，δ ∈ {0,+2}pp，q=6.6%，每根 480 对。
用法：python _r1446_roots.py [trials] [seed]
"""
import json
import math
import random
import sys

TRIALS = int(sys.argv[1]) if len(sys.argv) > 1 else 10000
SEED = int(sys.argv[2]) if len(sys.argv) > 2 else 20261214
Q = 0.066
N_PANEL = int(sys.argv[3]) if len(sys.argv) > 3 else 480
KS = [3, 4, 6, 8, 12]
TAUS = [0.0, 0.01, 0.02]
DELTAS = [0.0, 0.02]

random.seed(SEED)

_cum = {}


def mcnemar_p(b, c):
    n = b + c
    if n == 0:
        return 1.0
    k = min(b, c)
    arr = _cum.get(n)
    if arr is None:
        tot, arr = 0, []
        for j in range(n + 1):
            tot += math.comb(n, j)
            arr.append(tot / (2 ** n))
        _cum[n] = arr
    return min(1.0, 2 * arr[k])


def _betacf(a, b, x):
    MAXIT, EPS, FPMIN = 200, 3e-12, 1e-300
    qab, qap, qam = a + b, a + 1.0, a - 1.0
    c = 1.0
    d = 1.0 - qab * x / qap
    if abs(d) < FPMIN:
        d = FPMIN
    d = 1.0 / d
    h = d
    for m in range(1, MAXIT + 1):
        m2 = 2 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1.0 + aa * d
        if abs(d) < FPMIN:
            d = FPMIN
        c = 1.0 + aa / c
        if abs(c) < FPMIN:
            c = FPMIN
        d = 1.0 / d
        h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1.0 + aa * d
        if abs(d) < FPMIN:
            d = FPMIN
        c = 1.0 + aa / c
        if abs(c) < FPMIN:
            c = FPMIN
        d = 1.0 / d
        de = d * c
        h *= de
        if abs(de - 1.0) < EPS:
            break
    return h


def betai(a, b, x):
    if x <= 0:
        return 0.0
    if x >= 1:
        return 1.0
    lbeta = math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b)
    front = math.exp(lbeta + a * math.log(x) + b * math.log(1 - x))
    if x < (a + 1) / (a + b + 2):
        return front * _betacf(a, b, x) / a
    return 1.0 - front * _betacf(b, a, 1 - x) / b


def t_p(t, df):
    """双侧 t 检验 p 值。"""
    x = df / (df + t * t)
    return betai(df / 2.0, 0.5, x)


def binom_two_sided(k, n):
    if n == 0:
        return 1.0
    tail = sum(math.comb(n, i) for i in range(0, min(k, n - k) + 1)) / (2 ** n)
    return min(1.0, 2 * tail)


def draw_roots(k, delta, tau):
    """返回每根的 (b_j, c_j, n_j)。"""
    out = []
    for _ in range(k):
        dj = delta + (random.gauss(0.0, tau) if tau > 0 else 0.0)
        theta = min(1.0, max(0.0, 0.5 + dj / (2 * Q)))
        nd = random.binomialvariate(N_PANEL, Q) if hasattr(random, "binomialvariate") \
            else sum(1 for _ in range(N_PANEL) if random.random() < Q)
        bj = random.binomialvariate(nd, theta) if hasattr(random, "binomialvariate") \
            else sum(1 for _ in range(nd) if random.random() < theta)
        out.append((bj, nd - bj, N_PANEL))
    return out


def rules(roots):
    b_tot = sum(r[0] for r in roots)
    c_tot = sum(r[1] for r in roots)
    pos = sum(1 for r in roots if r[0] > r[1])
    pooled = (b_tot > c_tot) and (mcnemar_p(b_tot, c_tot) < 0.05) and (pos >= max(2, len(roots) // 2))

    ds = [(r[0] - r[1]) / r[2] for r in roots]
    k = len(ds)
    m = sum(ds) / k
    if k >= 3:
        sd = math.sqrt(sum((x - m) ** 2 for x in ds) / (k - 1))
        if sd > 0:
            t = m / (sd / math.sqrt(k))
            ttest = t_p(abs(t), k - 1) < 0.05 and m > 0
        else:
            ttest = m > 0
    else:
        ttest = False

    n_pos = sum(1 for r in roots if r[0] > r[1])
    n_nonzero = sum(1 for r in roots if r[0] != r[1])
    sign = (n_pos > n_nonzero / 2) and binom_two_sided(n_pos, n_nonzero) < 0.05 if n_nonzero else False
    return pooled, ttest, sign


def main():
    rows = []
    for k in KS:
        for tau in TAUS:
            for delta in DELTAS:
                a = b = c = 0
                for _ in range(TRIALS):
                    p1, p2, p3 = rules(draw_roots(k, delta, tau))
                    a += p1
                    b += p2
                    c += p3
                rows.append(dict(k=k, tau=tau, delta=delta, n_pairs=k * N_PANEL,
                                 pooled=round(a / TRIALS, 4), ttest=round(b / TRIALS, 4),
                                 sign=round(c / TRIALS, 4)))
                print(f"  k={k:2d} τ={100*tau:>2.0f}pp δ={100*delta:+.0f}pp "
                      f"pooled={100*a/TRIALS:5.1f}% ttest={100*b/TRIALS:5.1f}% "
                      f"sign={100*c/TRIALS:5.1f}%", flush=True)

    print("\n=== 零效应误报率（δ=0，目标 95% 上界 ≤5%）===")
    print("  k  | τ=0 pooled/ttest/sign | τ=1 pooled/ttest/sign | τ=2 pooled/ttest/sign")
    for k in KS:
        cells = []
        for tau in TAUS:
            r = next(x for x in rows if x["k"] == k and x["tau"] == tau and x["delta"] == 0.0)
            cells.append(f"{100*r['pooled']:.1f}/{100*r['ttest']:.1f}/{100*r['sign']:.1f}")
        print(f"  {k:2d} | " + " | ".join(cells))

    print("\n=== +2pp 通过率（目标 95% 下界 ≥80%）===")
    print("  k  | τ=0 pooled/ttest/sign | τ=1 pooled/ttest/sign | τ=2 pooled/ttest/sign")
    for k in KS:
        cells = []
        for tau in TAUS:
            r = next(x for x in rows if x["k"] == k and x["tau"] == tau and x["delta"] == 0.02)
            cells.append(f"{100*r['pooled']:.1f}/{100*r['ttest']:.1f}/{100*r['sign']:.1f}")
        print(f"  {k:2d} | " + " | ".join(cells))

    with open(f"runs/_r1446_roots_t{TRIALS}_s{SEED}_n{N_PANEL}.json", "w", encoding="utf-8") as f:
        json.dump(dict(trials=TRIALS, seed=SEED, q=Q, n_panel=N_PANEL, rows=rows), f,
                  ensure_ascii=False, indent=1)
    print(f"\nWROTE runs/_r1446_roots_t{TRIALS}_s{SEED}.json  "
          f"(MC ±{100*0.5/math.sqrt(TRIALS):.2f}% at p=.5)")


if __name__ == "__main__":
    main()
