# -*- coding: utf-8 -*-
"""07:45 巡检一次性核对脚本：v19 趋势 / 续训 / env 三件套 / 残留。"""
import csv
import datetime
import glob
import os

SIM = "E:/work/card_rogue/tools/sim"
def P(x):
    return os.path.join(SIM, x)

print("=== v19 趋势 ===")
fp = P("runs/ppo_v19/log.csv")
rows = list(csv.DictReader(open(fp, encoding="utf-8")))
print("rows=%d first_iter=%s last_iter=%s mtime=%s" % (
    len(rows), rows[0]["iter"], rows[-1]["iter"],
    datetime.datetime.fromtimestamp(os.path.getmtime(fp)).strftime("%m-%d %H:%M:%S")))

def avg(sub, key):
    v = [float(r[key]) for r in sub if r.get(key) not in (None, "")]
    return round(sum(v) / len(v), 4) if v else None

for label, sub in (("全段", rows), ("近100", rows[-100:]), ("近20", rows[-20:])):
    print("%s n=%d greedy=%s train=%s greedy_hp=%s steps=%s sample=%s" % (
        label, len(sub), avg(sub, "greedy_winrate"), avg(sub, "train_winrate"),
        avg(sub, "greedy_hp_loss"), avg(sub, "avg_steps"), avg(sub, "sample_winrate")))

print("=== train.log 续训 ===")
tl = P("runs/ppo_v19/train.log")
if os.path.exists(tl):
    txt = open(tl, encoding="utf-8", errors="replace").read()
    hits = [l for l in txt.splitlines() if "续训" in l]
    for l in hits[:5]:
        print(l[:200])
    print("(hits=%d)" % len(hits))
else:
    print("NO train.log")

print("=== env 三件套 ===")
for port in (8791, 8797, 8801, 8802):
    lp = P("runs/_env%d.log" % port)
    if not os.path.exists(lp):
        print(port, "NO LOG")
        continue
    b = open(lp, "rb").read()
    mt = datetime.datetime.fromtimestamp(os.path.getmtime(lp)).strftime("%m-%d %H:%M:%S")
    ok_listen = "监听 成功" in b.decode("utf-8", errors="replace")
    print(port, "bytes=%d mtime=%s listen=%s" % (len(b), mt, ok_listen))

print("=== 局外/守夜残留 ===")
for name in ("runs/ppo_v20/log.csv", "runs/macro_s26/log.csv"):
    print(name, "EXISTS" if os.path.exists(P(name)) else "absent")
ws = glob.glob(P("*watch*")) + glob.glob(P("runs/*watch*"))
print("watch files:", [os.path.basename(x) for x in ws][:10])
