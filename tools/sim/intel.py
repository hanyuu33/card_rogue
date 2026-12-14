# -*- coding: utf-8 -*-
"""局外战力情报向量：把评估器的画像+长远情报摊成固定长度特征。

店长 12-10 口径：评估器是情报官，输出多维情报给局外自己组合，不替它下结论。
本模块把 power_net 的 profile() 输出展平成 INTEL_DIM 维向量，拼到局外 encode_global
后面，由局外网络自己学怎么用。可选的局外塑形单独在固定上下文下计算牌组势能。

情报维度（25维）：
  - 画像 win  11维：各裁决关胜率 0~1
  - 画像 loss 11维：各裁决关掉血 0~1（/100）
  - 长远 lt    3维：boss/elite/normal 与强构筑相似度 0~1

环境变量 SIM_INTEL=1 才启用（INTEL_DIM=25）；默认关闭（0），旧脚本零影响。
缓存键 = (牌组, HP, 上限, 遗物) —— Codex sol 12-10 诊断：旧版只按 deck_ids
命中，领遗物 / 掉血后会继续读旧画像，等于「评分器看不见资源与伤势」。
改成全上下文键后只要任一维变化就重算；同一状态仍然只 forward 一次。
"""
import os
from functools import lru_cache
import numpy as np

INTEL_ON = os.environ.get("SIM_INTEL", "0") == "1"
INTEL_DIM = 25 if INTEL_ON else 0
BANDS = ("boss", "elite", "normal")

_net = None
_levels = None
_cache = {}
_hits = 0


def init(path="runs/power_net_iter2.pt"):
    """worker 初始化时加载评估器一次。"""
    global _net, _levels, _cache
    if not INTEL_ON:
        return
    if _net is not None:
        return
    import torch, importlib.util
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("_pn", os.path.join(here, "_train_power_net.py"))
    pn = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pn)
    st = torch.load(os.path.join(here, path), map_location="cpu", weights_only=False)
    pn.LEVELS_CACHE = st["levels"]
    net = pn.PowerNet(st["deck_dim"], len(st["levels"]), st["hidden"])
    net.load_state_dict(st["model"])
    net.eval()
    _net, _levels = net, list(st["levels"])
    _cache = {}
    print("[intel] 评估器就绪 %s，%d关画像" % (path, len(_levels)), flush=True)


def encode(run):
    """从 obs['run'] 构造情报向量；SIM_INTEL=0 时返回空数组。"""
    if not INTEL_ON or _net is None:
        return np.zeros(0, dtype=np.float32)
    # deck_ids 可能是 int 列表或 dict 列表
    raw = run.get("deck_ids") or []
    deck = []
    for x in raw:
        try:
            deck.append(int(x.get("id") if isinstance(x, dict) else x))
        except (TypeError, ValueError):
            continue
    hp = float(run.get("hp") or 100)
    mhp = max(1.0, float(run.get("max_hp") or 100))
    relics = [int(r) for r in (run.get("relics") or []) if str(r).lstrip("-").isdigit()]
    # 全上下文缓存键：牌组 + 当前血 + 上限 + 遗物身份（顺序敏感但同一状态稳定）。
    key = (tuple(deck), hp, mhp, tuple(relics))
    global _hits
    if key in _cache:
        _hits += 1
        return _cache[key]
    prof = _net.profile(deck, relics=relics, hp=hp, max_hp=mhp)
    win = [float(w) for _, w in prof["win"]]
    loss = [min(1.0, float(l) / 100.0) for _, l in prof["loss"]]
    lt = [float(prof["lt"].get(b, 0.0)) for b in BANDS]
    vec = np.asarray((win + loss + lt)[:INTEL_DIM], dtype=np.float32)
    if len(vec) < INTEL_DIM:
        vec = np.pad(vec, (0, INTEL_DIM - len(vec)))
    _cache[key] = vec
    return vec


def cache_stats():
    return dict(size=len(_cache), hits=_hits)


@lru_cache(maxsize=32768)
def deck_potential(deck, hp=100, max_hp=100, relics=()):
    """Evaluate the deck multiset at a fixed HP/relic context (shaping baseline)."""
    from power_lt import BANDS as EXAMS

    profile = _net.profile(deck, hp=hp, max_hp=max_hp, relics=list(relics))
    boss = [win for level, win in profile['win'] if level in EXAMS['boss']]
    if len(boss) != len(EXAMS['boss']) or 'boss' not in profile['lt']:
        raise ValueError('Deck shaping requires a complete boss profile and similarity prototype')
    return 0.75 * sum(boss) / len(boss) + 0.25 * profile['lt']['boss']
