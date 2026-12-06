# -*- coding: utf-8 -*-
"""打**一个回合**，然后停下来给我看结果（局内由我跟进，不放手跑整场）。

    python tick.py            # 按下面的策略打一手，打完 end，打印战况
    python tick.py --no-end   # 只出牌，不结束回合（想手动补刀时用）

策略（按顺序，每出一张都重新读局面，因为手牌下标会重排）：
  1. `削弱` / `寒冰` 这类控制 → 打**攻击力最高**的敌人（把 Boss 的攻击打没）；
  2. `攻击` 之类的伤害技能 → 打当前「最该打」的目标（能杀就杀，杀不了打血最少/威胁最大）；
  3. 有攻击力的盟友 → 空位放下去（射程内就能蹭输出）；
  4. **0 攻工事一律不打**（木栅栏这种占位牌，打了等于把费用扔了）。

为什么不用 pushrun.one_battle 一把梭：Boss 战每一步都值得看一眼（敌方 6 攻、每 3 回合
召一只 30 血骑士），脚本按固定顺序打会在「该留费还是该铺场」上做错。
"""
import re
import sys

import ai_cli as A
import fighter as F

WALL_BAD = ("木栅栏",)


def enemies(b):
    return [u for u in b["board"] if u["owner"] == "opponent"]


def focus(en, dmg):
    """当前该打谁。

    ① 这一发能带走的 → 挑攻击力最高的那只（少挨一轮打）；
    ② 场上有一只「血特别厚」的（≥100，通常就是 Boss）→ **集火它**。
       召唤出来的 30 血杂兵不值得花 6 张攻击去换，Boss 每回合都在削我们的血，
       谁先死决定这局。R998：tick 一开始按「血最少」打，三张攻击全喂给鸭子骑士，
       Boss 血线纹丝不动。
    ③ 其余 → 血最少的那只。
    """
    killable = [u for u in en if dmg and u["hp"] <= dmg]
    if killable:
        return max(killable, key=lambda u: (u["power"], -u["hp"]))
    big = max(en, key=lambda u: u["hp"])
    if big["hp"] >= 100:
        return big
    return F.pick_target(en, dmg)


def place_cell(b, hp=99):
    """放盟友的格子。

    ⚠️ 脆皮别放前线：3/8 的树人放到 r3 的敌人嘴边，一个敌方回合就被 4×2 打没了
    （R998 实测：连续两次「放树人 → r3c2」，下一帧树人就不见了，等于每回合白扔 3 费）。
    血 12 以上才往前顶，脆皮一律压后两行。
    """
    occ = {tuple(u["cell"]) for u in b["board"]}
    if hp >= 12:
        order = [(3, 2), (3, 1), (3, 0), (4, 2), (4, 1), (4, 0),
                 (2, 1), (2, 2), (2, 0), (5, 1), (5, 0), (5, 2)]
    else:
        order = [(5, 1), (5, 2), (5, 0), (4, 1), (4, 2), (4, 0),
                 (3, 1), (3, 0), (3, 2), (2, 1), (2, 2), (2, 0)]
    for r, c in order:
        if (r, c) not in occ:
            return (r, c)
    return None


def main(argv):
    no_end = "--no-end" in argv
    for _ in range(8):
        s = A.snapshot()
        b = s.get("battle") or {}
        if s.get("scene") != "battle" or b.get("side") != "self":
            print("（不在我方回合：%s）" % s.get("scene"))
            return 0
        txt = A.state()
        hs = F.hand_meta(b, txt)
        en = enemies(b)
        if not en:
            A.seq(["end"])
            return 0

        picks = []
        for h in hs:
            if not h["payable"]:
                continue
            if any(w in h["name"] for w in WALL_BAD):
                continue
            picks.append(h)

        # 排序：控制 → 伤害技能 → 有攻盟友
        def rank(h):
            if any(k in h["name"] for k in ("削弱", "寒冰")):
                return (0, 0, h["cost"])
            if h["kind"] in ("技能", "诅咒") and h["needs_target"]:
                return (1, -h["dmg"], h["cost"])
            if h["kind"] in ("技能", "诅咒"):
                return (2, -h["dmg"], h["cost"])
            if h["kind"] == "盟友" and h.get("power", 0) > 0:
                return (3, -h.get("power", 0), h["cost"])
            return (9, 0, 99)

        picks.sort(key=rank)
        if not picks:
            if no_end:
                print("（没有可出的牌）")
                return 0
            A.seq(["end"])
            print("— 无牌可出，结束回合")
            return 0

        h = picks[0]
        if h["kind"] in ("盟友", "工事"):
            m = re.search(r"\d+/(\d+)", h.get("text") or "")
            hp = int(m.group(1)) if m else 99
            cell = place_cell(b, hp)
            if not cell:
                break
            rep = A.play(["h%d:r%dc%d" % (h["i"], cell[0], cell[1])])
            print("  放 %s → r%dc%d" % (h["name"], cell[0], cell[1]))
        elif h["needs_target"]:
            if any(k in h["name"] for k in F.BUFF_CARDS):
                allies = [u for u in b["board"]
                          if u["owner"] == "self" and u["power"] > 0]
                if not allies:
                    break
                t = max(allies, key=lambda u: u["power"])
            elif any(k in h["name"] for k in ("削弱", "寒冰")):
                t = max(en, key=lambda u: u["power"])
            else:
                t = focus(en, h["dmg"])
            if not t:
                break
            rep = A.play(["h%d:r%dc%d" % (h["i"], t["cell"][0], t["cell"][1])])
            print("  %s → r%dc%d" % (h["name"], t["cell"][0], t["cell"][1]))
        else:
            rep = A.play(["h%d" % h["i"]])
            print("  %s（无目标）" % h["name"])
        ok = all(x.get("ok") and not x.get("stale") for x in rep.get("steps", []))
        if not ok:
            print("  ✗ %s 没打出去：%s" % (h["name"], rep.get("steps")))
            break

    if not no_end:
        A.seq(["end"])
    s = A.snapshot()
    b = s.get("battle") or {}
    if s.get("scene") == "battle":
        print("→ 回合 %s｜我方阶段 %s｜HP %s/%s｜费 %s｜敌：" % (
            b.get("turn"), b.get("side"), b.get("hp_self"), s.get("max_hp"),
            b.get("energy")), end=" ")
        print(" | ".join("%s %d攻/%d血" % (str(u["name"])[:6], u["power"], u["hp"])
                         for u in enemies(b)))
    else:
        print("→ 战斗结束，现在场景：%s" % s.get("scene"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
