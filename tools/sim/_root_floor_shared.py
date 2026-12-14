"""G：共享评估面板压力测试（2026-12-15 01:45 档 codex Q2 立项）。

规格来源：_codex_1215_0145_result.md §Q2（逐条照做，不改参）
- 固定 24 根 × 480 对；只做偏斜模型（0.9: +2/3pp，0.1: -6pp），shift ∈ {0, +2pp}
- 共享对数 m ∈ {0, 48, 120}；m=0 为独立对照
- 每次试验：24 个潜在效应 a 独立生成；各根独立 (480−m) 对对 → M_ind, B_ind
  共享 m 对：一次 L~Bin(m,q)，按低/高两支的 p 做 multinomial(L,[p_lo, p_hi−p_lo, 1−p_hi]) 得 c1,c2,c3
  低支共享胜数 W=c1，高支 W=c1+c2；X=(2B−M)/480，M=M_ind+L，B=B_ind+W
- 每格 50000 次；两轮 seed 121505 / 121506 **全跑**；逐格 SeedSequence([seed, m, shift_id])
- 判据沿用 F：偏斜零 FPR Wilson 上界 ≤5% 且 +2pp 功效下界 ≥80%（候选 T），任一未过即不支持该共享水平
- 记录：mean(X)、根间平均协方差、两统计量 hits 与 Wilson、偏斜零拆分、耗时
- 单 CPU 串行、15 分钟墙钟、零训练、零端口、零模拟器
"""
import json
import math
import time
from pathlib import Path

import numpy as np

K = 24
N = 480
TRIALS = 50000
Q = 0.066
SD = 0.02
HI = 0.02 / 3.0
LO = -0.06
M_LIST = (0, 48, 120)
SHIFTS = (0.0, 0.02)
SEEDS = (121505, 121506)
WALL = 15 * 60
OUT = Path(__file__).resolve().parent / "runs" / "_root_floor_shared.json"


def t975(df: int) -> float:
    lo, hi = 0.0, math.pi / 2
    x = 0.0
    for _ in range(50):
        x = (lo + hi) / 2
        s, c = math.sin(x), math.cos(x)
        if df % 2:
            a, b, i = x, math.pi / 2, 2
        else:
            a, b, i = s, 1.0, 3
        while i < df:
            a = ((i - 1) * a + s * (c ** (i - 1))) / i
            b = (i - 1) * b / i
            i += 2
        if a / b < 0.95:
            lo = x
        else:
            hi = x
    return math.sqrt(df) * math.tan(x)


def wilson(hits, trials, z=1.96):
    p = hits / trials
    h = z * z / trials
    mid = (p + h / 2) / (1 + h)
    r = z * math.sqrt((p * (1 - p) + h / 4) / trials) / (1 + h)
    return p, mid - r, mid + r


def cell(m, shift, seed):
    shift_id = 0 if shift == 0.0 else 1
    rng = np.random.default_rng(np.random.SeedSequence([seed, m, shift_id]))
    t0 = time.time()

    # 24 个潜在效应（偏斜两点）
    u = rng.random((TRIALS, K))
    high = u < 0.9
    e = shift + np.where(high, HI, LO)
    p_root = 0.5 + e / (2.0 * Q)

    # 各根独立对照部分
    n_ind = N - m
    M_ind = rng.binomial(n_ind, Q, size=(TRIALS, K)) if n_ind > 0 else np.zeros((TRIALS, K), dtype=np.int64)
    B_ind = rng.binomial(M_ind, p_root) if n_ind > 0 else np.zeros((TRIALS, K), dtype=np.int64)

    # 共享部分（每根共用同一套随机数）
    if m > 0:
        p_lo = 0.5 + (shift + LO) / (2.0 * Q)
        p_hi = 0.5 + (shift + HI) / (2.0 * Q)
        L = rng.binomial(m, Q, size=TRIALS)
        pv = np.array([p_lo, p_hi - p_lo, 1.0 - p_hi])
        pv = np.clip(pv, 0.0, 1.0)
        pv = pv / pv.sum()
        draws = rng.multinomial(L, pv)          # (T, 3)
        W_low, W_high = draws[:, 0], draws[:, 0] + draws[:, 1]
        W = np.where(high, W_high[:, None], W_low[:, None])   # (T, K)：每根取自己那一支
    else:
        L = np.zeros(TRIALS, dtype=np.int64)
        W = np.zeros((TRIALS, K), dtype=np.int64)

    M = M_ind + L[:, None]
    B = B_ind + W
    X = (2.0 * B - M + 0.0) / N
    # 注：2B−M 已含共享部分（B=B_ind+W, M=M_ind+L）；上式为等价写法
    mean = X.mean(axis=1)
    var = X.var(axis=1, ddof=1)
    crit = t975(K - 1)
    v0 = (1.0 - 1.0 / N) * SD * SD + Q / N
    ok = var > 0
    t_o = np.zeros(TRIALS)
    t_c = np.zeros(TRIALS)
    t_o[ok] = math.sqrt(K) * mean[ok] / np.sqrt(var[ok])
    t_c[ok] = math.sqrt(K) * mean[ok] / np.sqrt(np.maximum(var[ok], v0))
    hit_o = ok & (t_o > crit)
    hit_c = ok & (t_c > crit)
    assert not np.any(hit_c & ~hit_o), "candidate is not stricter than original t"

    cov = np.cov(X, rowvar=False)
    offdiag = (cov.sum() - np.trace(cov)) / (K * (K - 1))
    all_pos = high.all(axis=1)

    return {
        "m": m, "shift_pp": shift * 100, "seed": seed,
        "mean_X": float(X.mean()), "cov_offdiag": float(offdiag),
        "orig_hits": int(hit_o.sum()), "cand_hits": int(hit_c.sum()),
        "orig": wilson(int(hit_o.sum()), TRIALS),
        "cand": wilson(int(hit_c.sum()), TRIALS),
        "allpos_n": int(all_pos.sum()),
        "allpos_fpr": float(hit_c[all_pos].mean()) if all_pos.any() else None,
        "other_fpr": float(hit_c[~all_pos].mean()) if (~all_pos).any() else None,
        "sec": round(time.time() - t0, 2),
    }


def _bail(reason, res, elapsed):
    """超时/缺格：隔离写部分结果并**非零退出**，绝不覆盖正式输出。"""
    bad = OUT.with_name("_root_floor_shared_incomplete.json")
    bad.write_text(json.dumps({"reason": reason, "partial": res,
                               "elapsed_sec": round(elapsed, 1)},
                              ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"ABORT: {reason}; partial -> {bad}")
    raise SystemExit(2)


def main():
    t0 = time.time()
    res = {}
    for seed in SEEDS:
        for m in M_LIST:
            for shift in SHIFTS:
                r = cell(m, shift, seed)
                key = f"s{seed}_m{m}_{int(shift*1000):+d}"
                res[key] = r
                print(f"  {key:20s} meanX={r['mean_X']*100:+6.3f}pp cov={r['cov_offdiag']:.3e} "
                      f"orig={100*r['orig'][0]:6.2f} cand={100*r['cand'][0]:6.2f} "
                      f"[{100*r['cand'][2]:5.2f}] allpos={r['allpos_n']:5d} {r['sec']}s")
                if time.time() - t0 > WALL:
                    _bail("wall-clock exceeded after cell " + key, res, time.time() - t0)

    expect = len(SEEDS) * len(M_LIST) * len(SHIFTS)
    if len(res) != expect:
        _bail(f"missing cells {len(res)}/{expect}", res, time.time() - t0)

    print("\n=== 判定（逐轮逐 m：偏斜零 FPR 上界≤5% 且 +2pp 功效下界≥80%，候选 T）===")
    verdicts = {}
    for seed in SEEDS:
        for m in M_LIST:
            z = res[f"s{seed}_m{m}_+0"]
            pw = res[f"s{seed}_m{m}_+20"]
            ok = z["cand"][2] <= 0.05 and pw["cand"][1] >= 0.80
            verdicts[f"s{seed}_m{m}"] = {
                "fpr": z["cand"][0], "fpr_hi": z["cand"][2],
                "power": pw["cand"][0], "power_lo": pw["cand"][1],
                "orig_fpr": z["orig"][0], "orig_power": pw["orig"][0],
                "cov": z["cov_offdiag"], "pass": ok,
            }
            print(f"seed={seed} m={m:3d} {'PASS' if ok else 'FAIL'}  "
                  f"FPR {100*z['cand'][0]:5.2f}↑{100*z['cand'][2]:5.2f} "
                  f"power {100*pw['cand'][0]:5.2f}↓{100*pw['cand'][1]:5.2f} "
                  f"(orig FPR {100*z['orig'][0]:5.2f} power {100*pw['orig'][0]:5.2f})")

    elapsed = time.time() - t0
    payload = {
        "spec": {"K": K, "N": N, "trials": TRIALS, "m_list": list(M_LIST),
                 "shifts_pp": [0, 2], "seeds": list(SEEDS),
                 "criteria": "偏斜零 Wilson95 上界<=5% 且 +2pp 功效下界>=80%（候选 T）"},
        "cells": res, "verdicts": verdicts,
        "all_pass": all(v["pass"] for v in verdicts.values()),
        "elapsed_sec": round(elapsed, 1),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\nALL_PASS={payload['all_pass']} elapsed={elapsed:.1f}s -> {OUT}")


if __name__ == "__main__":
    main()
