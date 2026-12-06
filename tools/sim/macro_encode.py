# -*- coding: utf-8 -*-
"""局外观测编码（R1006）—— 「全局一次 + 每个选项一行」的 per-option 形态。

为什么不能沿用单场那套定长动作空间：
  局外每个决策点的候选数量是**变化的**（地图可达 2~7 个、奖励 2~5 个、
  卡组编辑最多 31 张、商店 4~11 件）。定长拍平要么浪费几百维、要么装不下。
  per-option 打分是唯一能同时做到三件事的形态：
    ① 候选数随便变；
    ② 输出就是「每个选项的选择概率」；
    ③ 同一套权重能在任意场景间共享（场景只是选项的特征之一）。

结构：
    encode_global(obs)  -> float32[GLOBAL_DIM]     # 整局状态（层数 / 血 / 金 / 信物…）
    encode_options(obs) -> float32[n, OPT_DIM]     # 每个候选一行
  网络 = 全局塔 + 选项塔 → 拼起来打一个 logit → 掩码 softmax 得选择概率。

⚠️ 归一化除数按实测常见量级取（血量 90~130、金币 0~300、卡组 15~35、候选 ≤40），
   不是随便填的 100。改这里之前先看一眼 `run_env` 的 obs。
"""

import numpy as np

SCENES = ["map", "reward", "deck", "relic", "event", "shop", "battle", "over"]
SCENE_INDEX = {s: i for i, s in enumerate(SCENES)}

KINDS = ["move", "reward", "deck", "relic", "event", "shop"]
KIND_INDEX = {k: i for i, k in enumerate(KINDS)}
N_KIND = len(KINDS) + 1          # 末尾是「其他」

TYPES = ["battle", "elite", "boss", "event", "rest", "chest", "bigchest",
         "shop", "start", "unknown"]
TYPE_INDEX = {t: i for i, t in enumerate(TYPES)}

OPS = ["pick", "skip", "claim", "delete", "card", "trap", "ench", "service", "leave"]
OP_INDEX = {o: i for i, o in enumerate(OPS)}

ACTS = ["main", "bbq", "alt", "leave"]
ACT_INDEX = {a: i for i, a in enumerate(ACTS)}

CARD_KINDS = ["盟友", "技能", "效果", "工事", "诅咒", "场地"]
CARD_KIND_INDEX = {k: i for i, k in enumerate(CARD_KINDS)}

MAX_OPTS = 40                     # 实测最大是卡组编辑（≤35 张），留点余量

# 全局：定长 28 维
GLOBAL_DIM = 28
# 选项：7 + 10 + 4 + 2 + 3 + 4 + 9 + 4 + 11 + 5 + 1 + 1 = 56
# ⚠️ R1026 教训：**新维必须追加在末尾，不能插在中间**。
#    R1024 把「朝未探索区的距离」插在第 26 列，于是它后面所有列的语义整体右移一格；
#    而热启动是按列复制权重的（`warm_start` 只会在**末尾**补列），结果卡牌特征
#    （稀有度 / 费用 / 攻防 / 类型）全都读到了错位一格的权重上。
#    症状：选择率统计里「稀有卡提供 152 次、抓 0 次；史诗 31 次、抓 0 次」，
#    且选卡时有 67% 直接选「放弃这组卡」—— 策略对卡的内容完全是瞎的。
## 加维前的定长（R1024 之后 = 56，末列是 dist_next）
_BASE_OPT_DIM = (N_KIND + len(TYPES) + 4 + 2 + 3 + 4 + len(OPS) + len(ACTS)
                 + len(CARD_KINDS) + 5 + 1 + 1)

## R1030 追加：商店「选卡第二步」（附魔 / 删卡挑卡组里的一张）。
## 为什么必须有自己的维：这一步的候选**全是卡**，靠 cost/pow/hp 已经能区分强弱，
## 但「这是附什么魔 / 是删卡还是附魔 / 卡组里第几张」原本一个字都没有 ——
## 8 种附魔的条件完全不同（费用 -1 只认高费卡、伤害 +8 只认盟友…），
## 不告诉网络「这次附的是哪种」，它会学成「随机挑一张」。
ENCH_IDS = ["costdown", "damage", "dimension", "save", "opening", "draw", "core", "brawn"]
ENCH_INDEX = {e: i for i, e in enumerate(ENCH_IDS)}

OPT_DIM = _BASE_OPT_DIM + len(ENCH_IDS) + 4
IDX_DIST_NEXT = _BASE_OPT_DIM - 1          # 老末列，位置不动
IDX_PICK_ENCH = _BASE_OPT_DIM              # +0..7 附魔种类 one-hot
IDX_PICK_IS2 = _BASE_OPT_DIM + len(ENCH_IDS)
IDX_PICK_POS = IDX_PICK_IS2 + 1            # 卡组里的位置 /31
IDX_PICK_MOD = IDX_PICK_IS2 + 2            # 这张卡已经带附魔了
IDX_PICK_DEL = IDX_PICK_IS2 + 3            # 这一步是「删卡」而不是「附魔」


def _f(x, default=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


def _clip01(v):
    return 0.0 if v < 0.0 else (1.0 if v > 1.0 else v)


def encode_global(obs, out=None):
    v = np.zeros(GLOBAL_DIM, dtype=np.float32) if out is None else out
    v.fill(0.0)
    run = obs.get("run") or {}
    hp = _f(run.get("hp"))
    max_hp = max(1.0, _f(run.get("max_hp"), 1.0))
    n_b = _f(run.get("n_battles"))
    n_w = _f(run.get("n_won"))
    opts = obs.get("opts") or []
    v[0] = _clip01(_f(run.get("layer")) / 3.0)
    v[1] = _clip01(hp / max_hp)
    v[2] = _clip01(max_hp / 130.0)
    v[3] = _clip01(_f(run.get("gold")) / 200.0)
    v[4] = _clip01(_f(run.get("deck")) / 40.0)
    v[5] = _clip01(_f(run.get("chocolate")) / 11.0)
    v[6] = _clip01(_f(run.get("difficulty")) / 13.0)
    v[7] = _clip01(_f(run.get("keys")) / 3.0)
    v[8] = 1.0 if run.get("keys_all") else 0.0
    v[9] = 1.0 if run.get("third_open") else 0.0
    v[10] = _clip01(len(run.get("relics") or []) / 12.0)
    v[11] = _clip01(n_b / 20.0)
    v[12] = _clip01(n_w / n_b) if n_b > 0 else 0.0
    v[13] = _clip01(_f(obs.get("step")) / 300.0)
    v[14] = _clip01(_f(obs.get("pending_rewards")) / 4.0)
    si = SCENE_INDEX.get(str(obs.get("scene")), -1)
    if si >= 0:
        v[15 + si] = 1.0
    v[23] = _clip01(len(opts) / float(MAX_OPTS))
    v[24] = 1.0 if obs.get("done") else 0.0
    v[25] = 1.0 if obs.get("battle") else 0.0
    # 势能：到最近未探索格的步数（0 = 已经全探索完 / 不在图上）
    v[26] = _clip01(-_f(run.get("phi")) / 20.0)
    # 进度势能：本层已走过的格数（吃掉一块巧克力 = +1）
    # ⚠️ R1019 把 gd 侧 `phi_prog` 从负数改成了**正数**（已走格数），这里原来写
    # `-phi_prog` 就变成了恒负 → clip 到 0 —— 也就是说「我推进了多少」这一维
    # 从 R1019 起一直是死值（R1024 修）。
    v[27] = _clip01(_f(run.get("phi_prog")) / 35.0)
    return v


def encode_option(x, gold):
    v = np.zeros(OPT_DIM, dtype=np.float32)
    k = KIND_INDEX.get(str(x.get("kind")), -1)
    v[k if k >= 0 else N_KIND - 1] = 1.0
    ti = TYPE_INDEX.get(str(x.get("type")), TYPE_INDEX["unknown"])
    v[N_KIND + ti] = 1.0
    o = N_KIND + len(TYPES)
    v[o + 0] = _f(x.get("cleared"))
    v[o + 1] = _f(x.get("revealed"))
    v[o + 2] = _f(x.get("hidden"))
    v[o + 3] = _f(x.get("known"))
    v[o + 4] = _clip01(_f(x.get("row")) / 5.0)
    v[o + 5] = _clip01(_f(x.get("col")) / 7.0)
    price = x.get("price")
    if price is not None:
        v[o + 6] = _clip01(_f(price) / 150.0)
        v[o + 7] = 1.0 if _f(price) <= gold else 0.0
        v[o + 8] = 1.0
    o += 9
    v[o + 0] = _clip01(_f(x.get("rarity")) / 3.0)
    v[o + 1] = 1.0 if str(x.get("key", "")) == "dagger" else 0.0
    v[o + 2] = 1.0 if str(x.get("key", "")) == "maxhp" else 0.0
    v[o + 3] = 1.0 if str(x.get("key", "")) == "delete" else 0.0
    o += 4
    oi = OP_INDEX.get(str(x.get("op")), -1)
    if oi >= 0:
        v[o + oi] = 1.0
    o += len(OPS)
    ai = ACT_INDEX.get(str(x.get("act")), -1)
    if ai >= 0:
        v[o + ai] = 1.0
    o += len(ACTS)
    has_card = x.get("card") is not None
    if has_card:
        v[o + 0] = _clip01(_f(x.get("cost")) / 6.0)
        v[o + 1] = _clip01(_f(x.get("pow")) / 20.0)
        v[o + 2] = _clip01(_f(x.get("hp")) / 30.0)
        v[o + 3] = _clip01(_f(x.get("rng")) / 5.0)
        ci = CARD_KIND_INDEX.get(str(x.get("ckind")), -1)
        if ci >= 0:
            v[o + 4 + ci] = 1.0
    o += len(CARD_KINDS) + 4
    v[o] = 1.0 if has_card else 0.0
    # 追加维（**必须在末尾**，见 OPT_DIM 上方的教训）：
    # 「这一格离最近的未探索格还有几步」—— 局外唯一的**方向**信号。
    # dist_next=0 表示这一格自己就是没去过的房间（直接推进），越大越像折返；
    # 缺失（非走地图选项）或 -1（走完这条支线也没新格）记 0。
    dn = _f(x.get("dist_next"), -1.0)
    if dn >= 0.0:
        v[IDX_DIST_NEXT] = 1.0 - _clip01(dn / 20.0)
    # ---- R1030：商店选卡第二步 ----
    if str(x.get("op", "")) == "pick2":
        v[IDX_PICK_IS2] = 1.0
        v[IDX_PICK_POS] = _clip01(_f(x.get("pos")) / 31.0)
        v[IDX_PICK_MOD] = 1.0 if _f(x.get("mod")) > 0.5 else 0.0
        v[IDX_PICK_DEL] = 1.0 if str(x.get("mode", "")) == "delete" else 0.0
        ei = ENCH_INDEX.get(str(x.get("ench", "")), -1)
        if ei >= 0:
            v[IDX_PICK_ENCH + ei] = 1.0
    return v


def encode_options(obs):
    run = obs.get("run") or {}
    gold = _f(run.get("gold"))
    opts = (obs.get("opts") or [])[:MAX_OPTS]
    n = len(opts)
    m = np.zeros((n, OPT_DIM), dtype=np.float32)
    for i, x in enumerate(opts):
        m[i] = encode_option(x, gold)
    return m, n


if __name__ == "__main__":
    print("GLOBAL_DIM=%d OPT_DIM=%d MAX_OPTS=%d" % (GLOBAL_DIM, OPT_DIM, MAX_OPTS))
