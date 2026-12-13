# -*- coding: utf-8 -*-
"""Read-only diagnostic: replay a lane prefix in one fresh env, dump entry audit.

Usage: python _diag_hp0400_prefix.py <outdir> <axis> <armed 0|1> <n>
Runs seeds[0:n] of the given axis in a single fresh env (same order as _hp0400),
printing the per-seed (before,cap,after,level,node) so two lanes can be compared.

No training, no weight change, no *.gd edit.
"""
import json
import multiprocessing as mp
import os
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
    axis = int(sys.argv[2])
    armed = bool(int(sys.argv[3]))
    n = int(sys.argv[4])
    out.mkdir(parents=True, exist_ok=False)
    resource = out / "probe.tres"
    resource.write_text('[gd_resource type="GDScript" format=3]\n\n[resource]\nscript/source = '
                        + json.dumps(h.SOURCE) + '\n', encoding="utf8")
    seeds = [s for a, s in h.schedule() if a == axis][:n]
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
        rows = []
        for i, seed in enumerate(seeds):
            ack = j.env._rpc({"cmd": "hp0140", "next": armed})
            h.check(ack == dict(strict=True, entry={}, arm=False), ack)
            row = j.episode((PATHS[:2], seed, False, 13))[0]
            audit = j.env._rpc({"cmd": "hp0140", "next": False})
            e = audit.get("entry") or {}
            rec = dict(i=i, seed=seed, boss=int(row["rooms"].get("boss", {}).get("n", 0) > 0),
                       final_hp=row["final_hp"], level=row.get("result", ""),
                       before=e.get("before"), cap=e.get("cap"), after=e.get("after"),
                       node=e.get("node"), kind=e.get("kind"),
                       deck=e.get("deck"), enemy=e.get("enemy"))
            rows.append(rec)
            print("PREFIX", json.dumps(rec, ensure_ascii=False), flush=True)
        (out / "prefix.json").write_text(json.dumps(rows, indent=2, ensure_ascii=False), encoding="utf8")
    finally:
        try:
            proc.terminate()
            proc.wait(timeout=10)
        except Exception:
            pass
        log.close()


if __name__ == "__main__":
    main()
