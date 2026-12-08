"""一次性脚本：按冻结 v19/best 判定口径给 13 道低胜率战斗训练 curve 分类。

分类优先级：学会 -> 原地 -> 回撤 -> 部分推进
  学会：起点<0.3 且 末>=0.8
  原地：峰<0.3
  回撤：峰-末>=0.15
  部分推进：其余
"""
import json

BASE = 'E:/work/card_rogue/tools/sim/runs/'
low = json.load(open(BASE + '_combo_ctx_low.json', encoding='utf-8'))
res = json.load(open(BASE + '_combo_ctx_low_30.json', encoding='utf-8'))


def judge_of(r):
    for k in ('judge_win', 'win', 'judge', 'judge_winrate'):
        if k in r:
            return r[k]
    return None


def card_sig(r):
    d = r.get('deck') or r.get('deck_cards') or []
    return tuple(int(x) if isinstance(x, (int, float)) else int(x.get('id', -1)) for x in d)


judge = {}
for r in low.get('runs', []):
    judge[(r.get('level'), card_sig(r))] = r

low_runs = low.get('runs', [])
res_list = res.get('results', [])
assert len(low_runs) == len(res_list)
for i, (a, b) in enumerate(zip(low_runs, res_list)):
    assert a.get('level') == b.get('level'), 'level mismatch at %d' % i
    assert len(a.get('deck') or []) == b.get('deck_n'), 'deck_n mismatch at %d' % i

print('LOW_RUN0_KEYS:', list(low.get('runs', [{}])[0]))
print('LOW_RUN0_JUDGE:', judge_of(low.get('runs', [{}])[0]))
print('COUNT low=%d res=%d' % (len(low.get('runs', [])), len(res.get('results', []))))
print()

rows = []
for ri, r in enumerate(res.get('results', [])):
    c = r['curve']
    start = c[0]['win']
    peak = max(x['win'] for x in c)
    end = c[-1]['win']
    loss_end = c[-1]['loss']
    gap = peak - end
    if start < 0.3 and end >= 0.8:
        cat = '学会'
    elif peak < 0.3:
        cat = '原地'
    elif gap >= 0.15:
        cat = '回撤'
    else:
        cat = '部分推进'
    j = low_runs[ri]
    jwin = judge_of(j)
    rows.append(dict(level=r['level'], deck_n=r.get('deck_n'), hp=r.get('hp'),
                     max_hp=r.get('max_hp'), jwin=jwin, start=start, peak=peak,
                     end=end, gap=gap, loss=loss_end, cat=cat,
                     matched=j is not None, secs=r.get('secs')))

print('| 关卡 | 张数 | judge_win | 起点 | 峰值 | 末次 | 峰末差 | 末掉血% | 分类 |')
print('|---|---:|---:|---:|---:|---:|---:|---:|---|')
for x in rows:
    print('| %s | %s | %s | %.2f | %.2f | %.2f | %.2f | %.2f | %s |' % (
        x['level'], x['deck_n'], x['jwin'], x['start'], x['peak'], x['end'],
        x['gap'], x['loss'], x['cat']))
print()
print('MATCHED: %d/%d' % (sum(1 for x in rows if x['matched']), len(rows)))
for cat in ('学会', '原地', '回撤', '部分推进'):
    names = [x['level'] for x in rows if x['cat'] == cat]
    print('%s (%d): %s' % (cat, len(names), '、'.join(names)))
print()
print('启示者细项:')
for x in rows:
    if x['level'] == '启示者':
        print('  deck_n=%s judge=%s start=%.2f peak=%.2f end=%.2f loss=%.2f cat=%s' % (
            x['deck_n'], x['jwin'], x['start'], x['peak'], x['end'], x['loss'], x['cat']))
