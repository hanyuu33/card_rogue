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

import json
import math
import os
import re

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

# 全局：定长 28 维 → R1035 追加 10 维「卡组构成」→ 38
_BASE_GLOBAL_DIM = 28
GLOBAL_DIM = _BASE_GLOBAL_DIM + len(CARD_KINDS) + 3 + 1
BASE_GLOBAL_DIM = GLOBAL_DIM      # 38：老管线（v 系列之前的局外权重）用的就是这个

# ---- R1022：局外决策上下文（店长口径 2026-12-07 21:56/21:58）----
# 「一个决策不能孤立」：道具身份、卡组每一张的身份、工具、职业、本层 Boss —— 现在只有
#   卡种张数/均价 + 遗物件数，等于把「带什么牌、带什么道具」抹成同一个状态。
# ⚠️ 默认关闭（`SIM_OBS_CTX=1` 才启用）：打开后 GLOBAL_DIM 变化 → 旧权重不兼容。
M_CTX_DECK_BUCKETS = 64    # 卡组身份桶（带计数）
M_CTX_RELIC_BUCKETS = 32   # 道具身份桶（R1023：16 → 32，道具表 100+ 件，16 桶撞得太狠）
M_CTX_TOOL_BUCKETS = 16    # 工具身份桶
M_CTX_CLS_BUCKETS = 8      # 职业一热
M_CTX_BOSS_BUCKETS = 8     # 本层 Boss 身份
# R1023：本层「还剩哪些种类的房间」—— 整层规划的一眼信息（篝火/商店/精英各几个）
M_CTX_MAP_LEFT = ["battle", "elite", "boss", "event", "rest", "shop", "chest", "unknown"]
M_CTX_DIM = (M_CTX_DECK_BUCKETS + M_CTX_RELIC_BUCKETS + M_CTX_TOOL_BUCKETS
             + M_CTX_CLS_BUCKETS + M_CTX_BOSS_BUCKETS + len(M_CTX_MAP_LEFT))
OBS_CTX = os.environ.get("SIM_OBS_CTX", "0") == "1"
IDX_M_CTX = BASE_GLOBAL_DIM
GLOBAL_DIM = BASE_GLOBAL_DIM + (M_CTX_DIM if OBS_CTX else 0)
# ⚠️ R1035：卡组构成本来是**零维** —— 全局只有 `deck`（张数/40），选项里只有
#   这张卡自己的 cost/pow/hp。于是「这张卡对我这套牌有没有用」在策略眼里
#   根本不存在：选第 25 张牌时的打分和第 3 张时**一模一样**。
#   症状（diag_macro 3 局）：层 2 带 26 张牌、卡种是「风元素+送葬+巨鼠+火焰箭」
#   这种纯杂牌堆，没有任何方向。
IDX_DECK_KIND = _BASE_GLOBAL_DIM                        # +0..5 各卡种张数 /20
IDX_DECK_AVG_COST = IDX_DECK_KIND + len(CARD_KINDS)     # 均价 /6
IDX_DECK_AVG_POW = IDX_DECK_AVG_COST + 1                # 均攻 /20
IDX_DECK_AVG_HP = IDX_DECK_AVG_COST + 2                 # 均血 /30
IDX_DECK_FOCUS = IDX_DECK_AVG_COST + 3                  # 最高频卡种占比（集中度）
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

## R1035 追加两件事（都追加在**末尾**，理由见上）：
## ① 卡牌的**效果数值**。124 张技能 / 61 效果 / 6 场地 / 7 诅咒在 cards.json 里
##    `power` / `health` 全是 0，真正的战力只写在中文 `effect_text` 里：
##    火焰箭「对一个目标造成 17 点伤害」→ power=0 / health=0。
##    于是网络眼里「2 费的火焰箭」和「2 费的击退」完全同分，唯一区别是费用。
##    症状（stats_s12，20 局 657 次卡牌提供）：技能被提供 42.0%、只抓 0.5%；
##    场地 5.6% / 0%；效果卡靠「费用 0」被抓 62.9% —— 抓牌只看费用和卡种。
## ② 这张卡**跟当前卡组的关系**（同名卡种张数 / 占比 / 费用偏离均价）。
EFF_DIMS = 7
IDX_EFF_DMG = IDX_PICK_DEL + 1             # 伤害总量 /30
IDX_EFF_HEAL = IDX_EFF_DMG + 1             # 治疗量 /20
IDX_EFF_BLOCK = IDX_EFF_DMG + 2            # 格挡量 /20
IDX_EFF_DRAW = IDX_EFF_DMG + 3             # 抽牌数 /4
IDX_EFF_BUFF = IDX_EFF_DMG + 4             # 「+N」增益合计 /10
IDX_EFF_SPAN = IDX_EFF_DMG + 5             # 0 单体 / 0.5 单体指向 / 1.0 范围
IDX_EFF_HAS = IDX_EFF_DMG + 6              # 有没有 effect_text
IDX_SAME_KIND = IDX_EFF_DMG + EFF_DIMS     # 卡组里同卡种张数 /20
IDX_KIND_SHARE = IDX_SAME_KIND + 1         # 同卡种占比
IDX_COST_DIFF = IDX_SAME_KIND + 2          # 这张卡费用 − 卡组均价（+0.5 居中）
## ---- R1023：候选**是哪一张牌**（身份），只追加在末尾 ----
## 为什么必须补：R1035 补了「效果数值」，但两张同为 2 费 17 伤的技能仍然同分 ——
##   而「这张正好补我这套 combo 的缺口」恰恰是唯一无法从数值里读出来的信息。
##   与全局的卡组身份桶用同一乘子，所以「选项里这张牌」↔「我牌库里那张牌」
##   落进同一个桶，策略能直接对上（桶冲突仍在，先粗分）。
M_CTX_OPT_CARD_BUCKETS = 64
M_CTX_OPT_RELIC_BUCKETS = 16
IDX_OPT_CARD_ID = IDX_COST_DIFF + 1        # 候选卡身份桶
IDX_OPT_RELIC_ID = IDX_OPT_CARD_ID + M_CTX_OPT_CARD_BUCKETS
## ---- R1036：大宝箱二选一的「拿生命之种」那一项（追加在末尾，理由见上）----
## 为什么必须补：两个选项的 `op` 都是 `claim`（真游戏同一个按钮位），
## 只差在拿什么；relic 身份桶只有 16 格、6062 会和候选道具撞桶，
## 一旦撞上网络看到的就是「两个一模一样的领取」——信物在这一步被随机丢掉。
IDX_OPT_TAKE_KEY = IDX_OPT_RELIC_ID + M_CTX_OPT_RELIC_BUCKETS
## R1037（店长 12-10 夜间）：商店第三行「屠戮匕首」是 6063 信物，但选项里
## 只有 `key="dagger"` + 价格，`relic` 字段是空的 —— 局外此前**看不见它是信物**，
## 只当成一个普通服务。探针 `_probe_key_route.py`：24 局里商店出现 9 次、100% 进店，
## keys 增量却是 0。补末尾一维让局外能认出它，旧 checkpoint 扩列补零即可。
IDX_OPT_DAGGER = IDX_OPT_TAKE_KEY + 1
OPT_DIM = IDX_OPT_DAGGER + 1

## 供「重训卡牌判断」用：选项里**只跟卡本身有关**的那几列。
## 为什么需要：s12/s13 的抓牌统计是「技能被提供 37~42%、只抓 0~0.5%」，
## 而对照实验（`swap_spells.py` + `eval_by_level`，普通·难 各 132 局）显示
## 把技能换成**同费中位盟友**后胜率 55% → 20% —— 技能是卡组主力，不是废卡。
## 也就是说 s12 的「一票否决技能」是**学歪了**的偏见，来源只能是这几列：
##   ① 技能/效果/场地的 pow、hp 恒为 0 → 「0 费 0 攻 0 血」看着就是废；
##   ② rarity 与卡种高度相关（盟友 66/133 落在 4~5，技能只有 17/124）
##      → 「稀有度高＝好」被当成卡种代理。
## `--reset-card-w` 把这 11 列清零，让卡牌判断改由 R1035 的效果数值重建，
## 同时**保留**地图/商店习惯（它们不依赖这些列）。
IDX_OPT_RARITY = N_KIND + len(TYPES) + 9                       # 选项的 rarity 标量
IDX_CARD_STATS = (N_KIND + len(TYPES) + 9 + 4 + len(OPS) + len(ACTS))  # cost 起始
CARD_STATS_N = 4 + len(CARD_KINDS)                             # cost/pow/hp/rng/ckind



# ─────────────────────────────────────────────── 卡表（读一次，缓存在进程里）
## 为什么在编码侧读 cards.json 而不是让 `run_env` 把效果数值算好送过来：
##   ① 结算口径（伤害/治疗/抽牌）本来就写在文案里，GDScript 侧没有现成的聚合值；
##   ② 这是**只读的静态表**，放在 python 侧改起来不用动常驻环境进程
##      （改 .gd 就得重启 8 个环境，今天已经栽过一次）。
_CARD_DB = None


def _parse_effect(text):
    """把一句中文 effect_text 折成几个粗数值（代理量，不求精确）。

    「造成 17 点伤害」→ dmg 17；「回复 5 点生命」→ heal 5；「抽 2 张」→ draw 2。
    ```
    为什么用正则硬抠而不是读结构化字段：cards.json 里这批卡**根本没有**
    结构化字段，`power` / `health` 都是 0，战力只活在文案里。
    """
    d = {"dmg": 0, "heal": 0, "block": 0, "draw": 0, "buff": 0}
    t = str(text or "")
    if not t:
        return d
    for m in re.finditer(r"([0-9]+)\s*点伤害", t):
        d["dmg"] += int(m.group(1))
    for m in re.finditer(r"(?:回复|恢复|治疗)\s*(?:至多\s*)?([0-9]+)", t):
        d["heal"] += int(m.group(1))
    for m in re.finditer(r"([0-9]+)\s*点(?:格挡|护甲)", t):
        d["block"] += int(m.group(1))
    for m in re.finditer(r"抽(?:牌)?\s*([0-9]+)", t):
        d["draw"] += int(m.group(1))
    for m in re.finditer(r"\+([0-9]+)", t):
        d["buff"] += int(m.group(1))
    return d


def card_db():
    global _CARD_DB
    if _CARD_DB is not None:
        return _CARD_DB
    out = {}
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        "..", "..", "cards.json")
    try:
        with open(path, encoding="utf-8") as f:
            raw = json.load(f)
    except (OSError, ValueError):
        _CARD_DB = out
        return out
    items = raw.get("cards", raw) if isinstance(raw, dict) else raw
    span_tab = {"unit": 0.5, "cell": 1.0, "self": 0.0, "none": 0.0}
    for c in items if isinstance(items, list) else []:
        if not isinstance(c, dict) or c.get("id") is None:
            continue
        try:
            cid = int(c["id"])
        except (TypeError, ValueError):
            continue
        e = _parse_effect(c.get("effect_text"))
        txt = str(c.get("effect_text", "") or "").strip()
        out[cid] = {
            "kind": str(c.get("kind", "")),
            "rarity": _f(c.get("rarity")),
            "cost": _f(c.get("cost")),
            "pow": _f(c.get("power")),
            "hp": _f(c.get("health")),
            "dmg": e["dmg"], "heal": e["heal"], "block": e["block"],
            "draw": e["draw"], "buff": e["buff"],
            "span": span_tab.get(str(c.get("target_mode", "") or ""), 0.0),
            "has_eff": 1.0 if txt else 0.0,
        }
    _CARD_DB = out
    return out


def deck_stats(run):
    """当前卡组构成：各卡种张数、均价、均攻/血、集中度。

    `deck_ids` 里可能有 `cards.json` 查不到的 id（附魔后的合成 id / 诅咒等），
    这类只计入总数，不污染均值 —— 与其瞎猜，不如让它缺席。
    """
    db = card_db()
    cnt = {k: 0 for k in CARD_KINDS}
    n = 0
    tn = 0
    tc = tp = th = 0.0
    for raw in (run.get("deck_ids") or []):
        cid = raw.get("id") if isinstance(raw, dict) else raw
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        tn += 1
        m = db.get(cid)
        if not m:
            continue
        n += 1
        if m["kind"] in cnt:
            cnt[m["kind"]] += 1
        tc += m["cost"]
        tp += m["pow"]
        th += m["hp"]
    top = max(cnt.values()) if cnt else 0
    return {
        "cnt": cnt, "n": n, "total": max(1, tn),
        "avg_cost": (tc / n) if n else 0.0,
        "avg_pow": (tp / n) if n else 0.0,
        "avg_hp": (th / n) if n else 0.0,
        "focus": (top / n) if n else 0.0,
        "has": n > 0,
    }




def deck_power(run):
    """当前卡组的「上下文战力」——用来给抓卡动作发学分。

    店长口径（12-10 01:32）：**禁止给单卡绑定固定战力**。同一张卡在不同卡组 /
    道具 / 位置下战力天差地别，静态分值会毁掉灵活判断。所以这里评的不是「这张卡
    值多少」，而是「这套卡组现在有多强」；抓卡的奖励取抓前抓后的差，于是：

      * 卡组缺这类卡 → 边际稀缺度高 → 加分多；
      * 同类已经堆了三四张 → 边际递减 → 加分趋近 0（自然学会别乱抓）；
      * 道具 / 职业 / 层数作为乘子进来 → 同一个增量在不同处境下价值不同。

    只做训练塑形，不改变任何观测维度，也不写进 cards.json。
    """
    db = card_db()
    ids = run.get("deck_ids") or []
    qualities = []           # 每张卡的「单卡质量分」，诅咒为负
    cnt = {k: 0 for k in CARD_KINDS}
    cost_sum = 0.0
    n = 0
    for raw in ids:
        cid = raw.get("id") if isinstance(raw, dict) else raw
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        m = db.get(cid)
        if not m:
            continue
        n += 1
        k = m["kind"]
        cnt[k] = cnt.get(k, 0) + 1
        cost_sum += m["cost"]
        # 单位强度：攻 + 血的一半；效果强度：伤害/治疗/格挡/抽牌/增益
        body = m["pow"] + 0.5 * m["hp"]
        eff = m["dmg"] + m["heal"] + m["block"] + 3.0 * m["draw"] + m["buff"]
        base = (body + eff) * (0.5 + 0.5 * _clip01(m["rarity"] / 4.0))
        if k == "诅咒":
            qualities.append(-(base if base > 0 else 1.0))
        else:
            qualities.append(base)
    if n == 0:
        return 0.0
    # ── 核心：与张数无关 ─────────────────────────────────────────
    # 店长口径（12-10 01:38）：「加卡必增、删卡必减」是根本性错误，
    # 卡组强度和张数必须无关。所以用**平均单卡质量**而非总量：
    #   * 抓进一张强于当前均值的卡 → 均值上升 → 加分；
    #   * 抓进一张废卡 → 均值被拉低 → 扣分（不奖励乱抓）；
    #   * 删掉一张废卡 → 均值上升 → 加分（奖励精简）；
    #   * 单纯多一张一样的卡 → 均值不变 → 不加分。
    # log1p 只用来压缩卡面量级（盟友动辄 200+），不引入张数依赖。
    avg_q = sum(qualities) / float(n)
    strength = math.log1p(max(0.0, avg_q))
    # 结构项：卡种多样性（占比，天然与张数无关）+ 费用曲线健康度
    kinds = sum(1 for k in ("盟友", "技能", "效果", "工事", "场地") if cnt.get(k, 0) > 0)
    diversity = kinds / 5.0
    avg_cost = cost_sum / n
    curve = 1.0 - _clip01(abs(avg_cost - 2.0) / 4.0)
    raw_power = strength * 0.55 + diversity * 0.35 + curve * 0.25
    # 处境乘子：道具越多、层数越早，这套卡组越值钱（同一增量在不同处境下价值不同）
    relic_mult = 1.0 + 0.10 * len(run.get("relics") or [])
    layer_early = 1.0 + 0.20 * max(0, 2 - int(_f(run.get("layer"), 1)))
    return max(0.0, raw_power) * relic_mult * layer_early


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
    # ---- R1035：卡组构成（见 IDX_DECK_KIND 上方）----
    ds = deck_stats(run)
    for i, k in enumerate(CARD_KINDS):
        v[IDX_DECK_KIND + i] = _clip01(ds["cnt"][k] / 20.0)
    v[IDX_DECK_AVG_COST] = _clip01(ds["avg_cost"] / 6.0)
    v[IDX_DECK_AVG_POW] = _clip01(ds["avg_pow"] / 20.0)
    v[IDX_DECK_AVG_HP] = _clip01(ds["avg_hp"] / 30.0)
    v[IDX_DECK_FOCUS] = _clip01(ds["focus"])
    if OBS_CTX:
        _encode_ctx(run, v, IDX_M_CTX)
    return v


def _bucket(cid, buckets):
    """卡牌/道具 id → 固定桶（与 encode.py 同乘子，跨进程稳定）。"""
    return (int(cid) * 2654435761) % buckets


def _name_bucket(name, buckets):
    s = str(name or "")
    if s == "":
        return -1
    h = 0
    for ch in s.encode("utf-8"):
        h = (h * 131 + ch) & 0xFFFFFFFF
    return h % buckets


def _encode_ctx(run, v, base):
    """R1022：道具/卡组/工具/职业/本层 Boss 的身份 —— 局外决策的实际依据。"""
    o = base
    seen = {}
    for cid in (run.get("deck_ids") or []):
        try:
            cid = int(cid)
        except (TypeError, ValueError):
            continue
        seen[cid] = seen.get(cid, 0) + 1
    for cid, n in seen.items():
        v[o + _bucket(cid, M_CTX_DECK_BUCKETS)] = _clip01(n / 4.0)
    o += M_CTX_DECK_BUCKETS
    for rid in (run.get("relics") or []):
        try:
            v[o + _bucket(rid, M_CTX_RELIC_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass
    o += M_CTX_RELIC_BUCKETS
    for tid in (run.get("tools") or []):
        try:
            v[o + _bucket(tid, M_CTX_TOOL_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass
    o += M_CTX_TOOL_BUCKETS
    ci = _name_bucket(run.get("cls"), M_CTX_CLS_BUCKETS)
    if ci >= 0:
        v[o + ci] = 1.0
    o += M_CTX_CLS_BUCKETS
    try:
        if int(run.get("boss") or 0) > 0:
            v[o + _bucket(run.get("boss"), M_CTX_BOSS_BUCKETS)] = 1.0
    except (TypeError, ValueError):
        pass
    o += M_CTX_BOSS_BUCKETS
    # 本层剩余房间（按类型）—— 计划「还够不够一个篝火回血」「商店还剩几家」
    left = run.get("map_left") or {}
    for i, t in enumerate(M_CTX_MAP_LEFT):
        key = t
        if t == "chest":
            n = _f(left.get("chest")) + _f(left.get("bigchest")) + _f(left.get("treasure"))
        elif t == "unknown":
            n = _f(left.get("unknown")) + _f(left.get("?"))
        else:
            n = _f(left.get(key))
        v[o + i] = _clip01(n / 8.0)
    return v


def encode_option(x, gold, ds=None):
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
    # ---- R1035：效果数值 + 与卡组的关系（见 EFF_DIMS 上方）----
    if has_card:
        m = card_db().get(int(x["card"])) if str(x.get("card", "")).lstrip("-").isdigit() else None
        if m:
            v[IDX_EFF_DMG] = _clip01(m["dmg"] / 30.0)
            v[IDX_EFF_HEAL] = _clip01(m["heal"] / 20.0)
            v[IDX_EFF_BLOCK] = _clip01(m["block"] / 20.0)
            v[IDX_EFF_DRAW] = _clip01(m["draw"] / 4.0)
            v[IDX_EFF_BUFF] = _clip01(m["buff"] / 10.0)
            v[IDX_EFF_SPAN] = m["span"]
            v[IDX_EFF_HAS] = m["has_eff"]
            if ds is not None and ds.get("has"):
                k = m["kind"]
                same = ds["cnt"].get(k, 0)
                v[IDX_SAME_KIND] = _clip01(same / 20.0)
                v[IDX_KIND_SHARE] = _clip01(same / float(max(1, ds["n"])))
                v[IDX_COST_DIFF] = _clip01(
                    0.5 + (_f(x.get("cost")) - ds["avg_cost"]) / 12.0)
    # ---- R1023：候选身份（卡 / 道具）----
    cid = x.get("card")
    if cid is not None:
        try:
            v[IDX_OPT_CARD_ID + _bucket(int(cid), M_CTX_OPT_CARD_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass
    rid = x.get("relic")
    # 遗物三处写法不一致：奖励用 `relic`、开局选道具用 `id`、商店第二行另有 slot。
    if rid is None and str(x.get("kind", "")) == "relic":
        rid = x.get("id")
    if rid is not None:
        try:
            v[IDX_OPT_RELIC_ID + _bucket(int(rid), M_CTX_OPT_RELIC_BUCKETS)] = 1.0
        except (TypeError, ValueError):
            pass
    # ---- R1036：这一项是「拿信物（生命之种）」----
    if x.get("take_key"):
        v[IDX_OPT_TAKE_KEY] = 1.0
    # ---- R1037：商店第三行的屠戮匕首 = 6063 信物 ----
    if str(x.get("key", "")) == "dagger":
        v[IDX_OPT_DAGGER] = 1.0
    return v


def encode_options(obs):
    run = obs.get("run") or {}
    gold = _f(run.get("gold"))
    ds = deck_stats(run)
    opts = (obs.get("opts") or [])[:MAX_OPTS]
    n = len(opts)
    m = np.zeros((n, OPT_DIM), dtype=np.float32)
    for i, x in enumerate(opts):
        m[i] = encode_option(x, gold, ds)
    return m, n


if __name__ == "__main__":
    print("GLOBAL_DIM=%d OPT_DIM=%d MAX_OPTS=%d" % (GLOBAL_DIM, OPT_DIM, MAX_OPTS))
