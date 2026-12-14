"""Paired L2 third-entry HP intervention. Run from tools/sim."""
import argparse
from concurrent.futures import ProcessPoolExecutor
from contextlib import ExitStack
import hashlib
import json
import math
import multiprocessing as mp
import os
from pathlib import Path
import random
import socket
import subprocess
import time

import joint_ppo as j


# Standalone Godot text resource, loaded only by the experiment processes.
SOURCE = """extends "res://tools/sim/run_env.gd"

var treatment := false
var entry := {}

func _handle(line: String) -> void:
    var request: Variant = JSON.parse_string(line)
    if request is Dictionary and request.get("cmd") == "hp0140":
        _send({"strict": strict_keys, "entry": entry, "arm": treatment})
        treatment = bool(request["next"])
        entry = {}
        return
    super(line)

func _run_battle_now() -> void:
    var kind := str(RunState.pending_node.get("type", "battle"))
    if _battles == 2 and _battles_won == 2 and RunState.current_layer == 2 and not _stats.has("boss") and kind in ["battle", "elite"] and not RunState.pending_level.is_empty():
        entry = {
            "kind": kind, "node": RunState.current_node_id,
            "level": RunState.pending_level.get("name", ""),
            "enemy": JSON.stringify(RunState.pending_level).sha256_text(),
            "deck": JSON.stringify(_deck_dump()).sha256_text(),
            "relics": RunState.active_relics().duplicate(),
            "before": RunState.hp, "cap": RunState.max_hp,
            "prefix": _stats.duplicate(true)
        }
        if treatment and RunState.hp < RunState.max_hp:
            RunState.hp = RunState.max_hp
        super()
        entry["after"] = _battle_hp0
        entry["max_after"] = _battle_max0
        entry["seed"] = str(RunState.battle_seed)
        return
    super()
"""

N = 1536
AXES = (914101, 914102)


def check(ok, detail):
    if not ok:
        raise ValueError(detail)


def schedule():
    used = set()
    for axis in [*range(55000, 55003), *range(55014, 55021), 76141]:
        rng = random.Random(axis)
        used.update(rng.randint(1, 10**9) for _ in range(10000))
    for axis in AXES:
        rng = random.Random(axis)
        count = 0
        while count < N:
            seed = rng.randint(1, 10**9)
            if seed not in used:
                used.add(seed)
                count += 1
                yield axis, seed


def init(ports, intel):
    j.torch.manual_seed(121401)
    j.init_worker(ports, True, intel_path=intel, device="cuda", course_l2=True,
                  key_rew=10, shop_explore=True)
    hello = j.env._rpc({"cmd": "hp0140", "next": False})
    check(hello == {"strict": True, "entry": {}, "arm": False}, hello)


def boss(row):
    return int(row["rooms"].get("boss", {}).get("n", 0) > 0)


def validate(pair):
    c, t = pair["arms"]
    for arm, data in enumerate((c, t)):
        row, info = data["row"], data["audit"]
        check(info["strict"] and info["arm"] == bool(arm), info)
        check(row["seed"] == pair["seed"] and not row["cut"], row)
        rooms = [row["rooms"].get(k, {}) for k in ("battle", "elite")]
        n = sum(r.get("n", 0) for r in rooms)
        wins = sum(r.get("won", 0) for r in rooms)
        if not boss(row):
            check(row["layer"] == 2 and row["final_hp"] == 0 and n == wins + 1, row)
            check(bool(info["entry"]) == (n >= 3), row)
        e = info["entry"]
        if e:
            check(e["level"] and 0 < e["before"] <= e["cap"] == e["max_after"], e)
            check(e["after"] == e["cap" if arm else "before"], e)
            check(sum(e["prefix"].get(k, {}).get("won", 0)
                      for k in ("battle", "elite")) == 2, e)
    a, b = (x["audit"]["entry"] for x in (c, t))
    check(dict(a, after=0) == dict(b, after=0), pair)
    if not a or a["before"] == a["cap"]:
        check(c["row"] == t["row"], pair)
    return boss(t["row"]) - boss(c["row"])


def play(job):
    axis, seed, paths = job
    pair = dict(axis=axis, seed=seed, arms=[])
    # Each worker starts in control, then alternates at episode boundaries.
    for following in (True, False):
        row = j.episode((paths, seed, False, 13))[0]
        audit = j.env._rpc({"cmd": "hp0140", "next": following})
        pair["arms"].append(dict(row=row, audit=audit))
    validate(pair)
    return pair


def summarize(out):
    groups = {axis: [] for axis in AXES}
    with (out / "pairs.jsonl").open(encoding="utf8") as stream:
        for expected, line in zip(schedule(), stream, strict=True):
            pair = json.loads(line)
            check((pair["axis"], pair["seed"]) == expected, expected)
            groups[pair["axis"]].append(pair)
    stats = []
    for axis, pairs in groups.items():
        diff = [validate(p) for p in pairs]
        plus, minus = diff.count(1), diff.count(-1)
        net = plus - minus
        se = 100 * math.sqrt((plus + minus - net**2 / N) / (N * (N - 1)))
        entries = [p["arms"][0]["audit"]["entry"] for p in pairs]
        changed = sum(bool(e) and e["before"] < e["cap"] for e in entries)
        check(changed > 0, axis)
        c = sum(boss(p["arms"][0]["row"]) for p in pairs)
        stats.append(dict(axis=axis, n=N, treated=changed, C=c, T=c + net,
                          onlyT=plus, onlyC=minus, net=net, pp=100 * net / N,
                          se_pp=se, mde80_pp=2.8 * se))
    decision = "HOLD"
    if any(s["mde80_pp"] > 2 for s in stats):
        decision = "UNDERPOWERED"
    elif stats[0]["net"] * 100 >= 2 * N and stats[1]["net"] > 0:
        decision = "WAKE"
    return dict(stats=stats, decision=decision)


def hashes(paths):
    return {p: hashlib.sha256(Path(p).read_bytes()).hexdigest() for p in paths}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--verify", action="store_true")
    for key in ("godot", "macro", "battle", "intel"):
        parser.add_argument("--" + key)
    args = parser.parse_args()
    out = args.out.resolve()
    if args.verify:
        manifest = json.loads((out / "manifest.json").read_text())
        check(hashes(manifest["sha256"]) == manifest["sha256"], "weights changed")
        report = summarize(out)
        check(report == json.loads((out / "summary.json").read_text()), report)
        print("HP0140_VERIFIED", report)
        return
    start = time.monotonic()
    paths = (args.macro, args.battle, args.intel)
    check(all(paths) and args.godot and j.torch.cuda.is_available(), "paths/CUDA")
    check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    digest = hashes(paths)
    out.mkdir(exist_ok=False)
    resource = out / "probe.tres"
    resource.write_text('[gd_resource type="GDScript" format=3]\n\n[resource]\nscript/source = '
                        + json.dumps(SOURCE) + '\n', encoding="utf8")
    ctx = mp.get_context("spawn")
    ports = ctx.Queue()
    numbers = []
    with j.training_slot(4), ExitStack() as stack:
        for i in range(4):
            with socket.socket() as sock:
                sock.bind(("127.0.0.1", 0))
                port = sock.getsockname()[1]
            check(port not in numbers, port)
            numbers.append(port)
            log = stack.enter_context((out / f"env_{i}.log").open("xb"))
            cmd = [args.godot, "--headless", "--path", str(j.ROOT), "--script",
                   "res://" + resource.relative_to(j.ROOT).as_posix(),
                   f"--port={port}", "--strict-keys"]
            proc = subprocess.Popen(cmd, cwd=j.ROOT, stdout=log, stderr=subprocess.STDOUT,
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            stack.callback(j.stop_env, proc)
            ports.put(port)
        print("HP0140_PORTS", numbers)
        (out / "manifest.json").write_text(json.dumps(dict(ports=numbers, sha256=digest,
                                                          axes=AXES, n=N), indent=2))
        pool = stack.enter_context(ProcessPoolExecutor(4, mp_context=ctx, initializer=init,
                                                       initargs=(ports, args.intel)))
        jobs = [(a, s, paths[:2]) for a, s in schedule()]
        with (out / "pairs.jsonl").open("x", encoding="utf8") as stream:
            for offset in range(0, len(jobs), 64):
                for pair in pool.map(play, jobs[offset:offset+64]):
                    stream.write(json.dumps(pair) + "\n")
                stream.flush()
                elapsed = time.monotonic() - start
                print("HP0140_PAIRED", offset + 64, round(elapsed, 1))
                if elapsed > 3300:
                    raise TimeoutError("55 min budget")
    check(hashes(paths) == digest, "weights changed")
    report = summarize(out)
    (out / "summary.json").write_text(json.dumps(report, indent=2))
    print("HP0140_OK", report)


if __name__ == "__main__":
    main()
