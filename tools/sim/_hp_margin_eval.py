# -*- coding: utf-8 -*-
"""单场评估的 HP 余量指标（HP-aware PPO 预注册口径，见 _hp_aware_ppo_1218_design.md）。

对给定若干组 (base_eval.json, cand_eval.json)（同一面板、按 tag 逐局配对）算：
  * 胜率差（discordant-pair Wald 95% CI，口径同 _paired_ci_stats.py）
  * S = mean_g[ won_g * hp_frac_g ]，hp_frac = final.hp / max_hp（max_hp 取自
    load_cells_from_eval 复原的 replay_kw，与 reset 同源）
  * 胜局内平均 hp_frac
  * 分档 S
只读评估 JSON；不训练、不起 Godot。

用法：python _hp_margin_eval.py base.json cand.json [base2 cand2 ...]
"""
import argparse
import json
import math
import os
import statistics as st
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

DECKS_DEFAULT = "runs/_pool_big_d13.json"


def maxhp_map(base_json):
    from _rollout_sample_probe import load_cells_from_eval
    cells = load_cells_from_eval(base_json, DECKS_DEFAULT)
    out = {}
    for c in cells:
        kw = c["replay_kw"]
        mh = int(kw.get("max_hp") or kw.get("hp") or 0)
        out[c["tag"]] = max(1, mh)
    return out


def load_rows(path):
    d = json.load(open(path, encoding="utf-8"))
    return {r["tag"]: r for r in d["rows"]}, d


def hp_frac(row, mh):
    hp = row.get("final", {}).get("hp")
    if hp is None:
        return 0.0
    return max(0.0, min(1.0, float(hp) / float(mh)))


def paired_win_ci(vals_a, vals_b):
    n = len(vals_a)
    a = sum(1 for x in vals_a if x)
    b = sum(1 for x in vals_b if x)
    ao = sum(1 for x, y in zip(vals_a, vals_b) if x and not y)
    bo = sum(1 for x, y in zip(vals_a, vals_b) if (not x) and y)
    both = sum(1 for x, y in zip(vals_a, vals_b) if x and y)
    diff = 100.0 * (b - a) / n
    se = math.sqrt(max(0.0, (ao + bo) - ((bo - ao) ** 2) / n)) / n
    return dict(n=n, a=a, b=b, both=both, a_only=ao, b_only=bo,
                diff=diff, lo=diff - 1.96 * 100 * se, hi=diff + 1.96 * 100 * se,
                mde=2.8 * 100 * se)


def paired_mean_ci(da, db):
    n = len(da)
    diffs = [y - x for x, y in zip(da, db)]
    m = sum(diffs) / n
    var = sum((d - m) ** 2 for d in diffs) / (n - 1) if n > 1 else 0.0
    s = math.sqrt(max(var, 0.0))
    se = s / math.sqrt(n)
    return dict(n=n, mean_a=sum(da) / n, mean_b=sum(db) / n, diff=m,
                s=s, se=se, lo=m - 1.96 * se, hi=m + 1.96 * se, mde=2.8 * se)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pairs", nargs="+")
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    if len(args.pairs) < 2 or len(args.pairs) % 2:
        print("usage: _hp_margin_eval.py base.json cand.json [base2 cand2 ...]")
        return 2
    all_rows = []
    pool_wb, pool_wc, pool_sb, pool_sc = [], [], [], []
    for i in range(0, len(args.pairs), 2):
        bj, cj = args.pairs[i], args.pairs[i + 1]
        mh = maxhp_map(bj)
        rb, db = load_rows(bj)
        rc, dc = load_rows(cj)
        tags = sorted(set(rb) & set(rc))
        assert len(tags) == len(rb) == len(rc), f"tag set mismatch {bj} vs {cj}"
        assert db.get("seed0") == dc.get("seed0"), f"seed0 mismatch {bj} vs {cj}"
        missing = [t for t in tags if t not in mh]
        assert not missing, f"max_hp missing for {missing[:3]}"
        wb = [bool(rb[t].get("won")) for t in tags]
        wc = [bool(rc[t].get("won")) for t in tags]
        hb = [hp_frac(rb[t], mh[t]) for t in tags]
        hc = [hp_frac(rc[t], mh[t]) for t in tags]
        sb = [int(w) * h for w, h in zip(wb, hb)]
        sc = [int(w) * h for w, h in zip(wc, hc)]
        win = paired_win_ci(wb, wc)
        sstat = paired_mean_ci(sb, sc)
        pool_wb += wb; pool_wc += wc; pool_sb += sb; pool_sc += sc
        hw_b = [h for h, w in zip(hb, wb) if w]
        hw_c = [h for h, w in zip(hc, wc) if w]
        row = {
            "panel": os.path.basename(bj), "cand": os.path.basename(cj), "n": len(tags),
            "win_diff": win["diff"], "win_lo": win["lo"], "win_hi": win["hi"], "win_mde": win["mde"],
            "wins_base": win["a"], "wins_cand": win["b"],
            "S_base": sstat["mean_a"] * 100, "S_cand": sstat["mean_b"] * 100,
            "S_diff": sstat["diff"] * 100, "S_lo": sstat["lo"] * 100, "S_hi": sstat["hi"] * 100,
            "S_mde": sstat["mde"] * 100,
            "hpfrac_won_base": (sum(hw_b) / len(hw_b) if hw_b else 0.0),
            "hpfrac_won_cand": (sum(hw_c) / len(hw_c) if hw_c else 0.0),
            "both": win["both"], "a_only": win["a_only"], "b_only": win["b_only"],
        }
        all_rows.append(row)
        print("panel %s n=%d" % (row["panel"], row["n"]))
        print("  win : base %d/%d (%.2f%%) cand %d/%d (%.2f%%) diff=%+.2fpp CI95[%+.2f, %+.2f] MDE80=%.2fpp" % (
            win["a"], len(tags), 100.0 * win["a"] / len(tags), win["b"], len(tags),
            100.0 * win["b"] / len(tags), win["diff"], win["lo"], win["hi"], win["mde"]))
        print("  S   : base %.2f cand %.2f diff=%+.2fpp CI95[%+.2f, %+.2f] MDE80=%.2fpp" % (
            row["S_base"], row["S_cand"], row["S_diff"], row["S_lo"], row["S_hi"], row["S_mde"]))
        print("  hpfrac|won: base %.3f (n=%d) cand %.3f (n=%d)" % (
            row["hpfrac_won_base"], len(hw_b), row["hpfrac_won_cand"], len(hw_c)))
        if len(all_rows) > 1:
            pass
    if len(all_rows) > 1:
        win = paired_win_ci(pool_wb, pool_wc)
        sstat = paired_mean_ci(pool_sb, pool_sc)
        print("POOLED n=%d  win base %d cand %d diff=%+.2fpp CI95[%+.2f, %+.2f] MDE80=%.2fpp | "
              "S base %.2f cand %.2f diff=%+.2fpp CI95[%+.2f, %+.2f] MDE80=%.2fpp | "
              "hpfrac|won base %.3f cand %.3f" % (
                  win["n"], win["a"], win["b"], win["diff"], win["lo"], win["hi"], win["mde"],
                  sstat["mean_a"] * 100, sstat["mean_b"] * 100, sstat["diff"] * 100,
                  sstat["lo"] * 100, sstat["hi"] * 100, sstat["mde"] * 100,
                  (sum(h for h, w in zip(pool_sb, pool_wb) if w) / max(1, sum(pool_wb))),
                  (sum(h for h, w in zip(pool_sc, pool_wc) if w) / max(1, sum(pool_wc)))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
