# -*- coding: utf-8 -*-
"""iter 0 同口径对照（codex 19:40 裁决 Q1① 立即动作）。

`_trace_1700` 的 snap_010 之前还有起点权重 `runs/_ckpt_w070c50/best`（该文件自身 iter=35），
本脚本按与 `_snapcurve_1915.py` **完全同口径**（42/524、启示者、greedy、max_steps 500、
V=173003 / F=191003 各 40 局）量这一点，用来做预先固定的 0→20 / 0→50 / 0→190 配对。

零训练、端口 8905、输出 runs/_snapcurve_iter0.json。
"""
import json
import os
import statistics
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SIM)

from _real_hp_probe import ensure_env, load_model, run  # noqa: E402
from env_client import EnvClient  # noqa: E402

OUT = os.path.join(SIM, "runs", "_snapcurve_iter0.json")
PORT = 8905
GAMES = 40
HP_RATIO = 0.15
SEED_SETS = {"V": 173003, "F": 191003}
CKPT = os.path.join(SIM, "runs", "_ckpt_w070c50", "best_00_启示者.pt")


def main():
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
    print("题面 %s hp=%d/%d 牌 %d 张" % (kw["level"], kw["hp"], kw["max_hp"],
                                    len(kw.get("deck_ids", kw.get("deck_cards", [])))), flush=True)
    ensure_env(PORT)
    env = EnvClient(port=PORT)
    device = torch.device("cpu")
    m = load_model(CKPT, device)
    st = torch.load(CKPT, map_location="cpu", weights_only=False)
    out = dict(ckpt=os.path.relpath(CKPT, SIM), own_iter=st.get("iter"), per_set={})
    for tag, s0 in SEED_SETS.items():
        rows = run(env, m, device, kw, GAMES, 500, seed0=s0)
        wins = sum(1 for r in rows if r["win"])
        losses = [r["loss_hp"] for r in rows]
        out["per_set"][tag] = dict(
            seed0=s0, games=len(rows), wins=wins, win_rate=round(wins / len(rows), 4),
            loss_mean=round(statistics.mean(losses), 2), loss_max=max(losses),
            steps_mean=round(statistics.mean(r["steps"] for r in rows), 1),
            bits="".join("1" if r["win"] else "0" for r in rows), rows=rows)
        print("iter0(own %s) %s %2d/%2d %5.1f%% 掉血 %5.1f 步 %5.1f" % (
            st.get("iter"), tag, wins, len(rows), 100 * out["per_set"][tag]["win_rate"],
            out["per_set"][tag]["loss_mean"], out["per_set"][tag]["steps_mean"]), flush=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    print("WROTE", OUT, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
