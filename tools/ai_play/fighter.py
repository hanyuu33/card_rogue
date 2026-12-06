# -*- coding: utf-8 -*-
"""战斗策略（比 selfcheck 的保守版强一档）。

selfcheck 的 one_turn 只做「能打就打、打血最少的」——够自检，不够通关
（R997 实测：第二层死在一场普通战）。这里补三条真正影响胜负的判断：

  1. **效果卡先铺**。石肤 / 飓风咆哮 / 播种这类卡打出后留在效果区、按张数叠加，
     越早铺收益越大；拿它们当普通牌随便丢等于白费。
  2. **击杀优先于削血**。技能目标从「血最少」改成「这一发能打死的、攻击力最高的」——
     少挨一回合打，比多削 1 点血值钱。
  3. **挡刀位放前面**。盟友 / 工事优先放 r3/r4（敌人来路上），不要一律塞 r5 底线。

牌面伤害从 `cards.json` 读（不走中文文本解析，措辞一改就失效）。
"""
import json
import re
from pathlib import Path

import ai_cli as A

_SELF_CELLS = [(3, 1), (3, 0), (3, 2), (4, 1), (4, 0), (4, 2), (5, 1), (5, 0), (5, 2)]

# 这几张是「打自己人」的牌：撕咬（盟友 +5 攻）、闪躲 / 森林守护（把伤害转给盟友）。
# 以前它们走「技能 → 敌人格」那条路，把 ally 当作 enemy 打，桥接一直回 ok 但实际
# 打空（R998：`✓ h2 撕咬 → r2c1` 连续三回合，敌方血线一动不动）。
BUFF_CARDS = ("撕咬", "闪躲", "森林守护", "保护", "强化")

_CARDS = None


def cards():
    global _CARDS
    if _CARDS is None:
        p = Path(__file__).resolve().parents[2] / "cards.json"
        d = json.load(open(p, encoding="utf-8"))
        cs = d["cards"] if isinstance(d, dict) and "cards" in d else d
        _CARDS = {c["id"]: c for c in cs if "id" in c}
    return _CARDS


_DMG_RE = re.compile(r"造成\s*(\d+)\s*点伤害")
_AOE_RE = re.compile(r"所有敌人|全体敌人|每个敌人|所有敌方")


def dmg_of(card_id, text=""):
    """这张牌大概能打多少（取效果文本里的最大值；没有就 0）。"""
    c = cards().get(card_id) or {}
    txt = (c.get("effect_text") or "") + " " + text
    hits = [int(x) for x in _DMG_RE.findall(txt)]
    return max(hits) if hits else 0


def is_aoe(card_id, text=""):
    c = cards().get(card_id) or {}
    txt = (c.get("effect_text") or "") + " " + text
    return bool(_AOE_RE.search(txt))


def free_self_cell(board):
    occ = {tuple(u["cell"]) for u in board}
    for r, c in _SELF_CELLS:
        if (r, c) not in occ:
            return (r, c)
    return None


def pick_target(enemies, dmg=0):
    """选目标：能一击打死的里面挑攻击力最高的；否则挑攻击力最高的。"""
    if not enemies:
        return None
    killable = [u for u in enemies if dmg and u["hp"] <= dmg]
    if killable:
        # 能打死的里面挑攻击力最高的（免得它多打我们一回合）
        return max(killable, key=lambda u: (u["power"], -u["hp"]))
    # 场上有一只**超厚**的（>=120，R998 遇到的一层 Boss `远古虚骨龙` 是 200 血）：
    # 这种 Boss 靠召唤 30 血杂兵拖时间，清杂兵是纯浪费伤害 —— 必须集火本体。
    # 阈值 120 是有意的：`鸭之暗面`（100 血 + 会给 Boss 加攻的暗杀者）仍然走下面
    # 「先清杂兵」的老规矩，两种 Boss 不能一刀切。
    big = max(enemies, key=lambda u: u["hp"])
    if big["hp"] >= 120:
        return big
    # 一个都打不死 → **挑血最少的那只**削血，不要挑攻击力最高的。
    # R997 实测第一层 Boss：鸭之暗面 97 血 17 攻，旁边三只 30 血 6 攻的暗杀者。
    # 按「攻高优先」全打 Boss，结果三只小怪每回合白打 18 点，血 32→15→死；
    # 先清小怪能把每回合的受击量压下来，Boss 迟早能磨完。
    return min(enemies, key=lambda u: (u["hp"], -u["power"]))


def hand_meta(b, state_txt):
    """把手牌整理成可决策的列表：加 dmg / aoe / 文本。"""
    out = []
    lines = {}
    for ln in state_txt.splitlines():
        m = re.match(r"^\s*h(\d+)\s+(\S+?)（", ln)
        if m:
            lines[int(m.group(1))] = ln.strip()
    for h in b["hand"]:
        i = h["index"]
        ln = lines.get(i, "")
        # 力量 / 生命：优先从 describe 的那行「3/14」读（附魔后会变），读不到再问 cards.json
        pw = int((cards().get(h.get("id", 0)) or {}).get("power", 0) or 0)
        m = re.search(r"(\d+)/(\d+)", ln)
        if m:
            pw = int(m.group(1))
        out.append({
            "i": i, "name": h["name"], "id": h.get("id", 0),
            "cost": h["cost"], "payable": h["payable"],
            "kind": h.get("kind", ""), "needs_target": h.get("needs_target", True),
            "text": ln, "power": pw,
            "dmg": dmg_of(h.get("id", 0), ln),
            "aoe": is_aoe(h.get("id", 0), ln),
        })
    return out


def one_turn(verbose=False):
    """打完我方一回合。返回 (结束回合了吗, 战斗结束了吗)。"""
    bad = set()
    for _ in range(10):
        s = A.snapshot()
        b = s.get("battle")
        if not b or b["side"] != "self":
            return False, False
        if any(t["id"] in ("rwdone", "leave") for t in s["targets"]):
            return False, True
        ids = [t["id"] for t in s["targets"]]
        if "end" not in ids:
            # 战斗内面板挡路（选卡页 / 乌鸦 …）→ 点掉；不认识就停手
            done = False
            for tid in ids:
                if A.is_hand_step(tid):
                    continue
                if tid.startswith(("p", "cr", "rb", "wp", "rc", "fk")) or tid in ("pok", "pcancel"):
                    A.act_reply(tid)
                    done = True
                    break
            if not done:
                return False, False
            continue

        txt = A.state()
        hs = hand_meta(b, txt)
        en = [u for u in b["board"] if u["owner"] == "opponent"]
        if verbose and en:
            print("    敌：" + " | ".join(
                "%s 血%d 攻%d" % (str(u["name"])[:6], u["hp"], u["power"]) for u in en))

        # 出手顺序（R997 实测调过一遍：原来「盟友/工事」同档按费用排，
        # 结果每回合先铺 2 费木栅栏、树人永远轮不到 → 全场零输出被磨死：
        # 第 1 层精英战血 64→1，12 回合只掉对方几滴血）。
        #   0 效果卡（越早铺越值）
        #   1 这一发能击杀的技能（少挨一回合打）
        #   2 **有攻击力的盟友**（3/8 树人这种，站住就是持续输出）
        #   3 普通伤害技能
        #   4 0 攻工事（挡刀）—— 排在最后，且每回合最多一张
        order = []
        for h in hs:
            if not h["payable"] or h["i"] in bad:
                continue
            if "流星雨" in h["name"]:
                # 8 伤 × 全部费用 = 每点费用 8 点伤害，全库最高的伤害/费用比。
                # **必须先打**：先花 4 费打 4 张 `攻击`（16 伤）只剩 1 费给流星雨（8 伤）=24；
                # 反过来流星雨先吃 5 费 = 40。R998 的 Boss 战就是输在这一步。
                order.append((-1, h))
            elif "削弱" in h["name"]:
                order.append((-1, h))          # 控 Boss 攻：越早打越省血
            elif any(k in h["name"] for k in BUFF_CARDS):
                # 加攻牌先打：撕咬 +5 攻给场上最高的盟友，之后它的攻击就多吃 5 点/回合
                if any(u["owner"] == "self" and u["power"] > 0 for u in b["board"]):
                    order.append((-1, h))
            elif h["kind"] == "效果":
                order.append((0, h))
            elif h["kind"] == "技能" and h["needs_target"] and en \
                    and any(u["hp"] <= h["dmg"] for u in en):
                order.append((1, h))
            elif h["kind"] in ("技能", "诅咒"):
                order.append((2, h))
            elif h["kind"] == "盟友" and h.get("power", 0) > 0:
                order.append((3, h))
            elif h["kind"] in ("盟友", "工事"):
                order.append((4, h))
            else:
                bad.add(h["i"])
        order.sort(key=lambda x: (x[0], -x[1].get("dmg", 0), x[1]["cost"]))

        acted = False
        wall_used = 0
        # 我方场上已经有单位时，就别再铺 0 攻工事了。
        # R997 实测：铺满 9 格的木栅栏 → 后面抽到的树人**没有落脚点**，
        # 每回合只能 end，等于把自己的场地堵死、白白被磨。
        self_units = [u for u in b["board"] if u["owner"] == "self"]
        for _, h in order:
            i = h["i"]
            if h["kind"] in ("盟友", "工事") and h.get("power", 0) == 0:
                if self_units or wall_used >= 1:
                    bad.add(i)
                    continue
                wall_used += 1
            if h["kind"] in ("盟友", "工事"):
                cell = free_self_cell(b["board"])
                if not cell:
                    bad.add(i)
                    continue
                rep = A.play(["h%d:r%dc%d" % (i, cell[0], cell[1])])
            elif h["needs_target"] and h["kind"] in ("技能",):
                if any(k in h["name"] for k in BUFF_CARDS):
                    # 打自己人：挑场上攻击力最高的那个盟友
                    allies = [u for u in b["board"]
                              if u["owner"] == "self" and u["power"] > 0]
                    if not allies:
                        bad.add(i)
                        continue
                    t = max(allies, key=lambda u: u["power"])
                elif "削弱" in h["name"] or "寒冰" in h["name"]:
                    # 控制类：给**攻击力最高**的那只上，不是血最少的那只
                    t = max(en, key=lambda u: u["power"]) if en else None
                else:
                    t = pick_target(en, h["dmg"])
                if not t:
                    bad.add(i)
                    continue
                r, c = t["cell"]
                rep = A.play(["h%d:r%dc%d" % (i, r, c)])
            else:
                rep = A.play(["h%d" % i])
            ok = all(x.get("ok") and not x.get("stale") for x in rep.get("steps", []))
            if verbose:
                print("  %s h%d %-6s %s" % (
                    "✓" if ok else "✗", i, h["name"],
                    "→ r%dc%d" % (t["cell"][0], t["cell"][1]) if h["kind"] == "技能" and h["needs_target"] and en and h["needs_target"] else ""))
            if ok:
                acted = True
                break
            bad.add(i)

        if not acted:
            A.seq(["end"])
            return True, False
    return True, False
