"""R1400 六臂完整性核查：面板 seed、层级、预算填充、配置一致性、初始权重。"""
import hashlib
import json
import os

ARMS = [("P1NEW", 150901, 150000), ("P1OLD0", 150901, 150000),
        ("P2NEW", 151901, 151000), ("P2OLD0", 151901, 151000),
        ("P3NEW", 152901, 152000), ("P3OLD0", 152901, 152000)]
KEYS = ["freeze_macro", "battle_step_budget", "intel", "macro", "battle", "diff",
        "iters", "episodes", "games", "eval_every", "seed", "eval_seed",
        "strict_keys", "workers", "l2_course"]
ROOT = "runs/_exp1400"


def h(p):
    return hashlib.sha256(open(p, "rb").read()).hexdigest()[:16]


base = None
print("=== per-arm integrity ===")
for a, root, panel in ARMS:
    c = json.load(open(f"{ROOT}/{a}/config.json", encoding="utf-8"))
    rows = json.load(open(f"{ROOT}/{a}/eval_016.json", encoding="utf-8"))
    seeds = sorted(int(r["seed"]) for r in rows)
    panel_ok = seeds == list(range(panel, panel + 96))
    lay = {}
    for r in rows:
        lay[r["layer"]] = lay.get(r["layer"], 0) + 1
    boss = sum(1 for r in rows if (r.get("rooms") or {}).get("boss", {}).get("n", 0) > 0)
    trp = f"{ROOT}/{a}/train_016.json"
    bs = []
    if os.path.exists(trp):
        tr = json.load(open(trp, encoding="utf-8"))
        bs = sorted({t.get("battle_steps") for t in tr})
    mw = f"{ROOT}/{a}/macro_000.pt"
    print(a, "panel_ok", panel_ok, "n", len(rows), "layers", lay, "boss", boss,
          "train_battle_steps_set", bs, "macro000", h(mw) if os.path.exists(mw) else "NA")
    cfg = {k: c.get(k) for k in KEYS}
    if base is None:
        base = cfg
    else:
        d = {k: (base[k], cfg[k]) for k in KEYS if base[k] != cfg[k]}
        print("   cfg_diff_vs_P1NEW", d)
