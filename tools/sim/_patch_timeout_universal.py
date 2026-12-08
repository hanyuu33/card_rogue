# -*- coding: utf-8 -*-
"""追加式补丁：虚拟血量模式下「拖满回合即高扣血惩罚」从 19 关白名单改为全关通用。
- goal_of(kw, virtual=True) 对任何关卡都返回 dict（至少含 timeout_full_loss=True）；
  命中 VIRTUAL_GOALS 的关叠加其 target_id/goal_bonus 特化，未命中的关用通用默认。
- 四处 loss/reward 已经统一走 `if goal and goal.get("timeout_full_loss") ...`，
  所以只改 goal_of 即可全关生效，一处不改四处。
- 非 --virtual-hp 模式 goal_of 仍返回 None，逐字不变；巡检线不受影响。
"""
import io

P = 'E:/work/card_rogue/tools/sim/combo_train.py'
d = io.open(P, encoding='utf-8', newline='').read()

a = '''def goal_of(kw, virtual):
    return VIRTUAL_GOALS.get(kw.get("level", "")) if virtual else None
'''
b = '''def goal_of(kw, virtual):
    """虚拟模式全关通用：拖满 max_steps 未胜即记满损血（高扣血惩罚）。
    命中 VIRTUAL_GOALS 的关额外叠加 target_id 掉血正梯度；未命中关用通用默认。
    非虚拟模式返回 None，逐字不变。"""
    if not virtual:
        return None
    g = dict(VIRTUAL_GOALS.get(kw.get("level", ""), {}))
    g["timeout_full_loss"] = True   # 全关默认：超时=满损血
    return g
'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(d)
print('PATCHED: 虚拟模式全关超时满损血；非虚拟不变')
