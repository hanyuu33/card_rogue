# -*- coding: utf-8 -*-
"""局外行为统计（R1006）—— 「它到底爱抓什么牌 / 爱走什么房」。

用途（店长口径）：等三层通关率稳定之后再开统计；这里做成**随时可跑**的工具，
不需要训练，只需要一个「会选选项」的策略：
    python run_stats.py --games 40                       # 用基线策略
    python run_stats.py --games 200 --ckpt runs/macro_e/best.pt
    python run_stats.py --games 200 --ckpt ... --temp 0.7 --diff 0

统计口径（每一条都能追溯到某个决策点）：
  * 房型：**被提供次数 vs 被选次数**（只报选择率会把「地图上根本没好房」误读成「偏好」）
  * 选卡：每张卡「被提供 / 被选」，再按稀有度、种类汇总；被提供却没被选 = 被放弃
  * 道具三选一 / 商店购买 / 事件按钮：同样的 offered-chosen 口径
  * 战斗：按房间种类的胜场与掉血率（通关还是 0 时，这才是趋势刻度）
结果写 `--out` 的 JSON，并打印前若干张表。
"""

import argparse
import collections
import json
import os
import random
import sys

from baseline_run import choose as baseline_choose, reset_planner
from run_env_client import RunEnvClient, wait_port

RARITY_CN = {0: "普通", 1: "稀有", 2: "史诗", 3: "传说"}


class BaselineChooser:
    name = "baseline"

    def reset(self):
        reset_planner()

    def choose(self, o, rnd):
        return baseline_choose(o, rnd)


class ModelChooser:
    name = "model"

    def __init__(self, ckpt, device="cpu", greedy=True, temp=1.0):
        import torch
        from macro_ppo import MacroPolicy, pad_opts
        from macro_encode import encode_global, encode_options

        self.torch = torch
        self.greedy = greedy
        self.temp = temp
        self.device = torch.device(device)
        self.model = MacroPolicy()
        st = torch.load(os.path.expanduser(ckpt), map_location="cpu", weights_only=False)
        self.model.load_state_dict(st["model"])
        self.model.to(self.device).eval()
        self._enc = (encode_global, encode_options, pad_opts)

    def reset(self):
        pass

    def choose(self, o, rnd):
        torch = self.torch
        encode_global, encode_options, pad_opts = self._enc
        g = encode_global(o)
        mat, n = encode_options(o)
        if n == 0:
            return None
        opts, mask = pad_opts(mat, n)
        with torch.no_grad():
            logits, _, _ = self.model(
                torch.from_numpy(g).to(self.device).unsqueeze(0),
                torch.from_numpy(opts).to(self.device).unsqueeze(0),
                torch.from_numpy(mask).to(self.device).unsqueeze(0))
        logits = logits[0] / max(1e-6, self.temp)
        if self.greedy:
            a = int(torch.argmax(logits))
        else:
            a = int(torch.distributions.Categorical(logits=logits).sample())
        return a if a < n else n - 1


class Tally:
    def __init__(self):
        self.runs = 0
        self.clear = 0
        self.near = 0
        self.cut = 0
        self.layers = []
        self.node_offer = collections.Counter()
        self.node_pick = collections.Counter()
        self.card_offer = collections.Counter()   # card id
        self.card_pick = collections.Counter()
        self.card_meta = {}                       # id -> {name, rarity, kind}
        self.relic_offer = collections.Counter()
        self.relic_pick = collections.Counter()
        self.shop_offer = collections.Counter()
        self.shop_buy = collections.Counter()
        self.event_pick = collections.Counter()
        self.by_type = collections.defaultdict(lambda: {"n": 0, "won": 0, "loss": 0, "max": 0})
        self.decisions = 0

    def observe(self, o, a):
        sc = o["scene"]
        opts = o["opts"]
        if a is None or a >= len(opts):
            return
        self.decisions += 1
        chosen = opts[a]
        if sc == "map":
            for x in opts:
                self.node_offer[str(x.get("type", "?"))] += 1
            self.node_pick[str(chosen.get("type", "?"))] += 1
        elif sc == "reward":
            for x in opts:
                if x.get("op") == "pick" and x.get("card") is not None:
                    cid = int(x["card"])
                    self.card_offer[cid] += 1
                    self.card_meta[cid] = {"name": x.get("label", "")[3:-1],
                                           "rarity": int(x.get("rarity", 0)),
                                           "kind": str(x.get("ckind", ""))}
            if chosen.get("op") == "pick" and chosen.get("card") is not None:
                self.card_pick[int(chosen["card"])] += 1
        elif sc == "relic":
            for x in opts:
                self.relic_offer[str(x.get("id"))] += 1
            self.relic_pick[str(chosen.get("id"))] += 1
        elif sc == "shop":
            for x in opts:
                if x.get("op") != "leave":
                    self.shop_offer[str(x.get("op"))] += 1
            if chosen.get("op") != "leave":
                self.shop_buy[str(chosen.get("op"))] += 1
            if chosen.get("key"):
                self.shop_buy["key:" + str(chosen["key"])] += 1
        elif sc == "event":
            self.event_pick[str(chosen.get("act", "?"))] += 1

    def finish_run(self, o):
        self.runs += 1
        res = str(o.get("result", ""))
        self.clear += 1 if res.startswith("通关") else 0
        self.near += 1 if res.startswith("胜利？") else 0
        self.cut += 1 if (res.startswith("超步数") or res.startswith("连续")) else 0
        self.layers.append(int(o["run"]["layer"]))
        for k, d in (o["run"].get("by_type") or {}).items():
            acc = self.by_type[str(k)]
            for f in ("n", "won", "loss", "max"):
                acc[f] += int(d.get(f, 0))

    def report(self):
        n = max(1, self.runs)
        print("\n=== 总览 ===")
        print("局数 %d │ 通关 %d（%.1f%%）│ 胜利？ %d │ 截断 %d │ 均层 %.2f │ 决策/局 %.1f"
              % (self.runs, self.clear, 100.0 * self.clear / n, self.near, self.cut,
                 sum(self.layers) / n, self.decisions / n))
        print("\n=== 房型（提供 → 选择率）===")
        for t, off in self.node_offer.most_common():
            pick = self.node_pick.get(t, 0)
            print("  %-9s 提供 %4d  选 %4d  %5.1f%%" % (t, off, pick,
                                                        100.0 * pick / max(1, off)))
        print("\n=== 战斗（按房间种类）===")
        for k, d in sorted(self.by_type.items()):
            loss = 100.0 * d["loss"] / max(1, d["max"])
            print("  %-6s 场 %3d  胜 %3d (%5.1f%%)  掉血 %5.1f%%"
                  % (k, d["n"], d["won"], 100.0 * d["won"] / max(1, d["n"]), loss))
        print("\n=== 抓牌倾向（提供 → 抓取率，前 20）===")
        rows = []
        for cid, off in self.card_offer.items():
            pk = self.card_pick.get(cid, 0)
            meta = self.card_meta.get(cid, {})
            rows.append((pk, off, cid, meta))
        rows.sort(key=lambda r: (-r[0], -r[1]))
        for pk, off, cid, meta in rows[:20]:
            print("  #%-5d %-10s %-4s 提供 %3d  抓 %3d  %5.1f%%"
                  % (cid, str(meta.get("name", ""))[:10],
                     RARITY_CN.get(int(meta.get("rarity", 0)), "?"),
                     off, pk, 100.0 * pk / max(1, off)))
        if rows:
            rare = collections.Counter()
            for pk, off, cid, meta in rows:
                r = int(meta.get("rarity", 0))
                rare[(r, "off")] += off
                rare[(r, "pick")] += pk
            print("\n=== 按稀有度 ===")
            for r in sorted(set(k[0] for k in rare)):
                off, pk = rare[(r, "off")], rare[(r, "pick")]
                print("  %-4s 提供 %4d  抓 %4d  %5.1f%%"
                      % (RARITY_CN.get(r, str(r)), off, pk, 100.0 * pk / max(1, off)))
        print("\n=== 道具三选一 ===")
        for rid, off in self.relic_offer.most_common(10):
            pk = self.relic_pick.get(rid, 0)
            print("  #%-5s 提供 %3d  选 %3d  %5.1f%%"
                  % (rid, off, pk, 100.0 * pk / max(1, off)))
        print("\n=== 商店（提供 → 买）===")
        for op, off in self.shop_offer.most_common():
            print("  %-14s 提供 %4d  买 %4d  %5.1f%%"
                  % (op, off, self.shop_buy.get(op, 0), 100.0 * self.shop_buy.get(op, 0) / max(1, off)))
        print("\n=== 事件按钮 ===")
        for act, c in self.event_pick.most_common():
            print("  %-6s %4d 次" % (act, c))

    def as_dict(self):
        return {
            "runs": self.runs, "clear": self.clear, "near": self.near, "cut": self.cut,
            "layers": self.layers, "decisions": self.decisions,
            "node_offer": dict(self.node_offer), "node_pick": dict(self.node_pick),
            "card_offer": dict(self.card_offer), "card_pick": dict(self.card_pick),
            "card_meta": {str(k): v for k, v in self.card_meta.items()},
            "relic_offer": dict(self.relic_offer), "relic_pick": dict(self.relic_pick),
            "shop_offer": dict(self.shop_offer), "shop_buy": dict(self.shop_buy),
            "event_pick": dict(self.event_pick),
            "by_type": {k: dict(v) for k, v in self.by_type.items()},
        }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--games", type=int, default=20)
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--ckpt", default="", help="局外模型权重（留空 = 基线策略）")
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--sample", action="store_true", help="按概率采样（默认贪心）")
    ap.add_argument("--max-decisions", type=int, default=220)
    ap.add_argument("--battle", default="auto", choices=["auto", "ext"])
    ap.add_argument("--solver", default="policy:runs/ppo_a/best.pt")
    ap.add_argument("--out", default="runs/stats.json")
    ap.add_argument("--port", type=int, default=8792)
    args = ap.parse_args()

    chooser = (ModelChooser(args.ckpt, greedy=not args.sample, temp=args.temp)
               if args.ckpt else BaselineChooser())
    solver = None
    if args.battle == "ext":
        from solver import load_solver
        solver = load_solver(args.solver)

    wait_port(args.port)
    env = RunEnvClient(port=args.port)
    tally = Tally()
    rnd = random.Random(4242)
    for k in range(args.games):
        chooser.reset()
        o = env.reset(difficulty=args.diff, seed=rnd.randint(1, 10 ** 9),
                      battle=args.battle)
        st = 0
        bguard = 0
        while not o["done"] and st < args.max_decisions:
            if o["scene"] == "battle":
                if solver is None:
                    break
                b = o.get("battle")
                if not b:
                    break
                # 战斗步数单独计数（`st` 只记局外决策）：同一动作不推进时会死循环
                bguard += 1
                if bguard > 400:
                    break
                o = env.bstep(solver.act(b))
                continue
            a = chooser.choose(o, rnd)
            tally.observe(o, a)
            o = env.step(a if a is not None and a < len(o["opts"]) else 0)
            st += 1
            bguard = 0
        tally.finish_run(o)
        if (k + 1) % 10 == 0:
            print("... %d 局  通关 %d  均层 %.2f"
                  % (k + 1, tally.clear, sum(tally.layers) / len(tally.layers)))
    env.close()
    tally.report()
    out = args.out
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(tally.as_dict(), f, ensure_ascii=False, indent=1)
    print("\n统计写入 %s（策略 %s，难度 %d）" % (out, chooser.name, args.diff))


if __name__ == "__main__":
    sys.exit(main())
