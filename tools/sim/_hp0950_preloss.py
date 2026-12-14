"""One fresh fork per eligible natural-HP loss, no new screening."""
import argparse
import os
from pathlib import Path

import _hp0930_tail as tail

check, read = tail.check, tail.r.read
OUT = Path("runs/hp0950_preloss_01").resolve()
SEARCH = 12140834
EXPECTED = {58: (19, 17), 124: (14, 12), 181: (18, 16)}


def panel():
    hashes, source = tail.panel()
    late = read(tail.OUT / "progress.json")
    sites = read(tail.OUT / "_presite_0940.json")
    check(len(late) == len(sites) == len(source), "incomplete inputs")
    cases, fresh = {}, {}
    for (i, (rec, tr, steps)), row, site in zip(source.items(), late, sites):
        level = rec["audit"]["entry"]["level"]
        check(row["index"] == site["index"] == i and
              row["seed"] == site["seed"] == rec["seed"] and
              row["level"] == site["level"] == level and
              row["tested"] == steps and row["rescue"] is None, i)
        loss = next(k for k in range(1, len(tr)) if tr[k]["hp"] < tr[k-1]["hp"])
        choices = [k for k, x in enumerate(tr) if x["second"] is not None]
        k = max(n for n in choices if n < loss)
        new = k not in choices[:8] and k not in steps
        check(site["first_loss_step"] == loss and site["candidate"] == k
              and site["untested"] is new, i)
        if new:
            x = tr[k]
            check(x["second"] in x["legal"] and x["second"] != x["first"], i)
            fresh[i] = loss, k
            cases[i] = rec, tr, [k]
    check(fresh == EXPECTED and len({c[0]["seed"] for c in cases.values()}) == 3,
          fresh)
    return hashes, cases


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--run", action="store_true")
    args = parser.parse_args()
    check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    hashes, cases = panel()
    print("HP0950_PLAN_OK 3 3 6", {i: c[2] for i, c in cases.items()}, flush=True)
    if args.run:
        with tail.r.j.training_slot(4):
            tail.run(hashes, cases, out=OUT, search=SEARCH, mode="preloss",
                     verify=panel, marker="HP0950_PRELOSS_OK")
