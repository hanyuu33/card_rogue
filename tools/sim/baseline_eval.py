# -*- coding: utf-8 -*-
"""随机策略基线（R1003）：训练有参照才有意义。

口径与 reward.py 一致（店长的「战斗以损失血量为主 + 输赢」）：
  赢 +2，输 -3，每掉 1% 血 -0.10。

输出：按关卡类别（普通/精英/Boss）统计胜率、平均掉血百分比、平均步数、吞吐。
"""

import collections
import random
import sys
import time

from env_client import EnvClient

SCORE_WIN = 2.0
SCORE_LOSE = -3.0
HP_LOSS_PER_PCT = 0.10


def run(env, level, seed, rnd, max_steps=400):
    o = env.reset(level=level, seed=seed, hp=70)
    hp0 = o["hp"]
    steps = 0
    while not o["done"] and steps < max_steps:
        o = env.step(rnd.choice(o["actions"]))
        steps += 1
    won = o.get("result") == "胜利"
    lost_pct = (hp0 - o["hp"]) / max(1, o["max_hp"]) * 100.0
    score = (SCORE_WIN if won else SCORE_LOSE) - lost_pct * HP_LOSS_PER_PCT
    return won, lost_pct, steps, score


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 20
    only = sys.argv[2] if len(sys.argv) > 2 else ""
    env = EnvClient()
    levels = env.levels()
    by_tier = collections.defaultdict(list)
    for l in levels:
        by_tier[l["tier_name"]].append(l["name"])
    print("关卡 %d 个，按类别：" % len(levels))
    for t, names in sorted(by_tier.items()):
        print("   %-8s %2d 个 │ %s" % (t, len(names), "、".join(names[:4]) + ("…" if len(names) > 4 else "")))

    tiers = [t for t in ("普通·易", "普通·难", "精英·易", "精英·难", "Boss") if by_tier.get(t)]
    if only:
        tiers = [t for t in tiers if only in t]
    rnd = random.Random(12345)
    print("\n每类随机 %d 局（hp=70，随机动作含选卡）\n" % runs)
    print("%-8s %6s %8s %9s %8s %7s" % ("类别", "胜率", "平均掉血", "平均步数", "均分", "场/秒"))
    print("-" * 56)
    for t in tiers:
        names = by_tier[t]
        t0 = time.perf_counter()
        wins, hp_loss, steps_all, scores, n = 0, 0.0, 0, 0.0, 0
        for k in range(runs):
            lvl = names[k % len(names)]
            w, lp, st, sc = run(env, lvl, 5000 + k, rnd)
            wins += 1 if w else 0
            hp_loss += lp
            steps_all += st
            scores += sc
            n += 1
        dt = time.perf_counter() - t0
        print("%-8s %5.0f%% %7.1f%% %9.1f %8.2f %7.1f" % (
            t, 100.0 * wins / n, hp_loss / n, steps_all / n, scores / n, n / dt))
    env.close()
    print("\n提示：随机策略在普通战里也常常能赢 —— 所以「赢」不是学习信号，")
    print("      「赢下来掉多少血」才是。这正是 reward 口径把掉血放在主位的原因。")


if __name__ == "__main__":
    main()
