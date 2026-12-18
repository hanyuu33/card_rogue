# -*- coding: utf-8 -*-
"""单场战斗 outcome-PPO（2026-12-18 22:00 自驱线，探索性先导，非整局主判定）。

预注册口径见 `tools/sim/_outcome_ppo_1218_design.md`（跑之前写定）：
  * 训练 cells = `runs/_eval_r5_base_882.json` 的 215 局（43 关 x 5 局，seed0=882000000）；
  * 每 iter 用当前策略在每 cell 上采样 1 条 rollout（T=1.0，masked softmax）；
  * 回报：终局二值（胜=1，其余=0）；A_t = R - V_old(s_t)，批内标准化；
  * PPO：clip 0.2 / epochs 2 / minibatch 1024 / lr 1e-4 / vf 0.5 / ent 0.01；
  * 预注册预算 iters=12；每个 iter 末存 `ckpt_iterNN.pt`；
  * 候选选择与留出评估在训练外另跑（882 训练面板选 ckpt → 留出 886/888/890 单次）。

用法（先起 env_server.gd 8877，SIM_OBS_CTX=1 SIM_INTEL=1）：
  python tools/sim/_outcome_ppo_train.py --port 8877 --iters 12 --out runs/_outcome_ppo_1218
"""
import os
os.environ.setdefault("SIM_OBS_CTX", "1")
import argparse
import json
import sys
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

from env_client import EnvClient
from train_ppo import Policy, NEG
from encode import ActionMap, encode_state, ACTION_DIM, STATE_DIM
from _collect_battle_obs import load_ckpt as load_policy, sha256_file
from _rollout_sample_probe import load_cells_from_eval


def masked_log_softmax(logits, mask):
    return F.log_softmax(logits.masked_fill(~mask, NEG), dim=-1)


@torch.no_grad()
def collect_iter(env, cells, model, gen, temp=1.0, max_steps=1200, reward_mode="win"):
    """每 cell 1 条 on-policy 采样（T=temp）；返回扁平 (S,M,A,LP,V,ADV,RET) 与统计。

    reward_mode:
      "win"（默认，与 22:00 先导完全一致）：R = 1.0 if won else 0.0
      "hp"（23:xx HP-aware 预注册）：R = won ? 0.5 + 0.5*hp_frac : 0.0，
           hp_frac = clip(final_hp / max_hp, 0, 1)（胜局剩余血量占上限比例）
    """
    S, M, A, LP, V = [], [], [], [], []
    spans = []  # (start, end, R)
    wins = 0
    lens = []
    v_vals = []
    ent_vals = []
    hp_fracs = []  # 胜局（或全部）终局 hp_frac，仅作诊断
    score_sum = 0.0
    for m in cells:
        obs = env.reset(**m["replay_kw"])
        start = len(A)
        i = 0
        while not obs.get("done") and i < max_steps:
            actions = obs.get("actions") or []
            if not actions:
                break
            s = encode_state(obs)
            am = ActionMap(obs)
            mk = torch.from_numpy(am.mask).unsqueeze(0)
            logits, v = model(torch.from_numpy(s).unsqueeze(0))
            lg = logits.masked_fill(~mk, NEG)
            lp = F.log_softmax(lg / float(temp), dim=-1)[0]
            p = lp.exp()
            idx = int(torch.multinomial(p, 1, generator=gen).item())
            a = am.action_of(idx)
            if a is None:
                break
            with torch.no_grad():
                ent = float(-(p * lp * mk[0]).sum().item())
            S.append(s)
            M.append(am.mask)
            A.append(idx)
            LP.append(float(lp[idx].item()))
            V.append(float(v[0].item()))
            v_vals.append(float(v[0].item()))
            ent_vals.append(ent)
            obs = env.step(list(a))
            i += 1
        won = obs.get("result") == "胜利"
        wins += 1 if won else 0
        lens.append(i)
        maxhp = float(obs.get("max_hp") or m["replay_kw"].get("max_hp") or 0.0)
        hp = float(obs.get("hp") or 0.0)
        hpf = max(0.0, min(1.0, hp / maxhp)) if maxhp > 0 else 0.0
        if reward_mode == "hp":
            r = (0.5 + 0.5 * hpf) if won else 0.0
        else:
            r = 1.0 if won else 0.0
        if won:
            hp_fracs.append(hpf)
        score_sum += r
        spans.append((start, len(A), r))

    n = len(A)
    S = np.asarray(S, dtype=np.float32).reshape(n, STATE_DIM)
    M = np.asarray(M, dtype=np.bool_).reshape(n, ACTION_DIM)
    A = np.asarray(A, dtype=np.int64)
    LP = np.asarray(LP, dtype=np.float32)
    V = np.asarray(V, dtype=np.float32)
    ADV = np.zeros(n, dtype=np.float32)
    RET = np.zeros(n, dtype=np.float32)
    for a0, b0, r in spans:
        RET[a0:b0] = r
        ADV[a0:b0] = r - V[a0:b0]
    st = {
        "rollout_wins": wins, "rollout_n": len(cells), "steps": int(n),
        "rollout_score": round(score_sum / max(1, len(cells)), 4),
        "rollout_won_hp_frac": round(float(np.mean(hp_fracs)) if hp_fracs else 0.0, 4),
        "mean_len": round(float(np.mean(lens)) if lens else 0.0, 2),
        "mean_v": round(float(np.mean(v_vals)) if v_vals else 0.0, 4),
        "mean_ent": round(float(np.mean(ent_vals)) if ent_vals else 0.0, 4),
        "mean_ret": round(float(np.mean(RET)) if n else 0.0, 4),
        "mean_adv": round(float(np.mean(ADV)) if n else 0.0, 4),
    }
    return (S, M, A, LP, ADV, RET), st


def ppo_update(model, data, opt, args, rng):
    S, M, A, LP, ADV, RET = data
    n = len(A)
    adv = ADV.astype(np.float32).copy()
    adv = (adv - float(adv.mean())) / (float(adv.std()) + 1e-8)
    acc = {"pg": 0.0, "v": 0.0, "ent": 0.0, "kl": 0.0, "clipfrac": 0.0, "nb": 0}
    kmax = None
    for ep in range(args.epochs):
        perm = rng.permutation(n)
        kls = []
        for i0 in range(0, n, args.bs):
            idx = perm[i0:i0 + args.bs]
            s = torch.from_numpy(S[idx])
            mk = torch.from_numpy(M[idx])
            a = torch.from_numpy(A[idx])
            old_lp = torch.from_numpy(LP[idx])
            advb = torch.from_numpy(adv[idx])
            ret = torch.from_numpy(RET[idx])
            logits, v = model(s)
            lps = masked_log_softmax(logits, mk)
            new_lp = lps.gather(1, a.unsqueeze(1)).squeeze(1)
            ratio = torch.exp(new_lp - old_lp)
            s1 = ratio * advb
            s2 = torch.clamp(ratio, 1.0 - args.clip, 1.0 + args.clip) * advb
            pg = -torch.min(s1, s2).mean()
            p = lps.exp()
            ent = -(p * lps * mk).sum(-1).mean()
            vloss = 0.5 * ((v - ret) ** 2).mean()
            loss = pg + args.vf * vloss - args.ent * ent
            with torch.no_grad():
                kl = float((old_lp - new_lp).mean().item())
                cf = float(((ratio - 1.0).abs() > args.clip).float().mean().item())
            opt.zero_grad()
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 0.5)
            opt.step()
            acc["pg"] += float(pg.item())
            acc["v"] += float(vloss.item())
            acc["ent"] += float(ent.item())
            acc["kl"] += kl
            acc["clipfrac"] += cf
            acc["nb"] += 1
            kls.append(kl)
        mk_kl = float(np.mean(kls)) if kls else 0.0
        kmax = mk_kl if kmax is None else max(kmax, mk_kl)
        acc["ep%d_kl" % (ep + 1)] = round(mk_kl, 5)
        if args.target_kl > 0 and mk_kl > args.target_kl:
            acc["early_stop_epoch"] = ep + 1
            break
    nb = max(1, acc["nb"])
    return {
        "pg_loss": round(acc["pg"] / nb, 5), "v_loss": round(acc["v"] / nb, 5),
        "ent": round(acc["ent"] / nb, 5), "approx_kl": round(acc["kl"] / nb, 6),
        "clipfrac": round(acc["clipfrac"] / nb, 4), "nb_updates": acc["nb"],
        "kl_max_epoch": None if kmax is None else round(kmax, 5),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8877)
    ap.add_argument("--base", default="runs/codex_s7_seg5_from114/battle_046.pt")
    ap.add_argument("--cells-from", default="runs/_eval_r5_base_882.json")
    ap.add_argument("--decks", default="runs/_pool_big_d13.json")
    ap.add_argument("--out", default="runs/_outcome_ppo_1218")
    ap.add_argument("--iters", type=int, default=12)
    ap.add_argument("--epochs", type=int, default=2)
    ap.add_argument("--bs", type=int, default=1024)
    ap.add_argument("--lr", type=float, default=1e-4)
    ap.add_argument("--clip", type=float, default=0.2)
    ap.add_argument("--vf", type=float, default=0.5)
    ap.add_argument("--ent", type=float, default=0.01)
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--reward", default="win", choices=["win", "hp"],
                    help="win=终局二值（22:00 先导默认）；hp=胜局按剩余血量比例 0.5+0.5*hp_frac")
    ap.add_argument("--target-kl", type=float, default=0.05)
    ap.add_argument("--max-steps", type=int, default=1200)
    ap.add_argument("--stop-win", type=float, default=0.45,
                    help="训练 rollout 胜率 <= 该值连续 2 轮则提前停（预注册停规则）")
    ap.add_argument("--seed", type=int, default=20261218)
    ap.add_argument("--torch-threads", type=int, default=4)
    args = ap.parse_args()

    torch.set_num_threads(max(1, args.torch_threads))
    torch.manual_seed(args.seed)
    rng = np.random.RandomState(args.seed)
    gen = torch.Generator()
    gen.manual_seed(args.seed)

    outdir = Path(args.out)
    outdir.mkdir(parents=True, exist_ok=True)
    cells = load_cells_from_eval(args.cells_from, args.decks)
    print("cells=%d state_dim=%d action_dim=%d base=%s sha=%s" % (
        len(cells), STATE_DIM, ACTION_DIM, args.base, sha256_file(args.base)), flush=True)

    model, _st = load_policy(args.base, torch.device("cpu"))
    arch = str(_st.get("arch", "v1"))
    hidden = int(_st.get("hidden", 256))
    opt = torch.optim.Adam(model.parameters(), lr=args.lr)
    env = EnvClient(port=args.port)

    logf = open(outdir / "train_log.jsonl", "w", encoding="utf-8")
    summary = {
        "created_at": time.strftime("%Y-%m-%d %H:%M:%S"), "base": args.base,
        "base_sha256": sha256_file(args.base), "arch": arch, "hidden": hidden,
        "cells_from": args.cells_from, "cells": len(cells), "cells_won": sum(1 for c in cells if c["won"]),
        "state_dim": STATE_DIM, "action_dim": ACTION_DIM,
        "args": {k: v for k, v in vars(args).items()},
        "iters": [],
    }
    t_start = time.time()
    low_win_streak = 0
    stop_reason = "budget"
    for it in range(1, args.iters + 1):
        t0 = time.time()
        data, cst = collect_iter(env, cells, model, gen, temp=args.temp, max_steps=args.max_steps,
                                 reward_mode=args.reward)
        t_collect = time.time() - t0
        model.train()
        ust = ppo_update(model, data, opt, args, rng)
        model.eval()
        t_total = time.time() - t0
        ck = str(outdir / ("ckpt_iter%02d.pt" % it))
        torch.save({"model": model.state_dict(), "iter": it, "arch": arch, "hidden": hidden}, ck)
        rec = {"iter": it, **cst, **ust, "t_collect_s": round(t_collect, 1),
               "t_total_s": round(t_total, 1), "ckpt": ck, "ckpt_sha256": sha256_file(ck),
               "elapsed_s": round(time.time() - t_start, 1)}
        summary["iters"].append(rec)
        logf.write(json.dumps(rec, ensure_ascii=False) + "\n")
        logf.flush()
        print("iter=%02d train_won=%d/%d (%.1f%%) score=%.4f wonhpf=%.3f len=%.1f ent=%.3f kl=%.5f clip=%.3f "
              "pg=%.4f v=%.4f steps=%d t=%.0fs" % (
                  it, cst["rollout_wins"], cst["rollout_n"],
                  100.0 * cst["rollout_wins"] / max(1, cst["rollout_n"]),
                  cst["rollout_score"], cst["rollout_won_hp_frac"],
                  cst["mean_len"], cst["mean_ent"], ust["approx_kl"], ust["clipfrac"],
                  ust["pg_loss"], ust["v_loss"], cst["steps"], t_total), flush=True)

        wr = cst["rollout_wins"] / max(1, cst["rollout_n"])
        low_win_streak = low_win_streak + 1 if wr <= args.stop_win else 0
        if low_win_streak >= 2:
            stop_reason = "rollout_win<=%.2f x2 at iter %d" % (args.stop_win, it)
            break
        if ust["kl_max_epoch"] is not None and ust["kl_max_epoch"] > 0.05 and it >= 2:
            prev = summary["iters"][-2]["kl_max_epoch"] if len(summary["iters"]) >= 2 else 0.0
            if prev is not None and prev > 0.05:
                stop_reason = "approx_kl>0.05 two iters at iter %d" % it
                break

    env.close()
    logf.close()
    summary["stop_reason"] = stop_reason
    summary["elapsed_s"] = round(time.time() - t_start, 1)
    with open(outdir / "summary.json", "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=1)
    print("OUTCOME_PPO_DONE iters=%d stop=%s elapsed=%.0fs out=%s" % (
        len(summary["iters"]), stop_reason, time.time() - t_start, args.out), flush=True)


if __name__ == "__main__":
    main()
