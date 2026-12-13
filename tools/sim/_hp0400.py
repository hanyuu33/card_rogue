"""HP0140 fixed lanes. One persistent Python/Godot pair per axis and arm."""
from concurrent.futures import ProcessPoolExecutor
from contextlib import ExitStack
import json
import multiprocessing as mp
import os
from pathlib import Path
import socket
import subprocess
import sys
import time

import _hp0140 as h

GODOT = "C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"
PATHS = ("runs/l2_demo_weight_v1/macro_010.pt",
         "runs/codex_s7_seg5_from114/battle_046.pt", "runs/power_net_iter3.pt")
FILES = (*PATHS, GODOT, "_hp0400.py", "_hp0140.py", "joint_ppo.py", "run_env.gd")
LANES = [(a, t) for a in h.AXES for t in (False, True)]


def episode(seed, armed):
    env = h.j.env
    ack = env._rpc({"cmd": "hp0140", "next": armed})
    h.check(ack == dict(strict=True, entry={}, arm=False), ack)
    row = h.j.episode((PATHS[:2], seed, False, 13))[0]
    return dict(row=row, audit=env._rpc({"cmd": "hp0140", "next": False}))


def run(out, digest):
    h.check(h.j.torch.cuda.is_available(), "CUDA")
    h.check(all(os.getenv(k) == "1" for k in ("SIM_OBS_CTX", "SIM_INTEL")), "flags")
    expected = json.loads(Path("runs/_hp0140_lane_smoke/lane_pairs.json").read_text(
        encoding="utf8"))["sha256"]
    h.check(h.hashes(PATHS) == expected, "smoke weights")
    seeds = {a: [] for a in h.AXES}
    for a, seed in h.schedule():
        seeds[a].append(seed)
    out.mkdir(exist_ok=False)
    resource = out / "probe.tres"
    resource.write_text('[gd_resource type="GDScript" format=3]\n\n[resource]\nscript/source = '
                        + json.dumps(h.SOURCE) + '\n', encoding="utf8")
    ctx = mp.get_context("spawn")
    ports, pools, streams, queues = {}, {}, {}, []
    with h.j.training_slot(4), ExitStack() as stack:
        start = time.monotonic()
        for a in h.AXES:
            streams[a] = stack.enter_context((out / f"{a}.jsonl").open("x", encoding="utf8"))
        for a, t in LANES:
            tag = f"{a}_{'T' if t else 'C'}"
            with socket.socket() as sock:
                sock.bind(("127.0.0.1", 0))
                port = sock.getsockname()[1]
            h.check(port not in ports.values(), port)
            ports[tag] = port
            log = stack.enter_context((out / f"{tag}.log").open("xb"))
            proc = subprocess.Popen([GODOT, "--headless", "--path", str(h.j.ROOT),
                "--script", "res://" + resource.relative_to(h.j.ROOT).as_posix(),
                f"--port={port}", "--strict-keys"], cwd=h.j.ROOT, stdout=log,
                stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
            stack.callback(h.j.stop_env, proc)
            q = ctx.Queue()
            queues.append(q)
            q.put(port)
            pools[a, t] = stack.enter_context(ProcessPoolExecutor(
                1, mp_context=ctx, initializer=h.init, initargs=(q, PATHS[2])))
        (out / "manifest.json").write_text(json.dumps(dict(ports=ports, sha256=digest,
            axes=h.AXES, n=h.N), indent=2), encoding="utf8")
        for i in range(h.N):
            jobs = {(a,t): pools[a,t].submit(episode, seeds[a][i], t) for a,t in LANES}
            for a in h.AXES:
                pair = dict(axis=a, seed=seeds[a][i],
                            arms=[jobs[a,t].result() for t in (False, True)])
                streams[a].write(json.dumps(pair) + "\n")
                streams[a].flush()
                h.validate(pair)
            elapsed = time.monotonic() - start
            if (i+1) % 32 == 0:
                print("QC_PER_AXIS", i+1, round(elapsed, 1), flush=True)
            if elapsed > 3300:
                raise TimeoutError("55 min soft limit")
    with (out / "pairs.jsonl").open("xb") as dest:
        for a in h.AXES:
            dest.write((out / f"{a}.jsonl").read_bytes())


def main():
    out = Path(sys.argv[1]).resolve()
    verify = sys.argv[2:] == ["--verify"]
    h.check(verify or len(sys.argv) == 2, "OUT [--verify]")
    digest = h.hashes(FILES)
    if not verify:
        run(out, digest)
    manifest = json.loads((out / "manifest.json").read_text(encoding="utf8"))
    h.check(h.hashes(FILES) == manifest["sha256"], "inputs changed")
    h.check(len(set(manifest["ports"].values())) == 4, manifest)
    for tag in manifest["ports"]:
        log = (out / f"{tag}.log").read_text(encoding="utf8", errors="replace")
        h.check("SCRIPT ERROR" not in log and "Failed to load script" not in log, tag)
    report = h.summarize(out)
    summary = out / "summary.json"
    if verify:
        h.check(report == json.loads(summary.read_text(encoding="utf8")), report)
        print("HP0400_VERIFIED", report)
    else:
        summary.write_text(json.dumps(report, indent=2), encoding="utf8")
        print("HP0400_OK", report)


if __name__ == "__main__":
    main()
