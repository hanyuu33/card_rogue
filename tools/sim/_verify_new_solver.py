# -*- coding: utf-8 -*-
"""新战斗器适配局外判定验证：同一批快照，旧裁判 v19/best vs 新战斗器 new_solver.pt。

判定口径与 eval_ctx_decks.py 逐字一致（真实血量、400 步、result=="胜利"），
只换 --solver。输出对比：全池 tier 均胜率 + 19 个龟缩关的胜负变化。
"""
import os, sys, json, statistics
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from env_client import EnvClient
from solver import load_solver
import combo_train as ct

B = os.path.join(os.path.dirname(os.path.abspath(__file__)), "runs")
PORT = 8812  # 判定端口；8813 占用（巡检线），不动
GAMES = 12
NEW = os.path.join(B, "_ckpt_timeout_all", "new_solver.pt")
OLD = "runs/ppo_v19/best.pt"

pool = json.load(open(os.path.join(B, "_pool_s29ctx_d0.json"), encoding="utf-8"))["runs"]
old = json.load(open(os.path.join(B, "_ctx_verdict_d0.json"), encoding="utf-8"))["results"]
oldwin = {r["i"]: (r["verdict"]["win"], r["verdict"]["loss"]) for r in old}
tl = json.load(open(os.path.join(B, "_timeout_levels.json"), encoding="utf-8"))["levels"]
goal_lv = {r["level"] for r in tl if r["timeout_rate"] >= 0.33 and r["loss_mean"] < 30}

print("启动 env %d ..." % PORT, flush=True)
ct.ensure_env(PORT)
env = EnvClient(port=PORT)

def judge(spec):
    solver = load_solver(spec, device="cpu", greedy=True)
    res = {}
    for i, snap in enumerate(pool):
        if snap["level"] == "恶魔鸭（复仇）":
            continue
        hp = int(snap.get("hp") or 70); mhp = int(snap.get("max_hp") or hp)
        kw = dict(level=snap["level"], seed=92000 + i * 7919, hp=hp,
                  max_hp=mhp, relics=[int(x) for x in (snap.get("relics") or [])],
                  difficulty=int(snap.get("difficulty") or 0),
                  deck_cards=snap.get("deck_cards") or None,
                  deck_ids=[int(x) for x in (snap.get("deck") or [])])
        solver.reset(); obs = env.reset(**kw)
        wins, losses = 0, []
        for k in range(GAMES):
            solver.reset(); obs = env.reset(**dict(kw, seed=kw["seed"] + k * 104729))
            if not obs.get("ok", True):
                losses.append(100.0); continue
            g = 0
            while not obs.get("done") and g < 400:
                g += 1; a = solver.act(obs)
                if a is None: break
                obs = env.step(a)
            wins += 1 if obs.get("result") == "胜利" else 0
            losses.append((hp - int(obs.get("hp", hp))) / max(1, mhp) * 100.0)
        res[i] = {"win": wins / GAMES, "loss": statistics.mean(losses)}
    return res

print("=== 旧裁判 v19/best（读缓存）===", flush=True)
print("=== 新战斗器判定中 %d 套 × %d 局 ===" % (len(pool), GAMES), flush=True)
new = judge("policy:" + NEW)
json.dump({"meta": {"solver": "policy:" + NEW, "games": GAMES, "port": PORT},
           "results": [{"i": i, "level": pool[i]["level"], "tier": pool[i]["tier"],
                        "verdict": new[i]} for i in sorted(new)]},
          open(os.path.join(B, "_ctx_verdict_new.json"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=1)

# 对比
from collections import defaultdict
dold, dnew = defaultdict(list), defaultdict(list)
for i in new:
    if i not in oldwin: continue
    dold[pool[i]["tier"]].append(oldwin[i][0]); dnew[pool[i]["tier"]].append(new[i]["win"])
print("\n=== tier 均胜率（旧 → 新）===")
for t in sorted(dold):
    print("  %-8s %.3f → %.3f  (Δ%+.3f, n=%d)" % (
        t, statistics.mean(dold[t]), statistics.mean(dnew[t]),
        statistics.mean(dnew[t]) - statistics.mean(dold[t]), len(dold[t])))
go = [i for i in new if pool[i]["level"] in goal_lv and i in oldwin]
print("\n=== 19 龟缩关（n=%d）===" % len(go))
print("  旧均胜率 %.3f → 新均胜率 %.3f" % (
    statistics.mean(oldwin[i][0] for i in go), statistics.mean(new[i]["win"] for i in go)))
up = sum(1 for i in go if new[i]["win"] > oldwin[i][0] + 1e-6)
dn = sum(1 for i in go if new[i]["win"] < oldwin[i][0] - 1e-6)
print("  提升 %d / 退化 %d / 持平 %d" % (up, dn, len(go) - up - dn))
for lv in sorted(goal_lv):
    ids = [i for i in go if pool[i]["level"] == lv]
    if ids:
        print("  %-16s %.2f → %.2f" % (lv, statistics.mean(oldwin[i][0] for i in ids),
                                        statistics.mean(new[i]["win"] for i in ids)))
print("DONE → runs/_ctx_verdict_new.json", flush=True)
