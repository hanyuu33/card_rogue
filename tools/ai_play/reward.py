# -*- coding: utf-8 -*-
"""两级奖励：战斗内盯血，局外盯推进 + 类别加权战损。

口径（店长 2026-12-06 指定）：
  · 战斗：以损失血量为主 + 输赢评估；
  · 局外：以输赢（推进）为主，附带类别加权战斗损血评估。

为什么必须塑形（不是偏好问题，是能不能学出来的问题）：
  1. 只给「赢/输」，单人 roguelike 会陷入 learned helplessness ——
     Amber Eye 的作者在这个坑里跑到 46 万局才拿到第一胜。一个人玩的游戏
     没有对手可比较，输了就是输了，梯度里没有「往哪走」的方向。
     解法是把「爬多深」「留多少血」提前变成信号。
  2. 战斗是短程、状态小（6×3 格、181 动作、可搜索）——这里的核心信号
     就是「这一回合又掉了多少血」，输赢只是终止条件。
  3. 局外是长程、决策稀疏（每层 12 块巧克力 + 奖励/商店/事件）——主项
     必须是推进，再把战损按房间类别加权附上去，避免「精英战掉血」和
     「普通战掉血」被同等看待（前者换遗物，是投资不是亏损）。

尺度校准（见文件末尾 self-test 的分数表）：
  战斗内 · 掉 30/80 血 ≈ -3.75，赢 +2、输 -3
        → 同一场胜利里，血量项决定好坏，输赢是终止符。符合「以损血为主」。
  局外   · 三场普通的战损合计 ≈ -2.3，推进三层 +30、通关 +50
        → 推进压过战损。符合「以输赢为主」。

用法（战斗内，由环境 wrapper 每步喂一次血量）：

    r = reward.CombatReward(hp_max, node_type)
    step_r   = r.observe(battle["hp_self"])      # 每次读状态调用
    final_r  = r.terminal(win=True)              # 战斗结束调用

局外（战斗结束时记一笔）：

    pen = reward.macro_battle_damage(r.total_damage, node_type)
    r_layer = reward.macro_layer_step(1)         # 进了一层
    r_clear = reward.macro_run_clear()           # 通关（只在最终局给）
"""

# ---------------------------------------------------------------- 战斗内

COMBAT_HP_LOSS_PER_PCT = 0.10   # 每损失 1% 最大生命 → -0.10
COMBAT_WIN_BONUS = 2.0          # 赢下这一场
COMBAT_LOSE_PENALTY = 3.0       # 死在战斗里

# ---------------------------------------------------------------- 局外

LAYER_STEP = 10.0               # 每推进一层
RUN_CLEAR = 50.0                # 三层打穿（终局一次性）
MACRO_HP_LOSS_PER_PCT = 0.02    # 局外战损：每 1% 最大生命 → -0.02（再乘类别权重）

# 房间类别权重：战损在这种房间里「该不该重罚」。
#   battle 普通战斗 —— 掉血就是纯亏损，全额
#   elite  精英战   —— 掉血换来遗物，是投资，打六折
#   boss   层 Boss  —— 必须打，掉血难免，打四折
#   event  事件战斗 —— 有得选，略轻
#   unknown 问号房  —— 多数是事件，按事件算
ROOM_WEIGHT = {
    "battle": 1.00,
    "elite": 0.60,
    "boss": 0.40,
    "event": 0.80,
    "unknown": 0.80,
    "start": 0.00,
}


def room_weight(node_type: str) -> float:
    return ROOM_WEIGHT.get(str(node_type or ""), 1.00)


class CombatReward:
    """一场战斗内的奖励账本。

    只认一个输入：我方当前血量。因为它同时覆盖了「被打」「自己作死」
    「漏算格挡」——任何让血变少的失误都会被当场扣分，不需要额外信号。
    """

    def __init__(self, hp_max: int, node_type: str = "battle"):
        self.hp_max = max(1, int(hp_max or 1))
        self.node_type = str(node_type or "battle")
        self.start_hp = None
        self.last_hp = None
        self.total_damage = 0       # 本场累计失去的生命（绝对值）
        self.healed = 0             # 本场累计回复（少见于战斗，防负数失真）
        self.steps = 0

    # -- 观察 -------------------------------------------------------
    def observe(self, hp_self) -> float:
        """喂一次当前血量，返回这一步的奖励增量。

        第一次调用只记起点，返回 0 —— 开局不该因为「进场就残血」被扣分
        （那是上一场或局外的账，重复计费会让模型学成「不敢进战斗」）。
        """
        hp = int(hp_self or 0)
        self.steps += 1
        if self.start_hp is None:
            self.start_hp = hp
            self.last_hp = hp
            return 0.0
        d = self.last_hp - hp
        self.last_hp = hp
        if d > 0:
            self.total_damage += d
            return self._hp_to_reward(-d)
        if d < 0:
            self.healed += -d
        return 0.0

    def _hp_to_reward(self, delta_hp: float) -> float:
        pct = abs(delta_hp) / float(self.hp_max) * 100.0
        return -pct * COMBAT_HP_LOSS_PER_PCT if delta_hp < 0 else 0.0

    # -- 终止 -------------------------------------------------------
    def terminal(self, win: bool) -> float:
        return COMBAT_WIN_BONUS if win else -COMBAT_LOSE_PENALTY

    # -- 汇报 -------------------------------------------------------
    def summary(self) -> dict:
        return {
            "node_type": self.node_type,
            "start_hp": self.start_hp,
            "end_hp": self.last_hp,
            "total_damage": self.total_damage,
            "healed": self.healed,
            "hp_loss_pct": round(self.total_damage / self.hp_max * 100.0, 1),
            "steps": self.steps,
            "combat_reward": round(-self.total_damage / self.hp_max * 100.0
                                   * COMBAT_HP_LOSS_PER_PCT, 3),
        }


# ---------------------------------------------------------------- 局外

def macro_battle_damage(total_damage: int, hp_max: int,
                        node_type: str = "battle") -> float:
    """局外视角看一场战斗的损耗：按比例、按房间类别打折。

    只作**附加项**，量级刻意压得比「推进」小一个数量级，
    否则局外会退化成「以苟血为主」——那样模型会永远不打精英，
    也就永远拿不到遗物，最后卡在 Boss。
    """
    pct = int(total_damage or 0) / float(max(1, int(hp_max or 1))) * 100.0
    return -pct * MACRO_HP_LOSS_PER_PCT * room_weight(node_type)


def macro_layer_step(n: int = 1) -> float:
    """推进 n 层：局外的主项。"""
    return LAYER_STEP * max(0, int(n))


def macro_run_clear(cleared: bool = True) -> float:
    """三层打穿：终局一次性大奖励。"""
    return RUN_CLEAR if cleared else 0.0
