import csv

p = 'E:/work/card_rogue/tools/sim/runs/ppo_v19/log.csv'
rows = []
with open(p, encoding='utf-8', errors='replace') as f:
    for row in csv.DictReader(f):
        rows.append(row)

print('data_rows', len(rows), 'first_iter', rows[0]['iter'], 'last_iter', rows[-1]['iter'])

def stat(name, window):
    sub = rows[-window:] if window < len(rows) else rows
    def avg(key):
        vals = []
        for x in sub:
            try:
                vals.append(float(x[key]))
            except (ValueError, KeyError, TypeError):
                pass
        return sum(vals) / len(vals) if vals else float('nan')
    print('%s n=%d greedy=%.4f greedy_hp=%.2f steps=%.2f sec=%.2f sample=%.4f train_win=%.4f' % (
        name, len(sub), avg('greedy_winrate'), avg('greedy_hp_loss'), avg('avg_steps'),
        avg('sec'), avg('sample_winrate'), avg('train_winrate')))

stat('all', len(rows))
for w in (100, 50, 20, 10):
    stat('last%d' % w, w)

# 墙钟：从上一轮快照 10:30:36 / iter 6271 到现在
prev_iter, prev_ts = 6271, 10 * 3600 + 30 * 60 + 36
now_iter, now_ts = int(rows[-1]['iter']), 11 * 3600 + 12 * 60 + 3
print('wall_since_prev: iters=%d sec=%d rate=%.1f s/iter' % (
    now_iter - prev_iter, now_ts - prev_ts, (now_ts - prev_ts) / max(1, now_iter - prev_iter)))
print('remaining_iter=%d  eta_at_23.7s=%.1fmin  eta_at_19s=%.1fmin' % (
    6632 - now_iter, (6632 - now_iter) * 23.7 / 60, (6632 - now_iter) * 19 / 60))
