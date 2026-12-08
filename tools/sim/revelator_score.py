# -*- coding: utf-8 -*-
"""启示者专属评估口径（店长 12-08 定稿）——局内训练 / 局外判定共用一份公式。

评估损失 loss（越低越好）= 玩家损血% × 阶段权重 + (100 − 本体伤害%) × 0.5
  · 阶段权重：阶段 1/2 = 1.0（全额血量评估）；阶段 3 = 0.25（低权重）
  · 本体伤害% = (初始 9200 血 − 最终 9200 血) / 初始血 × 100
  · 输/超时玩家损血基数记满 100，再叠加本体剩余血项
  · 用**加法**而非减法：本体伤害每多 1% 必降 0.5 分，全程单调、不会被 clamp 抹平
    （减法+clamp0 曾在阶段3 伤害>20% 后把 loss 全压成 0，梯度再次消失，已弃用）
判定阶段用 obs.enemy_effects_ids（9201/9202/9203），引擎转阶段唯一口换卡，可靠。
"""
import statistics

REVELATOR_LEVEL = "启示者"
BOSS_ID = 9200
EFFECT_BY_PHASE = {1: 9201, 2: 9202, 3: 9203}
PHASE3_HP_WEIGHT = 0.25
BOSS_REMAIN_WEIGHT = 0.5
FULL_LOSS = 100.0
LOSS_CAP = 150.0   # 100(玩家损血) + 50(本体剩余) 的理论上限


def phase_of(obs):
    eff = obs.get("enemy_effects_ids", []) or []
    for ph in (3, 2, 1):
        if EFFECT_BY_PHASE[ph] in eff:
            return ph
    return 0


def hp_weight(phase):
    return PHASE3_HP_WEIGHT if phase == 3 else 1.0


def boss_hp(obs):
    for u in obs.get("board", []) or []:
        if u.get("id") == BOSS_ID and u.get("own") == 0:
            return int(u.get("hp", 0)), max(1, int(u.get("max_hp", 1)))
    return 0, 1


def boss_damage_pct(hp0, obs):
    """初始本体血 → 终局本体血的正向伤害百分比（跨阶段血量不回满，直接相减）。"""
    end, mx = boss_hp(obs)
    base = max(1, int(hp0 or mx))
    return min(100.0, max(0.0, (int(hp0 or mx) - end) / base * 100.0))


def episode_loss(hp_loss_pct, obs, boss_hp0, won=False):
    """单局启示者损失：玩家损血×阶段权重 + 本体剩余血×0.5。

    加法保证本体伤害全程有梯度（每多打 1% 血 loss 降 0.5），
    不像减法那样在伤害超过阈值后被 clamp 到 0 抹平。
    """
    ph = phase_of(obs)
    w = hp_weight(ph)
    dmg = boss_damage_pct(boss_hp0, obs)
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
