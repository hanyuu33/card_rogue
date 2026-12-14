# -*- coding: utf-8 -*-
"""观测编码 + 动作索引化（R1003）—— 把 env_server 的 JSON 观测变成网络能吃的张量。

设计原则（为什么是定长 + 掩码，而不是「不定长候选打分」）：
  1. 定长输入好验证：维度写死，编码错会当场 shape 报错，不会悄悄学错；
  2. 动作空间拍平后配合法掩码，策略头就是一个 masked softmax，
     实现简单到不会出 bug —— 前期最该省的就是「策略层自造的偏差」；
  3. 拍平空间的浪费是可控的：1119 维里真正的合法动作通常 5~60 个，
     掩码把无效项全压成 -inf，梯度不会流向它们。

⚠️ 所有归一化除数都是**实测常见量级**（敌方 60 血、单位 20 攻 / 30 血、能量 10），
   不是「随便取的 100」。改动这里之前先看一眼 tools/sim/bench2.gd 的实测数值。

    from encode import encode_state, ActionMap, STATE_DIM, ACTION_DIM
    s = encode_state(obs)            # float32[STATE_DIM]
    am = ActionMap(obs)              # am.mask / am.act2idx / am.idx2act
"""

import os

import numpy as np

# ---------------------------------------------------------------- 常量

SIDE_SELF = "self"

#: 卡牌种类（cards.json 里 kind 的全部取值，共 6 种）
KIND_NAMES = ["盟友", "技能", "效果", "工事", "诅咒", "场地"]
KIND_INDEX = {k: i for i, k in enumerate(KIND_NAMES)}

N_CELLS = 18          # 6 行 × 3 列
HAND_MAX = 10         # FieldState.HAND_LIMIT
PICK_SLOTS = 100      # 待选槽：普通候选 0..59 / skip 60，组合 槽*30+下标 / 提交 90 / 取消 91
ID_BUCKETS = 64       # 卡牌身份的哈希桶数（手牌）—— R1021：16 太粗
CELL_ID_BUCKETS = 32  # 棋盘单位的身份哈希桶数 —— R1021：8 太粗

# ---- 状态：全局 36 + 棋盘 18×20 + 手牌 10×27 = 666（R1021）
# ⚠️ R1021：补两处「策略看不见但决定胜负」的量 ——
#   ① **遗物**：114 个卡组带的是不同遗物集，而观测里一个遗物维度都没有 →
#      带 6022（回血）/ 6021（增伤）的局和裸装局在策略眼里是**同一个状态**，
#      等于逼它学一个被随机噪声污染的策略。这里用 16 个哈希桶粗分遗物身份。
#   ② **绝对血量**：格子里的 `hp/30` 一直被 clip 到 1.0 —— 136 血的鸭之暗面、
#      60 血的精英、30 血的小怪在血条那一维上**完全一样**。精英 / Boss 的难度
#      恰恰是「这堵墙还有多厚」，所以再加一条 /140 的粗刻度（保留比例维）。
RELIC_BUCKETS = 16      # 遗物身份哈希桶数
GLOBAL_RELIC_OFF = 20    # 遗物桶在全局段里的起始下标（前 20 维是标量）
GLOBAL_DIM = GLOBAL_RELIC_OFF + RELIC_BUCKETS    # 36
# ⚠️ R1012：棋盘格子原来 10 维，同样**没有单位身份** —— 「骑士」「巫师」
#    「工事」在策略眼里只是「一个 5 攻 12 血的单位」。手牌补身份后胜率跳了 8 点，
#    而精英 / Boss 的难度恰恰来自**对面站着谁**（巫师远程消耗、骑士冲锋、
#    工事挡路），所以这里按同样办法补 8 个桶。线程是「不去重、先粗分」：
#    桶冲突有，但真正需要区分的单位通常不会挤在同一桶里。
CELL_DIM = 10 + 2 + CELL_ID_BUCKETS     # +2 = 绝对血量粗刻度（/140）
CELL_ABS_OFF = 10       # hp_abs / max_hp_abs
CELL_ID_OFF = 12        # 单位身份桶
# ⚠️ R1006：原来手牌 11 维只有「种类/费用/攻防/可支付」，**没有卡牌身份** ——
#    于是「攻击」与任何同费同攻的技能在策略眼里完全一样，这直接封死了上限
#    （实测课程训练在 75% 胜率上横了 60 轮）。这里补 ID_BUCKETS 个哈希桶：
#    不做 embedding 表（要改网络结构与存盘格式），先让策略能**粗分**出是哪张牌；
#    桶冲突有，但同费同类的两张牌通常也真的可互换。
HAND_DIM = 11 + ID_BUCKETS
BASE_STATE_DIM = GLOBAL_DIM + N_CELLS * CELL_DIM + HAND_MAX * HAND_DIM

# ---- 决策上下文段（R1022 / v18，默认关闭：`SIM_OBS_CTX=1` 才启用）----------
# 店长口径（2026-12-07 21:56）：**一个决策不能只看眼前这一手** ——
#   道具 / 卡组 / 工具 / 血量 / 职业 / 巧克力 / 层数 / 下一格可能的选项 / 本层 Boss，
#   凡当前可见的都要进参考，再由策略给出每个候选的概率。
# 现状（§11.52 实测）：手牌、场上单位、遗物**有**身份；但
#   `deck_size` / `discard_size` 只有**张数**，牌库与弃牌区的**构成完全不可见**，
#   于是「关键组合牌还在不在牌库、要不要为它留牌」这种判断根本做不了。
# ⚠️ 打开后 STATE_DIM 变化 → 与所有旧 `last.pt` **不兼容**，只能从 BC 预热重训，
#   因此必须显式开关（默认关 = 老管线、老权重照跑）。
CTX_DECK_BUCKETS = 64    # 牌库剩余身份桶（带计数，压到 1）
CTX_DISC_BUCKETS = 64    # 弃牌区身份桶
CTX_TOOL_BUCKETS = 16    # 工具/道具身份桶
CTX_CLS_BUCKETS = 8      # 职业一热桶
CTX_BOSS_BUCKETS = 8     # 本层 Boss 身份桶
CTX_NODE_KINDS = 8       # 下一格可选房间类型（多热）
CTX_SCALARS = 6          # 巧克力 / 层数 / 金币 / 房间号 / 血量比 / 卡组规模
# ---- R1023（店长口径 22:29）：把「界面上看得见的东西」补齐 ----
# 缺的三块，都是「玩家一眼能看见、网络一个字没有」：
#   ① **消耗区（次元）构成**：牌被吃掉之后去哪了，直接决定「这套 combo 还凑不凑得齐」；
#   ② **效果区**（我方 / 敌方）：持续生效的牌，原来完全不可见；
#   ③ **本回合计数栈**：`本回合第 N 张`、`下回合 +N 费`、`下一张盟友 -N 费` ——
#      界面上只能从战斗 log 读出来，这里把 log 的**数值内核**结构化（log 字符串本身不喂网络）。
# ⚠️ 一律**追加在 CTX 段末尾**（R1026 教训：插在中间会让所有后续列语义右移）。
CTX_VOID_BUCKETS = 64    # 消耗区身份桶
CTX_FULL_BUCKETS = 64    # 完整卡组身份桶（三区 + 场上合计，见 encode_ctx ⑬）
CTX_EFF_BUCKETS = 32     # 效果区身份桶（我方 / 敌方各一份）
CTX_NEW_BUCKETS = 32     # 本场新进场的牌（生成 / 洗入 / 回抽）身份桶
CTX_TURN_SCALARS = 13    # 本回合计数（见 encode_ctx ⑨）
CTX_EXTRA_SCALARS = 2    # 新牌计数 / 效果区张数
# R1023：战场徽标（冰封 / 嘲讽 / 中毒 / 守护 / 行动轮数 …）原来**一个都没进观测**。
#   CELL_DIM 是**基础段**，改它会连带 v17 的维度 —— 所以这里另起一段追加在 CTX 末尾：
#   每格 9 维 × 18 格，加一份全场词缀直方图（25 个已知字段名，定长 one-hot，不撞桶）。
CTX_CELL_STATUS = 9
CTX_AFFIX_NAMES = ["疾行", "嘲讽", "死亡", "幻影", "护盾", "次元", "超负荷", "交换",
                   "保存", "共享护盾", "组合", "接通", "持续场地", "场地生效·双",
                   "场地生效·友", "离场消失", "留手", "破绽", "战吼", "自愈",
                   "沉睡", "践踏", "改造", "仅玩家可放置", "跳跃"]
CTX_DIM = (CTX_DECK_BUCKETS + CTX_DISC_BUCKETS + CTX_TOOL_BUCKETS
           + CTX_CLS_BUCKETS + CTX_BOSS_BUCKETS + CTX_NODE_KINDS + CTX_SCALARS
           + CTX_VOID_BUCKETS + CTX_TURN_SCALARS
           + CTX_EFF_BUCKETS + CTX_EFF_BUCKETS + CTX_NEW_BUCKETS + CTX_EXTRA_SCALARS
           + CTX_FULL_BUCKETS + N_CELLS * CTX_CELL_STATUS + len(CTX_AFFIX_NAMES))

# ---- 关卡身份段（店长 12-11 口径）：关卡分类 + 具体关卡 + 启示者三阶段 --------
# 都是界面上看得见的信息（难度标 / 关卡名 / 阶段横幅），进观测不算偷看。
# ⚠️ 独立开关 SIM_OBS_LEVEL：默认关 → 老管线/老权重维度不变，跑着的任务不受影响。
#    打开时 STATE_DIM 追加 LEVEL_DIM，必须配 solver 的旧权重扩列才吃得下 checkpoint。
LEVEL_TIERS = 5            # 普通 / 普通困难 / 精英 / 精英困难 / boss（对应 game_levels TIER_*）
LEVEL_ID_BUCKETS = 32      # 具体关卡身份（关卡 key 的字符串哈希桶）
REV_PHASES = 3             # 启示者阶段 1/2/3 一热（非启示者全 0）
LEVEL_DIM = LEVEL_TIERS + LEVEL_ID_BUCKETS + REV_PHASES

OBS_CTX = os.environ.get("SIM_OBS_CTX", "0") == "1"
OBS_LEVEL = os.environ.get("SIM_OBS_LEVEL", "0") == "1"
STATE_DIM = (BASE_STATE_DIM + (CTX_DIM if OBS_CTX else 0)
             + (LEVEL_DIM if OBS_LEVEL else 0))

#: 房间类型顺序（`RunState.map_cells[i]["type"]`，下一格选项用）
NODE_KINDS = ["battle", "elite", "boss", "event", "shop", "rest", "treasure", "?"]

# ---- 动作：play 180 + spell 180 + effect 10 + attack 324 + move 324 + end 1 + pick 100
_PLAY_N = HAND_MAX * N_CELLS          # 180
_SPELL_N = HAND_MAX * N_CELLS         # 180
_EFFECT_N = HAND_MAX                  # 10
_ATTACK_N = N_CELLS * N_CELLS         # 324
_MOVE_N = N_CELLS * N_CELLS           # 324
_END_N = 1
_PICK_N = PICK_SLOTS

OFF_PLAY = 0
OFF_SPELL = OFF_PLAY + _PLAY_N
OFF_EFFECT = OFF_SPELL + _SPELL_N
OFF_ATTACK = OFF_EFFECT + _EFFECT_N
OFF_MOVE = OFF_ATTACK + _ATTACK_N
OFF_END = OFF_MOVE + _MOVE_N
OFF_PICK = OFF_END + _END_N
ACTION_DIM = OFF_PICK + _PICK_N

#: 动作种类顺序（与 off_* 对应，调试打印用）
ACTION_KINDS = ["play", "spell", "effect", "attack", "move", "end", "pick"]

KIND_ID_NONE = -1


def _f(x, default=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


def _clip01(v):
    return 0.0 if v < 0.0 else (1.0 if v > 1.0 else v)


# ---------------------------------------------------------------- 状态编码

def encode_state(obs, out=None):
    """JSON obs → float32[STATE_DIM]。所有量都归一化到 0~1 附近。"""
    v = np.zeros(STATE_DIM, dtype=np.float32) if out is None else out
    v.fill(0.0)
    hp = _f(obs.get("hp"))
    max_hp = max(1.0, _f(obs.get("max_hp"), 1.0))
    hand = obs.get("hand") or []
    board = obs.get("board") or []
    relics = obs.get("relics") or []
    own = [b for b in board if b.get("own") == 1]
    foe = [b for b in board if b.get("own") != 1]

    # ── 全局 20 维
    g = [
        _clip01(_f(obs.get("turn")) / 30.0),        # 0 回合（30 回合是上限量级）
        _clip01(hp / max_hp),                       # 1 我方血量比
        _clip01(_f(obs.get("hp_opp")) / 60.0),      # 2 敌方血量（关卡多为 60）
        _clip01(_f(obs.get("energy")) / 10.0),      # 3 能量
        _clip01(len(hand) / float(HAND_MAX)),       # 4 手牌数
        _clip01(_f(obs.get("deck_size")) / 30.0),   # 5 卡组剩余
        _clip01(_f(obs.get("discard_size")) / 30.0),  # 6 弃牌区张数
        _clip01(len(own) / 6.0),                    # 7 我方场上单位数
        _clip01(len(foe) / 6.0),
        1.0 if obs.get("result") else 0.0,          # 9 对局结束
        1.0 if obs.get("side") == SIDE_SELF else 0.0,  # 10 当前行动方是我方
        1.0 if (obs.get("pending") or "") != "" else 0.0,
        _clip01((_f(obs.get("pending_id"), KIND_ID_NONE) + 1) / 21.0),
        _clip01(len(obs.get("pending_opts") or []) / 60.0),
        _clip01(max_hp / 100.0),
        _clip01(sum(_f(b.get("pow")) for b in own) / 40.0),      # 15 我方总攻
        _clip01(sum(_f(b.get("pow")) for b in foe) / 40.0),      # 16 敌方总攻
        _clip01(sum(_f(b.get("hp")) for b in own) / 120.0),      # 17 我方总血
        _clip01(_f(obs.get("max_hp_opp")) / 60.0),               # 18 敌方血量上限（Boss 30 一线）
        _clip01(len(relics) / 8.0),                              # 19 遗物件数
    ]
    v[:GLOBAL_RELIC_OFF] = g
    # ── 遗物身份（哈希桶，R1021）：让策略能区分「带没带回血 / 增伤遗物」
    for rid in relics:
        try:
            v[GLOBAL_RELIC_OFF + hash_bucket(int(rid), RELIC_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass

    # ── 棋盘 18 格 × 10 维（固定按格号摆放，空格全 0）
    base = GLOBAL_DIM
    for b in board:
        cell = int(_f(b.get("r"))) * 3 + int(_f(b.get("c")))
        if cell < 0 or cell >= N_CELLS:
            continue
        o = base + cell * CELL_DIM
        uhp = _f(b.get("hp"))
        umax = max(1.0, _f(b.get("max_hp"), 30.0))
        v[o + 0] = 1.0
        v[o + 1] = 1.0 if b.get("own") == 1 else 0.0
        v[o + 2] = _clip01(_f(b.get("pow")) / 20.0)
        v[o + 3] = _clip01(uhp / 30.0)
        v[o + 4] = _f(b.get("tap"))
        v[o + 5] = _f(b.get("moved"))
        v[o + 6] = _f(b.get("fort"))
        v[o + 7] = _clip01(_f(b.get("rng")) / 5.0)
        v[o + 8] = _clip01(_f(b.get("spd")) / 5.0)
        v[o + 9] = _clip01(uhp / umax)
        # 绝对血量粗刻度（R1021）：`hp/30` 会饱和，136 血 Boss 与 30 血小怪同值。
        v[o + CELL_ABS_OFF + 0] = _clip01(uhp / 140.0)
        v[o + CELL_ABS_OFF + 1] = _clip01(umax / 140.0)
        # 单位身份（哈希桶，R1012）。`id` 缺失（合成/临时单位）时桶位留空。
        bid = b.get("id")
        if bid is not None:
            v[o + CELL_ID_OFF + hash_bucket(int(bid), CELL_ID_BUCKETS)] = 1.0

    # ── 手牌 10 槽 × 11 维（present / cost / payable / kind×6 / pow / hp）
    base = GLOBAL_DIM + N_CELLS * CELL_DIM
    for i, c in enumerate(hand[:HAND_MAX]):
        o = base + i * HAND_DIM
        v[o + 0] = 1.0
        v[o + 1] = _clip01(_f(c.get("cost")) / 6.0)
        v[o + 2] = 1.0 if c.get("payable") else 0.0
        ki = KIND_INDEX.get(str(c.get("kind")), -1)
        if ki >= 0:
            v[o + 3 + ki] = 1.0
        v[o + 9] = _clip01(_f(c.get("pow")) / 20.0)
        v[o + 10] = _clip01(_f(c.get("hp")) / 30.0)
        # 卡牌身份（哈希桶）。card id 未给（少数合成的临时卡）时桶位留空。
        cid = c.get("id")
        if cid is not None:
            v[o + 11 + hash_bucket(int(cid))] = 1.0
    if OBS_CTX:
        encode_ctx(obs, v, BASE_STATE_DIM)
    if OBS_LEVEL:
        encode_level(obs, v, BASE_STATE_DIM + (CTX_DIM if OBS_CTX else 0))
    return v


def encode_level(obs, v, base):
    """关卡身份段（SIM_OBS_LEVEL=1）：分类 5 档 + 具体关卡 + 启示者阶段。

    数据源 = obs["ctx"]（关卡名/难度/阶段，界面可见），阶段也可从 board 的
    boss_phase 兜底。启示者三阶段用 one-hot，非启示者该段全 0。
    """
    ctx = obs.get("ctx") or {}
    o = base
    # ① 关卡分类 5 档 one-hot（0..4 = 普通/普通困难/精英/精英困难/boss）
    tier = int(_f(ctx.get("level_tier"), -1))
    if 0 <= tier < LEVEL_TIERS:
        v[o + tier] = 1.0
    o += LEVEL_TIERS
    # ② 具体关卡身份：优先关卡 key（稳定），缺省退到关卡名。名字哈希桶。
    key = str(ctx.get("level_key") or "") or str(ctx.get("level_name") or "")
    if key:
        v[o + _name_bucket(key, LEVEL_ID_BUCKETS)] = 1.0
    o += LEVEL_ID_BUCKETS
    # ③ 启示者阶段 1/2/3 一热。ctx.rev_phase 由 GDScript 从引擎 Placement.boss_phase 取；
    #    单场 eval 等链路若没给 ctx，则从棋盘上带 boss_phase 的单位兜底。
    phase = int(_f(ctx.get("rev_phase"), 0))
    if phase <= 0:
        for b in (obs.get("board") or []):
            bp = int(_f(b.get("boss_phase"), 0))
            if bp > 0:
                phase = bp
                break
    if 1 <= phase <= REV_PHASES:
        v[o + phase - 1] = 1.0


def _name_bucket(name, buckets):
    """字符串 → 固定桶（职业名这类）。与 `hash_bucket` 同纪律：不依赖 Python 的 `hash()`。"""
    s = str(name or "")
    if s == "":
        return -1
    h = 0
    for ch in s.encode("utf-8"):
        h = (h * 131 + ch) & 0xFFFFFFFF
    return h % buckets


def encode_ctx(obs, v, base):
    """决策上下文段（`SIM_OBS_CTX=1` 时启用）。

    店长口径：一个决策不能只看眼前这一手 —— 牌库还剩什么、弃掉了什么、带什么工具、
    什么职业、几块巧克力、第几层、下一格有哪些选择、本层 Boss 是谁，都要进参考。
    """
    ctx = obs.get("ctx") or {}
    o = base
    # ① 牌库剩余构成（带计数；同名牌压到 4 张即饱和，够答「这张还在不在」）
    seen = {}
    for cid in (obs.get("deck_ids") or []):
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        seen[cid] = seen.get(cid, 0) + 1
    for cid, n in seen.items():
        v[o + hash_bucket(cid, CTX_DECK_BUCKETS)] = _clip01(n / 4.0)
    o += CTX_DECK_BUCKETS
    # ② 弃牌区构成
    seen = {}
    for cid in (obs.get("discard_ids") or []):
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        seen[cid] = seen.get(cid, 0) + 1
    for cid, n in seen.items():
        v[o + hash_bucket(cid, CTX_DISC_BUCKETS)] = _clip01(n / 4.0)
    o += CTX_DISC_BUCKETS
    # ③ 工具 / 道具身份
    for tid in (ctx.get("tools") or []):
        try:
            v[o + hash_bucket(int(tid), CTX_TOOL_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass
    o += CTX_TOOL_BUCKETS
    # ④ 职业
    ci = _name_bucket(ctx.get("cls"), CTX_CLS_BUCKETS)
    if ci >= 0:
        v[o + ci] = 1.0
    o += CTX_CLS_BUCKETS
    # ⑤ 本层 Boss 身份
    try:
        if int(ctx.get("boss") or 0) > 0:
            v[o + hash_bucket(int(ctx.get("boss")), CTX_BOSS_BUCKETS)] = 1.0
    except (TypeError, ValueError):
        pass
    o += CTX_BOSS_BUCKETS
    # ⑥ 下一格可选房间类型（多热）
    for k in (ctx.get("next") or []):
        k = str(k)
        if k in NODE_KINDS:
            v[o + NODE_KINDS.index(k)] = 1.0
    o += CTX_NODE_KINDS
    # ⑦ 规模量
    v[o + 0] = _clip01(_f(ctx.get("choco")) / 12.0)
    v[o + 1] = _clip01(_f(ctx.get("layer")) / 3.0)
    v[o + 2] = _clip01(_f(ctx.get("gold")) / 200.0)
    v[o + 3] = _clip01(_f(ctx.get("node")) / 35.0)
    v[o + 4] = _clip01(_f(obs.get("hp")) / max(1.0, _f(obs.get("max_hp"), 1.0)))
    v[o + 5] = _clip01(_f(obs.get("deck_size")) / 40.0)
    o += CTX_SCALARS
    # ⑧ 消耗区（次元）构成 —— 被吃掉的牌不再是「还能抽到的牌」，这是 combo 可行性的一半
    seen = {}
    for cid in (obs.get("void_ids") or []):
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        seen[cid] = seen.get(cid, 0) + 1
    for cid, n in seen.items():
        v[o + hash_bucket(cid, CTX_VOID_BUCKETS)] = _clip01(n / 4.0)
    o += CTX_VOID_BUCKETS
    # ⑨ 本回合计数栈 —— 战斗 log 的数值内核（`本回合第 N 张` / `下回合 +N 费` …）
    ts = obs.get("turn_state") or {}
    _ts = [
        _f(ts.get("card_plays")) / 6.0,
        _f(ts.get("skill_plays")) / 4.0,
        _f(ts.get("effect_plays")) / 4.0,
        _f(ts.get("energy_spent")) / 10.0,
        _f(ts.get("next_energy")) / 10.0,
        _f(ts.get("next_draw")) / 4.0,
        _f(ts.get("cost_cut")) / 4.0,
        _f(ts.get("ally_cut")) / 3.0,
        _f(ts.get("next_ally_cut")) / 3.0,
        _f(ts.get("next_effect_cut")) / 3.0,
        _f(ts.get("opp_energy")) / 10.0,
        _f(ts.get("opp_card_plays")) / 6.0,
        _f(ts.get("void_count")) / 10.0,
    ]
    for i, val in enumerate(_ts):
        v[o + i] = _clip01(val)
    o += CTX_TURN_SCALARS
    # ⑩ 效果区（我方 / 敌方）：持续生效的牌 —— 对面挂着 buff 和空场不是同一个局面
    for key, nb in (("effects_ids", CTX_EFF_BUCKETS),
                    ("enemy_effects_ids", CTX_EFF_BUCKETS)):
        for eid in (obs.get(key) or []):
            try:
                v[o + hash_bucket(int(eid), nb)] = 1.0
            except (TypeError, ValueError):
                pass
        o += nb
    # ⑪ 本场新进场的牌（生成 / 洗入随机位 / 从弃牌区回抽）：只给「是哪些」，顺序不给
    for nid in (obs.get("new_ids") or []):
        try:
            v[o + hash_bucket(int(nid), CTX_NEW_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass
    o += CTX_NEW_BUCKETS
    # ⑫ 规模量：新牌张数、效果区张数
    v[o + 0] = _clip01(len(obs.get("new_ids") or []) / 4.0)
    v[o + 1] = _clip01(len(obs.get("effects_ids") or []) / 6.0)
    o += CTX_EXTRA_SCALARS
    # ⑬ 完整卡组（手牌 + 牌库 + 弃牌 + 消耗 + 效果区 + 场上）多重集
    #   —— 「我到底有没有这张牌 / 这套还凑得齐吗」的现成入口，省得网络自己加三次。
    seen = {}
    for cid in (obs.get("full_ids") or []):
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        seen[cid] = seen.get(cid, 0) + 1
    for cid, n in seen.items():
        v[o + hash_bucket(cid, CTX_FULL_BUCKETS)] = _clip01(n / 6.0)
    o += CTX_FULL_BUCKETS
    # ⑭ 战场单位状态（冰封 / 禁足 / 中毒 / 增益减益 / 守护 / 行动轮数 / 嘲讽）
    #   界面上这些是**光环与徽标**，玩家一眼就看见；原来网络只看得到攻/血/横置。
    for b in (obs.get("board") or []):
        cell = int(_f(b.get("r"))) * 3 + int(_f(b.get("c")))
        if cell < 0 or cell >= N_CELLS:
            continue
        co = o + cell * CTX_CELL_STATUS
        v[co + 0] = 1.0 if _f(b.get("frozen")) else 0.0
        v[co + 1] = _clip01(_f(b.get("rooted")) / 2.0)
        v[co + 2] = _clip01(_f(b.get("poison_l")) / 4.0)
        v[co + 3] = _clip01(_f(b.get("poison_d")) / 8.0)
        v[co + 4] = _clip01(_f(b.get("abuff")) / 6.0)
        v[co + 5] = _clip01(_f(b.get("adebuff")) / 6.0)
        v[co + 6] = 1.0 if _f(b.get("guard")) else 0.0
        v[co + 7] = _clip01(_f(b.get("acts")) / 2.0)
        v[co + 8] = 1.0 if "嘲讽" in (b.get("affixes") or []) else 0.0
    o += N_CELLS * CTX_CELL_STATUS
    # ⑮ 全场词缀直方图（定长 25 列，按名字精确，不用哈希桶 —— 撞了会毁语义）
    for b in (obs.get("board") or []):
        for a in (b.get("affixes") or []):
            a = str(a)
            if a in CTX_AFFIX_NAMES:
                v[o + CTX_AFFIX_NAMES.index(a)] += 1.0
    for i in range(len(CTX_AFFIX_NAMES)):
        v[o + i] = _clip01(v[o + i] / 3.0)
    return v


def hash_bucket(cid, buckets=ID_BUCKETS):
    """卡牌 id → 桶。用固定乘子，保证跨进程 / 跨版本稳定（不能依赖 Python hash()）。"""
    return (int(cid) * 2654435761) % buckets


# ---------------------------------------------------------------- 动作索引

def action_to_index(action, pending_id=-1):
    """["kind", x, y] → 拍平后的下标。未知/越界返回 -1。"""
    if not action:
        return -1
    kind = action[0]
    x = int(action[1]) if len(action) > 1 else 0
    y = int(action[2]) if len(action) > 2 else 0
    if kind == "play":
        if not (0 <= x < HAND_MAX and 0 <= y < N_CELLS):
            return -1
        return OFF_PLAY + x * N_CELLS + y
    if kind == "spell":
        if not (0 <= x < HAND_MAX and 0 <= y < N_CELLS):
            return -1
        return OFF_SPELL + x * N_CELLS + y
    if kind == "effect":
        if not (0 <= x < HAND_MAX):
            return -1
        return OFF_EFFECT + x
    if kind == "attack":
        if not (0 <= x < N_CELLS and 0 <= y < N_CELLS):
            return -1
        return OFF_ATTACK + x * N_CELLS + y
    if kind == "move":
        if not (0 <= x < N_CELLS and 0 <= y < N_CELLS):
            return -1
        return OFF_MOVE + x * N_CELLS + y
    if kind == "end":
        return OFF_END
    if kind == "pick":
        # 待选种类由状态决定，不进动作下标；只有 code 占槽位。
        slot = pick_code_slot(y)
        return -1 if slot < 0 else OFF_PICK + slot
    return -1


def pick_code_slot(code):
    """pick 的 code → 待选槽（0..99）。

    * 普通待选：code = 候选下标（0..59）；-1（放弃）→ 60
    * 组合页：code = 槽号*10000 + 卡下标 → 槽号*30 + 下标（下标 0..29）；
      提交 90000 → 90；取消 90001 → 91
    """
    if code < 0:
        return 60
    if code >= 90000:
        return 90 if code == 90000 else 91
    if code >= 10000:
        slot = code // 10000
        idx = code % 10000
        if slot > 2 or idx >= 30:
            return -1
        return slot * 30 + idx
    return code if code < 60 else -1


class ActionMap:
    """一帧 obs 的动作映射：掩码 + index↔action 双向表。

    `mask` 是 bool[ACTION_DIM]，只有 `obs["actions"]` 里的动作是 True。
    同一 action 重复出现（引擎不该有，但容错）只记第一次。
    """

    __slots__ = ("mask", "act2idx", "idx2act")

    def __init__(self, obs):
        self.mask = np.zeros(ACTION_DIM, dtype=np.bool_)
        self.act2idx = {}
        self.idx2act = {}
        pid = int(obs.get("pending_id", KIND_ID_NONE) or KIND_ID_NONE)
        for a in obs.get("actions") or []:
            i = action_to_index(a, pid)
            if i < 0 or i in self.idx2act:
                continue
            key = (a[0], int(a[1]), int(a[2]))
            self.act2idx[key] = i
            self.idx2act[i] = list(a)
            self.mask[i] = True

    def __len__(self):
        return len(self.idx2act)

    def action_of(self, index):
        return self.idx2act.get(int(index))

    def index_of(self, action):
        return self.act2idx.get((action[0], int(action[1]), int(action[2])), -1)


def legal_action_indices(obs):
    """便捷：只取合法动作下标列表（有序，便于对照 obs["actions"]）。"""
    am = ActionMap(obs)
    return [am.index_of(a) for a in obs.get("actions") or []]
