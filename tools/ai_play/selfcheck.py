# -*- coding: utf-8 -*-
"""自检 / 简易自动战斗：用 ai_cli 打完一整场，验证「升级后的工具能不能真的玩」。

不是完整 bot —— 它只在**拿不准就停手**的前提下做最保守的判断：
  · 盟友 / 工事 → 往自己半场空地放；
  · 技能 → 打血最少的敌人（打不出就换下一张，不重试）；
  · 效果 / 诅咒 → 直接打出（不带目标）；
  · 一轮下来一张也打不出 → 结束回合。

这套策略的作用是**压掉回合里的重复劳动**，顺手验证四件事：
  1. `play` 的自动展开在真实手牌上不犯错；
  2. 每一步都能落定，不会读到转场中间态；
  3. 敌方回合 `settle` 真的等到我方；
  4. 战斗结束后奖励 / 离场目标能列出来。

    python selfcheck.py            # 打完当前这场
    python selfcheck.py -v         # 逐步打印

⚠️ 它**不认牌面效果**（不会用流星雨、不会算 AOE）。卡组一复杂就该换人接管：
   把局面调出来，用 `ai_cli.py play ...` 自己打。
"""
import sys

import ai_cli as A

MAX_TURNS = 40
MAX_PLAYS_PER_TURN = 8

# 战斗内「面板」类目标的已知前缀（选卡页 / 乌鸦 / 新生 / 鲸鱼之怒 / 复活术 / 专注）
PANEL_PREFIX = ("p", "cr", "rb", "wp", "rc", "fk")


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


def landed(rep):
    """整串动作是不是真落地了（一步不落）。"""
    return all(x.get("ok") and not x.get("stale") for x in rep.get("steps", []))


def clear_block():
    """`end` 不在可点列表里 = 战斗内有面板 / 选卡页挡着，先点掉它。

    踩过的两种（都是「局面一步不动，但 end 一直回 ✓」）：
      · `鸭蛋投手` 第 10 回合：只剩 `p0/p1/p2`（选卡页），end 被 guard 拦住；
      · 同一场第 11 回合：只剩 `cr5/cr8/cr10`（乌鸦取牌），同理。

    ⚠️ **只在战斗场景、且只认已知的面板前缀**（`p*` / `cr` / `rb` / `wp` /
    `rc` / `fk`）。上一版写的是「没有 end 就点第一个」，结果战斗一结束，
    它把奖励页 `rw0c0`、离场 `leave`、地图 `n14`、商店 `s1000~s1002`
    一口气全点了 —— 白花掉一整店的金币。**不认识的目的一律停手。**
    """
    s = A.snapshot()
    if s.get("scene") != "battle":
        return False
    ids = [t["id"] for t in s.get("targets") or []]
    if "end" in ids or not ids:
        return False
    for tid in ids:
        if A.is_hand_step(tid):
            continue
        if tid.startswith(PANEL_PREFIX) or tid in ("pok", "pcancel"):
            A.act_reply(tid)
            print("  （面板挡着：点了 %s）" % tid)
            return True
        break   # 出现了不认识的目标 → 停手，交给人
    return False


def one_turn(bad):
    """打完我方一个回合，返回 (是否结束回合, 是否战斗已结束)。"""
    for _ in range(MAX_PLAYS_PER_TURN):
        if clear_block():
            continue
        s = A.snapshot()
        b = s.get("battle")
        if not b or b["side"] != "self":
            return False, False
        if any(t["id"] in ("rwdone", "leave") for t in s["targets"]):
            return False, True

        kinds = A.parse_hand_kinds(A.state())
        en = enemies(b)
        acted = False

        for h in b["hand"]:
            i = h["index"]
            if not h["payable"] or i in bad:
                continue
            k = kinds.get(i, "")
            if k in ("盟友", "工事"):
                cell = free_self_cell(b)
                if not cell:
                    continue
                rep = A.play(["h%d:r%dc%d" % (i, cell[0], cell[1])])
                print("  铺 %-6s → r%dc%d  %s" % (h["name"], cell[0], cell[1], marks(rep)))
            elif k in ("技能",):
                if not en:
                    continue
                t = min(en, key=lambda u: (u["hp"], u["power"]))
                r, c = t["cell"]
                rep = A.play(["h%d:r%dc%d" % (i, r, c)])
                print("  出 %-6s → %-6s %s" % (h["name"], t["name"], marks(rep)))
            elif k in ("效果", "诅咒"):
                rep = A.play(["h%d" % i])
                print("  用 %-6s %s" % (h["name"], marks(rep)))
            else:
                bad.add(i)
                continue

            if landed(rep):
                acted = True
                break
            # 打不出（目标不对 / 费用不符 / 空格）→ 这张本轮不再试，换下一张
            bad.add(i)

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
            A.settle(40.0)
            continue
        print("── 第 %s 回合  费 %s/%s  HP %s/%s ──" % (
            b.get("turn"), b.get("energy"), b.get("max_energy"),
            b.get("hp_self"), s.get("max_hp")))
        _, over = one_turn(set())
        if over:
            s = A.snapshot()
            print("★ 战斗结束，可点目标：%s" % [t["id"] for t in s["targets"]])
            return 0
        A.settle(40.0)
    print("!! 超过 %d 回合还没打完" % MAX_TURNS)
    return 1


if __name__ == "__main__":
    sys.exit(main())
