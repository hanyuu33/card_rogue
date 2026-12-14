# -*- coding: utf-8 -*-
"""逐局胜负位图 + reset 旁档探针（`_probe_flags_1600.py` 的记录增强版）。

与 1600 版的差别只有一件事：**把实际发出的 reset 请求与每局终局一起写进旁档 JSONL**，
使「第 k 局用过哪个 seed、结局如何」可被事后独立核对，而不是靠 `seed0 + k*104729` 的公式假设。
观测/动作/贪心策略/汇总字段与 1600 版逐项一致（同一 `_real_hp_probe.run` 路径）。

用法：
  python _probe_flags_side.py --port 8903 --games 40 --hp-ratio 0.15 --seed0 173003 \
      --ckpt "snap190=runs/.../snap_190_启示者.pt" --out flags.json --side side.jsonl
"""
import argparse
import json
import os
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SIM)

import _real_hp_probe as P  # noqa: E402


class _LoggingEnv(object):
    """记录每次 reset 的实际 kwargs（尤其 seed）与步数；其余完全透传给真 env。"""

    def __init__(self, inner):
        self._inner = inner
        self.resets = []

    def reset(self, **kw):
        obs = self._inner.reset(**kw)
        self.resets.append({"seed": kw.get("seed"), "hp0": int(obs["hp"]),
                            "kwargs": {k: v for k, v in kw.items() if k != "deck_cards"}})
        return obs

    def step(self, a):
        return self._inner.step(a)

    def __getattr__(self, name):
        return getattr(self._inner, name)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8887)
    ap.add_argument("--games", type=int, default=40)
    ap.add_argument("--max-steps", type=int, default=500)
    ap.add_argument("--hp-ratio", type=float, default=0.10)
    ap.add_argument("--seed0", type=int, default=61000,
                    help="首局种子；第 k 局 = seed0 + k*104729（各权重共用同一序列，可配对）")
    ap.add_argument("--ckpt", action="append", default=[])
    ap.add_argument("--out", default="runs/_flags_side.json")
    ap.add_argument("--side", default="", help="旁档 JSONL 路径（空=不落）")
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

    side = open(os.path.join(SIM, args.side), "w", encoding="utf-8") if args.side else None
    out = {}
    for name, path in ckpts:
        model = P.load_model(os.path.join(SIM, path) if not os.path.isabs(path) else path,
                             device)
        wrapped = _LoggingEnv(env)
        rows = P.run(wrapped, model, device, kw, args.games, max_steps=args.max_steps,
                     seed0=args.seed0)
        if len(wrapped.resets) != len(rows):
            raise SystemExit("reset 次数 %d != 局数 %d" % (len(wrapped.resets), len(rows)))
        flags = [1 if r["win"] else 0 for r in rows]
        out[name] = dict(path=path, flags=flags, wins=sum(flags), games=len(flags),
                         loss_hp_mean=round(sum(r["loss_hp"] for r in rows) / len(rows), 1),
                         steps_mean=round(sum(r["steps"] for r in rows) / len(rows), 1))
        if side:
            for k, (rec, r) in enumerate(zip(wrapped.resets, rows)):
                side.write(json.dumps({
                    "ckpt": name, "k": k, "seed": rec["seed"], "hp0": rec["hp0"],
                    "win": bool(r["win"]), "result": r["result"], "steps": r["steps"],
                    "loss_hp": r["loss_hp"], "kwargs": rec["kwargs"],
                }, ensure_ascii=False) + "\n")
            side.flush()
        print("  %-24s %2d/%d = %5.1f%%  掉血 %.1f  步 %.0f"
              % (name, out[name]["wins"], out[name]["games"],
                 100 * out[name]["wins"] / out[name]["games"],
                 out[name]["loss_hp_mean"], out[name]["steps_mean"]), flush=True)

    if side:
        side.close()
        print("旁档 →", args.side, flush=True)
    json.dump(out, open(os.path.join(SIM, args.out), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    print("结果 →", args.out, flush=True)


if __name__ == "__main__":
    main()
