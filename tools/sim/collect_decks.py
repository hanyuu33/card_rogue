# -*- coding: utf-8 -*-
"""采集「整局里真实长出来的卡组」（R1010）。

R1006 分档评估下了一个结论：用**初始卡组**练到顶就是
`普通·易 75% / 普通·难 60% / 精英·易 35% / 精英·难 10% / Boss 10%`（加权 40%），
再训多少轮都不会更高 —— 墙不在训练，在卡组。

所以先把「真游戏里打到那一档时，玩家手上到底是什么卡组」采下来：

    跑整局（battle="ext"，战斗交给求解器逐动作打）
      → 每次进战斗那一刻存 (类别, 关卡名, 层, 血量, 卡组)
      → runs/decks.json
      → train_ppo.py --decks runs/decks.json

战斗求解器可以给未训练的 `index`，也可以给已训的 `policy:runs/ppo_id/best.pt`。
用越强的求解器采，采到的卡组越接近「会玩的人会走到那一步时的卡组」；但即便只用
index，卡组也是真的（选卡奖励与商店由整局环境按真实规则发）。

用法：
    python collect_decks.py --diff 0 --games 10 --out runs/decks.json
    python collect_decks.py --diff 13 --games 10 --solver policy:runs/ppo_id/best.pt \
                            --out runs/decks13.json --port 8794
"""

import argparse
import json
import os
import random
import statistics
import sys

from baseline_run import choose as macro_choose, reset_planner
from run_env_client import RunEnvClient, wait_port
from solver import load_solver


def play(env, diff, seed, solver, rnd, cap=400, battle_cap=3000, hp0=0):
    """跑一局，返回 (结果行, 战斗快照列表)。"""
    reset_planner()
    solver.reset()
    o = env.reset(difficulty=diff, seed=seed, battle="ext", hp0=hp0)
    snaps = []
    steps, bsteps = 0, 0
    cur_snap = None
    while not o["done"] and steps < cap:
        if o["scene"] == "battle":
            b = o.get("battle")
            if not b:
                o = env.obs()
                continue
            if cur_snap is None:
                run = o["run"]
                info = o.get("battle_info") or {}
                lvl_name = str(info.get("level", ""))
                cur_snap = {
                    "tier": _tier_name(int(info.get("tier", -1))),
                    "tier_i": int(info.get("tier", -1)),
                    "level": lvl_name,
                    "node": str(info.get("node", "")),
                    "layer": int(run.get("layer", 0)),
                    "hp": int(run.get("hp", 0)),
                    "max_hp": int(run.get("max_hp", 0)),
                    "keys": int(run.get("keys", 0)),
                    "relics": [int(x) for x in (run.get("relics") or [])],
                    "difficulty": int(run.get("difficulty", 0)),
                    "deck": [int(x) for x in (run.get("deck_ids") or [])],
                    # 卡组**实例**（含商店附魔 / 本局成长）。给 id 是不够的：
                    # 重建出来的卡组比真游戏弱一大截（R1015 实测 97% → 62~75%）。
                    "deck_cards": env.deck(),
                    "won": None,
                    # n_won 是环境侧的累计胜场（_battles_won），比 last_battle 可靠：
                    # last_battle 只在结算那一帧写，客户端轮询常已错过，
                    # 上一版用它判胜 → 全部快照 won=False（池里 101 份全 0% 胜）。
                    "n_won0": int(run.get("n_won", 0)),
                    "bsteps": 0,
                }
            g = 0
            while not o["done"] and g < battle_cap:
                g += 1
                b = o.get("battle")
                if not b:
                    break
                o = env.bstep(solver.act(b))
                bsteps += 1
                if cur_snap is not None:
                    cur_snap["bsteps"] = cur_snap.get("bsteps", 0) + 1
                if o["scene"] != "battle":
                    break
            if g >= battle_cap:
                o = dict(o)
                o["result"] = o.get("result") or "战斗中卡死"
                break
            if cur_snap is not None:
                # 判胜优先用累计胜场差（稳），last_battle 只作兜底
                run2 = o["run"]
                won = int(run2.get("n_won", 0)) > int(cur_snap.get("n_won0", 0))
                if not won:
                    lb = str(run2.get("last_battle") or "")
                    won = lb.startswith("胜")
                cur_snap["won"] = won
                cur_snap["hp_after"] = int(o["run"].get("hp", 0))
                snaps.append(cur_snap)
                cur_snap = None
            continue
        idx = macro_choose(o, rnd)
        if idx >= len(o["opts"]):
            idx = 0
        o = env.step(idx)
        steps += 1
    return {
        "result": o["result"], "layer": o["run"]["layer"], "hp": o["run"]["hp"],
        "keys": o["run"]["keys"], "deck": o["run"]["deck"], "steps": steps,
        "bsteps": bsteps,
    }, snaps


## 与 `run_env.gd` / `env_server.gd` 的 TIER_NAMES 逐字一致（两个环境的类别口径必须同一份）
TIER_NAMES = ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]


def _tier_name(tier_i):
    return TIER_NAMES[tier_i] if 0 <= tier_i < len(TIER_NAMES) else "tier%d" % tier_i


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--games", type=int, default=8)
    ap.add_argument("--solver", default="index",
                    help="战斗求解器：index / policy:runs/xxx/best.pt")
    ap.add_argument("--sample", action="store_true", help="战斗按概率采样")
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--device", default="cpu")
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--seed0", type=int, default=910000)
    ap.add_argument("--hp0", type=int, default=0,
                    help="采集用起点血量（0 = 按难度默认）。给个大值是为了让还没练起来的"
                         "策略活到精英/Boss，把那里的卡组采下来 —— 卡组成长仍走真实规则")
    ap.add_argument("--out", default="runs/decks.json")
    ap.add_argument("--append", action="store_true", help="与已有文件合并（不同难度分次采）")
    args = ap.parse_args()

    if args.solver.startswith("policy:"):
        from solver import PolicySolver
        solver = PolicySolver(ckpt=args.solver.split(":", 1)[1], device=args.device,
                              greedy=not args.sample, temperature=args.temp)
    else:
        solver = load_solver(args.solver)

    wait_port(args.port, timeout=60.0)
    env = RunEnvClient(port=args.port)
    all_snaps, rows = [], []
    for k in range(args.games):
        rnd = random.Random(6000 + k)
        r, snaps = play(env, args.diff, args.seed0 + k * 104729, solver, rnd, hp0=args.hp0)
        rows.append(r)
        all_snaps.extend(snaps)
        print("  局%-2d %-22s 层%d HP%3d 信物%d 卡组%2d 战斗%2d 快照%2d"
              % (k, r["result"][:22], r["layer"], r["hp"], r["keys"],
                 r["deck"], r["bsteps"] // 40, len(snaps)))
    env.close()

    # ── 按类别汇总 ──
    by = {}
    for s in all_snaps:
        by.setdefault(s["tier"], []).append(s)
    print("\n采集到 %d 份战斗快照：%s"
          % (len(all_snaps), "、".join("%s %d" % (t, len(by[t])) for t in sorted(by))))
    for t in sorted(by):
        ds = [len(s["deck"]) for s in by[t]]
        hps = [s["hp"] for s in by[t]]
        rl = [len(s.get("relics") or []) for s in by[t]]
        won = [1 if s["won"] else 0 for s in by[t]]
        print("  %-8s 卡组均 %4.1f 张（%d~%d）│ 进场 HP %5.1f │ 遗物 %3.1f 件 │ 该场胜率 %3.0f%%"
              % (t, statistics.mean(ds), min(ds), max(ds), statistics.mean(hps),
                 statistics.mean(rl), 100.0 * sum(won) / max(1, len(won))))
    if not all_snaps:
        print("⚠️ 一份快照都没有 —— 检查 battle=\"ext\" 是否真的停在战斗上")
        return 1

    runs = list(all_snaps)
    if args.append and os.path.exists(args.out):
        with open(args.out, "r", encoding="utf-8") as f:
            old = json.load(f)
        runs = (old.get("runs") or []) + runs
    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump({"meta": {"diff": args.diff, "games": args.games,
                            "solver": args.solver},
                   "runs": runs}, f, ensure_ascii=False, indent=1)
    print("\n已写 %s（%d 份）" % (args.out, len(runs)))
    print("DONE")
    return 0


if __name__ == "__main__":
    sys.exit(main())
