# -*- coding: utf-8 -*-
"""独立复核 codex 2026-12-15 00:15 报告里的每个数字（离线、只读）。"""
import hashlib
import json
import os

SIM = os.path.dirname(os.path.abspath(__file__))
WANT = {"V": "416C733FA3FCF50D9C90A620E13F88A36AE926C42DDF03F610B2F54AB716C1E6",
        "F": "2C30CD976CCCBD00A7632BD4F90C9A2FDF2A0A48028CF9ADBEC7949CD0520233"}
BASE = {"V": 173003, "F": 191003}
KEYS = ["s2_last", "s3_last", "s4_last"]

for panel in ("V", "F"):
    p = os.path.join(SIM, "runs", "_p1_%s_side.jsonl" % panel)
    h = hashlib.sha256(open(p, "rb").read()).hexdigest().upper()
    print("%s hash_match=%s (%s)" % (panel, h == WANT[panel], h[:16]))
    rows = [json.loads(x) for x in open(p, encoding="utf-8") if x.strip()]
    rows = [r for r in rows if r["ckpt"] in KEYS]
    print("  行数(过滤后)=%d" % len(rows))
    idx = {}
    for r in rows:
        idx.setdefault(r["k"], {})[r["ckpt"]] = r
    probs = []
    if sorted(idx) != list(range(40)):
        probs.append("k 集合不对")
    H = L = a = b = 0
    for k in range(40):
        g = idx.get(k, {})
        if sorted(g) != sorted(KEYS):
            probs.append("k=%d 缺键" % k)
            continue
        ref = json.dumps(g["s2_last"]["kwargs"], sort_keys=True, ensure_ascii=False)
        want = BASE[panel] + 104729 * k
        for nm in KEYS:
            r = g[nm]
            if r["seed"] != want or r["kwargs"].get("seed") != want:
                probs.append("k=%d %s seed 不符" % (k, nm))
            if r["hp0"] != 39:
                probs.append("k=%d hp0=%s" % (k, r["hp0"]))
            if json.dumps(r["kwargs"], sort_keys=True, ensure_ascii=False) != ref:
                probs.append("k=%d kwargs 不一致" % k)
        loss = 0 if g["s4_last"]["win"] else 1
        if (not g["s2_last"]["win"]) or (not g["s3_last"]["win"]):
            H += 1
            a += loss
        else:
            L += 1
            b += loss
    dh = 100.0 * a / H - 100.0 * b / L if H and L else float("nan")
    ok = H >= 8 and L >= 8 and dh >= 20.0
    print("  H=%d/%d  L=%d/%d  差=%+.2fpp  单面板达标=%s  异常=%s"
          % (a, H, b, L, dh, ok, "无" if not probs else probs[:3]))
