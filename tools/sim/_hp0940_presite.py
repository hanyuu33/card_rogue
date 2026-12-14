"""Read-only: nearest replaceable decision before the first visible HP loss.

No launches. Reads the frozen traces from runs/hp0830_pilot_01 and the two
window records (early 8 / late 8) to decide whether a pre-loss single-point
test is even untested ground (codex 09:3x §2 second sentence).
"""
import json
from pathlib import Path

SRC = Path("runs/hp0830_pilot_01").resolve()
TAIL = Path("runs/hp0930_tail_01").resolve()


def load(p):
    return json.loads(p.read_text(encoding="utf8"))


def main():
    early = {r["index"]: r for r in load(SRC / "progress.json")}
    late = {r["index"]: r for r in load(TAIL / "progress.json")}
    out = []
    for i in sorted(early):
        if early[i]["rescue"] is not None:
            continue
        tr = load(SRC / f"-1_{i}_0_0.json")["trace"]
        hps = [x["hp"] for x in tr]
        loss = next((k for k in range(1, len(tr)) if hps[k] < hps[k - 1]), None)
        cand = None
        if loss is not None:
            for k in range(loss - 1, -1, -1):
                if tr[k]["second"] is not None:
                    cand = k
                    break
        tested = set(early[i]["tested"]) | set(late[i]["tested"])
        out.append(dict(index=i, level=early[i]["level"], seed=early[i]["seed"],
                        steps=len(tr), first_loss_step=loss,
                        first_loss_amount=(hps[loss - 1] - hps[loss]) if loss else None,
                        candidate=cand,
                        candidate_legal=(len(tr[cand]["legal"]) if cand is not None else None),
                        second_legal=(tr[cand]["second"] is not None if cand is not None else None),
                        in_early=(cand in set(early[i]["tested"])) if cand is not None else None,
                        in_late=(cand in set(late[i]["tested"])) if cand is not None else None,
                        untested=bool(cand is not None and cand not in tested)))
    (TAIL / "_presite_0940.json").write_text(json.dumps(out, indent=2, ensure_ascii=False),
                                             encoding="utf8")
    for r in out:
        print(f"{r['index']:>3} {r['level'][:6]} loss=@{r['first_loss_step']}"
              f"(-{r['first_loss_amount']}) cand={r['candidate']}"
              f" early={r['in_early']} late={r['in_late']} untested={r['untested']}")
    fresh = [r["index"] for r in out if r["untested"]]
    levels = {r["level"] for r in out if r["untested"]}
    print("HP0940_PRESITE_OK", len(out), "untested=", fresh, "levels=", len(levels))


if __name__ == "__main__":
    main()
