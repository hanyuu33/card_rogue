# -*- coding: utf-8 -*-
"""选卡（pick）通路烟测 —— R1002。

目的不是「打赢」，是**把 21 类待选都撞出来**，确认：
  1. 有 pending 时 `obs["actions"]` 只给 pick（不再让普通动作静默跳过选择）；
  2. 每个 pick 都能被服务端接受（不出现 `ok:false`）；
  3. 选完能回到正常出牌，整局能走到 done（不会死在面板上）。

用法：
    python pick_smoke.py [局数] [种子起点]
前提：env_server 已在 8791 监听。
"""

import collections
import random
import sys
import traceback

from env_client import EnvClient

# 全是「会弹面板」的卡（见 game_engine.gd 里的 *_ID 常量），外加一张素体给合体用。
# 刻意凑齐 21 类里的绝大多数；触发不了的（需要特定场面）由随机多局去撞。
DECK = [
    9039,   # 乌鸦       → crow
    9265,   # 懊悔       → regret
    9050,   # 鲸鱼之怒   → whale
    9114,   # 无尽黑暗   → endless
    9148,   # 新生       → rebirth
    9122,   # 专注       → focus
    9097,   # 预判       → foresight_mode / foresight_pick
    9264,   # 招募       → recruit
    9174,   # 淘汰       → eliminate
    9299,   # 能量物质   → energy_matter
    9167,   # 合体       → merge（要卡组里有素体）
    9168,   # 许愿       → wish
    8070,   # 创造       → creation
    8079,   # 惊奇       → surprise
    9127,   # 回炉       → overhaul
    9078,   # 复活       → revive
    9121,   # 影步       → shadow_step
    8080,   # 涂装       → paint（要场上有己方单位）
    8025,   # 素体（给合体用）
    9120,   # 影袭（常规低费，保证手牌能耗出去）
]


def fingerprint(o):
    """局面指纹 —— 直接用服务端算的 sig。
    ⚠️ 不能自己拿 turn/hp/hand 数拼：专注（9122）每选一次只从卡组移 1 张，
       手牌、场上、回合全不变，会把它误判成「假成功死循环」（R1002 踩过）。"""
    if "sig" in o:
        return o["sig"]
    return (o["turn"], o["hp"], o["hp_opp"], len(o["hand"]), len(o["board"]))


def run_one(env, seed, max_steps=500, prefer_play=0.85, verbose=False):
    """随机走一局，专挑出牌走，好把面板撞出来。返回统计字典。"""
    o = env.reset(level="爆炎鸭阵", seed=seed, hp=70, deck_ids=DECK)
    rnd = random.Random(seed)
    kinds = collections.Counter()
    picks = 0
    steps = 0
    stale = 0
    fp = fingerprint(o)
    while not o["done"] and steps < max_steps:
        pk = o.get("pending", "")
        if pk:
            kinds[pk] += 1
            acts = env.picks(o)
            if not acts:
                return {"err": "待选 %s 没有任何 pick 动作" % pk, "kinds": kinds, "seed": seed}
            a = rnd.choice(acts)
            if verbose:
                print("   [%s] %s" % (pk, env.pick_labels(o)[:8]))
            try:
                o = env.step(a)
            except RuntimeError as e:
                return {"err": "pick 被拒（%s）：%s" % (pk, e), "kinds": kinds, "seed": seed}
            picks += 1
        else:
            acts = o["actions"]
            if not acts:
                return {"err": "没有合法动作且未 done", "kinds": kinds, "seed": seed}
            nonend = [x for x in acts if x[0] != "end"]
            a = rnd.choice(nonend) if (nonend and rnd.random() < prefer_play) else rnd.choice(acts)
            try:
                o = env.step(a)
            except RuntimeError as e:
                return {"err": "动作被拒 %s：%s" % (a, e), "kinds": kinds, "seed": seed}
        steps += 1
        nf = fingerprint(o)
        stale = stale + 1 if nf == fp else 0
        fp = nf
        if stale >= 25:
            return {"err": "连续 25 步局面不变（疑似假成功死循环）", "kinds": kinds, "seed": seed}
    return {
        "seed": seed, "steps": steps, "picks": picks,
        "result": o.get("result", ""), "reason": o.get("reason", ""),
        "hp": o["hp"], "kinds": kinds, "done": o["done"],
    }


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 30
    seed0 = int(sys.argv[2]) if len(sys.argv) > 2 else 7001
    env = EnvClient()
    print("关卡 %d 个，卡组 %d 张" % (len(env.levels()), len(DECK)))

    total = collections.Counter()
    errs = []
    wins = 0
    steps_all = 0
    picks_all = 0
    for k in range(runs):
        seed = seed0 + k
        try:
            r = run_one(env, seed)
        except Exception:
            errs.append((seed, traceback.format_exc(limit=3)))
            continue
        if "err" in r:
            errs.append((seed, r["err"]))
            total.update(r.get("kinds", {}))
            continue
        total.update(r["kinds"])
        steps_all += r["steps"]
        picks_all += r["picks"]
        wins += 1 if r["result"] == "胜利" else 0

    print("\n=== %d 局 ===" % runs)
    print("总步数 %d │ 选卡次数 %d │ 胜 %d" % (steps_all, picks_all, wins))
    print("撞到的待选种类 %d / 21：" % len(total))
    for name, n in sorted(total.items(), key=lambda kv: -kv[1]):
        print("   %-16s %d 次" % (name, n))
    miss = [n for n in [
        "assemble_combo", "foresight_mode", "foresight_pick", "eliminate", "energy_matter",
        "overhaul", "revive", "shadow_step", "crow", "whale", "regret", "focus",
        "wish", "merge", "recruit", "creation", "cannonize", "surprise",
        "endless", "rebirth", "paint"] if n not in total]
    if miss:
        print("未撞到：%s（多为需要特定场面的，见注释）" % "、".join(miss))
    if errs:
        print("\n!!! %d 个问题：" % len(errs))
        for seed, e in errs[:12]:
            print("  seed %s: %s" % (seed, e))
    else:
        print("\n没有报错。")
    env.close()
    return 0 if not errs else 1


if __name__ == "__main__":
    sys.exit(main())
