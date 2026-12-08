# -*- coding: utf-8 -*-
"""从判定池挑 19 个龟缩关的低胜率卡组，组正式重训池（每关最多 2 套）。

判据来自 runs/_timeout_levels.json：超时率>=0.33 且损血<30%。
按 judge_win 升序取最低 2 套，附 judge_index/judge_win/judge_loss 便于对照。
"""
import json, os
B = os.path.join(os.path.dirname(os.path.abspath(__file__)), "runs")

tl = json.load(open(os.path.join(B, "_timeout_levels.json"), encoding="utf-8"))
levels = [r["level"] for r in tl["levels"]
          if r["timeout_rate"] >= 0.33 and r["loss_mean"] < 30]
pool = json.load(open(os.path.join(B, "_pool_s29ctx_d0.json"), encoding="utf-8"))["runs"]
vd = json.load(open(os.path.join(B, "_ctx_verdict_d0.json"), encoding="utf-8"))["results"]

def winof(r):
    x = r.get("verdict"); return x.get("win", 0) if isinstance(x, dict) else 0
vi = {r["i"]: (winof(r), r["verdict"].get("loss", 0)) for r in vd}

bylv = {}
for i, snap in enumerate(pool):
    if snap["level"] not in levels:
        continue
    w, l = vi.get(i, (1.0, 0.0))
    e = dict(snap); e["judge_index"] = i; e["judge_win"] = w; e["judge_loss"] = l
    bylv.setdefault(snap["level"], []).append(e)

out = []
for lv in levels:
    rows = sorted(bylv.get(lv, []), key=lambda e: e["judge_win"])
    out.extend(rows[:2])

json.dump({"meta": {"source": "_pool_s29ctx_d0.json", "criterion": "timeout>=0.33 & loss<30%",
                    "levels": levels, "n_levels": len(levels)}, "runs": out},
          open(os.path.join(B, "_timeout_decks.json"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=1)
print("池子 %d 套 / %d 关 → runs/_timeout_decks.json" % (len(out), len(levels)))
for lv in levels:
    rs = [e for e in out if e["level"] == lv]
    print("  %-16s %d 套 judge_win=%s" % (lv, len(rs), [round(e["judge_win"], 2) for e in rs]))
