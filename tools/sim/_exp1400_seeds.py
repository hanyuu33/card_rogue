"""R1400 实验轴固化 + 历史交集核查（只读，不训练）。

按 codex 14:1x 裁决：
  训练根 150901 / 151901 / 152901，各 16x24=384 个训练 seed（random.Random(root).sample 同 joint_ppo）
  评估面板 150000-150095 / 151000-151095 / 152000-152095（各 96）
必须：三组训练 seed 批内唯一、三组之间零交集、与历史全部 seed 零交集、评估面板与历史零交集、
      训练 seed 不落在任何评估面板内、评估面板之间零交集。

输出 `_exp1400_seeds.json` + 人读摘要。
"""
import json
from pathlib import Path
import random

ROOTS = [(150901, 150000), (151901, 151000), (152901, 152000)]
ITERS, EPISODES, GAMES = 16, 24, 96
OUT = Path("_exp1400_seeds.json")


def train_seeds(root):
    return random.Random(root).sample(range(10**9 + 1, 2 * 10**9), ITERS * EPISODES)


def main():
    panels = {}
    trains = {}
    for root, panel in ROOTS:
        trains[root] = train_seeds(root)
        panels[root] = list(range(panel, panel + GAMES))

    hist = set()
    hist_panels = set()
    files = 0
    for path in Path("runs").rglob("*.json"):
        name = path.name
        if not (name.startswith("train_") or name.startswith("eval_") or name == "config.json"):
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
        except Exception:
            continue
        files += 1
        if not isinstance(data, list):
            continue
        for row in data:
            if isinstance(row, dict) and isinstance(row.get("seed"), int):
                hist.add(row["seed"])
                if name.startswith("eval_"):
                    hist_panels.add(row["seed"])

    rep = dict(roots=[r for r, _ in ROOTS], files_scanned=files,
               historical_seeds=len(hist), historical_eval_seeds=len(hist_panels),
               per_root={}, verdict={})
    ok = True
    for root, panel in ROOTS:
        tr = trains[root]
        pa = panels[root]
        rec = dict(panel_start=panel, panel_end=panel + GAMES - 1,
                   train_unique=len(set(tr)), train_in_hist=len(set(tr) & hist),
                   panel_in_hist=len(set(pa) & hist_panels),
                   train_in_panel=len(set(tr) & set(pa)),
                   train_first3=tr[:3], train_last=tr[-1])
        rep["per_root"][str(root)] = rec
        ok &= (rec["train_unique"] == ITERS * EPISODES and rec["train_in_hist"] == 0
               and rec["panel_in_hist"] == 0 and rec["train_in_panel"] == 0)

    cross_train = (set(trains[150901]) & set(trains[151901])) | \
                  (set(trains[150901]) & set(trains[152901])) | \
                  (set(trains[151901]) & set(trains[152901]))
    cross_panel = (set(panels[150901]) & set(panels[151901])) | \
                  (set(panels[150901]) & set(panels[152901])) | \
                  (set(panels[151901]) & set(panels[152901]))
    rep["cross"] = dict(train_overlap=len(cross_train), panel_overlap=len(cross_panel),
                        panel_vs_all_train=len((set(panels[150901]) | set(panels[151901])
                                                | set(panels[152901]))
                                               & (set(trains[150901]) | set(trains[151901])
                                                  | set(trains[152901]))))
    ok &= rep["cross"]["train_overlap"] == 0 and rep["cross"]["panel_overlap"] == 0
    ok &= rep["cross"]["panel_vs_all_train"] == 0

    rep["verdict"]["ok"] = bool(ok)
    rep["seeds"] = {str(root): dict(train=trains[root], panel=panels[root]) for root in trains}
    OUT.write_text(json.dumps(rep, ensure_ascii=False, indent=1), encoding="utf-8")
    print(json.dumps({k: rep[k] for k in ("files_scanned", "historical_seeds",
                                          "historical_eval_seeds", "per_root", "cross")},
                     ensure_ascii=False, indent=1))
    print("EXP1400_SEEDS " + ("OK" if ok else "FAIL"))


if __name__ == "__main__":
    main()
