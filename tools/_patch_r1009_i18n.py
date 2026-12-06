# -*- coding: utf-8 -*-
"""R1009 续：i18n 剩余语种（es / ru / pt / zh_canonical / zh_hant）—— 用整段锚点。"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

def load(p):
    raw = open(p, "rb").read()
    crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
    txt = raw.decode("utf-8")
    if crlf:
        txt = txt.replace("\r\n", "\n")
    return txt, crlf

def save(p, txt, crlf):
    if crlf:
        txt = txt.replace("\r\n", "\n").replace("\n", "\r\n")
    open(p, "wb").write(txt.encode("utf-8"))

PAIRS = [
("i18n/cards_es.json",
 "Invoca un Gólem en tu mitad del campo. La primera vez que uses una carta de Habilidad cada turno, esta carta de la mano cuesta -1 este turno.",
 "Invoca un Gólem en tu mitad del campo. La primera vez que uses una carta de Habilidad cada turno, esta carta de la mano cuesta 1 menos este combate."),
("i18n/cards_ru.json",
 "Призвать голема на свою половину поля. При первом розыгрыше навыка за ход стоимость этой карты в руке -1 до конца хода.",
 "Призвать голема на свою половину поля. При первом розыгрыше навыка за ход стоимость этой карты в руке снижена на 1 до конца партии."),
("i18n/cards_pt.json",
 "Invoque um Golem na sua metade do campo. Ao usar a primeira Habilidade de cada turno, esta carta recebe Custo -1 neste turno se estiver na Mão.",
 "Invoque um Golem na sua metade do campo. Ao usar a primeira Habilidade de cada turno, esta carta recebe Custo -1 nesta partida se estiver na Mão."),
("i18n/zh_canonical.json",
 "在己方半场召唤一个魔像。每回合第一次使用技能卡时，手牌的这张卡本回合费用 -1。",
 "在己方半场召唤一个魔像。每回合第一次使用技能卡时，手牌的这张卡本局费用 -1。"),
("i18n/cards_zh_hant.json",
 "在己方半場召喚一個魔像。每回合第一次使用技能卡時，手牌的這張卡本回合費用 -1。",
 "在己方半場召喚一個魔像。每回合第一次使用技能卡時，手牌的這張卡本局費用 -1。"),
]

for p, old, new in PAIRS:
    txt, crlf = load(p)
    n = txt.count(old)
    if n != 1:
        print("!! %s count=%d" % (p, n))
        sys.exit(1)
    save(p, txt.replace(old, new, 1), crlf)
    print("ok", p)

print("DONE")
