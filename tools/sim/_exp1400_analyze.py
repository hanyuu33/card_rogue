"""R1400 预注册裁决：eval_016「到过 Boss 战」按 seed 配对，双侧精确 McNemar。

判据（_exp1400_prereg.md §4）：
  净正（NEW 独胜对 > OLD0 独胜对）且 p<.05 且 至少两个面板方向为正 -> PASS（仅进入独立复验）
  其他 -> STOP（结案，不追加训练）

用法：python _exp1400_analyze.py [--root runs/_exp1400]
"""
import argparse
import json
import math
from pathlib import Path

PANELS = [("P1", 150901, 150000), ("P2", 151901, 151000), ("P3", 152901, 152000)]


def reached_boss(row):
    rooms = row.get("rooms") or {}
    boss = rooms.get("boss") or {}
    return int(boss.get("n", 0)) > 0


def mcnemar_exact(b, c):
    """Two-sided exact McNemar p-value (binomial on discordant pairs)."""
    n = b + c
    if n == 0:
        return 1.0
    k = min(b, c)
    tail = sum(math.comb(n, i) for i in range(0, k + 1)) / (2 ** n)
    return min(1.0, 2 * tail)


def load(path):
    rows = json.loads(path.read_text(encoding="utf-8"))
    return {int(r["seed"]): r for r in rows}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="runs/_exp1400")
    args = ap.parse_args()
    root = Path(args.root)

    panels = []
    tot_b = tot_c = 0
    missing = []
    for tag, _seed, panel_start in PANELS:
        new_f = root / f"{tag}NEW" / "eval_016.json"
        old_f = root / f"{tag}OLD0" / "eval_016.json"
        if not new_f.is_file() or not old_f.is_file():
            missing.append(tag)
            continue
        new, old = load(new_f), load(old_f)
        shared = sorted(set(new) & set(old))
        b = c = both = neither = 0
        for s in shared:
            rn, ro = reached_boss(new[s]), reached_boss(old[s])
            if rn and not ro:
                b += 1
            elif ro and not rn:
                c += 1
            elif rn and ro:
                both += 1
            else:
                neither += 1
        p = mcnemar_exact(b, c)
        panels.append(dict(panel=tag, seeds=len(shared), new_only=b, old_only=c,
                           both=both, neither=neither,
                           new_rate=round((b + both) / max(1, len(shared)), 4),
                           old_rate=round((c + both) / max(1, len(shared)), 4),
                           p=round(p, 6), direction=("+" if b > c else "-" if c > b else "0")))
        tot_b += b
        tot_c += c

    if missing:
        print("EXP1400_ANALYZE INCOMPLETE missing=%s" % ",".join(missing))
        print(json.dumps(panels, ensure_ascii=False, indent=1))
        return

    total_p = mcnemar_exact(tot_b, tot_c)
    positive_panels = sum(1 for p_ in panels if p_["direction"] == "+")
    passed = (tot_b > tot_c) and total_p < 0.05 and positive_panels >= 2
    verdict = dict(pairs=sum(p_["seeds"] for p_ in panels), new_only=tot_b, old_only=tot_c,
                   p=round(total_p, 6), positive_panels=positive_panels,
                   net=(tot_b - tot_c), decision="PASS_REPLICATION_ONLY" if passed else "STOP")
    print(json.dumps(panels, ensure_ascii=False, indent=1))
    print("EXP1400_VERDICT " + json.dumps(verdict, ensure_ascii=False))
    (root / "verdict.json").write_text(json.dumps(dict(panels=panels, verdict=verdict),
                                                  ensure_ascii=False, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main()
