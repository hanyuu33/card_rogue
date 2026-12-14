# -*- coding: utf-8 -*-
"""零训练快照诊断 —— 1910 档。

目的：把「190→200 断崖」从「权重幅值缓涨、无 nan」推进到**按层定位**，
判据全部离线可复算，不碰环境、不开训练、不动现役权重。

输入：runs/_trace_1700/snap_{010..200}_启示者.pt（同配方 200 iter 重跑，
已与旧跑 curve 21 点全等；190=65%、200=7.5% 为真刀口径）

输出（每快照一行 + 每相邻对一行）：
  A. 全局：L2、max|w|、inf-norm 层
  B. 逐层：L2、ΔL2、相对变化 ‖Δ‖/‖w‖
  C. 相邻 Δ 方向一致性：cos(Δ_{t-10,t}, Δ_{t,t+10})
  D. 符号翻转率：sign(Δ_prev) vs sign(Δ_next) 逐元素不一致比例
  E. pi_proj 行范数（logits 尺度）：min/median/max、top1 行索引
  F. a_emb 行范数：max 行、超过 3σ 的行数

结果落 runs/_snap_diag_1910.json，stdout 打表。
"""
import json
import os
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(SIM, "runs", "_trace_1700")
OUT = os.path.join(SIM, "runs", "_snap_diag_1910.json")
TAG = "_启示者.pt"

LAYERS = [
    "a_emb",
    "body.0.weight",
    "body.0.bias",
    "body.2.weight",
    "body.2.bias",
    "body.4.weight",
    "body.4.bias",
    "pi_proj.weight",
    "pi_proj.bias",
    "v.weight",
    "v.bias",
]


def load(iter_no):
    p = os.path.join(SRC, "snap_%03d%s" % (iter_no, TAG))
    ck = torch.load(p, map_location="cpu", weights_only=False)
    return {k: v.float().clone() for k, v in ck["model"].items()}


def stats(sd):
    row = {}
    tot = 0.0
    mx = 0.0
    mx_layer = ""
    per = {}
    for k, v in sd.items():
        n = float(torch.linalg.vector_norm(v))
        per[k] = dict(l2=n, numel=int(v.numel()), max_abs=float(v.abs().max()))
        tot += n * n
        m = float(v.abs().max())
        if m > mx:
            mx, mx_layer = m, k
    row["global_l2"] = tot ** 0.5
    row["max_abs"] = mx
    row["max_abs_layer"] = mx_layer
    # logits scale
    pj = sd["pi_proj.weight"]
    rn = torch.linalg.vector_norm(pj, dim=1)
    row["pi_row_norm"] = dict(
        min=float(rn.min()),
        median=float(rn.median()),
        max=float(rn.max()),
        top_idx=int(torch.argmax(rn)),
        q90=float(torch.quantile(rn, 0.90)),
    )
    emb = sd["a_emb"]
    en = torch.linalg.vector_norm(emb, dim=1)
    med = float(en.median())
    mad = float((en - med).abs().median()) + 1e-9
    row["emb_row_norm"] = dict(
        median=med,
        max=float(en.max()),
        top_idx=int(torch.argmax(en)),
        over_6mad=int((((en - med).abs() / mad) > 6).sum()),
    )
    return row, per


def pair_stats(a, b):
    """Δ = b - a 的逐层幅度，以及与前一 Δ 的方向对比。"""
    out = {}
    for k in a:
        d = (b[k] - a[k])
        out[k] = dict(
            dl2=float(torch.linalg.vector_norm(d)),
            rel=float(torch.linalg.vector_norm(d) / (torch.linalg.vector_norm(a[k]) + 1e-12)),
            dmax=float(d.abs().max()),
        )
    return out


def main():
    iters = list(range(10, 201, 10))
    snaps = {}
    gstats = {}
    per_layer = {}
    for it in iters:
        p = os.path.join(SRC, "snap_%03d%s" % (it, TAG))
        if not os.path.exists(p):
            print("MISSING", p)
            return 2
        sd = load(it)
        snaps[it] = sd
        g, per = stats(sd)
        gstats[it] = g
        per_layer[it] = per

    deltas = {}
    for i in range(1, len(iters)):
        deltas[(iters[i - 1], iters[i])] = pair_stats(snaps[iters[i - 1]], snaps[iters[i]])

    # 相邻 Δ 的方向一致性 + 符号翻转率
    dirn = {}
    for i in range(2, len(iters)):
        k0 = (iters[i - 2], iters[i - 1])
        k1 = (iters[i - 1], iters[i])
        a0, a1 = snaps[k0[0]], snaps[k0[1]]
        b0, b1 = snaps[k1[0]], snaps[k1[1]]
        rec = {}
        for k in a0:
            d0 = (a1[k] - a0[k]).flatten()
            d1 = (b1[k] - b0[k]).flatten()
            n0 = float(torch.linalg.vector_norm(d0))
            n1 = float(torch.linalg.vector_norm(d1))
            cos = float(torch.dot(d0, d1) / (n0 * n1 + 1e-12))
            flip = float(((d0.sign() * d1.sign()) < 0).float().mean())
            rec[k] = dict(cos=cos, sign_flip=flip, d0_norm=n0, d1_norm=n1,
                          ratio=n1 / (n0 + 1e-12))
        dirn[k1] = rec

    res = dict(
        src=SRC,
        iters=iters,
        global_stats={str(k): v for k, v in gstats.items()},
        layer_norm={str(k): v for k, v in per_layer.items()},
        deltas={"%d-%d" % k: v for k, v in deltas.items()},
        direction={"%d-%d" % k: v for k, v in dirn.items()},
    )
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(res, f, ensure_ascii=False, indent=1)

    print("=== A. 全局 ===")
    print("%4s %12s %10s %-14s %10s %10s" % ("iter", "globalL2", "maxAbs", "maxLayer", "piMax", "embMax"))
    for it in iters:
        g = gstats[it]
        print("%4d %12.4f %10.4f %-14s %10.4f %10.4f" % (
            it, g["global_l2"], g["max_abs"], g["max_abs_layer"],
            g["pi_row_norm"]["max"], g["emb_row_norm"]["max"]))

    print()
    print("=== B. 关键层 Δ（rel = ‖Δ‖/‖w‖，%) ===")
    keys = ["body.0.weight", "body.2.weight", "body.4.weight", "pi_proj.weight", "a_emb"]
    print("%8s " % "pair" + " ".join("%14s" % k for k in keys))
    for (s, e), d in deltas.items():
        if e < 150:
            continue
        print("%3d-%3d " % (s, e) + " ".join(
            "%13.3f%%" % (100 * d[k]["rel"]) for k in keys))

    print()
    print("=== C/D. 方向一致性 cos(prevΔ,nextΔ) 与符号翻转率 ===")
    print("%8s %10s %10s %10s" % ("pair", "body0_cos", "pi_cos", "pi_flip"))
    for (s, e), rec in dirn.items():
        if e < 150:
            continue
        print("%3d-%3d %10.4f %10.4f %10.4f" % (
            s, e, rec["body.0.weight"]["cos"], rec["pi_proj.weight"]["cos"],
            rec["pi_proj.weight"]["sign_flip"]))

    print()
    print("=== E. pi_proj 行范数 / a_emb 异常行 ===")
    print("%4s %10s %10s %10s %10s %8s" % ("iter", "pi_min", "pi_med", "pi_max", "emb_max", "over6"))
    for it in iters:
        g = gstats[it]
        print("%4d %10.4f %10.4f %10.4f %10.4f %8d" % (
            it, g["pi_row_norm"]["min"], g["pi_row_norm"]["median"],
            g["pi_row_norm"]["max"], g["emb_row_norm"]["max"],
            g["emb_row_norm"]["over_6mad"]))
    print("\nWROTE", OUT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
