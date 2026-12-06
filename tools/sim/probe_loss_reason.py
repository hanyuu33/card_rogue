"""失败归因探针（R1029）：0% 胜但只掉 30% 血，必须看输在哪一类判定上。

为什么需要
----------
`eval_by_level` 只打「胜率 + 掉血%」，于是出现一个矛盾读数：
「机甲巨兵」0% 胜、掉血 30.7%；「钢铁要塞」0% 胜、掉血 43.4%。
**如果是被打死，掉血应该接近 100%** —— 这说明失败不是「血被打光」，
而是走了另一条判定（回合上限 / 牌库抽空 / 引擎判定某种失败）。

这个区别直接决定优化方向：
  - 若是掉血死 → 该练「少挨打 / 挡伤害」；
  - 若是回合/牌库耗尽 → 该练「输出速率」（打得不够快，等于慢性死亡），
    而且战斗奖励需要补一条「敌方剩余血」的项，否则这类失败和「差一点赢」
    在回报里是同一个数（都是输）。

用法
    python probe_loss_reason.py --ckpt runs/ppo_v10/best.pt \
        --tiers 精英·难,Boss --games 6 --hp 70 --port 8795 --decks runs/decks_g21.json
    python probe_loss_reason.py --policy greedy --tiers 精英·难 --games 6 --port 8795
"""
import argparse
import collections
import random

from env_client import EnvClient
from eval_ckpt import run_tier  # noqa: F401  （仅为保持导入路径一致）


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", default="")
    ap.add_argument("--policy", default="")
    ap.add_argument("--tiers", default="精英·难")
    ap.add_argument("--games", type=int, default=6)
    ap.add_argument("--hp", type=int, default=70)
    ap.add_argument("--port", type=int, default=8795)
    ap.add_argument("--decks", default="")
    ap.add_argument("--seed0", type=int, default=31337)
    args = ap.parse_args()

    from solver import load_solver
    solver = load_solver(f"policy:{args.ckpt}" if args.ckpt else args.policy)
    solver.reset()

    pool = None
    if args.decks:
        from deck_pool import DeckPool
        pool = DeckPool.load(args.decks)

    env = EnvClient(port=args.port)
    all_levels = env.levels()
    rnd = random.Random(args.seed0)
    want = [t.strip() for t in args.tiers.split(",") if t.strip()]

    print("%-10s %-16s %4s %8s %10s %8s %s"
          % ("类别", "关卡", "局", "胜", "掉血%", "均回合", "失败原因"))
    for t in want:
        for lv in [l["name"] for l in all_levels if l["tier_name"] == t]:
            reasons = collections.Counter()
            won = 0
            loss_pct = []
            turns = []
            for k in range(args.games):
                kw = {}
                if pool is not None:
                    e = pool.sample(t, rnd, near=False)
                    if e and e.get("deck_cards"):
                        kw["deck_cards"] = e["deck_cards"]
                    elif e and e.get("deck"):
                        kw["deck_ids"] = [int(x) for x in e["deck"]]
                    if int(e.get("max_hp") or 0) > 0:
                        kw["max_hp"] = int(e["max_hp"])
                kw.setdefault("hp", args.hp)
                kw.setdefault("max_hp", args.hp)
                obs = env.reset(level=lv, seed=rnd.randint(1, 10 ** 9), **kw)
                hp0 = obs["hp"]
                g = 0
                while not obs["done"] and g < 400:
                    g += 1
                    obs = env.step(solver.act(obs))
                res = str(obs.get("result") or "")
                rsn = str(obs.get("reason") or "")
                if res.startswith("胜利"):
                    won += 1
                else:
                    reasons[(rsn or res or "空结局")[:24]] += 1
                loss_pct.append(100.0 * (hp0 - obs["hp"]) / max(1, hp0))
                turns.append(int(obs.get("turn") or g))
            print("%-10s %-16s %4d %7d%% %9.1f%% %8.1f %s"
                  % (t, lv, args.games, 100 * won // args.games,
                     sum(loss_pct) / len(loss_pct), sum(turns) / len(turns),
                     dict(reasons.most_common(3))))
    env.close()
    print("DONE")


if __name__ == "__main__":
    main()
