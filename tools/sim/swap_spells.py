# -*- coding: utf-8 -*-
"""把卡组里的「技能」换成同费「盟友」，用来回答一个问题：

    技能卡在这个 sim 里到底是**战力**还是**废卡**？

为什么要问：`stats_s12/s13` 里技能被提供 37~42%、只抓 0~0.5%，而训练用的卡组池
（`decks_g21.json`，来自 index baseline 的 421 副牌）里 **38.2% 是技能**。
两边差得这么远，只有两种解释：

  ① 局外编码看不见技能的价值（`power/health` 全 0，战力只写在 effect_text 里）
     → 抓牌瞎了，这是 R1035 要修的 bug；
  ② 技能真的弱（2 费 17 伤的一次性法术打不过 4 费 3/40 的永久身板）
     → 那是**游戏平衡**问题，局外模型是对的，不该硬掰。

判据：同一批卡组、同一个关卡、同一个六行贪心，只把技能换成同费盟友：
    胜率明显上升 → ②（技能偏弱）；基本持平 → ①（编码有盲区）。

用法：
    python swap_spells.py --src runs/decks_g21.json --out runs/decks_nospell.json
    python eval_by_level.py --policy heuristic --tiers "普通·难" \
        --decks runs/decks_g21.json      --games 12 --port 8805
    python eval_by_level.py --policy heuristic --tiers "普通·难" \
        --decks runs/decks_nospell.json  --games 12 --port 8805
"""

import argparse
import json
import os

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))


def load_cards():
    path = os.path.join(ROOT, "cards.json")
    with open(path, encoding="utf-8") as f:
        raw = json.load(f)
    items = raw.get("cards", raw) if isinstance(raw, dict) else raw
    return [c for c in items if isinstance(c, dict) and c.get("id") is not None]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="runs/decks_g21.json")
    ap.add_argument("--out", default="runs/decks_nospell.json")
    ap.add_argument("--only-tiers", default="普通·易,普通·难")
    # 反向对照（盟友 → 技能）：用来断「是不是只要换牌就会崩」这个混淆。
    # 如果两个方向都掉一大截，说明崩的不是卡种强弱，而是「卡组配套被拆了」；
    # 只有「技能→盟友」掉、「盟友→技能」不掉，才能说技能真的更强。
    ap.add_argument("--src-kind", default="技能")
    ap.add_argument("--dst-kind", default="盟友")
    args = ap.parse_args()

    cards = load_cards()
    by_id = {int(c["id"]): c for c in cards}
    # 同费候选：按 (power + health/4) 排序取中间偏上的一档，避免挑极端
    tgt = {}
    for c in cards:
        if c.get("kind") != args.dst_kind:
            continue
        cost = int(c.get("cost") or 0)
        tgt.setdefault(cost, []).append(c)
    for cost, lst in tgt.items():
        lst.sort(key=lambda c: (int(c.get("power") or 0)
                                + int(c.get("health") or 0) / 4.0,
                                int(c["id"])))
    sub = {}
    misses = 0
    for c in cards:
        if c.get("kind") != args.src_kind:
            continue
        cost = int(c.get("cost") or 0)
        pool = tgt.get(cost)
        if not pool:
            misses += 1
            continue
        sub[int(c["id"])] = int(pool[len(pool) // 2]["id"])

    with open(os.path.join(SIM, args.src), encoding="utf-8") as f:
        data = json.load(f)
    tiers = set(t.strip() for t in args.only_tiers.split(",") if t.strip())
    n_swap = n_deck = 0

    def conv(node):
        """就地替换一个 deck 序列里的 id；兼容 int 与 dict 两种写法。"""
        nonlocal n_swap
        out = []
        for x in node:
            if isinstance(x, dict):
                cid = int(x.get("id", 0))
                if cid in sub:
                    y = dict(x)
                    y["id"] = sub[cid]
                    n_swap += 1
                    out.append(y)
                else:
                    out.append(x)
            else:
                cid = int(x)
                if cid in sub:
                    n_swap += 1
                    out.append(sub[cid])
                else:
                    out.append(cid)
        return out

    for r in data.get("runs", []):
        if tiers and r.get("tier") not in tiers:
            continue
        for key in ("deck", "deck_cards"):
            if isinstance(r.get(key), list) and r[key]:
                r[key] = conv(r[key])
        n_deck += 1

    data.setdefault("meta", {})["swapped"] = True
    data["meta"]["spell_sub"] = len(sub)
    data["meta"]["spell_no_cost"] = misses
    with open(os.path.join(SIM, args.out), "w", encoding="utf-8") as f:
        json.dump(data, f)
    print("替换表 %d 种技能（无同费盟友 %d 种）；改到 %d 副牌、共 %d 张"
          % (len(sub), misses, n_deck, n_swap))
    print("写入 %s" % os.path.join(SIM, args.out))


if __name__ == "__main__":
    main()
