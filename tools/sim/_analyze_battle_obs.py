# -*- coding: utf-8 -*-
"""只读分析：战斗内观测采集批（battles/*.jsonl + branches.jsonl）。

用法：python tools/sim/_analyze_battle_obs.py runs/battle_obs_cf_1218_r3 [--json out.json]
输出：数据集/分支/扫描统计 + 命中步的「槽位->牌/目标」映射 + 关卡分层。
"""
import argparse
import collections
import json
import os


def load_battles(root):
    bdir = os.path.join(root, "battles")
    out = []
    for fn in sorted(os.listdir(bdir)):
        if not fn.endswith(".jsonl"):
            continue
        with open(os.path.join(bdir, fn), encoding="utf-8") as f:
            rows = [json.loads(l) for l in f if l.strip()]
        if not rows or rows[0].get("kind") != "battle_meta":
            continue
        out.append(rows[0])
    return out


def load_jsonl(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        return [json.loads(l) for l in f if l.strip()]


def act_str(desc):
    if not isinstance(desc, dict):
        return "?"
    k = desc.get("kind", "?")
    card = desc.get("card") or {}
    tgt = desc.get("target") or desc.get("attacker") or None
    s = k
    if card:
        s += " h[%s]=%s(%s)" % (card.get("slot"), card.get("name"), card.get("id"))
    if k == "attack":
        a = desc.get("attacker") or {}
        s += " %s(%s)->%s(%s)" % (a.get("name"), a.get("idx"), (tgt or {}).get("name"), (tgt or {}).get("idx"))
    elif tgt:
        s += " -> %s(%s hp=%s own=%s)" % (tgt.get("name"), tgt.get("idx"), tgt.get("hp"), tgt.get("own"))
    return s


def pct(a, b):
    return (100.0 * a / b) if b else 0.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("--json", default="")
    args = ap.parse_args()
    metas = load_battles(args.root)
    br = load_jsonl(os.path.join(args.root, "branches.jsonl"))

    by_level = collections.OrderedDict()
    for m in metas:
        d = by_level.setdefault(m["level"], {"tier": m["tier"], "n": 0, "wins": 0, "steps": 0})
        d["n"] += 1
        d["wins"] += 1 if m["won"] else 0
        d["steps"] += int(m["steps"] or 0)

    n_games = len(metas)
    wins = sum(1 for m in metas if m["won"])
    print("== games=%d wins=%d (%.1f%%) levels=%d" % (n_games, wins, pct(wins, n_games), len(by_level)))
    print("%-22s %-8s %4s %4s %7s %7s" % ("level", "tier", "n", "w", "win%", "avg_step"))
    for lv, d in by_level.items():
        print("%-22s %-8s %4d %4d %6.1f%% %7.1f" % (lv, d["tier"], d["n"], d["wins"], pct(d["wins"], d["n"]),
                                                    d["steps"] / max(1, d["n"])))

    pm = sum(1 for r in br if r.get("prefix_match"))
    lost_rows = [r for r in br if not r.get("orig_won")]
    won_rows = [r for r in br if r.get("orig_won")]
    hits = [r for r in lost_rows if r.get("prefix_match") and r.get("branch_won")]
    print("\n== branches=%d prefix_match=%d/%d (%.1f%%)" % (len(br), pm, len(br), pct(pm, len(br))))
    print("lost-game rows=%d cf_hits=%d (%.1f%%)  unique-lost-games-hit=%d" % (
        len(lost_rows), len(hits), pct(len(hits), len(lost_rows)),
        len(set(r["tag"] for r in hits))))
    won_breaks = [r for r in won_rows if r.get("prefix_match") and not r.get("branch_won")]
    print("won-game ctrl rows=%d ctrl_breaks=%d (%.1f%%)  unique-won-games-broken=%d" % (
        len(won_rows), len(won_breaks), pct(len(won_breaks), len(won_rows)),
        len(set(r["tag"] for r in won_breaks))))

    sw = [r for r in br if "sweep_total" in r and r.get("prefix_match")]
    sw_lost = [r for r in sw if not r.get("orig_won")]
    sw_won = [r for r in sw if r.get("orig_won")]
    hit_sweep = [r for r in sw_lost if r["sweep_win_count"] > 0]
    flippable_steps = [r for r in sw_lost if r["sweep_win_count"] > 0]
    # 同一游戏内多个扫描步去重
    games_sweep_lost = set(r["tag"] for r in sw_lost)
    games_flippable = set(r["tag"] for r in flippable_steps)
    print("\n== alt-sweep rows=%d (lost=%d over %d games, won=%d)" % (len(sw), len(sw_lost), len(games_sweep_lost), len(sw_won)))
    if sw_lost:
        tot_alts = sum(r["sweep_total"] for r in sw_lost)
        tot_wins = sum(r["sweep_win_count"] for r in sw_lost)
        print("lost sweep: steps_with>=1_winning_alt=%d/%d (%.1f%%)  winning-alt fraction=%d/%d (%.2f%%)" % (
            len(flippable_steps), len(sw_lost), pct(len(flippable_steps), len(sw_lost)),
            tot_wins, tot_alts, pct(tot_wins, tot_alts)))
        print("lost sweep games with >=1 flippable sampled step=%d/%d" % (len(games_flippable), len(games_sweep_lost)))
        # 分布：可赢替代数 / 总替代数 分桶
        buckets = collections.Counter()
        for r in sw_lost:
            frac = r["sweep_win_count"] / max(1, r["sweep_total"])
            if r["sweep_win_count"] == 0:
                b = "0"
            elif frac < 0.05:
                b = ">0..5%"
            elif frac < 0.15:
                b = "5..15%"
            elif frac < 0.30:
                b = "15..30%"
            elif frac < 0.50:
                b = "30..50%"
            else:
                b = ">=50%"
            buckets[b] += 1
        print("lost sweep frac buckets:", dict(buckets))
    if sw_won:
        tot_alts = sum(r["sweep_total"] for r in sw_won)
        tot_wins = sum(r["sweep_win_count"] for r in sw_won)
        print("won control sweep: rows=%d winning-alt fraction=%d/%d (%.2f%%)" % (
            len(sw_won), tot_wins, tot_alts, pct(tot_wins, tot_alts)))

    print("\n== CF hits detail (lost game, alt -> win) ==")
    for r in hits:
        print("- %s step=%d turn=%s hp=%s/%s n_act=%d sweep=%s/%s" % (
            r["tag"], r["step"], r.get("turn"), r.get("hp_at"), r.get("hp_opp_at"), r["n_actions"],
            r.get("sweep_win_count", "-"), r.get("sweep_total", "-")))
        print("    chosen: %s" % act_str(r.get("chosen_desc")))
        print("    alt   : %s" % act_str(r.get("alt_desc")))

    print("\n== flippable sampled steps (sweep_win_count>0), even if the single sampled alt lost ==")
    for r in flippable_steps:
        if r.get("branch_won"):
            continue
        print("- %s step=%d turn=%s hp=%s sweep=%d/%d n_act=%d chosen=%s" % (
            r["tag"], r["step"], r.get("turn"), r.get("hp_at"), r["sweep_win_count"], r["sweep_total"],
            r["n_actions"], act_str(r.get("chosen_desc"))))
        print("    sampled alt lost: %s" % act_str(r.get("alt_desc")))
        if r.get("sweep_wins"):
            o = r["sweep_wins"][0]
            print("    sample winning alt: %s %s" % (o, [w for w in r["sweep_wins"]]))
            break

    # 关卡分层：扫描步可翻转率
    lv_stat = collections.OrderedDict()
    for r in sw_lost:
        d = lv_stat.setdefault(r["level"], [0, 0, 0])
        d[0] += 1
        d[1] += 1 if r["sweep_win_count"] > 0 else 0
        d[2] += r["sweep_win_count"]
    if lv_stat:
        print("\n== per-level sweep (lost rows) ==")
        for lv, (n, fl, w) in lv_stat.items():
            print("%-22s rows=%3d flippable=%3d (%.1f%%) winning_alts=%d" % (lv, n, fl, pct(fl, n), w))

    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({"games": n_games, "wins": wins, "branches": len(br), "cf_hits": len(hits),
                       "levels": {k: v for k, v in by_level.items()}}, f, ensure_ascii=False, indent=1)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
