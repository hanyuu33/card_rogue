# -*- coding: utf-8 -*-
"""虚拟血量范式下的 wave2 13 道分类。
不判负 -> win 恒 0（关卡自毁机制除外），改看 loss（损血%，越低越好）。
分类口径（基于 curve.loss）：
  学会     = 末 loss 较起点降 >= 15pp
  原地     = |末-首| < 5pp 且全程无 >=15pp 下降
  回撤     = 曾降到低点后回升 >= 15pp（末 > 最低 + 15）
  部分推进 = 其余（有改善但 <15pp，或升降交错）
"""
import io, json

B = 'E:/work/card_rogue/tools/sim/runs/'
res = json.load(io.open(B + '_combo_ctx_wave2_vh_30.json', encoding='utf-8'))
pool = json.load(io.open(B + '_combo_ctx_wave2.json', encoding='utf-8'))['runs']

rows = []
for i, (r, e) in enumerate(zip(res['results'], pool)):
    cv = r['curve']
    first, last = cv[0]['loss'], cv[-1]['loss']
    lo = min(c['loss'] for c in cv)
    hi = max(c['loss'] for c in cv)
    drop = first - last
    wfirst, wlast = cv[0]['win'], cv[-1]['win']
    if drop >= 15:
        cat = '学会'
    elif last > lo + 15:
        cat = '回撤'
    elif abs(drop) < 5 and (first - lo) < 15:
        cat = '原地'
    else:
        cat = '部分推进'
    rows.append(dict(i=i, level=r['level'], n=len(e['deck']), tier=e['tier'],
                     judge=e['judge_win'], first=first, last=last, lo=lo, hi=hi,
                     drop=round(drop, 2), wf=wfirst, wl=wlast, cat=cat,
                     curve=[(c['iter'], round(c['loss'], 2)) for c in cv]))

order = {'学会': 0, '部分推进': 1, '回撤': 2, '原地': 3}
rows.sort(key=lambda r: (order[r['cat']], -r['drop']))
print('=== wave2 虚拟血量 13 道分类 ===')
for r in rows:
    print('%-6s %-10s %-8s n=%-3d judge=%.2f  loss %6.2f→%6.2f (低%5.2f 高%5.2f) Δ=%+6.2f win %.2f→%.2f' % (
        r['cat'], r['level'], r['tier'], r['n'], r['judge'],
        r['first'], r['last'], r['lo'], r['hi'], r['drop'], r['wf'], r['wl']))
    print('        curve', r['curve'])
from collections import Counter
print('=== 汇总 ===', dict(Counter(r['cat'] for r in rows)))
print('meta', res['meta'])
