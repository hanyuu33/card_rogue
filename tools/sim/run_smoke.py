"""R1005：整局（局外）通路烟测 —— 先把「能跑完一整局」这件事钉住。

这个脚本不训练、不评估，只回答三个问题：
  ① 一局能不能从头走到尾（不卡死、不报错）；
  ② 每个决策点是不是都给了非空选项；
  ③ 难度 0 / 难度 13 各跑几局，看结果分布与耗时（先有个基线数字）。

策略是**随机**（固定随机源，可复现）—— 它不代表任何战斗力，只用来验证环境。

用法：
    python run_smoke.py [每档局数, 默认 3]
"""

import collections
import random
import sys
import time

from run_env_client import RunEnvClient, wait_port

MAX_STEPS = 400          # 一局最多决策步数（真游戏约 40~80）


def play_once(env, diff, seed, rnd, verbose=False):
    o = env.reset(difficulty=diff, seed=seed)
    scenes = collections.Counter()
    steps = 0
    while not o["done"] and steps < MAX_STEPS:
        scenes[o["scene"]] += 1
        opts = o["opts"]
        if not opts:
            print("  !! 空选项 scene=%s step=%d" % (o["scene"], steps))
            break
        idx = rnd.randrange(len(opts))
        if verbose:
            print("  %2d %-7s -> %s" % (steps, o["scene"], opts[idx].get("label", "")[:40]))
        o = env.step(idx)
        steps += 1
    return {
        "done": o["done"], "result": o["result"], "steps": steps,
        "hp": o["run"]["hp"], "layer": o["run"]["layer"],
        "keys": o["run"]["keys"], "deck": o["run"]["deck"],
        "scenes": scenes,
    }


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 3
    wait_port(8792)
    env = RunEnvClient()
    for diff in (0, 13):
        wins = 0
        t0 = time.perf_counter()
        results = []
        for k in range(n):
            rnd = random.Random(1000 + k)
            r = play_once(env, diff, 500000 + k * 7919, rnd)
            results.append(r)
            if r["result"] == "通关":
                wins += 1
            print("  d%-2d 局%d  %-22s 步%3d 层%d HP%3d 信物%d 卡组%d  %s"
                  % (diff, k, r["result"], r["steps"], r["layer"], r["hp"],
                     r["keys"], r["deck"],
                     dict(r["scenes"])))
        dt = time.perf_counter() - t0
        print("难度 %d：%d 局 通关 %d，均 %.2f 秒/局" % (diff, n, wins, dt / max(1, n)))
    env.close()
    print("DONE")


if __name__ == "__main__":
    main()
