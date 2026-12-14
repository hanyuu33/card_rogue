# -*- coding: utf-8 -*-
"""失败驱动重启课程（sim 侧，纯 seed 重放；不改游戏源码 / 维度 / 奖励）。

店长 12-10 顺序第②步。对标论文的 failure-driven restarts：
  - situation 分桶：layer × 失败房间类型（monster/elite/boss/rest…），
    每幕 start 另算一桶（0 场就死 / 决策数很少的局）。
  - 失败权重：从「失败多」的桶里优先重放（Thompson 采样 q=(loss+1)/(n+2)），
    成功局降权但保留（避免忘掉怎么赢）。
  - seed 精确重放：本环境全程 seed 驱动（env.reset(seed=...)），同一 seed
    重放同一整局 —— 这就是我们版的「从失败局面重放」；状态快照续训需改
    env_server.gd，越界，不做。

⚠️ 默认关闭（joint_ppo.py 不带 --fail-curriculum 时本模块不被调用），
   对正在跑的 s6 零影响。只重排 train_seeds，不碰 buffer / 网络 / 权重。
"""
import json
import random
from collections import defaultdict


def situation_of(row):
    """一条历史 row → situation key。贴论文 12 类（每幕 start + 首战类型）精神。"""
    layer = int(row.get("layer") or 1)
    rooms = row.get("rooms") or {}
    # 看这局死在哪种房间：优先 boss > elite > battle，取「输了」的那类
    lost_kind = None
    for kind in ("boss", "elite", "battle"):
        s = rooms.get(kind) or {}
        n = int(s.get("n") or 0)
        won = int(s.get("won") or 0)
        if n > won:
            lost_kind = kind
            break
    decisions = int(row.get("decisions") or 0)
    if lost_kind is None:
        # 没打输任何房间：要么通关，要么 cut/stop，归该幕 start（决策少）或 battle
        return (layer, "start" if decisions <= 8 else "battle")
    return (layer, lost_kind)


def collect_history(curriculum_dirs):
    """从若干历史目录的 train_*.json 收集 {situation: [seed...]} 与胜负标记。"""
    buckets = defaultdict(list)   # situation -> [(seed, won), ...]
    for d in curriculum_dirs:
        for f in d.glob("train_*.json"):
            try:
                rows = json.loads(f.read_text(encoding="utf-8"))
            except Exception:
                continue
            for r in rows:
                seed = int(r.get("seed") or 0)
                if not (10**9 < seed < 2 * 10**9):
                    continue   # 只收训练段 seed 区间，评估 seed 不重放
                won = 1 if str(r.get("result", "")).startswith("通关") else 0
                buckets[situation_of(r)].append((seed, won))
    return buckets


def resample_seeds(train_seeds, episodes, curriculum_dirs, seed, failure_share=0.5):
    """把每批 episodes 里 failure_share 比例的 seed 换成失败重放 seed。

    只改 train_seeds（list of int），原地返回新 list。
    - 失败桶按 Thompson q=(loss+1)/(n+2) 采样（失败越多的桶越常被抽到）；
    - 选中桶后，桶内 seed 均匀抽（成功 seed 保留但占比随桶内失败率自然降低）；
    - 每批替换 k=max(1, int(episodes*failure_share)) 个，和现有 --curriculum 同口径。
    """
    buckets = collect_history(curriculum_dirs)
    if not buckets:
        return train_seeds
    rnd = random.Random(seed + 1)
    # 每个 situation 的失败样本池（只放 won=0 的 seed 做重放主力）
    fail_pool = {}
    for sit, rows in buckets.items():
        fails = [s for s, w in rows if not w]
        if fails:
            fail_pool[sit] = fails
    if not fail_pool:
        return train_seeds
    sits = sorted(fail_pool)
    k = max(1, int(episodes * failure_share))
    out = list(train_seeds)
    for start in range(0, len(out), episodes):
        # Thompson：每个桶抽一个 Beta 后验样本，取最大者
        scores = []
        for sit in sits:
            n = len(buckets[sit])
            loss = len(fail_pool[sit])
            q = rnd.betavariate(loss + 1, n - loss + 2)
            scores.append(q)
        best = sits[max(range(len(sits)), key=lambda i: scores[i])]
        picks = rnd.sample(fail_pool[best], min(k, len(fail_pool[best])))
        out[start:start + len(picks)] = picks
    return out


def summary(buckets):
    """诊断用：打印每个 situation 的样本数 / 失败率。"""
    lines = []
    for sit in sorted(buckets):
        rows = buckets[sit]
        n = len(rows)
        loss = sum(1 for _, w in rows if not w)
        lines.append("  L%d %-6s n=%3d 失败=%.0f%%" % (sit[0], sit[1], n, 100.0 * loss / n))
    return "\n".join(lines)


def frontier_seeds(fresh, episodes, directory, seed):
    """Replay balanced L1 situations from training history, with half the batch fresh."""
    pools = defaultdict(set)
    for path in sorted(directory.glob("train_*.json")):
        for row in json.loads(path.read_text(encoding="utf8")):
            s = row["seed"]
            if not 10**9 < s < 2 * 10**9 or row["cut"]:
                continue
            rooms = row["rooms"]
            if row["layer"] >= 2:
                pools["crossed"].add(s)
            elif rooms.get("boss", {}).get("n", 0):
                pools["boss"].add(s)
            elif row["decisions"] <= 8 and rooms.get("elite", {}).get("n", 0) > rooms.get("elite", {}).get("won", 0):
                pools["early_elite"].add(s)
    if set(pools) != {"crossed", "boss", "early_elite"}:
        raise ValueError("Frontier replay requires all three first-layer situations")
    rng = random.Random(seed + 2)
    out = list(fresh)
    for start in range(0, len(fresh), episodes):
        k = episodes // 8
        reserved = set(fresh[start+4*k:start+episodes])
        picks = []
        for bucket, count in (("crossed", k), ("boss", k), ("early_elite", 2*k)):
            sample = rng.sample(sorted(pools[bucket] - reserved), count)
            picks.extend(sample)
            reserved.update(sample)
        out[start:start+len(picks)] = picks
    return out
