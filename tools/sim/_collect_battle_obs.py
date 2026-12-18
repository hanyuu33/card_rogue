# -*- coding: utf-8 -*-
"""战斗内决策轨迹采集 + 同决策点反事实分支探针（2026-12-18 自驱线）。

目的：补齐 12-12 轨迹库存缺的两样东西——
  (1) 每个战斗决策步的**完整观测**（obs 原样落盘）；
  (2) 引擎枚举的**有序合法动作集**与「槽位->牌/目标」映射（obs["hand"] / obs["board"] / obs["actions"]）。

口径：
  * 真实卡组：DeckPool.load(--decks).sample(tier, rnd, near=True)，与 _probe_greedy_v3.py 同源；
  * 策略：train_ppo.Policy + encode.ActionMap，greedy=True（确定性）；
  * 反事实：同一 reset 参数（level/seed/hp/deck/relics/diff）重放前缀，前缀 obs 必须逐字节相等，
    在分支步改走另一条合法动作，余下仍用同一策略；记录「原败/分支胜」对当反例候选。
  * 种子隔离：--seed0 默认 880000000，步长 1009，不与训练/评估种子族（55xxx / 1210xx / 500xxx）重叠。

运行：先起 env_server.gd（见 _probe_power_signal.py 的 ensure_env），本脚本只连端口。
"""
import os
os.environ.setdefault("SIM_OBS_CTX", "1")
import argparse
import hashlib
import json
import random
import subprocess
import sys
import time
from pathlib import Path

import torch

from env_client import EnvClient
from train_ppo import Policy, act as ppo_act
from encode import ActionMap, encode_state
from deck_pool import DeckPool

LEVELS = ["量产铁砧", "重锤阵线", "量产流水线", "喷气突袭", "废料场",
          "寒冰防线", "亡灵军团", "百眼动员", "太阳熔炉", "计量工坊"]


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def canon(o):
    return json.dumps(o, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def obs_digest(obs):
    return hashlib.sha256(canon(obs).encode("utf-8")).hexdigest()[:16]


def load_ckpt(path, device):
    st = torch.load(path, map_location="cpu", weights_only=False)
    m = Policy(int(st.get("hidden", 256)), str(st.get("arch", "v1")))
    sd = dict(st["model"])
    first = m.body[0]
    w = sd.get("body.0.weight")
    if w is not None and w.shape[1] < first.weight.shape[1]:
        pad = first.weight.shape[1] - w.shape[1]
        sd["body.0.weight"] = torch.cat([w, torch.zeros(w.shape[0], pad)], dim=1)
    m.load_state_dict(sd)
    return m.to(device).eval(), st


def _cell_map(obs):
    m = {}
    for b in (obs.get("board") or []):
        try:
            cell = int(b.get("r", 0)) * 3 + int(b.get("c", 0))
        except Exception:
            continue
        m[cell] = b
    return m


def _unit(b, cell=None):
    if not b:
        return None
    d = {"id": b.get("id"), "name": b.get("name"), "hp": b.get("hp"), "max_hp": b.get("max_hp"),
         "own": b.get("own")}
    if cell is not None:
        d["cell"] = cell
        d["r"] = b.get("r")
        d["c"] = b.get("c")
    return d


def describe_action(obs, a):
    """把动作三元组翻成可读的「牌/目标」映射（只读 obs，不改行为）。

    格子编号 = r*3 + c（同 encode.py:207 `N_CELLS=18`）；board 是占用格的单位列表。
    """
    hand = obs.get("hand") or []
    cmap = _cell_map(obs)
    kind = a[0] if a else ""
    x = int(a[1]) if len(a) > 1 else 0
    y = int(a[2]) if len(a) > 2 else 0
    d = {"kind": kind, "x": x, "y": y}
    if kind in ("play", "spell", "effect"):
        if 0 <= x < len(hand):
            h = hand[x]
            d["card"] = {"slot": x, "id": h.get("id"), "name": h.get("name"),
                         "cost": h.get("cost"), "kind": h.get("kind")}
        if kind in ("play", "spell"):
            d["target"] = _unit(cmap.get(y), y)
    elif kind in ("attack", "move"):
        d["attacker"] = _unit(cmap.get(x), x)
        d["target"] = _unit(cmap.get(y), y)
    return d


def choose(model, obs, device):
    """返回 (动作三元组 list 或 None, 合法动作数)。"""
    s = encode_state(obs)
    am = ActionMap(obs)
    idx, _, _ = ppo_act(model, s, am.mask, device, greedy=True)
    a = am.action_of(idx)
    return (list(a) if a is not None else None), len(obs.get("actions") or [])


def run_episode(env, kw, model, device, branch=None, collect=True, max_steps=1200):
    """branch = {"step": int, "action": list}：到该步改走 action，前缀必须一致。"""
    obs = env.reset(**kw)
    steps = []
    i = 0
    branch_digest = None
    while not obs.get("done") and i < max_steps:
        actions = obs.get("actions") or []
        if not actions:
            break
        a, _n = choose(model, obs, device)
        if a is None:
            break
        chosen = a
        if branch is not None and i == branch["step"]:
            branch_digest = obs_digest(obs)
            chosen = list(branch["action"])
        if collect:
            rec = {"i": i, "obs_digest": obs_digest(obs), "actions": actions,
                   "chosen": chosen, "policy_action": a, "obs": obs}
            steps.append(rec)
        obs = env.step(chosen)
        i += 1
    out = {
        "result": obs.get("result"),
        "reason": obs.get("reason"),
        "steps": i,
        "won": obs.get("result") == "胜利",
        "final": {"turn": obs.get("turn"), "hp": obs.get("hp"), "hp_opp": obs.get("hp_opp")},
    }
    if collect:
        out["records"] = steps
    if branch is not None:
        out["branch_obs_digest"] = branch_digest
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8877)
    ap.add_argument("--ckpt", default="runs/codex_s7_seg5_from114/battle_046.pt")
    ap.add_argument("--decks", default="runs/_pool_big_d13.json")
    ap.add_argument("--out", default="runs/battle_obs_cf_1218")
    ap.add_argument("--levels", default="量产铁砧,重锤阵线,量产流水线")
    ap.add_argument("--games", type=int, default=2, help="每关局数")
    ap.add_argument("--hp", type=int, default=71)
    ap.add_argument("--diff", type=int, default=13)
    ap.add_argument("--seed0", type=int, default=880000000)
    ap.add_argument("--branch-trials", type=int, default=2)
    ap.add_argument("--branch-trials-won", type=int, default=0,
                    help="对胜利局也做控制分支（测单步替换对已胜局的破坏率）")
    ap.add_argument("--alt-sweep", type=int, default=0,
                    help="每个分支步额外跑遍该步全部合法替代动作，记 alt_total/alt_win_count")
    args = ap.parse_args()

    outdir = Path(args.out)
    outdir.mkdir(parents=True, exist_ok=True)
    bdir = outdir / "battles"
    bdir.mkdir(exist_ok=True)

    device = torch.device("cpu")
    env = EnvClient(port=args.port)
    lr = env.levels()
    tier_of = {str(l["name"]): str(l.get("tier_name", "")) for l in lr if isinstance(l, dict)}
    avail = set(tier_of)
    avail_all = sorted(avail)
    if args.levels.strip().lower() == "all":
        levels = avail_all
    else:
        levels = [x.strip() for x in args.levels.split(",") if x.strip() and x.strip() in avail]
    pool = DeckPool.load(args.decks) if args.decks else None
    model, st = load_ckpt(args.ckpt, device)

    try:
        head = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True,
                              timeout=20).stdout.strip()
    except Exception:
        head = ""
    meta = {
        "created_at": time.strftime("%Y-%m-%d %H:%M:%S"),
        "git_head": head,
        "python": sys.version.split()[0],
        "ckpt": args.ckpt,
        "ckpt_sha256": sha256_file(args.ckpt),
        "ckpt_arch": str(st.get("arch")), "ckpt_hidden": st.get("hidden"), "ckpt_iter": st.get("iter"),
        "decks": args.decks,
        "decks_sha256": sha256_file(args.decks) if args.decks and os.path.exists(args.decks) else "",
        "diff": args.diff, "hp": args.hp, "seed0": args.seed0, "seed_stride": 1009,
        "levels": levels, "games_per_level": args.games,
        "policy": "train_ppo.Policy greedy (ActionMap)",
    }
    (outdir / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")

    branches_path = outdir / "branches.jsonl"
    if branches_path.exists():
        branches_path.unlink()
    bf = open(branches_path, "a", encoding="utf-8")

    total = cf_hits = 0
    idx = 0
    for lv in levels:
        tier = tier_of[lv]
        for gi in range(args.games):
            seed = args.seed0 + idx * 1009
            idx += 1
            rnd = random.Random(seed)
            kw = dict(level=lv, seed=seed, difficulty=args.diff)
            hp0 = maxhp = args.hp
            e = pool.sample(tier, rnd, near=True) if pool is not None else None
            if e:
                if e.get("deck_cards"):
                    kw["deck_cards"] = e["deck_cards"]
                elif e.get("deck"):
                    kw["deck_ids"] = [int(x) for x in e["deck"]]
                if int(e.get("hp") or 0) > 0:
                    kw["hp"] = int(e["hp"]); hp0 = kw["hp"]
                if int(e.get("max_hp") or 0) > 0:
                    kw["max_hp"] = int(e["max_hp"]); maxhp = kw["max_hp"]
                if e.get("relics"):
                    kw["relics"] = [int(x) for x in e["relics"]]
            kw.setdefault("hp", args.hp)
            r = run_episode(env, kw, model, device)
            recs = r.pop("records")
            tag = "%s_g%02d_s%d" % (lv, gi, seed)
            game_meta = {
                "tag": tag, "level": lv, "tier": tier, "seed": seed, "difficulty": args.diff,
                "reset_kw": {k: v for k, v in kw.items() if k not in ("deck_cards", "deck_ids")},
                "deck_source": (str(e.get("src") or e.get("tag") or e.get("deck_src") or "") if e else ""),
                "deck_cards_sha256": hashlib.sha256(canon(kw.get("deck_cards") or kw.get("deck_ids") or []).encode()).hexdigest(),
                "n_deck": len(kw.get("deck_cards") or kw.get("deck_ids") or []),
                "relics": kw.get("relics") or [],
                "hp0": hp0, "maxhp": maxhp,
                "result": r["result"], "reason": r["reason"], "steps": r["steps"], "won": r["won"],
                "final": r["final"],
                "replay_kw": kw,
            }
            with open(bdir / (tag + ".jsonl"), "w", encoding="utf-8") as f:
                f.write(json.dumps({"kind": "battle_meta", **game_meta}, ensure_ascii=False) + "\n")
                for rec in recs:
                    f.write(json.dumps({"kind": "step", **rec}, ensure_ascii=False) + "\n")
            total += 1
            print("[%d] %s steps=%d won=%s result=%s" % (idx, tag, r["steps"], r["won"], r["result"]), flush=True)

            # 反事实分支：失败局做「改一步能否翻盘」；胜利局也做控制分支（--branch-trials-won）
            trials = args.branch_trials if not r["won"] else args.branch_trials_won
            if not recs or trials <= 0:
                continue
            cand = [i for i in range(len(recs)) if len(recs[i]["actions"]) >= 2]
            if not cand:
                continue
            pick_rng = random.Random(seed * 31 + 7 + (0 if not r["won"] else 17))
            picks = []
            pool_c = list(cand)
            pick_rng.shuffle(pool_c)
            for step_i in pool_c[:trials]:
                alts = [x for x in recs[step_i]["actions"] if x != recs[step_i]["chosen"]]
                if not alts:
                    continue
                alt = alts[pick_rng.randrange(len(alts))]
                picks.append((step_i, alt))
            sweep_left = args.alt_sweep
            for step_i, alt in picks:
                rb = run_episode(env, kw, model, device, branch={"step": step_i, "action": alt}, collect=False)
                orig_digest = recs[step_i]["obs_digest"]
                prefix_match = (rb.get("branch_obs_digest") == orig_digest)
                sobs = recs[step_i]["obs"]
                row = {
                    "tag": tag, "level": lv, "seed": seed, "step": step_i,
                    "turn": sobs.get("turn"), "hp_at": sobs.get("hp"), "hp_opp_at": sobs.get("hp_opp"),
                    "energy_at": sobs.get("energy"),
                    "obs_digest": orig_digest, "n_actions": len(recs[step_i]["actions"]),
                    "chosen": recs[step_i]["chosen"], "alt": alt,
                    "chosen_desc": describe_action(sobs, recs[step_i]["chosen"]),
                    "alt_desc": describe_action(sobs, alt),
                    "prefix_match": prefix_match,
                    "orig_won": r["won"], "orig_result": r["result"],
                    "branch_won": rb["won"], "branch_result": rb["result"],
                    "branch_steps": rb["steps"], "branch_final": rb["final"],
                }
                if sweep_left > 0:
                    sweep_left -= 1
                    alts_all = [x for x in recs[step_i]["actions"] if x != recs[step_i]["chosen"]]
                    wins_actions = []
                    n_match = 0
                    for a2 in alts_all:
                        if a2 == alt:
                            r2 = rb
                        else:
                            r2 = run_episode(env, kw, model, device, branch={"step": step_i, "action": a2}, collect=False)
                        if r2.get("branch_obs_digest") == orig_digest:
                            n_match += 1
                            if r2["won"]:
                                wins_actions.append(a2)
                    row["sweep_total"] = len(alts_all)
                    row["sweep_match"] = n_match
                    row["sweep_win_count"] = len(wins_actions)
                    row["sweep_wins"] = wins_actions[:16]
                bf.write(json.dumps(row, ensure_ascii=False) + "\n")
                bf.flush()
                if prefix_match and (not r["won"]) and rb["won"]:
                    cf_hits += 1
                    print("    CF-HIT step=%d chosen=%s alt=%s -> branch won" % (step_i, recs[step_i]["chosen"], alt), flush=True)
                elif prefix_match and r["won"] and not rb["won"]:
                    print("    CTRL-BREAK step=%d chosen=%s alt=%s -> branch lost" % (step_i, recs[step_i]["chosen"], alt), flush=True)
    bf.close()
    env.close()
    print("DONE games=%d cf_hits=%d out=%s" % (total, cf_hits, outdir))


if __name__ == "__main__":
    main()
