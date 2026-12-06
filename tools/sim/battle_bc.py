"""战斗策略的行为克隆预热（用内置贪心当老师，给 PPO 一个好起点）。

为什么要这一步（R1017 实测）：

· 单场战斗 PPO 从随机初始化起，头 40 轮的 `greedy` 评估**一直卡在 5/14=35.7%**，
  而同一批卡组换手写贪心（`--policy greedy`）加权是 50% —— 也就是说
  「训练出来的策略」追不上「顺着合法动作表挑」这种土办法。
· 原因不在网络容量，而在样本：一轮更新才 ~110 局、50 步/局，
  而动作头是 1119 路扁平 softmax。从零学「打哪张牌打谁」需要大量样本。
· 局外那条线已经验证过同一条路（macro_bc：与基线一致率 58% → 91.3%），
  战斗这里照抄：先克隆贪心，再让 PPO 在这个起点上改。

产出权重直接写成 `<out>/last.pt`（iter=0、不带优化器状态），
之后 `train_ppo.py --resume --out <同一个目录>` 就能接着练。
"""
import argparse
import json
import os
import random

import numpy as np
import torch
import torch.nn as nn

from deck_pool import DeckPool
from encode import ActionMap, encode_state
from env_client import EnvClient
from solver import GreedySolver
from train_ppo import Policy


def collect(env, solver, pool, levels, tier_of, n_games, rnd, max_steps=200,
            only_wins=False):
    """跑 n_games 局贪心，返回 (states, masks, idxs, rets) 与统计。

    `rets` 是**回报折扣和**（不再引导），只用来给价值头一个可用的初值：
    价值头起手若全是 0，PPO 的头几十轮会把优势算成「当前回报」，
    策略被这批噪声推着走 —— 这也是它早期不涨的另一半原因。
    """
    S, M, I, R = [], [], [], []
    games = wins = 0
    hp_loss = 0.0
    for k in range(n_games):
        level = levels[k % len(levels)]
        kw = {}
        if pool is not None:
            e = pool.sample(tier_of.get(level, ""), rnd, near=False)
            if e and (e.get("deck_cards") or e.get("deck")):
                if e.get("deck_cards"):
                    kw["deck_cards"] = e["deck_cards"]
                else:
                    kw["deck_ids"] = [int(x) for x in e["deck"]]
                if int(e.get("hp") or 0) > 0:
                    kw["hp"] = int(e["hp"])
                if int(e.get("max_hp") or 0) > 0:
                    kw["max_hp"] = int(e["max_hp"])
                if e.get("relics"):
                    kw["relics"] = [int(x) for x in e["relics"]]
                if e.get("difficulty") is not None:
                    kw["difficulty"] = int(e["difficulty"])
        obs = env.reset(level=level, seed=rnd.randint(1, 10 ** 9), **kw)
        hp0 = obs["hp"]
        ss, mm, ii, rr = [], [], [], []
        g = 0
        while not obs["done"] and g < max_steps:
            g += 1
            am = ActionMap(obs)
            a = solver.act(obs)
            idx = am.index_of(a) if a is not None else -1
            if idx < 0:                      # 贪心给了不在表里的动作：跳过这一帧
                nxt = env.step(["end", 0, 0])
                obs = nxt
                continue
            ss.append(encode_state(obs))
            mm.append(am.mask.copy())
            ii.append(idx)
            nxt = env.step(a)
            rr.append(float(nxt.get("reward", 0.0)))
            obs = nxt
        games += 1
        won = obs.get("result") == "胜利"
        wins += 1 if won else 0
        hp_loss += (hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0
        if not ss:
            continue
        # R1021：只学赢局（自模仿 / 专家迭代）。输局的轨迹是「怎么输的」，
        # 拿它当示范等于教策略复现失败路线 —— 这一点在老师只有 44% 时尤其致命。
        if only_wins and not won:
            continue
        # 折扣回报（从后往前）
        ret = 0.0
        rets = [0.0] * len(rr)
        for t in range(len(rr) - 1, -1, -1):
            ret = rr[t] + 0.99 * ret
            rets[t] = ret
        S.extend(ss); M.extend(mm); I.extend(ii); R.extend(rets)
    stat = {"games": games, "wins": wins,
            "hp_loss": hp_loss / max(1, games), "samples": len(S)}
    return (np.asarray(S, dtype=np.float32), np.asarray(M, dtype=np.bool_),
            np.asarray(I, dtype=np.int64), np.asarray(R, dtype=np.float32), stat)


def train_bc(model, S, M, I, R, device, epochs, lr, mb, ent_w=0.0):
    opt = torch.optim.Adam(model.parameters(), lr=lr, eps=1e-5)
    St = torch.from_numpy(S).to(device)
    Mt = torch.from_numpy(M).to(device)
    It = torch.from_numpy(I).to(device)
    Rt = torch.from_numpy(R).to(device)
    n = St.shape[0]
    last = {"ce": 0.0, "v": 0.0}
    for ep in range(epochs):
        perm = torch.randperm(n, device=device)
        ce_sum = v_sum = 0.0
        for a in range(0, n, mb):
            idx = perm[a:a + mb]
            logits, v = model(St[idx])
            m = Mt[idx]
            logp = logits.masked_fill(~m, -1e9).log_softmax(-1)
            ce = -(logp.gather(1, It[idx].unsqueeze(1)).squeeze(1)
                   * m.sum(1).gt(0)).mean()
            vloss = ((v - Rt[idx]) ** 2).mean()
            loss = ce + 0.5 * vloss
            if ent_w > 0:
                p = logp.exp()
                ent = -(p * logp.masked_fill(~m, 0.0)).sum(1).mean()
                loss = loss - ent_w * ent
            opt.zero_grad()
            loss.backward()
            nn.utils.clip_grad_norm_(model.parameters(), 0.5)
            opt.step()
            ce_sum += float(ce) * len(idx)
            v_sum += float(vloss) * len(idx)
        last = {"ce": ce_sum / n, "v": v_sum / n}
        print("  BC 轮 %2d/%d  CE %.4f  价值 MSE %.4f" % (ep + 1, epochs, last["ce"], last["v"]))
    return last


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--games", type=int, default=120, help="收集多少局贪心示范")
    ap.add_argument("--decks", default="", help="卡组池（不给我就用初始卡组）")
    ap.add_argument("--port", type=int, default=8791)
    ap.add_argument("--tiers", default="普通·易,普通·难,精英·易,精英·难,Boss")
    ap.add_argument("--out", default="runs/ppo_v5", help="权重写到 <out>/last.pt")
    ap.add_argument("--epochs", type=int, default=12)
    ap.add_argument("--lr", type=float, default=1e-3)
    ap.add_argument("--mb", type=int, default=256)
    ap.add_argument("--ent", type=float, default=0.0, help=">0 时加熵奖励，别把分布压成一点")
    ap.add_argument("--device", default="cpu")
    # R1021：与 train_ppo 同口径的架构开关（预热产出的 ckpt 必须能和后续续训对上）
    ap.add_argument("--arch", default="v1", choices=["v1", "v2"])
    ap.add_argument("--hidden", type=int, default=256)
    # R1021：示范来源。greedy = 规则老师（老口径）；policy:<ckpt> = 自模仿 / 专家迭代
    ap.add_argument("--solver", default="greedy",
                    help="greedy | index | policy:<ckpt>")
    ap.add_argument("--only-wins", action="store_true",
                    help="只把赢下来的局当示范（自模仿必开）")
    ap.add_argument("--sample", action="store_true", help="策略示范时按概率采样（默认贪心）")
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--dump", default="", help="把示范数据存成 .npz，便于复跑")
    args = ap.parse_args()

    device = torch.device(args.device)
    torch.manual_seed(args.seed)
    rnd = random.Random(args.seed)
    env = EnvClient(port=args.port)
    all_levels = env.levels()
    tier_of = {str(l["name"]): str(l.get("tier_name", "")) for l in all_levels}
    want = [t.strip() for t in args.tiers.split(",") if t.strip()]
    levels = [str(l["name"]) for l in all_levels if str(l.get("tier_name", "")) in want]
    if not levels:
        raise SystemExit("没有匹配的关卡")
    pool = DeckPool.load(args.decks) if args.decks else None

    # R1021：示范来源可以是规则老师，也可以是**已经练出来的策略**（自模仿 / 专家迭代）。
    # 后者是打破「老师只有 44%」这个天花板的手段：让当前策略跑一堆局，
    # 只把**赢下来的**那些轨迹当成示范，再克隆一轮 —— 赢局里含有老师给不出的走法。
    if str(args.solver).startswith("policy:"):
        from solver import load_solver
        solver = load_solver(args.solver, device=args.device, greedy=not args.sample)
    elif str(args.solver) == "index":
        from solver import load_solver
        solver = load_solver("index", device=args.device)
    else:
        solver = GreedySolver()
    print("示范来源：内置贪心 │ 关卡 %d 个 │ 卡组池 %s │ 目标 %d 局"
          % (len(levels), args.decks or "初始卡组", args.games))
    t_s = __import__("time").perf_counter()
    S, M, I, R, st = collect(env, solver, pool, levels, tier_of, args.games, rnd,
                             only_wins=args.only_wins)
    print("收集完：%d 局 / %d 帧 │ 贪心胜 %d (%.0f%%) │ 均掉血 %.1f%% │ %.1fs"
          % (st["games"], st["samples"], st["wins"], 100.0 * st["wins"] / max(1, st["games"]),
             st["hp_loss"], __import__("time").perf_counter() - t_s))
    if st["samples"] == 0:
        raise SystemExit("没采到示范帧")

    if args.dump:
        np.savez_compressed(args.dump, S=S, M=M, I=I, R=R)
        print("示范数据已存 %s" % args.dump)

    model = Policy(args.hidden, args.arch).to(device)
    print("开始克隆 │ %d 帧 │ %d 轮 │ lr %g"
          % (st["samples"], args.epochs, args.lr))
    last = train_bc(model, S, M, I, R, device, args.epochs, args.lr, args.mb, args.ent)

    os.makedirs(args.out, exist_ok=True)
    torch.save({"model": model.state_dict(), "iter": 0, "stage": 0, "bc": last,
                "arch": args.arch, "hidden": args.hidden},
               os.path.join(args.out, "last.pt"))
    print("已写 %s/last.pt（iter=0，接着跑 `train_ppo.py --resume --out %s`）"
          % (args.out, args.out))
    env.close()


if __name__ == "__main__":
    main()
