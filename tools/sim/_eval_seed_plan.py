"""Offline frozen-plan reproduction. Never publish or change runs."""
import os
import sys
from collections import Counter, defaultdict
from tempfile import TemporaryDirectory
import hashlib
import json
import random
from pathlib import Path

ROOTS = 24
PANELS = 5
GAMES = 96
START_SEED = 121507
OUT = Path(__file__).resolve().parent / "runs" / "_eval_seed_plan.json"
SPACE = 10 ** 9


def panel_seeds(eval_seed: int, games: int = GAMES):
    rng = random.Random(eval_seed)
    return [rng.randint(1, SPACE) for _ in range(games)]



FROZEN = "512BA0D8A46A73BED024D3715BBF10667B8A9461966A7DFF12E84F4D079BA642"
FILE_SHA = "458E3560C3AC458577FAB27BFA30B322631A94000E5E25903A2B884D47EDD02D"
INDEX_SHA = "FBF222D951DF9D2B682E6BC0FF9D8E877EECF4364380F3EA78FD315C6A95D547"
HISTORY_SHA = "D56E551BF91C05F5939192AE529602CC2E38CC2A42C2396FCEE9778AF56C212E"


def sha(data):
    return hashlib.sha256(data).hexdigest().upper()


def reject(value):
    raise ValueError(f"invalid JSON token or duplicate key: {value}")


def unique_object(items):
    obj = {}
    for key, value in items:
        if key in obj:
            reject(key)
        obj[key] = value
    return obj


def parse(text, path):
    try:
        return json.loads(text, parse_constant=reject, object_pairs_hook=unique_object)
    except ValueError as exc:
        raise ValueError(f"{path}: {exc}") from exc


def read_eval(path):
    rows = parse(path.read_text(encoding="utf-8"), path)
    if not isinstance(rows, list) or not rows:
        raise ValueError(f"{path}: expected nonempty array")
    seeds = set()
    for i, row in enumerate(rows):
        seed = row.get("seed") if isinstance(row, dict) else None
        if type(seed) is not int or not 1 <= seed <= SPACE or seed in seeds:
            raise ValueError(f"{path}[{i}]: invalid or duplicate seed")
        seeds.add(seed)
    return seeds


def fail_walk(error):
    raise error


def exclusions(runs):
    index = Path(__file__).with_name("_eval_history_0210.txt").read_text(encoding="utf-8")
    if sha(index.encode()) != INDEX_SHA:
        raise ValueError("history inventory changed")
    required = set(index.splitlines())
    paths = set()
    for directory, _, files in os.walk(runs, onerror=fail_walk):
        for name in files:
            if Path(name.lower()).match("eval_*.json"):
                paths.add((Path(directory) / name).relative_to(runs).as_posix())
    if required - paths:
        raise ValueError(f"missing history: {sorted(required - paths)[:3]}")
    sources = defaultdict(set)
    baseline = set()
    count = 0
    for path in sorted(paths):
        ids = read_eval(runs / path)
        if path in required:
            baseline.update(ids)
            count += len(ids)
        for seed in ids:
            sources[seed].add(path)
    if count != 56044 or sha(",".join(map(str, sorted(baseline))).encode()) != HISTORY_SHA:
        raise ValueError("registered history changed")
    print(f"history_files={len(paths)} unique={len(sources)}")
    for seed in range(150000, 153000):
        sources[seed].add("reserved:150000-152999")
    for k in range(80):
        sources[271003 + 104729 * k].add("reserved:271003+104729k")
    for ev in range(55000, 55010):
        for seed in panel_seeds(ev):
            sources[seed].add(f"diagnostic:{ev}")
    # Reserve complete registered batches, including runs absent from derived pools.
    for split, base, size, batches in (("train", 7410000, 96, 4), ("holdout", 8420000, 32, 5)):
        for batch in range(batches):
            path = runs / "d13_resample_raw" / f"{split}_{batch:02}.jsonl"
            with path.open(encoding="utf-8") as stream:
                header = parse(stream.readline(), path)
            if not isinstance(header, dict) or any(header.get(k) != v for k, v in {
                "record": "batch", "schema": "d13-resample-v1", "source_split": split,
                "batch_id": batch, "base_seed": base,
            }.items()):
                raise ValueError(f"{path}: invalid header")
            entries = header.get("plan")
            if not isinstance(entries, list) or len(entries) != size:
                raise ValueError(f"{path}: invalid plan")
            for k, entry in enumerate(entries, batch * size):
                seed = base + 104729 * k
                if (not isinstance(entry, dict) or type(entry.get("seed")) is not int
                        or entry["seed"] != seed or entry.get("global_k") != k):
                    raise ValueError(f"{path}: invalid entry {k}")
                sources[seed].add(path.relative_to(runs).as_posix())
    return sources


def generate(existing):
    used = {}
    plan = []
    skipped = []
    cursor = START_SEED
    for root in range(ROOTS):
        for panel in range(PANELS):
            for _ in range(1000):
                ev = cursor
                cursor += 1
                seeds = panel_seeds(ev)
                counts = Counter(seeds)
                conflicts = [
                    ("duplicate_within_panel", {s for s in counts if counts[s] > 1}),
                    ("intersect_selected", {s for s in counts if s in used}),
                    ("intersect_excluded", {s for s in counts if s in existing}),
                ]
                hits = set().union(*(ids for _, ids in conflicts))
                if hits:
                    origins = {used[s] for s in hits if s in used}
                    origins.update(src for s in hits for src in existing.get(s, ()))
                    if conflicts[0][1]:
                        origins.add(f"candidate:{ev}")
                    event = dict(root=root, panel=panel, eval_seed=ev,
                                 why=[why for why, ids in conflicts if ids], hits=len(hits),
                                 sample=sorted(hits)[:3], source=sorted(origins))
                    skipped.append(event)
                    print(json.dumps(event, ensure_ascii=True))
                    continue
                used.update(dict.fromkeys(seeds, f"selected:{root}/{panel}"))
                plan.append({"root": root, "panel": panel, "eval_seed": ev, "seeds": seeds})
                break
            else:
                raise RuntimeError(f"attempt limit at {root}/{panel}")

    # 根间交集：逐根集合两两求交（24 根 276 对，规模小，直接算）
    per_root = {}
    for e in plan:
        per_root.setdefault(e["root"], set()).update(e["seeds"])
    root_ids = sorted(per_root)
    pair_hits = []
    for i in range(len(root_ids)):
        for j in range(i + 1, len(root_ids)):
            inter = per_root[root_ids[i]] & per_root[root_ids[j]]
            if inter:
                pair_hits.append({"a": root_ids[i], "b": root_ids[j], "n": len(inter), "sample": sorted(inter)[:3]})

    total = len(plan) * GAMES
    uniq = len(set().union(*per_root.values()))
    payload_hash = hashlib.sha256(
        json.dumps([[e["root"], e["panel"], e["eval_seed"], e["seeds"]] for e in plan],
                   separators=(",", ":")).encode()
    ).hexdigest().upper()

    overlap_existing = len(set().union(*per_root.values()).intersection(existing))

    print(f"panels={len(plan)} seeds={total} unique={uniq} skipped_attempts={len(skipped)}")
    print(f"cross_root_pairs_with_overlap={len(pair_hits)}")
    print(f"overlap_with_exclusions={overlap_existing}")
    print(f"manifest_sha256={payload_hash}")
    print(f"eval_seed_range={plan[0]['eval_seed']}..{plan[-1]['eval_seed']}")

    ok = (len(plan) == ROOTS * PANELS and uniq == total and not pair_hits and not overlap_existing
          and all(len(e["seeds"]) == GAMES for e in plan))
    payload = {
        "spec": {"roots": ROOTS, "panels": PANELS, "games_per_panel": GAMES,
                 "start_eval_seed": START_SEED, "seed_space": [1, SPACE],
                 "generator": "random.Random(eval_seed).randint(1, 10**9) x games",
                 "source": "joint_ppo.py:932-934"},
        "ok": ok,
        "totals": {"panels": len(plan), "seeds": total, "unique": uniq,
                   "cross_root_pairs_with_overlap": len(pair_hits),
                   "overlap_with_previous_evals": overlap_existing},
        "manifest_sha256": payload_hash,
        "skipped": skipped,
        "cross_root_hits": pair_hits,
        "plan": plan,
    }
    return payload


def main():
    if len(sys.argv) != 1:
        print("usage: python -B _eval_seed_plan.py", file=sys.stderr)
        return 1
    try:
        print(sys.version)
        existing = exclusions(OUT.parent)
        frozen = OUT.read_bytes()
        if sha(frozen) != FILE_SHA:
            raise ValueError("frozen file changed; quarantine")
        contaminated = False
        for entry in json.loads(frozen)["plan"]:
            hits = sorted(set(entry["seeds"]).intersection(existing))
            if hits:
                contaminated = True
                print(json.dumps(dict(root=entry["root"], panel=entry["panel"],
                                      eval_seed=entry["eval_seed"], why=["frozen_overlap"],
                                      hits=len(hits), sample=hits[:3],
                                      source=sorted({p for s in hits for p in existing[s]}))),
                      file=sys.stderr)
        if contaminated:
            print("STOP: retire and preregister", file=sys.stderr)
            return 3
        payload = generate(existing)
        with TemporaryDirectory() as directory:
            candidate = Path(directory) / OUT.name
            candidate.write_bytes(json.dumps(payload, ensure_ascii=False).encode())
            data = candidate.read_bytes()
            print(f"file_sha256={sha(data)}")
            if not payload["ok"] or payload["manifest_sha256"] != FROZEN or data != frozen:
                return 2
        return 0
    except (OSError, ValueError, RecursionError) as exc:
        print(f"input/IO: {exc}", file=sys.stderr)
        return 3
    except RuntimeError as exc:
        print(exc, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
