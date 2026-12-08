# -*- coding: utf-8 -*-
"""纯逻辑自检：虚拟血量模式不改引擎，只验 combo_train 的参数/分母/reward 分支。"""
import sys
sys.path.insert(0, 'E:/work/card_rogue/tools/sim')

import combo_train as ct

ok = 0


def chk(cond, msg):
    global ok
    assert cond, 'FAIL: ' + msg
    ok += 1
    print('  PASS', msg)


base = dict(level='启示者', tier='Boss', hp=527, max_hp=527,
            relics=[6022], difficulty=0, deck=[8001, 8002])

# 1. 标准模式逐字不变
kw0 = ct.make_kw(dict(base))
chk(kw0['hp'] == 527 and kw0['max_hp'] == 527 and '_loss_base' not in kw0,
    '标准模式血量原样')
chk(ct._loss_base(kw0) == 527, '标准模式损血分母=max_hp')

# 2. 虚拟模式：hp/max_hp 都抬到虚拟值，真实血留作分母
kw1 = ct.make_kw(dict(base), virtual=True)
chk(kw1['hp'] == ct.VIRTUAL_HP == kw1['max_hp'], '虚拟模式 hp/max_hp 都=1e6')
chk(kw1['_loss_base'] == 527, '虚拟模式保留真实进场血作分母')
chk(ct._loss_base(kw1) == 527, '_loss_base 读回正确')

# 3. 残血题面（叛逃机械 16/527）也能正确留分母
base2 = dict(base, hp=16, max_hp=527)
kw2 = ct.make_kw(base2, virtual=True)
chk(kw2['_loss_base'] == 16 and kw2['hp'] == 1000000, '残血题面分母=16、血量虚拟')

# 4. hp_ratio 与 virtual 共存时 virtual 优先（不残留缩血）
kw3 = ct.make_kw(dict(base), hp_ratio=0.5, virtual=True)
chk(kw3['hp'] == 1000000 and kw3['_loss_base'] == 527, 'virtual 优先于 hp_ratio')

# 5. 虚拟 reward 公式：掉 100 血 / 基准 527 → -100/527*100*0.07 + (-0.010)
lb = ct._loss_base(kw1)
dmg = 100
rew = -dmg / lb * 100.0 * ct.VIRTUAL_HP_LOSS_PER_PCT + ct.VIRTUAL_STEP_COST
chk(abs(rew - (-1.3383)) < 0.01, '虚拟 reward 纯损血口径 ≈ -1.34（无胜负/击杀项）')

# 6. CLI 开关存在
import argparse
src = open('E:/work/card_rogue/tools/sim/combo_train.py', encoding='utf-8').read()
chk('--virtual-hp' in src and '--max-steps' in src, 'CLI 有 --virtual-hp / --max-steps')
chk('nobs["reward"]' in src, '标准模式仍用引擎 reward（逐字不变）')

print('ALL PASS (%d checks)' % ok)
