"""Incremental tail search on the five frozen natural-HP misses."""
import argparse
import json
import os
from pathlib import Path

import _hp0830 as p

r, b, check = p.r, p.b, p.check
OUT = Path("runs/hp0930_tail_01").resolve()
SEARCH = 12140833


def panel():
    m = r.read(p.OUT / "manifest.json")
    check(m["axis"] == p.AXIS and m["reserved_axis"] == p.HOLD
          and m["mode"] == "natural" and len(set(m["seeds"])) == 288, "source")
    hashes = {**m["sha256"], **m["scripts"]}
    check(p.h.hashes(tuple(hashes)) == hashes, "input drift")
    rows = r.read(p.OUT / "progress.json")
    cases = {}
    for row in rows:
        i = row["index"]
        if row["rescue"] is not None:
            check((i, row["rescue"]) == (73, 2), i)
            continue
        rec = r.read(p.OUT / "arms" / f"s{i}_{i:04d}.json")
        a, z = rec["audit"], rec["row"]
        e = a["entry"]
        check(rec["axis"] == p.AXIS and rec["index"] == i and
              rec["seed"] == row["seed"] == z["seed"] == m["seeds"][i]
              and a["strict"] and not a["arm"] and not z["cut"] and z["final_hp"] == 0
              and 0 < e["before"] == e["after"] <= e["cap"] == e["max_after"]
              and e["level"] == row["level"] == p.LEVELS[int(i >= 124)], i)
        base = r.read(p.OUT / f"-1_{i}_0_0.json")
        check(not base["won"] and base == r.read(p.OUT / f"-1_{i}_1_0.json"), i)
        tr = base["trace"]
        choices = [k for k, x in enumerate(tr) if x["second"] is not None]
        check(all(x["hp"] > 0 and x["chosen"] == x["first"] for x in tr)
              and choices[:8] == row["tested"], i)
        steps = [k for k in reversed(choices[-8:]) if k not in row["tested"]]
        cases[i] = (rec, tr, steps)
    check(len(rows) == 6 and list(cases) == [56, 58, 76, 124, 181]
          and [len(c[2]) for c in cases.values()] == [8, 8, 1, 8, 8], "panel")
    return hashes, cases


def save(out, name, obj):
    (out / name).write_text(json.dumps(obj, ensure_ascii=False, indent=2), encoding="utf8")


def run(hashes, cases, *, out=OUT, search=SEARCH, mode="tail",
        verify=panel, marker="HP0930_TAIL_OK"):
    b._prepare(out, hashes, mode)
    r.out, b.child = out, r.traced_child
    save(out, "manifest.json", dict(search=search, source_axis=p.AXIS, hold=p.HOLD,
                               sha256=hashes, steps={i: c[2] for i, c in cases.items()}))
    rows = []
    for i, (rec, tr, steps) in cases.items():
        pair = dict(axis=p.AXIS, seed=rec["seed"], arms=[rec])
        row = dict(index=i, seed=rec["seed"], level=rec["audit"]["entry"]["level"],
                   tested=[], rescue=None)
        for k in steps:
            x = tr[k]
            check(x["second"] in x["legal"] and x["second"] != x["first"], (i, k))
            alt = r.replay(pair, i, k, arm=0)
            check(alt["trace"][:k+1] == tr[:k] + [dict(x, chosen=x["second"])], (i, k))
            row["tested"].append(k)
            if alt["won"]:
                check(alt == r.replay(pair, i, k, 1, arm=0), (i, k))
                row.update(rescue=k, obs=x["obs"], legal=x["legal"],
                           preferred=x["second"], rejected=x["first"])
                break
        rows.append(row)
        save(out, "progress.json", rows)
    check(verify() == (hashes, cases), "source drift")
    wins = [row for row in rows if row["rescue"] is not None]
    passed = len({w["seed"] for w in wins}) >= 3 and len({w["level"] for w in wins}) == 2
    launches = sum(len(row["tested"]) for row in rows) + len(wins)
    print(marker, len(rows), len(wins), "launches", launches,
          "PASS" if passed else "STOP")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--run", action="store_true")
    args = parser.parse_args()
    check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    hashes, cases = panel()
    print("HP0930_PLAN_OK 5 33 38", {i: c[2] for i, c in cases.items()}, flush=True)
    if args.run:
        with r.j.training_slot(4):
            run(hashes, cases)
