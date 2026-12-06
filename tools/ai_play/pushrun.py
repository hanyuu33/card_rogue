# -*- coding: utf-8 -*-
"""推进器：把「重复劳动」一口气跑完，遇到**需要判断的岔路就停手**。

它只做四件事，做完就退出来：
  1. 战斗 → 交给 selfcheck 的保守策略打完；
  2. 奖励窗 → 按优先级自动选一张（卡组太胖就放弃）；
  3. 战斗内挡路的面板 → 点掉；
  4. 离场 / 关奖励 / 领待领奖励 → 走完。

**地图选路、商店采购、休息点取舍一律不碰** —— 那是 bot 猜不准的地方，
猜错了会白花一整店金币（R996 踩过）。

    python pushrun.py            # 推进到下一个岔路
    python pushrun.py -v         # 逐步打印

退出码：0 = 正常停在岔路 / 1 = 出错或卡住
"""
import re
import sys

import ai_cli as A
import fighter as F

# 奖励取卡的偏好（越靠前越优先）。这份表直接对齐 `memory/局外-森林精魄.md`
# 的 109 张评分表（10 分档 → 8 分档），**不再是凭感觉排的名字串**。
#
# 为什么重排（R998 实测）：旧表的头名是「飓风咆哮 / 火墙术 / 石肤」，
# 而 3 费 `石肤` 是纯防御效果牌 —— 一局下来连拿「石肤 / 火焰箭 / 树人」，
# 到第 1 层 Boss `远古虚骨龙`（195 血 / 6 攻）时每回合只输出 ~10 点，
# 20 回合打不完，79/80 血被磨死。**这个职业的命门是伤害密度，不是防御。**
PRIORITY = [
    "流星雨", "烈火之剑", "削弱",                       # 10~9 分：随费用放大 / 最强 AOE / 控 Boss
    "犀牛", "老虎", "巧克力工厂", "熊", "猎犬", "金属龙",  # 9~8 分：厚血单位，站着就是输出
    "协同攻击", "火墙术", "箭塔", "魔法塔", "活体栅栏",     # 8 分：AOE / 工事
    "撕咬", "森林的朋友们", "鲸鱼之怒", "播种", "宠物鸭",   # 8 分：0~1 费的高性价比小件
    "秃鹰", "飞踢", "冲拳", "幽深回响", "疾风之力", "飓风咆哮",
    "寒冰箭", "火焰箭", "播种", "巨人",
]

# 白板 / 陷阱牌：宁可空手也不要。带「效果卡体系」才生效的、或 3 费以上的纯防御。
BLACKLIST = ["石肤", "猫头鹰", "和风守护", "小精灵", "野兔", "奥秘护符", "铁栅栏"]

MAX_DECK = 26          # 超过这个数就不再贪卡（会把关键牌稀释）
MAX_STEPS = 60         # 一次推进最多做多少个动作


def deck_size(s):
    return len(s.get("deck") or [])


def pick_reward(s, verbose=False):
    """从奖励窗里挑一张。返回 True 表示处理了一次。"""
    ids = [t["id"] for t in s.get("targets") or []]
    cards = [t for t in s["targets"] if t["id"].startswith("rw") and "c" in t["id"]]
    skip = [t["id"] for t in s["targets"] if t["id"].startswith("rws")]
    done = "rwdone" if "rwdone" in ids else None

    # ① 单件奖励（道具 / 工具 / 金币 / 最大生命）：id 形如 `rw0`，没有 c 段。
    #    ⚠️ 以前这里只认 `rw0c0` 这种三选一，碰到「领取道具」就一条都不选，
    #    直接去点 rwdone 关窗 → 队列里那条还在 → 关窗又弹回来（R997 实测空转 400 步）。
    singles = [t for t in s["targets"] if re.fullmatch(r"rw\d+", str(t["id"]))]
    if singles:
        A.act_reply(singles[0]["id"])
        if verbose:
            print("  领 %s" % singles[0]["hint"][:38])
        return True

    if not cards:
        # 只剩 rwdone / 其它：直接关掉
        if done:
            A.act_reply(done)
            return True
        return False

    too_fat = deck_size(s) >= MAX_DECK
    choice = None
    if not too_fat:
        for name in PRIORITY:
            for t in cards:
                if name in t["hint"] and not any(b in t["hint"] for b in BLACKLIST):
                    choice = t["id"]
                    break
            if choice:
                break
        if not choice:
            # 没有偏好命中：也别捡垃圾。规则是「便宜的技能 / 盟友优先」——
            # hint 形如「火墙术」（3费 技能），费用可解析；3 费以上纯技能一律放弃。
            def fallback_key(t):
                h = t["hint"]
                if any(b in h for b in BLACKLIST):
                    return (9, 9, 9)
                m = re.search(r"（(\d+)费\s*(\S+?)）", h)
                cost = int(m.group(1)) if m else 3
                kind = m.group(2) if m else ""
                kind_rank = {"盟友": 0, "技能": 1, "工事": 2, "效果": 3}.get(kind, 4)
                if kind == "技能" and cost >= 3:
                    kind_rank += 3          # 3 费纯技能：本职业打不起
                return (kind_rank, cost, 0)

            best = min(cards, key=fallback_key)
            if fallback_key(best)[0] < 9:
                choice = best["id"]
    if choice is None and skip:
        choice = skip[0]

    if choice:
        A.act_reply(choice)
        if verbose:
            hint = next((t["hint"] for t in s["targets"] if t["id"] == choice), "")
            print("  取 %s（卡组 %d→%d）" % (hint, deck_size(s), deck_size(s) + 1))
    if done:
        A.act_reply(done)
    return True


def one_battle(verbose=False):
    """打完一整场（同一场景内循环，直到离开 battle）。"""
    turns = 0
    last_opp = None
    stall = 0
    while turns < 40:
        s = A.snapshot()
        if s["scene"] != "battle":
            return True
        b = s.get("battle") or {}
        if b.get("side") != "self":
            A.settle(40.0)
            continue
        turns += 1
        # 打不动检测：连续 3 回合敌方总血量没降 → 别再空磨，交给人看。
        # R997 实测：某一关连打 9 回合同一个单位、40 次攻击，敌方血线纹丝不动，
        # 我方从 52 掉到 7 才死 —— 全程没有任何一步报错，脚本根本不知道自己没在输出。
        opp = sum(int(u.get("hp", 0)) for u in b.get("board", [])
                  if u.get("owner") == "opponent")
        if last_opp is not None and opp >= last_opp and opp > 0:
            stall += 1
        else:
            stall = 0
        last_opp = opp
        if stall >= 3:
            print("  ⚠ 连续 3 回合敌方血量没降（打不动）：第 %s 回合 HP %s/%s 敌血 %s" % (
                b.get("turn"), b.get("hp_self"), s.get("max_hp"), opp))
            return False

        # 洞窟绳逃跑：**先算账再打**。以前用「血 ≤40% 才逃」，结果 12/70 才触发 ——
        # 逃出来只剩 12 血，下一场照样死（R998 实测）。改成预测式：
        #   我方每回合约 14 点伤害（初始牌组 5×4 + 盟友），敌方每回合 power 合计；
        #   打不完的时间 > 撑得住的时间 → 这一场已经输了，立刻逃。
        hp_now = int(b.get("hp_self") or 0)
        hp_max = max(1, int(s.get("max_hp") or 1))
        incoming = sum(int(u.get("power", 0)) for u in b.get("board", [])
                       if u.get("owner") == "opponent")
        dps = 14.0
        if hp_max >= 80:
            dps = 16.0                    # 类固醇 / 第二层之后伤害密度略高
        turns_to_kill = opp / dps if opp else 0.0
        turns_to_die = hp_now / incoming if incoming else 99.0
        if "flee" in [t["id"] for t in s.get("targets") or []] \
                and opp > 0 and turns_to_kill > turns_to_die - 1.0:
            A.act_reply("flee")
            print("  ⚑ 逃跑：HP %d/%d、敌血 %d、敌每回合 %d —— 预计 %0.1f 回合打不完，"
                  "只能撑 %0.1f 回合" % (hp_now, hp_max, opp, incoming,
                                        turns_to_kill, turns_to_die))
            return True
        if verbose:
            print("── 第 %s 回合  费 %s/%s  HP %s/%s ──" % (
                b.get("turn"), b.get("energy"), b.get("max_energy"),
                b.get("hp_self"), s.get("max_hp")))
        _, over = F.one_turn(verbose)
        if over:
            return True
        A.settle(40.0)
    print("!! 战斗超过 40 回合没收")
    return False


def main(argv):
    verbose = "-v" in argv
    last_sig = ""
    stuck = 0
    for step in range(MAX_STEPS):
        s = A.snapshot()
        scene = s.get("scene")
        ids = [t["id"] for t in s.get("targets") or []]
        where = "第%s层 n%s %s HP %s/%s 金 %s 卡组 %s" % (
            s.get("layer"), s.get("node"), scene,
            s.get("hp"), s.get("max_hp"), s.get("gold"), deck_size(s))

        # 局面一步没动就停手 —— 空转 60 次只会浪费时间（R997 踩过：奖励队列里
        # 挂着一条列不出目标的工具奖励，脚本连点 60 次「关窗」）。
        sig = s.get("sig") or ""
        if sig and sig == last_sig:
            stuck += 1
            if stuck >= 3:
                print("!! 局面连着 3 步没变，停手。%s" % where)
                print("  可点：%s" % " ".join(ids[:12]))
                return 1
        else:
            stuck = 0
        last_sig = sig

        if scene == "reward" or any(i.startswith("rw") for i in ids) \
                or "rwdone" in ids or "rws1" in ids:
            # ⚠️ 必须排在 battle 之前：战斗打赢后场景**还是 battle**，
            #     只是 targets 换成了奖励 + rwdone。放在后面的话，
            #     每轮都重新进 one_battle → 它立刻返回「打完了」→ 原地打转
            #     （R997 实测：第 13 回合空转 60 步）。
            if pick_reward(s, verbose):
                continue

        if "leave" in ids and scene not in ("title",):
            # 必须在 battle 之前：战斗打赢、奖励也领完时**场景仍然是 battle**，
            # 只剩一个 `leave`。放在 battle 后面的话，one_battle 每轮只回一句
            # 「打完了」就退出来，leave 永远点不到 → 3 步局面不变（R997 实测）。
            A.act_reply("leave")
            continue

        if scene == "battle":
            if not one_battle(verbose):
                return 1
            continue

        if "reward" in ids:
            A.act_reply("reward")   # 地图上挂着待领奖励
            continue

        if scene == "run_summary":
            sm = s.get("summary") or {}
            lose = str(sm.get("result", "")) == "lose"
            print("◆ 本局结束：%s　第 %s 层　战斗 %s 场　精英 %s 场　伤害 %s　用时 %s 秒" % (
                "失败" if lose else "通关", sm.get("layer"), sm.get("battles"),
                sm.get("elites"), sm.get("damage"), sm.get("seconds")))
            A.act_reply("b0")       # 确定 → 回标题
            return 2

        print("◆ 停在：%s" % where)
        print("  可点：%s" % " ".join(ids[:12]))
        return 0

    print("!! 推进 %d 步没停到岔路" % MAX_STEPS)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
