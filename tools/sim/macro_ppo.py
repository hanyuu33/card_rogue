# -*- coding: utf-8 -*-
"""局外 PPO（R1006）—— per-option 策略 + 两个头。

店长的目标（原话）：「对每个选项算出选择概率 + 能够计算即时胜率（仅局外）」。
这正好对应两个输出头：

    logit_i = f(全局状态, 第 i 个选项)   → masked softmax → P(选第 i 个)
    win     = g(全局状态)                → sigmoid      → 即时通关概率

为什么「即时胜率」单独一个头、不复用 value：
  value 拟合的是**折扣回报**（含掉血 / 层数这些塑形项），它的数值不是概率；
  win 头直接用「这局最后通没通关」做 BCE，输出才是可读的百分比。
  两者同时训练、可以互相校验（win ≈ 1 且层数低 → 说明回报塑形偏了）。

用法：
    python macro_ppo.py --iters 60 --episodes 8 --diff 0 --out runs/macro_a
    python macro_ppo.py --eval-only --ckpt runs/macro_a/best.pt --games 20
"""

import argparse
import csv
import os
import random
import time

import numpy as np
import torch
import torch.nn as nn

from macro_encode import (CARD_STATS_N, GLOBAL_DIM, IDX_CARD_STATS,
                          IDX_OPT_RARITY, MAX_OPTS, OPT_DIM, N_KIND, TYPE_INDEX,
                          encode_global, encode_options)
from run_env_client import RunEnvClient, wait_port

NEG = -1e9
IDX_OPT_ELITE = N_KIND + TYPE_INDEX["elite"]   # 选项向量里「精英房」one-hot 的下标


class MacroPolicy(nn.Module):
    def __init__(self, hidden=128, intel_dim=0, progress_aux=False, elite_l1_bias=0.0):
        super().__init__()
        self.intel_dim = intel_dim
        self.g = nn.Sequential(nn.Linear(GLOBAL_DIM + intel_dim, hidden), nn.ReLU(),
                               nn.Linear(hidden, hidden), nn.ReLU())
        self.o = nn.Sequential(nn.Linear(OPT_DIM, hidden), nn.ReLU(),
                               nn.Linear(hidden, hidden), nn.ReLU())
        self.score = nn.Sequential(nn.Linear(hidden * 2, hidden), nn.ReLU(),
                                   nn.Linear(hidden, 1))
        self.v = nn.Linear(hidden, 1)
        self.w = nn.Linear(hidden, 1)
        # 小初始化：策略头一开始接近均匀，不要带随机偏好
        nn.init.orthogonal_(self.score[-1].weight, 0.01)
        nn.init.zeros_(self.score[-1].bias)
        nn.init.orthogonal_(self.v.weight, 1.0)
        nn.init.orthogonal_(self.w.weight, 1.0)
        nn.init.zeros_(self.w.bias)
        self.progress = nn.Linear(hidden, 2) if progress_aux else None
        # 店长 12-10 口径：给「一层绕开精英」一个可学习的起跑偏置。
        # 它是策略先验，不是焊死的规则——训练中梯度会按需抬回/压低。
        # 默认 0 不改变任何旧行为；只对 layer==1 且选项类型为 elite 生效。
        self.elite_l1_bias = nn.Parameter(torch.tensor(float(elite_l1_bias)))

    def forward(self, g, opts, mask, isolate_heads=False):
        zg = self.g(g)                                   # [B,H]
        b, k, _ = opts.shape
        zo = self.o(opts.reshape(b * k, OPT_DIM)).reshape(b, k, -1)
        h = torch.cat([zg.unsqueeze(1).expand(b, k, -1), zo], dim=-1)
        logits = self.score(h).squeeze(-1)
        # g[:,0] = clip(layer/3,0,1)，layer==1 → 1/3；用 <=0.5 判一层。
        # opts[...,IDX_OPT_ELITE] = 该选项是否为精英房的 one-hot。
        is_l1 = (g[:, 0] <= 0.5).unsqueeze(1).to(logits.dtype)
        is_elite = opts[:, :, IDX_OPT_ELITE].to(logits.dtype)
        logits = logits + self.elite_l1_bias * is_l1 * is_elite
        logits = logits.masked_fill(~mask, NEG)
        head_input = zg.detach() if isolate_heads else zg
        return logits, self.v(head_input).squeeze(-1), self.w(head_input).squeeze(-1)


class MacroBuf:
    """按步存：全局向量 / 选项矩阵 / 掩码 / 选中下标 / logp / value / 回报 / 终局。

    内存：40 选项 × 55 维 × 4096 步 ≈ 36 MB（float32）—— 可接受，
    而且只有 rollout 期间存在。
    """

    def __init__(self, cap, g_dim=None):
        # g_dim 默认 GLOBAL_DIM；联合训练带情报向量时由调用方传入
        # 网络首层宽度（GLOBAL_DIM + intel_dim），否则热启动扩列后写入会越界。
        self.g = np.zeros((cap, GLOBAL_DIM if g_dim is None else int(g_dim)), dtype=np.float32)
        self.o = np.zeros((cap, MAX_OPTS, OPT_DIM), dtype=np.float32)
        self.m = np.zeros((cap, MAX_OPTS), dtype=np.bool_)
        self.a = np.zeros(cap, dtype=np.int64)
        self.lp = np.zeros(cap, dtype=np.float32)
        self.v = np.zeros(cap, dtype=np.float32)
        self.r = np.zeros(cap, dtype=np.float32)
        self.d = np.zeros(cap, dtype=np.float32)
        self.out = np.zeros(cap, dtype=np.float32)
        self.span = np.ones(cap, dtype=np.int32)
        self.n = 0

    def full(self):
        return self.n >= len(self.r)


def pad_opts(mat, n):
    """把 n 个选项放进定长 [MAX_OPTS, OPT_DIM]，其余行为 0 且掩码 False。"""
    o = np.zeros((MAX_OPTS, OPT_DIM), dtype=np.float32)
    m = np.zeros(MAX_OPTS, dtype=np.bool_)
    o[:n] = mat[:n]
    m[:n] = True
    return o, m


@torch.no_grad()
def pick_action(model, g, opts, mask, device, greedy=False, temp=1.0, sample_counts=None,
                force_idx=None):
    """force_idx: 训练侧示范动作——强制选该下标，但 logp/value **仍用策略自己的分布**，
    这样它是一条合法的 on-policy 样本，能写进 buffer 被 PPO 学到（区别于盲抓随机步）。"""
    G = torch.from_numpy(g).to(device).unsqueeze(0)
    O = torch.from_numpy(opts).to(device).unsqueeze(0)
    M = torch.from_numpy(mask).to(device).unsqueeze(0)
    logits, v, w = model(G, O, M)
    logits = logits[0] / max(1e-6, temp)
    if force_idx is not None and 0 <= int(force_idx):
        idx = int(force_idx)
        dist = torch.distributions.Categorical(logits=logits)
        return (idx, float(dist.log_prob(torch.tensor(idx, device=device))),
                float(v.item()), float(torch.sigmoid(w[0]).item()))
    if greedy:
        idx = int(torch.argmax(logits))
        return idx, 0.0, float(v.item()), float(torch.sigmoid(w[0]).item())
    dist = torch.distributions.Categorical(logits=logits)
    idx = int(dist.sample())
    if sample_counts is not None and mask.sum() > 1:
        sample_counts["multi"] += 1
        sample_counts["non_top"] += int(idx != int(logits.argmax()))
    return (idx, float(dist.log_prob(torch.tensor(idx, device=device))),
            float(v.item()), float(torch.sigmoid(w[0]).item()))


CUT_PENALTY = -8.0   # 与 run_env.R_CUT 一致


def collect(env, model, device, buf, difficulty, rnd, episodes, temp=1.0,
            max_decisions=300, battle="auto", solver=None, gamma=0.998,
            phi_coef=0.25, stage_layer=0, rand_prob=0.0):
    """跑整批整局。

    `phi_coef > 0` 时做**势能型塑形**：`r += β·(γΦ(s') − Φ(s))`，
    Φ = `run["phi_prog"]` = **(本层已走格数)**，单调递增 —— 前进为正、后退为负。
    ⚠️ 这里必须递增：R1019 之前 Φ 取的是 `-已走格数`（递减），配 β=1.0
    等于「每进一个新房间 −1」，一层走 30 格白扣 30 分，而通关一层才 +15，
    于是策略学成「走两步就原地绕圈」（三次训练全部塌回层数 1.0）。
    β 取 0.25：一层 30 格约 +7.5，低于「打通一层 +15」，不至于盖过输赢本身。
    注意**不是**用「到最近未探索格的距离」：本作地图里未探索格几乎总在隔壁，
    那个量恒为 -1，梯度为零（R1006 实测，白跑一轮）。
    「已走格数」才真正等价于「吃掉了多少巧克力」，也就是离 Boss 有多近。

    `rand_prob`（店长 12-08 口径）：每个局外决策点以该概率**纯随机**选一个合法
    选项，用来冲破 AI 自身偏好造成的探索塌缩（老走同一类房间/同一类牌，永远
    撞不到罕见局面）。随机步的约束：
      1. 照常 `env.step(a)` —— 局面必须真实往前走，否则到不了那些罕见状态；
      2. **完全不进 buf** —— 不写 g/o/m/a/logp/v，既不贡献 PPO 的策略梯度，
         也不进 win 头的标签；这一步「不记损失」。
      3. 但它的即时 reward（含势能塑形）**折现后累加到上一个 AI 决策步的 r 上**
         （`carry *= gamma`）。否则价值估计会断链：s 经随机步走到 s'，这段
         奖励若丢掉，上一个 AI 步的回报就被系统性低估，价值头会学歪。
        归到「上一个 AI 步」而不是「下一个」——因为是那次决策把局面带进
        这段随机的，因果上属于它。
    这样 AI 只对**自己 70% 的选择**负责，30% 的随机只负责拓宽见闻。
    """
    stats = {"runs": 0, "clear": 0, "near": 0, "layer": 0.0, "steps": 0,
             "pred": 0.0, "battles": 0, "won": 0, "cut": 0, "by_type": {},
             "rand": 0, "rand_runs": 0}
    battle_cap = 400
    while stats["runs"] < episodes and not buf.full():
        o = env.reset(difficulty=difficulty, seed=rnd.randint(1, 10 ** 9), battle=battle)
        idxs = []
        g_steps = 0
        bguard = 0
        stage_ok = False
        run0 = o.get("run") or {}
        phi_prev = float(run0.get("phi_prog", 0))
        layer_prev = int(run0.get("layer", 0))
        # 随机步奖励的结转：`carry` 是「上一个 AI 步」尚欠的折现系数。
        # 随机步的 reward 按 carry 累加到 `last_i`，随后 carry *= gamma；
        # 每遇到一个新的 AI 步就把 carry 重置为 1、last_i 指向它。
        carry = 1.0
        last_i = -1
        run_had_rand = False
        while not o["done"] and g_steps < max_decisions:
            if o["scene"] == "battle":
                if solver is None:
                    break
                b = o.get("battle")
                if not b:
                    break
                # ⚠️ 战斗步数必须单独计数：`g_steps` 只记局外决策，
                #    战斗里若出现「同一动作不推进」（待选/引擎拒收），这里会**死循环**。
                #    R1016 实测：ext 模式一局跑到 10 分钟没有一行日志，就是这个。
                bguard += 1
                if bguard > battle_cap:
                    o = dict(o)
                    o["result"] = o.get("result") or "战斗卡死"
                    break
                o = env.bstep(solver.act(b))
                continue
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            # —— 店长 12-08：30% 决策点纯随机探索，且不进 buffer（不记损失）——
            is_rand = rand_prob > 0.0 and rnd.random() < rand_prob
            if not is_rand:
                a, logp, val, pwin = pick_action(model, g, opts, mask, device,
                                                 greedy=False, temp=temp)
                if a >= n:
                    a = n - 1
                i = buf.n
                buf.g[i] = g
                buf.o[i] = opts
                buf.m[i] = mask
                buf.a[i] = a
                buf.lp[i] = logp
                buf.v[i] = val
                idxs.append(i)
                buf.n += 1
                last_i = i
                carry = 1.0
            else:
                # 均匀抽一个合法选项；这一行不写 buf，不产生任何梯度/标签。
                a = rnd.randrange(n)
                stats["rand"] += 1
                run_had_rand = True
            o = env.step(a)
            bguard = 0
            r = float(o.get("reward", 0.0))
            run1 = o.get("run") or {}
            layer_now = int(run1.get("layer", layer_prev))
            if phi_coef > 0:
                phi_now = float(run1.get("phi_prog", phi_prev))
                # 只有在**同一层**内才结算势能差：换层会清空 cleared_ids，
                # 势能会突然跳回 0，那一跳不是「后退」，不能扣分 ——
                # 层推进的学分由 R_LAYER_STEP 那笔 +10 负责。
                if layer_now == layer_prev:
                    r += phi_coef * (gamma * phi_now - phi_prev)
                phi_prev = phi_now
            layer_prev = layer_now
            if is_rand:
                # 随机步不记损失，但奖励折现后归到上一个 AI 步，价值链不断。
                if last_i >= 0:
                    buf.r[last_i] += carry * r
                    carry *= gamma
            else:
                buf.r[i] = r
            g_steps += 1
            # 分层课程（R1020）：`stage_layer>0` 时把「越过第 N 层」当这一段的成功终点。
            # 为什么需要它 —— 整局 3 层一起练时，价值头看到的是「到二层就必死」，
            # 即时胜率长期 0.00，优势估计基本是噪声，局外就在层数 1.0~1.4 之间横着。
            # 切成一段一段，一层先练到稳定通过，再把目标抬到二层。
            if stage_layer > 0 and layer_now > stage_layer:
                stage_ok = True
                break
            if buf.full():
                break
        if stage_ok and idxs:
            # 这一段算成功：不扣截断分，胜率头目标记 1.0
            buf.d[idxs[-1]] = 1.0
            for i in idxs:
                buf.out[i] = 1.0
            stats["stage_ok"] = stats.get("stage_ok", 0) + 1
        else:
            # 客户端决策预算用尽、环境还没判定结束 —— 与 env 的 `R_CUT` 同口径扣分。
            # 不扣的话「绕圈到超预算」是 0 分，比「打输了」的 −10 更划算，
            # 策略会学成「永远不推进」（R1017 实测 31% 的局被截断、层数钉在 1.06）。
            if (not o.get("done")) and idxs:
                buf.r[idxs[-1]] = float(buf.r[idxs[-1]]) + CUT_PENALTY
        res = str(o.get("result", ""))
        if stage_ok:
            res = "stage_ok"
        outcome = 1.0 if (res.startswith("通关") or stage_ok) else (0.5 if res.startswith("胜利？") else 0.0)
        if idxs:
            buf.d[idxs[-1]] = 1.0
            for i in idxs:
                buf.out[i] = outcome
        stats["runs"] += 1
        if run_had_rand:
            stats["rand_runs"] += 1
        stats["clear"] += 1 if res.startswith("通关") else 0
        stats["near"] += 1 if res.startswith("胜利？") else 0
        stats["cut"] += 1 if res.startswith("超步数") or res.startswith("连续") else 0
        stats["layer"] += float(o["run"]["layer"])
        stats["steps"] += g_steps
        stats["battles"] += int(o["run"]["n_battles"])
        stats["won"] += int(o["run"]["n_won"])
        stats["pred"] += pwin if idxs else 0.0
        # 按房间种类累计（见 run_env `_stats`）：通关还是 0 的时候，
        # 「精英/Boss 各吃掉多少血」才是能指导优化的刻度。
        for k, d in (o["run"].get("by_type") or {}).items():
            acc = stats["by_type"].setdefault(str(k), {"n": 0, "won": 0, "loss": 0, "max": 0})
            for f in ("n", "won", "loss", "max"):
                acc[f] += int(d.get(f, 0))
    return stats


def merge_bufs(dst, parts):
    """把多个线程的局部缓冲按行顺序拼进 dst；d 标记逐行保留（GAE 靠它分段）。"""
    k = 0
    for b in parts:
        n = b.n
        if n <= 0:
            continue
        dst.g[k:k + n] = b.g[:n]
        dst.o[k:k + n] = b.o[:n]
        dst.m[k:k + n] = b.m[:n]
        dst.a[k:k + n] = b.a[:n]
        dst.lp[k:k + n] = b.lp[:n]
        dst.v[k:k + n] = b.v[:n]
        dst.r[k:k + n] = b.r[:n]
        dst.d[k:k + n] = b.d[:n]
        dst.out[k:k + n] = b.out[:n]
        dst.span[k:k + n] = b.span[:n]
        k += n
    dst.n = k


def _merge_stats(a, b):
    for k, v in b.items():
        if k == "by_type":
            for t, d in (v or {}).items():
                acc = a["by_type"].setdefault(t, {"n": 0, "won": 0, "loss": 0, "max": 0})
                for f in ("n", "won", "loss", "max"):
                    acc[f] += int(d.get(f, 0))
        elif k in a:
            a[k] += v
        else:
            a[k] = v
    return a


def collect_parallel(envs, model, device, difficulty, rnd, episodes, **kw):
    """多环境并发跑整批整局（R1028）。

    为什么要它
    ----------
    战斗侧四环境并发后每轮 12k 步；局外一直是**单环境串行** —— 28 轮 × 16 局
    = 448 局经验，而战斗已经跑了 4.7 万局。局外 `stage_ok` 从第 1 轮（4）到第 28 轮（2）
    毫无趋势，很容易被读成「学不会」，实际是**采样量差三个数量级**：
    一次 PPO 更新只喂 16 条轨迹、每条 60~120 步，优势估计基本是噪声。

    GAE 不受拼接顺序影响（逐行 `d` 分段，天然按局切开），所以直接按行拼即可。
    """
    n_env = len(envs)
    if n_env == 1:
        buf = MacroBuf(max(1024, episodes * 80))
        st = collect(envs[0], model, device, buf, difficulty, rnd, episodes, **kw)
        return buf, st

    from concurrent.futures import ThreadPoolExecutor
    per = [episodes // n_env] * n_env
    for i in range(episodes % n_env):
        per[i] += 1
    per = [max(1, x) for x in per]
    parts = [MacroBuf(max(512, x * 80)) for x in per]
    res = [None] * n_env
    rnds = [random.Random(rnd.randint(1, 10 ** 9)) for _ in range(n_env)]

    def _work(i):
        res[i] = collect(envs[i], model, device, parts[i], difficulty, rnds[i],
                         per[i], **kw)

    with ThreadPoolExecutor(max_workers=n_env) as ex:
        list(ex.map(_work, range(n_env)))

    total = sum(p.n for p in parts)
    buf = MacroBuf(max(1024, total + 8))
    merge_bufs(buf, parts)
    st = res[0]
    for i in range(1, n_env):
        st = _merge_stats(st, res[i])
    return buf, st


def compute_gae(buf, gamma, lam):
    adv = np.zeros(buf.n, dtype=np.float32)
    ret = np.zeros(buf.n, dtype=np.float32)
    gae = 0.0
    next_v = 0.0
    for t in range(buf.n - 1, -1, -1):
        if buf.d[t] > 0.5:
            next_v = 0.0
            gae = 0.0
        span = int(buf.span[t])
        discount = gamma ** span
        delta = buf.r[t] + discount * next_v - buf.v[t]
        gae = delta + discount * lam ** span * gae
        adv[t] = gae
        ret[t] = gae + buf.v[t]
        next_v = buf.v[t]
    return adv, ret


def update(model, opt, buf, adv, ret, device, epochs, mb, clip, ent, win_coef=1.0,
           progress_targets=None, temperature=1.0, isolate_heads=False, policy_weights=None):
    n = buf.n
    if n == 0:
        return 0.0
    adv_t = torch.from_numpy(adv).to(device)
    if n > 1:
        adv_t = (adv_t - adv_t.mean()) / (adv_t.std() + 1e-6)
    ret_t = torch.from_numpy(ret).to(device)
    out_t = torch.from_numpy(buf.out[:n]).to(device).clamp(0.0, 1.0)
    g_t = torch.from_numpy(buf.g[:n]).to(device)
    o_t = torch.from_numpy(buf.o[:n]).to(device)
    m_t = torch.from_numpy(buf.m[:n]).to(device)
    a_t = torch.from_numpy(buf.a[:n]).to(device)
    lp_t = torch.from_numpy(buf.lp[:n]).to(device)
    progress_t = (torch.from_numpy(progress_targets).to(device)
                  if progress_targets is not None else None)
    if isolate_heads:
        actor = [p for module in (model.g, model.o, model.score) for p in module.parameters()]
        critics = [p for module in (model.v, model.w, model.progress) if module is not None
                   for p in module.parameters()]
    losses = []
    for _ in range(epochs):
        perm = torch.randperm(n, device=device)
        for k in range(0, n, mb):
            idx = perm[k:k + mb]
            logits, value, wlogit = model(g_t[idx], o_t[idx], m_t[idx], isolate_heads=isolate_heads)
            dist = torch.distributions.Categorical(logits=logits / temperature)
            logp = dist.log_prob(a_t[idx])
            ratio = (logp - lp_t[idx]).exp()
            surr = torch.min(ratio * adv_t[idx], ratio.clamp(1 - clip, 1 + clip) * adv_t[idx])
            if policy_weights is None:
                pl = -surr.mean()
            else:
                w = policy_weights[idx]
                pl = -(surr * w).sum() / w.sum().clamp_min(1e-6)
            vl = 0.5 * (value - ret_t[idx]).pow(2).mean()
            # 胜率头：多标签 BCE，目标 1=通关 / 0.5=「胜利？」/ 0=失败
            wl = -(out_t[idx] * torch.log(torch.sigmoid(wlogit) + 1e-6)
                   + (1 - out_t[idx]) * torch.log(1 - torch.sigmoid(wlogit) + 1e-6)).mean()
            e = dist.entropy().mean()
            loss = pl + vl + win_coef * wl - ent * e
            if progress_t is not None:
                features = model.g(g_t[idx])
                progress = model.progress(features.detach() if isolate_heads else features)
                loss += 0.25 * nn.functional.binary_cross_entropy_with_logits(progress, progress_t[idx])
            opt.zero_grad()
            loss.backward()
            if isolate_heads:
                nn.utils.clip_grad_norm_(actor, 0.5)
                nn.utils.clip_grad_norm_(critics, 0.5)
            else:
                nn.utils.clip_grad_norm_(model.parameters(), 0.5)
            opt.step()
            losses.append(float((pl + vl + win_coef * wl).item()))
    return float(np.mean(losses)) if losses else 0.0


@torch.no_grad()
def evaluate(env, model, device, difficulty, games, seed0=77000, battle="auto",
             solver=None, max_decisions=150, greedy=True):
    """跑整局评估。`greedy=False` = 按概率采样。

    ⚠️ 两个都要看：未训练时 logits≈0，argmax 等于「永远选第一个选项」——
       而第一个选项通常是地图上的第一个邻居，于是会一路走成绕圈。
       只看贪心会把「初始化偏置」当成「策略变差」。
    """
    rnd = random.Random(seed0)
    rows = []
    for _ in range(games):
        o = env.reset(difficulty=difficulty, seed=rnd.randint(1, 10 ** 9), battle=battle)
        p0 = None
        st = 0
        bguard = 0
        battle_cap = 400
        while not o["done"] and st < max_decisions:
            if o["scene"] == "battle":
                if solver is None:
                    break
                b = o.get("battle")
                if not b:
                    break
                # 与 collect() 同款守护。原来这里只声明了 bguard/battle_cap 却
                # **从未自增也从未判断** —— 一旦某场战斗不推进（同一动作反复合法），
                # 评估就永久卡死。实测 ext 模式 10 局跑 20 分钟仍不出结果（R1025）。
                bguard += 1
                if bguard > battle_cap:
                    break
                o = env.bstep(solver.act(b))
                continue
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            G = torch.from_numpy(g).to(device).unsqueeze(0)
            O = torch.from_numpy(opts).to(device).unsqueeze(0)
            M = torch.from_numpy(mask).to(device).unsqueeze(0)
            logits, _, w = model(G, O, M)
            if p0 is None:
                p0 = float(torch.sigmoid(w[0]).item())   # 开局那一步的即时胜率
            if greedy:
                a = int(torch.argmax(logits[0]))
            else:
                a = int(torch.distributions.Categorical(logits=logits[0]).sample())
            if a >= n:
                a = n - 1
            o = env.step(a)
            st += 1
            bguard = 0
        res = str(o.get("result", ""))
        rows.append({"result": res, "layer": o["run"]["layer"], "p0": p0 or 0.0,
                     "n_battles": o["run"]["n_battles"], "n_won": o["run"]["n_won"],
                     "steps": st})
    clear = sum(1 for r in rows if r["result"].startswith("通关"))
    near = sum(1 for r in rows if r["result"].startswith("胜利？"))
    return rows, clear, near


def _type_loss(stats, key):
    """某类房间的累计净掉血 / 累计上限（None = 这一批没打到这类房）。"""
    d = (stats.get("by_type") or {}).get(key)
    if not d or int(d.get("max", 0)) <= 0:
        return None
    return 100.0 * int(d["loss"]) / int(d["max"])


def _fmt_pct(v):
    return "—" if v is None else "%.1f%%" % v


def expand_warm_start(model, sd):
    """扩容热启动：hidden 变大时旧权重原样保留，新单元「输出隔离」逐步长出。

    为什么需要：joint_ppo 的局外网络原来 hidden=128（10.9 万参数），战斗侧
    hidden=384（123 万参数）。店长要求扩容局外以延缓曲线拉平。直接 load_state_dict
    会因形状不同整份拒绝；本函数逐层对齐。

    关键设计——**扩容第一步必须与旧网络逐点等价**：
    实测若给新单元随机权重，g.0 新维激活 ~1.5，经 g.2 随机新行放大到 ~4.3，
    再滚到 score 头变成 logits 差 263 —— 一上来就把练好的策略打乱。所以：
      * 旧块（左上角）原样抄；
      * **新单元的输出侧置零**：第一层的「新行」、后续层的「新列」都置 0，
        使新隐藏单元对下游暂时无贡献，forward 与旧网络数值完全一致；
      * 新单元的输入侧（第一层新行的权重本身）保留正交初始化，
        训练时梯度会先把输出侧权重从 0 慢慢养起来 —— 新容量是「可生长」的。

    层映射（old H → new H'，hidden 只出现在这些位置）：
      g.0.weight [H,in]→[H',in]:  新行置 0（新单元输出侧）
      g.2.weight [H,H]→[H',H']:   新行置 0；旧列保留（旧单元 → 新单元，可生长）
                                  新列置 0（新单元 → 任何单元，输出侧）
      score.0.weight [H,H*2]→[H',H'*2]: 结构同 g.2，新行/新列置 0
      v/w.weight [1,H]→[1,H']:    新列置 0（新单元 → 头，输出侧）
      bias 变大: 旧值抄前段，新增置 0
    """
    cur = model.state_dict()
    merged, grown, dropped = {}, [], []
    for k, v in sd.items():
        if k not in cur:
            dropped.append(k)
            continue
        cv = cur[k]
        if tuple(v.shape) == tuple(cv.shape):
            merged[k] = v
        elif v.dim() == 2 and cv.dim() == 2 and v.shape[0] <= cv.shape[0] and v.shape[1] <= cv.shape[1]:
            t = cv.clone()
            with torch.no_grad():
                t.zero_()                       # 新行/新列一律 0 → 输出隔离
            if k == "score.0.weight":
                # score.0 的输入是 [z_g(H), z_o(H)] 拼接。旧 H=128、新 H'=256：
                # 旧 z_g 列 [0:128] → 新 [0:128]；旧 z_o 列 [128:256] → 新 [256:384]。
                # 若整块抄到左上角，o 塔特征会对错列（score 输出差 50+），必须按段对齐。
                old_h = v.shape[1] // 2
                t[:v.shape[0], :old_h] = v[:, :old_h]                 # z_g 段
                t[:v.shape[0], cv.shape[1] // 2:cv.shape[1] // 2 + old_h] = v[:, old_h:]  # z_o 段
            else:
                t[:v.shape[0], :v.shape[1]] = v     # 旧块原样抄
            merged[k] = t
            grown.append("%s %s→%s" % (k, list(v.shape), list(cv.shape)))
        elif v.dim() == 1 and cv.dim() == 1 and v.shape[0] <= cv.shape[0]:
            t = cv.clone()
            with torch.no_grad():
                t.zero_()
            t[:v.shape[0]] = v
            merged[k] = t
            grown.append("%s %s→%s" % (k, list(v.shape), list(cv.shape)))
        else:
            dropped.append("%s %s→%s" % (k, list(v.shape), list(cv.shape)))
    model.load_state_dict(merged, strict=False)
    if grown:
        print("扩容热启动（新单元输出隔离）：", " / ".join(grown))
    if dropped:
        print("扩容热启动跳过（无法映射）：", " / ".join(dropped))
    return grown, dropped


def warm_start(model, sd):
    """热启动：同形状直接抄，选项输入维变化时按列补齐（旧列原样，新列置 0）。

    为什么需要它：R1024 给选项加了「朝未探索区的距离」这一维（OPT_DIM 55 → 56），
    于是 `o.0.weight` 从 [H,55] 变 [H,56]，严格的 `load_state_dict` 会整份拒绝。
    但**只有这一个参数**受影响，全局编码器、选项编码器后层、价值头全都可以照搬；
    直接从头练等于把 11 轮（以及之前 macro_auto 300 轮）的成果全扔掉。
    """
    cur = model.state_dict()
    merged, dropped, padded = {}, [], []
    for k, v in sd.items():
        if k not in cur:
            dropped.append(k)
            continue
        if tuple(v.shape) == tuple(cur[k].shape):
            merged[k] = v
        elif (v.dim() == 2 and cur[k].dim() == 2
              and v.shape[0] == cur[k].shape[0] and v.shape[1] < cur[k].shape[1]):
            t = cur[k].clone()
            # 新维度的列**置 0**：新特征一开始不该带着随机权重去扰动已学好的打分
            t[:, :] = 0.0
            t[:, : v.shape[1]] = v
            merged[k] = t
            padded.append("%s %s→%s" % (k, list(v.shape), list(cur[k].shape)))
        else:
            dropped.append("%s %s" % (k, list(v.shape)))
    model.load_state_dict(merged, strict=False)
    if padded:
        print("热启动补齐：", " / ".join(padded))
    if dropped:
        print("热启动跳过：", " / ".join(dropped))


def reset_card_weights(model):
    """把选项塔第一层里「卡牌数值 / 稀有度」这些列的权重清零。

    为什么清零而不是重练整张网：s12 的**地图与商店习惯是有价值的**（层均 1.40，
    脚本基线只有 1.05），错的只有卡牌打分那一小块。而这块错得很彻底 ——
    技能（占提供量 37~42%）命中率 0.0~0.5%，可对照实验证明技能换同费盟友
    会让胜率从 55% 掉到 20%。清零后卡牌判断改由 R1035 的效果数值重建。
    """
    with torch.no_grad():
        w = model.o[0].weight
        cols = list(range(IDX_CARD_STATS, IDX_CARD_STATS + CARD_STATS_N))
        cols.append(IDX_OPT_RARITY)
        w[:, cols] = 0.0
    print("已清零卡牌权重列：%s（共 %d 列）" % (cols, len(cols)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--iters", type=int, default=60)
    ap.add_argument("--episodes", type=int, default=8, help="每轮跑几整局")
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--epochs", type=int, default=4)
    ap.add_argument("--mb", type=int, default=64)
    ap.add_argument("--lr", type=float, default=3e-4)
    ap.add_argument("--gamma", type=float, default=0.998)
    ap.add_argument("--lam", type=float, default=0.95)
    ap.add_argument("--stage-layer", type=int, default=0,
                    help="分层课程：>0 时「越过第 N 层」即算这一段成功并结束（0=整局）")
    ap.add_argument("--phi-coef", type=float, default=0.25,
                    help="势能塑形系数（0 = 关掉，做消融用）")
    ap.add_argument("--clip", type=float, default=0.2)
    ap.add_argument("--ent", type=float, default=0.02)
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--rand-prob", type=float, default=0.0,
                    help="每个局外决策点纯随机探索的概率（0~1）；随机步照常推进、"
                         "但不进 buffer / 不记损失，其奖励折现归到上一个 AI 步。"
                         "店长 12-08 要求：先用 0.3 冲破 AI 偏好造成的探索塌缩")
    ap.add_argument("--battle", default="auto", choices=["auto", "ext"])
    ap.add_argument("--solver", default="policy:runs/ppo_a/best.pt")
    ap.add_argument("--port", type=int, default=8792, help="局外环境端口（主）")
    ap.add_argument("--ports", default="",
                    help="额外整局环境端口（逗号分隔），如 8793,8798 —— 多环境并发采样")
    ap.add_argument("--nthreads", type=int, default=1,
                    help="torch 前向线程数；小网络多线程反而慢（实测 1.4x）")
    ap.add_argument("--eval-games", type=int, default=8)
    ap.add_argument("--max-decisions", type=int, default=150,
                    help="一局最多多少步局外决策（超过即截断）")
    ap.add_argument("--device", default="auto")
    ap.add_argument("--seed", type=int, default=3)
    ap.add_argument("--out", default="runs/macro_a")
    ap.add_argument("--ckpt", default="")
    ap.add_argument("--resume", action="store_true",
                    help="接着 <out>/last.pt 的轮数继续（日志追加、不重写）——"
                         "按端口重启环境后原位续跑，避免丢掉本段已跑掉的轮次")
    ap.add_argument("--reset-card-w", action="store_true",
                    help="热启动后把「卡牌数值 + 稀有度」那 11 列清零（见 macro_encode 同名注释）")
    ap.add_argument("--eval-only", action="store_true")
    args = ap.parse_args()
    # 小网络 + 小矩阵：多线程只增加调度开销。实测 21.2s/轮 → 13.2s/轮。
    # 放在最前面，保证 evaluate / collect 的所有前向都用这个设置。
    try:
        torch.set_num_threads(max(1, int(args.nthreads)))
    except Exception:
        pass

    device = torch.device("cuda" if (args.device == "auto" and torch.cuda.is_available())
                          else ("cpu" if args.device == "auto" else args.device))
    torch.manual_seed(args.seed)
    np.random.seed(args.seed)
    rnd = random.Random(args.seed)

    model = MacroPolicy()
    resume_from = ""
    start_it = 1
    if args.resume:
        cand = os.path.join(args.out, "last.pt")
        if os.path.exists(cand):
            state = torch.load(cand, map_location="cpu", weights_only=False)
            model.load_state_dict(state["model"])
            start_it = int(state.get("iter", 0)) + 1
            resume_from = "%s（第 %d 轮已存）" % (cand, start_it - 1)
            print("↩ 续跑：%s → 从第 %d 轮继续（目标 %d 轮）"
                  % (resume_from, start_it, args.iters))
        else:
            print("⚠️ --resume 但 %s 不存在，改用 --ckpt / 从头开始" % cand)
    if args.ckpt and not resume_from:
        state = torch.load(os.path.expanduser(args.ckpt), map_location="cpu",
                           weights_only=False)
        warm_start(model, state["model"])
        if args.reset_card_w:
            reset_card_weights(model)
    # 2026-12-07 加的护栏：`--resume` 的起点是由 last.pt 的 iter 决定的，
    # 如果那已经是第 300 轮，`range(301, 301)` 是空的 —— 进程会**一声不响地空跑完**
    # 再打印「完成」，看上去像「跑了 0 秒就结束」，很容易被当成环境坏了。
    if start_it > args.iters:
        print("⚠️ 该目录已到第 %d 轮（目标 --iters %d），没有可跑的轮次。\n"
              "   要接着练请换一个 --out（新一段），或把 --iters 调大。"
              % (start_it - 1, args.iters))
        return 1
    model.to(device)
    print("设备 %s │ 参数 %.2f 万 │ 状态 %d 维 / 选项 %d 维 / 最多 %d 个候选"
          % (device, sum(p.numel() for p in model.parameters()) / 1e4,
             GLOBAL_DIM, OPT_DIM, MAX_OPTS))

    solver = None
    if args.battle == "ext":
        from solver import load_solver
        solver = load_solver(args.solver)
        solver.reset()

    wait_port(args.port, timeout=60.0)
    env = RunEnvClient(port=args.port)

    envs = [env]
    for p in [x for x in str(args.ports or "").replace(" ", "").split(",") if x]:
        wait_port(int(p), timeout=60.0)
        envs.append(RunEnvClient(port=int(p)))
    if len(envs) > 1:
        print("局外并发采样：%d 个环境（主 %d + %s）"
              % (len(envs), args.port,
                 ",".join(str(e.port) for e in envs[1:])))

    if args.eval_only:
        for gname, gd in (("贪心", True), ("采样", False)):
            rows, clear, near = evaluate(env, model, device, args.diff, args.eval_games,
                                         battle=args.battle, solver=solver,
                                         max_decisions=args.max_decisions, greedy=gd)
            print("【%s】" % gname)
            _report(rows, clear, near)
        env.close()
        return

    os.makedirs(args.out, exist_ok=True)
    csv_path = os.path.join(args.out, "log.csv")
    log_exists = os.path.exists(csv_path) and start_it > 1
    with open(csv_path, "a" if log_exists else "w", newline="", encoding="utf-8") as f:
        if not log_exists:
            csv.writer(f).writerow(["iter", "runs", "clear", "near", "stage_ok", "avg_layer",
                                    "battle_won", "battle_n", "hp_loss_battle",
                                    "hp_loss_elite", "hp_loss_boss", "pred_p", "cut",
                                    "loss", "rand_steps", "sec"])
    opt = torch.optim.Adam(model.parameters(), lr=args.lr, eps=1e-5)
    cap = max(1024, args.episodes * 80)
    print("随机探索概率 rand_prob=%.2f（随机步不进 buffer / 不记损失）"
          % args.rand_prob)
    print("\n%-4s %5s %4s %5s %5s %7s %6s %6s %6s %6s %7s %6s %6s" % (
        "轮", "局", "通关", "胜利?", "均层", "战斗", "普损", "精损", "Boss损",
        "预测胜率", "loss", "随机步", "秒"))
    best = -1e9
    for it in range(start_it, args.iters + 1):
        t0 = time.perf_counter()
        buf, st = collect_parallel(envs, model, device, args.diff, rnd, args.episodes,
                                   temp=args.temp, battle=args.battle, solver=solver,
                                   gamma=args.gamma, phi_coef=args.phi_coef,
                                   stage_layer=args.stage_layer,
                                   max_decisions=args.max_decisions,
                                   rand_prob=args.rand_prob)
        adv, ret = compute_gae(buf, args.gamma, args.lam)
        loss = update(model, opt, buf, adv, ret, device, args.epochs, args.mb,
                      args.clip, args.ent)
        dw = time.perf_counter() - t0
        n = max(1, st["runs"])
        bw = st["won"] / max(1, st["battles"])
        pl = [_type_loss(st, k) for k in ("battle", "elite", "boss")]
        print("%-4d %5d %4d %5d %5.2f %7s %6s %6s %6s %6.0f%% %7.3f %6d %6.1f" % (
            it, st["runs"], st["clear"], st["near"], st["layer"] / n,
            "%d/%d" % (st["won"], st["battles"]),
            _fmt_pct(pl[0]), _fmt_pct(pl[1]), _fmt_pct(pl[2]),
            100.0 * st["pred"] / n, loss, st["rand"], dw))
        with open(csv_path, "a", newline="", encoding="utf-8") as f:
            csv.writer(f).writerow([it, st["runs"], st["clear"], st["near"],
                                    st.get("stage_ok", 0),
                                    round(st["layer"] / n, 2), st["won"],
                                    st["battles"],
                                    None if pl[0] is None else round(pl[0], 1),
                                    None if pl[1] is None else round(pl[1], 1),
                                    None if pl[2] is None else round(pl[2], 1),
                                    round(st["pred"] / n, 3), st["cut"],
                                    round(loss, 4), st["rand"], round(dw, 1)])
        score = (st["clear"] * 10.0 + st.get("stage_ok", 0) * 1.0
                 + st["near"] * 2.0 + st["layer"] / n)
        if score > best:
            best = score
            torch.save({"model": model.state_dict(), "iter": it, "diff": args.diff},
                       os.path.join(args.out, "best.pt"))
        torch.save({"model": model.state_dict(), "iter": it},
                   os.path.join(args.out, "last.pt"))
    print("\n完成。日志 %s" % csv_path)
    for gname, gd in (("贪心", True), ("采样", False)):
        rows, clear, near = evaluate(env, model, device, args.diff, args.eval_games,
                                     battle=args.battle, solver=solver,
                                     max_decisions=args.max_decisions, greedy=gd)
        print("【%s】" % gname)
        _report(rows, clear, near)
    for e in envs:
        try:
            e.close()
        except Exception:
            pass


def _report(rows, clear, near):
    n = max(1, len(rows))
    print("\n评估 %d 局：通关 %d（%.0f%%）｜胜利？ %d｜均层 %.2f｜均决策 %.1f"
          % (len(rows), clear, 100.0 * clear / n, near,
             sum(r["layer"] for r in rows) / n,
             sum(r["steps"] for r in rows) / n))
    # 即时胜率的校准：把开局预测值分档，看「说七成」的实际是不是七成
    buckets = {}
    for r in rows:
        b = min(4, int(r["p0"] * 5))
        buckets.setdefault(b, []).append(1 if r["result"].startswith("通关") else 0)
    print("即时胜率校准（开局 P → 实际通关）：")
    for b in sorted(buckets):
        v = buckets[b]
        print("   %.1f~%.1f：预测均 %.0f%%  实际 %.0f%%  （%d 局）"
              % (b / 5.0, (b + 1) / 5.0,
                 100.0 * sum(r["p0"] for r in rows if min(4, int(r["p0"] * 5)) == b) / len(v),
                 100.0 * sum(v) / len(v), len(v)))


if __name__ == "__main__":
    main()
