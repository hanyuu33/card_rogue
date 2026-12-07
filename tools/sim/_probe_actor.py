# -*- coding: utf-8 -*-
"""同一个局外策略、同一批种子，只换「局内谁来打」。

为什么需要：`_probe_battle_examples.py` 里 auto 与 ext 是**两条不同的环境路径**
（auto 由环境内部一次走完，ext 由客户端逐动作 bstep），拿它们比会把
「环境路径差异」算进「策略差异」里。这里两边都走 ext，只换 solver：

    greedy   —— GreedySolver，`run_env._pick_battle_action` 的逐条复刻（即 auto 的真实行为）
    policy:X —— 战斗 PPO（如 runs/ppo_v14/best.pt）

同时记 `invalid`（掩码外/映射失败退回首个动作的次数）——它是「接线坏了」而不是
「策略弱」的信号，必须先看它再谈胜率。

已知坑（2026-12-07 实测两次）：一局**通关**之后，下一条 `reset` 在旧连接、
新连接上都不返回，Godot CPU 近 0（死等）。所以 reset 带重试：超时就换一个
干净环境再来。训练不受影响 —— `--stage-layer 1` 在两层的截断永远打不到通关。

用法：
  python _probe_actor.py --solver greedy       --games 24 --out runs/_actor_greedy.txt
  python _probe_actor.py --solver policy:runs/ppo_v14/best.pt --games 24 --out runs/_actor_v14.txt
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
from solver import load_solver

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
DETACHED = 0x00000008
PORT = 8807


def pids_on_port(port):
    out = subprocess.run(["netstat", "-ano"], capture_output=True,
                         text=True, errors="ignore").stdout
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for ln in out.splitlines() for m in [pat.search(ln)] if m]


def kill_env(port):
    for pid in pids_on_port(port):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")
    # 等端口真的空出来，否则新进程会「监听 失败 22」，而 wait_port 又可能连到将死的老进程
    for _ in range(60):
        if not pids_on_port(port):
            return True
        time.sleep(0.2)
    return not pids_on_port(port)


def boot_env(port):
    kill_env(port)
    lp = os.path.join(SIM, "runs", "_env%d.log" % port)
    f = open(lp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/run_env.gd",
                      "--port=%d" % port, "--battle=ext"],
                     cwd=ROOT, stdout=f, stderr=f, creationflags=DETACHED)
    wait_port(port, 90)
    head = open(lp, "rb").read(400).decode("utf-8", "ignore")
    return "监听 成功" in head


def connect(port, tries=3):
    last = None
    for i in range(tries):
        try:
            return RunEnvClient(port=port, timeout=25)
        except OSError as e:
            last = e
            time.sleep(0.5 * (i + 1))
    raise last


def alive_units(b):
    n = 0
    for u in (b.get("board") or []):
        try:
            if int(u.get("hp", 0)) > 0 and int(u.get("side", 0)) != 0:
                n += 1
        except (TypeError, ValueError):
            pass
    return n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", default="runs/macro_s21/best.pt")
    ap.add_argument("--port", type=int, default=PORT)
    ap.add_argument("--games", type=int, default=24)
    ap.add_argument("--seed0", type=int, default=777000)
    ap.add_argument("--seed-fixed", type=int, default=0,
                    help="固定种子（复现单个局面用）")
    ap.add_argument("--max-decisions", type=int, default=220)
    ap.add_argument("--solver", default="greedy")
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    print("环境 %d：监听成功=%s" % (args.port, boot_env(args.port)), flush=True)

    device = torch.device("cpu")
    st = torch.load(os.path.expanduser(args.ckpt), map_location="cpu", weights_only=False)
    model = MacroPolicy()
    model.load_state_dict(st["model"])
    model.to(device).eval()
    print("局外 %s（iter=%s）｜局内 %s" % (args.ckpt, st.get("iter"), args.solver),
          flush=True)

    solver = load_solver(args.solver)
    solver.reset()
    inv0 = getattr(solver, "invalid", 0)

    env = connect(args.port)
    rnd = random.Random(args.seed0)
    games, battles = [], []
    acts_total = 0
    for k in range(args.games):
        seed = args.seed_fixed or rnd.randint(1, 10 ** 9)
        o = None
        for attempt in range(2):
            try:
                o = env.reset(difficulty=0, seed=seed, battle="ext")
                break
            except Exception as e:  # noqa: BLE001
                print("[局%d] reset 卡住/失败：%s → 换环境重试" % (k + 1, e), flush=True)
                try:
                    env.close()
                except OSError:
                    pass
                boot_env(args.port)
                env = connect(args.port)
        if o is None:
            games.append((k + 1, 0, 0, "env卡死"))
            continue
        print("[局%d] reset seed=%d" % (k + 1, seed), flush=True)

        for t in range(args.max_decisions):
            if o.get("done"):
                break
            if o["scene"] == "battle":
                b = o.get("battle") or {}
                hp0 = int(b.get("hp", 0))
                e0 = alive_units(b)
                nb_step, last = 0, b
                while nb_step < 400:
                    b = o.get("battle") or {}
                    acts = b.get("actions") or []
                    if not acts:
                        break
                    a = solver.act(b)
                    nb_step += 1
                    acts_total += 1
                    o = env.bstep(a)
                    last = b
                    if o.get("battle_done") or o["scene"] != "battle":
                        break
                b_end = o.get("battle") or last
                hp1 = int((o.get("run") or {}).get("hp", 0))
                battles.append({"game": k + 1, "seed": seed,
                                "layer": int((o.get("run") or {}).get("layer", 1)),
                                "hp0": hp0, "hp1": hp1, "loss": hp0 - hp1,
                                "steps": nb_step, "e0": e0,
                                "e1": alive_units(b_end),
                                "done": bool(o.get("battle_done"))})
                if o.get("done") or nb_step == 0:
                    break
                continue
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            a, _, val, pwin = pick_action(model, g, opts, mask, device, greedy=True)
            o = env.step(a)

        run = o.get("run") or {}
        games.append((k + 1, int(run.get("layer", 0)), int(run.get("hp", 0)),
                      str(o.get("result", ""))))
        print("[局%d] 结束 层%d 血%d/%d %s"
              % (k + 1, games[-1][1], games[-1][2], int(run.get("max_hp", 0)),
                 games[-1][3] or "未结束"), flush=True)

    env.close()
    kill_env(args.port)

    ok = sum(1 for g in games if g[1] >= 2)
    lay = sum(g[1] for g in games) / max(1, len(games))
    inv = getattr(solver, "invalid", 0) - inv0
    lines = []
    lines.append("局内=%s｜局外=%s(iter=%s)｜%d 局 seed0=%d"
                 % (args.solver, args.ckpt, st.get("iter"), args.games, args.seed0))
    lines.append("越一层 %.1f%%（%d/%d）｜层均 %.3f"
                 % (100.0 * ok / len(games), ok, len(games), lay))
    if battles:
        lines.append("战斗 %d 场｜每场 %.1f 手｜每场掉血 %.1f｜敌单位 %.2f→%.2f｜未打完 %d"
                     % (len(battles),
                        sum(b["steps"] for b in battles) / len(battles),
                        sum(b["loss"] for b in battles) / len(battles),
                        sum(b["e0"] for b in battles) / len(battles),
                        sum(b["e1"] for b in battles) / len(battles),
                        sum(1 for b in battles if not b["done"])))
        lines.append("总掉血 %d｜总战斗手数 %d｜invalid %d / %d 手（%.2f%%）"
                     % (sum(b["loss"] for b in battles),
                        sum(b["steps"] for b in battles),
                        inv, max(1, acts_total), 100.0 * inv / max(1, acts_total)))
        for b in battles:
            lines.append("  g%02d L%d 敌%d→%d 血%3d→%3d -%3d %2d手 %s"
                         % (b["game"], b["layer"], b["e0"], b["e1"], b["hp0"],
                            b["hp1"], b["loss"], b["steps"],
                            "完" if b["done"] else "断"))
    for g in games:
        lines.append("  局%02d 层%d 血%d %s" % g)
    for ln in lines:
        print(ln, flush=True)
    if args.out:
        with open(os.path.join(SIM, args.out), "w", encoding="utf-8", newline="") as fh:
            fh.write("\n".join(lines) + "\n")
        print("→ %s" % args.out)


if __name__ == "__main__":
    sys.exit(main())
