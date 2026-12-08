# -*- coding: utf-8 -*-
"""按补全后的 491 套局外判定，挑一批新低胜率卡组（替换旧 13 套）。
规则：judge_win<0.5、未训过、非彩蛋关、非启示者机制墙；每关最多 3 套，关卡轮转保证多样性。
"""
import io, json, collections

B = 'E:/work/card_rogue/tools/sim/runs/'
pool = json.load(io.open(B + '_pool_s29ctx_d0.json', encoding='utf-8'))['runs']
ver = json.load(io.open(B + '_ctx_verdict_d0.json', encoding='utf-8'))['results']
low = json.load(io.open(B + '_combo_ctx_low.json', encoding='utf-8'))['runs']

trained = {int(r['judge_index']) for r in low}
vi = {int(r['i']): r for r in ver}
EGG = {'恶魔鸭（复仇）'}          # env 无此关
WALL = {'启示者'}                  # enemy_hp_infinite + 击破本体，老范式死信号
TARGET = 13

def winof(vr):
    vd = vr.get('verdict')
    return float(vd.get('win', 0)) if isinstance(vd, dict) else 0.0

def lossof(vr):
    vd = vr.get('verdict')
    return float(vd.get('loss', 0)) if isinstance(vd, dict) else 0.0

byl = collections.defaultdict(list)
for i, p in enumerate(pool):
    if i in trained or p['level'] in EGG or p['level'] in WALL:
        continue
    vr = vi.get(i)
    if not vr:
        continue
    w = winof(vr)
    if w >= 0.5:
        continue
    byl[p['level']].append((i, p, w, lossof(vr)))

for lv in byl:
    byl[lv].sort(key=lambda x: x[2])

# 轮转取：每关第 1 套 -> 第 2 套 -> 第 3 套，保证关卡覆盖
groups = [byl[lv][:3] for lv in sorted(byl)]
sel = []
for k in range(3):
    for g in groups:
        if k < len(g):
            sel.append(g[k])
            if len(sel) >= TARGET:
                break
    if len(sel) >= TARGET:
        break

runs = []
for i, p, w, l in sel:
    e = dict(p)
    e['judge_win'] = round(w, 4)
    e['judge_loss'] = round(l, 4)
    e['judge_index'] = i
    runs.append(e)

meta = dict(source='runs/_pool_s29ctx_d0.json', verdict='runs/_ctx_verdict_d0.json',
            rule='judge_win<0.5, untrained, no egg/wall, <=3 per level, level-roundrobin',
            n=len(runs), exclude_wall=sorted(WALL), exclude_egg=sorted(EGG))
out = dict(meta=meta, runs=runs)
with io.open(B + '_combo_ctx_wave2.json', 'w', encoding='utf-8', newline='\n') as f:
    json.dump(out, f, ensure_ascii=False, indent=1)

print('候选关卡数', len(groups), '| 选中', len(runs))
for e in runs:
    print('  i=%-3d %-10s %-8s n=%-3d judge_win=%.3f judge_loss=%.2f hp=%d/%d' % (
        e['judge_index'], e['level'], e['tier'], len(e['deck']),
        e['judge_win'], e['judge_loss'], e['hp'], e['max_hp']))
print('WROTE runs/_combo_ctx_wave2.json')
