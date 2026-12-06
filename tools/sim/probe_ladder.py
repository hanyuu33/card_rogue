"""阶梯探针：把「局外走到哪、卡在哪」拆成可验证的分母。

为什么要这个脚本（R1025）
-------------------------
`macro_s4` 的 `stage_ok` 长期停在 3~4/16，很容易被读成「局外策略不行」。
但「过一层」= 打到本层 Boss **并赢下它**，于是有恒等式：

    stage_ok ≈ 16 × P(活着走到 Boss) × P(赢下 Boss)

战斗侧的独立实测（同卡组池、真实进场血量）给的 P(赢 Boss) ≈ 20%，
那么 16 × 0.9 × 0.2 ≈ 2.9 —— 恰好是观测值。**也就是说局外可能已经到结构上限**，
不是它自己不会走。这个脚本把三个因子分开打印，一眼能看出该修哪一侧：

  ① 走到 Boss 的比例        —— 局外路线 + 血量经营
  ② 赢下 Boss 的比例        —— 战斗策略（含进场血量）
  ③ 普通 / 精英房间的场次与胜率

口径：`by_type` 由 run_env 的 `_settle_battle` 逐场记账（键 = 房间 type），
直接读终局观测，不重算、不估算。

用法：
    python probe_ladder.py --ckpt runs/macro_s4/best.pt --port 8794 --games 24
"""
import argparse
import collections
import random

import torch

from macro_ppo import (MacroPolicy, RunEnvClient, encode_global, encode_options,
                       pad_opts, warm_start)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", required=True)
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--games", type=int, default=24)
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--max-decisions", type=int, default=260)
    ap.add_argument("--seed0", type=int, default=55000)
    ap.add_argument("--sample", action="store_true", help="按概率采样（默认贪心）")
    ap.add_argument("--battle", default="auto", choices=["auto", "ext"],
                    help="auto = 环境内置策略；ext = 外部求解器（战斗 PPO）")
    ap.add_argument("--solver", default="", help="battle=ext 时用，如 policy:runs/ppo_v10/best.pt")
    args = ap.parse_args()

    st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
    model = MacroPolicy()
    warm_start(model, st["model"])
    model.eval()

    solver = None
    if args.battle == "ext":
        from solver import load_solver
        solver = load_solver(args.solver)
        solver.reset()

    env = RunEnvClient(port=args.port)
    rnd = random.Random(args.seed0)

    n_layers = collections.Counter()
    per_type = collections.defaultdict(lambda: [0, 0, 0])   # n, won, loss
    reached_boss = 0
    won_boss = 0
    hp_at_boss = []
    ends = collections.Counter()

    for _ in range(args.games):
        o = env.reset(difficulty=args.diff, seed=rnd.randint(1, 10 ** 9),
                      battle=args.battle)
        step = 0
        bguard = 0
        while not o["done"] and step < args.max_decisions:
            if o["scene"] == "battle":
                if solver is None:
                    break
                b = o.get("battle")
                if not b:
                    break
                bguard += 1
                if bguard > 400:
                    break
                o = env.bstep(solver.act(b))
                continue
            bguard = 0
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            with torch.no_grad():
                logits, _, _ = model(torch.from_numpy(g).unsqueeze(0),
                                     torch.from_numpy(opts).unsqueeze(0),
                                     torch.from_numpy(mask).unsqueeze(0))
            a = int(torch.distributions.Categorical(logits=logits[0]).sample()
                    if args.sample else torch.argmax(logits[0]))
            if a >= n:
                a = n - 1
            o = env.step(a)
            step += 1

        run = o.get("run") or {}
        n_layers[int(run.get("layer", 0))] += 1
        ends[str(o.get("result", ""))[:6]] += 1
        bt = run.get("by_type") or {}
        boss = bt.get("boss") or {}
        if int(boss.get("n", 0)) > 0:
            reached_boss += 1
            won_boss += 1 if int(boss.get("won", 0)) > 0 else 0
        for k, v in bt.items():
            e = per_type[k]
            e[0] += int(v.get("n", 0))
            e[1] += int(v.get("won", 0))
            e[2] += int(v.get("loss", 0))

    g = args.games
    print("局数 %d │ 结局 %s" % (g, dict(ends)))
    print("停留层分布 %s" % dict(sorted(n_layers.items())))
    print("① 走到本层 Boss 的局：%d/%d = %.0f%%" % (reached_boss, g, 100.0 * reached_boss / g))
    if reached_boss:
        print("② 赢下 Boss 的局：    %d/%d = %.0f%%"
              % (won_boss, reached_boss, 100.0 * won_boss / reached_boss))
        print("   预期 stage_ok ≈ %d × %.2f × %.2f = %.1f"
              % (g, reached_boss / g, won_boss / reached_boss,
                 g * reached_boss / g * won_boss / reached_boss))
    print("③ 按房型：")
    for k in ("battle", "elite", "boss", "event", "chest"):
        if k not in per_type:
            continue
        n, won, loss = per_type[k]
        if n == 0:
            continue
        print("   %-7s %3d 场  胜 %3d (%3.0f%%)  累计掉血/上限 %5.1f%%"
              % (k, n, won, 100.0 * won / n, 100.0 * loss / max(1, n * 70)))
    env.close()


if __name__ == "__main__":
    main()
