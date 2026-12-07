# -*- coding: utf-8 -*-
"""把店长 12-07 通关那局的**真实卡组**单独拿出来打一遍，剥掉局外因素。

对照设计（这是本脚本唯一的价值，别改成别的）
------------------------------------------------
同一关 / 同一进场血 / 同一血上限 / 同一遗物 / 同一难度 / 同一策略，
**只换卡组**：店长那局的快照 vs `decks_g21` 同类别的 AI 卡组池。
于是胜率差、掉血差只能归因到「这副牌本身」，不能赖局外选卡、经济或走位。

数据来源：
  - `battle_records.json` 末尾 13 条（12-07 20:39~21:40）= 每场进战前的 deck(id,count)
  - `telemetry.jsonl` 里同一次 run 的 13 个 battle 事件 = 关卡 key / 进场血 / 上限 / 真人结果

用法：
  python _human_deck_eval.py --policy greedy --games 12 --port 8810
  SIM_OBS_CTX=1 python _human_deck_eval.py --ckpt runs/ppo_v18/best.pt --games 12 --port 8810
"""

import argparse
import io
import json
import os
import re
import statistics
import subprocess
import time
from collections import Counter

from env_client import EnvClient

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
TIERS = ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]
# 12-07 那局 run_end 的最终遗物；为了公平，**两侧都用这一套**（ Bryan 早期战斗拿不到这么多，
# 所以这是「卡组上界」对照；要判遗物贡献另跑 --relics none）
HUMAN_RELICS = [6008, 6022, 6031, 6033, 6041, 6050, 6090, 6081]


def listening(port):
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True,
                             text=True, errors="ignore").stdout
    except OSError:
        return []
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for line in out.splitlines() for m in [pat.search(line)] if m]


def ensure_env(port):
    if listening(port):
        print("复用端口 %d（PID %s）" % (port, listening(port)))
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
            print("新起端口 %d：监听成功=%s" % (port, "监听 成功" in head))
            return
        time.sleep(2)
    raise SystemExit("端口 %d 没起来，看 %s" % (port, logp))


def human_battles():
    bp = os.path.join(os.path.expanduser("~"), "AppData", "Roaming", "Godot",
                      "app_userdata", "卡牌肉鸽", "battle_records.json")
    records = json.load(io.open(bp, encoding="utf-8"))
    # 末尾 13 条正是 12-07 20:39~21:40 那局（前 47 条是旧局）
    recs = [r for r in records if str(r.get("time", "")) >= "2026-12-07 20:39"
            and str(r.get("time", "")) <= "2026-12-07 21:41"]
    tp = os.path.join(os.path.expanduser("~"), "AppData", "Roaming", "Godot",
                      "app_userdata", "卡牌肉鸽", "telemetry.jsonl")
    evs = []
    for line in io.open(tp, encoding="utf-8", errors="ignore"):
        line = line.strip()
        if not line:
            continue
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if isinstance(e.get("ts"), (int, float)) and 1796647049 <= e["ts"] <= 1796650900:
            evs.append(e)
    tel = [e for e in evs if e.get("ev") == "battle"]
    assert len(recs) == len(tel) == 13, (len(recs), len(tel))
    out = []
    for r, t in zip(recs, tel):
        deck = []
        for c in r.get("deck", []):
            deck.extend([int(c["id"])] * int(c.get("count", 1)))
        out.append({
            "level": r["level"], "key": t.get("key"), "tier": TIERS[int(r["tier"])],
            "hp": int(t["hp0"]), "max_hp": int(t["mhp"]),
            "deck": deck, "human_win": bool(r.get("win")),
            "human_hp1": int(r.get("final_hp", 0)),
            "human_turns": int(t.get("turns", 0)),
            "human_dmg_in": int(t.get("dmg_in", 0)),
        })
    return out


def ai_pool():
    return json.load(io.open(os.path.join(SIM, "runs", "decks_g21.json"), encoding="utf-8"))["runs"]


def play(env, policy, tier, level, hp, max_hp, deck_ids, relics, games, rnd,
         solver=None, model=None, device=None, seed0=7777, deck_cards=None):
    wins, losses, steps, deaths = 0, [], [], 0
    from encode import ActionMap, encode_state
    from train_ppo import act
    for k in range(games):
        kw = dict(level=level, seed=seed0 + k * 104729, hp=hp, max_hp=max_hp,
                  relics=relics, difficulty=13)
        if deck_cards is not None:
            kw["deck_cards"] = deck_cards          # 完整卡字典（含 enchant）
        else:
            kw["deck_ids"] = deck_ids
        obs = env.reset(**kw)
        if not obs.get("ok", True):
            print("  reset 失败", obs.get("err"))
            break
        g = 0
        while not obs["done"] and g < 400:
            g += 1
            if solver is not None:
                a = solver.act(obs)
            else:
                s = encode_state(obs)
                am = ActionMap(obs)
                idx, _, _ = act(model, s, am.mask, device, greedy=True)
                a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        win = obs.get("result") == "胜利"
        wins += 1 if win else 0
        deaths += 0 if win else 1
        losses.append((hp - obs["hp"]) / max(1, max_hp) * 100.0)
        steps.append(g)
    n = max(1, games)
    return dict(win=wins / n, loss=statistics.mean(losses) if losses else 0.0,
                steps=statistics.mean(steps) if steps else 0.0, death=deaths)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--policy", default="greedy")
    ap.add_argument("--ckpt", default="")
    ap.add_argument("--games", type=int, default=12)
    ap.add_argument("--port", type=int, default=8810)
    ap.add_argument("--relics", choices=["human", "none"], default="human")
    ap.add_argument("--out", default="runs/_human_deck_eval.json")
    ap.add_argument("--only", default="", help="只跑这些关卡名（逗号分隔）")
    args = ap.parse_args()

    ensure_env(args.port)
    env = EnvClient(port=args.port)

    solver, model, device = None, None, None
    if args.ckpt:
        import torch
        from train_ppo import Policy
        device = torch.device("cpu")
        st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
        model = Policy(int(st.get("hidden", 256)), str(st.get("arch", "v1")))
        model.load_state_dict(st["model"])
        model.to(device).eval()
        print("策略：权重 %s（iter %s，SIM_OBS_CTX=%s）"
              % (args.ckpt, st.get("iter", "?"), os.environ.get("SIM_OBS_CTX", "0")))
    else:
        from solver import load_solver
        solver = load_solver(args.policy, device=None, greedy=True)
        print("策略：规则 %s" % args.policy)

    have = {str(l.get("name")) for l in env.levels()}
    hs = human_battles()
    skipped = [h["level"] for h in hs if h["level"] not in have]
    hs = [h for h in hs if h["level"] in have]
    if skipped:
        print("跳过（模拟关卡表里没有）：" + "、".join(skipped))
    pool = ai_pool()

    # 末战（启示者）用 run_records 里的**完整卡字典**（带附魔）—— battle_records 只存 id，
    # 附魔全丢会让「真人卡组」这一栏失真。
    exact_cards = None
    rrp = os.path.join(os.path.expanduser("~"), "AppData", "Roaming", "Godot",
                       "app_userdata", "卡牌肉鸽", "run_records.json")
    rr = json.load(io.open(rrp, encoding="utf-8"))
    final = [r for r in rr if r.get("time") == "2026-12-07 20:37:29" and r.get("result") == "win"]
    base_cards = {int(c["id"]): c for c in json.load(
        io.open("E:/work/card_rogue/cards.json", encoding="utf-8"))["cards"]}
    if final:
        exact_cards = []
        for c in final[-1]["deck"]:
            d = dict(base_cards[int(c["id"])])       # 逐卡副本，别改原表
            d["enchant"] = str(c.get("e") or "")
            exact_cards.append(d)
        print("末战精确卡组：%d 张，带附魔 %d 张" %
              (len(exact_cards), sum(1 for d in exact_cards if d["enchant"])))
    if args.only:
        want = [x.strip() for x in args.only.split(",") if x.strip()]
        hs = [h for h in hs if h["level"] in want]
    relics = HUMAN_RELICS if args.relics == "human" else []
    print("关卡 %d 个 × 每边 %d 局；两侧同血/同遗物(%s)/同难度13\n" % (len(hs), args.games, args.relics))
    print("%-14s %5s %5s │ %-15s │ %-15s │ %s" %
          ("关卡", "类别", "进场", "真人卡组", "AI 卡组", "真人实测"))
    rows = []
    for h in hs:
        # AI 对照：优先同关卡同类别的快照；没有就同类别随机
        cand = [e for e in pool if e.get("tier") == h["tier"] and e.get("level") == h["level"]]
        if not cand:
            cand = [e for e in pool if e.get("tier") == h["tier"]]
        if not cand:
            cand = [e for e in pool]
        rnd = __import__("random").Random(31337)
        e = rnd.choice(cand)
        ai_deck = [int(x) for x in (e.get("deck") or [])]
        if not ai_deck:
            ai_deck = [8001] * 6 + [8002] * 6 + [8003, 8004]
        use_exact = exact_cards if (h["level"] == "启示者" and exact_cards) else None
        a = play(env, solver, h["tier"], h["level"], h["hp"], h["max_hp"],
                 h["deck"], relics, args.games, rnd, solver, model, device,
                 deck_cards=use_exact)
        b = play(env, solver, h["tier"], h["level"], h["hp"], h["max_hp"],
                 ai_deck, relics, args.games, rnd, solver, model, device)
        row = dict(level=h["level"], tier=h["tier"], hp=h["hp"], max_hp=h["max_hp"],
                   human_deck_n=len(h["deck"]), ai_deck_n=len(ai_deck),
                   human=a, ai=b,
                   real=dict(win=h["human_win"], hp1=h["human_hp1"],
                             turns=h["human_turns"], dmg_in=h["human_dmg_in"]))
        rows.append(row)
        print("%-14s %5s %5d │ %3.0f%% %5.0f%% %4.0f步 │ %3.0f%% %5.0f%% %4.0f步 │ %s %d血 %d回合" %
              (h["level"][:14], h["tier"][:5], h["hp"],
               100 * a["win"], a["loss"], a["steps"],
               100 * b["win"], b["loss"], b["steps"],
               "胜" if h["human_win"] else "负", h["human_hp1"], h["human_turns"]))
    out = os.path.join(SIM, args.out)
    json.dump({"policy": args.policy or args.ckpt, "games": args.games,
               "relics": relics, "rows": rows},
              io.open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("\n结果已写 %s" % out)
    env.close()


if __name__ == "__main__":
    main()
