"""Read-only mechanism check on the three pre-loss forks (codex 09:5x §2).

Compares original vs forked trace: first visible HP loss (step/amount), legal
action counts before that loss, and whether the fork postponed or reduced the
loss. No launches, no further search.
"""
import json
from pathlib import Path

SRC = Path("runs/hp0830_pilot_01").resolve()
FORK = Path("runs/hp0950_preloss_01").resolve()
CASES = {58: 17, 124: 12, 181: 16}


def load(p):
    return json.loads(p.read_text(encoding="utf8"))


def first_loss(tr):
    hps = [x["hp"] for x in tr]
    for k in range(1, len(tr)):
        if hps[k] < hps[k - 1]:
            return k, hps[k - 1] - hps[k], hps
    return None, 0, hps


def main():
    out = []
    for i, k in CASES.items():
        base = load(SRC / f"-1_{i}_0_0.json")["trace"]
        fork = load(FORK / f"{k}_{i}_0_0.json")["trace"]
        bs, ba, bhp = first_loss(base)
        fs, fa, fhp = first_loss(fork)
        legal_before = [len(x["legal"]) for x in base[:bs]] if bs else []
        alt_before = [len(x["legal"]) for x in fork[:fs]] if fs else []
        diverge = next((n for n, (x, y) in enumerate(zip(base, fork))
                        if x["top1"] != y["top1"]), None)
        out.append(dict(index=i, fork_step=k,
                        base=dict(steps=len(base), first_loss=bs, amount=ba,
                                  hp_start=bhp[0], hp_end=bhp[-1],
                                  legal_before=legal_before),
                        fork=dict(steps=len(fork), first_loss=fs, amount=fa,
                                  hp_start=fhp[0], hp_end=fhp[-1],
                                  legal_before=alt_before),
                        diverge=diverge,
                        delayed=(fs is not None and bs is not None and fs > bs),
                        reduced=(fa < ba if (fs is not None and bs is not None) else None),
                        exit_hp_fork=fork[-1]["hp"]))
    (FORK / "_mech_1000.json").write_text(json.dumps(out, indent=2, ensure_ascii=False),
                                          encoding="utf8")
    for r in out:
        b, f = r["base"], r["fork"]
        print(f"{r['index']:>3} k={r['fork_step']:>2} "
              f"loss {b['first_loss']}(-{b['amount']}) -> {f['first_loss']}(-{f['amount']}) "
              f"steps {b['steps']}->{f['steps']} hp_end {b['hp_end']}->{f['hp_end']} "
              f"delayed={r['delayed']} reduced={r['reduced']} diverge={r['diverge']}")
    print("HP1000_MECH_OK", len(out))


if __name__ == "__main__":
    main()
