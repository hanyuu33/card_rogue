# -*- coding: utf-8 -*-
"""R962：英雄 9023 数值调整 5/25/1/1 -> 25/21/1/2，同步全部文本口。"""
import io, sys, json

ROOT = "E:/work/card_rogue/"

def patch(rel, pairs, enc="utf-8"):
    p = ROOT + rel
    b = open(p, "rb").read()
    crlf = b"\r\n" in b
    for old, new in pairs:
        if crlf:
            old = old.replace("\n", "\r\n")
            new = new.replace("\n", "\r\n")
        ob = old.encode(enc)
        nb = new.encode(enc)
        n = b.count(ob)
        assert n == 1, "%s: count=%d for %r" % (rel, n, old[:80])
        b = b.replace(ob, nb)
    open(p, "wb").write(b)
    print("OK", rel, len(pairs))

# 1) cards.json：整块改，避免误伤别的卡
patch("cards.json", [(
    '"power": 5,\n      "health": 25,\n      "attack_range": 1,\n      "move_speed": 1,',
    '"power": 25,\n      "health": 21,\n      "attack_range": 1,\n      "move_speed": 2,',
)])

# 2) 事件叙事运行时文案
patch("scripts/event_scene.gd", [(
    "就能换回一位「英雄」——5 费 5 力 25 血，只是它上场时，",
    "就能换回一位「英雄」——5 费 25 力 21 血，只是它上场时，",
)])

# 3) 叙事源脚本（权威母本）
patch("i18n/build_narrative_source.py", [(
    "就能换回一位「英雄」——5 费 5 力量 25 生命，只是它上场时，",
    "就能换回一位「英雄」——5 费 25 力量 21 生命，只是它上场时，",
)])

# 4) 中文母本
patch("i18n/narrative_zh_canonical.json", [(
    "就能换回一位「英雄」——5 费 5 力量 25 生命，只是它上场时，",
    "就能换回一位「英雄」——5 费 25 力量 21 生命，只是它上场时，",
)])

# 5) 三语译文
patch("i18n/narrative_en.json", [(
    'a \\"Hero\\" in return—5 Cost, 5 Power, 25 Health. But when you play it,',
    'a \\"Hero\\" in return—5 Cost, 25 Power, 21 Health. But when you play it,',
)])
patch("i18n/narrative_ja.json", [(
    "「英雄」を1枚得る——5コスト・攻撃力5・HP25。ただし場に出す時、",
    "「英雄」を1枚得る——5コスト・攻撃力25・HP21。ただし場に出す時、",
)])
patch("i18n/narrative_es.json", [(
    "un «Héroe»: 5 Coste, 5 Poder, 25 Vida. Pero al jugarlo,",
    "un «Héroe»: 5 Coste, 25 Poder, 21 Vida. Pero al jugarlo,",
)])

# 6) 别名映射：key = 运行时旧串，value = 母本旧串；整行替换
patch("i18n/source_aliases.json", [(
    '"一块巨大的告示牌立在路中央，上面龙飞凤舞地写着五个大字：绝赞五换一！\\n交出卡组里 5 张「不同名」的卡（随机挑 5 种，每种各 1 张），\\n就能换回一位「英雄」——5 费 5 力 25 血，只是它上场时，\\n你必须额外丢弃 4 张手牌作为代价。\\n卡组里凑不出 5 种不同的卡时，这笔买卖做不成，只能转身离开。": "一块巨大的告示牌立在路中央，上面龙飞凤舞地写着五个大字：绝赞五换一！\\n交出卡组里 5 张「不同名」的卡（按各同名卡数量的平方根加权，无放回随机挑 5 种，每种各 1 张），\\n就能换回一位「英雄」——5 费 5 力量 25 生命，只是它上场时，\\n你必须额外丢弃 4 张手牌作为代价。\\n卡组里凑不出 5 种不同的卡时，这笔买卖做不成，只能转身离开。"',
    '"一块巨大的告示牌立在路中央，上面龙飞凤舞地写着五个大字：绝赞五换一！\\n交出卡组里 5 张「不同名」的卡（随机挑 5 种，每种各 1 张），\\n就能换回一位「英雄」——5 费 25 力 21 血，只是它上场时，\\n你必须额外丢弃 4 张手牌作为代价。\\n卡组里凑不出 5 种不同的卡时，这笔买卖做不成，只能转身离开。": "一块巨大的告示牌立在路中央，上面龙飞凤舞地写着五个大字：绝赞五换一！\\n交出卡组里 5 张「不同名」的卡（按各同名卡数量的平方根加权，无放回随机挑 5 种，每种各 1 张），\\n就能换回一位「英雄」——5 费 25 力量 21 生命，只是它上场时，\\n你必须额外丢弃 4 张手牌作为代价。\\n卡组里凑不出 5 种不同的卡时，这笔买卖做不成，只能转身离开。"',
)])

# 7) 测试断言
patch("scripts/test_engine.gd", [
    ("and hero_card.power == 5 and hero_card.health == 25",
     "and hero_card.power == 25 and hero_card.health == 21"),
    ("and hero_card.attack_range == 1 and hero_card.move_speed == 1",
     "and hero_card.attack_range == 1 and hero_card.move_speed == 2"),
    ('"英雄：事件卡 5 费 5/25 程1 速1（稀有度 5 = 事件）"',
     '"英雄：事件卡 5 费 25/21 程1 速2（稀有度 5 = 事件）"'),
])

# 8) 注释
patch("scripts/run_state.gd", [(
    "5 费 5/25 程1 速1，须弃 4 张手牌才能使用",
    "5 费 25/21 程1 速2，须弃 4 张手牌才能使用",
)])

print("ALL DONE")
