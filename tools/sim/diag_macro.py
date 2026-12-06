"""局外策略的逐步诊断：看它到底在走什么路线，以及卡在哪个节点。

R1017 现场：`macro_auto3` 每轮 16 局里有 10~13 局被截断（超决策预算），
`avg_layer` 钉在 1.0 —— 光看汇总分不清下面两种完全不同的病：
  (a) 在「两个已走房间」之间来回走（策略觉得绕圈比冒风险好）；
  (b) 想推也推不动（信物不齐 / 本层可达格全清完但没有出口）。
诊断脚本把每一步的 scene / layer / 当前节点 / 血 / 选项都打出来，一眼就能分。

用法：python diag_macro.py --ckpt runs/macro_auto3/best.pt --port 8794 --games 2
"""
import argparse
import random

import torch

from run_env_client import RunEnvClient
from macro_encode import encode_global, encode_options
from macro_ppo import MacroPolicy, pad_opts, pick_action


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", required=True)
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--games", type=int, default=2)
    ap.add_argument("--max-decisions", type=int, default=200)
    ap.add_argument("--greedy", action="store_true", default=True)
    ap.add_argument("--seed0", type=int, default=555000)
    args = ap.parse_args()

    device = torch.device("cpu")
    st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
    model = MacroPolicy()
    model.load_state_dict(st["model"])
    model.to(device).eval()

    env = RunEnvClient(port=args.port)
    rnd = random.Random(args.seed0)
    for k in range(args.games):
        o = env.reset(difficulty=0, seed=rnd.randint(1, 10 ** 9), battle="auto")
        print("\n══ 第 %d 局 ══" % (k + 1))
        prev = None
        for t in range(args.max_decisions):
            if o["done"]:
                break
            run = o.get("run") or {}
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                print("  ⚠️ 没有任何选项，停在第 %d 步" % t)
                break
            opts, mask = pad_opts(mat, n)
            a, _, val, pwin = pick_action(model, g, opts, mask, device, greedy=True)
            labels = [str(x.get("label", "")) for x in o["opts"]]
            key = (int(run.get("layer", 0)), str(run.get("cur", "")), tuple(labels))
            mark = "  " if key != prev else "↺ "
            print("  %3d 层%d 血%3d/%3d 金%3d 牌%2d 信物%d 处「%s」 val%+6.2f p%4.2f | %s"
                  % (t, int(run.get("layer", 0)), int(run.get("hp", 0)),
                     int(run.get("max_hp", 0)), int(run.get("gold", 0)),
                     int(run.get("deck", 0)), int(run.get("keys", 0)),
                     str(run.get("cur", "?")), float(val), float(pwin), mark))
            print("       选项：%s" % " / ".join(
                "[%d]%s" % (i, s) for i, s in enumerate(labels)))
            # R1021：只打选项看不出它**选了哪一个** —— 之前判断「为什么卡住」时
            #   全靠猜。这里把实际落点补上，绕圈/回头/选贵卡之类一眼可见。
            print("       → 选 [%d] %s"
                  % (a, labels[a] if 0 <= a < len(labels) else "?"))
            prev = key
            o = env.step(a)
        print("  结局：%s │ 层 %d │ 血 %d │ 战斗 %d/%d │ 决策 %d"
              % (o.get("result", "") or "（未结束）", int((o.get("run") or {}).get("layer", 0)),
                 int((o.get("run") or {}).get("hp", 0)),
                 int((o.get("run") or {}).get("n_won", 0)),
                 int((o.get("run") or {}).get("n_battles", 0)), t + 1))
    env.close()


if __name__ == "__main__":
    main()
