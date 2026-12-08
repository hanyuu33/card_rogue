# -*- coding: utf-8 -*-
"""纯逻辑自检：龟缩关表命中/隔离 + 无目标关 reward 保护 + 权重平均可加载。"""
import os, sys, json, torch
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import combo_train as ct

ok = [0, 0]
def chk(cond, msg):
    ok[0] += 1
    if not cond: ok[1] += 1
    print(('  OK  ' if cond else ' FAIL ') + msg)

# 1) 命中数
chk(len(ct.VIRTUAL_GOALS) == 19, '龟缩关表 19 个（实际 %d）' % len(ct.VIRTUAL_GOALS))
for lv in ('鸭子窑', '巫师的召唤', '弓手与骑士', '计量工坊', '巨炮防线'):
    chk(ct.goal_of({'level': lv}, True) is not None, '%s 命中' % lv)
# 2) 隔离
for lv in ('启示者', '量产铁砧', '废料场', '龙族巢穴', '叛逃机械'):
    chk(ct.goal_of({'level': lv}, True) is None, '%s 不命中（机制墙/硬仗单列）' % lv)
chk(ct.goal_of({'level': '鸭子窑'}, False) is None, '非虚拟模式全关不命中')
# 3) 无目标关 reward 保护（target_id 缺失不应 KeyError）
goal = ct.goal_of({'level': '巫师的召唤'}, True)
prev = {'board': [{'id': 9025, 'own': 0, 'hp': 100, 'max_hp': 100}]}
nobs = {'board': [], 'hp': 900000, 'done': True}
try:
    r = ct.virtual_goal_reward(-1.0, prev, nobs, 1000000, 527, goal, 5, 120)
    chk(abs(r + 1.0) < 1e-9, '无 target_id 关 reward 不报错、不加分（%.3f）' % r)
except Exception as ex:
    chk(False, '无 target_id 关 reward 不报错：%s' % ex)
# 4) 鸭子窑目标加分仍在
goal2 = ct.goal_of({'level': '鸭子窑'}, True)
prev2 = {'board': [{'id': 9025, 'own': 0, 'hp': 100, 'max_hp': 100}]}
nobs2 = {'board': [{'id': 9025, 'own': 0, 'hp': 50, 'max_hp': 100}], 'hp': 999000, 'done': False}
r2 = ct.virtual_goal_reward(0.0, prev2, nobs2, 1000000, 527, goal2, 5, 120)
chk(abs(r2 - 3.5) < 0.01, '鸭子窑拆一半窑 +3.5 分（实际 %.2f）' % r2)
# 5) 超时满损血（无目标关）
nobs3 = {'board': [], 'hp': 995000, 'done': False}
r3 = ct.virtual_goal_reward(0.0, prev, nobs3, 1000000, 527, goal, 120, 120)
expect = -(100 - (5000/527*100)) * ct.VIRTUAL_HP_LOSS_PER_PCT
chk(r3 < expect, '超时满损血补足生效（%.2f < %.2f）' % (r3, expect))
# 6) 权重平均格式可被 PolicySolver 加载
from train_ppo import Policy
m1 = Policy(384, 'v2'); m2 = Policy(384, 'v2')
acc = {k: (m1.state_dict()[k].float() + m2.state_dict()[k].float()) / 2 for k in m1.state_dict()}
sd = {'model': acc, 'iter': 0, 'arch': 'v2', 'hidden': 384, 'level': 'AVG'}
from solver import load_solver
import io as _io, tempfile
_tmp = os.path.join(tempfile.gettempdir(), '_t_avg_solver.pt')
torch.save(sd, _tmp)
try:
    s = load_solver('policy:' + _tmp, device='cpu', greedy=True)
    chk(s.model is not None, '平均权重可被 policy: solver 加载')
finally:
    try: os.remove(_tmp)
    except OSError: pass

print('\n自检 %d/%d 通过' % (ok[0] - ok[1], ok[0]))
sys.exit(1 if ok[1] else 0)
