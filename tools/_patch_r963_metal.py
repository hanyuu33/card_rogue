# -*- coding: utf-8 -*-
"""R963：金属龙 9018 数值 6/21 -> 21/16（程1 速1 不变）。"""
ROOT = "E:/work/card_rogue/"


def patch(rel, pairs):
    p = ROOT + rel
    b = open(p, "rb").read()
    crlf = b"\r\n" in b
    for old, new in pairs:
        if crlf:
            old = old.replace("\n", "\r\n")
            new = new.replace("\n", "\r\n")
        ob, nb = old.encode("utf-8"), new.encode("utf-8")
        n = b.count(ob)
        assert n == 1, "%s: count=%d for %r" % (rel, n, old[:60])
        b = b.replace(ob, nb)
    open(p, "wb").write(b)
    print("OK", rel, len(pairs))


patch("cards.json", [(
    '"id": 9018,\n      "name": "金属龙",\n      "kind": "盟友",\n      "cost": 5,\n      "power": 6,\n      "health": 21,',
    '"id": 9018,\n      "name": "金属龙",\n      "kind": "盟友",\n      "cost": 5,\n      "power": 21,\n      "health": 16,',
)])

patch("scripts/test_engine.gd", [
    ('nc_metal.card_name == "金属龙" and nc_metal.cost == 5 and nc_metal.power == 6',
     'nc_metal.card_name == "金属龙" and nc_metal.cost == 5 and nc_metal.power == 21'),
    ("nc_metal.health == 21 and nc_metal.attack_range == 1",
     "nc_metal.health == 16 and nc_metal.attack_range == 1"),
    ('"金属龙：事件卡 5 费 6/21 程1 速1（不可奖励获取）"',
     '"金属龙：事件卡 5 费 21/16 程1 速1（不可奖励获取）"'),
    ("metal_struggle.cost == 5 and metal_struggle.power == 6",
     "metal_struggle.cost == 5 and metal_struggle.power == 21"),
    ("metal_struggle.health == 21,",
     "metal_struggle.health == 16,"),
    ('"金属龙：事件卡 5 费 6/21（稀有度 5 = 事件）"',
     '"金属龙：事件卡 5 费 21/16（稀有度 5 = 事件）"'),
])

print("ALL DONE")
