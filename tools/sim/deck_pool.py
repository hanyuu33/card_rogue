# -*- coding: utf-8 -*-
"""卡组池（R1010）—— 战斗训练的入场卡组从「整局里真实长出来的卡组」里取。

为什么这件事是当前最关键的一步（R1006 分档评估的实测结论）：

    用**初始卡组**练到顶：普通·易 75% / 普通·难 60% / 精英·易 35% / 精英·难 10% / Boss 10%
    加权 40% —— 再训 300 轮也不会更高。

那道墙不在训练，在卡组。整局里打到精英/Boss 时玩家手上的卡组早就换了三轮
（选卡奖励 + 商店 + 事件），拿初始卡组去评估精英战，等于评估一个
「真游戏里根本不会发生的局面」。所以：

  ① `collect_decks.py` 跑整局，把每次**进战斗那一刻**的 (类别, 卡组, 血量) 存下来；
  ② 本模块把它读成按类别分桶的池子；
  ③ `train_ppo.py` / `eval_ckpt.py` 按关卡类别从池子里抽一个卡组再 reset。

`hp` 也一起存 —— 整局里进场血量是浮动的，用固定 90 会把价值头钉在错的尺度上。
"""

import json
import os


class DeckPool:
    """按类别（普通·易 / 普通·难 / 精英·易 / 精英·难 / Boss）分桶的卡组快照池。"""

    def __init__(self, entries=None, meta=None):
        self.meta = dict(meta or {})
        self.by_tier = {}
        for e in entries or []:
            t = str(e.get("tier", "?"))
            deck = e.get("deck") or e.get("deck_cards") or []
            if not deck:
                continue
            self.by_tier.setdefault(t, []).append(e)

    # ---------------------------------------------------------------- 载入
    @classmethod
    def load(cls, path):
        if not path or not os.path.exists(path):
            return None
        with open(path, "r", encoding="utf-8") as f:
            d = json.load(f)
        if isinstance(d, list):                 # 也接受纯数组
            return cls(d)
        return cls(d.get("runs") or d.get("entries") or [], d.get("meta"))

    # ---------------------------------------------------------------- 查询
    def tiers(self):
        return sorted(self.by_tier)

    def count(self, tier):
        return len(self.by_tier.get(tier) or [])

    def total(self):
        return sum(len(v) for v in self.by_tier.values())

    def summary(self):
        return "、".join("%s %d" % (t, len(self.by_tier[t])) for t in self.tiers())

    def sample(self, tier, rnd, near=True):
        """抽一个该类别快照。该类别为空时退化到「别的类别」（默认允许）。

        退化而不是返回 None：训练不该因为某类别样本少就整段空转。
        `near=False` 时严格要求同类别，拿不到就返回 None（评估用，避免串档）。
        """
        pool = self.by_tier.get(tier) or []
        if not pool:
            if not near or not self.by_tier:
                return None
            # 退化：取一个「附近」的类别 —— 按类别顺序找最近的邻居
            order = ["普通·易", "普通·难", "精英·易", "精英·难", "Boss"]
            if tier in order:
                i = order.index(tier)
                for d in range(1, len(order)):
                    for j in (i - d, i + d):
                        if 0 <= j < len(order) and self.by_tier.get(order[j]):
                            pool = self.by_tier[order[j]]
                            break
                    if pool:
                        break
            if not pool:
                pool = next(iter(self.by_tier.values()))
        return rnd.choice(pool) if pool else None
