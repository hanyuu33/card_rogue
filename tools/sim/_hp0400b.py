"""HP0140 design (b): one fresh Python + fresh Godot env per arm per episode.

Same probe / weights / seeds / invariants as `_hp0400.py`, but every arm-episode
runs in its own freshly spawned process with its own freshly spawned headless
Godot and its own port, so no lane history can leak across episodes (the failure
mode proven by `_codex_0700b_result.md`).

Usage:
  python _hp0400b.py runs/hp0400b_gate_01 --gate     # 4 fresh arms on i=118
  python _hp0400b.py runs/hp0400b_fresh_01           # 2 axes x 288 pairs
  python _hp0400b.py runs/hp0400b_fresh_01 --verify  # read-only recompute

Read-only w.r.t. the game: no training, no weight change, no *.gd edit.
"""
import hashlib
import json
import multiprocessing as mp
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import _hp0140 as h  # noqa: E402

GODOT = "C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"
PATHS = ("runs/l2_demo_weight_v1/macro_010.pt",
         "runs/codex_s7_seg5_from114/battle_046.pt", "runs/power_net_iter3.pt")
FILES = (*PATHS, GODOT, "_hp0400b.py", "_hp0140.py", "joint_ppo.py", "run_env.gd")

N_AXIS = 288
AXES = h.AXES
h.N = N_AXIS                      # schedule()/summarize() must agree on 288 per axis
SOFT_LIMIT = 3300.0               # 55 min, same as the codex decision
ARM_TIMEOUT = 300.0               # one arm-episode, includes CUDA init + env start
GATE_AXIS, GATE_INDEX = AXES[0], 118


class _Port:
    """Stand-in for the mp.Queue that `joint_ppo.init_worker` expects."""

    def __init__(self, port):
        self._port = port

    def get(self, timeout=None):
        return self._port


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def child(out, axis, idx, seed, armed, tag):
    """One arm-episode: fresh process, fresh Godot, fresh port, one episode."""
    port = free_port()
    log = (out / "logs" / f"{tag}_{idx:04d}.log").open("wb")
    proc = subprocess.Popen([GODOT, "--headless", "--path", str(h.j.ROOT), "--script",
                             "res://" + (out / "probe.tres").relative_to(h.j.ROOT).as_posix(),
                             f"--port={port}", "--strict-keys"],
                            cwd=h.j.ROOT, stdout=log, stderr=subprocess.STDOUT,
                            creationflags=subprocess.CREATE_NO_WINDOW)
    rec = dict(axis=axis, index=idx, seed=seed, arm=bool(armed), tag=tag, port=port,
               pid=os.getpid(), godot_pid=proc.pid)
    start = time.monotonic()
    try:
        h.init(_Port(port), PATHS[2])
        ack = h.j.env._rpc({"cmd": "hp0140", "next": bool(armed)})
        h.check(ack == dict(strict=True, entry={}, arm=False), ack)
        row = h.j.episode((PATHS[:2], seed, False, 13))[0]
        audit = h.j.env._rpc({"cmd": "hp0140", "next": False})
        h.check(audit.get("arm") == bool(armed), audit)
        rec.update(row=row, audit=audit, secs=round(time.monotonic() - start, 3), exit=0)
    finally:
        try:
            h.j.stop_env(proc)
        finally:
            log.close()
    (out / "arms" / f"{tag}_{idx:04d}.json").write_text(
        json.dumps(rec, indent=2, ensure_ascii=False), encoding="utf8")


def run_round(out, jobs):
    """Launch all four arms of one round as independent processes, then join."""
    ctx = mp.get_context("spawn")
    procs = []
    for axis, idx, seed, armed, tag in jobs:
        proc = ctx.Process(target=child, args=(out, axis, idx, seed, armed, tag))
        proc.start()
        procs.append((tag, proc))
    deadline = time.monotonic() + ARM_TIMEOUT
    bad = []
    for tag, proc in procs:
        proc.join(max(1.0, deadline - time.monotonic()))
        if proc.is_alive():
            proc.terminate()
            proc.join(10)
            if proc.is_alive():
                proc.kill()
                proc.join(5)
            bad.append(f"{tag}:timeout")
        elif proc.exitcode != 0:
            bad.append(f"{tag}:exit={proc.exitcode}")
    if bad:
        raise RuntimeError(f"ARM_FAILED {bad}")
    got = {}
    for axis, idx, seed, armed, tag in jobs:
        rec = json.loads((out / "arms" / f"{tag}_{idx:04d}.json").read_text(encoding="utf8"))
        h.check(rec["axis"] == axis and rec["index"] == idx and rec["seed"] == seed, rec)
        h.check(rec["arm"] is bool(armed) and rec["exit"] == 0, rec)
        got[tag] = rec
    h.check(len({r["port"] for r in got.values()}) == len(got), "ports not unique")
    return got


def _seeds():
    seeds = {a: [] for a in AXES}
    for axis, seed in h.schedule():
        seeds[axis].append(seed)
    for axis in AXES:
        h.check(len(seeds[axis]) == N_AXIS, len(seeds[axis]))
        h.check(len(set(seeds[axis])) == N_AXIS, "duplicate seed")
    return seeds


def _prepare(out, digest, mode):
    out.mkdir(parents=True, exist_ok=False)
    (out / "logs").mkdir()
    (out / "arms").mkdir()
    (out / "probe.tres").write_text(
        '[gd_resource type="GDScript" format=3]\n\n[resource]\nscript/source = '
        + json.dumps(h.SOURCE) + '\n', encoding="utf8")
    (out / "manifest.json").write_text(json.dumps(
        dict(mode=mode, axes=AXES, n=N_AXIS, gate=[GATE_AXIS, GATE_INDEX], sha256=digest),
        indent=2), encoding="utf8")


def gate(out, digest):
    _prepare(out, digest, "gate")
    seeds = _seeds()
    seed = seeds[GATE_AXIS][GATE_INDEX]
    layout = [("C1", False), ("C2", False), ("T1", True), ("T2", True)]
    got = run_round(out, [(GATE_AXIS, GATE_INDEX, seed, armed, tag) for tag, armed in layout])
    for tag in ("C1", "C2"):
        h.check(got[tag]["audit"]["arm"] is False, got[tag]["audit"])
    for tag in ("T1", "T2"):
        h.check(got[tag]["audit"]["arm"] is True, got[tag]["audit"])
    h.check(got["C1"]["row"] == got["C2"]["row"], "C rows differ")
    h.check(got["C1"]["audit"] == got["C2"]["audit"], "C entries differ")
    h.check(got["T1"]["row"] == got["T2"]["row"], "T rows differ")
    h.check(got["T1"]["audit"] == got["T2"]["audit"], "T entries differ")
    pair = dict(axis=GATE_AXIS, seed=seed,
                arms=[dict(row=got["C1"]["row"], audit=got["C1"]["audit"]),
                      dict(row=got["T1"]["row"], audit=got["T1"]["audit"])])
    h.validate(pair)
    ec, et = got["C1"]["audit"]["entry"], got["T1"]["audit"]["entry"]
    h.check(ec["before"] == 70 and ec["after"] == 70 and ec["cap"] == 71, ec)
    h.check(et["before"] == 70 and et["after"] == 71 and et["cap"] == 71, et)
    summary = dict(seed=seed, C_before=ec["before"], C_after=ec["after"],
                   T_before=et["before"], T_after=et["after"],
                   ports=sorted(r["port"] for r in got.values()),
                   secs={k: v["secs"] for k, v in got.items()})
    (out / "gate.json").write_text(json.dumps(summary, indent=2), encoding="utf8")
    print("HP0400B_GATE_OK", json.dumps(summary, ensure_ascii=False), flush=True)


def run(out, digest):
    h.check(h.j.torch.cuda.is_available(), "CUDA")
    h.check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    expected = json.loads(Path("runs/_hp0140_lane_smoke/lane_pairs.json").read_text(
        encoding="utf8"))["sha256"]
    h.check(h.hashes(PATHS) == expected, "smoke weights")
    seeds = _seeds()
    _prepare(out, digest, "run")
    launches = (out / "launches.jsonl").open("x", encoding="utf8")
    streams = {a: (out / f"{a}.jsonl").open("x", encoding="utf8") for a in AXES}
    start = time.monotonic()
    try:
        with h.j.training_slot(4):
            for i in range(N_AXIS):
                jobs = [(a, i, seeds[a][i], armed, f"{a}_{'T' if armed else 'C'}")
                        for a in AXES for armed in (False, True)]
                got = run_round(out, jobs)
                for axis in AXES:
                    c, t = got[f"{axis}_C"], got[f"{axis}_T"]
                    pair = dict(axis=axis, seed=seeds[axis][i],
                                arms=[dict(row=c["row"], audit=c["audit"]),
                                      dict(row=t["row"], audit=t["audit"])])
                    h.validate(pair)
                    streams[axis].write(json.dumps(pair) + "\n")
                    streams[axis].flush()
                    for tag, rec in (("C", c), ("T", t)):
                        launches.write(json.dumps(dict(
                            axis=axis, index=i, seed=seeds[axis][i], arm=tag,
                            port=rec["port"], pid=rec["pid"], godot_pid=rec["godot_pid"],
                            secs=rec["secs"])) + "\n")
                    launches.flush()
                if (i + 1) % 16 == 0:
                    print("QC_PER_AXIS", i + 1, round(time.monotonic() - start, 1), flush=True)
                if time.monotonic() - start > SOFT_LIMIT:
                    raise TimeoutError("55 min soft limit")
    finally:
        for stream in streams.values():
            stream.close()
        launches.close()
    with (out / "pairs.jsonl").open("xb") as dest:
        for axis in AXES:
            dest.write((out / f"{axis}.jsonl").read_bytes())
    report = h.summarize(out)
    (out / "summary.json").write_text(json.dumps(report, indent=2), encoding="utf8")
    print("HP0400B_OK", json.dumps(report, ensure_ascii=False), flush=True)


def verify(out):
    manifest = json.loads((out / "manifest.json").read_text(encoding="utf8"))
    h.check(manifest["mode"] == "run", manifest.get("mode"))
    h.check(h.hashes(FILES) == manifest["sha256"], "inputs changed")
    seeds = _seeds()
    for axis in AXES:
        lines = (out / f"{axis}.jsonl").read_text(encoding="utf8").splitlines()
        h.check(len(lines) == N_AXIS, (axis, len(lines)))
        for i, (line, expected) in enumerate(zip(lines, seeds[axis], strict=True)):
            pair = json.loads(line)
            h.check(pair["axis"] == axis and pair["seed"] == expected, (axis, i))
            h.validate(pair)
    merged = (out / "pairs.jsonl").read_bytes()
    h.check(merged == b"".join((out / f"{a}.jsonl").read_bytes() for a in AXES), "merge")
    launches = [json.loads(x) for x in
                (out / "launches.jsonl").read_text(encoding="utf8").splitlines()]
    h.check(len(launches) == 4 * N_AXIS, len(launches))
    keys = {(r["axis"], r["index"], r["arm"]) for r in launches}
    h.check(len(keys) == 4 * N_AXIS, "duplicate launch record")
    h.check(all(r["port"] > 0 and r["pid"] > 0 and r["godot_pid"] > 0 for r in launches), "meta")
    for path in sorted((out / "logs").glob("*.log")):
        text = path.read_text(encoding="utf8", errors="replace")
        h.check("SCRIPT ERROR" not in text and "Failed to load script" not in text, path.name)
    report = h.summarize(out)
    h.check(report == json.loads((out / "summary.json").read_text(encoding="utf8")), report)
    print("HP0400B_VERIFIED", json.dumps(report, ensure_ascii=False), flush=True)


def main():
    out = Path(sys.argv[1]).resolve()
    mode = sys.argv[2:]
    h.check(mode in ([], ["--gate"], ["--verify"]), "OUT [--gate|--verify]")
    if mode == ["--verify"]:
        verify(out)
        return
    digest = h.hashes(FILES)
    if mode == ["--gate"]:
        gate(out, digest)
    else:
        run(out, digest)


if __name__ == "__main__":
    main()
