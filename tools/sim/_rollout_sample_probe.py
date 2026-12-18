# -*- coding: utf-8 -*-
"""多步采样探索探针（2026-12-18 20:00 自驱线，探索性先导，非主判定）。

背景：R3 单步反事实显示「失败局 87.7% 抽检步无论改哪个单步合法动作仍败」→ 失败是过程累积。
问题：换掉「单步替换 + 之后继续 greedy」的做法，直接按策略自己的分布**整段采样**（同 reset kw、
同种子隔离），能否在 greedy 会输的局里采到胜局？若大量存在「greedy 输、采样赢」的轨迹，
说明策略分布里已有可赢路径、argmax 采样方式把它丢了（可蒸馏/可训练信号）；
若几乎没有，说明瓶颈在策略分布本身（需外部探索/表征/奖励），单步与多步探针一致封路。

产出：
  * runs/_rollout_sample_1218/rollouts.jsonl：每次采样一条（tag/k/temp/won/steps/...）
  * runs/_rollout_sample_1218/winners/<tag>_k<k>_t<temp>.npz：采样胜局逐步 (s, mask, idx, actions)
  * runs/_rollout_sample_1218/summary.json

口径：baseline 胜负直接取 R3 采集批（同一 reset kw、同一 greedy 策略 battle_046，确定性）；
采样用 train_ppo.Policy 的 masked softmax / temp 做 Categorical 采样（T=1.0 即 PPO 采样分布）。
"""
import os
os.environ.setdefault("SIM_OBS_CTX", "1")
import argparse
import collections
import hashlib
import json
import random
import sys
import time
from pathlib import Path

import numpy as np
import torch

from env_client import EnvClient
from train_ppo import Policy, NEG
from encode import ActionMap, encode_state, ACTION_DIM, STATE_DIM
from _collect_battle_obs import load_ckpt, sha256_file

TEMP_TAG = {"1.0": "100", "0.7": "070", "1.5": "150", "0.5": "050", "2.0": "200"}


def temp_str(t):
    return ("%g" % t).replace(".", "p")


def load_cells(obs_root):
    bdir = os.path.join(obs_root, "battles")
    metas = []
    for fn in sorted(os.listdir(bdir)):
        if not fn.endswith(".jsonl"):
            continue
        with open(os.path.join(bdir, fn), encoding="utf-8") as f:
            m = json.loads(f.readline())
        if m.get("kind") != "battle_meta":
            continue
        metas.append(m)
    return metas


def load_cells_from_eval(eval_json, decks_path, hp_default=71):
    """从 `_eval_battle_ckpt.py` 的 rows 重建 cells（同 tag/level/tier/seed/kw 构造口径）。"""
    from deck_pool import DeckPool
    d = json.load(open(eval_json, encoding="utf-8"))
    pool = DeckPool.load(decks_path) if decks_path else None
    out = []
    for r in d["rows"]:
        lv, tier, seed = r["level"], r["tier"], int(r["seed"])
        kw = dict(level=lv, seed=seed, difficulty=int(d.get("difficulty", 13)))
        if pool is not None:
            rnd = random.Random(seed)
            e = pool.sample(tier, rnd, near=True)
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
        kw.setdefault("hp", hp_default)
        out.append({"tag": r["tag"], "level": lv, "tier": tier, "seed": seed,
                    "won": bool(r["won"]), "replay_kw": kw})
    return out


def sample_action(model, s, mask, temp, rng):
    """按 masked softmax(logits / temp) 采样；返回 (idx, logprob, entropy)。"""
    x = torch.from_numpy(s).unsqueeze(0)
    logits, _v = model(x)
    lg = logits[0].masked_fill(~torch.from_numpy(mask), NEG) / float(temp)
    logp = torch.log_softmax(lg, dim=-1)
    p = torch.exp(logp)
    u = float(rng.random())
    cdf = 0.0
    pick = -1
    for i in range(len(p)):
        if float(mask[i]):
            cdf += float(p[i])
            if u <= cdf:
                pick = i
                break
    if pick < 0:
        pick = int(torch.argmax(lg))
    ent = float(-(p * logp * torch.from_numpy(mask)).sum())
    return pick, float(logp[pick]), ent


@torch.no_grad()
def run_sampled(env, kw, model, temp, rng, max_steps=1200, keep=False):
    obs = env.reset(**kw)
    i = 0
    ss, mm, aa, acts, lps, ents = [], [], [], [], [], []
    while not obs.get("done") and i < max_steps:
        actions = obs.get("actions") or []
        if not actions:
            break
        s = encode_state(obs)
        am = ActionMap(obs)
        idx, lp, ent = sample_action(model, s, am.mask, temp, rng)
        a = am.action_of(idx)
        if a is None:
            break
        if keep:
            ss.append(s)
            mm.append(am.mask)
            aa.append(idx)
            acts.append(list(a))
            lps.append(lp)
            ents.append(ent)
        obs = env.step(list(a))
        i += 1
    won = obs.get("result") == "胜利"
    out = {"won": won, "result": obs.get("result"), "reason": obs.get("reason"), "steps": i,
           "final": {"turn": obs.get("turn"), "hp": obs.get("hp"), "hp_opp": obs.get("hp_opp")}}
    if keep:
        out["traj"] = {"s": np.asarray(ss, dtype=np.float32), "mask": np.asarray(mm, dtype=np.bool_),
                       "idx": np.asarray(aa, dtype=np.int32), "actions": acts,
                       "logp": np.asarray(lps, dtype=np.float32), "ent": np.asarray(ents, dtype=np.float32)}
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8877)
    ap.add_argument("--ckpt", default="runs/codex_s7_seg5_from114/battle_046.pt")
    ap.add_argument("--obs", default="runs/battle_obs_cf_1218_r3")
    ap.add_argument("--from-eval-json", default="", help="非空时用该评估 JSON 的 rows 作为 cells（需 --decks）")
    ap.add_argument("--decks", default="runs/_pool_big_d13.json")
    ap.add_argument("--out", default="runs/_rollout_sample_1218")
    ap.add_argument("--k", type=int, default=8, help="每个目标局采样轨迹数")
    ap.add_argument("--temps", default="1.0", help="逗号分隔温度")
    ap.add_argument("--only", default="lost", choices=["lost", "won", "all"],
                    help="针对 greedy 输/赢/全部 的局做采样")
    ap.add_argument("--limit", type=int, default=0, help=">0 时只取前 N 个目标局（试点）")
    ap.add_argument("--seed", type=int, default=20261218)
    args = ap.parse_args()

    outdir = Path(args.out)
    outdir.mkdir(parents=True, exist_ok=True)
    wdir = outdir / "winners"
    wdir.mkdir(exist_ok=True)
    rpath = outdir / "rollouts.jsonl"

    device = torch.device("cpu")
    model, st = load_ckpt(args.ckpt, device)
    modes = [x.strip() for x in args.temps.split(",") if x.strip()]
    temps = [float(x) for x in modes]
    metas = load_cells(args.obs) if not args.from_eval_json else load_cells_from_eval(args.from_eval_json, args.decks)
    if args.only == "lost":
        targets = [m for m in metas if not m["won"]]
    elif args.only == "won":
        targets = [m for m in metas if m["won"]]
    else:
        targets = list(metas)
    if args.limit > 0:
        targets = targets[:args.limit]
    print("states=%d ckpt=%s sha=%s" % (STATE_DIM, args.ckpt, sha256_file(args.ckpt)), flush=True)
    print("targets=%d (only=%s of %d) k=%d temps=%s" % (len(targets), args.only, len(metas), args.k, temps),
          flush=True)

    env = EnvClient(port=args.port)
    t0 = time.time()
    rng = random.Random(args.seed)
    rows = []
    f = open(rpath, "w", encoding="utf-8")
    done_n = 0
    for m in targets:
        tag = m["tag"]
        kw = m["replay_kw"]
        for ti, temp in enumerate(temps):
            for k in range(args.k):
                r = run_sampled(env, kw, model, temp, rng, keep=True)
                rec = {"tag": tag, "level": m["level"], "tier": m["tier"], "seed": m["seed"],
                       "greedy_won": bool(m["won"]), "k": k, "temp": temp,
                       "won": r["won"], "steps": r["steps"], "result": r["result"],
                       "reason": r["reason"], "final": r["final"]}
                tr = r["traj"]
                rec["ent_mean"] = float(tr["ent"].mean()) if len(tr["ent"]) else 0.0
                if r["won"]:
                    p = wdir / ("%s_k%02d_t%s.npz" % (tag, k, temp_str(temp)))
                    np.savez_compressed(p, s=tr["s"], mask=tr["mask"], idx=tr["idx"],
                                        logp=tr["logp"], ent=tr["ent"])
                    rec["traj_file"] = p.name
                    rec["traj_n"] = int(len(tr["idx"]))
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
                f.flush()
                rows.append(rec)
        done_n += 1
        tg = [r for r in rows if r["tag"] == tag]
        if done_n % 5 == 0 or done_n == len(targets):
            wins = sum(1 for r in rows if r["won"])
            print("[%d/%d] %s greedy_won=%s sampled_won=%d/%d elapsed=%.1fs" % (
                done_n, len(targets), tag, m["won"], sum(1 for r in tg if r["won"]), len(tg),
                time.time() - t0), flush=True)
    f.close()
    env.close()

    by_t = collections.OrderedDict()
    for temp in temps:
        sub = [r for r in rows if r["temp"] == temp]
        if not sub:
            continue
        tags = sorted(set(r["tag"] for r in sub))
        gl = [t for t in tags if not next(r for r in sub if r["tag"] == t)["greedy_won"]]
        gtags = [t for t in tags if next(r for r in sub if r["tag"] == t)["greedy_won"]]
        lost_rows = [r for r in sub if not r["greedy_won"]]
        won_rows = [r for r in sub if r["greedy_won"]]
        lost_tag_wins = sorted(set(r["tag"] for r in lost_rows if r["won"]))
        won_tag_wins = sorted(set(r["tag"] for r in won_rows if r["won"]))
        by_t[str(temp)] = {
            "rollouts": len(sub), "wins": sum(1 for r in sub if r["won"]),
            "greedy_lost_rollouts": len(lost_rows), "greedy_lost_games": len(gl),
            "sampled_wins_on_greedy_lost": sum(1 for r in lost_rows if r["won"]),
            "greedy_lost_games_with_any_win": len(lost_tag_wins),
            "greedy_lost_games_with_win_tags": lost_tag_wins,
            "greedy_won_rollouts": len(won_rows), "greedy_won_games": len(gtags),
            "greedy_won_games_still_win_any": len(won_tag_wins),
            "mean_steps": round(sum(r["steps"] for r in sub) / max(1, len(sub)), 2),
            "mean_ent": round(sum(r["ent_mean"] for r in sub) / max(1, len(sub)), 3),
        }
    summary = {
        "created_at": time.strftime("%Y-%m-%d %H:%M:%S"), "ckpt": args.ckpt,
        "ckpt_sha256": sha256_file(args.ckpt), "obs": args.obs, "only": args.only,
        "k": args.k, "temps": temps, "seed": args.seed, "state_dim": STATE_DIM,
        "targets": len(targets), "elapsed_sec": round(time.time() - t0, 1), "by_temp": by_t,
        "rows": len(rows),
    }
    with open(outdir / "summary.json", "w", encoding="utf-8") as sf:
        json.dump(summary, sf, ensure_ascii=False, indent=1)
    print(json.dumps(by_t, ensure_ascii=False, indent=1))
    print("ROLLOUT_PROBE_DONE rows=%d elapsed=%.1fs out=%s" % (len(rows), time.time() - t0, outdir))


if __name__ == "__main__":
    main()
