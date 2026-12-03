# -*- coding: utf-8 -*-
"""R985：机械之心选人界面文案去掉「素体费用」+ 回收 2 费 → 1 费。

改动点（每处 assert 命中 1 次）：
  1) player_class.gd  _desc_zh：2 张 0 费的素体 → 2 张素体
  2) i18n/noncard_zh_canonical.json：2 张 1 费的素体 → 2 张素体
  3) i18n/noncard_{en,es,ja,pt,ru}.json：同步删掉费用限定
  4) cards.json 8064 回收：cost 2 → 1
  5) game_engine.gd / test_engine.gd / test_smoke.gd：注释与断言跟着改
"""
import io
import re
import sys

ROOT = "E:/work/card_rogue/"


def read(p):
    return io.open(ROOT + p, encoding="utf-8", newline="").read()


def write(p, s):
    io.open(ROOT + p, "w", encoding="utf-8", newline="").write(s)


def rep(p, old, new, cnt=1):
    s = read(p)
    if "\r\n" in s:                      # 补丁里写的是 \n，CRLF 文件现场转换
        old = old.replace("\n", "\r\n")
        new = new.replace("\n", "\r\n")
    n = s.count(old)
    assert n == cnt, "%s: 期望 %d 处，实际 %d 处 -> %r" % (p, cnt, n, old[:80])
    write(p, s.replace(old, new))
    print("OK  %-38s %r -> %r" % (p, old[:46], new[:46]))


# ── 1) 选人界面中文兜底串 ──
rep("scripts/player_class.gd", "2 张 0 费的素体", "2 张素体")

# ── 2) 中文规范串 ──
rep("i18n/noncard_zh_canonical.json", "2 张 1 费的素体", "2 张素体")

# ── 3) 其余五语 ──
rep("i18n/noncard_en.json",
    "2 Chassis cards in your Hand that cost 1 and are not discarded",
    "2 Chassis cards in your Hand that are not discarded")
rep("i18n/noncard_es.json",
    "2 cartas de Chasis de Coste 1 en la mano, que no se descartan",
    "2 cartas de Chasis en la mano, que no se descartan")
rep("i18n/noncard_ja.json",
    "1コストの「素体」を2枚手札に持ち",
    "「素体」を2枚手札に持ち")
rep("i18n/noncard_pt.json",
    "2 cartas de Chassi de Custo 1 na Mão",
    "2 cartas de Chassi na Mão")
rep("i18n/noncard_ru.json",
    "с 2 картами «Шасси» стоимостью 1 каждая.",
    "с 2 картами «Шасси».")

# ── 4) cards.json：只改 8064 那一块的 cost（保持原格式，不整篇 dump）──
s = read("cards.json")
i = s.index('"id": 8064')
j = s.index('"id":', i + 8) if '"id":' in s[i + 8:] else len(s)
block = s[i:j]
assert block.count('"cost": 2') == 1, "8064 块里 cost 不是唯一一次"
s = s[:i] + block.replace('"cost": 2', '"cost": 1') + s[j:]
write("cards.json", s)
print("OK  cards.json 8064 回收 cost 2 -> 1")

# ── 5) 注释与断言 ──
rep("scripts/game_engine.gd",
    "# ── R198：回收 8064（机械之心 2 费史诗技能：",
    "# ── R198：回收 8064（机械之心 1 费史诗技能：")
rep("scripts/game_engine.gd",
    "## 「回收」（8064，R198，机械之心 2 费史诗）的两段施放入口：",
    "## 「回收」（8064，R198，机械之心 1 费史诗）的两段施放入口：")

rep("scripts/test_engine.gd",
    "# ---- R198：回收 8064（机械之心 2 费史诗：",
    "# ---- R198：回收 8064（机械之心 1 费史诗：")
rep("scripts/test_engine.gd",
    'r198_rc.kind == "技能" and r198_rc.cost == 2',
    'r198_rc.kind == "技能" and r198_rc.cost == 1')
rep("scripts/test_engine.gd",
    '"R198 回收：技能 / 2 费 / 史诗 /',
    '"R198 回收：技能 / 1 费 / 史诗 /')
rep("scripts/test_engine.gd",
    "check(r198_e1.state.energy == 3,",
    "check(r198_e1.state.energy == 4,")
rep("scripts/test_engine.gd",
    '"R198 回收：扣 2 费（费用 %d，期望 3）"',
    '"R198 回收：扣 1 费（费用 %d，期望 4）"')

# R292「变化」用例：原来把 2 写死（碰巧等于发明专家回费），改成读卡面费用
rep("scripts/test_engine.gd",
    "check(r292_e3.state.energy == 5 - 2 + GameEngine.INVENTION_REFUND,",
    "check(r292_e3.state.energy == 5 - repo.get_card(GameEngine.RECYCLE_ID).cost\n"
    "\t\t\t+ GameEngine.INVENTION_REFUND,")
rep("scripts/test_engine.gd",
    '"R292 回收算一次「变化」：发明专家回 %d 费（5 - 2 + %d = %d）" % [',
    '"R292 回收算一次「变化」：发明专家回 %d 费（5 - %d + %d = %d）" % [')
rep("scripts/test_engine.gd",
    "\t\t\t\tGameEngine.INVENTION_REFUND, GameEngine.INVENTION_REFUND,\n"
    "\n"
    "\t\t\t\tr292_e3.state.energy])",
    "\t\t\t\tGameEngine.INVENTION_REFUND, repo.get_card(GameEngine.RECYCLE_ID).cost,\n"
    "\n"
    "\t\t\t\tGameEngine.INVENTION_REFUND, r292_e3.state.energy])")

rep("scripts/test_smoke.gd",
    "if rc == null or rc.cost != 2 or rc.rarity != 2:",
    "if rc == null or rc.cost != 1 or rc.rarity != 2:")
rep("scripts/test_smoke.gd",
    '"回收：卡面应是 2 费史诗技能"',
    '"回收：卡面应是 1 费史诗技能"')
rep("scripts/test_smoke.gd",
    '\tif eng.state.energy != 3:\n\t\t_smoke_fail("回收：应扣 2 费（费用 %d，期望 3）" % eng.state.energy)',
    '\tif eng.state.energy != 4:\n\t\t_smoke_fail("回收：应扣 1 费（费用 %d，期望 4）" % eng.state.energy)')
rep("scripts/test_smoke.gd",
    "（扣 2 费）",
    "（扣 1 费）")

print("ALL DONE")
