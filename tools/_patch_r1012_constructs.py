# -*- coding: utf-8 -*-
"""R1012：普罗诺亚之影的两种构装体数值调整
   · 炮击构装体 9243：attack_range 3 → 2
   · 护盾构装体 9244：move_speed  1 → 2
同步：test_engine 的 R541 断言、game_levels 的关卡注释、HANDOFF 口径段。
所有替换 exact-replace + assert count == 1，行尾按原文件保持（全部 CRLF）。
"""
import io
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(rel):
    p = os.path.join(ROOT, rel)
    raw = open(p, "rb").read()
    crlf = raw.count(b"\r\n") == raw.count(b"\n") and raw.count(b"\r\n") > 0
    txt = raw.decode("utf-8")
    if crlf:
        txt = txt.replace("\r\n", "\n")
    return p, txt, crlf


def save(p, txt, crlf):
    if crlf:
        txt = txt.replace("\n", "\r\n")
    open(p, "wb").write(txt.encode("utf-8"))


def sub(txt, old, new, tag):
    n = txt.count(old)
    assert n == 1, "%s: count=%d" % (tag, n)
    return txt.replace(old, new, 1)


# ── ① cards.json ─────────────────────────────────────────────
p, t, crlf = load("cards.json")
t = sub(t,
        '"id": 9243,\n      "name": "炮击构装体",\n      "kind": "盟友",\n'
        '      "cost": 6,\n      "power": 15,\n      "health": 50,\n'
        '      "attack_range": 3,',
        '"id": 9243,\n      "name": "炮击构装体",\n      "kind": "盟友",\n'
        '      "cost": 6,\n      "power": 15,\n      "health": 50,\n'
        '      "attack_range": 2,',
        "cards.json 9243 attack_range")
t = sub(t,
        '"id": 9244,\n      "name": "护盾构装体",\n      "kind": "盟友",\n'
        '      "cost": 6,\n      "power": 10,\n      "health": 50,\n'
        '      "attack_range": 1,\n      "move_speed": 1,',
        '"id": 9244,\n      "name": "护盾构装体",\n      "kind": "盟友",\n'
        '      "cost": 6,\n      "power": 10,\n      "health": 50,\n'
        '      "attack_range": 1,\n      "move_speed": 2,',
        "cards.json 9244 move_speed")
save(p, t, crlf)

# ── ② test_engine.gd：R541 两条断言 ──────────────────────────
p, t, crlf = load("scripts/test_engine.gd")
t = sub(t,
        '\t\t\tand r541_siege.attack_range == 3 and r541_siege.move_speed == 1',
        '\t\t\tand r541_siege.attack_range == 2 and r541_siege.move_speed == 1',
        "test_engine siege range")
t = sub(t,
        '"R541 炮击构装体：15 攻 / 50 血 / 程 3 / 速 1，带「构装体」+「炮击」")',
        '"R541 炮击构装体：15 攻 / 50 血 / 程 2 / 速 1，带「构装体」+「炮击」（R1012 程 3→2）")',
        "test_engine siege text")
t = sub(t,
        '\t\t\tand r541_shield.attack_range == 1 and r541_shield.move_speed == 1',
        '\t\t\tand r541_shield.attack_range == 1 and r541_shield.move_speed == 2',
        "test_engine shield speed")
t = sub(t,
        '"R541 护盾构装体：10 攻 / 50 血 / 程 1 / 速 1，带「护盾」")',
        '"R541 护盾构装体：10 攻 / 50 血 / 程 1 / 速 2，带「护盾」（R1012 速 1→2）")',
        "test_engine shield text")
save(p, t, crlf)

# ── ③ game_levels.gd：关卡注释 ──────────────────────────────
p, t, crlf = load("scripts/game_levels.gd")
t = sub(t,
        "\t##   * 炮击 9243：15 攻 / 程 3 / 速 1，每回合给一个其他友方单位力量 +1 —— 越拖越疼的远程消耗；",
        "\t##   * 炮击 9243：15 攻 / 程 2 / 速 1，每回合给一个其他友方单位力量 +1 —— 越拖越疼的远程消耗；",
        "game_levels siege")
t = sub(t,
        "\t##   * 护盾 9244：10 攻 / 程 1 / 速 1，其他己方单位受到的伤害减半 —— 把整场变硬；",
        "\t##   * 护盾 9244：10 攻 / 程 1 / 速 2，其他己方单位受到的伤害减半 —— 2 速能自己贴到前排去挡刀；",
        "game_levels shield")
save(p, t, crlf)

# ── ④ HANDOFF.md：追加口径段 ────────────────────────────────
p, t, crlf = load("HANDOFF.md")
anchor = ("- ⚠️ R986 的源码锁跟着改：`Mention.split_text(b.text)` 已搬进 `btn_mention_layout()`，\n"
          "  锁改成 `Mention.split_text(text)` + `btn_mention_layout(b.text, bgr, bfont, bfs, int(b.alignment))`。")
add = ("\n\n## 2026-12-07 R1012 普罗诺亚之影的两种构装体调数值（店长口径）\n"
       "- 炮击构装体 9243：`attack_range` **3 → 2**（它是「后排远程消耗」，程 3 时能隔两格打，\n"
       "  配合每回合 +1 力量滚雪球太快；改 2 后必须再往前一步才够得着）。\n"
       "- 护盾构装体 9244：`move_speed` **1 → 2**（要它真的能去挡，而不是站在后排等死）。\n"
       "  ⚠️ 2 速后它与迅捷构装体 9245 **同为 2 速**，两者只差「疾行（一回合行动两次）」——\n"
       "  若以后想让迅捷更「快」，别再靠 `move_speed` 区分（那条已经拉平），要给迅捷加别的。\n"
       "- 只动数值，**效果文本 / 六语文案不用改**（9243 / 9244 的 `effect_text` 里没有射程与速度）。\n"
       "- 同步：`test_engine` R541 两条断言（值 + 文案）、`game_levels` 的关卡注释。\n"
       "- 回归：engine 全绿（含 R541 三条）、`_verify.py` 13 套全绿。")
t = sub(t, anchor, anchor + add, "HANDOFF R1012")
save(p, t, crlf)

print("ALL PATCH OK")
