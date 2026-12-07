# -*- coding: utf-8 -*-
"""把店长 12-07 通关那局的 13 场真实战斗转成 combo_train 的题面池。

字段对齐 collect_decks.py：level/tier/hp/max_hp/relics/deck/deck_cards/difficulty。
末战（启示者）用 run_records.json 的完整卡字典补回附魔。
"""
import io
import json
import os
import sys

import _human_deck_eval as hde

SIM = os.path.dirname(os.path.abspath(__file__))
HUMAN_RELICS = hde.HUMAN_RELICS

battles = hde.human_battles()
base_cards = {int(c["id"]): c for c in json.load(
    io.open("E:/work/card_rogue/cards.json", encoding="utf-8"))["cards"]}

# 末战精确卡（带附魔）
rrp = os.path.join(os.path.expanduser("~"), "AppData", "Roaming", "Godot",
                   "app_userdata", "卡牌肉鸽", "run_records.json")
rr = json.load(io.open(rrp, encoding="utf-8"))
final = [r for r in rr if r.get("time", "").startswith("2026-12-07T20:37:29") and r.get("result") == "win"]
exact = {}
if final:
    for c in final[-1]["deck"]:
        d = dict(base_cards[int(c["id"])])
        d["enchant"] = str(c.get("e") or "")
        exact[int(c["id"])] = d

out = []
for b in battles:
    deck = [int(x) for x in b["deck"]]
    is_final = b["level"] == "启示者"
    if is_final and exact:
        dcards = []
        for cid in deck:
            d = dict(exact.get(cid, base_cards.get(cid, {"id": cid})))
            dcards.append(d)
    else:
        dcards = [dict(base_cards.get(cid, {"id": cid})) for cid in deck]
    out.append({
        "level": b["level"], "tier": b["tier"], "layer": 3 if is_final else 1,
        "hp": b["hp"], "max_hp": b["max_hp"], "relics": HUMAN_RELICS,
        "difficulty": 13, "deck": deck, "deck_cards": dcards,
        "won": bool(b["human_win"]),
    })

p = os.path.join(SIM, "runs", "_combo_human13.json")
json.dump({"meta": {"source": "12-07 human clear run", "games": 1,
                    "solver": "human", "final_enchanted": bool(exact)},
           "runs": out}, open(p, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
print("wrote %s (%d combos), final enchanted=%s" % (p, len(out), bool(exact)))
for b in out:
    print("  %-12s %-8s hp %3d/%3d deck %2d  win=%s" %
          (b["level"], b["tier"], b["hp"], b["max_hp"], len(b["deck"]), b["won"]))
