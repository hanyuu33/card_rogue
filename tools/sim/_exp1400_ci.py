"""Clopper-Pearson 精确区间（无 scipy 版）：对不一致对做二项区间，换算成百分点。"""
from math import comb


def binom_cdf(k, n, p):
    return sum(comb(n, i) * p ** i * (1 - p) ** (n - i) for i in range(0, k + 1))


def cp_interval(k, n, a=0.05):
    """返回 (lo, hi)，满足 P(X>=k|lo)=a/2 与 P(X<=k|hi)=a/2。"""
    phat = k / n
    # lower：P(X>=k|p) 随 p 递增，在 [0, phat] 上解 sf(p)=a/2
    lo = 0.0
    if k > 0:
        a_, b_ = 0.0, phat
        for _ in range(200):
            m = (a_ + b_) / 2
            sf = 1.0 - binom_cdf(k - 1, n, m)
            if sf < a / 2:
                a_ = m
            else:
                b_ = m
        lo = (a_ + b_) / 2
    # upper：P(X<=k|p) 随 p 递减，在 [phat, 1] 上解 cdf(p)=a/2
    hi = 1.0
    if k < n:
        a_, b_ = phat, 1.0
        for _ in range(200):
            m = (a_ + b_) / 2
            if binom_cdf(k, n, m) > a / 2:
                a_ = m
            else:
                b_ = m
        hi = (a_ + b_) / 2
    return lo, hi


if __name__ == "__main__":
    for k, n in [(11, 19), (3, 19), (8, 19)]:
        lo, hi = cp_interval(k, n)
        print(f"discordant {k}/{n} = {k/n:.3f}, CP95 [{lo:.3f}, {hi:.3f}] "
              f"-> pp {100*k/n:.2f} [{100*lo:.2f}, {100*hi:.2f}]")
    # 换算成「全体 288 对」的百分点差：diff = (b-c)/N = (2*theta-1)*n_d/N
    for k in (11,):
        lo, hi = cp_interval(k, 19)
        nd, ntot = 19, 288
        print(f"net pp on {ntot} pairs: {100*(2*k-nd)/ntot:.2f} "
              f"[{100*(2*lo*nd-nd)/ntot:.2f}, {100*(2*hi*nd-nd)/ntot:.2f}]")
