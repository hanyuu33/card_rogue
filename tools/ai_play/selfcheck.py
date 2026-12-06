# -*- coding: utf-8 -*-
"""自检：用 ai_cli 打完一整场战斗，验证「升级后的工具能不能真的玩」。

不是 bot，也不进 git 的成品链路 —— 只是为了确认这四件事：
  1. `play` 的自动展开在真实手牌上不犯错；
  2. 每一步都能落定，不会读到转场中间态；
  3. 敌方回合 `settle` 真的等到我方；
  4. 战斗结束后奖励 / 离场目标能列出来。

    python selfcheck.py
"""
import sys

import ai_cli as A

MAX_TURNS = 40
MAX_PLAYS_PER_TURN = 8


def enemies(b):
    return [u for u in b["board"] if u["owner"] == "opponent"]


def occupied(b):
    return {tuple(u["cell"]) for u in b["board"]}


def free_self_cell(b):
    occ = occupied(b)
    for r in (4, 5, 3):
        for c in (1, 0, 2):
            if (r, c) not in occ:
                return (r, c)
    return None


def marks(rep):
    return "".join(A._mark(x) for x in rep.get("steps", []))


def one_turn(s):
    """打完我方一个回合，返回 (是否结束回合, 是否战斗已结束)。"""
    for _ in range(MAX_PLAYS_PER_TURN):
        s = A.snapshot()
        b = s.get("battle")
        if not b or b["side"] != "self":
            return False, False
        if any(t["id"] in ("rwdone", "leave") for t in s["targets"]):
            return False, True

        en = enemies(b)
        acted = False
        # ① 先出伤害牌：打血最少的敌人
        for h in b["hand"]:
            if not h["payable"] or "攻击" not in h["name"]:
                continue
            if not en:
                continue
            t = min(en, key=lambda u: (u["hp"], u["power"]))
            r, c = t["cell"]
            rep = A.play(["h%d:r%dc%d" % (h["index"], r, c)])
            print("  出 %-6s → %-6s %s" % (h["name"], t["name"], marks(rep)))
            acted = True
            break
        # ② 没有伤害牌就铺场
        if not acted:
            for h in b["hand"]:
                if not h["payable"] or "攻击" in h["name"]:
                    continue
                cell = free_self_cell(b)
                if not cell:
                    continue
                rep = A.play(["h%d:r%dc%d" % (h["index"], cell[0], cell[1])])
                print("  铺 %-6s → r%dc%d  %s" % (h["name"], cell[0], cell[1], marks(rep)))
                acted = True
                break
        # ③ 没牌可打就收
        if not acted:
            rep = A.seq(["end"])
            print("  end %s" % marks(rep))
            return True, False
    return True, False


def main():
    for turn in range(1, MAX_TURNS + 1):
        s = A.snapshot()
        if s["scene"] != "battle":
            print("→ 已离开战斗，当前场景：%s" % s["scene"])
            return 0
        b = s.get("battle") or {}
        if b.get("side") != "self":
            print("… 等敌方回合")
            A.settle(40.0)
            continue
        print("── 第 %s 回合  费 %s/%s  HP %s/%s ──" % (
            b.get("turn"), b.get("energy"), b.get("max_energy"),
            b.get("hp_self"), s.get("max_hp")))
        _, over = one_turn(s)
        if over:
            s = A.snapshot()
            print("★ 战斗结束，可点目标：%s" % [t["id"] for t in s["targets"]])
            return 0
        A.settle(40.0)
    print("!! 超过 %d 回合还没打完" % MAX_TURNS)
    return 1


if __name__ == "__main__":
    sys.exit(main())
