# -*- coding: utf-8 -*-
"""09:05 巡检一次性统计：v19 趋势 + s26/s28 状态 + 空闲端口列表。"""
import csv
import os
import socket

BASE = r'E:/work/card_rogue/tools/sim/runs'


def stat_rows(name, rows):
    n = len(rows)
    if n == 0:
        return
    def avg(k):
        return sum(float(r[k]) for r in rows) / n
    print('%-8s n=%4d greedy=%.4f greedy_hp=%.2f steps=%.2f sample=%.4f sec=%.2f' % (
        name, n, avg('greedy_winrate'), avg('greedy_hp_loss'),
        avg('avg_steps'), avg('sample_winrate'), avg('sec')))


p = os.path.join(BASE, 'ppo_v19', 'log.csv')
with open(p, encoding='utf-8', newline='') as f:
    rows = list(csv.DictReader(f))
print('=== v19 ===')
print('总数据行 %d 首 iter %s 末 iter %s' % (len(rows), rows[0]['iter'], rows[-1]['iter']))
stat_rows('全段', rows)
stat_rows('近100', rows[-100:])
stat_rows('近20', rows[-20:])
stat_rows('近10', rows[-10:])

print('=== 局外段 ===')
for d in ('macro_s25', 'macro_s26', 'macro_s27', 'macro_s28'):
    p2 = os.path.join(BASE, d, 'log.csv')
    if not os.path.exists(p2):
        print('%s 无 log.csv' % d)
        continue
    with open(p2, encoding='utf-8', errors='replace') as f:
        ls = [x.strip() for x in f if x.strip()]
    print('%s %d 行(含表头) 末行: %s' % (d, len(ls), ls[-1][:180]))
    print('   表头: %s' % ls[0][:180])

print('=== 评估端口占用 (8803~8814) ===')
for port in range(8803, 8815):
    s = socket.socket()
    s.settimeout(0.25)
    try:
        s.connect(('127.0.0.1', port))
        print('  %d OPEN' % port)
    except Exception:
        pass
    finally:
        s.close()
