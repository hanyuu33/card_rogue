# -*- coding: utf-8 -*-
"""逐局胜负位图探针（监督用，不改动在跑脚本）。

为什么需要：`_real_hp_probe.py` 的 `run()` 只返回汇总（wins/均值），
但种子序列是固定的（seed0=61000, seed=seed0+k*104729），
所以各权重其实是**逐局配对**的；只存汇总就把配对信息丢了，事后无法做 McNemar。

本脚本复用 `_real_hp_probe.py` 的同一 `run()` / `encode_state` / `act` 路径，
把每局 `win` 位图原样落盘，供配对检验使用。

用法：
  python _probe_flags_1600.py --port 8887 --games 40 --hp-ratio 0.10 \
      --ckpt "a=runs/_ckpt_x/best_00_启示者.pt" --ckpt "b=runs/_ckpt_x/00_启示者.pt" \
      --out runs/_flags_1600.json
"""
import argparse
import json
import os
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SIM)

import _real_hp_probe as P  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8887)
    ap.add_argument("--games", type=int, default=40)
    ap.add_argument("--max-steps", type=int, default=500)
    ap.add_argument("--hp-ratio", type=float, default=0.10)
    ap.add_argument("--seed0", type=int, default=61000,
                    help="首局种子；第 k 局 = seed0 + k*104729（各权重共用同一序列��可配对）")
    ap.add_argument("--ckpt", action="append", default=[])
    ap.add_argument("--out", default="runs/_flags_1600.json")
    args = ap.parse_args()

    d = json.load(open(os.path.join(SIM, "runs", "_iv_d7_lean.json"), encoding="utf-8"))
    e = d["runs"][0]
    kw = dict(level=e["level"], hp=int(e["hp"]), max_hp=int(e["max_hp"]),
              difficulty=int(e.get("difficulty") or 0))
    if args.hp_ratio and args.hp_ratio != 1.0:
        kw["hp"] = max(1, int(round(kw["hp"] * args.hp_ratio)))
    if e.get("deck_cards"):
        kw["deck_cards"] = e["deck_cards"]
    else:
        kw["deck_ids"] = [int(x) for x in e["deck"]]
    if e.get("relics"):
        kw["relics"] = [int(x) for x in e["relics"]]
    print("题面 %s hp=%d/%d  hp_ratio=%.2f" % (kw["level"], kw["hp"], kw["max_hp"], args.hp_ratio),
          flush=True)

    P.ensure_env(args.port)
    env = P.EnvClient(port=args.port)
    device = torch.device("cpu")

    ckpts = []
    for item in args.ckpt:
        name, _, path = item.partition("=")
        if not path:
            name, path = os.path.basename(item), item
        if not os.path.exists(os.path.join(SIM, path)) and not os.path.isabs(path):
            raise SystemExit("缺权重：" + path)
        ckpts.append((name, path))
    if not ckpts:
        raise SystemExit("至少要一个 --ckpt")

    out = {}
    for name, path in ckpts:
        model = P.load_model(os.path.join(SIM, path) if not os.path.isabs(path) else path,
                             device)
        rows = P.run(env, model, device, kw, args.games, max_steps=args.max_steps,
                     seed0=args.seed0)
        flags = [1 if r["win"] else 0 for r in rows]
        out[name] = dict(path=path, flags=flags, wins=sum(flags), games=len(flags),
                         loss_hp_mean=round(sum(r["loss_hp"] for r in rows) / len(rows), 1),
                         steps_mean=round(sum(r["steps"] for r in rows) / len(rows), 1))
        print("  %-24s %2d/%d = %5.1f%%  掉血 %.1f  步 %.0f"
              % (name, out[name]["wins"], out[name]["games"],
                 100 * out[name]["wins"] / out[name]["games"],
                 out[name]["loss_hp_mean"], out[name]["steps_mean"]), flush=True)

    json.dump(out, open(os.path.join(SIM, args.out), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    print("结果 →", args.out, flush=True)


if __name__ == "__main__":
    main()
