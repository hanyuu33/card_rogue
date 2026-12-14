"""Bounded natural-HP discovery only. No training or treatment arms."""
import argparse
import json
import os
from pathlib import Path

import _hp0800_replay as r

b, h, check = r.b, r.h, r.check
AXIS, HOLD = 12140831, 12140832
LEVELS = ("赫尔墨斯的试炼", "机甲巨兵")
OUT = Path("runs/hp0830_pilot_01").resolve()


def verify():
    root = r.out
    rows = r.read(root / "progress.json")
    check(len(rows) == 9 and [(x["index"], x["rescue"]) for x in rows
                             if x["rescue"] is not None] == [(40, 4), (189, 1)], rows)
    for i, k, win in [(40, 4, True), (65, 7, False)]:
        c, t, alt = [r.read(root / f"{tag}.json") for tag in
                     (f"-1_{i}_0_0", f"-1_{i}_0_1", f"{k}_{i}_0_1")]
        a, z = c["trace"], t["trace"]
        diffs = [n for n, (x, y) in enumerate(zip(a, z)) if x["top1"] != y["top1"]]
        check(c["won"] and not t["won"] and diffs[0] == k, i)
        check(all(a[n]["legal"] == z[n]["legal"] for n in range(k+1)), i)
        check(a[k]["top1"] == z[k]["top2"] and a[k]["top2"] == z[k]["top1"], i)
        check(alt["trace"][:k+1] == z[:k] + [dict(z[k], chosen=z[k]["second"])]
              and alt["won"] is win, i)
        if i == 65:
            check(diffs[:3] == [7, 8, 23] and (len(a), len(z)) == (56, 51), diffs)
        print(i, a[k]["hp"], z[k]["hp"], diffs, "fork won", win)
    print("HP0830_ALIGN_OK")


def search(rec):
    i = rec["index"]
    pair = dict(axis=AXIS, seed=rec["seed"], arms=[rec])

    def play(k=-1, repeat=0):
        return r.replay(pair, i, k, repeat, arm=0)

    base = play()
    check(not base["won"] and base == play(repeat=1), i)
    row = dict(index=i, seed=rec["seed"], level=rec["audit"]["entry"]["level"],
               tested=[], rescue=None)
    for k, item in enumerate(base["trace"]):
        if item["second"] is None:
            continue
        alt = play(k)
        check(alt["trace"][:k+1] == base["trace"][:k] +
              [dict(item, chosen=item["second"])], (i, k))
        row["tested"].append(k)
        if alt["won"]:
            check(alt == play(k, 1), (i, k))
            row.update(rescue=k, obs=item["obs"], legal=item["legal"],
                       preferred=item["second"], rejected=item["first"])
            break
        if len(row["tested"]) == 8:
            break
    return row


def pilot():
    check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    digest = r.read(r.source / "manifest.json")["sha256"]
    check(h.hashes(b.FILES) == digest, "input drift")
    h.AXES = (*b.AXES, AXIS, HOLD)
    schedule = list(h.schedule())
    seeds = [s for a, s in schedule if a == AXIS]
    check(len(seeds) == 288 and len(set(s for _, s in schedule)) == len(schedule), "seeds")
    b._prepare(OUT, digest, "pilot")
    plan = dict(mode="natural", axis=AXIS, seeds=seeds, reserved_axis=HOLD,
                levels=LEVELS, per_level=4, sha256=digest,
                scripts=h.hashes(("_hp0800_replay.py", "_hp0830.py")))
    (OUT / "manifest.json").write_text(json.dumps(plan, indent=2), encoding="utf8")
    selected = {name: [] for name in LEVELS}
    for start in range(0, len(seeds), 4):
        jobs = [(AXIS, i, seeds[i], False, f"s{i}") for i in range(start, start+4)]
        for rec in b.run_round(OUT, jobs).values():
            i, audit, row = rec["index"], rec["audit"], rec["row"]
            log = (OUT / "logs" / f"s{i}_{i:04d}.log").read_bytes()
            check(b"SCRIPT ERROR" not in log and not row["cut"] and row["seed"] == seeds[i]
                  and audit["strict"] and not audit["arm"], i)
            e = audit["entry"]
            if not e:
                continue
            check(0 < e["before"] == e["after"] <= e["cap"] == e["max_after"], i)
            group = selected.get(e["level"])
            rooms = [row["rooms"].get(key, {}) for key in ("battle", "elite")]
            if (group is not None and len(group) < 4 and not h.boss(row)
                    and row["layer"] == 2 and row["final_hp"] == 0
                    and sum(x.get("n", 0) for x in rooms) == 3
                    and sum(x.get("won", 0) for x in rooms) == 2):
                group.append(rec)
    r.out, b.child = OUT, r.traced_child
    rows = []
    for group in selected.values():
        for rec in group:
            rows.append(search(rec))
    check(h.hashes(b.FILES) == digest and h.hashes(tuple(plan["scripts"])) == plan["scripts"],
          "input drift")
    (OUT / "progress.json").write_text(json.dumps(rows, indent=2), encoding="utf8")
    print("HP0830_PILOT_OK", len(rows), sum(x["rescue"] is not None for x in rows))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--pilot", action="store_true")
    args = parser.parse_args()
    verify()
    if args.pilot:
        with r.j.training_slot(4):
            pilot()
