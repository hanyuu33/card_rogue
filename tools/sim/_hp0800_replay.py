"""Fresh-process, single-action counterfactuals on the frozen HP0400b panel."""
import hashlib
import json
import os
from pathlib import Path

import _hp0400b as b

h = b.h
j = h.j
check = h.check
original_child = b.child
source = Path("runs/hp0400b_fresh_01")
out = Path("runs/hp0800_replay_01").resolve()


def read(path):
    return json.loads(path.read_text(encoding="utf8"))


def traced_child(directory, axis, idx, seed, armed, tag):
    step, act = j.battle_step, j.combat.act
    fork = int(tag.split("_")[0])
    trace = []
    result = {}

    def observe(obs, train, records, guard):
        before = obs["run"]
        if before["n_battles"] != 2:
            return step(obs, train, records, guard)
        check(not train and not result, "unexpected battle")
        digest = hashlib.sha256(json.dumps(obs, sort_keys=True).encode()).hexdigest()

        def choose(model, state, mask, device, greedy=False):
            first, lp, value = act(model, state, mask, device, greedy)
            check(greedy and mask[first], "invalid greedy action")
            other = mask.copy()
            other[first] = False
            second = act(model, state, other, device, True)[0] if other.any() else None
            chosen = second if len(trace) == fork else first
            check(chosen is not None and mask[chosen], "illegal fork")
            mapping = j.combat.ActionMap(obs["battle"])
            trace.append(dict(obs=digest, hp=obs["battle"]["hp"], legal=mask.nonzero()[0].tolist(),
                              top1=mapping.action_of(first),
                              top2=mapping.action_of(second) if second is not None else None,
                              first=first, second=second, chosen=chosen))
            return chosen, lp, value

        j.combat.act = choose
        try:
            nxt = step(obs, train, records, guard)
        finally:
            j.combat.act = act
        after = nxt["run"]
        if after["n_battles"] > 2:
            result["won"] = after["n_won"] > before["n_won"]
        return nxt

    j.battle_step = observe
    original_child(directory, axis, idx, seed, armed, tag)
    check(trace and result, "missing battle")
    (directory / f"{tag}.json").write_text(json.dumps(dict(trace=trace, **result)), encoding="utf8")


def replay(pair, idx, fork=-1, repeat=0, arm=1):
    tag = f"{fork}_{idx}_{repeat}_{arm}"
    rec = b.run_round(out, [(pair["axis"], idx, pair["seed"], bool(arm), tag)])[tag]
    log = (out / "logs" / f"{tag}_{idx:04d}.log").read_bytes()
    check(b"SCRIPT ERROR" not in log and not rec["row"]["cut"], tag)
    expected = pair["arms"][arm]
    check(rec["audit"] == expected["audit"], tag)
    if fork < 0:
        check(rec["row"] == expected["row"], tag)
    return read(out / f"{tag}.json")


def main():
    check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    digest = read(source / "manifest.json")["sha256"]
    check(h.hashes(b.FILES) == digest, "input drift")
    pairs = [json.loads(line) for line in (source / "914101.jsonl").read_text(encoding="utf8").splitlines()]
    panel = [40, 43, 49, 61, 77, 189, 228, 283, 65]
    check([pairs[i]["seed"] for i in panel] == [
        8557243, 525199639, 504580574, 31739087, 957034921,
        504117840, 135419239, 340428499, 500881394], "wrong panel")
    b._prepare(out, digest, "replay")
    b.child = traced_child
    rows = []
    for idx in panel:
        pair = pairs[idx]
        h.validate(pair)
        base = replay(pair, idx)
        check(not base["won"] and base == replay(pair, idx, repeat=1), idx)
        if idx in (40, 65):
            check(replay(pair, idx, arm=0)["won"], idx)
        row = dict(index=idx, seed=pair["seed"], tested=[], rescue=None)
        for k, item in enumerate(base["trace"]):
            if item["second"] is None:
                continue
            alt = replay(pair, idx, k)
            trace = alt["trace"]
            check(trace[:k] == base["trace"][:k] and
                  trace[k] == dict(item, chosen=item["second"]), (idx, k))
            row["tested"].append(k)
            if alt["won"]:
                check(alt == replay(pair, idx, k, 1), (idx, k))
                row["rescue"] = k
                break
            if len(row["tested"]) == 8:
                break
        rows.append(row)
        (out / "progress.json").write_text(json.dumps(rows, indent=2), encoding="utf8")
    check(h.hashes(b.FILES) == digest, "input drift")
    print("HP0800_REPLAY_OK", sum(r["rescue"] is not None for r in rows))


if __name__ == "__main__":
    with j.training_slot(4):
        main()
