"""R1005：整局手写基线 —— 用来区分「环境有问题」和「策略太弱」。

为什么需要它：随机策略 0% 通关这件事本身没有信息量（它连精英都躲不开）。
这里给一个**很笨但会躲**的基线，回答两件事：
  ① 局外决策对结果有没有影响（有 = 奖励信号存在，值得训练）；
  ② 战斗策略是不是当前的天花板（层数卡在第几层）。

它不训练，只是一组固定规则：
  地图：血量健康时优先 事件/火堆/商店/宝箱，精英与首领只在血量 ≥70% 时才碰；
  奖励：卡牌挑稀有度最高的，道具/工具照领；
  商店：三层上锁时优先买信物「屠戮匕首」，其次 +5 最大生命，其次卡；
  事件：选主选项（不选「离开」），除非主选项是付费且金币不够；
  卡组编辑：删最贵的那张 / 其余模式取第一张。
"""

import sys

from run_env_client import RunEnvClient, wait_port

NODE_ORDER = {"rest": 0, "event": 1, "chest": 2, "bigchest": 3, "shop": 4,
              "battle": 5, "unknown": 6, "start": 9, "elite": 7, "boss": 8}


def choose_map(o, rnd):
    hp = o["run"]["hp"] / max(1, o["run"]["max_hp"])
    opts = o["opts"]
    fresh = [x for x in opts if x.get("cleared") == 0] or opts
    risky = hp < 0.7
    scored = []
    for x in fresh:
        t = x.get("type", "unknown")
        order = NODE_ORDER.get(t, 6)
        if risky and t in ("elite", "boss"):
            order += 20
        scored.append((order, rnd.random(), x["i"]))
    scored.sort()
    return scored[0][2]


def choose_reward(o, rnd):
    opts = o["opts"]
    cards = [x for x in opts if x.get("op") == "pick"]
    if cards:
        cards.sort(key=lambda x: (-x.get("rarity", 0), x["i"]))
        return cards[0]["i"]
    deletes = [x for x in opts if x.get("op") == "delete"]
    if deletes:
        return deletes[0]["i"]
    claims = [x for x in opts if x.get("op") == "claim"]
    if claims:
        return claims[0]["i"]
    return opts[0]["i"]


def choose_shop(o, rnd):
    opts = o["opts"]
    gold = o["run"]["gold"]
    locked = o["run"]["difficulty"] >= 10
    keys = o["run"]["keys"]
    # ① 三层上锁时，信物优先（这是「三层能不能开」的唯一钥匙）
    if locked and keys < 3:
        for x in opts:
            if x.get("key") == "dagger" and x.get("price", 10 ** 9) <= gold:
                return x["i"]
    # ② 最大生命（便宜、永久、对整局都有效）
    for x in opts:
        if x.get("key") == "maxhp" and x.get("price", 10 ** 9) <= gold:
            return x["i"]
    # ③ 买得起的卡
    cards = [x for x in opts if x.get("op") == "card" and x.get("price", 10 ** 9) <= gold]
    if cards:
        cards.sort(key=lambda x: -x.get("price", 0))
        return cards[0]["i"]
    # ④ 工具
    for x in opts:
        if x.get("op") == "trap" and x.get("price", 10 ** 9) <= gold:
            return x["i"]
    for x in opts:
        if x.get("op") == "leave":
            return x["i"]
    return opts[-1]["i"]


def choose_event(o, rnd):
    opts = o["opts"]
    main = [x for x in opts if x.get("act") == "main"]
    if main:
        return main[0]["i"]
    rest = [x for x in opts if x.get("act") != "leave"]
    if rest:
        return rest[0]["i"]
    return opts[-1]["i"]


def choose(o, rnd):
    sc = o["scene"]
    if sc == "map":
        return choose_map(o, rnd)
    if sc == "reward":
        return choose_reward(o, rnd)
    if sc == "shop":
        return choose_shop(o, rnd)
    if sc == "event":
        return choose_event(o, rnd)
    return 0


def play(env, diff, seed, rnd, cap=400):
    o = env.reset(difficulty=diff, seed=seed)
    steps = 0
    battles = 0
    while not o["done"] and steps < cap:
        idx = choose(o, rnd)
        if idx >= len(o["opts"]):
            idx = 0
        o = env.step(idx)
        steps += 1
    return {"result": o["result"], "layer": o["run"]["layer"], "hp": o["run"]["hp"],
            "keys": o["run"]["keys"], "deck": o["run"]["deck"], "steps": steps}


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 6
    wait_port(8792)
    env = RunEnvClient()
    for diff in (0, 13):
        import random
        agg = {"通关": 0, "胜利？": 0}
        layers = []
        for k in range(n):
            rnd = random.Random(7000 + k)
            r = play(env, diff, 800000 + k * 104729, rnd)
            layers.append(r["layer"])
            agg[r["result"][:3]] = agg.get(r["result"][:3], 0) + 1
            print("  d%-2d 局%d  %-24s 层%d HP%3d 信物%d 卡组%2d 步%3d"
                  % (diff, k, r["result"], r["layer"], r["hp"], r["keys"],
                     r["deck"], r["steps"]))
        avg = sum(layers) / max(1, len(layers))
        print("难度 %2d：通关 %d/%d，到三层 %d，均层数 %.2f"
              % (diff, agg.get("通关", 0), n, sum(1 for x in layers if x >= 3), avg))
    env.close()
    print("DONE")


if __name__ == "__main__":
    main()
