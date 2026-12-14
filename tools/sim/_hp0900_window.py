"""Read-only window-coverage check on the 08:3x natural-HP pilot traces.

No launches, no training, no writes outside runs/hp0830_pilot_01/_window_0900.json.
Answers codex 08:3x §1 follow-up: for未翻盘局, report first HP loss, remaining legal
actions after the 8-attempt window, and whether the last choice before the fatal
HP loss fell outside that window.
"""
import json
from pathlib import Path

OUT = Path("runs/hp0830_pilot_01").resolve()
RESCUE_ONLY = False


def load(rows):
    recs = []
    for r in rows:
        i = r["index"]
        base = json.loads((OUT / f"-1_{i}_0_0.json").read_text(encoding="utf8"))
        tr = base["trace"]
        recs.append(dict(index=i, seed=r["seed"], level=r["level"], won=base["won"],
                         tested=r["tested"], rescue=r["rescue"], trace=tr))
    return recs


def analyse(rec):
    tr, tested = rec["trace"], rec["tested"]
    n = len(tr)
    hps = [x["hp"] for x in tr]
    drops = [(k, hps[k - 1] - hps[k]) for k in range(1, n) if hps[k] < hps[k - 1]]
    first = dict(step=drops[0][0], loss=drops[0][1], hp_before=hps[drops[0][0] - 1],
                 hp_after=hps[drops[0][0]]) if drops else None
    fatal = next((k for k in range(n) if hps[k] == 0), None)
    # decisions with a legal alternative, in decision order
    testable = [k for k, x in enumerate(tr) if x["second"] is not None]
    window_end = tested[-1] if tested else -1
    after = [k for k in testable if k > window_end]
    total_loss = hps[0] - hps[-1]
    # Trace HP is pre-action. Terminal HP may only appear in the episode row.
    last_choice = testable[-1] if testable else None
    return dict(index=rec["index"], seed=rec["seed"], level=rec["level"], won=rec["won"],
                rescue=rec["rescue"], steps=n, hp_start=hps[0], hp_end=hps[-1],
                first_loss=first, drops=len(drops), total_loss=total_loss,
                testable_total=len(testable), window_end=window_end,
                tested_count=len(tested), untested_testable=len(after),
                untested_steps=after[:12], fatal_step=fatal, last_step=n - 1,
                last_choice=last_choice, choice_outside_window=bool(after),
                hp_at_window_end=hps[window_end] if 0 <= window_end < n else None,
                last_legal=len(tr[-1]["legal"]), last_can_alt=tr[-1]["second"] is not None)


def main():
    rows = json.loads((OUT / "progress.json").read_text(encoding="utf8"))
    recs = load(rows)
    out = [analyse(r) for r in recs]
    (OUT / "_window_0900.json").write_text(json.dumps(out, indent=2, ensure_ascii=False),
                                           encoding="utf8")
    for r in out:
        f = r["first_loss"]
        print(f"{r['index']:>3} {r['level'][:6]} steps={r['steps']:>2} "
              f"first_loss=@{f['step'] if f else '-'}(-{f['loss'] if f else '-'}) "
              f"last_choice={r['last_choice']} win_end={r['window_end']} "
              f"outside={r['choice_outside_window']} untested_after={r['untested_testable']} "
              f"last_legal={r['last_legal']} rescue={r['rescue']}")
    outside = [r["index"] for r in out if r["choice_outside_window"] and r["rescue"] is None]
    print("HP0900_WINDOW_OK", len(out), "outside_window_nonrescue=", outside)


if __name__ == "__main__":
    main()
