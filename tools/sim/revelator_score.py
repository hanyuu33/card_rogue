# -*- coding: utf-8 -*-
"""关键敌人评估口径（店长 12-08 定稿）——局内训练 / 局外判定共用一份公式。

评估损失 loss（越低越好）= 玩家损血% × 阶段权重 + (100 − 关键敌人伤害%) × 0.5
  · 阶段权重：启示者阶段 1/2 = 1.0（全额血量评估）；阶段 3 = 0.25（低权重）
  · 其他关键敌人关（母舰/鸭子窑/恶魔鸭等）无阶段，权重恒 1.0
  · 关键敌人伤害% = (初始血量 − 最终血量) / 初始血 × 100
  · 输/超时玩家损血基数记满 100，再叠加关键敌人剩余血项
  · 用**加法**而非减法：伤害每多 1% 必降 0.5 分，全程单调、不会被 clamp 抹平
    （减法+clamp0 曾在阶段3 伤害>20% 后把 loss 全压成 0，梯度再次消失，已弃用）
关键敌人表 = 引擎 win_on_boss 本体 + 鸭子窑召唤源（拆窑不再补鸭， Mariette 口径）。
启示者阶段用 obs.enemy_effects_ids（9201/9202/9203），引擎转阶段唯一口换卡，可靠。
"""
import statistics

REVELATOR_LEVEL = "启示者"
BOSS_ID = 9200
EFFECT_BY_PHASE = {1: 9201, 2: 9202, 3: 9203}
PHASE3_HP_WEIGHT = 0.25
BOSS_REMAIN_WEIGHT = 0.5
FULL_LOSS = 100.0
LOSS_CAP = 150.0   # 100(玩家损血) + 50(本体剩余) 的理论上限

## 关键敌人表：关卡名 → (单位 id, 满血基准)
## 来源：game_levels.gd 的 win_on_boss 字段 + 鸭子窑召唤源（店长 12-08 点名母舰/鸭子窑必须计入）。
## 启示者本体血量按 obs 实际读数（阶段切换只钳到 1 不回满），其余用关卡定义满血兜底。
KEY_TARGETS = {
    "启示者": (9200, 300),
    "恶魔鸭": (9116, 100),
    "恶魔鸭（复仇）": (9118, 145),
    "鸭之暗面": (9124, 136),
    "母舰空袭": (9208, 40),
    "鸭子窑": (9025, 100),
}


def key_target(level):
    """返回该关的关键敌人 (id, 满血基准)；非关键敌人关返回 None。"""
    return KEY_TARGETS.get(str(level))


def phase_of(obs):
    eff = obs.get("enemy_effects_ids", []) or []
    for ph in (3, 2, 1):
        if EFFECT_BY_PHASE[ph] in eff:
            return ph
    return 0


def hp_weight(phase):
    return PHASE3_HP_WEIGHT if phase == 3 else 1.0


def boss_hp(obs, target_id=BOSS_ID):
    """关键敌人当前 (hp, max_hp)；不在场视为已击破 (0, 1)。"""
    for u in obs.get("board", []) or []:
        if u.get("id") == target_id and u.get("own") == 0:
            return int(u.get("hp", 0)), max(1, int(u.get("max_hp", 1)))
    return 0, 1


def boss_damage_pct(hp0, obs, target_id=BOSS_ID):
    """初始关键敌人血 → 终局血的正向伤害百分比（跨阶段血量不回满，直接相减）。"""
    end, mx = boss_hp(obs, target_id)
    base = max(1, int(hp0 or mx))
    return min(100.0, max(0.0, (int(hp0 or mx) - end) / base * 100.0))


def episode_loss(hp_loss_pct, obs, boss_hp0, won=False, target_id=BOSS_ID):
    """单局关键敌人关损失：玩家损血×阶段权重 + 关键敌人剩余血×0.5。

    加法保证伤害全程有梯度（每多打 1% 血 loss 降 0.5），
    不像减法那样在伤害超过阈值后被 clamp 到 0 抹平。
    target_id 非启示者时无阶段概念 → 权重恒 1.0。
    """
    ph = phase_of(obs) if target_id == BOSS_ID else 0
    w = hp_weight(ph)
    dmg = boss_damage_pct(boss_hp0, obs, target_id)
    raw = (min(FULL_LOSS, max(0.0, hp_loss_pct)) * w
           + (FULL_LOSS - dmg) * BOSS_REMAIN_WEIGHT)
    return min(LOSS_CAP, max(0.0, raw)), dmg, ph


def aggregate(items):
    """items: [(loss, damage_pct, phase), ...] → verdict 风格 dict。"""
    if not items:
        return dict(loss=0.0, boss_damage=0.0, phase=0)
    return dict(loss=statistics.mean(x[0] for x in items),
                boss_damage=statistics.mean(x[1] for x in items),
                phase=max(x[2] for x in items))
