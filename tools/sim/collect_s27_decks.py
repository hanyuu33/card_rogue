# -*- coding: utf-8 -*-
"""用 s27 局外策略（MacroPolicy + 30% 随机探索）采「真实长出来的卡组」。

和 collect_decks.py 的区别只在**局外选卡**：
- collect_decks.py 走 baseline_run.choose（baseline 选卡）
- 本脚本走 s27/last.pt 的 MacroPolicy，采样选卡 + 30% 概率纯随机（=训练口径）

店长 12-08 口径：s27 开着 30% 随机探索跑，撞出的卡组更有多样性，
拿来做「同怪多卡组」交叉验证，才能把「怪难」和「卡组偏」分开。

战斗仍交给 v18/best 求解器（和现有大池同一战斗起点，便于对照）。
快照字段与 collect_decks.py 逐字一致，直接可喂 combo_train.py / _mk_multicomb_pool.py。

用法：
    python collect_s27_decks.py --check                       # 只自检权重/维度，不碰端口
    python collect_s27_decks.py --diff 0 --games 40 --hp0 500 \
        --macro runs/macro_s27/last.pt --solver policy:runs/ppo_v18/best.pt \
        --port 8811 --out runs/_s27_decks_d0.json
"""
import argparse
import json
import os
import random
import statistics
import sys

import numpy as np
import torch

from run_env_client import RunEnvClient, wait_port
from solver import PolicySolver, load_solver
from macro_ppo import MacroPolicy, pick_action, encode_global, encode_options, pad_opts

SIM = os.path.dirname(os.path.abspath(__file__))
TIER_NAMES = ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]


def _tier_name(i):
    return TIER_NAMES[i] if 0 <= i < len(TIER_NAMES) else "tier%d" % i


def load_macro(ckpt, device="cpu"):
    m = MacroPolicy()
    s = torch.load(ckpt, map_location=device, weights_only=False)
    sd = s["model"] if isinstance(s, dict) and "model" in s else s
    # 维度可能比当前代码窄（旧 ckpt），只加载同形张量，其余置 0（增量升级）
    cur = m.state_dict()
    keep = {}
    for k, v in sd.items():
        if k in cur and tuple(v.shape) == tuple(cur[k].shape):
            keep[k] = v
    m.load_state_dict(keep, strict=False)
    m.to(device).eval()
    return m, len(keep), len(cur)


def macro_choose(m, model, o, rnd, device, rand_prob, temp):
    """s27 口径选卡：rand_prob 概率纯随机，否则 MacroPolicy 采样。"""
    n = len(o.get("opts") or [])
    if n == 0:
        return 0
    if rnd.random() < rand_prob:
        return rnd.randrange(n)
    g = encode_global(o)
    mat, k = encode_options(o)
    if k == 0:
        return 0
    opts, mask = pad_opts(mat, k)
    try:
        a, _, _, _ = pick_action(model, g, opts, mask, device,
                                 greedy=False, temp=temp)
    except Exception:
        return 0
    return a % n


def play(env, diff, seed, solver, macro, device, rnd, rand_prob, temp,
         cap=400, battle_cap=3000, hp0=0):
    solver.reset()
    o = env.reset(difficulty=diff, seed=seed, battle="ext", hp0=hp0)
    snaps, steps, bsteps = [], 0, 0
    cur = None
    while not o["done"] and steps < cap:
        if o["scene"] == "battle":
            b = o.get("battle")
            if not b:
                o = env.obs()
                continue
            if cur is None:
                run = o["run"]
                info = o.get("battle_info") or {}
                cur = {
                    "tier": _tier_name(int(info.get("tier", -1))),
                    "tier_i": int(info.get("tier", -1)),
                    "level": str(info.get("level", "")),
                    "node": str(info.get("node", "")),
                    "layer": int(run.get("layer", 0)),
                    "hp": int(run.get("hp", 0)),
                    "max_hp": int(run.get("max_hp", 0)),
                    "keys": int(run.get("keys", 0)),
                    "relics": [int(x) for x in (run.get("relics") or [])],
                    "difficulty": int(run.get("difficulty", 0)),
                    "deck": [int(x) for x in (run.get("deck_ids") or [])],
                    "deck_cards": env.deck(),
                    "won": None,
                    "n_won0": int(run.get("n_won", 0)),
                    "bsteps": 0,
                    "_src": "s27",
                }
            g = 0
            while not o["done"] and g < battle_cap:
                g += 1
                b = o.get("battle")
                if not b:
                    break
                o = env.bstep(solver.act(b))
                bsteps += 1
                if cur is not None:
                    cur["bsteps"] = cur.get("bsteps", 0) + 1
                if o["scene"] != "battle":
                    break
            if g >= battle_cap:
                o = dict(o)
                o["result"] = o.get("result") or "战斗中卡死"
                break
            if cur is not None:
                run2 = o["run"]
                won = int(run2.get("n_won", 0)) > int(cur.get("n_won0", 0))
                if not won:
                    won = str(run2.get("last_battle") or "").startswith("胜")
                cur["won"] = won
                cur["hp_after"] = int(run2.get("hp", 0))
                snaps.append(cur)
                cur = None
            continue
        idx = macro_choose(macro, macro, o, rnd, device, rand_prob, temp)
        if idx >= len(o.get("opts") or []):
            idx = 0
        o = env.step(idx)
        steps += 1
    return {"result": o["result"], "layer": o["run"]["layer"],
            "hp": o["run"]["hp"], "deck": o["run"]["deck"],
            "steps": steps, "bsteps": bsteps}, snaps


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="只自检权重与维度，不碰端口")
    ap.add_argument("--macro", default="runs/macro_s27/last.pt")
    ap.add_argument("--solver", default="policy:runs/ppo_v18/best.pt")
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--games", type=int, default=40)
    ap.add_argument("--rand-prob", type=float, default=0.30)
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--hp0", type=int, default=0)
    ap.add_argument("--port", type=int, default=8811)
    ap.add_argument("--seed0", type=int, default=930000)
    ap.add_argument("--out", default="runs/_s27_decks.json")
    args = ap.parse_args()

    m, nk, nc = load_macro(os.path.join(SIM, args.macro))
    print("s27 macro 加载: %d/%d 张量同形，状态 %d 维 / 选项 %d 维"
          % (nk, nc, m.g[0].out_features, m.o[0].out_features), flush=True)
    if args.check:
        o = {"scene": "map", "opts": [{"text": "a"}, {"text": "b"}],
             "run": {"layer": 1, "hp": 50, "max_hp": 70, "phi_prog": 0.2,
                     "gold": 50, "relics": [], "n_battles": 0, "cards": [],
                     "deck_ids": [], "discard_ids": [], "void_ids": []},
             "map_left": {}, "tools": [], "class": "druid"}
        rnd = random.Random(1)
        a = macro_choose(m, m, o, rnd, "cpu", args.rand_prob, args.temp)
        print("mock 选卡 OK idx=%d (n=%d)" % (a, len(o["opts"])), flush=True)
        print("CHECK OK")
        return 0

    if args.solver.startswith("policy:"):
        solver = PolicySolver(ckpt=args.solver.split(":", 1)[1], device="cpu",
                              greedy=True, temperature=1.0)
    else:
        solver = load_solver(args.solver)

    wait_port(args.port, timeout=60.0)
    env = RunEnvClient(port=args.port)
    snaps = []
    for k in range(args.games):
        rnd = random.Random(7000 + k)
        r, ss = play(env, args.diff, args.seed0 + k * 104729, solver, m,
                     "cpu", rnd, args.rand_prob, args.temp, hp0=args.hp0)
        snaps.extend(ss)
        print("  局%-2d %-20s 层%d 卡组%2d 快照%2d"
              % (k, r["result"][:20], r["layer"], r["deck"], len(ss)), flush=True)
        # 每局增量落盘（店长 12-08 口径：拿到一张就判一张，别等整批跑完）。
        # 写入临时文件再原子替换，避免评估脚本读到半截 JSON。
        try:
            _tmp = args.out + ".tmp"
            json.dump({"meta": {"src": "s29 macro(ctx)", "macro": args.macro,
                                "rand_prob": args.rand_prob, "diff": args.diff,
                                "games": args.games, "solver": args.solver,
                                "partial": True, "done_games": k + 1},
                       "runs": snaps},
                      open(_tmp, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
            os.replace(_tmp, args.out)
        except Exception as ex:
            print("  增量落盘失败（忽略）: %s" % ex, flush=True)
    env.close()

    by = {}
    for s in snaps:
        by.setdefault(s["tier"], []).append(s)
    print("\n采集 %d 份: %s" % (len(snaps), "、".join(
        "%s %d" % (t, len(by[t])) for t in sorted(by))), flush=True)
    if not snaps:
        return 1
    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    json.dump({"meta": {"src": "s27 macro", "macro": args.macro,
                        "rand_prob": args.rand_prob, "diff": args.diff,
                        "games": args.games, "solver": args.solver},
               "runs": snaps}, open(args.out, "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    print("已写 %s  DONE" % args.out, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
