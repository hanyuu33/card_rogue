# -*- coding: utf-8 -*-
"""队列30 产物审计（codex 19:40 裁决 Q2 处置 1–2）：登记 + 张量去重，零训练。

对每个已落盘的 `runs/_ckpt_k30_*` 档：
  · 读 `runs/_revelator_k30_<tag>.json` 的 curve → 该档实际 best_iter、评测间隔（由 iter 序列推断）
  · 对每个 .pt 求 state_dict 全张量指纹（逐 tensor sha256 拼起来再哈希）
  · 与参考池（trace_1700 的 20 个快照 + 起点 + 队列28 各档 + 其它 k30 档）比对，标出「已被同口径测过」的权重
  · 读已有真刀 JSON（若有）登记结果，避免重复跑

不做任何测量，只读。输出 runs/_q30_audit_1925.json + stdout 表。
"""
import hashlib
import json
import os
import sys

import torch

SIM = os.path.dirname(os.path.abspath(__file__))
RUNS = os.path.join(SIM, "runs")
OUT = os.path.join(RUNS, "_q30_audit_1925.json")

ARMS = ["k30_b100", "k30_b150", "k30_b250", "k30_b300"]


def fingerprint(path):
    st = torch.load(path, map_location="cpu", weights_only=False)
    sd = st.get("model", st)
    h = hashlib.sha256()
    for k in sorted(sd.keys()):
        t = sd[k]
        if not torch.is_tensor(t):
            continue
        h.update(k.encode("utf-8"))
        h.update(t.detach().cpu().contiguous().numpy().tobytes())
    return h.hexdigest(), int(st.get("iter", -1)) if isinstance(st, dict) else -1


def curve_of(tag):
    p = os.path.join(RUNS, "_revelator_%s.json" % tag)
    if not os.path.exists(p):
        return None
    d = json.load(open(p, encoding="utf-8"))
    try:
        c = d["results"][0]["curve"]
        meta = d.get("meta", {})
    except Exception:
        return None
    iters = [c0["iter"] for c0 in c]
    steps = sorted(set(iters[i] - iters[i - 1] for i in range(1, len(iters))))
    return dict(n=len(c), iters=iters, spacing=steps,
                min_loss=min(c0["loss"] for c0 in c),
                min_loss_iter=[c0["iter"] for c0 in c if c0["loss"] == min(c0["loss"] for c0 in c)],
                lr=meta.get("lr"), seed=meta.get("seed"), ent=meta.get("ent"),
                per_combo=meta.get("per_combo"),
                first=c[0], last=c[-1])


def main():
    refs = {}
    # 参考池：trace_1700 快照 + 起点
    tr = os.path.join(RUNS, "_trace_1700")
    for f in sorted(os.listdir(tr)):
        if f.endswith(".pt"):
            fp, it = fingerprint(os.path.join(tr, f))
            refs.setdefault(fp, []).append("trace_1700/%s(iter=%d)" % (f, it))
    fp0, it0 = fingerprint(os.path.join(RUNS, "_ckpt_w070c50", "best_00_启示者.pt"))
    refs.setdefault(fp0, []).append("_ckpt_w070c50/best(iter=%d)" % it0)

    out = dict(arms={}, refs={k: v for k, v in refs.items()})
    # 先收本批 k30 自身，便于互相比对
    for tag in ARMS:
        d = os.path.join(RUNS, "_ckpt_%s" % tag)
        if not os.path.isdir(d):
            continue
        rec = dict(dir=os.path.relpath(d, SIM), files={}, curve=curve_of(tag))
        for f in sorted(os.listdir(d)):
            if f.endswith(".pt"):
                fp, it = fingerprint(os.path.join(d, f))
                rec["files"][f] = dict(fp=fp[:16], iter=it,
                                       dup_of=refs.get(fp, []))
                refs.setdefault(fp, []).append("%s/%s(iter=%d)" % (tag, f, it))
        # 已有真刀结果
        rp = os.path.join(RUNS, "_real_hp_%s.json" % tag)
        if os.path.exists(rp):
            try:
                rec["probe"] = json.load(open(rp, encoding="utf-8"))
            except Exception as e:
                rec["probe_error"] = str(e)
        out["arms"][tag] = rec

    out["refs"] = {k: v for k, v in refs.items()}
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)

    print("%-10s %-26s %6s %-22s %s" % ("arm", "file", "iter", "curve(best_iter/spacing)", "dup_of"))
    for tag, rec in out["arms"].items():
        c = rec["curve"]
        cs = "无 curve" if not c else "best@%s spacing=%s n=%d" % (
            c["min_loss_iter"], c["spacing"], c["n"])
        for f, meta in rec["files"].items():
            dup = ",".join(meta["dup_of"][:3]) if meta["dup_of"] else "—"
            print("%-10s %-26s %6d %-22s %s" % (tag, f, meta["iter"], cs, dup))
        if not rec["files"]:
            print("%-10s %-26s %6s %-22s" % (tag, "(无 pt)", "-", cs))
        pr = rec.get("probe")
        if pr:
            for name, v in pr.items():
                print("    probe %-18s games=%s win=%.1f%% loss=%.1f steps=%.1f" % (
                    name, v.get("games"), 100 * v.get("win_rate", 0),
                    v.get("loss_hp_mean", -1), v.get("steps_mean", -1)))
        elif rec.get("probe_error"):
            print("    probe 解析失败：%s" % rec["probe_error"])
    print("\nWROTE", OUT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
