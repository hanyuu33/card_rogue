# -*- coding: utf-8 -*-
"""离线核读 CF 命中步的「槽位->牌/目标」映射（只读 runs/ 里已落的 battles + branches）。

用法：python tools/sim/_recheck_cf_hits.py runs/battle_obs_cf_1218_r3 [--out detail.json]
校验：
  1) branches.jsonl 每行的 obs_digest 与 battles/<tag>.jsonl 对应步 obs 的 digest 逐行一致；
  2) 输出 CF-HIT / CTRL-BREAK / sweep 可翻盘步的可读映射（牌名、目标单位、格子）。
"""
import argparse
import collections
import hashlib
import json
import os


def canon(o):
    return json.dumps(o, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def obs_digest(obs):
    return hashlib.sha256(canon(obs).encode("utf-8")).hexdigest()[:16]


def cell_map(obs):
    m = {}
    for b in (obs.get("board") or []):
        try:
            m[int(b.get("r", 0)) * 3 + int(b.get("c", 0))] = b
        except Exception:
            pass
    return m


def unit(b, cell=None):
    if not b:
        return None
    d = {"id": b.get("id"), "name": b.get("name"), "hp": b.get("hp"), "own": b.get("own")}
    if cell is not None:
        d["cell"] = cell
        d["r"] = b.get("r")
        d["c"] = b.get("c")
    return d


def desc(obs, a):
    hand = obs.get("hand") or []
    cm = cell_map(obs)
    k = a[0] if a else ""
    x = int(a[1]) if len(a) > 1 else 0
    y = int(a[2]) if len(a) > 2 else 0
    d = {"kind": k, "x": x, "y": y}
    if k in ("play", "spell", "effect"):
        if 0 <= x < len(hand):
            h = hand[x]
            d["card"] = {"slot": x, "name": h.get("name"), "id": h.get("id"), "cost": h.get("cost"),
                         "kind": h.get("kind")}
        if k in ("play", "spell"):
            d["target"] = unit(cm.get(y), y)
    elif k in ("attack", "move"):
        d["attacker"] = unit(cm.get(x), x)
        d["target"] = unit(cm.get(y), y)
    return d


def fmt(d):
    if not isinstance(d, dict):
        return "?"
    s = d.get("kind", "?")
    c = d.get("card")
    if c:
        s += " h[%s]=%s(%s,cost=%s)" % (c.get("slot"), c.get("name"), c.get("id"), c.get("cost"))
    if d.get("kind") == "attack":
        a = d.get("attacker") or {}
        t = d.get("target") or {}
        s += " %s@%s -> %s@%s(hp=%s)" % (a.get("name"), a.get("cell"), t.get("name"), t.get("cell"), t.get("hp"))
    elif d.get("target"):
        t = d["target"]
        s += " -> cell%s %s(id=%s hp=%s own=%s)" % (t.get("cell"), t.get("name"), t.get("id"), t.get("hp"), t.get("own"))
    return s


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    bdir = os.path.join(args.root, "battles")
    steps = {}
    for fn in sorted(os.listdir(bdir)):
        if not fn.endswith(".jsonl"):
            continue
        rows = [json.loads(l) for l in open(os.path.join(bdir, fn), encoding="utf-8") if l.strip()]
        tag = rows[0]["tag"]
        steps[tag] = {int(r["i"]): r for r in rows[1:] if r.get("kind") == "step"}
    br = [json.loads(l) for l in open(os.path.join(args.root, "branches.jsonl"), encoding="utf-8") if l.strip()]

    mismatch = 0
    for r in br:
        rec = steps.get(r["tag"], {}).get(int(r["step"]))
        if rec is None or obs_digest(rec["obs"]) != r["obs_digest"]:
            mismatch += 1
    print("integrity: rows=%d obs_digest_mismatch=%d" % (len(br), mismatch))

    hits = [r for r in br if (not r.get("orig_won")) and r.get("prefix_match") and r.get("branch_won")]
    ctrls = [r for r in br if r.get("orig_won") and r.get("prefix_match") and not r.get("branch_won")]
    sw_flip = [r for r in br if not r.get("orig_won") and "sweep_total" in r and r.get("sweep_win_count", 0) > 0]

    out = {"hits": [], "ctrl_breaks": [], "sweep_flippable": [], "integrity_mismatch": mismatch}

    print("\n=== CF HITS (%d rows, %d games) ===" % (len(hits), len(set(r["tag"] for r in hits))))
    for r in hits:
        rec = steps[r["tag"]][int(r["step"])]
        o = rec["obs"]
        d = desc(o, r["chosen"]), desc(o, r["alt"])
        sw = [desc(o, a) for a in (r.get("sweep_wins") or [])]
        print("- %s step=%d turn=%s hp=%s/%s energy=%s n_act=%d sweep=%s/%s" % (
            r["tag"], r["step"], o.get("turn"), o.get("hp"), o.get("hp_opp"), o.get("energy"),
            r["n_actions"], r.get("sweep_win_count", "-"), r.get("sweep_total", "-")))
        print("    chosen : %s  [%s]" % (fmt(d[0]), json.dumps(r["chosen"])))
        print("    alt    : %s  [%s] -> 分支胜" % (fmt(d[1]), json.dumps(r["alt"])))
        for w in sw[:6]:
            print("    win-alts: %s" % fmt(w))
        out["hits"].append({"tag": r["tag"], "level": r["level"], "step": r["step"], "turn": o.get("turn"),
                            "hp": o.get("hp"), "hp_opp": o.get("hp_opp"), "energy": o.get("energy"),
                            "n_actions": r["n_actions"], "chosen": r["chosen"], "alt": r["alt"],
                            "chosen_desc": fmt(d[0]), "alt_desc": fmt(d[1]),
                            "sweep_win_count": r.get("sweep_win_count"),
                            "sweep_total": r.get("sweep_total"),
                            "sweep_wins_desc": [fmt(w) for w in sw[:16]]})

    print("\n=== CTRL-BREAKS (won games where ONE sampled alt lost, %d rows) ===" % len(ctrls))
    for r in ctrls:
        rec = steps[r["tag"]][int(r["step"])]
        o = rec["obs"]
        print("- %s step=%d turn=%s hp=%s/%s n_act=%d sweep=%s/%s" % (
            r["tag"], r["step"], o.get("turn"), o.get("hp"), o.get("hp_opp"), r["n_actions"],
            r.get("sweep_win_count", "-"), r.get("sweep_total", "-")))
        print("    chosen(won): %s" % fmt(desc(o, r["chosen"])))
        print("    alt(lost)  : %s" % fmt(desc(o, r["alt"])))
        out["ctrl_breaks"].append({"tag": r["tag"], "level": r["level"], "step": r["step"],
                                   "chosen_desc": fmt(desc(o, r["chosen"])), "alt_desc": fmt(desc(o, r["alt"])),
                                   "sweep_win_count": r.get("sweep_win_count"),
                                   "sweep_total": r.get("sweep_total")})

    print("\n=== SWEEP-FLIPPABLE (lost-game sampled step with >=1 winning alt, %d rows) ===" % len(sw_flip))
    for r in sw_flip:
        rec = steps[r["tag"]][int(r["step"])]
        o = rec["obs"]
        print("- %s step=%d turn=%s hp=%s/%s n_act=%d sweep_win=%d/%d" % (
            r["tag"], r["step"], o.get("turn"), o.get("hp"), o.get("hp_opp"), r["n_actions"],
            r["sweep_win_count"], r["sweep_total"]))
        print("    chosen : %s" % fmt(desc(o, r["chosen"])))
        for w in (r.get("sweep_wins") or [])[:8]:
            print("    win-alt: %s  [%s]" % (fmt(desc(o, w)), json.dumps(w)))
        out["sweep_flippable"].append({"tag": r["tag"], "level": r["level"], "step": r["step"],
                                       "sweep_win_count": r["sweep_win_count"], "sweep_total": r["sweep_total"],
                                       "chosen_desc": fmt(desc(o, r["chosen"])),
                                       "win_alts": [fmt(desc(o, w)) for w in (r.get("sweep_wins") or [])[:16]]})

    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=1)
        print("\nwrote", args.out)


if __name__ == "__main__":
    main()
