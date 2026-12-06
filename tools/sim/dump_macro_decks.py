# -*- coding: utf-8 -*-
"""把「局外策略自己攒出来的卡组」导出成 `DeckPool` 能吃的快照文件。

为什么要这个：`decks_g21.json` 是 `--solver index` 攒的池子，**技能占 38.2%**；
而 s12/s14 的局外策略只抓 0~6% 技能，攒出来的是盟友+效果堆。两边谁的卡组更能打，
光看局外的 `avg_layer` 比不出来（那是「路线 + 卡组 + 战斗」三者混在一起的结果）。

拿同一套战斗策略（`eval_by_level --ckpt`）在**同一批关卡**上分别跑两池，
才能把「卡组强度」单独拎出来。本脚本负责导出「我们的那一池」。

每局导出一条，并给每个档位各标一份 —— `DeckPool` 是按 tier 分桶取样的，
只标一个档位会让其它档位退化到跨档取样，比较就不干净了。

用法：
    python dump_macro_decks.py --ckpt runs/macro_s14/best.pt --games 12 \
        --out runs/decks_macro_s14.json
    python eval_by_level.py --ckpt runs/ppo_v12/best.pt --tiers "普通·难,精英·难,Boss" \
        --decks runs/decks_macro_s14.json --games 8 --port 8805
"""

import argparse
import json
import random

import torch

from macro_encode import encode_global, encode_options
from macro_ppo import MacroPolicy, pad_opts, pick_action
from run_env_client import RunEnvClient

TIERS = ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", required=True)
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--games", type=int, default=12)
    ap.add_argument("--max-decisions", type=int, default=220)
    ap.add_argument("--seed0", type=int, default=777000)
    ap.add_argument("--out", default="runs/decks_macro.json")
    args = ap.parse_args()

    device = torch.device("cpu")
    st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
    model = MacroPolicy()
    model.load_state_dict(st["model"])
    model.to(device).eval()

    env = RunEnvClient(port=args.port)
    rnd = random.Random(args.seed0)
    out = []
    for k in range(args.games):
        o = env.reset(difficulty=0, seed=rnd.randint(1, 10 ** 9), battle="auto")
        for _ in range(args.max_decisions):
            if o["done"]:
                break
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            a, _, _val, _p = pick_action(model, g, opts, mask, device, greedy=True)
            o = env.step(a)
        run = o.get("run") or {}
        deck = [int(x) for x in (run.get("deck_ids") or [])]
        if not deck:
            continue
        for t in TIERS:
            out.append({"tier": t, "deck": deck,
                        "hp": int(run.get("hp") or 0),
                        "max_hp": int(run.get("max_hp") or 0),
                        "layer": int(run.get("layer") or 0),
                        "source": "macro:" + args.ckpt})
        print("局 %2d 层 %d 牌 %2d 血 %3d/%3d %s"
              % (k + 1, int(run.get("layer") or 0), len(deck),
                 int(run.get("hp") or 0), int(run.get("max_hp") or 0),
                 o.get("result", "") or ""))
    env.close()

    with open(args.out, "w", encoding="utf-8") as f:
        json.dump({"meta": {"source": args.ckpt, "games": args.games},
                   "runs": out}, f)
    print("写入 %s（%d 条 × %d 档）" % (args.out, len(out) // len(TIERS), len(TIERS)))


if __name__ == "__main__":
    main()
