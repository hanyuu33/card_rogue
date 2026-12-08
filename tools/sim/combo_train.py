# -*- coding: utf-8 -*-
"""定向组合训练（R1045，店长 12-08 口径）。

动机
----
`train_ppo.py` 的 `collect_parallel` 每轮在「关卡随机 × 卡组池随机抽」上采样，
421 份快照里大部分从没被见过；而真人那局打穿三层的牌（22~38 张 / 3~4 遗物 /
每张各一张的组合牌）与训练题面（diff0 / 初始牌堆 / 8 种卡）根本不是同一道题。

店长要求：**把过去局外训练中实际选出的卡组和实际的敌人对上，
拿几百种组合，每局都做反复 ~30 轮训练看看**。也就是把每个
(真实卡组, 它实际撞上的关卡) 固定成一道题，让策略在这道特定的题上
反复 rollout + update，看能不能学会 —— 尤其启示者这种全局 0% 的关。

做法
----
- 卡组池：`collect_decks.py` 产出（字段含 level/tier/hp/max_hp/relics/deck_cards）。
- 每个 entry 视为一个组合；`--per-combo N` 控制同一组合反复练多少轮（默认 30）。
- 每轮用单项 levels + 单项 pool 调 `collect()`，即「固定题面」采样，再 compute_gae + update。
- 每 `--eval-every` 轮在**同一题面**上贪心评估若干局，记一条曲线。
- 组合数很多时先按 `--limit` 取前若干 / 按关卡名筛，避免一次跑太久。

⚠️ 这是**验证实验**，不是正式训练段：不写 runs/ppo_v*，单独输出到 --out，
不动 v19 的任何端口（用 --port 指定空闲端口）。

用法
----
  SIM_OBS_CTX=1 python combo_train.py --decks runs/_probe_collect0.json \
      --port 8810 --per-combo 30 --eval-every 5 --games 12 --limit 3 \
      --out runs/_combo_probe.json
"""

import argparse
import json
import os
import random
import re
import statistics
import subprocess
import time
from collections import defaultdict

import torch

from deck_pool import DeckPool
from env_client import EnvClient
from train_ppo import (Policy, Rollout, act, collect, compute_gae, evaluate,
                       update, HP_DEFAULT, ActionMap)
from encode import encode_state
import revelator_score as rscore

REVELATOR_LEVEL = '启示者'

## 店长 12-08：纯战斗训练改「虚拟血量 + 不判负 + 只看损血」范式。
## 玩家 hp 设成远大于一局总输出的虚拟值 → hp 打不到 0 → 引擎不会判负；
## 战斗只由「敌方胜利条件（击破 Boss / 清场）」或 --max-steps 停止。
## reward 在 Python 侧改成纯损血（不动 battle_driver.gd，v19 全局口径不受影响）。
VIRTUAL_HP = 1000000
## 与 battle_driver.gd 的 HP_LOSS_PER_PCT / STEP_COST 同口径（仅虚拟模式自算 reward 用）。
VIRTUAL_HP_LOSS_PER_PCT = 0.07
VIRTUAL_STEP_COST = -0.010

## 店长 12-08：单关卡虚拟范式特化。key = 关卡名，仅 --virtual-hp 且命中时生效。
##   timeout_full_loss: 跑满 max_steps 仍未获胜 → 账面损血记满 100%（龟缩超时=满损血）。
##   target_id: 该关唯一目标单位（鸭子窑 9025）；其剩余血量越低分越高。
## 要加别的关卡，往这张表加一行即可，其余关卡 reward 逐字不变。
VIRTUAL_GOALS = {
    "鸭子窑": {"target_id": 9025, "goal_bonus": 7.0, "timeout_full_loss": True},
    "普罗诺亚之影": {"timeout_full_loss": True},
    "机械巨鸭": {"timeout_full_loss": True},
    "队长与巫师": {"timeout_full_loss": True},
    "计量工坊": {"timeout_full_loss": True},
    "鸭之暗面": {"timeout_full_loss": True},
    "鸭蛋投手": {"timeout_full_loss": True},
    "弓手与骑士": {"timeout_full_loss": True},
    "巫师的召唤": {"timeout_full_loss": True},
    "重锤阵线": {"timeout_full_loss": True},
    "恶魔鸭": {"timeout_full_loss": True},
    "哈气骑士团": {"timeout_full_loss": True},
    "远古虚骨龙": {"timeout_full_loss": True},
    "巨炮防线": {"timeout_full_loss": True},
    "使魔鸭群": {"timeout_full_loss": True},
    "骑士冲锋": {"timeout_full_loss": True},
    "白魔法鸭护阵": {"timeout_full_loss": True},
    "鸭子队长登场": {"timeout_full_loss": True},
    "百臂工场": {"timeout_full_loss": True},
}


def goal_of(kw, virtual):
    """虚拟模式全关通用：拖满 max_steps 未胜即记满损血（高扣血惩罚）。
    命中 VIRTUAL_GOALS 的关额外叠加 target_id 掉血正梯度；未命中关用通用默认。
    非虚拟模式返回 None，逐字不变。"""
    if not virtual:
        return None
    g = dict(VIRTUAL_GOALS.get(kw.get("level", ""), {}))
    g["timeout_full_loss"] = True   # 全关默认：超时=满损血
    _kt = rscore.key_target(kw.get("level"))
    if _kt:
        # 关键敌人本体掉血给正梯度（启示者/母舰/鸭子窑/恶魔鸭等），评估侧见 rscore。
        # 启示者阶段1/2 损血全额、阶段3 低权重；其余关无阶段、全额。
        g.setdefault("target_id", _kt[0])
        g.setdefault("goal_bonus", 7.0)
    return g


def _target_hp(obs, tid):
    """目标单位在场的 (当前血, 满血)；不在场视为已拆掉 (0, 1)。"""
    for u in obs.get("board", []):
        if u.get("id") == tid and u.get("own") == 0:
            return int(u.get("hp", 0)), max(1, int(u.get("max_hp", 1)))
    return 0, 1


def virtual_goal_reward(rew, prev_obs, nobs, hp0, lb, goal, guard, max_steps):
    """纯损血 reward 上叠加：目标掉血正梯度 + 超时满损血补足。"""
    if not goal:
        return rew
    tid = goal.get("target_id")
    if tid is not None:
        tb, tm = _target_hp(prev_obs, tid)
        ta, _ = _target_hp(nobs, tid)
        if tb > ta:
            rew += (tb - ta) / tm * float(goal.get("goal_bonus", 7.0))
    if goal.get("timeout_full_loss") and guard >= max_steps and not nobs.get("done"):
        cum = (hp0 - nobs["hp"]) / lb * 100.0
        rew -= max(0.0, 100.0 - cum) * VIRTUAL_HP_LOSS_PER_PCT
    return rew


SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")


def listening(port):
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True,
                             text=True, errors="ignore").stdout
    except OSError:
        return []
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for line in out.splitlines() for m in [pat.search(line)] if m]


def ensure_env(port):
    """复用已在监听的战斗环境，否则起一个（env_server.gd，单场战斗）。"""
    if listening(port):
        print("复用战斗环境端口 %d（PID %s）" % (port, listening(port)), flush=True)
        return
    logp = os.path.join(SIM, "runs", "_env%d.log" % port)
    f = open(logp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/env_server.gd", "--port=%d" % port],
                     cwd=ROOT, stdout=f, stderr=f)
    t0 = time.time()
    while time.time() - t0 < 120:
        if listening(port):
            time.sleep(2)
            head = open(logp, "rb").read(400).decode("utf-8", "ignore")
            print("新起战斗环境 %d：监听成功=%s" % (port, "监听 成功" in head), flush=True)
            return
        time.sleep(2)
    raise SystemExit("端口 %d 没起来，看 %s" % (port, logp))


def load_pool(path):
    d = json.load(open(path, encoding="utf-8"))
    entries = d.get("runs") if isinstance(d, dict) else d
    # 只留字段够喂 env.reset 的
    return [e for e in entries if e.get("level") and (e.get("deck") or e.get("deck_cards"))]


def combo_key(e):
    """一道题 = 关卡 + 该场卡组快照（卡组 id 序列做指纹，区分同关不同牌）。"""
    deck = e.get("deck") or [c.get("id") for c in e.get("deck_cards", [])]
    return "%s|%s" % (e["level"], ",".join(str(x) for x in sorted(deck)))


def make_kw(e, hp_ratio=1.0, virtual=False):
    """把一条快照转成 env.reset 的固定参数。"""
    # ⚠️ 「恶魔鸭（复仇）」是**彩蛋关**：1 层遇到恶魔鸭后 50% 解锁（店长 12-08）。
    #    单场战斗环境 env_server.gd 没有这一关（只有普通「恶魔鸭」），不能映射过去
    #    —— 两者是不同的关。含它的题面必须从验证池里**剔除**，不是改名。
    kw = dict(level=e["level"], hp=int(e.get("hp") or 70),
              max_hp=int(e.get("max_hp") or e.get("hp") or 70),
              relics=[int(x) for x in (e.get("relics") or [])],
              difficulty=int(e.get("difficulty") or 0))
    dc = e.get("deck_cards")
    if dc:
        kw["deck_cards"] = dc
    else:
        kw["deck_ids"] = [int(x) for x in (e.get("deck") or [])]
    if virtual:
        # 虚拟血量：真实血量只作损血分母（_loss_base）；env 里 hp/max_hp 都换成虚拟大值。
        # max_hp 必须一起换，否则回血被 mini(max_hp_self, ...) 夹回真实上限。
        kw["_loss_base"] = max(1, int(kw["hp"]))
        kw["hp"] = VIRTUAL_HP
        kw["max_hp"] = VIRTUAL_HP
    elif hp_ratio < 1.0:
        kw["hp"] = max(1, int(round(kw["hp"] * hp_ratio)))
    return kw


# ── 分阶段继承场面（店长 12-08 口径：2 阶段继承 1 阶段全部场面，3 阶段继承 2 阶段效果卡）──
# 做法：用冻结 v19/best 从开局 greedy 打到目标阶段，记下动作前缀；之后每局
# reset(同 seed) → 重放前缀 → 场面/效果卡/手牌原样继承，再在这上面训练与评估。
# 阶段信号 = obs.enemy_effects_ids（9201/9202/9203），引擎转阶段唯一口换卡，可靠。
REVELATOR_EFFECT = {1: 9201, 2: 9202, 3: 9203}


def phase_of(obs):
    eff = obs.get("enemy_effects_ids", []) or []
    for ph in (3, 2, 1):
        if REVELATOR_EFFECT[ph] in eff:
            return ph
    return 0


def make_prefix(env, model, device, kw, target, seed, max_steps, virtual):
    """用给定权重从开局贪心走到 target 阶段，返回动作前缀；走不到返回 None。"""
    obs = env.reset(seed=seed, **env_kw(kw))
    if not obs.get("ok", True):
        return None
    acts = []
    g = 0
    while phase_of(obs) < target and not obs.get("done") and g < max_steps:
        s = encode_state(obs)
        am = ActionMap(obs)
        idx, _, _ = act(model, s, am.mask, device, greedy=True)
        a = am.action_of(idx)
        if a is None:
            break
        acts.append(list(a))
        obs = env.step(a)
        g += 1
    if phase_of(obs) < target:
        return None
    return {"seed": seed, "acts": acts,
            "phase": phase_of(obs), "steps": g,
            "boss_hp": next((u["hp"] for u in obs.get("board", [])
                             if u["id"] == 9200 and u["own"] == 0), None),
            "board_n": len(obs.get("board", []))}


def replay_prefix(env, prefix, kw):
    """重放前缀，回到上阶段末尾的真实场面。返回 obs。"""
    obs = env.reset(seed=prefix["seed"], **env_kw(kw))
    for a in prefix["acts"]:
        if obs.get("done"):
            break
        obs = env.step(a)
    return obs


def eval_from_prefix(env, model, device, kw, games, prefix, max_steps, virtual):
    """阶段题面的贪心评估：每局重放同一前缀，从继承场面起算损血。"""
    goal = goal_of(kw, virtual)
    wins, loss, extras = 0, [], []
    _kt = rscore.key_target(kw.get("level"))
    boss0 = 0
    for k in range(games):
        obs = replay_prefix(env, prefix, kw)
        if not obs.get("ok", True):
            continue
        hp0 = obs["hp"]
        boss0 = rscore.boss_hp(obs, _kt[0])[0] if _kt else 0
        lb = _loss_base(kw)
        g = 0
        while not obs["done"] and g < max_steps:
            g += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, _, _ = act(model, s, am.mask, device, greedy=True)
            a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        wins += 1 if obs.get("result") == "胜利" else 0
        cum = (hp0 - obs["hp"]) / lb * 100.0
        if goal and goal.get("timeout_full_loss") and g >= max_steps and obs.get("result") != "胜利":
            cum = 100.0
        if boss0:
            cum, dmg, ph = rscore.episode_loss(cum, obs, boss0, target_id=(_kt[0] if _kt else rscore.BOSS_ID))
            extras.append((cum, dmg, ph))
        else:
            extras.append((cum, 0.0, 0))
        loss.append(cum)
    n = max(1, games)
    return (wins / n, (statistics.mean(loss) if loss else 0.0),
            rscore.aggregate(extras) if boss0 else None)


def collect_from_prefix(env, model, device, buf, kw, steps, rnd, prefix, max_steps, virtual):
    """阶段题面的采样：每局重放同一前缀，从继承场面起算损血梯度。"""
    stats = {"games": 0, "wins": 0, "hp_loss": 0.0}
    goal = goal_of(kw, virtual)
    while not buf.full():
        obs = replay_prefix(env, prefix, kw)
        if not obs.get("ok", True):
            break
        hp0 = obs["hp"]
        lb = _loss_base(kw)
        guard = 0
        while not obs["done"] and guard < max_steps and not buf.full():
            guard += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, logp, val = act(model, s, am.mask, device)
            a = am.action_of(idx)
            if a is None:
                break
            prev_hp = obs["hp"]
            nobs = env.step(a)
            if virtual:
                dmg = max(0, prev_hp - nobs["hp"])
                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
                rew = virtual_goal_reward(rew, obs, nobs, hp0, lb, goal, guard, max_steps)
            else:
                rew = nobs["reward"]
            buf.add(s, am.mask, idx, logp, val, rew, nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        _cum = (hp0 - obs["hp"]) / lb * 100.0
        if goal and goal.get("timeout_full_loss") and guard >= max_steps and obs.get("result") != "胜利":
            _cum = 100.0
        stats["hp_loss"] += _cum
    return stats


def _loss_base(kw):
    """损血分母：虚拟模式用真实进场血量，标准模式沿用 max_hp。"""
    return int(kw.get("_loss_base", kw.get("max_hp", 70)))


def env_kw(kw):
    """喂 env.reset 的参数：滤掉 `_loss_base` 这类内部字段。"""
    return {k: v for k, v in kw.items() if not k.startswith("_")}


def fixed_collect(env, model, device, buf, kw, steps, rnd, max_steps=400, virtual=False):
    """和 train_ppo.collect 同样逻辑，但**每局都用同一份 kw**（换 seed）。"""
    stats = {"games": 0, "wins": 0, "hp_loss": 0.0}
    goal = goal_of(kw, virtual)
    while not buf.full():
        obs = env.reset(seed=rnd.randint(1, 10 ** 9), **env_kw(kw))
        if not obs.get("ok", True):
            break
        hp0 = obs["hp"]
        lb = _loss_base(kw)
        guard = 0
        while not obs["done"] and guard < max_steps and not buf.full():
            guard += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, logp, val = act(model, s, am.mask, device)
            a = am.action_of(idx)
            if a is None:
                break
            prev_hp = obs["hp"]
            nobs = env.step(a)
            if virtual:
                # 只训练最终损血：每步掉血 / 真实血量基准 + 时间成本；胜负/击杀奖励全去掉。
                dmg = max(0, prev_hp - nobs["hp"])
                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
                rew = virtual_goal_reward(rew, obs, nobs, hp0, lb, goal, guard, max_steps)
            else:
                rew = nobs["reward"]
            buf.add(s, am.mask, idx, logp, val, rew, nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        _cum = (hp0 - obs["hp"]) / lb * 100.0
        if goal and goal.get("timeout_full_loss") and guard >= max_steps and obs.get("result") != "胜利":
            _cum = 100.0
        stats["hp_loss"] += _cum
    return stats


def fixed_eval(env, model, device, kw, games, seed0=92000, max_steps=400, virtual=False):
    """同一题面贪心评估。"""
    goal = goal_of(kw, virtual)
    wins, loss, extras = 0, [], []
    _kt = rscore.key_target(kw.get("level"))
    boss0 = 0
    for k in range(games):
        obs = env.reset(seed=seed0 + k * 104729, **env_kw(kw))
        if not obs.get("ok", True):
            continue
        hp0 = obs["hp"]
        boss0 = rscore.boss_hp(obs, _kt[0])[0] if _kt else 0
        lb = _loss_base(kw)
        g = 0
        while not obs["done"] and g < max_steps:
            g += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, _, _ = act(model, s, am.mask, device, greedy=True)
            a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        wins += 1 if obs.get("result") == "胜利" else 0
        cum = (hp0 - obs["hp"]) / lb * 100.0
        if goal and goal.get("timeout_full_loss") and g >= max_steps and obs.get("result") != "胜利":
            cum = 100.0
        if boss0:
            cum, dmg, ph = rscore.episode_loss(cum, obs, boss0, target_id=(_kt[0] if _kt else rscore.BOSS_ID))
            extras.append((cum, dmg, ph))
        else:
            extras.append((cum, 0.0, 0))
        loss.append(cum)
    n = max(1, games)
    return (wins / n, (statistics.mean(loss) if loss else 0.0),
            rscore.aggregate(extras) if boss0 else None)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--decks", required=True)
    ap.add_argument("--port", type=int, default=8810)
    ap.add_argument("--per-combo", type=int, default=30, help="每个组合反复练多少轮")
    ap.add_argument("--steps", type=int, default=2048, help="每轮采样步数")
    ap.add_argument("--epochs", type=int, default=4)
    ap.add_argument("--mb", type=int, default=256)
    ap.add_argument("--lr", type=float, default=3e-4)
    ap.add_argument("--gamma", type=float, default=0.995)
    ap.add_argument("--lam", type=float, default=0.95)
    ap.add_argument("--clip", type=float, default=0.2)
    ap.add_argument("--ent", type=float, default=0.01)
    ap.add_argument("--eval-every", type=int, default=5)
    ap.add_argument("--games", type=int, default=12, help="评估局数")
    ap.add_argument("--limit", type=int, default=0, help="只练前 N 个组合（0=全部）")
    ap.add_argument("--only", default="", help="只练这些关卡名（逗号分隔）")
    ap.add_argument("--hp-ratio", type=float, default=1.0)
    ap.add_argument("--ckpt", default="", help="初始权重（留空=随机初始化）")
    ap.add_argument("--arch", default="v2")
    ap.add_argument("--hidden", type=int, default=384)
    ap.add_argument("--device", default="cpu")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", default="runs/_combo_probe.json")
    ap.add_argument("--resume", action="store_true",
                    help="断点续跑：跳过 --out 里已完成的组合（按 combo_key），结果累积保留")
    ap.add_argument("--virtual-hp", action="store_true",
                    help="虚拟血量不判负、只训练损血：玩家 hp 设 1e6，胜负改由击破 Boss/清场或 --max-steps 决定")
    ap.add_argument("--stage", type=int, default=1, choices=[1, 2, 3],
                    help="3 阶段课程：2=继承1阶段场面, 3=继承2阶段场面（默认1=整局）")
    ap.add_argument("--max-steps", type=int, default=400,
                    help="每局步数上限（虚拟模式的死循环停止条件；默认 400）")
    ap.add_argument("--save-ckpt", default="",
                    help="训练产出战斗器权重目录：每组合存 .pt，最后平均成 new_solver.pt（供 policy: 加载）")
    args = ap.parse_args()

    torch.manual_seed(args.seed)
    rnd = random.Random(args.seed)
    device = torch.device(args.device)

    entries = load_pool(args.decks)
    # 按 (关卡, 卡组指纹) 去重，每组合只留一条快照（题面固定）
    seen, combos = set(), []
    for e in entries:
        if args.only and e["level"] not in args.only.split(","):
            continue
        k = combo_key(e)
        if k in seen:
            continue
        seen.add(k)
        combos.append(e)
    if args.limit:
        combos = combos[:args.limit]
    # 断点续跑：按关卡名跳过已完成（单代表池每关唯一，level 就是可靠的跳过键；
    # 多卡组池若同关多套，用 key 精确匹配，key 存在则优先用 key）。
    done_levels, done_keys, results = set(), set(), []
    if args.resume and os.path.exists(args.out):
        try:
            old = json.load(open(args.out, encoding="utf-8"))
            for r in old.get("results", []):
                if r.get("key"):
                    done_keys.add(r["key"])
                if r.get("level"):
                    done_levels.add(str(r["level"]))
            results = list(old.get("results", []))
            print("续跑：已完成 %d 道，跳过" % len(results), flush=True)
        except Exception as ex:
            print("续跑读取失败（从头跑）：%s" % ex, flush=True)
            done_levels, done_keys, results = set(), set(), []

    if done_keys:
        combos = [e for e in combos if combo_key(e) not in done_keys]
    else:
        combos = [e for e in combos if str(e["level"]) not in done_levels]
    print("待跑组合 %d（跳过已完成 %d）" % (len(combos), len(results)), flush=True)

    ensure_env(args.port)
    env = EnvClient(port=args.port)
    model = Policy(args.hidden, args.arch).to(device)
    if args.ckpt and os.path.exists(args.ckpt):
        stt = torch.load(args.ckpt, map_location="cpu", weights_only=False)
        model.load_state_dict(stt["model"])
        print("载入权重 %s（iter %s）" % (args.ckpt, stt.get("iter")), flush=True)
    opt = torch.optim.Adam(model.parameters(), lr=args.lr, eps=1e-5)

    # results 已在续跑段初始化（含读回的旧结果）；这段不再重置
    t_all = time.perf_counter()
    for ci, e in enumerate(combos):
        kw = make_kw(e, args.hp_ratio, virtual=args.virtual_hp)
        # 每个组合从**同一初始权重**出发，才能公平比较「这道题能不能学会」
        if args.ckpt and os.path.exists(args.ckpt):
            stt = torch.load(args.ckpt, map_location="cpu", weights_only=False)
            model.load_state_dict(stt["model"])
        else:
            model = Policy(args.hidden, args.arch).to(device)
            opt = torch.optim.Adam(model.parameters(), lr=args.lr, eps=1e-5)
        prefix = None
        if args.stage > 1:
            prefix = make_prefix(env, model, device, kw, args.stage,
                                 87000 + ci * 104729, args.max_steps * 4, args.virtual_hp)
            if prefix is None:
                print("  组合%02d %-10s 阶段%d前缀未走到（跳过）" % (ci, e["level"][:10], args.stage), flush=True)
                continue
            print("  组合%02d %-10s 阶段%d前缀 %d步 本体hp=%s 场面%d单位" % (
                ci, e["level"][:10], args.stage, prefix["steps"],
                prefix["boss_hp"], prefix["board_n"]), flush=True)
        if prefix is not None:
            w0, l0, x0 = eval_from_prefix(env, model, device, kw, args.games, prefix, args.max_steps, args.virtual_hp)
        else:
            w0, l0, x0 = fixed_eval(env, model, device, kw, args.games, max_steps=args.max_steps, virtual=args.virtual_hp)
        _x = {"boss_damage": round(x0["boss_damage"], 1), "phase": x0["phase"]} if x0 else {}
        curve = [dict({"iter": 0, "win": round(w0, 4), "loss": round(l0, 2)}, **_x)]
        t0 = time.perf_counter()
        for it in range(1, args.per_combo + 1):
            buf = Rollout(args.steps)
            if prefix is not None:
                st = collect_from_prefix(env, model, device, buf, kw, args.steps, rnd, prefix, args.max_steps, args.virtual_hp)
            else:
                st = fixed_collect(env, model, device, buf, kw, args.steps, rnd, max_steps=args.max_steps, virtual=args.virtual_hp)
            adv, ret = compute_gae(buf, args.gamma, args.lam)
            loss = update(model, opt, buf, adv, ret, device,
                          args.epochs, args.mb, args.clip, args.ent)
            if it % args.eval_every == 0 or it == args.per_combo:
                if prefix is not None:
                    w, l, x = eval_from_prefix(env, model, device, kw, args.games, prefix, args.max_steps, args.virtual_hp)
                else:
                    w, l, x = fixed_eval(env, model, device, kw, args.games, max_steps=args.max_steps, virtual=args.virtual_hp)
                _x = {"boss_damage": round(x["boss_damage"], 1), "phase": x["phase"]} if x else {}
                curve.append(dict({"iter": it, "win": round(w, 4), "loss": round(l, 2)}, **_x))
                _tail = ("  本体伤害 %.1f%% 阶段%d" % (x["boss_damage"], x["phase"])) if x else ""
                print("  组合%02d %-10s iter %2d/%d  train %.2f  eval %.2f/%.1f  loss %.4f  %.1fs%s"
                      % (ci, e["level"][:10], it, args.per_combo,
                         st["wins"] / max(1, st["games"]), w, l, loss,
                         time.perf_counter() - t0, _tail), flush=True)
        results.append({"stage": args.stage,
                        "prefix": {k: prefix[k] for k in ("phase", "steps", "boss_hp", "board_n")} if prefix else None,
                        "level": e["level"], "tier": e.get("tier"),
                        "key": combo_key(e),
                        "deck_n": len(e.get("deck") or []),
                        "hp": kw["hp"], "max_hp": kw["max_hp"],
                        "relics": kw["relics"], "curve": curve,
                        "secs": round(time.perf_counter() - t0, 1)})

        # 每完成一道就增量落盘（店长口径：拿到一张就给一张，别等整批）。
        # 中途被停也能据已完成的题看趋势；验收脚本只需读已存在的 results。
        if args.save_ckpt:
            os.makedirs(args.save_ckpt, exist_ok=True)
            _pt = os.path.join(args.save_ckpt, "%02d_%s.pt" % (ci, e["level"]))
            torch.save({"model": model.state_dict(), "iter": 0,
                        "arch": args.arch, "hidden": args.hidden,
                        "level": e["level"], "combo": ci}, _pt)

        _dump_results(args, results, t_all, final=False)

    if args.save_ckpt and results:
        import glob
        _files = sorted(glob.glob(os.path.join(args.save_ckpt, "[0-9][0-9]_*.pt")))
        if _files:
            _acc = None
            for _f in _files:
                _sd = torch.load(_f, map_location="cpu", weights_only=False)["model"]
                if _acc is None:
                    _acc = {k: v.clone().float() for k, v in _sd.items()}
                else:
                    for _k in _acc:
                        _acc[_k] += _sd[_k].float()
            for _k in _acc:
                _acc[_k] /= len(_files)
            torch.save({"model": _acc, "iter": 0, "arch": args.arch,
                        "hidden": args.hidden, "level": "AVG",
                        "source": [os.path.basename(f) for f in _files]},
                       os.path.join(args.save_ckpt, "new_solver.pt"))
            print("新战斗器 → %s/new_solver.pt（%d 份权重平均）" % (
                args.save_ckpt, len(_files)), flush=True)

    _dump_results(args, results, t_all, final=True)


def _dump_results(args, results, t_all, final=True):
    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    json.dump({"meta": {"decks": args.decks, "per_combo": args.per_combo,
                        "steps": args.steps, "games": args.games,
                        "ckpt": args.ckpt, "arch": args.arch,
                        "hidden": args.hidden, "virtual_hp": args.virtual_hp,
                        "max_steps": args.max_steps, "stage": args.stage,
                        "total_secs": round(time.perf_counter() - t_all, 1)},
               "results": results}, open(args.out, "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    if final:
        print("DONE → %s（%.1fs）" % (args.out, time.perf_counter() - t_all), flush=True)


if __name__ == "__main__":
    main()
