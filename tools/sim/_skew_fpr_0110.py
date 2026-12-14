"""E：偏斜零效应的误报校准（2026-12-15 01:00 档 codex 裁决项）。

规格来源：_codex_1215_0100_result.md §3
- 沿用 _r1450_check.js 的 q=0.066、tau=2pp（效应量，pp 单位）
- k ∈ {12,14,24,36,48}，根内 n ∈ {480,720,960} 对
- 分布：正态（根效应 ~ N(shift, 2pp)）与偏斜（90% shift+2/3pp、10% shift-6pp，均值 shift、SD 2pp）
- 每种分布测 shift=0（零效应→误报）与 shift=+2pp（→功效）
- 每格 50000 次，seed=121501；在 121501 达标的候选用 121502 独立确认
- 判据：两种分布均须 Wilson 95% 误报上界 ≤5%、功效下界 ≥80%
- 纯 CPU、零模拟器进程、零训练

统计量与 _r1450_check.js 一致：
  根内 net_j = Σ ±1（截断后有效对数为 Binomial(n, q)，符号 P(+1)=p）
  p = 0.5 + effect/(2q)
  stat = sum*sqrt((k-1)/(k*sq - sum^2))，命中条件 denom>0 且 sum>0 且 stat > t975(k-1)
  （等价于根级等权均值的 95% 双侧 t 区间下界 > 0）
"""
import json
import math
import time
from pathlib import Path

import numpy as np

TRIALS = 50000
Q = 0.066
TAU = 0.02          # 2pp
SKEW_SD = 0.02
K_LIST = (12, 14, 24, 36, 48)
N_LIST = (480, 720, 960)
SEED_MAIN = 121501
SEED_CONFIRM = 121502
OUT = Path(__file__).resolve().parent / "runs" / "_skew_fpr_0110.json"


def t975(df: int) -> float:
    """与 _boss_root_gate.ps1 同式的 t_{0.975}(df)（二分 50 次）。"""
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


def wilson(hits: int, trials: int, z: float = 1.96):
    p = hits / trials
    h = z * z / trials
    mid = (p + h / 2) / (1 + h)
    r = z * math.sqrt((p * (1 - p) + h / 4) / trials) / (1 + h)
    return p, mid - r, mid + r


def simulate(k: int, n: int, shift: float, model: str, seed: int):
    rng = np.random.default_rng(seed)
    # 根效应（pp）
    if model == "normal":
        eff = shift + SKEW_SD * rng.standard_normal((TRIALS, k))
    else:
        hi = shift + TAU / 3.0
        lo = shift - 0.06
        pick = rng.random((TRIALS, k)) < 0.9
        eff = np.where(pick, hi, lo)
    p = 0.5 + eff / (2.0 * Q)
    np.clip(p, 0.0, 1.0, out=p)
    # 截断后有效对数 ~ Binomial(n, q)（几何跳步在伯努利下等价）
    m = rng.binomial(n, Q, size=(TRIALS, k))
    pos = rng.binomial(np.maximum(m, 0), p)
    net = 2.0 * pos - m
    s = net.sum(axis=1)
    sq = (net * net).sum(axis=1)
    denom = k * sq - s * s
    crit = t975(k - 1)
    ok = denom > 0
    stat = np.zeros_like(s)
    stat[ok] = s[ok] * np.sqrt((k - 1) / denom[ok])
    hits = int(np.sum(ok & (s > 0) & (stat > crit)))
    return hits, float(m.mean())


def run_cells(seed: int, cells):
    out = {}
    for (k, n, model, shift) in cells:
        t0 = time.time()
        hits, eff_pairs = simulate(k, n, shift, model, seed * 1000 + k * 37 + n // 10 + int(shift * 1000) + (7 if model == "skew" else 0))
        p, lo, hi = wilson(hits, TRIALS)
        out[f"k{k}_n{n}_{model}_{int(shift*1000):+d}"] = {
            "k": k, "n": n, "model": model, "shift_pp": shift * 100,
            "hits": hits, "rate": p, "wilson_lo": lo, "wilson_hi": hi,
            "eff_pairs_mean": eff_pairs, "sec": round(time.time() - t0, 2),
        }
        print(f"  k={k:2d} n={n:3d} {model:6s} shift={shift*100:+.0f}pp -> "
              f"{100*p:6.2f}% [Wilson {100*lo:5.2f},{100*hi:5.2f}] eff_pairs={eff_pairs:6.1f}")
    return out


def main():
    t_start = time.time()
    cells = [(k, n, model, shift) for k in K_LIST for n in N_LIST
             for model in ("normal", "skew") for shift in (0.0, TAU)]
    print(f"cells={len(cells)} trials={TRIALS} seed={SEED_MAIN}")
    main_res = run_cells(SEED_MAIN, cells)

    def design_pass(res, k, n, alpha_hi=0.05, power_lo=0.80):
        detail = {}
        for model in ("normal", "skew"):
            fpr = res[f"k{k}_n{n}_{model}_+0"]
            pw = res[f"k{k}_n{n}_{model}_+20"]
            detail[model] = {
                "fpr": fpr["rate"], "fpr_hi": fpr["wilson_hi"],
                "power": pw["rate"], "power_lo": pw["wilson_lo"],
                "ok": fpr["wilson_hi"] <= alpha_hi and pw["wilson_lo"] >= power_lo,
            }
        return detail

    print("\n=== 主判定（seed 121501）===")
    candidates, verdicts = [], {}
    for k in K_LIST:
        for n in N_LIST:
            d = design_pass(main_res, k, n)
            ok = all(v["ok"] for v in d.values())
            verdicts[f"k{k}_n{n}"] = {"pass": ok, "detail": d}
            print(f"k={k:2d} n={n:3d} -> {'PASS' if ok else 'fail'} "
                  f"(normal FPR≤5%:{d['normal']['fpr_hi']*100:.2f} power≥80%:{d['normal']['power_lo']*100:.2f} | "
                  f"skew FPR≤5%:{d['skew']['fpr_hi']*100:.2f} power≥80%:{d['skew']['power_lo']*100:.2f})")
            if ok:
                candidates.append((k, n))

    print(f"\n候选设计（121501 通过）：{candidates if candidates else '无'}")
    confirm = {}
    if candidates:
        print("\n=== 候选独立确认（seed 121502）===")
        c_cells = [(k, n, model, shift) for (k, n) in candidates
                   for model in ("normal", "skew") for shift in (0.0, TAU)]
        confirm = run_cells(SEED_CONFIRM, c_cells)
        confirmed = []
        for (k, n) in candidates:
            d = design_pass(confirm, k, n)
            ok = all(v["ok"] for v in d.values())
            print(f"confirm k={k} n={n} -> {'PASS' if ok else 'fail'}")
            confirm[f"verdict_k{k}_n{n}"] = {"pass": ok, "detail": d}
            if ok:
                confirmed.append((k, n))
        print(f"确认通过：{confirmed if confirmed else '无'}")

    # 最短通过设计：k 优先、n 次之（training 成本随 k 线性、n 为评估成本）
    shortest = None
    for (k, n) in sorted(candidates):
        if confirm and confirm.get(f"verdict_k{k}_n{int(n)}", {}).get("pass"):
            shortest = (k, n)
            break

    elapsed = time.time() - t_start
    payload = {
        "spec": {"q": Q, "tau_pp": TAU * 100, "trials": TRIALS, "seeds": [SEED_MAIN, SEED_CONFIRM],
                 "k_list": list(K_LIST), "n_list": list(N_LIST),
                 "criteria": "两种分布 Wilson95 误报上界<=5% 且 功效下界>=80%"},
        "main": main_res,
        "candidates_121501": [list(c) for c in candidates],
        "confirm": confirm,
        "shortest_confirmed": list(shortest) if shortest else None,
        "elapsed_sec": round(elapsed, 1),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\n短设计={shortest} elapsed={elapsed:.1f}s -> {OUT}")


if __name__ == "__main__":
    main()
