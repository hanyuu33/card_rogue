# -*- coding: utf-8 -*-
"""单关卡目标奖励 + 超时满损血 逻辑自检。"""
import sys
sys.path.insert(0, '.')
import combo_train as ct

def chk(cond, msg):
    print('OK  ' if cond else 'FAIL', msg)
    if not cond:
        raise SystemExit(1)

# 1) 单关卡命中：只有鸭子窑配了目标
chk(ct.goal_of({'level': '鸭子窑'}, True) is not None, '鸭子窑命中目标配置')
chk(ct.goal_of({'level': '喷气突袭'}, True) is None, '其它关不命中（单关卡隔离）')
chk(ct.goal_of({'level': '鸭子窑'}, False) is None, '非虚拟模式不启用（向后兼容）')

# 2) 目标血量读取：在场 / 不在场
obs = {'board': [{'id': 9025, 'own': 0, 'hp': 60, 'max_hp': 100},
                 {'id': 9026, 'own': 0, 'hp': 1, 'max_hp': 1}]}
chk(ct._target_hp(obs, 9025) == (60, 100), '窑在场读 (60,100)')
chk(ct._target_hp(obs, 9026) == (1, 1), '陶瓷鸭在场读 (1,1)')
chk(ct._target_hp({'board': []}, 9025) == (0, 1), '窑不在场视为已拆 (0,1)')

# 3) 目标掉血给正梯度：窑 100→60，bonus=7 → +2.8
goal = ct.VIRTUAL_GOALS['鸭子窑']
prev = {'board': [{'id': 9025, 'own': 0, 'hp': 100, 'max_hp': 100}]}
nobs = {'board': [{'id': 9025, 'own': 0, 'hp': 60, 'max_hp': 100}], 'done': False}
rew = ct.virtual_goal_reward(0.0, prev, nobs, 1e6, 527, goal, 10, 120)
chk(abs(rew - 2.8) < 1e-6, '窑掉40血 → +2.8 分（40/100*7）')

# 4) 窑血量不变 → 无加分
nobs2 = {'board': [{'id': 9025, 'own': 0, 'hp': 100, 'max_hp': 100}], 'done': False}
chk(ct.virtual_goal_reward(0.0, prev, nobs2, 1e6, 527, goal, 10, 120) == 0.0,
    '窑血不变不加分')

# 5) 超时满损血：第120步未 done、实际掉血 52/527≈9.9% → 补 -(100-9.9)*0.07
prev2 = {'board': []}
nobs3 = {'board': [], 'done': False, 'hp': 1000000 - 52}
hp0 = 1000000
rew3 = ct.virtual_goal_reward(0.0, prev2, nobs3, hp0, 527, goal, 120, 120)
expect = -(100.0 - 52.0 / 527.0 * 100.0) * ct.VIRTUAL_HP_LOSS_PER_PCT
chk(abs(rew3 - expect) < 1e-6,
    '超时补满损血 ≈ %.2f（已损52/527≈9.9%%补到100%%）' % expect)

# 6) 未超时不补
chk(ct.virtual_goal_reward(0.0, prev2, nobs3, hp0, 527, goal, 119, 120) == 0.0,
    '第119步不触发超时补足')

# 7) 胜利时不补（done=True）
nobs4 = {'board': [], 'done': True, 'result': '胜利', 'hp': 900000}
chk(ct.virtual_goal_reward(0.0, prev2, nobs4, hp0, 527, goal, 120, 120) == 0.0,
    '胜利时不触发超时补足')

# 8) 非配置关 reward 逐字不变
chk(ct.virtual_goal_reward(1.23, prev, nobs, 1e6, 527, None, 120, 120) == 1.23,
    '非配置关 reward 原样返回（逐字兼容）')

# 9) 目标已拆 + 获胜：加分到位、无超时惩罚
prev3 = {'board': [{'id': 9025, 'own': 0, 'hp': 5, 'max_hp': 100}]}
nobs5 = {'board': [], 'done': True, 'result': '胜利', 'hp': 900000}
rew5 = ct.virtual_goal_reward(0.0, prev3, nobs5, hp0, 527, goal, 60, 120)
chk(abs(rew5 - 0.35) < 1e-6, '拆窑获胜：+0.35 分、无超时惩罚')

print('ALL 9 CHECKS PASSED')
