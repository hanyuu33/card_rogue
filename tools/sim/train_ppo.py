# -*- coding: utf-8 -*-
"""PPO 训练闭环（R1004）—— 第一个能真正学起来的版本。

结构：
    env_server(Godot headless) ──TCP──> EnvClient ──> encode ──> 网络 ──> 动作
                                                                    │
                                        PPO 更新 <── rollout 缓冲 <──┘

为什么是 PPO，不是 AlphaZero(Gumbel MCTS)：
  * 我们已经有**精确前向模型**（同一份引擎），但 MCTS 每个节点都要复制并重放状态，
    GameEngine 没有 cheap 深拷贝 → 单步成本会高一个量级；先跑通 PPO 拿到学习曲线，
    MCTS 留到「策略已经会玩」之后再叠（Amber Eye 也是先有策略网络再加 search）。
  * 动作空间拍平成 1119 维 + 合法掩码，masked softmax 简单到不会自己造偏差。

基线（`baseline_eval.py`，随机策略 20 局/类，hp=70）：
    普通·易  胜 60%  掉 58.5%  均分 −5.85
    普通·难  胜 25%  掉 87.4%  均分 −10.49
    精英     胜  0%  掉 100%   均分 −13.00
    Boss    胜  5%  掉 99.8%  均分 −12.73
  ⇒ 学习目标不是「赢」（普通战随机也能赢），是「赢下来少掉血」。

用法：
    python train_ppo.py --iters 50 --steps 4096 [--device cuda]
"""

import argparse
import csv
import os
import random
import time

import numpy as np
import torch
import torch.nn as nn
from torch.distributions import Categorical

from encode import ACTION_DIM, STATE_DIM, ActionMap, encode_state
from env_client import EnvClient

HP_DEFAULT = 70
NEG = -1e9


# ---------------------------------------------------------------- 网络

class Policy(nn.Module):
    """308 → 256 → 256 → {policy 1119, value 1}。约 0.37M 参数。"""

    def __init__(self, hidden=256):
        super().__init__()
        self.body = nn.Sequential(
            nn.Linear(STATE_DIM, hidden), nn.ReLU(),
            nn.Linear(hidden, hidden), nn.ReLU(),
        )
        self.pi = nn.Linear(hidden, ACTION_DIM)
        self.v = nn.Linear(hidden, 1)
        # 小初始化：策略头一开始接近均匀，别让网络带着随机偏好起步
        nn.init.orthogonal_(self.pi.weight, 0.01)
        nn.init.zeros_(self.pi.bias)
        nn.init.orthogonal_(self.v.weight, 1.0)
        nn.init.zeros_(self.v.bias)

    def forward(self, x):
        z = self.body(x)
        return self.pi(z), self.v(z).squeeze(-1)


# ---------------------------------------------------------------- rollout

def masked_dist(logits, mask):
    return Categorical(logits=logits.masked_fill(~mask, NEG))


class Rollout:
    """定长步数缓冲。mask 只在批内驻留（1119 维 × 4096 步 ≈ 4.6 MB）。"""

    def __init__(self, capacity):
        self.s = np.zeros((capacity, STATE_DIM), dtype=np.float32)
        self.m = np.zeros((capacity, ACTION_DIM), dtype=np.bool_)
        self.a = np.zeros(capacity, dtype=np.int64)
        self.lp = np.zeros(capacity, dtype=np.float32)
        self.v = np.zeros(capacity, dtype=np.float32)
        self.r = np.zeros(capacity, dtype=np.float32)
        self.d = np.zeros(capacity, dtype=np.float32)   # 1.0 = 这一条是局末
        self.n = 0

    def add(self, s, m, a, lp, v, r, done):
        i = self.n
        self.s[i] = s
        self.m[i] = m
        self.a[i] = a
        self.lp[i] = lp
        self.v[i] = v
        self.r[i] = r
        self.d[i] = 1.0 if done else 0.0
        self.n += 1

    def full(self):
        return self.n >= len(self.r)


@torch.no_grad()
def act(model, s, mask, device, greedy=False):
    x = torch.from_numpy(s).to(device).unsqueeze(0)
    logits, value = model(x)
    logits = logits[0]
    m = torch.from_numpy(mask).to(device)
    if greedy:
        idx = int(torch.argmax(logits.masked_fill(~m, NEG)))
        return idx, 0.0, float(value.item())
    dist = masked_dist(logits, m)
    idx = int(dist.sample())
    return idx, float(dist.log_prob(torch.tensor(idx, device=device))), float(value.item())


def collect(env, model, device, buf, levels, rnd, hp_lo=HP_DEFAULT, hp_hi=HP_DEFAULT,
            max_steps=400, pool=None, level_tier=None):
    """填满缓冲。返回本批的局统计（胜/掉血/步数）。

    `hp_lo..hp_hi`：每局血量在区间内随机。为什么要随机而不是钉死 70 ——
    整局训练里进场血量是浮动的（一层 90~95，二层换层回满可能 120+），
    只在一个血量上练出来的策略，换血量后价值估计会整体偏掉。

    `pool`：`deck_pool.DeckPool`。给了就用「整局里真实长出来的卡组 + 那一刻的进场血量」
    覆盖随机关卡血量 —— 初始卡组练到顶只有 40% 加权胜率（R1006 实测），
    墙在卡组不在训练，这一点只有把真实卡组喂进来才动得了。
    """
    stats = {"games": 0, "wins": 0, "hp_loss": 0.0, "steps": 0}
    while not buf.full():
        level = rnd.choice(levels)
        kw = _deck_for(pool, level_tier, level, rnd)
        if "hp" not in kw:
            kw["hp"] = rnd.randint(hp_lo, hp_hi)
        obs = env.reset(level=level, seed=rnd.randint(1, 10 ** 9), **kw)
        hp0 = obs["hp"]
        guard = 0
        while not obs["done"] and guard < max_steps and not buf.full():
            guard += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, logp, val = act(model, s, am.mask, device)
            action = am.action_of(idx)
            if action is None:      # 掩码与反查表不一致时宁可结束这一局，也别发非法动作
                break
            nobs = env.step(action)
            buf.add(s, am.mask, idx, logp, val, nobs["reward"], nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        stats["hp_loss"] += (hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0
        stats["steps"] += guard
    return stats


def _deck_for(pool, level_tier, level, rnd):
    """→ `env.reset` 的额外参数（空 dict = 初始卡组 + 区间随机血量）。

    快照里有什么就补什么：卡组、进场血量、**血量上限**（53/115 这种）、**遗物**。
    少了上限与遗物，单场环境比真游戏系统性更难（R1010 实测 75% vs 96%）。
    """
    if pool is None:
        return {}
    tier = (level_tier or {}).get(level, "")
    e = pool.sample(tier, rnd)
    if not e or not (e.get("deck") or e.get("deck_cards")):
        return {}
    if e.get("deck_cards"):
        out = {"deck_cards": e["deck_cards"]}      # 优先：卡实例（含附魔/成长）
    else:
        out = {"deck_ids": [int(x) for x in e["deck"]]}
    if int(e.get("hp") or 0) > 0:
        out["hp"] = int(e["hp"])
    if int(e.get("max_hp") or 0) > 0:
        out["max_hp"] = int(e["max_hp"])
    if e.get("relics"):
        out["relics"] = [int(x) for x in e["relics"]]
    if e.get("difficulty") is not None:
        out["difficulty"] = int(e["difficulty"])
    return out


def compute_gae(buf, gamma, lam, last_v=0.0):
    """按局切分算 GAE。d=1 表示该步是这一局的最后一步。

    ⚠️ 缓冲填满时最后一局可能被**截断**（done=False 但不再继续），
       这种情况下 `last_v` 会是 0 —— 相当于把残局的价值当成「一无所有」，
       会低估它的回报。4096 步里最多截断 1 局、且被后续更多完整局稀释，
       影响远小于为此引入 bootstrap 预测的复杂度；真要精确处理就把残局丢掉。
    """
    adv = np.zeros(buf.n, dtype=np.float32)
    ret = np.zeros(buf.n, dtype=np.float32)
    gae = 0.0
    next_v = last_v
    for t in range(buf.n - 1, -1, -1):
        if buf.d[t] > 0.5:
            next_v = 0.0
            gae = 0.0
        delta = buf.r[t] + gamma * next_v - buf.v[t]
        gae = delta + gamma * lam * gae
        adv[t] = gae
        ret[t] = gae + buf.v[t]
        next_v = buf.v[t]
    return adv, ret


def update(model, opt, buf, adv, ret, device, epochs, mb_size, clip, ent_coef):
    n = buf.n
    adv_t = torch.from_numpy(adv).to(device)
    adv_t = (adv_t - adv_t.mean()) / (adv_t.std() + 1e-6)
    ret_t = torch.from_numpy(ret).to(device)
    s_t = torch.from_numpy(buf.s[:n]).to(device)
    m_t = torch.from_numpy(buf.m[:n]).to(device)
    a_t = torch.from_numpy(buf.a[:n]).to(device)
    lp_t = torch.from_numpy(buf.lp[:n]).to(device)
    losses = []
    for _ in range(epochs):
        perm = torch.randperm(n, device=device)
        for k in range(0, n, mb_size):
            idx = perm[k:k + mb_size]
            logits, value = model(s_t[idx])
            dist = masked_dist(logits, m_t[idx])
            logp = dist.log_prob(a_t[idx])
            ratio = (logp - lp_t[idx]).exp()
            surr = torch.min(ratio * adv_t[idx],
                             ratio.clamp(1 - clip, 1 + clip) * adv_t[idx])
            pl = -surr.mean()
            vl = 0.5 * (value - ret_t[idx]).pow(2).mean()
            ent = dist.entropy().mean()
            loss = pl + vl - ent_coef * ent
            opt.zero_grad()
            loss.backward()
            nn.utils.clip_grad_norm_(model.parameters(), 0.5)
            opt.step()
            losses.append(float((pl + vl).item()))
    return float(np.mean(losses)) if losses else 0.0


@torch.no_grad()
def evaluate(env, model, device, levels, n_games, seed0=91000, hp=HP_DEFAULT, greedy=True,
             pool=None, level_tier=None):
    """评估一局集的胜率/掉血。返回 (胜率, 平均掉血%, 平均步数)。

    ⚠️ greedy 与 sample **都要看**：初始化时 policy logits≈0，argmax 会退化成
       「取下标最小的合法动作」，而 `_legal()` 的顺序是 play→spell→attack→move→end，
       于是 greedy 天然等于「优先出牌」这个相当不坏的启发式 —— 未训练的网络
       在 greedy 下也能打出 100% 胜率。只看它会把「初始化偏置」当成「学出来了」。
    """
    rnd = random.Random(seed0)
    wins, loss_pct, steps = 0, 0.0, 0
    for _ in range(n_games):
        # 铺开到**整个** levels 列表，而不是 `levels[_ % len]` ——
        # 后者在 n_games < len(levels) 时只会取前 n 个关卡：
        # 混合五类训练时前 12 个关卡全是普通档，评估值因此系统性偏低
        # （R1011 实测训练 0.43 / 评估 0.75，差的不是策略是评估集的采样）。
        level = levels[(_ * len(levels)) // max(1, n_games)]
        kw = _deck_for(pool, level_tier, level, rnd)
        if "hp" not in kw:
            kw["hp"] = hp
        obs = env.reset(level=level, seed=rnd.randint(1, 10 ** 9), **kw)
        hp0 = obs["hp"]
        g = 0
        while not obs["done"] and g < 400:
            g += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, _, _ = act(model, s, am.mask, device, greedy=greedy)
            a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        wins += 1 if obs.get("result") == "胜利" else 0
        loss_pct += (hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0
        steps += g
    n = max(1, n_games)
    return wins / n, loss_pct / n, steps / n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--iters", type=int, default=40, help="迭代轮数")
    ap.add_argument("--steps", type=int, default=4096, help="每轮采样步数")
    ap.add_argument("--epochs", type=int, default=4, help="每轮 PPO 训练 epoch")
    ap.add_argument("--mb", type=int, default=256)
    ap.add_argument("--lr", type=float, default=3e-4)
    ap.add_argument("--gamma", type=float, default=0.995)
    ap.add_argument("--lam", type=float, default=0.95)
    ap.add_argument("--clip", type=float, default=0.2)
    ap.add_argument("--ent", type=float, default=0.01)
    ap.add_argument("--tiers", default="普通·易,普通·难", help="固定训练类别（--curriculum 0 时用）")
    ap.add_argument("--stages", default="普通·易,普通·难,精英·易,精英·难,Boss",
                    help="课程阶段（按顺序升阶，逗号分隔）")
    ap.add_argument("--curriculum", type=int, default=1, help="1 = 按 --stages 自动升阶")
    ap.add_argument("--promote", type=float, default=0.85, help="升阶阈值：评估胜率 ≥ 此值")
    ap.add_argument("--promote-loss", type=float, default=35.0,
                    help="升阶附加条件：评估平均掉血 ≤ 此百分比")
    ap.add_argument("--min-stage-iters", type=int, default=6, help="每个阶段至少练多少轮")
    ap.add_argument("--hp-min", type=int, default=70, help="训练局血量下限")
    ap.add_argument("--hp-max", type=int, default=110, help="训练局血量上限")
    ap.add_argument("--eval-games", type=int, default=12)
    ap.add_argument("--device", default="auto")
    ap.add_argument("--port", type=int, default=8791, help="单场环境端口（可多开并行）")
    ap.add_argument("--decks", default="",
                    help="卡组池 JSON（collect_decks.py 产出）；给了就用整局真实卡组训练")
    ap.add_argument("--resume", action="store_true",
                    help="接着 <out>/last.pt 的轮数与优化器状态继续（日志追加）")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", default="runs/ppo1")
    args = ap.parse_args()

    if args.device == "auto":
        device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    else:
        device = torch.device(args.device)
    torch.manual_seed(args.seed)
    np.random.seed(args.seed)
    rnd = random.Random(args.seed)

    env = EnvClient(port=args.port)
    all_levels = env.levels()
    if args.curriculum:
        stages = [t.strip() for t in args.stages.split(",") if t.strip()]
    else:
        stages = [t.strip() for t in args.tiers.split(",") if t.strip()]
    # 每个阶段 → 该类别下的关卡名列表；缺类别（关卡表里没有）就跳过，别直接崩。
    by_tier = {}
    for l in all_levels:
        by_tier.setdefault(l["tier_name"], []).append(l["name"])
    known = sorted(by_tier)
    stages = [s for s in stages if s in by_tier] or [known[0]]
    missing = [s for s in (args.stages.split(",") if args.curriculum else []) if s.strip()
               and s.strip() not in by_tier]
    if missing:
        print("⚠️ 关卡表里没有这些类别，已跳过：%s（有：%s）"
              % ("、".join(x.strip() for x in missing), "、".join(known)))
    stage = 0
    # `--curriculum 0` = 混合训练：`--tiers` 列出的类别**全部混在一起**采样。
    # ⚠️ 只取第一个类别是错的（R1011 实测：写 5 个类别、训练日志却一直只有
    #    「普通·易」，因为 `train_levels = by_tier[stages[0]]` 只认第一项）。
    if args.curriculum:
        train_levels = by_tier[stages[0]]
    else:
        train_levels = [n for t in stages for n in by_tier[t]]
    eval_levels = list(train_levels)
    want = [stages[0]]
    hp_mid = (args.hp_min + args.hp_max) // 2
    # 关卡名 → 类别（卡组池按类别分桶，采样时要靠它把「这一关的类别」翻译出来）
    level_tier = {}
    for t, names in by_tier.items():
        for n in names:
            level_tier[n] = t
    pool = None
    if args.decks:
        from deck_pool import DeckPool
        pool = DeckPool.load(args.decks)
        if pool is None or not pool.total():
            print("⚠️ 卡组池为空（%s），退回初始卡组训练" % args.decks)
            pool = None
        else:
            print("卡组池 %s：%s（共 %d 份）" % (args.decks, pool.summary(), pool.total()))
    print("设备 %s │ 课程 %s │ 起始 %s（%d 关）│ 训练血量 %s"
          % (device, " → ".join(stages), stages[0], len(train_levels),
             "按快照浮动" if pool is not None
             else "%d~%d" % (args.hp_min, args.hp_max)))
    print("网络参数 %.2f 万" % (sum(p.numel() for p in Policy().parameters()) / 1e4))

    model = Policy().to(device)
    opt = torch.optim.Adam(model.parameters(), lr=args.lr, eps=1e-5)
    os.makedirs(args.out, exist_ok=True)
    csv_path = os.path.join(args.out, "log.csv")
    # ── R1014b：断点续训 ──
    # 为什么必须有：这一晚上训练进程被外部原因终止过好几次（会话/任务清理），
    # 每次都得从 0 重来，白扔掉十几到几十分钟的推进。`--resume` 会接着
    # `last.pt` 里的轮数与优化器状态继续，日志**追加**而不是重写。
    start_it = 1
    if args.resume:
        ck = os.path.join(args.out, "last.pt")
        if os.path.exists(ck):
            stt = torch.load(ck, map_location="cpu", weights_only=False)
            model.load_state_dict(stt["model"])
            model.to(device)
            if stt.get("opt") is not None:
                try:
                    opt.load_state_dict(stt["opt"])
                except (ValueError, KeyError):
                    print("⚠️ 优化器状态对不上（网络结构变了？），只接着权重继续")
            start_it = int(stt.get("iter", 0)) + 1
            print("↩ 续训：从第 %d 轮继续（共 %d 轮）" % (start_it, args.iters))
        else:
            print("⚠️ --resume 但 %s 不存在，从头开始" % ck)
    log_exists = os.path.exists(csv_path) and args.resume and start_it > 1
    with open(csv_path, "a" if log_exists else "w", newline="", encoding="utf-8") as f:
        if not log_exists:
            csv.writer(f).writerow(["iter", "stage", "tier", "games", "train_winrate",
                                    "train_hp_loss", "avg_steps", "train_loss",
                                    "greedy_winrate", "greedy_hp_loss",
                                    "sample_winrate", "sample_hp_loss", "sec"])

    print("\n%-4s %-3s %5s %5s %6s %6s %7s %6s %6s %6s %6s" % (
        "轮", "段", "局", "训练胜", "训练掉血", "步/局", "loss",
        "贪心胜", "贪心掉血", "采样胜", "采样掉血"))
    best = -1e9
    stage_iters = 0
    for it in range(start_it, args.iters + 1):
        t0 = time.perf_counter()
        buf = Rollout(args.steps)
        st = collect(env, model, device, buf, train_levels, rnd,
                     args.hp_min, args.hp_max, pool=pool, level_tier=level_tier)
        adv, ret = compute_gae(buf, args.gamma, args.lam)
        loss = update(model, opt, buf, adv, ret, device, args.epochs, args.mb,
                      args.clip, args.ent)
        dw = time.perf_counter() - t0
        gw, gl, _ = evaluate(env, model, device, eval_levels, args.eval_games,
                             hp=hp_mid, greedy=True, pool=pool, level_tier=level_tier)
        sw, sl, _ = evaluate(env, model, device, eval_levels, args.eval_games,
                             seed0=92000, hp=hp_mid, greedy=False,
                             pool=pool, level_tier=level_tier)
        g = max(1, st["games"])
        stage_iters += 1
        print("%-4d %-3s %5d %4.0f%% %5.1f%% %6.1f %7.3f %5.0f%% %5.1f%% %5.0f%% %5.1f%%" % (
            it, "s%d" % stage, g, 100.0 * st["wins"] / g, st["hp_loss"] / g,
            st["steps"] / g, loss, 100.0 * gw, gl, 100.0 * sw, sl))
        with open(csv_path, "a", newline="", encoding="utf-8") as f:
            csv.writer(f).writerow([it, stage,
                                    stages[stage] if args.curriculum else "+".join(stages),
                                    g,
                                    round(st["wins"] / g, 4),
                                    round(st["hp_loss"] / g, 2), round(st["steps"] / g, 1),
                                    round(loss, 4), round(gw, 4), round(gl, 2),
                                    round(sw, 4), round(sl, 2), round(dw, 1)])
        # 以「采样评估」为主选模（同分布、不受 argmax 初始化偏置影响），
        # 掉血放在主位（店长口径：赢不稀奇，少掉血才值钱）。
        score = sw * 10.0 - sl * 0.1
        if score > best:
            best = score
            torch.save({"model": model.state_dict(), "iter": it, "score": score,
                        "stage": stage, "tiers": stages[:stage + 1]},
                       os.path.join(args.out, "best.pt"))
        torch.save({"model": model.state_dict(), "iter": it, "stage": stage,
                    "opt": opt.state_dict()},
                   os.path.join(args.out, "last.pt"))
        # ── 课程升阶：胜率够高、掉血够低、且在这个阶段已经练够轮数 ──
        if args.curriculum and stage + 1 < len(stages) \
                and stage_iters >= args.min_stage_iters \
                and sw >= args.promote and sl <= args.promote_loss:
            stage += 1
            stage_iters = 0
            train_levels = by_tier[stages[stage]]
            eval_levels = list(train_levels)
            want = stages[:stage + 1]
            print("   ⤴ 升阶 → %s（%d 关）｜上一阶段 采样胜 %.0f%% 掉血 %.1f%%"
                  % (stages[stage], len(train_levels), 100.0 * sw, sl))
    env.close()
    print("\n完成。日志 %s，最佳权重 %s/best.pt" % (csv_path, args.out))


if __name__ == "__main__":
    main()
