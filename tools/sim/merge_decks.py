# -*- coding: utf-8 -*-
"""合并 / 清洗卡组快照池（R1011）。

为什么需要清洗：`collect_decks.py --hp0 400` 是**故意**把起点血量拉满去采
「打到精英/Boss 时的卡组」，代价是那些快照里的 `hp` 是假的（实测 268~408），
卡组也可能长到 57 张（现实里活不到那么久，中途就因为打不动而死了）。

清洗口径（只改「那一场开打时的血量」，**卡组与遗物一律不动**）：

    hp      : 夹到 [HP_LO, HP_HI]（整局实测分布：普通战进场 65~76，Boss 56 上下）
    max_hp  : 夹到 [60, 140]（难度 0 下上限一般在 90~125）
    deck    : 超过 MAX_DECK 张的整个丢掉（那不是「真实长出来的卡组」，是刷出来的）

用法：
    python merge_decks.py runs/decks.json runs/decks_deep.json -o runs/decks_all.json
"""

import argparse
import json
import os

HP_LO, HP_HI = 40, 110
MAXHP_LO, MAXHP_HI = 60, 140
MAX_DECK = 32


def load(path):
    with open(path, "r", encoding="utf-8") as f:
        d = json.load(f)
    return d.get("runs") or [] if isinstance(d, dict) else d


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("inputs", nargs="+")
    ap.add_argument("-o", "--out", default="runs/decks_all.json")
    ap.add_argument("--real-hp", default="",
                    help="这些文件里的 hp 是真的（不夹），其余文件夹到合法区间")
    args = ap.parse_args()
    real = set(x.strip() for x in args.real_hp.split(",") if x.strip())

    seen, out, dropped = set(), [], 0
    for p in args.inputs:
        keep_real = os.path.basename(p) in real or p in real
        for e in load(p):
            deck = [int(x) for x in (e.get("deck") or [])]
            cards = e.get("deck_cards") or []
            if not deck and cards:      # 只给了实例：id 从实例里取（去重与长度判断要用）
                deck = [int(c.get("id", 0)) for c in cards]
            if not deck or len(deck) > MAX_DECK:
                dropped += 1
                continue
            key = (str(e.get("level", "")), tuple(deck))
            if key in seen:
                dropped += 1
                continue
            seen.add(key)
            hp = int(e.get("hp") or 0)
            mx = int(e.get("max_hp") or 0)
            if not keep_real:
                hp = max(HP_LO, min(HP_HI, hp)) if hp > 0 else 80
                mx = max(MAXHP_LO, min(MAXHP_HI, mx)) if mx > 0 else max(hp, 100)
            out.append({
                "tier": str(e.get("tier", "?")),
                "tier_i": int(e.get("tier_i", -1)),
                "level": str(e.get("level", "")),
                "node": str(e.get("node", "")),
                "layer": int(e.get("layer", 1)),
                "hp": hp, "max_hp": mx,
                "keys": int(e.get("keys", 0)),
                "relics": [int(x) for x in (e.get("relics") or [])],
                "difficulty": int(e.get("difficulty", 0)),
                "deck": deck,
                "deck_cards": e.get("deck_cards") or [],
                "source": os.path.basename(p),
            })

    by = {}
    for e in out:
        by.setdefault(e["tier"], []).append(e)
    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump({"meta": {"inputs": args.inputs, "clean": sorted(real)},
                   "runs": out}, f, ensure_ascii=False, indent=1)

    print("合并 %d 份 → %s（丢弃/去重 %d）" % (len(out), args.out, dropped))
    for t in sorted(by):
        ds = [len(x["deck"]) for x in by[t]]
        print("  %-8s %3d 份 │ 卡组 %4.1f 张（%d~%d）│ HP %5.1f/%5.1f │ 遗物 %.1f"
              % (t, len(by[t]), sum(ds) / len(ds), min(ds), max(ds),
                 sum(x["hp"] for x in by[t]) / len(by[t]),
                 sum(x["max_hp"] for x in by[t]) / len(by[t]),
                 sum(len(x["relics"]) for x in by[t]) / len(by[t])))


if __name__ == "__main__":
    main()
