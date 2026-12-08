# -*- coding: utf-8 -*-
"""定向组合训练（R1045，店长 12-08 口径）。

动机
----
`train_ppo.py` 的 `collect_parallel` 每轮在「关卡随机 × 卡组池随机抽」上采样，
421 份快照里大部分从没被见过；而真人那局打穿三层的牌（22~38 张 / 3~4 遗物 /
每张各一张的组合牌）与训练题面（diff0 / 初始牌堆 / 8 种卡）根本不是同一道题。

店长要求：**把过去局外训练中实际选出的卡组和实际的敌人对上，
拿几百种组合，每局都做反复 ~30 轮训练看看**。也就是把每个
(真实卡组, 它实际撞上的关卡) 固定成一道题，让策略在这道特定的题上
反复 rollout + update，看能不能学会 —— 尤其启示者这种全局 0% 的关。

做法
----
- 卡组池：`collect_decks.py` 产出（字段含 level/tier/hp/max_hp/relics/deck_cards）。
- 每个 entry 视为一个组合；`--per-combo N` 控制同一组合反复练多少轮（默认 30）。
- 每轮用单项 levels + 单项 pool 调 `collect()`，即「固定题面」采样，再 compute_gae + update。
- 每 `--eval-every` 轮在**同一题面**上贪心评估若干局，记一条曲线。
- 组合数很多时先按 `--limit` 取前若干 / 按关卡名筛，避免一次跑太久。

⚠️ 这是**验证实验**，不是正式训练段：不写 runs/ppo_v*，单独输出到 --out，
不动 v19 的任何端口（用 --port 指定空闲端口）。

用法
----
  SIM_OBS_CTX=1 python combo_train.py --decks runs/_probe_collect0.json \
      --port 8810 --per-combo 30 --eval-every 5 --games 12 --limit 3 \
      --out runs/_combo_probe.json
"""

import argparse
import json
import os
import random
import re
import statistics
import subprocess
import time
from collections import defaultdict

import torch

from deck_pool import DeckPool
from env_client import EnvClient
from train_ppo import (Policy, Rollout, act, collect, compute_gae, evaluate,
                       update, HP_DEFAULT, ActionMap)
from encode import encode_state

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")


def listening(port):
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True,
                             text=True, errors="ignore").stdout
    except OSError:
        return []
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for line in out.splitlines() for m in [pat.search(line)] if m]


def ensure_env(port):
    """复用已在监听的战斗环境，否则起一个（env_server.gd，单场战斗）。"""
    if listening(port):
        print("复用战斗环境端口 %d（PID %s）" % (port, listening(port)), flush=True)
        return
    logp = os.path.join(SIM, "runs", "_env%d.log" % port)
    f = open(logp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/env_server.gd", "--port=%d" % port],
                     cwd=ROOT, stdout=f, stderr=f)
    t0 = time.time()
    while time.time() - t0 < 120:
        if listening(port):
            time.sleep(2)
            head = open(logp, "rb").read(400).decode("utf-8", "ignore")
            print("新起战斗环境 %d：监听成功=%s" % (port, "监听 成功" in head), flush=True)
            return
        time.sleep(2)
    raise SystemExit("端口 %d 没起来，看 %s" % (port, logp))


def load_pool(path):
    d = json.load(open(path, encoding="utf-8"))
    entries = d.get("runs") if isinstance(d, dict) else d
    # 只留字段够喂 env.reset 的
    return [e for e in entries if e.get("level") and (e.get("deck") or e.get("deck_cards"))]


def combo_key(e):
    """一道题 = 关卡 + 该场卡组快照（卡组 id 序列做指纹，区分同关不同牌）。"""
    deck = e.get("deck") or [c.get("id") for c in e.get("deck_cards", [])]
    return "%s|%s" % (e["level"], ",".join(str(x) for x in sorted(deck)))


def make_kw(e, hp_ratio=1.0):
    """把一条快照转成 env.reset 的固定参数。"""
    # ⚠️ 「恶魔鸭（复仇）」是**彩蛋关**：1 层遇到恶魔鸭后 50% 解锁（店长 12-08）。
    #    单场战斗环境 env_server.gd 没有这一关（只有普通「恶魔鸭」），不能映射过去
    #    —— 两者是不同的关。含它的题面必须从验证池里**剔除**，不是改名。
    kw = dict(level=e["level"], hp=int(e.get("hp") or 70),
              max_hp=int(e.get("max_hp") or e.get("hp") or 70),
              relics=[int(x) for x in (e.get("relics") or [])],
              difficulty=int(e.get("difficulty") or 0))
    dc = e.get("deck_cards")
    if dc:
        kw["deck_cards"] = dc
    else:
        kw["deck_ids"] = [int(x) for x in (e.get("deck") or [])]
    if hp_ratio < 1.0:
        kw["hp"] = max(1, int(round(kw["hp"] * hp_ratio)))
    return kw


def fixed_collect(env, model, device, buf, kw, steps, rnd, max_steps=400):
    """和 train_ppo.collect 同样逻辑，但**每局都用同一份 kw**（换 seed）。"""
    stats = {"games": 0, "wins": 0, "hp_loss": 0.0}
    while not buf.full():
        obs = env.reset(seed=rnd.randint(1, 10 ** 9), **kw)
        if not obs.get("ok", True):
            break
        hp0 = obs["hp"]
        guard = 0
        while not obs["done"] and guard < max_steps and not buf.full():
            guard += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, logp, val = act(model, s, am.mask, device)
            a = am.action_of(idx)
            if a is None:
                break
            nobs = env.step(a)
            buf.add(s, am.mask, idx, logp, val, nobs["reward"], nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        stats["hp_loss"] += (hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0
    return stats


def fixed_eval(env, model, device, kw, games, seed0=92000):
    """同一题面贪心评估。"""
    wins, loss = 0, []
    for k in range(games):
        obs = env.reset(seed=seed0 + k * 104729, **kw)
        if not obs.get("ok", True):
            continue
        hp0 = obs["hp"]
        g = 0
        while not obs["done"] and g < 400:
            g += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, _, _ = act(model, s, am.mask, device, greedy=True)
            a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        wins += 1 if obs.get("result") == "胜利" else 0
        loss.append((hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0)
    n = max(1, games)
    return wins / n, (statistics.mean(loss) if loss else 0.0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--decks", required=True)
    ap.add_argument("--port", type=int, default=8810)
    ap.add_argument("--per-combo", type=int, default=30, help="每个组合反复练多少轮")
    ap.add_argument("--steps", type=int, default=2048, help="每轮采样步数")
    ap.add_argument("--epochs", type=int, default=4)
    ap.add_argument("--mb", type=int, default=256)
    ap.add_argument("--lr", type=float, default=3e-4)
    ap.add_argument("--gamma", type=float, default=0.995)
    ap.add_argument("--lam", type=float, default=0.95)
    ap.add_argument("--clip", type=float, default=0.2)
    ap.add_argument("--ent", type=float, default=0.01)
    ap.add_argument("--eval-every", type=int, default=5)
    ap.add_argument("--games", type=int, default=12, help="评估局数")
    ap.add_argument("--limit", type=int, default=0, help="只练前 N 个组合（0=全部）")
    ap.add_argument("--only", default="", help="只练这些关卡名（逗号分隔）")
    ap.add_argument("--hp-ratio", type=float, default=1.0)
    ap.add_argument("--ckpt", default="", help="初始权重（留空=随机初始化）")
    ap.add_argument("--arch", default="v2")
    ap.add_argument("--hidden", type=int, default=384)
    ap.add_argument("--device", default="cpu")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", default="runs/_combo_probe.json")
    ap.add_argument("--resume", action="store_true",
                    help="断点续跑：跳过 --out 里已完成的组合（按 combo_key），结果累积保留")
    args = ap.parse_args()

    torch.manual_seed(args.seed)
    rnd = random.Random(args.seed)
    device = torch.device(args.device)

    entries = load_pool(args.decks)
    # 按 (关卡, 卡组指纹) 去重，每组合只留一条快照（题面固定）
    seen, combos = set(), []
    for e in entries:
        if args.only and e["level"] not in args.only.split(","):
            continue
        k = combo_key(e)
        if k in seen:
            continue
        seen.add(k)
        combos.append(e)
    if args.limit:
        combos = combos[:args.limit]
    # 断点续跑：按关卡名跳过已完成（单代表池每关唯一，level 就是可靠的跳过键；
    # 多卡组池若同关多套，用 key 精确匹配，key 存在则优先用 key）。
    done_levels, done_keys, results = set(), set(), []
    if args.resume and os.path.exists(args.out):
        try:
            old = json.load(open(args.out, encoding="utf-8"))
            for r in old.get("results", []):
                if r.get("key"):
                    done_keys.add(r["key"])
                if r.get("level"):
                    done_levels.add(str(r["level"]))
            results = list(old.get("results", []))
            print("续跑：已完成 %d 道，跳过" % len(results), flush=True)
        except Exception as ex:
            print("续跑读取失败（从头跑）：%s" % ex, flush=True)
            done_levels, done_keys, results = set(), set(), []

    if done_keys:
        combos = [e for e in combos if combo_key(e) not in done_keys]
    else:
        combos = [e for e in combos if str(e["level"]) not in done_levels]
    print("待跑组合 %d（跳过已完成 %d）" % (len(combos), len(results)), flush=True)

    ensure_env(args.port)
    env = EnvClient(port=args.port)
    model = Policy(args.hidden, args.arch).to(device)
    if args.ckpt and os.path.exists(args.ckpt):
        stt = torch.load(args.ckpt, map_location="cpu", weights_only=False)
        model.load_state_dict(stt["model"])
        print("载入权重 %s（iter %s）" % (args.ckpt, stt.get("iter")), flush=True)
    opt = torch.optim.Adam(model.parameters(), lr=args.lr, eps=1e-5)

    # results 已在续跑段初始化（含读回的旧结果）；这段不再重置
    t_all = time.perf_counter()
    for ci, e in enumerate(combos):
        kw = make_kw(e, args.hp_ratio)
        # 每个组合从**同一初始权重**出发，才能公平比较「这道题能不能学会」
        if args.ckpt and os.path.exists(args.ckpt):
            stt = torch.load(args.ckpt, map_location="cpu", weights_only=False)
            model.load_state_dict(stt["model"])
        else:
            model = Policy(args.hidden, args.arch).to(device)
            opt = torch.optim.Adam(model.parameters(), lr=args.lr, eps=1e-5)
        w0, l0 = fixed_eval(env, model, device, kw, args.games)
        curve = [{"iter": 0, "win": round(w0, 4), "loss": round(l0, 2)}]
        t0 = time.perf_counter()
        for it in range(1, args.per_combo + 1):
            buf = Rollout(args.steps)
            st = fixed_collect(env, model, device, buf, kw, args.steps, rnd)
            adv, ret = compute_gae(buf, args.gamma, args.lam)
            loss = update(model, opt, buf, adv, ret, device,
                          args.epochs, args.mb, args.clip, args.ent)
            if it % args.eval_every == 0 or it == args.per_combo:
                w, l = fixed_eval(env, model, device, kw, args.games)
                curve.append({"iter": it, "win": round(w, 4), "loss": round(l, 2)})
                print("  组合%02d %-10s iter %2d/%d  train %.2f  eval %.2f/%.1f  loss %.4f  %.1fs"
                      % (ci, e["level"][:10], it, args.per_combo,
                         st["wins"] / max(1, st["games"]), w, l, loss,
                         time.perf_counter() - t0), flush=True)
        results.append({"level": e["level"], "tier": e.get("tier"),
                        "key": combo_key(e),
                        "deck_n": len(e.get("deck") or []),
                        "hp": kw["hp"], "max_hp": kw["max_hp"],
                        "relics": kw["relics"], "curve": curve,
                        "secs": round(time.perf_counter() - t0, 1)})

        # 每完成一道就增量落盘（店长口径：拿到一张就给一张，别等整批）。
        # 中途被停也能据已完成的题看趋势；验收脚本只需读已存在的 results。
        _dump_results(args, results, t_all, final=False)

    _dump_results(args, results, t_all, final=True)


def _dump_results(args, results, t_all, final=True):
    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    json.dump({"meta": {"decks": args.decks, "per_combo": args.per_combo,
                        "steps": args.steps, "games": args.games,
                        "ckpt": args.ckpt, "arch": args.arch,
                        "hidden": args.hidden, "total_secs": round(time.perf_counter() - t_all, 1)},
               "results": results}, open(args.out, "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    if final:
        print("DONE → %s（%.1fs）" % (args.out, time.perf_counter() - t_all), flush=True)


if __name__ == "__main__":
    main()
