# -*- coding: utf-8 -*-
"""Read-only diagnostic: run ONE scheduled seed (by index) in a fresh env.

Usage: python _diag_hp0400_single.py <outdir> <axis> <index> <armed 0|1> [--repeat]
Prints the entry audit and the run summary. No training, no weight change, no *.gd edit.
"""
import json
import multiprocessing as mp
import socket
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import _hp0140 as h  # noqa: E402
import joint_ppo as j  # noqa: E402

GODOT = r"C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"
PATHS = ("runs/l2_demo_weight_v1/macro_010.pt",
         "runs/codex_s7_seg5_from114/battle_046.pt",
         "runs/power_net_iter3.pt")


def main():
    out = Path(sys.argv[1]).resolve()
    axis, idx, armed = int(sys.argv[2]), int(sys.argv[3]), bool(int(sys.argv[4]))
    repeat = "--repeat" in sys.argv
    out.mkdir(parents=True, exist_ok=False)
    resource = out / "probe.tres"
    resource.write_text('[gd_resource type="GDScript" format=3]\n\n[resource]\nscript/source = '
                        + json.dumps(h.SOURCE) + '\n', encoding="utf8")
    seed = [s for a, s in h.schedule() if a == axis][idx]
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    log = (out / "env.log").open("wb")
    proc = subprocess.Popen([GODOT, "--headless", "--path", str(j.ROOT), "--script",
                             "res://" + resource.relative_to(j.ROOT).as_posix(),
                             f"--port={port}", "--strict-keys"],
                            cwd=j.ROOT, stdout=log, stderr=subprocess.STDOUT,
                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    try:
        q = mp.get_context("spawn").Queue()
        q.put(port)
        h.init(q, PATHS[2])
        trials = 2 if repeat else 1
        for k in range(trials):
            ack = j.env._rpc({"cmd": "hp0140", "next": armed})
            h.check(ack == dict(strict=True, entry={}, arm=False), ack)
            row = j.episode((PATHS[:2], seed, False, 13))[0]
            audit = j.env._rpc({"cmd": "hp0140", "next": False})
            rec = dict(trial=k, axis=axis, idx=idx, seed=seed,
                       entry=audit.get("entry"), arm=audit.get("arm"),
                       boss=int(row["rooms"].get("boss", {}).get("n", 0) > 0),
                       result=row.get("result"), final_hp=row["final_hp"],
                       rooms=row["rooms"])
            print("SINGLE", json.dumps(rec, ensure_ascii=False), flush=True)
            (out / f"single_{k}.json").write_text(json.dumps(rec, indent=2, ensure_ascii=False),
                                                 encoding="utf8")
    finally:
        try:
            proc.terminate()
            proc.wait(timeout=10)
        except Exception:
            pass
        log.close()


if __name__ == "__main__":
    main()
