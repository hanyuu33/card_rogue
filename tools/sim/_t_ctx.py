# -*- coding: utf-8 -*-
"""R1022/R1023 自检：带/不带 SIM_OBS_CTX，编码维度与值域是否都正常。"""
import numpy as np

import encode
import macro_encode as me

obs = {
    "turn": 3, "hp": 40, "max_hp": 56, "hp_opp": 30, "max_hp_opp": 60, "energy": 3,
    "hand": [{"id": 8002, "kind": "盟友", "cost": 1, "pow": 3, "hp": 2, "payable": True}],
    "board": [{"r": 0, "c": 1, "own": 1, "id": 8002, "pow": 3, "hp": 2, "max_hp": 2,
               "tap": 0, "moved": 0, "fort": 0, "rng": 1, "spd": 1,
               "frozen": 1, "rooted": 2, "poison_l": 2, "poison_d": 3,
               "abuff": 2, "adebuff": 1, "guard": 1, "acts": 2,
               "affixes": ["嘲讽", "次元"]}],
    "deck_size": 5, "discard_size": 2, "relics": [6022, 6041],
    "deck_ids": [8002, 8002, 9071], "discard_ids": [9002], "void_ids": [9017],
    "effects_ids": [6011], "enemy_effects_ids": [6012], "new_ids": [9301],
    "full_ids": [8002, 8002, 9071, 9002, 9017, 6011, 8001],
    "turn_state": {"card_plays": 2, "skill_plays": 1, "effect_plays": 1,
                   "energy_spent": 4, "next_energy": 2, "next_draw": 1,
                   "cost_cut": 1, "ally_cut": 1, "next_ally_cut": 1,
                   "next_effect_cut": 1, "opp_energy": 3, "opp_card_plays": 1,
                   "void_count": 2},
    "ctx": {"cls": "森林精魄", "choco": 7, "layer": 2, "gold": 130, "node": 17,
            "boss": 9124, "tools": [6041], "next": ["elite", "shop"]},
}
v = encode.encode_state(obs)
print("[battle] CTX=%s STATE_DIM=%d shape=%s nan=%s min=%.3f max=%.3f nonzero=%d"
      % (encode.OBS_CTX, encode.STATE_DIM, v.shape, np.isnan(v).any(),
         v.min(), v.max(), int((v != 0).sum())))
if encode.OBS_CTX:
    # 上下文段必须真的被填：最后 5 块（消耗区/效果区/新牌/规模）非零数
    tail = v[encode.BASE_STATE_DIM:]
    print("        ctx 段非零 %d/%d" % (int((tail != 0).sum()), len(tail)))

run = {"layer": 2, "hp": 40, "max_hp": 56, "gold": 130, "deck": 5,
       "deck_ids": [8002, 8002, 9071], "chocolate": 7, "difficulty": 13,
       "keys": 1, "keys_all": 0, "third_open": 0, "relics": [6022, 6041],
       "tools": [6041], "cls": "森林精魄", "boss": 9124,
       "n_battles": 4, "n_won": 4, "phi": -1, "phi_prog": 6}
opts = [{"kind": "reward", "op": "pick", "card": 9071, "cost": 2, "ckind": "技能"},
        {"kind": "relic", "id": 6022},
        {"kind": "reward", "op": "claim", "relic": 6041}]
o = {"run": run, "opts": opts, "scene": "map", "step": 12,
     "pending_rewards": 1, "done": False, "battle": False}
g = me.encode_global(o)
m, n = me.encode_options(o)
print("[macro ] CTX=%s GLOBAL_DIM=%d shape=%s nan=%s min=%.3f max=%.3f nonzero=%d"
      % (me.OBS_CTX, me.GLOBAL_DIM, g.shape, np.isnan(g).any(),
         g.min(), g.max(), int((g != 0).sum())))
print("         OPT_DIM=%d opts=%d 候选身份非零行=%d"
      % (me.OPT_DIM, n, int(sum(1 for r in range(n)
                               if m[r, me.IDX_OPT_CARD_ID:me.IDX_OPT_RELIC_ID].any()
                               or m[r, me.IDX_OPT_RELIC_ID:].any()))))
