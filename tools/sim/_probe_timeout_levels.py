# -*- coding: utf-8 -*-
"""一次性探针：虚拟血量 120 步口径下，找出所有"会龟缩超时"的关卡。

口径：每关取判定 win 最低的 2 套，各跑 3 个 seed（v19/best 冻结 greedy）。
  timeout = 打满 max_steps 仍 done=false
  loss    = 真实进场血量作分母的损血%
龟缩关特征：timeout_rate 高 且 loss 低（没赢也没挨打）。
启示者 = 机制墙（loss 高、本体无限血），单列，不混进龟缩关。
"""
import os, sys, json, statistics
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from env_client import EnvClient
from encode import encode_state, ActionMap
from train_ppo import Policy, act
import torch
import combo_train as ct

SIM = os.path.dirname(os.path.abspath(__file__))
B = os.path.join(SIM, "runs")
PORT = 8817
MAX_STEPS = 120
SEEDS = (92000, 92001, 92002)

pool = json.load(open(os.path.join(B, "_pool_s29ctx_d0.json"), encoding="utf-8"))["runs"]
vd = json.load(open(os.path.join(B, "_ctx_verdict_d0.json"), encoding="utf-8"))["results"]
def winof(r):
    x = r.get("verdict"); return x.get("win", 0) if isinstance(x, dict) else 0
vi = {r["i"]: winof(r) for r in vd}

# 每关按 win 升序，取最低 2 套
bylv = {}
for i, snap in enumerate(pool):
    bylv.setdefault(snap["level"], []).append((vi.get(i, 1.0), i, snap))
picks = {}
for lv, rows in bylv.items():
    rows.sort(key=lambda x: x[0])
    picks[lv] = rows[:2]

print("启动 env %d ..." % PORT, flush=True)
ct.ensure_env(PORT)
env = EnvClient(port=PORT)

m = torch.load(os.path.join(B, "ppo_v19", "best.pt"), map_location="cpu", weights_only=False)
model = Policy(384, "v2"); model.load_state_dict(m["model"]); model.eval()

out = []
for lv in sorted(picks):
    if lv == "恶魔鸭（复仇）":
        continue  # env 无此关
    rec = {"level": lv, "n_timeout": 0, "n_games": 0, "losses": [], "steps": []}
    for win, idx, snap in picks[lv]:
        hp = int(snap.get("hp") or 70)
        mhp = int(snap.get("max_hp") or hp)
        kw = dict(level=lv, hp=1000000, max_hp=1000000,
                  relics=[int(x) for x in (snap.get("relics") or [])],
                  difficulty=int(snap.get("difficulty") or 0),
                  deck_cards=snap.get("deck_cards") or None,
                  deck_ids=[int(x) for x in (snap.get("deck") or [])])
        for seed in SEEDS:
            kw2 = dict(kw); kw2["seed"] = seed
            obs = env.reset(**kw2)
            if not obs.get("ok", True):
                continue
            g = 0
            while not obs.get("done") and g < MAX_STEPS:
                g += 1
                s = encode_state(obs); am = ActionMap(obs)
                ai, _, _ = act(model, s, am.mask, "cpu", greedy=True)
                a = am.action_of(ai)
                if a is None: break
                obs = env.step(a)
            timeout = (not obs.get("done")) and g >= MAX_STEPS
            rec["n_timeout"] += 1 if timeout else 0
            rec["n_games"] += 1
            rec["losses"].append((1000000 - int(obs.get("hp", 1000000))) / max(1, mhp) * 100.0)
            rec["steps"].append(g)
    rec["timeout_rate"] = round(rec["n_timeout"] / max(1, rec["n_games"]), 2)
    rec["loss_mean"] = round(statistics.mean(rec["losses"]), 1) if rec["losses"] else 0.0
    rec["steps_mean"] = round(statistics.mean(rec["steps"]), 0) if rec["steps"] else 0
    out.append(rec)
    print("%-16s 超时 %d/%d (%.0f%%)  损血 %6.1f%%  步数 %5.0f" % (
        lv, rec["n_timeout"], rec["n_games"], rec["timeout_rate"] * 100,
        rec["loss_mean"], rec["steps_mean"]), flush=True)

json.dump({"meta": {"solver": "policy:runs/ppo_v19/best.pt", "max_steps": MAX_STEPS,
                    "seeds": SEEDS, "mode": "virtual_hp"}, "levels": out},
          open(os.path.join(B, "_timeout_levels.json"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=1)
print("DONE → runs/_timeout_levels.json", flush=True)
