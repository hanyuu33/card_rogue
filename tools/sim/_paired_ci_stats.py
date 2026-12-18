# -*- coding: utf-8 -*-
"""配对评估统计（同一 seed0 面板逐局配对）：胜率差 + discordant-pair Wald 95% CI + 分档。

用法：python tools/sim/_paired_ci_stats.py <base_eval.json> <cand_eval.json> [more base/cand ...]
（可给多组面板：base1 cand1 base2 cand2 ...；汇总按合计局数报）
"""
import json
import math
import sys


def load(p):
    d = json.load(open(p, encoding="utf-8"))
    return d, {r["tag"]: r for r in d["rows"]}


def main():
    pairs = sys.argv[1:]
    if len(pairs) < 2 or len(pairs) % 2 != 0:
        print("usage: _paired_ci_stats.py base1 cand1 [base2 cand2 ...]")
        return 2
    tot = {"n": 0, "a": 0, "b": 0, "both": 0, "a_only": 0, "b_only": 0, "neither": 0}
    per_tier = {}
    for i in range(0, len(pairs), 2):
        da, ra = load(pairs[i])
        db, rb = load(pairs[i + 1])
        tags = sorted(set(ra) & set(rb))
        assert len(tags) == len(ra) == len(rb), "tag 集合不一致: %s vs %s" % (pairs[i], pairs[i + 1])
        print("panel %s vs %s rows=%d seed0=%s ckpt=%s" % (
            pairs[i], pairs[i + 1], len(tags), da.get("seed0"), db.get("ckpt")))
        assert da.get("seed0") == db.get("seed0"), "seed0 不一致"
        for t in tags:
            a, b = bool(ra[t]["won"]), bool(rb[t]["won"])
            tot["n"] += 1
            tot["a"] += a
            tot["b"] += b
            if a and b:
                tot["both"] += 1
            elif a:
                tot["a_only"] += 1
            elif b:
                tot["b_only"] += 1
            else:
                tot["neither"] += 1
            tier = ra[t].get("tier", "?")
            d = per_tier.setdefault(tier, [0, 0, 0])
            d[0] += 1
            d[1] += int(a)
            d[2] += int(b)
    n = tot["n"]
    diff = 100.0 * (tot["b"] - tot["a"]) / n
    b_, c_ = tot["b_only"], tot["a_only"]
    # discordant-pair Wald SE（与既有报告 CI 同口径）
    se = math.sqrt(max(0.0, (b_ + c_) - ((b_ - c_) ** 2) / n)) / n
    lo, hi = diff - 1.96 * 100.0 * se, diff + 1.96 * 100.0 * se
    print("TOTAL base %d/%d (%.2f%%)  cand %d/%d (%.2f%%)  diff=%+.2fpp  CI95=[%+.2f, %+.2f]" % (
        tot["a"], n, 100.0 * tot["a"] / n, tot["b"], n, 100.0 * tot["b"] / n, diff, lo, hi))
    print("paired: both=%d  base_only=%d  cand_only=%d  neither=%d  | MDE80~%.2fpp (2.8*SE*100)" % (
        tot["both"], tot["a_only"], tot["b_only"], tot["neither"], 2.8 * 100.0 * se))
    for tier in sorted(per_tier):
        k, x, y = per_tier[tier]
        print("  tier %-10s n=%3d base=%3d cand=%3d diff=%+.1fpp" % (
            tier, k, x, y, 100.0 * (y - x) / max(1, k)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
