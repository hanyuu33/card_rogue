# -*- coding: utf-8 -*-
"""通用 V/F 双集真刀探针（零训练，与 R1915 曲线同口径）。

用途：给「新增有效候选权重」（队列30 的 b250/b300 末权重等）补测 V/F 各 40 局，
避免用一次性脚本重复复制口径。口径固定：42/524、启示者、greedy、500 步、
V=173003 / F=191003、步长 104729、端口 8905。

用法：
  python _probe_ckpt_vf.py --ckpt b250_last=runs/_ckpt_k30_b250/00_启示者.pt \
      --ckpt b250_best140=runs/_ckpt_k30_b250/best_00_启示者.pt \
      --out runs/_probe_vf_b250.json
输出：每权重每集合的胜数、掉血、步数、逐局位图。
"""
import argparse
import json
import os
import statistics
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SIM)

from _real_hp_probe import ensure_env, load_model, run  # noqa: E402
from env_client import EnvClient  # noqa: E402

GAMES = 40
HP_RATIO = 0.15
SEED_SETS = {"V": 173003, "F": 191003}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", action="append", required=True, help="name=path，可重复")
    ap.add_argument("--out", default="runs/_probe_vf.json")
    ap.add_argument("--port", type=int, default=8905)
    args = ap.parse_args()

    d = json.load(open(os.path.join(SIM, "runs", "_iv_d7_lean.json"), encoding="utf-8"))
    e = d["runs"][0]
    kw = dict(level=e["level"], hp=int(e["hp"]), max_hp=int(e["max_hp"]),
              difficulty=int(e.get("difficulty") or 0))
    kw["hp"] = max(1, int(round(kw["hp"] * HP_RATIO)))
    if e.get("deck_cards"):
        kw["deck_cards"] = e["deck_cards"]
    else:
        kw["deck_ids"] = [int(x) for x in e["deck"]]
    if e.get("relics"):
        kw["relics"] = [int(x) for x in e["relics"]]
    print("题面 %s hp=%d/%d 牌 %d 张 端口 %d" % (
        kw["level"], kw["hp"], kw["max_hp"],
        len(kw.get("deck_ids", kw.get("deck_cards", []))), args.port), flush=True)

    ensure_env(args.port)
    env = EnvClient(port=args.port)
    device = torch.device("cpu")

    out = {}
    for item in args.ckpt:
        name, _, path = item.partition("=")
        if not path:
            name, path = os.path.basename(item), item
        if not os.path.exists(path):
            print("MISSING", path, flush=True)
            continue
        m = load_model(path, device)
        st = torch.load(path, map_location="cpu", weights_only=False)
        rec = dict(ckpt=path.replace("\\", "/"), own_iter=st.get("iter"), per_set={})
        for tag, s0 in SEED_SETS.items():
            rows = run(env, m, device, kw, GAMES, 500, seed0=s0)
            wins = sum(1 for r in rows if r["win"])
            losses = [r["loss_hp"] for r in rows]
            rec["per_set"][tag] = dict(
                seed0=s0, games=len(rows), wins=wins, win_rate=round(wins / len(rows), 4),
                loss_mean=round(statistics.mean(losses), 2), loss_max=max(losses),
                steps_mean=round(statistics.mean(r["steps"] for r in rows), 1),
                bits="".join("1" if r["win"] else "0" for r in rows), rows=rows)
            print("%-14s %s %2d/%2d %5.1f%% 掉血 %5.1f 步 %5.1f" % (
                name, tag, wins, len(rows), 100 * rec["per_set"][tag]["win_rate"],
                rec["per_set"][tag]["loss_mean"], rec["per_set"][tag]["steps_mean"]),
                flush=True)
        out[name] = rec
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=1)
    print("WROTE", args.out, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
