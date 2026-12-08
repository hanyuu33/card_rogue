import json

base = r"E:/work/card_rogue/tools/sim/runs/"
v = json.load(open(base + "_ctx_verdict_d0.json", encoding="utf-8"))
pool = json.load(open(base + "_pool_s29ctx_d0.json", encoding="utf-8"))
runs = pool["runs"]
low = [r for r in v["results"] if r["verdict"]["win"] < 0.5]

out = []
for r in low:
    s = dict(runs[r["i"]])
    s["judge_win"] = r["verdict"]["win"]
    s["judge_loss"] = r["verdict"]["loss"]
    s["judge_index"] = r["i"]
    out.append(s)

path = base + "_combo_ctx_low.json"
json.dump({"meta": {"src": "full-obs s29 decks judged by v19/best",
                    "pool": "_pool_s29ctx_d0.json",
                    "verdict": "_ctx_verdict_d0.json",
                    "criterion": "judge_win < 0.5",
                    "n": len(out)},
           "runs": out}, open(path, "w", encoding="utf-8"),
          ensure_ascii=False, indent=1)
print("wrote", path, len(out))
for s in out:
    print(s["judge_index"], s["level"], s["tier"], round(s["judge_win"], 2), len(s.get("deck") or []))
