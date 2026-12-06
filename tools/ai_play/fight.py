# -*- coding: utf-8 -*-
"""打完一整场（复用一个回合的策略），打完把结果打出来，**不接管局外**。

    python fight.py            # 打完当前这场，停在奖励/地图
    python fight.py --max 30   # 回合上限

和 tick.py 的关系：tick 只打一手（我想逐回合看的时候用），fight 把它循环到战斗结束
（这一场我想让脚本跑完的时候用）。策略完全同一份，改 tick 就等于改 fight。
"""
import sys

import ai_cli as A
import pushrun as P
import tick as T


def main(argv):
    limit = 25
    for i, a in enumerate(argv[1:]):
        if a == "--max" and i + 2 < len(argv):
            limit = int(argv[i + 2])
    turns = 0
    while turns < limit:
        s = A.snapshot()
        if s.get("scene") != "battle":
            break
        b = s.get("battle") or {}
        if b.get("side") != "self":
            A.settle(40.0)
            continue
        en = T.enemies(b)
        hp = int(b.get("hp_self") or 0)
        mx = max(1, int(s.get("max_hp") or 1))
        incoming = sum(int(u.get("power", 0)) for u in en)
        opp = sum(int(u.get("hp", 0)) for u in en)
        # 打不过就逃（有洞窟绳才有 flee 目标，Boss 战没有）
        if "flee" in [t["id"] for t in s.get("targets") or []] \
                and incoming and hp / incoming < opp / 16.0:
            A.act_reply("flee")
            print("⚑ 逃跑：HP %d/%d 敌血 %d 敌攻 %d" % (hp, mx, opp, incoming))
            return 0
        turns += 1
        T.main([])
    s = A.snapshot()
    print("→ 战斗结束？场景 %s｜HP %s/%s｜金 %s｜卡组 %s" % (
        s.get("scene"), s.get("hp"), s.get("max_hp"), s.get("gold"),
        P.deck_size(s)))
    ids = [t["id"] for t in s.get("targets") or []]
    if "reward" in ids:
        print("  有奖励待领：`python ai_cli.py act reward`")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
