# -*- coding: utf-8 -*-
"""战斗内单场配对评估：同一个 ckpt + 同一批种子/卡组，greedy 打完逐局记胜负。

与 `_collect_battle_obs.py` 的 reset 口径完全一致（同 seed -> 同卡组/hp/遗物），
只是不落逐步 obs，用于同一批种子上「原策略 vs 微调策略」逐局配对。

用法：python tools/sim/_eval_battle_ckpt.py --port 8877 --ckpt X.pt --levels all --games 5 --seed0 884000000 --out runs/x.json
"""
import os
import argparse
import hashlib
import json
import random
import sys
import time
from pathlib import Path

import torch

os.environ.setdefault("SIM_OBS_CTX", "1")
from env_client import EnvClient  # noqa: E402
from train_ppo import Policy, act as ppo_act  # noqa: E402
from encode import ActionMap, encode_state  # noqa: E402
from deck_pool import DeckPool  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _collect_battle_obs import load_ckpt, choose, sha256_file  # noqa: E402


def apply_rule(rule, obs, a):
    """可选的动作规则覆盖（只用于对照探针）；返回 (新动作, 是否触发覆盖)。"""
    if rule == "move_to_end" and a and a[0] == "move":
        for x in (obs.get("actions") or []):
            if x and x[0] == "end":
                return list(x), True
    if rule == "move_or_spell_to_end" and a and a[0] in ("move", "spell"):
        for x in (obs.get("actions") or []):
            if x and x[0] == "end":
                return list(x), True
    return a, False


def play_one(env, kw, model, device, max_steps=1200, rule="none"):
    obs = env.reset(**kw)
    i = 0
    overrides = 0
    while not obs.get("done") and i < max_steps:
        a, _n = choose(model, obs, device)
        if a is None:
            break
        a, o = apply_rule(rule, obs, a)
        overrides += 1 if o else 0
        obs = env.step(a)
        i += 1
    return {"result": obs.get("result"), "reason": obs.get("reason"), "steps": i,
            "won": obs.get("result") == "胜利", "overrides": overrides,
            "final": {"turn": obs.get("turn"), "hp": obs.get("hp"), "hp_opp": obs.get("hp_opp")}}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8877)
    ap.add_argument("--ckpt", required=True)
    ap.add_argument("--decks", default="runs/_pool_big_d13.json")
    ap.add_argument("--levels", default="all")
    ap.add_argument("--games", type=int, default=5)
    ap.add_argument("--hp", type=int, default=71)
    ap.add_argument("--diff", type=int, default=13)
    ap.add_argument("--seed0", type=int, default=884000000)
    ap.add_argument("--out", required=True)
    ap.add_argument("--rule", default="none", choices=["none", "move_to_end", "move_or_spell_to_end"])
    args = ap.parse_args()

    device = torch.device("cpu")
    env = EnvClient(port=args.port)
    lr = env.levels()
    tier_of = {str(l["name"]): str(l.get("tier_name", "")) for l in lr if isinstance(l, dict)}
    if args.levels.strip().lower() == "all":
        levels = sorted(tier_of)
    else:
        levels = [x.strip() for x in args.levels.split(",") if x.strip() and x.strip() in tier_of]
    pool = DeckPool.load(args.decks) if args.decks else None
    model, st = load_ckpt(args.ckpt, device)

    rows = []
    idx = 0
    for lv in levels:
        tier = tier_of[lv]
        for gi in range(args.games):
            seed = args.seed0 + idx * 1009
            idx += 1
            rnd = random.Random(seed)
            kw = dict(level=lv, seed=seed, difficulty=args.diff)
            e = pool.sample(tier, rnd, near=True) if pool is not None else None
            if e:
                if e.get("deck_cards"):
                    kw["deck_cards"] = e["deck_cards"]
                elif e.get("deck"):
                    kw["deck_ids"] = [int(x) for x in e["deck"]]
                if int(e.get("hp") or 0) > 0:
                    kw["hp"] = int(e["hp"])
                if int(e.get("max_hp") or 0) > 0:
                    kw["max_hp"] = int(e["max_hp"])
                if e.get("relics"):
                    kw["relics"] = [int(x) for x in e["relics"]]
            kw.setdefault("hp", args.hp)
            r = play_one(env, kw, model, device, rule=args.rule)
            rows.append({"tag": "%s_g%02d_s%d" % (lv, gi, seed), "level": lv, "tier": tier, "seed": seed,
                         "won": r["won"], "result": r["result"], "reason": r["reason"],
                         "steps": r["steps"], "overrides": r.get("overrides", 0), "final": r["final"]})
        print("[%s] done" % lv, flush=True)
    env.close()
    out = {"created_at": time.strftime("%Y-%m-%d %H:%M:%S"), "ckpt": args.ckpt,
           "ckpt_sha256": sha256_file(args.ckpt), "seed0": args.seed0, "stride": 1009,
           "games_per_level": args.games, "levels": levels, "rule": args.rule, "rows": rows}
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    wins = sum(1 for r in rows if r["won"])
    print("EVAL DONE games=%d wins=%d out=%s" % (len(rows), wins, args.out), flush=True)


if __name__ == "__main__":
    main()
