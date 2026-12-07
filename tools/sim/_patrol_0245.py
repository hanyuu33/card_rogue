# -*- coding: utf-8 -*-
"""一次性巡检：v18 趋势 + 环境三件套 + 进程面（2026-12-08 02:45 轮）
   相比 _patrol_0205.py 修复 tasklist GBK 解码，并增加 s26/_watch 残留检查与 ETA 推算。"""
import os, csv, subprocess, datetime, glob

BASE = "E:/work/card_rogue/tools/sim"
RUNS = os.path.join(BASE, "runs")
NOW = datetime.datetime.now()


def ts(p):
    return datetime.datetime.fromtimestamp(os.path.getmtime(p)).strftime("%m-%d %H:%M:%S")


def stat(rs, hdr, name):
    vs = []
    for r in rs:
        try:
            vs.append(float(r[hdr[name]]))
        except (ValueError, IndexError):
            pass
    return sum(vs) / len(vs) if vs else None


# ---- 1. v18 log.csv 趋势 ----
p = os.path.join(RUNS, "ppo_v18", "log.csv")
with open(p, "rb") as f:
    raw = f.read().decode("utf-8-sig", errors="replace")
rows = [r for r in csv.reader(raw.splitlines()) if r]
hdr = {h: i for i, h in enumerate(rows[0])}
data = [r for r in rows[1:] if len(r) >= len(rows[0])]
iters = [int(float(r[hdr["iter"]])) for r in data]
print("HDR:", ",".join(rows[0]))
print("LOG rows=%d first=%d last=%d mtime=%s age_sec=%.0f" % (
    len(data), iters[0], iters[-1], ts(p), (NOW - datetime.datetime.fromtimestamp(os.path.getmtime(p))).total_seconds()))
for label, rs in (("FIRST5", data[:5]), ("ALL", data), ("REC100", data[-100:]), ("REC20", data[-20:])):
    print("%-7s n=%4d greedy=%.4f ghp=%5.2f steps=%5.2f sample=%.4f sec=%.2f" % (
        label, len(rs), stat(rs, hdr, "greedy_winrate"), stat(rs, hdr, "greedy_hp_loss"),
        stat(rs, hdr, "avg_steps"), stat(rs, hdr, "sample_winrate"), stat(rs, hdr, "sec")))
buckets = {}
for r in data:
    buckets.setdefault((int(float(r[hdr["iter"]])) - 4733) // 100, []).append(r)
for b in sorted(buckets):
    rs = buckets[b]
    print("BUCKET%d %d-%d n=%3d greedy=%.4f ghp=%5.2f steps=%5.2f" % (
        b, int(float(rs[0][hdr["iter"]])), int(float(rs[-1][hdr["iter"]])), len(rs),
        stat(rs, hdr, "greedy_winrate"), stat(rs, hdr, "greedy_hp_loss"), stat(rs, hdr, "avg_steps")))
# ETA 用墙钟：草稿起点 4733 @01:16:41
start = datetime.datetime.strptime("12-08 01:16:41", "%m-%d %H:%M:%S").replace(year=NOW.year)
elapsed = (NOW - start).total_seconds()
rate = elapsed / (iters[-1] - iters[0] + 1) if iters[-1] > iters[0] else 0
remain = 5682 - iters[-1]
eta = NOW + datetime.timedelta(seconds=remain * rate)
print("ETA: rate=%.2f s/it remain=%d eta=%s" % (rate, remain, eta.strftime("%m-%d %H:%M")))

# ---- 2. train.log 续训确认 ----
tp = os.path.join(RUNS, "ppo_v18", "train.log")
txt = open(tp, "rb").read().decode("utf-8", errors="replace")
for line in txt.splitlines():
    if "续训" in line or "resume" in line.lower():
        print("TRAINLOG:", line.strip()[:180])
print("TRAINLOG tail:", " | ".join(txt.splitlines()[-3:])[:300])

# ---- 3. 环境日志三件套 ----
for port in (8791, 8797, 8801, 8802, 8796, 8798, 8799, 8800, 8805):
    fp = os.path.join(RUNS, "_env%d.log" % port)
    if not os.path.exists(fp):
        print("ENV %d: MISSING" % port)
        continue
    b = open(fp, "rb").read()
    s = b.decode("utf-8", errors="replace")
    listen = s.count("监听 成功") + s.count("监听成功")
    err = s.count("SCRIPT ERROR")
    fuse = s.count("熔断")
    print("ENV %d: %dB mtime=%s listen=%d err=%d fuse=%d" % (port, len(b), ts(fp), listen, err, fuse))

# ---- 4. python 进程（GBK 解码，避免 UnicodeDecodeError） ----
out = subprocess.run(["tasklist", "//FI", "IMAGENAME eq python.exe", "//FO", "CSV"],
                     capture_output=True, text=True, encoding="gbk", errors="replace").stdout
print("PYTHON:", " ; ".join(l.strip() for l in out.splitlines() if "python.exe" in l))

# ---- 5. 局外残留检查 ----
print("S26_DIR:", os.path.isdir(os.path.join(RUNS, "macro_s26")))
print("WATCH_FILES:", [os.path.basename(x) for x in glob.glob(os.path.join(BASE, "_watch*.py"))])

# ---- 6. Godot 启动时间（wmic 可用时） ----
try:
    out = subprocess.run(
        ["wmic", "process", "where", "name='Godot_v4.3-stable_win64_console.exe'",
         "get", "ProcessId,CreationDate", "/format:csv"],
        capture_output=True, text=True, encoding="gbk", errors="replace", timeout=25).stdout
    lines = [l.strip() for l in out.splitlines() if l.strip() and "CreationDate" not in l]
    print("GODOT_START:", " ; ".join(lines[:14]))
except Exception as e:
    print("GODOT_START: wmic unavailable", str(e)[:100])
