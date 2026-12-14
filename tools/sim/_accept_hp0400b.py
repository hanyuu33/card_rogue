# -*- coding: utf-8 -*-
"""Independent acceptance for runs/hp0400b_fresh_01 (main agent, not codex's verify).

Recomputes the paired Boss-reach judgement from the raw pair files with its own
code path (does not import _hp0400b / _hp0140 arithmetic), then cross-checks the
produced summary.json. Read-only.
"""
import json
import math
import sys
from pathlib import Path

OUT = Path(sys.argv[1] if len(sys.argv) > 1 else "runs/hp0400b_fresh_01")
AXES = (914101, 914102)


def boss(row):
    return int(row["rooms"].get("boss", {}).get("n", 0) > 0)


def binom_two_sided(b, c):
    """Exact McNemar p-value (two-sided) for discordant counts b, c."""
    n = b + c
    if n == 0:
        return 1.0
    k = min(b, c)
    tail = sum(math.comb(n, i) for i in range(k + 1)) / (2 ** n)
    return min(1.0, 2 * tail)


report = {}
ok = True
for axis in AXES:
    lines = (OUT / f"{axis}.jsonl").read_text(encoding="utf8").splitlines()
    pairs = [json.loads(x) for x in lines]
    n = len(pairs)
    only_t = only_c = both = neither = 0
    treated = 0
    entry_mismatch = []
    for p in pairs:
        c, t = p["arms"]
        bc, bt = boss(c["row"]), boss(t["row"])
        if bt and bc:
            both += 1
        elif bt:
            only_t += 1
        elif bc:
            only_c += 1
        else:
            neither += 1
        ec, et = c["audit"]["entry"], t["audit"]["entry"]
        if ec or et:
            if not ec or not et:
                entry_mismatch.append((p["seed"], "one-sided entry"))
                continue
            if {k: v for k, v in ec.items() if k != "after"} != {k: v for k, v in et.items() if k != "after"}:
                entry_mismatch.append((p["seed"], "entry differs beyond after"))
            elif et["after"] != et["cap"]:
                entry_mismatch.append((p["seed"], "T after != cap"))
            elif ec["after"] != ec["before"]:
                entry_mismatch.append((p["seed"], "C after != before"))
            if et["before"] < et["cap"]:
                treated += 1
    d = only_t - only_c
    se = 100 * math.sqrt((only_t + only_c - d ** 2 / n) / (n * (n - 1))) if n > 1 else float("nan")
    pp = 100 * d / n
    report[axis] = dict(n=n, T=only_t + both, C=only_c + both, both=both, neither=neither,
                        onlyT=only_t, onlyC=only_c, treated=treated, net=d,
                        pp=round(pp, 4), se_pp=round(se, 4),
                        mde80_pp=round(2.8 * se, 4), mcnemar_p=round(binom_two_sided(only_t, only_c), 4),
                        entry_mismatch=entry_mismatch[:5], entry_mismatch_count=len(entry_mismatch))
    ok &= not entry_mismatch

summary = json.loads((OUT / "summary.json").read_text(encoding="utf8"))
cross = {}
for s in summary["stats"]:
    mine = report[s["axis"]]
    cross[s["axis"]] = dict(
        n=(mine["n"], s["n"]), T=(mine["T"], s["T"]), C=(mine["C"], s["C"]),
        onlyT=(mine["onlyT"], s["onlyT"]), onlyC=(mine["onlyC"], s["onlyC"]),
        treated=(mine["treated"], s["treated"]),
        pp=(mine["pp"], round(s["pp"], 4)), se=(mine["se_pp"], round(s["se_pp"], 4)),
        mde=(mine["mde80_pp"], round(s["mde80_pp"], 4)))
    ok &= all(a == b for a, b in cross[s["axis"]].values())

launches = [json.loads(x) for x in (OUT / "launches.jsonl").read_text(encoding="utf8").splitlines()]
ports_by_round = {}
for r in launches:
    ports_by_round.setdefault((r["axis"], r["index"]), set()).add(r["port"])
port_conflict = [k for k, v in ports_by_round.items() if len(v) != 2]
alias = {r["godot_pid"] for r in launches}
dup_pid = len(launches) - len({(r["pid"], r["godot_pid"]) for r in launches})

res = dict(axes=report, cross_check=cross, all_match=ok,
           launches=len(launches), expected_launches=4 * 288,
           port_conflict=port_conflict[:5], duplicate_pid_rows=dup_pid,
           distinct_godot_pids=len(alias), distinct_python_pids=len({r["pid"] for r in launches}),
           decision=summary["decision"])
(OUT / "accept_independent.json").write_text(json.dumps(res, indent=2, ensure_ascii=False),
                                             encoding="utf8")
print(json.dumps({k: v for k, v in res.items() if k != "axes"}, ensure_ascii=False, indent=1))
print("PER_AXIS", json.dumps(report, ensure_ascii=False, indent=1))
print("ACCEPT_HP0400B_OK" if ok and not port_conflict and dup_pid == 0 else "ACCEPT_HP0400B_FAIL")
