# -*- coding: utf-8 -*-
"""把「局外决策 → 局内战斗」串起来看：重损战斗的两三个实例。

为什么要这个：宏训练（`macro_ppo --battle auto`）里的战斗**不是** v14 那个 PPO 在打，
而是 `run_env._pick_battle_action()` 那个兜底贪心（源码原话：「这不是训练目标，
只是把整局跑得下去的兜底策略」）。所以「战斗弱」到底弱在哪，必须把局内那几步摊开看。

做法：temp 环境用 `battle="ext"`（停在战斗里、由客户端逐动作推），
局内用**同一个启发式的逐字复刻**（pick→首个 / 能斩杀先斩 / 出牌取枚举首个 /
攻击取血最少 / 移动取首个 / 否则结束回合），因此推出来的就是 auto 模式的真实行为。

用法：python _probe_battle_examples.py --ckpt runs/macro_s21/best.pt --games 8 --top 3
"""

import argparse
import os
import random
import re
import subprocess
import sys
import time

import torch

from run_env_client import RunEnvClient, wait_port
from macro_encode import encode_global, encode_options
from macro_ppo import MacroPolicy, pad_opts, pick_action

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
DETACHED = 0x00000008


def pids_on_port(port):
    out = subprocess.run(["netstat", "-ano"], capture_output=True,
                         text=True, errors="ignore").stdout
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for ln in out.splitlines() for m in [pat.search(ln)] if m]


def cell(v):
    return "(%d,%d)" % (int(v) // 3, int(v) % 3)


def board_text(b):
    if not b:
        return "空"
    parts = []
    for u in b:
        who = "我" if u["own"] else "敌"
        parts.append("%s%s%s %d/%d" % (who, u["name"], cell(u["r"] * 3 + u["c"]),
                                        u["pow"], u["hp"]))
    return "  ".join(parts)


def greedy(acts, obs):
    """逐字复刻 run_env._pick_battle_action()。"""
    if not acts:
        return None
    if str(acts[0][0]) == "pick":
        return acts[0]
    atk = [a for a in acts if str(a[0]) == "attack"]
    plays = [a for a in acts if str(a[0]) in ("play", "spell", "effect")]
    moves = [a for a in acts if str(a[0]) == "move"]
    b = obs.get("board") or []
    bycell = {(int(u["r"]), int(u["c"])): u for u in b}
    for a in atk:                      # 能一击斩杀就先斩（_lethal_attack）
        me = bycell.get((int(a[1]) // 3, int(a[1]) % 3))
        tg = bycell.get((int(a[2]) // 3, int(a[2]) % 3))
        if me and tg and int(me["pow"]) >= int(tg["hp"]):
            return a
    if plays:
        return plays[0]
    if atk:                            # 打血最少的（_weakest_attack）
        best, best_hp = atk[0], 1 << 30
        for a in atk:
            tg = bycell.get((int(a[2]) // 3, int(a[2]) % 3))
            if tg and int(tg["hp"]) < best_hp:
                best_hp, best = int(tg["hp"]), a
        return best
    return moves[0] if moves else ["end", 0, 0]


def act_text(a, obs):
    k = str(a[0])
    b = obs.get("board") or []
    bycell = {(int(u["r"]), int(u["c"])): u for u in b}

    def who(v):
        u = bycell.get((int(v) // 3, int(v) % 3))
        return ("%s%s" % (u["name"], cell(v))) if u else cell(v)

    if k == "play":
        h = obs.get("hand") or []
        i = int(a[1])
        return "出牌「%s」(费%d)" % (h[i]["name"], h[i]["cost"]) if 0 <= i < len(h) else "出牌#%d" % i
    if k in ("spell", "effect"):
        h = obs.get("hand") or []
        i = int(a[1])
        return "施放「%s」" % h[i]["name"] if 0 <= i < len(h) else "%s#%d" % (k, i)
    if k == "attack":
        return "攻击 %s → %s" % (who(a[1]), who(a[2]))
    if k == "move":
        return "移动 %s → %s" % (who(a[1]), cell(a[2]))
    if k == "end":
        return "结束回合"
    if k == "pick":
        return "选 %d" % int(a[1])
    return str(a)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", default="runs/macro_s21/best.pt")
    ap.add_argument("--port", type=int, default=8806)
    ap.add_argument("--games", type=int, default=8)
    ap.add_argument("--top", type=int, default=3)
    ap.add_argument("--seed0", type=int, default=777000)
    ap.add_argument("--max-decisions", type=int, default=220)
    ap.add_argument("--bmode", default="ext", choices=["auto", "ext"],
                    help="auto = 训练真实路径（run_env 内部贪心）；ext = 客户端逐动作推")
    ap.add_argument("--solver", default="",
                    help="局内执行者：留空=复刻 auto 的兜底贪心；policy:<ckpt>=v14 的 PPO")
    args = ap.parse_args()

    for pid in pids_on_port(args.port):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")
    lp = os.path.join(SIM, "runs", "_env%d.log" % args.port)
    f = open(lp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/run_env.gd",
                      "--port=%d" % args.port, "--battle=ext"],
                     cwd=ROOT, stdout=f, stderr=f, creationflags=DETACHED)
    wait_port(args.port, 90)
    head = open(lp, "rb").read(400).decode("utf-8", "ignore") if os.path.exists(lp) else ""
    print("诊断环境 %d：监听成功=%s" % (args.port, "监听 成功" in head))

    device = torch.device("cpu")
    st = torch.load(os.path.expanduser(args.ckpt), map_location="cpu", weights_only=False)
    model = MacroPolicy()
    model.load_state_dict(st["model"])
    model.to(device).eval()
    print("策略 %s（iter=%s）" % (args.ckpt, st.get("iter")))
    solver = None
    if args.solver:
        from solver import load_solver
        solver = load_solver(args.solver)
        solver.reset()
        print("局内执行者：%s" % args.solver)
    else:
        print("局内执行者：兜底贪心（run_env._pick_battle_action 的复刻）")

    env = RunEnvClient(port=args.port)
    rnd = random.Random(args.seed0)
    battles = []
    games_end = []
    for k in range(args.games):
        seed = rnd.randint(1, 10 ** 9)
        o = env.reset(difficulty=0, seed=seed, battle=args.bmode)
        steps = []
        ends = None
        for t in range(args.max_decisions):
            if o.get("done"):
                break
            if args.bmode == "ext" and o["scene"] == "battle":
                b = o.get("battle") or {}
                hp0 = int(b.get("hp", 0))
                trace = []
                guard = 0
                while guard < 400:
                    guard += 1
                    b = o.get("battle") or {}
                    acts = b.get("actions") or []
                    a = solver.act(b) if solver is not None else greedy(acts, b)
                    if a is None:
                        break
                    desc = act_text(a, b)
                    o = env.bstep(a)
                    nb = o.get("battle") or {}
                    trace.append((int(b.get("turn", 0)), desc, int(b.get("hp", 0)),
                                  int(nb.get("hp", hp0)), len(trace) + 1))
                    if o.get("battle_done") or o["scene"] != "battle":
                        break
                hp1 = int((o.get("run") or {}).get("hp", 0))
                battles.append({"game": k + 1, "seed": seed, "steps": list(steps),
                                "enemy": board_text(b.get("board")),
                                "hp_opp": int(b.get("hp_opp", 0)),
                                "trace": trace, "hp0": hp0, "hp1": hp1,
                                "loss": hp0 - hp1,
                                "lost": str(o.get("result", "")) != ""})
                if o.get("done"):
                    break
                continue
            run = o.get("run") or {}
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            a, _, val, pwin = pick_action(model, g, opts, mask, device, greedy=True)
            labels = [str(x.get("label", "")) for x in o["opts"]]
            steps.append((t, int(run.get("layer", 0)), int(run.get("hp", 0)),
                          int(run.get("max_hp", 0)), int(run.get("gold", 0)),
                          int(run.get("deck", 0)), str(run.get("cur", "?")),
                          float(val), float(pwin),
                          labels[a] if 0 <= a < len(labels) else "?"))
            o = env.step(a)
        ends = (int((o.get("run") or {}).get("layer", 0)),
                int((o.get("run") or {}).get("hp", 0)),
                str(o.get("result", "")))
        games_end.append((k + 1, ends[0], ends[1], ends[2]))

    env.close()
    for pid in pids_on_port(args.port):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")

    out = os.path.join(SIM, "runs", "_battle_examples.txt")
    lines = []
    battles.sort(key=lambda x: -x["loss"])
    if games_end:
        ok = sum(1 for g in games_end if g[1] >= 2)
        lay = sum(g[1] for g in games_end) / float(len(games_end))
        print("\n【整局汇总】%d 局：越过第 1 层 %d 局（%.1f%%）、层均 %.3f"
              % (len(games_end), ok, 100.0 * ok / len(games_end), lay))
        for g in games_end:
            print("  局%-2d 层%d 血%3d %s" % (g[0], g[1], g[2], g[3] or "（未结束）"))
    print("\n共 %d 场战斗，掉血最重的 %d 场：" % (len(battles), args.top))
    for bt in battles[:args.top]:
        head = ("\n=========== 局 %d（seed %d）战场：%s ｜ 敌方英雄 %d 血 ｜ 进场 %d 血 → 出场 %d 血（掉 %d）==========="
                % (bt["game"], bt["seed"], bt["enemy"], bt["hp_opp"], bt["hp0"],
                   bt["hp1"], bt["loss"]))
        print(head)
        lines.append(head)
        print("  —— 局外 AI 在这一战之前走过的路 ——")
        lines.append("  —— 局外 AI 在这一战之前走过的路 ——")
        for stp in bt["steps"]:
            ln = ("  %3d 层%d 血%3d/%3d 金%3d 牌%2d 处「%s」 val%+6.2f p%4.2f → %s"
                  % (stp[0], stp[1], stp[2], stp[3], stp[4], stp[5], stp[6],
                     stp[7], stp[8], stp[9]))
            print(ln)
            lines.append(ln)
        print("  —— 局内（run_env 的兜底贪心）实际动作 ——")
        lines.append("  —— 局内（run_env 的兜底贪心）实际动作 ——")
        for tr in bt["trace"]:
            ln = "  T%-2d 步%-2d 血%3d→%3d  %s" % (tr[0], tr[4], tr[2], tr[3], tr[1])
            print(ln)
            lines.append(ln)
    with open(out, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    print("\n明细已写 %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
