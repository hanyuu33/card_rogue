"""F：根级方差下限校准（2026-12-15 01:35 档 codex Q2 立项，单候选、预注册）。

规格来源：_codex_1215_0135_result.md §Q2
- 保留「到过 Boss」的根等权均值终点；只替换分母：T = sqrt(k)*mean(X) / sqrt(max(s2, V0))
  V0 = (1 - 1/n)*0.02^2 + q/n，s2 用 k-1 分母（来自 Var(X|a) = (q - a^2)/n 与根 SD 2pp 的模型）
- 原 t 作对照，两者都要求 s2>0 且统计量 > t975(k-1)；断言「候选命中 ⊆ 原 t 命中」
- 网格 k∈{12,14,24,36,48} × n∈{480,720,960} × δ∈{0, 0.02}；模型 normal / skew(0.9:+2/3pp, 0.1:-6pp)
- a = clip(e, -q, q)，q=0.066；M~Bin(n,q)；B|M,a~Bin(M, 0.5+a/(2q))；X=(2B-M)/n
- 每格 50000 次；主 seed 121503，确认 seed 121504；逐格 SeedSequence([seed,k,n,model_id,shift_id])
- 判据：两模型均须零效应 Wilson 95% 上界 ≤5% 且功效下界 ≥80%
- 单 CPU 进程，主轮 300 万次，含确认最多 600 万次，墙钟上限 15 分钟；零模拟器、零端口、零训练
- 超时或断言失败记「未完成」，禁止据此放行；无确认通过即关闭 F
"""
import json
import math
import time
from pathlib import Path

import numpy as np

TRIALS = 50000
Q = 0.066
SD = 0.02
TRUNC = 0.02 / 3.0
NEG = -0.06
K_LIST = (12, 14, 24, 36, 48)
N_LIST = (480, 720, 960)
SHIFTS = (0.0, 0.02)
SEED_MAIN = 121503
SEED_CONFIRM = 121504
WALL_LIMIT = 15 * 60
OUT_JSON = Path(__file__).resolve().parent / "runs" / "_root_floor_f.json"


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


def cell(k, n, model, shift, seed):
    model_id = 0 if model == "normal" else 1
    shift_id = 0 if shift == 0.0 else 1
    rng = np.random.default_rng(np.random.SeedSequence([seed, k, n, model_id, shift_id]))
    if model == "normal":
        e = shift + SD * rng.standard_normal((TRIALS, k))
        neg_mask = None
    else:
        u = rng.random((TRIALS, k))
        e = shift + np.where(u < 0.9, TRUNC, NEG)
        neg_mask = (u < 0.9).all(axis=1)      # 无任何负效应根（全部走 90% 支）
    a = np.clip(e, -Q, Q)
    M = rng.binomial(n, Q, size=(TRIALS, k))
    B = rng.binomial(M, 0.5 + a / (2.0 * Q))
    X = (2.0 * B - M) / n

    mean = X.mean(axis=1)
    var = X.var(axis=1, ddof=1)
    crit = t975(k - 1)
    v0 = (1.0 - 1.0 / n) * SD * SD + Q / n
    ok = var > 0

    t_orig = np.zeros(TRIALS)
    t_cand = np.zeros(TRIALS)
    t_orig[ok] = np.sqrt(k) * mean[ok] / np.sqrt(var[ok])
    t_cand[ok] = np.sqrt(k) * mean[ok] / np.sqrt(np.maximum(var[ok], v0))
    hit_orig = ok & (t_orig > crit)
    hit_cand = ok & (t_cand > crit)
    # 候选只许加严，不许放宽
    assert not np.any(hit_cand & ~hit_orig), "candidate is not stricter than original t"

    res = {
        "k": k, "n": n, "model": model, "shift_pp": shift * 100,
        "mean_a": float(a.mean()), "trunc_rate": float(np.mean(np.abs(e) > Q)),
        "mean_M": float(M.mean()), "mean_X": float(X.mean()),
        "v0": v0, "crit": crit,
        "orig_hits": int(hit_orig.sum()), "cand_hits": int(hit_cand.sum()),
        "orig": wilson(int(hit_orig.sum()), TRIALS),
        "cand": wilson(int(hit_cand.sum()), TRIALS),
        "assert_stricter": True,
    }
    if neg_mask is not None:
        n0 = int(neg_mask.sum())
        res["neg_zero_n"] = n0
        res["neg_zero_rate"] = float(hit_cand[neg_mask].mean()) if n0 else None
        res["neg_nonzero_rate"] = float(hit_cand[~neg_mask].mean()) if n0 < TRIALS else None
    return res


def run(seed, cells, t_start):
    out = {}
    for (k, n, model, shift) in cells:
        if time.time() - t_start > WALL_LIMIT:
            out["__timeout__"] = True
            return out
        r = cell(k, n, model, shift, seed)
        key = f"k{k}_n{n}_{model}_{int(shift*1000):+d}"
        out[key] = r
        print(f"  {key:22s} orig={100*r['orig'][0]:6.2f} cand={100*r['cand'][0]:6.2f} "
              f"[{100*r['cand'][2]:5.2f}] trunc={100*r['trunc_rate']:4.1f}% "
              f"mean_a={r['mean_a']*100:+.3f}pp mean_M={r['mean_M']:.1f}")
    return out


def design_ok(res, k, n, alpha=0.05, power=0.80):
    d = {}
    for model in ("normal", "skew"):
        fpr = res[f"k{k}_n{n}_{model}_+0"]
        pw = res[f"k{k}_n{n}_{model}_+20"]
        d[model] = {
            "fpr": fpr["cand"][0], "fpr_hi": fpr["cand"][2],
            "power": pw["cand"][0], "power_lo": pw["cand"][1],
            "orig_fpr": fpr["orig"][0], "orig_power": pw["orig"][0],
            "ok": fpr["cand"][2] <= alpha and pw["cand"][1] >= power,
        }
    return d


def main():
    t_start = time.time()
    cells = [(k, n, model, shift) for k in K_LIST for n in N_LIST
             for model in ("normal", "skew") for shift in SHIFTS]
    print(f"[main seed={SEED_MAIN}] cells={len(cells)} trials/cell={TRIALS} "
          f"=> {len(cells)*TRIALS} trials")
    main_res = run(SEED_MAIN, cells, t_start)
    if main_res.get("__timeout__"):
        print("TIMEOUT in main round")
        return

    print("\n=== 判定（主轮 121503，候选 T）===")
    verdicts, candidates = {}, []
    for k in K_LIST:
        for n in N_LIST:
            d = design_ok(main_res, k, n)
            ok = all(v["ok"] for v in d.values())
            verdicts[f"k{k}_n{n}"] = {"pass": ok, "detail": d}
            print(f"k={k:2d} n={n:3d} {'PASS' if ok else 'fail'}  "
                  f"normal: FPR {100*d['normal']['fpr']:5.2f}↑{100*d['normal']['fpr_hi']:5.2f} "
                  f"power {100*d['normal']['power']:5.2f}↓{100*d['normal']['power_lo']:5.2f} | "
                  f"skew: FPR {100*d['skew']['fpr']:5.2f}↑{100*d['skew']['fpr_hi']:5.2f} "
                  f"power {100*d['skew']['power']:5.2f}↓{100*d['skew']['power_lo']:5.2f}")
            if ok:
                candidates.append((k, n))

    print(f"\n主轮合格：{candidates if candidates else '无'}")
    confirm, confirmed = {}, []
    if candidates and time.time() - t_start < WALL_LIMIT:
        ccells = [(k, n, model, shift) for (k, n) in candidates
                  for model in ("normal", "skew") for shift in SHIFTS]
        print(f"\n[confirm seed={SEED_CONFIRM}] cells={len(ccells)}")
        confirm = run(SEED_CONFIRM, ccells, t_start)
        for (k, n) in candidates:
            d = design_ok(confirm, k, n)
            ok = all(v["ok"] for v in d.values())
            confirm[f"verdict_k{k}_n{n}"] = {"pass": ok, "detail": d}
            print(f"confirm k={k} n={n} {'PASS' if ok else 'fail'}")
            if ok:
                confirmed.append((k, n))

    shortest = sorted(confirmed)[0] if confirmed else None
    elapsed = time.time() - t_start
    payload = {
        "spec": {"q": Q, "sd_pp": SD * 100, "v0_formula": "(1-1/n)*0.02^2+q/n",
                 "trials": TRIALS, "seeds": [SEED_MAIN, SEED_CONFIRM],
                 "k_list": list(K_LIST), "n_list": list(N_LIST), "shifts_pp": [0, 2],
                 "criteria": "两模型均须零效应 Wilson95 上界<=5% 且功效下界>=80%（候选 T）"},
        "main": main_res, "verdicts": verdicts,
        "candidates_main": [list(c) for c in candidates],
        "confirm": confirm, "confirmed": [list(c) for c in confirmed],
        "shortest_confirmed": list(shortest) if shortest else None,
        "elapsed_sec": round(elapsed, 1),
        "trials_total": (len(cells) + (4 * len(candidates))) * TRIALS,
    }
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\nshortest={shortest} elapsed={elapsed:.1f}s -> {OUT_JSON}")


if __name__ == "__main__":
    main()
