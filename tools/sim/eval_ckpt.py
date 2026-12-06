# -*- coding: utf-8 -*-
"""战斗模型分档评估（R1006）—— 别用一个总胜率判断「能不能进整局」。

为什么必须分档：整局里要打的是「普通 → 精英 → Boss」的混合，
而在 普通·易 上 83% 的胜率可能对应 精英 30%。只看一个数就会把
「靠着普通战堆出来的好看数字」当成「能打整局」。

用法：
    python eval_ckpt.py --ckpt runs/ppo_id/best.pt --games 20 --hp 90
    python eval_ckpt.py --ckpt ... --sample --temp 1.0
"""

import argparse
import random
import statistics

from encode import ActionMap, encode_state
from env_client import EnvClient
from train_ppo import NEG, Policy, act


def run_tier(env, model, device, levels, games, hp, rnd, greedy, temp, max_steps=400,
             pool=None, tier="", solver=None, force_hp=0):
    wins, loss, steps = 0, [], []
    for k in range(games):
        lv = levels[k % len(levels)]
        kw = {}
        if pool is not None:
            # 严格同类取样（near=False）：评估不能靠「退化到别的类别」凑数，
            # 否则「精英战胜率」其实是普通战的数字。
            e = pool.sample(tier, rnd, near=False)
            if e and (e.get("deck") or e.get("deck_cards")):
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
        if force_hp > 0:                      # R1022：强行给血量（诊断「是血不够还是策略不行」）
            kw["hp"] = int(force_hp)
            if int(kw.get("max_hp") or 0) < force_hp:
                kw["max_hp"] = int(force_hp)
        if "hp" not in kw:
            kw["hp"] = hp
        obs = env.reset(level=lv, seed=rnd.randint(1, 10 ** 9), **kw)
        hp0 = obs["hp"]
        g = 0
        while not obs["done"] and g < max_steps:
            g += 1
            if solver is not None:
                a = solver.act(obs)
            else:
                s = encode_state(obs)
                am = ActionMap(obs)
                idx, _, _ = act(model, s, am.mask, device, greedy=greedy)
                a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        wins += 1 if obs.get("result") == "胜利" else 0
        loss.append((hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0)
        steps.append(g)
    n = max(1, games)
    return wins / n, statistics.mean(loss), statistics.mean(steps)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", default="")
    ap.add_argument("--policy", default="",
                    help="用规则策略代替权重：greedy（内置贪心的 Python 复刻）")
    ap.add_argument("--games", type=int, default=20, help="每个类别跑几局")
    ap.add_argument("--hp", type=int, default=90)
    ap.add_argument("--tiers", default="", help="只评这些类别（逗号分隔，默认全部）")
    ap.add_argument("--sample", action="store_true", help="按概率采样（默认贪心）")
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--device", default="cpu")
    ap.add_argument("--port", type=int, default=8791)
    ap.add_argument("--decks", default="",
                    help="卡组池 JSON：按类别取整局真实卡组（不给则用初始卡组）")
    args = ap.parse_args()

    import torch
    device = torch.device(args.device)
    solver = None
    model = None
    if args.policy:
        from solver import load_solver
        solver = load_solver(args.policy)
        print("规则策略 %s │ hp=%d │ 每类 %d 局" % (args.policy, args.hp, args.games))
    else:
        if not args.ckpt:
            raise SystemExit("要么给 --ckpt，要么给 --policy greedy")
        st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
        # R1021：按 ckpt 记录的 arch/hidden 重建（v1/v2 结构不同，不能一律用默认）
        model = Policy(int(st.get("hidden", 256)), str(st.get("arch", "v1")))
        model.load_state_dict(st["model"])
        model.to(device).eval()
        print("权重 %s（iter %s）│ 贪心=%s │ hp=%d │ 每类 %d 局"
              % (args.ckpt, st.get("iter", "?"), not args.sample, args.hp, args.games))

    pool = None
    if args.decks:
        from deck_pool import DeckPool
        pool = DeckPool.load(args.decks)
        if pool is None or not pool.total():
            print("⚠️ 卡组池为空（%s），退回初始卡组" % args.decks)
            pool = None
        else:
            print("卡组池 %s：%s（共 %d 份）│ 有卡组的类别才按真实卡组评估"
                  % (args.decks, pool.summary(), pool.total()))

    env = EnvClient(port=args.port)
    all_levels = env.levels()
    want = [t.strip() for t in args.tiers.split(",") if t.strip()]
    by_tier = {}
    for l in all_levels:
        by_tier.setdefault(l["tier_name"], []).append(l["name"])
    order = want or ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]
    rnd = random.Random(31337)

    print("\n%-10s %6s %8s %8s %8s" % ("类别", "关卡数", "胜率", "掉血%", "步/局"))
    rows = []
    for t in order:
        lv = by_tier.get(t) or []
        if not lv:
            continue
        w, l, s = run_tier(env, model, device, lv, args.games, args.hp, rnd,
                           not args.sample, args.temp, pool=pool, tier=t, solver=solver)
        rows.append((t, len(lv), w, l, s))
        print("%-10s %6d %7.0f%% %7.1f%% %8.1f" % (t, len(lv), 100 * w, l, s))
    if rows:
        tw = sum(r[2] * r[1] for r in rows) / sum(r[1] for r in rows)
        print("\n加权（按关卡数）：胜率 %.0f%% │ 掉血 %.1f%%"
              % (100 * tw, statistics.mean(r[3] for r in rows)))
    env.close()
    print("DONE")


if __name__ == "__main__":
    main()
