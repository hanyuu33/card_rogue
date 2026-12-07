# -*- coding: utf-8 -*-
"""R1022 自检：带/不带 SIM_OBS_CTX，编码维度与值域是否都正常。"""
import os

import numpy as np

import encode
import macro_encode as me

obs = {
    "turn": 3, "hp": 40, "max_hp": 56, "hp_opp": 30, "max_hp_opp": 60, "energy": 3,
    "hand": [{"id": 8002, "kind": "盟友", "cost": 1, "pow": 3, "hp": 2, "payable": True}],
    "board": [{"r": 0, "c": 1, "own": 1, "id": 8002, "pow": 3, "hp": 2, "max_hp": 2,
               "tap": 0, "moved": 0, "fort": 0, "rng": 1, "spd": 1}],
    "deck_size": 5, "discard_size": 2, "relics": [6022, 6041],
    "deck_ids": [8002, 8002, 9071], "discard_ids": [9002], "void_ids": [9017],
    "ctx": {"cls": "森林精魄", "choco": 7, "layer": 2, "gold": 130, "node": 17,
            "boss": 9124, "tools": [6041], "next": ["elite", "shop"]},
}
v = encode.encode_state(obs)
print("[battle] CTX=%s STATE_DIM=%d shape=%s nan=%s min=%.3f max=%.3f nonzero=%d"
      % (encode.OBS_CTX, encode.STATE_DIM, v.shape, np.isnan(v).any(),
         v.min(), v.max(), int((v != 0).sum())))

run = {"layer": 2, "hp": 40, "max_hp": 56, "gold": 130, "deck": 5,
       "deck_ids": [8002, 8002, 9071], "chocolate": 7, "difficulty": 13,
       "keys": 1, "keys_all": 0, "third_open": 0, "relics": [6022, 6041],
       "tools": [6041], "cls": "森林精魄", "boss": 9124,
       "n_battles": 4, "n_won": 4, "phi": -1, "phi_prog": 6}
o = {"run": run, "opts": [], "scene": "map", "step": 12,
     "pending_rewards": 0, "done": False, "battle": False}
g = me.encode_global(o)
print("[macro ] CTX=%s GLOBAL_DIM=%d shape=%s nan=%s min=%.3f max=%.3f nonzero=%d"
      % (me.OBS_CTX, me.GLOBAL_DIM, g.shape, np.isnan(g).any(),
         g.min(), g.max(), int((g != 0).sum())))
