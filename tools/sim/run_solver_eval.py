# -*- coding: utf-8 -*-
"""整局评测：战斗交给外部求解器（R1006）。

这是第①步的验收脚本 —— 它回答两个问题：
  ① 局外环境能不能把「战斗决策权」真的交出去（`battle="ext"` + `bstep`）；
  ② 换个战斗求解器，整局结果会不会跟着变（不变 = 交接是假的）。

用法：
    python run_solver_eval.py --diff 0 --games 4 --solver index
    python run_solver_eval.py --diff 0 --games 4 --solver policy:runs/ppo_c/best.pt
    python run_solver_eval.py --diff 13 --games 4 --solver policy:runs/ppo_c/best.pt --temp 0.5
"""

import argparse
import random
import statistics
import sys

from baseline_run import choose as macro_choose, reset_planner
from run_env_client import RunEnvClient, wait_port
from solver import load_solver


def play_run(env, diff, seed, solver, rnd, cap=400, battle_cap=2000):
    reset_planner()
    o = env.reset(difficulty=diff, seed=seed, battle="ext")
    solver.reset()
    steps = 0
    bsteps = 0
    while not o["done"] and steps < cap:
        if o["scene"] == "battle":
            g = 0
            while not o["done"] and g < battle_cap:
                g += 1
                b = o.get("battle")
                if not b:
                    break
                o = env.bstep(solver.act(b))
                bsteps += 1
                if o["scene"] != "battle":
                    break
            if g >= battle_cap:
                o = dict(o)
                o["result"] = o.get("result") or "战斗中卡死"
                break
            continue
        idx = macro_choose(o, rnd)
        if idx >= len(o["opts"]):
            idx = 0
        o = env.step(idx)
        steps += 1
    return {
        "result": o["result"], "layer": o["run"]["layer"], "hp": o["run"]["hp"],
        "max_hp": o["run"]["max_hp"], "keys": o["run"]["keys"],
        "deck": o["run"]["deck"], "gold": o["run"]["gold"],
        "n_battles": o["run"]["n_battles"], "n_won": o["run"]["n_won"],
        "steps": steps, "bsteps": bsteps,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--games", type=int, default=4)
    ap.add_argument("--solver", default="index")
    ap.add_argument("--device", default="cpu")
    ap.add_argument("--temp", type=float, default=1.0, help="采样温度（<1 更贪心）")
    ap.add_argument("--sample", action="store_true", help="按概率采样而不是贪心")
    ap.add_argument("--seed0", type=int, default=810000)
    args = ap.parse_args()

    if args.solver.startswith("policy:"):
        from solver import PolicySolver
        solver = PolicySolver(ckpt=args.solver.split(":", 1)[1], device=args.device,
                              greedy=not args.sample, temperature=args.temp)
    else:
        solver = load_solver(args.solver)
    wait_port(8792)
    env = RunEnvClient()
    rows = []
    for k in range(args.games):
        rnd = random.Random(9000 + k)
        r = play_run(env, args.diff, args.seed0 + k * 104729, solver, rnd)
        rows.append(r)
        print("  局%-2d %-22s 层%d HP%3d/%-3d 信物%d 卡组%2d 金%3d 战%d胜%d "
              "决策%3d 战斗步%4d"
              % (k, r["result"][:22], r["layer"], r["hp"], r["max_hp"], r["keys"],
                 r["deck"], r["gold"], r["n_battles"], r["n_won"], r["steps"],
                 r["bsteps"]))
    nb = sum(r["n_battles"] for r in rows)
    nw = sum(r["n_won"] for r in rows)
    clears = sum(1 for r in rows if r["result"].startswith("通关"))
    near = sum(1 for r in rows if r["result"].startswith("胜利？"))
    print("难度 %d：通关 %d/%d，胜利？ %d，均层 %.2f，战斗胜率 %.1f%%（%d/%d），"
          "均决策 %.1f 步" % (
              args.diff, clears, len(rows), near,
              statistics.mean(r["layer"] for r in rows),
              100.0 * nw / max(1, nb), nw, nb,
              statistics.mean(r["steps"] for r in rows)))
    if getattr(solver, "invalid", 0):
        print("⚠️ 掩码外动作 %d 次（退回第一个合法动作）—— 模型与编码版本可能不匹配"
              % solver.invalid)
    env.close()
    print("DONE")


if __name__ == "__main__":
    sys.exit(main())
