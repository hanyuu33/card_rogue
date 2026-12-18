# -*- coding: utf-8 -*-
"""胜局采样轨迹蒸馏（Expert-Iteration 单步先导，2026-12-18 20:00 自驱线）。

输入：`_rollout_sample_probe.py` 采到的 winners/*.npz（同 reset kw 下采样胜局的逐步
(s, mask, idx)）＋ R3 greedy 轨迹作低权重锚点（防漂移，KL/CE-to-base）。
做法：对胜局轨迹每一步做 masked CE（学习「能赢的那条采样轨迹」的动作），
      加 anchor * CE(锚点状态 -> 基线 greedy 动作)，Adam 小步微调。
输出：runs/_ei_sft_1218/battle_ei.pt + summary.json（含命中/损失记录、可复现参数）。

注意：这是探索性先导（非整局主判定）；与 `_cf_sft_probe.py` 同一套路，只是样本从
「单步反事实 6 个命中状态」换成「整段采样胜局轨迹」，且训练改为小批量。
"""
import os
os.environ.setdefault("SIM_OBS_CTX", "1")
import argparse
import copy
import glob
import hashlib
import json
import random
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

import train_ppo
from encode import ActionMap, encode_state
from _collect_battle_obs import load_ckpt as load_policy, sha256_file


def load_base(path):
    st = torch.load(path, map_location="cpu", weights_only=False)
    arch, hidden = str(st.get("arch", "v1")), int(st.get("hidden", 256))
    m = train_ppo.Policy(hidden, arch)
    sd = dict(st["model"])
    b0 = m.body[0]
    if sd.get("body.0.weight") is not None and sd["body.0.weight"].shape[1] < b0.weight.shape[1]:
        pad = b0.weight.shape[1] - sd["body.0.weight"].shape[1]
        sd["body.0.weight"] = torch.cat([sd["body.0.weight"], torch.zeros(sd["body.0.weight"].shape[0], pad)], dim=1)
    m.load_state_dict(sd)
    return m, arch, hidden


def masked_logp(logits, mask):
    return F.log_softmax(logits.masked_fill(~mask, -1e9), dim=-1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="runs/codex_s7_seg5_from114/battle_046.pt")
    ap.add_argument("--winners", default="runs/_rollout_sample_1218/winners")
    ap.add_argument("--obs", default="runs/battle_obs_cf_1218_r3", help="锚点 greedy 轨迹来源")
    ap.add_argument("--out", default="runs/_ei_sft_1218")
    ap.add_argument("--epochs", type=int, default=30)
    ap.add_argument("--lr", type=float, default=1e-4)
    ap.add_argument("--bs", type=int, default=64)
    ap.add_argument("--anchor", type=float, default=0.3)
    ap.add_argument("--anchor-max", type=int, default=800)
    ap.add_argument("--seed", type=int, default=20261218)
    ap.add_argument("--max-games", type=int, default=0, help=">0 只取前 N 个胜局文件（用于留出切分）")
    ap.add_argument("--holdout-mod", type=int, default=0, help=">0: md5(tag)%%mod==0 的局留出不进训练")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    torch.manual_seed(args.seed)
    random.seed(args.seed)

    model, arch, hidden = load_base(args.base)
    base_sd = copy.deepcopy(model.state_dict())

    files = sorted(glob.glob(os.path.join(args.winners, "*.npz")))
    if args.max_games > 0:
        files = files[:args.max_games]

    def tag_of(fn):
        return os.path.basename(fn).split("_k")[0] if "_k" in os.path.basename(fn) else os.path.basename(fn)

    def held(tag):
        if args.holdout_mod <= 0:
            return False
        return int(hashlib.md5(tag.encode("utf-8")).hexdigest(), 16) % args.holdout_mod == 0

    tr_files = [f for f in files if not held(tag_of(f))]
    te_files = [f for f in files if held(tag_of(f))]
    print("winner_files=%d train=%d holdout=%d arch=%s hidden=%d" % (
        len(files), len(tr_files), len(te_files), arch, hidden), flush=True)

    def pack(file_list):
        S, M, A = [], [], []
        for fn in file_list:
            z = np.load(fn)
            S.append(z["s"].astype(np.float32))
            M.append(z["mask"].astype(np.bool_))
            A.append(z["idx"].astype(np.int64))
        if not S:
            return None
        return np.concatenate(S, 0), np.concatenate(M, 0), np.concatenate(A, 0)

    tr = pack(tr_files)
    te = pack(te_files)
    if tr is None or len(tr[2]) == 0:
        print("NO_TRAIN_WINNERS")
        return 2
    print("train_steps=%d holdout_steps=%d" % (len(tr[2]), 0 if te is None else len(te[2])), flush=True)

    # 锚点：从 R3 greedy 轨迹抽 anchor_max 步（obs 只读，与训练状态同分布）
    anchors = []
    if args.anchor > 0:
        bdir = os.path.join(args.obs, "battles")
        rng = random.Random(args.seed)
        pool = []
        for fn in sorted(os.listdir(bdir)):
            if not fn.endswith(".jsonl"):
                continue
            with open(os.path.join(bdir, fn), encoding="utf-8") as f:
                rows = [json.loads(l) for l in f if l.strip()]
            steps = [r for r in rows[1:] if r.get("kind") == "step"]
            if steps:
                for r in rng.sample(steps, min(4, len(steps))):
                    pool.append(r)
        rng.shuffle(pool)
        for r in pool[: args.anchor_max]:
            obs = r["obs"]
            s = encode_state(obs)
            am = ActionMap(obs)
            ci = am.index_of(r["chosen"])
            if ci < 0:
                continue
            anchors.append((s, am.mask, ci))
    AS = np.asarray([a[0] for a in anchors], dtype=np.float32) if anchors else None
    AM = np.asarray([a[1] for a in anchors], dtype=np.bool_) if anchors else None
    AA = np.asarray([a[2] for a in anchors], dtype=np.int64) if anchors else None
    print("anchors=%d" % len(anchors), flush=True)

    def acc_on(model, data):
        if data is None or len(data[2]) == 0:
            return None
        S, M, A = data
        ok = 0
        with torch.no_grad():
            for i in range(0, len(A), 256):
                x = torch.from_numpy(S[i:i + 256])
                mk = torch.from_numpy(M[i:i + 256])
                logits, _ = model(x)
                lg = logits.masked_fill(~mk, -1e9)
                ok += int((lg.argmax(-1) == torch.from_numpy(A[i:i + 256])).sum())
        return ok, int(len(A))

    before = {"train": acc_on(model, tr), "holdout": acc_on(model, te)}
    print("BASE acc train=%s holdout=%s" % (before["train"], before["holdout"]), flush=True)

    opt = torch.optim.Adam(model.parameters(), lr=args.lr)
    n = len(tr[2])
    rng = np.random.RandomState(args.seed)
    t0 = time.time()
    hist = []
    for ep in range(args.epochs):
        model.train()
        order = rng.permutation(n)
        tot = 0.0
        nb = 0
        for i in range(0, n, args.bs):
            idx = order[i:i + args.bs]
            s = torch.from_numpy(tr[0][idx])
            mk = torch.from_numpy(tr[1][idx])
            a = torch.from_numpy(tr[2][idx])
            logits, _ = model(s)
            lp = masked_logp(logits, mk)
            loss = F.nll_loss(lp, a)
            if AS is not None and args.anchor > 0:
                bi = rng.randint(0, len(AA), size=min(32, len(AA)))
                as_ = torch.from_numpy(AS[bi])
                am_ = torch.from_numpy(AM[bi])
                aa_ = torch.from_numpy(AA[bi])
                al, _ = model(as_)
                alp = masked_logp(al, am_)
                loss = loss + args.anchor * F.nll_loss(alp, aa_)
            opt.zero_grad()
            loss.backward()
            opt.step()
            tot += float(loss)
            nb += 1
        if ep == 0 or (ep + 1) % 5 == 0:
            model.eval()
            acc = acc_on(model, tr)
            hist.append({"ep": ep + 1, "loss": round(tot / max(1, nb), 4),
                         "train_acc": acc})
            print("ep=%d loss=%.4f train_acc=%s" % (ep + 1, tot / max(1, nb), acc), flush=True)

    model.eval()
    after = {"train": acc_on(model, tr), "holdout": acc_on(model, te)}
    ck = os.path.join(args.out, "battle_ei.pt")
    torch.save({"model": model.state_dict(), "iter": 0, "arch": arch, "hidden": hidden}, ck)
    summary = {
        "created_at": time.strftime("%Y-%m-%d %H:%M:%S"), "base": args.base,
        "base_sha256": sha256_file(args.base), "winners": args.winners,
        "winner_files": len(files), "train_files": len(tr_files), "holdout_files": len(te_files),
        "train_steps": int(n), "holdout_steps": 0 if te is None else int(len(te[2])),
        "anchors": len(anchors), "epochs": args.epochs, "lr": args.lr, "bs": args.bs,
        "anchor": args.anchor, "seed": args.seed, "holdout_mod": args.holdout_mod,
        "before": before, "after": after, "hist": hist, "out_ckpt": ck,
        "out_ckpt_sha256": sha256_file(ck), "elapsed_sec": round(time.time() - t0, 1),
    }
    with open(os.path.join(args.out, "summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=1)
    print("EI_SFT_DONE ckpt=%s before=%s after=%s" % (ck, before, after), flush=True)


if __name__ == "__main__":
    raise SystemExit(main() or 0)
