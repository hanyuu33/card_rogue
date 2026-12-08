# -*- coding: utf-8 -*-
"""一次性补丁：虚拟范式单关卡目标奖励 + 超时满损血。LF 写盘，精确替换带 count 断言。"""
import io

P = 'E:/work/card_rogue/tools/sim/combo_train.py'
d = io.open(P, encoding='utf-8', newline='').read()

# 1) 常量后插入单关卡配置 + 辅助函数
a = 'VIRTUAL_STEP_COST = -0.010\n\nSIM = os.path.dirname(os.path.abspath(__file__))'
b = '''VIRTUAL_STEP_COST = -0.010

## 店长 12-08：单关卡虚拟范式特化。key = 关卡名，仅 --virtual-hp 且命中时生效。
##   timeout_full_loss: 跑满 max_steps 仍未获胜 → 账面损血记满 100%（龟缩超时=满损血）。
##   target_id: 该关唯一目标单位（鸭子窑 9025）；其剩余血量越低分越高。
## 要加别的关卡，往这张表加一行即可，其余关卡 reward 逐字不变。
VIRTUAL_GOALS = {
    "鸭子窑": {"target_id": 9025, "goal_bonus": 7.0, "timeout_full_loss": True},
}


def goal_of(kw, virtual):
    return VIRTUAL_GOALS.get(kw.get("level", "")) if virtual else None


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
    tid = goal["target_id"]
    tb, tm = _target_hp(prev_obs, tid)
    ta, _ = _target_hp(nobs, tid)
    if tb > ta:
        rew += (tb - ta) / tm * float(goal["goal_bonus"])
    if goal.get("timeout_full_loss") and guard >= max_steps and not nobs.get("done"):
        cum = (hp0 - nobs["hp"]) / lb * 100.0
        rew -= max(0.0, 100.0 - cum) * VIRTUAL_HP_LOSS_PER_PCT
    return rew


SIM = os.path.dirname(os.path.abspath(__file__))'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

# 2) fixed_eval / eval_from_prefix 的 loss 追加：超时记满损血（2 处）
a = '        wins += 1 if obs.get("result") == "胜利" else 0\n        loss.append((hp0 - obs["hp"]) / lb * 100.0)'
b = '''        wins += 1 if obs.get("result") == "胜利" else 0
        cum = (hp0 - obs["hp"]) / lb * 100.0
        if goal and goal.get("timeout_full_loss") and g >= max_steps and obs.get("result") != "胜利":
            cum = 100.0
        loss.append(cum)'''
assert d.count(a) == 2, d.count(a)
d = d.replace(a, b)

# 3) 两个 eval 函数开头声明 goal（分别定位 docstring）
a = '''def fixed_eval(env, model, device, kw, games, seed0=92000, max_steps=400, virtual=False):
    """同一题面贪心评估。"""
    wins, loss = 0, []'''
b = '''def fixed_eval(env, model, device, kw, games, seed0=92000, max_steps=400, virtual=False):
    """同一题面贪心评估。"""
    goal = goal_of(kw, virtual)
    wins, loss = 0, []'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)
a = '''    """阶段题面的贪心评估：每局重放同一前缀，从继承场面起算损血。"""
    wins, loss = 0, []'''
b = '''    """阶段题面的贪心评估：每局重放同一前缀，从继承场面起算损血。"""
    goal = goal_of(kw, virtual)
    wins, loss = 0, []'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

# 4) 两个 collect 函数开头声明 goal
a = '    stats = {"games": 0, "wins": 0, "hp_loss": 0.0}'
b = '    stats = {"games": 0, "wins": 0, "hp_loss": 0.0}\n    goal = goal_of(kw, virtual)'
assert d.count(a) == 2, d.count(a)
d = d.replace(a, b)

# 5) collect_from_prefix 的 reward（无注释版）
a = '''            if virtual:
                dmg = max(0, prev_hp - nobs["hp"])
                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
            else:
                rew = nobs["reward"]'''
b = '''            if virtual:
                dmg = max(0, prev_hp - nobs["hp"])
                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
                rew = virtual_goal_reward(rew, obs, nobs, hp0, lb, goal, guard, max_steps)
            else:
                rew = nobs["reward"]'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

# 6) fixed_collect 的 reward（带注释版）
a = '''                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
            else:
                rew = nobs["reward"]
            buf.add(s, am.mask, idx, logp, val, rew, nobs["done"])
            obs = nobs
        stats["games"] += 1'''
b = '''                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
                rew = virtual_goal_reward(rew, obs, nobs, hp0, lb, goal, guard, max_steps)
            else:
                rew = nobs["reward"]
            buf.add(s, am.mask, idx, logp, val, rew, nobs["done"])
            obs = nobs
        stats["games"] += 1'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

# 7) 两个 collect 的 hp_loss 统计：超时记满损血（2 处）
a = '        stats["hp_loss"] += (hp0 - obs["hp"]) / lb * 100.0'
b = '''        _cum = (hp0 - obs["hp"]) / lb * 100.0
        if goal and goal.get("timeout_full_loss") and guard >= max_steps and obs.get("result") != "胜利":
            _cum = 100.0
        stats["hp_loss"] += _cum'''
assert d.count(a) == 2, d.count(a)
d = d.replace(a, b)

io.open(P, 'w', encoding='utf-8', newline='\n').write(d)
print('PATCH OK: 单关卡目标奖励 + 超时满损血，7 处替换全部命中')
