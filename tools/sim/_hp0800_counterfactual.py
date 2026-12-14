# -*- coding: utf-8 -*-
"""Counterexample localisation dictated by _codex_0800_result.md §2 step 3.

For the two pairs where control reached the boss but the refilled arm died in the
third battle (panel index 40 / seed 8557243 and index 65 / seed 500881394), align
the control and treatment decision traces collected by _hp0800_replay.py and report
the first decision where HP, legal set or top-1 action diverge.

Read-only: consumes runs/hp0800_replay_01/*.json, starts nothing.
"""
import json
from pathlib import Path

OUT = Path("runs/hp0800_replay_01")
PANEL = {40: 8557243, 65: 500881394}


def load(idx, arm):
    return json.loads((OUT / f"-1_{idx}_0_{arm}.json").read_text(encoding="utf8"))


for idx, seed in PANEL.items():
    c, t = load(idx, 0), load(idx, 1)
    print(f"\n=== index {idx} seed {seed} | C won={c.get('won')} steps={len(c['trace'])} | "
          f"T won={t.get('won')} steps={len(t['trace'])} ===")
    first = None
    n = min(len(c["trace"]), len(t["trace"]))
    for i in range(n):
        a, b = c["trace"][i], t["trace"][i]
        diff = {k: (a[k], b[k]) for k in ("hp", "legal", "top1", "top2", "obs")
                if a.get(k) != b.get(k)}
        if diff:
            first = i
            print(f"first divergence at decision {i}")
            for k, (va, vb) in diff.items():
                if k == "obs":
                    print(f"  obs digest: C {va[:12]} vs T {vb[:12]}")
                elif k == "legal":
                    print(f"  legal: C {va} vs T {vb}")
                else:
                    print(f"  {k}: C {va} vs T {vb}")
            break
    if first is None:
        print(f"no divergence in the first {n} decisions (shorter arm ends first)")
    both = min(len(c["trace"]), len(t["trace"]))
    print(f"aligned decisions: {both}; C steps {len(c['trace'])}; T steps {len(t['trace'])}")
    hp_c = [x["hp"] for x in c["trace"][:6]]
    hp_t = [x["hp"] for x in t["trace"][:6]]
    print(f"first 6 HP  C {hp_c}  T {hp_t}")
    print(f"first 6 top1 C {[x['top1'] for x in c['trace'][:6]]}")
    print(f"first 6 top1 T {[x['top1'] for x in t['trace'][:6]]}")
    print(f"legal-set sizes C {sorted({len(x['legal']) for x in c['trace']})} "
          f"T {sorted({len(x['legal']) for x in t['trace']})}")
print("\nCOUNTERFACTUAL_ALIGN_OK")
