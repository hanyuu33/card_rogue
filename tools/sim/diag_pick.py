# -*- coding: utf-8 -*-
"""单种子诊断：逐步打印，定位选卡卡死点（R1002 调试用，可删）。"""
import random
import sys

from env_client import EnvClient
from pick_smoke import DECK, fingerprint


def main():
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 7009
    env = EnvClient()
    o = env.reset(level="爆炎鸭阵", seed=seed, hp=70, deck_ids=DECK)
    rnd = random.Random(seed)
    fp = fingerprint(o)
    stale = 0
    for step in range(500):
        if o["done"]:
            print("done:", o.get("result"), o.get("reason"))
            break
        pk = o.get("pending", "")
        if pk:
            acts = env.picks(o)
            a = rnd.choice(acts)
            idx = a[2]
            labels = dict(env.pick_labels(o))
            print("[%3d] pick %-14s code=%-6s %s │ 候选 %d" % (
                step, pk, idx, labels.get(idx if idx >= 0 else -1, ""), len(acts)))
            try:
                o = env.step(a)
            except RuntimeError as e:
                print("   !! 被拒:", e)
                break
            print("       → pending 现在 %r  exec=%s" % (o.get("pending", ""), o.get("exec")))
            if o.get("pending", "") == pk and fingerprint(o) == fp:
                print("   !! 同一种待选、局面没变 —— 这个 pick 没生效")
                print("      候选:", env.pick_labels(o))
                break
        else:
            acts = o["actions"]
            nonend = [x for x in acts if x[0] != "end"]
            a = rnd.choice(nonend) if (nonend and rnd.random() < 0.85) else rnd.choice(acts)
            try:
                o = env.step(a)
            except RuntimeError as e:
                print("[%3d] !! 动作被拒 %s: %s" % (step, a, e))
                break
        nf = fingerprint(o)
        stale = stale + 1 if nf == fp else 0
        fp = nf
        if stale >= 12:
            print("\n[%3d] 连续 12 步局面不变" % step)
            print("  turn=%s hp=%s/%s 能量=%s 手牌=%d 场上=%d 结果=%r" % (
                o["turn"], o["hp"], o["max_hp"], o["energy"], len(o["hand"]),
                len(o["board"]), o.get("result")))
            print("  手牌:", [(h["name"], h["cost"], h["payable"]) for h in o["hand"]])
            print("  动作数 %d，前 12：%s" % (len(o["actions"]), o["actions"][:12]))
            print("  最近几步全是 end？看上面日志")
            break
    env.close()


if __name__ == "__main__":
    main()
