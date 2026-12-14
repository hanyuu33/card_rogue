# -*- coding: utf-8 -*-
"""Follow-up dictated by _codex_0700b_result.md §2: group treated pairs by the
third-battle entry level, count refills and deaths in that battle, order by deaths.

Death in the third battle is derived structurally (no string parsing):
run ended with final_hp == 0, never reached the boss, and exactly 3 battles were
fought (battle.n + elite.n == 3) -> the treatment battle was the last one.

Read-only.
"""
import json
import sys
from collections import defaultdict
from pathlib import Path

OUT = Path(sys.argv[1] if len(sys.argv) > 1 else "runs/hp0400b_fresh_01")
AXES = (914101, 914102)


def boss(row):
    return int(row["rooms"].get("boss", {}).get("n", 0) > 0)


def fought(row):
    return sum(row["rooms"].get(k, {}).get("n", 0) for k in ("battle", "elite"))


def died_in_third(row):
    return (not boss(row)) and row["final_hp"] == 0 and fought(row) == 3


lines = []
rows = []
for axis in AXES:
    pairs = [json.loads(x) for x in (OUT / f"{axis}.jsonl").read_text(encoding="utf8").splitlines()]
    groups = defaultdict(lambda: dict(treated=0, died=0, boss=0, seeds=[], before=[]))
    for p in pairs:
        t = p["arms"][1]
        e = t["audit"]["entry"]
        if not e or e["before"] >= e["cap"]:
            continue
        g = groups[e["level"]]
        g["treated"] += 1
        g["before"].append(e["before"])
        g["died"] += int(died_in_third(t["row"]))
        g["boss"] += boss(t["row"])
        g["seeds"].append(p["seed"])
    rows.append((axis, groups))

for axis, groups in rows:
    total = sum(g["treated"] for g in groups.values())
    print(f"\n=== axis {axis}: treated {total}, groups {len(groups)} ===")
    print("| entry level | treated | died at 3rd | died % | reached boss | mean HP before |")
    print("| --- | ---: | ---: | ---: | ---: | ---: |")
    for level, g in sorted(groups.items(), key=lambda kv: (-kv[1]["died"], -kv[1]["treated"])):
        mean_before = sum(g["before"]) / len(g["before"])
        pct = 100.0 * g["died"] / g["treated"]
        print(f"| {level} | {g['treated']} | {g['died']} | {pct:.1f}% | {g['boss']} | {mean_before:.1f} |")
        lines.append(dict(axis=axis, level=level, treated=g["treated"], died=g["died"],
                          died_pct=round(pct, 1), boss=g["boss"],
                          mean_before=round(mean_before, 1), seeds=g["seeds"]))

top = max(lines, key=lambda r: (r["died"], r["treated"]))
print(f"\nTOP_GROUP axis={top['axis']} level={top['level']} treated={top['treated']} "
      f"died={top['died']} seeds={top['seeds'][:8]}")
(OUT / "third_battle_groups.json").write_text(
    json.dumps(dict(groups=lines, top=top), indent=2, ensure_ascii=False), encoding="utf8")
print("THIRD_BATTLE_AUDIT_OK")
