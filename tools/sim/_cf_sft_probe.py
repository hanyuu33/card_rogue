# -*- coding: utf-8 -*-
"""反事实命中步的监督微调探针（探索性，非主判定）。

思路：`_collect_battle_obs.py` 采到的 CF-HIT 是「同 seed 同前缀、改一步就走赢」的决策点。
把这些 (obs, 可赢动作集) 当成监督标签，对 battle ckpt 做小学习率 NLL 微调，检查：
  (1) 训练后策略在**留出**命中步上是否选中可赢动作（重放可验证）；
  (2) 在**未见过的新种子/新卡组**上，单场胜率是否比原策略高（配对）。

用法：
  python tools/sim/_cf_sft_probe.py --obs runs/battle_obs_cf_1218_r3 --base runs/codex_s7_seg5_from114/battle_046.pt \
      --out runs/_cf_sft_1218 --epochs 40 --lr 1e-4 --anchor 0.5
"""
import argparse
import copy
import hashlib
import json
import os
import random

import numpy as np
import torch
import torch.nn.functional as F

os.environ.setdefault("SIM_OBS_CTX", "1")
from encode import ActionMap, encode_state  # noqa: E402
import train_ppo


def load_steps(root):
    bdir = os.path.join(root, "battles")
    games = {}
    for fn in sorted(os.listdir(bdir)):
        if not fn.endswith(".jsonl"):
            continue
        with open(os.path.join(bdir, fn), encoding="utf-8") as f:
            rows = [json.loads(l) for l in f if l.strip()]
        meta = rows[0]
        steps = [r for r in rows[1:] if r.get("kind") == "step"]
        games[meta["tag"]] = {"meta": meta, "steps": steps}
    return games


def split_of(tag):
    return int(hashlib.md5(tag.encode("utf-8")).hexdigest(), 16) % 2


def build_samples(games_path, br_path):
    with open(br_path, encoding="utf-8") as f:
        br = [json.loads(l) for l in f if l.strip()]
    hits = []
    for r in br:
        if r.get("orig_won") or not r.get("prefix_match"):
            continue
        wins = [list(x) for x in (r.get("sweep_wins") or [])]
        if r.get("branch_won") and list(r["alt"]) not in wins:
            wins.append(list(r["alt"]))
        if not wins:
            continue
        hits.append({"tag": r["tag"], "step": int(r["step"]), "wins": wins, "level": r["level"],
                     "from_sweep": bool(r.get("sweep_win_count", 0) > 0)})
    return hits


def encode_step(obs):
    s = encode_state(obs)
    am = ActionMap(obs)
    return np.asarray(s, dtype=np.float32), am


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--obs", default="runs/battle_obs_cf_1218_r3")
    ap.add_argument("--base", default="runs/codex_s7_seg5_from114/battle_046.pt")
    ap.add_argument("--out", default="runs/_cf_sft_1218")
    ap.add_argument("--epochs", type=int, default=40)
    ap.add_argument("--lr", type=float, default=1e-4)
    ap.add_argument("--anchor", type=float, default=0.5, help="非命中步锚回原 greedy 动作的权重")
    ap.add_argument("--anchor-max", type=int, default=400)
    ap.add_argument("--seed", type=int, default=1218)
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    torch.manual_seed(args.seed)
    random.seed(args.seed)

    st = torch.load(args.base, map_location="cpu", weights_only=False)
    arch, hidden = str(st.get("arch", "v1")), int(st.get("hidden", 256))
    base = train_ppo.Policy(hidden, arch)
    sd = dict(st["model"])
    b0 = base.body[0]
    if sd.get("body.0.weight") is not None and sd["body.0.weight"].shape[1] < b0.weight.shape[1]:
        pad = b0.weight.shape[1] - sd["body.0.weight"].shape[1]
        sd["body.0.weight"] = torch.cat([sd["body.0.weight"], torch.zeros(sd["body.0.weight"].shape[0], pad)], dim=1)
    base.load_state_dict(sd)
    base.eval()

    games = load_steps(args.obs)
    hits = build_samples(args.obs, os.path.join(args.obs, "branches.jsonl"))
    print("games=%d hits=%d" % (len(games), len(hits)))

    tr, te = [], []
    for h in hits:
        g = games[h["tag"]]
        steps = g["steps"]
        if h["step"] >= len(steps):
            continue
        obs = steps[h["step"]]["obs"]
        s, am = encode_step(obs)
        idxs = [am.index_of(w) for w in h["wins"]]
        idxs = [i for i in idxs if i >= 0]
        if not idxs:
            continue
        rec = {"tag": h["tag"], "step": h["step"], "s": s, "mask": am.mask, "wins": idxs,
               "chosen_idx": am.index_of(steps[h["step"]]["chosen"])}
        (tr if split_of(h["tag"]) == 0 else te).append(rec)

    print("hit states: train=%d test=%d (split by md5(tag)%%2)" % (len(tr), len(te)))

    # 锚定样本：训练游戏里的普通步（按原 greedy 动作做 CE，防漂移）
    anchors = []
    tr_tags = [t for t in games if split_of(t) == 0]
    rng = random.Random(args.seed)
    pool = []
    for t in tr_tags:
        for rec in games[t]["steps"]:
            pool.append((t, rec))
    rng.shuffle(pool)
    for t, rec in pool[: args.anchor_max]:
        s, am = encode_step(rec["obs"])
        ci = am.index_of(rec["chosen"])
        if ci < 0:
            continue
        anchors.append({"s": s, "mask": am.mask, "y": ci})
    print("anchors=%d" % len(anchors))

    def eval_pick(model, recs):
        hit = 0
        with torch.no_grad():
            for r in recs:
                x = torch.from_numpy(r["s"]).unsqueeze(0)
                logits, _ = model(x)
                lg = logits[0].masked_fill(~torch.from_numpy(r["mask"]), -1e9)
                pick = int(torch.argmax(lg))
                hit += 1 if pick in r["wins"] else 0
        return hit

    base_tr_hit = eval_pick(base, tr)
    base_te_hit = eval_pick(base, te)
    print("base  hit@train=%d/%d  hit@test=%d/%d" % (base_tr_hit, len(tr), base_te_hit, len(te)))

    model = copy.deepcopy(base)
    opt = torch.optim.Adam(model.parameters(), lr=args.lr)
    tr_t = [(torch.from_numpy(r["s"]), torch.from_numpy(r["mask"]), r["wins"]) for r in tr]
    an_t = [(torch.from_numpy(a["s"]), torch.from_numpy(a["mask"]), a["y"]) for a in anchors]
    for ep in range(args.epochs):
        model.train()
        tot_l = tot_a = 0.0
        for s, mask, wins in tr_t:
            logits, _ = model(s.unsqueeze(0))
            lg = logits[0].masked_fill(~mask, -1e9)
            logp = F.log_softmax(lg, dim=-1)
            loss = -torch.stack([logp[i] for i in wins]).mean()
            tot_l += float(loss)
            if args.anchor > 0 and an_t:
                al = 0.0
                for a_s, a_mask, a_y in an_t[:8]:
                    al_l, _ = model(a_s.unsqueeze(0))
                    al += F.cross_entropy(al_l[0].masked_fill(~a_mask, -1e9).unsqueeze(0),
                                          torch.tensor([a_y]))
                al = al / min(8, len(an_t))
                loss = loss + args.anchor * al
                tot_a += float(al)
            opt.zero_grad()
            loss.backward()
            opt.step()
        if ep == 0 or (ep + 1) % 10 == 0:
            model.eval()
            print("ep=%d loss=%.4f anchor=%.4f hit@train=%d/%d hit@test=%d/%d" % (
                ep + 1, tot_l / max(1, len(tr_t)), tot_a / max(1, len(tr_t)),
                eval_pick(model, tr), len(tr), eval_pick(model, te), len(te)), flush=True)

    model.eval()
    tr_hit = eval_pick(model, tr)
    te_hit = eval_pick(model, te)
    print("SFT   hit@train=%d/%d  hit@test=%d/%d" % (tr_hit, len(tr), te_hit, len(te)))
    out_ckpt = os.path.join(args.out, "battle_cf_sft.pt")
    torch.save({"model": model.state_dict(), "iter": 0, "arch": arch, "hidden": hidden}, out_ckpt)
    summary = {
        "obs": args.obs, "base": args.base, "base_sha256": hashlib.sha256(open(args.base, "rb").read()).hexdigest(),
        "epochs": args.epochs, "lr": args.lr, "anchor": args.anchor, "seed": args.seed,
        "n_hits": len(hits), "train_hits": len(tr), "test_hits": len(te), "anchors": len(anchors),
        "base_hit_train": base_tr_hit, "base_hit_test": base_te_hit,
        "sft_hit_train": tr_hit, "sft_hit_test": te_hit,
        "test_detail": [{"tag": r["tag"], "step": r["step"], "wins": r["wins"], "chosen_idx": r["chosen_idx"]}
                        for r in te],
    }
    with open(os.path.join(args.out, "sft_summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=1)
    print("SFT DONE ->", out_ckpt)


if __name__ == "__main__":
    main()
