# -*- coding: utf-8 -*-
"""零训练真刀曲线 —— 1915 档。

把 `_trace_1700` 那条同配方 200 iter 的 20 个快照（010..200）全部用真刀 40 局量一遍，
回答「选点（best-by-loss）到底有没有用」这个此前只有 7 个点、无法判的问题。

口径：
  · 零训练，只跑 eval；端口 8905（避开队列30 的 8897/8899）
  · greedy 动作、max_steps 500、hp 用 `_iv_d7_lean.json` 首条（281 血 / 启示者）
  · 两套 seed 序列：
      V = 173003（codex 17:35 授权的那套验收集，用于连续性核对：
                  已知起点 31/40、best50 31/40、last200 3/40，对不上就是探针路径有问题）
      F = 191003（本轮新开，之前未出现在任何判据里，作为不含选择偏倚的曲线）
  · 全部 results 逐局落盘，配对信息保留（同一 seed 序列逐位对应）

输出：runs/_snapcurve_1915.json
"""
import json
import os
import statistics
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SIM)

from _real_hp_probe import ensure_env, load_model, run, listening  # noqa: E402
from env_client import EnvClient  # noqa: E402

SRC = os.path.join(SIM, "runs", "_trace_1700")
OUT = os.path.join(SIM, "runs", "_snapcurve_1915.json")
PORT = 8905
GAMES = 40
HP_RATIO = 0.15  # 与 17:35 复验同口径（281*0.15 → 42 血），否则对不上 31/40 与 3/40
SEED_SETS = {"V": 173003, "F": 191003}
ITERS = list(range(10, 201, 10))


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
    print("题面 %s hp=%d/%d 牌 %d 张 端口 %d" % (
        kw["level"], kw["hp"], kw["max_hp"],
        len(kw.get("deck_ids", kw.get("deck_cards", []))), PORT), flush=True)

    ensure_env(PORT)
    env = EnvClient(port=PORT)
    device = torch.device("cpu")

    out = {}
    for it in ITERS:
        p = os.path.join(SRC, "snap_%03d_启示者.pt" % it)
        if not os.path.exists(p):
            print("MISSING", p, flush=True)
            continue
        m = load_model(p, device)
        rec = dict(ckpt=os.path.relpath(p, SIM), per_set={})
        for tag, s0 in SEED_SETS.items():
            rows = run(env, m, device, kw, GAMES, 500, seed0=s0)
            wins = sum(1 for r in rows if r["win"])
            losses = [r["loss_hp"] for r in rows]
            rec["per_set"][tag] = dict(
                seed0=s0, games=len(rows), wins=wins,
                win_rate=round(wins / max(1, len(rows)), 4),
                loss_mean=round(statistics.mean(losses), 2),
                loss_max=max(losses),
                loss_p90=round(sorted(losses)[int(0.9 * (len(losses) - 1))], 1),
                steps_mean=round(statistics.mean(r["steps"] for r in rows), 1),
                bits="".join("1" if r["win"] else "0" for r in rows),
                rows=rows,
            )
            print("%3d %s %2d/%2d %5.1f%% 掉血 %5.1f 步 %5.1f" % (
                it, tag, wins, len(rows), 100 * rec["per_set"][tag]["win_rate"],
                rec["per_set"][tag]["loss_mean"], rec["per_set"][tag]["steps_mean"]),
                flush=True)
        out[str(it)] = rec
        with open(OUT, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=1)
    print("WROTE", OUT, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
