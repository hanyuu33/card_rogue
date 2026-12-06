"""按**关卡**（不是按类别）拆开的评估。

为什么需要：`eval_ckpt.py` 只到类别粒度，于是「Boss 10%」这种数字永远指向一个
不存在的平均人 —— 7 个 Boss 关卡里可能有一个 0%（关卡本身对这套卡组不可能过），
也可能全是 10~15%（普遍打不过）。这两种情况的处理方式完全相反：
  * 前者：是**卡组/血量**的问题，别拿它当策略指标；
  * 后者：是**策略**的问题，该继续练。
用法：
  python eval_by_level.py --ckpt runs/ppo_v10/best.pt --tiers Boss,精英·难 \
      --games 12 --port 8795 --decks runs/decks_g21.json
"""
import argparse
import random
import statistics

import torch

from eval_ckpt import run_tier          # 复用同一套取样/对局逻辑，口径不会漂
from env_client import EnvClient
from train_ppo import Policy


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", default="", help="不给就评 --policy")
    ap.add_argument("--policy", default="", help="greedy | index")
    ap.add_argument("--games", type=int, default=12, help="每关几局")
    ap.add_argument("--hp", type=int, default=70)
    ap.add_argument("--hp-near", type=int, default=3,
                    help="卡组池取样时接受的血量接近度（0 = 严格同类）")
    ap.add_argument("--tiers", default="Boss,精英·难,精英·易")
    ap.add_argument("--decks", default="")
    ap.add_argument("--sample", action="store_true")
    # R1022：强制进场血量（无视卡组池快照里的血量）。用来回答一个关键问题：
    #   「这个 0% 的 Boss 是**策略不行**，还是**血不够/卡组不够**？」
    #   如果强行给 120 血就从 0% 跳到 60%，那这条路线的问题在**局外经济**，不在战斗策略。
    ap.add_argument("--force-hp", type=int, default=0)
    ap.add_argument("--port", type=int, default=8795)
    # R1028 实测（贪心，同一卡组池，每关 8 局）：
    #   70 血 → 200 血：叛逃机械 0%→100%、机械巨鸭 20%→88%、鸭之暗面 20%→50%
    #                  （这几关是**血量检查**，堆血就能赢）
    #   但「启示者」70→200 血仍 0%（掉血 100%）、「赫菲斯托斯工坊」0%→12%（掉血 93%）
    #   —— 三倍血都啃不动，属于**机制门**（要特定解法），不是策略能补的。
    # 因此合计默认排除这两关：否则每一轮评估都被固定扣分，指标失去可比性。
    ap.add_argument("--exclude", default="启示者,赫菲斯托斯工坊",
                    help="不计入合计的关卡（机制门），逗号分隔；传空串则全计")
    args = ap.parse_args()

    device = torch.device("cpu")
    model, solver = None, None
    if args.policy:
        from solver import load_solver
        solver = load_solver(args.policy, device=device, greedy=not args.sample)
        head = "规则策略 %s" % args.policy
    else:
        st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
        model = Policy(int(st.get("hidden", 256)), str(st.get("arch", "v1")))
        model.load_state_dict(st["model"])
        model.to(device).eval()
        head = "权重 %s（iter %s）" % (args.ckpt, st.get("iter", "?"))

    pool = None
    if args.decks:
        from deck_pool import DeckPool
        pool = DeckPool.load(args.decks)
        if pool is not None and not pool.total():
            pool = None

    env = EnvClient(port=args.port)
    all_levels = env.levels()
    want = [t.strip() for t in args.tiers.split(",") if t.strip()]
    rnd = random.Random(31337)
    print("%s │ 每关 %d 局\n" % (head, args.games))
    print("%-10s %-16s %6s %8s %8s" % ("类别", "关卡", "样本", "胜率", "掉血%"))
    tot_w = tot_n = 0
    skip = [x.strip() for x in str(getattr(args, "exclude", "") or "").split(",") if x.strip()]
    ex_w = ex_n = 0
    for t in want:
        lv = [l["name"] for l in all_levels if l["tier_name"] == t]
        if not lv:
            continue
        for name in lv:
            n_pool = pool.count(t) if pool is not None else 0
            w, l, s = run_tier(env, model, device, [name], args.games, args.hp, rnd,
                               not args.sample, 1.0, pool=pool, tier=t, solver=solver,
                               force_hp=args.force_hp)
            mark = "（机制门，不计入合计）" if name in skip else ""
            print("%-10s %-16s %6d %7.0f%% %7.1f%% %s" % (t, name, n_pool, 100 * w, l, mark))
            if name in skip:
                ex_w += w * args.games
                ex_n += args.games
            else:
                tot_w += w * args.games
                tot_n += args.games
    if tot_n:
        print("\n合计 %d 局：胜率 %.0f%%" % (tot_n, 100 * tot_w / tot_n))
    if ex_n:
        print("另（机制门，已排除）%d 局：胜率 %.0f%%" % (ex_n, 100 * ex_w / ex_n))
    env.close()
    print("DONE")


if __name__ == "__main__":
    main()
