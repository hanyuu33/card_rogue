# -*- coding: utf-8 -*-
"""局外策略的行为克隆预热（R1014c）—— 先学会基线怎么走，再让 PPO 在它上面变强。

为什么必须有这一步（R1006/R1013 的实测）：`macro_ppo` 从零开始跑 160 多轮，
`均层` 一直卡在 **1.00**、通关 0、预测胜率 0.0 —— 一层的 Boss 打不过，就**永远**
见不到二层三层，`R_LAYER_STEP` / `R_CLEAR` 这两笔最大的学分根本发不出来。
这不是「学得慢」，是**奖励不可达**：地图上正确的走法（避开高损战斗、先补血再打 Boss、
三层上锁时买信物）在起初的随机策略下几乎从未被采样到。

做法：用 `baseline_run.choose()`（手写规则，很笨但会躲）跑一批整局，
把每个决策点的 `(全局, 选项集, 掩码, 它选了第几个)` 记下来，
对 score 头做掩码交叉熵，得到一个「会走地图」的初始权重，
再交给 `macro_ppo.py --ckpt <这里产出的> ` 继续 PPO。

⚠️ 这是**初始化**，不是最终策略：基线只会「躲 + 推进」，不会算这局的期望收益。
   BC 之后 PPO 允许把它改掉（有 KL/裁剪，不会一步跳走）。

用法：
    python macro_bc.py --games 40 --port 8794 --out runs/macro_bc.pt
    python macro_ppo.py --iters 300 --out runs/macro_h --ckpt runs/macro_bc.pt
"""

import argparse
import json
import os
import random
import time

import numpy as np
import torch
import torch.nn as nn

from baseline_run import choose as baseline_choose, reset_planner
from macro_encode import MAX_OPTS, OPT_DIM, GLOBAL_DIM, encode_global, encode_options
from macro_ppo import MacroPolicy, pad_opts
from run_env_client import RunEnvClient, wait_port

NEG = -1e9


def gather(env, games, diff, seed0, max_decisions=260):
    """跑 `games` 局基线整局，返回扁平样本列表 [(g, opts, mask, label, scene)]。"""
    data = []
    rnd = random.Random(seed0)
    rows = []
    for k in range(games):
        reset_planner()
        o = env.reset(difficulty=diff, seed=seed0 + k * 104729)
        steps = 0
        while not o["done"] and steps < max_decisions:
            opts = o.get("opts") or []
            if not opts:
                break
            idx = baseline_choose(o, rnd)
            if idx >= len(opts) or idx < 0:
                idx = 0
            g = encode_global(o)
            mat, n = encode_options(o)
            if n:
                oo, m = pad_opts(mat, n)
                data.append((g, oo, m, min(idx, n - 1), str(o.get("scene", ""))))
            o = env.step(idx)
            steps += 1
        rows.append((str(o.get("result", "")), int(o["run"]["layer"]),
                     int(o["run"]["deck"])))
    return data, rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--games", type=int, default=40)
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--epochs", type=int, default=12)
    ap.add_argument("--mb", type=int, default=128)
    ap.add_argument("--lr", type=float, default=1e-3)
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--seed", type=int, default=77)
    ap.add_argument("--out", default="runs/macro_bc.pt")
    ap.add_argument("--samples-out", default="", help="把样本存成 npz（可选，便于复训）")
    args = ap.parse_args()

    torch.manual_seed(args.seed)
    np.random.seed(args.seed)
    device = torch.device("cpu")

    wait_port(args.port, timeout=60.0)
    env = RunEnvClient(port=args.port)
    t0 = time.time()
    data, rows = gather(env, args.games, args.diff, 900000)
    env.close()
    print("采集 %d 局 / %d 个决策点（%.1fs）"
          % (len(rows), len(data), time.time() - t0))
    clears = sum(1 for r in rows if r[0].startswith("通关"))
    print("基线：通关 %d/%d，均层 %.2f" % (clears, len(rows),
                                          sum(r[1] for r in rows) / max(1, len(rows))))
    if not data:
        raise SystemExit("没有样本 —— 检查局外环境是否正常")

    G = torch.from_numpy(np.stack([d[0] for d in data])).to(device)
    O = torch.from_numpy(np.stack([d[1] for d in data])).to(device)
    M = torch.from_numpy(np.stack([d[2] for d in data])).to(device)
    A = torch.tensor([d[3] for d in data], dtype=torch.long, device=device)

    if args.samples_out:
        np.savez_compressed(args.samples_out, g=G.numpy(), o=O.numpy(),
                            m=M.numpy(), a=A.numpy())

    model = MacroPolicy().to(device)
    opt = torch.optim.Adam(model.parameters(), lr=args.lr)
    n = len(data)
    idx_all = torch.arange(n)
    for ep in range(1, args.epochs + 1):
        perm = idx_all[torch.randperm(n)]
        tot, acc, cnt = 0.0, 0, 0
        for k in range(0, n, args.mb):
            b = perm[k:k + args.mb]
            logits, _v, _w = model(G[b], O[b], M[b])
            loss = nn.functional.cross_entropy(logits, A[b])
            opt.zero_grad()
            loss.backward()
            nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            opt.step()
            tot += float(loss.item()) * len(b)
            acc += int((logits.argmax(dim=1) == A[b]).sum())
            cnt += len(b)
        print("  epoch %2d  loss %.4f  与基线一致 %.1f%%" % (ep, tot / cnt, 100.0 * acc / cnt))

    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    torch.save({"model": model.state_dict(), "iter": 0, "bc_games": args.games,
                "bc_samples": n}, args.out)
    print("已写 %s（可作为 macro_ppo.py --ckpt 的初始权重）" % args.out)


if __name__ == "__main__":
    main()
