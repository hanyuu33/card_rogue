import csv, os, subprocess, datetime

BASE = r'E:/work/card_rogue/tools/sim/runs'

def load(name):
    with open(os.path.join(BASE, name, 'log.csv'), newline='') as f:
        rows = list(csv.reader(f))
    h = rows[0]
    idx = {k: i for i, k in enumerate(h)}
    gi, hi, si = idx['greedy_winrate'], idx['greedy_hp_loss'], idx['avg_steps']
    data = []
    for r in rows[1:]:
        if len(r) > gi:
            try:
                data.append((int(r[0]), float(r[gi]), float(r[hi]), float(r[si])))
            except ValueError:
                pass
    return rows, data

def stat(tag, seg):
    if not seg:
        print(tag, 'EMPTY')
        return
    n = len(seg)
    print('%-10s n=%4d  iter %d..%d  g=%.4f  hp=%.2f  step=%.2f' % (
        tag, n, seg[0][0], seg[-1][0],
        sum(x[1] for x in seg)/n, sum(x[2] for x in seg)/n, sum(x[3] for x in seg)/n))

for name in ('ppo_v18', 'ppo_v17'):
    rows, data = load(name)
    print('=== %s header: %s' % (name, rows[0]))
    print('--- first 5 rows ---')
    for r in rows[1:6]:
        print(','.join(r))
    print('--- last row ---')
    print(','.join(rows[-1]))
    stat(name+' all', data)
    stat('  first5', data[:5])
    stat('  last20', data[-20:])
    stat('  last100', data[-100:])
    if name == 'ppo_v17':
        stat('  tail500', data[-500:])

print('=== env logs ===')
for p in ('8791', '8797', '8801', '8802'):
    f = os.path.join(BASE, '_env%s.log' % p)
    if not os.path.exists(f):
        print('env%s MISSING' % p)
        continue
    b = open(f, 'rb').read()
    txt = b.decode('gbk', 'ignore')
    mt = datetime.datetime.fromtimestamp(os.path.getmtime(f)).strftime('%m-%d %H:%M:%S')
    print('env%s %dB mtime=%s listen=%d ERR=%d' % (
        p, len(b), mt, txt.count('监听 成功'), txt.count('SCRIPT ERROR')))

print('=== train.log head (v18) ===')
t = os.path.join(BASE, 'ppo_v18', 'train.log')
if os.path.exists(t):
    tb = open(t, 'rb').read()
    print('train.log %dB' % len(tb))
    print(tb[:1500].decode('utf-8', 'ignore'))
else:
    print('no train.log')
