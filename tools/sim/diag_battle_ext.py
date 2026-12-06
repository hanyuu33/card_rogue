# -*- coding: utf-8 -*-
"""诊断：ext 战斗里「scene 一直是 battle、步数却用不完」的重复点（R1006）。"""

import collections
import sys

from baseline_run import choose as macro_choose
from run_env_client import RunEnvClient, wait_port
from solver import load_solver


def main():
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 810000
    diff = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    limit = int(sys.argv[3]) if len(sys.argv) > 3 else 400
    solver = load_solver("index")
    wait_port(8792)
    env = RunEnvClient()
    o = env.reset(difficulty=diff, seed=seed, battle="ext")
    import random
    rnd = random.Random(1)
    seen = collections.Counter()
    trace = []
    while not o["done"]:
        if o["scene"] != "battle":
            idx = macro_choose(o, rnd)
            o = env.step(idx if idx < len(o["opts"]) else 0)
            continue
        b = o.get("battle")
        if not b:
            break
        a = solver.act(b)
        trace.append((b["turn"], b["hp"], b["hp_opp"], b.get("pending"),
                      a, len(b["actions"])))
        key = (b["sig"], str(a))
        seen[key] += 1
        if seen[key] == 5:
            print("!! 同 (sig, 动作) 第 5 次 → 判定原地打转")
            print("   turn=%s hp=%s/%s opp=%s pending=%s 动作=%s 合法数=%d"
                  % (b["turn"], b["hp"], b["max_hp"], b["hp_opp"],
                     b.get("pending"), a, len(b["actions"])))
            for t in trace[-8:]:
                print("   ...", t)
            break
        o = env.bstep(a)
        if len(trace) >= limit:
            print("到上限 %d 步仍未结束，末尾：" % limit)
            for t in trace[-6:]:
                print("   ...", t)
            break
    print("结果 %s 步数 %d 战斗 %d/%d" % (o.get("result"), len(trace),
                                          o["run"]["n_won"], o["run"]["n_battles"]))
    env.close()


if __name__ == "__main__":
    main()
