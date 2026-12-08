# -*- coding: utf-8 -*-
"""纯逻辑自检：虚拟模式全关超时满损血。不占端口。"""
import sys
sys.path.insert(0, 'E:/work/card_rogue/tools/sim')
import combo_train as ct

ok = [0]
def chk(c, m):
    ok[0] += 1
    print(('  OK ' if c else '  FAIL ') + m)
    assert c, m

print('=== 全关通用超时惩罚自检 ===')
# 1) 启示者（非白名单）在虚拟模式现在也命中
g = ct.goal_of({'level': '启示者'}, True)
chk(g is not None and g.get('timeout_full_loss') is True, '启示者虚拟模式命中超时满损血')
# 2) 任意没见过的关也命中
g2 = ct.goal_of({'level': '某全新关卡'}, True)
chk(g2 is not None and g2.get('timeout_full_loss') is True, '未知关虚拟模式也命中')
# 3) 白名单关特化不丢
g3 = ct.goal_of({'level': '鸭子窑'}, True)
chk(g3.get('target_id') == 9025 and g3.get('goal_bonus') == 7.0 and g3.get('timeout_full_loss'),
    '鸭子窑 target_id/goal_bonus 特化保留')
# 4) 非虚拟模式逐字不变
chk(ct.goal_of({'level': '启示者'}, False) is None, '非虚拟模式启示者返回 None')
chk(ct.goal_of({'level': '鸭子窑'}, False) is None, '非虚拟模式鸭子窑返回 None')

# 5) reward 层：启示者拖满 120 步未胜 → 补足满损血惩罚
goal = ct.goal_of({'level': '启示者'}, True)
hp0, lb = 1000000, 527
prev = {'board': [], 'hp': 999900}
nobs = {'board': [], 'hp': 995000, 'done': False, 'result': None}
rew = ct.virtual_goal_reward(-1.0, prev, nobs, hp0, lb, goal, 120, 120)
cum = (hp0 - nobs['hp']) / lb * 100.0
expect = -1.0 - max(0.0, 100.0 - cum) * ct.VIRTUAL_HP_LOSS_PER_PCT
chk(abs(rew - expect) < 1e-6, '启示者超时 reward 补足满损血 ≈ %.2f' % expect)
# 6) 未超时不罚
rew2 = ct.virtual_goal_reward(-1.0, prev, nobs, hp0, lb, goal, 60, 120)
chk(abs(rew2 - (-1.0)) < 1e-6, '未超时不触发补足')
# 7) 已 done 不罚
nobs3 = dict(nobs, done=True, result='胜利')
rew3 = ct.virtual_goal_reward(-1.0, prev, nobs3, hp0, lb, goal, 120, 120)
chk(abs(rew3 - (-1.0)) < 1e-6, '已胜利不触发补足')

print('=== %d/8 PASS ===' % ok[0])
