import csv, os, time, subprocess, glob

SIM = r"E:/work/card_rogue/tools/sim"
now = time.time()

def rowlog(p):
    if not os.path.exists(p):
        return None
    st = os.stat(p)
    return p, st.st_size, st.st_mtime

# ---------- 1. v17 log.csv 分析 ----------
p = os.path.join(SIM, "runs/ppo_v17/log.csv")
rows = list(csv.DictReader(open(p, encoding="utf-8")))
print("== v17 log.csv: %d 数据行, mtime %s, size %dB" % (
    len(rows), time.strftime("%H:%M:%S", time.localtime(os.stat(p).st_mtime)), os.stat(p).st_size))
first, last = rows[0], rows[-1]
print("first: iter=%s greedy=%s hp=%s sec=%s" % (first["iter"], first["greedy_winrate"], first["greedy_hp_loss"], first["sec"]))
print("last : iter=%s greedy=%s hp=%s sample=%s sec=%s" % (
    last["iter"], last["greedy_winrate"], last["greedy_hp_loss"], last["sample_winrate"], last["sec"]))

def stat(sub, label):
    if not sub:
        print("  %-12s (空)" % label); return
    g = sum(float(r["greedy_winrate"]) for r in sub) / len(sub)
    h = sum(float(r["greedy_hp_loss"]) for r in sub) / len(sub)
    s = sum(float(r["sample_winrate"]) for r in sub) / len(sub)
    sh = sum(float(r["sample_hp_loss"]) for r in sub) / len(sub)
    sec = sum(float(r["sec"]) for r in sub) / len(sub)
    print("  %-12s n=%-3d greedy=%.4f hp=%.2f sample=%.4f shp=%.2f sec=%.1f  iter %s-%s" % (
        label, len(sub), g, h, s, sh, sec, sub[0]["iter"], sub[-1]["iter"]))

stat(rows, "全段")
stat(rows[:20], "首20")
stat(rows[-20:], "近20")
stat(rows[-50:], "近50")
stat(rows[-100:], "近100")
print("-- 百轮桶（自段首 3783 起切）")
i = 0
while i < len(rows):
    stat(rows[i:i+100], "桶%d" % (i//100))
    i += 100
# 墙钟速率
iters = int(last["iter"]) - int(first["iter"]) + 1
span = os.stat(p).st_mtime - os.stat(os.path.join(SIM, "runs/ppo_v17/train.log")).st_mtime if os.path.exists(os.path.join(SIM,"runs/ppo_v17/train.log")) else 0
start = os.stat(os.path.join(SIM, "runs/ppo_v17")).st_ctime
print("-- 数据行 %d, 首末迭代 %s->%s" % (len(rows), first["iter"], last["iter"]))

# 用 chain.log 里的启动时刻近似：取目录创建时间
print("-- runs/ppo_v17 目录 mtime %s" % time.strftime("%H:%M:%S", time.localtime(os.stat(os.path.join(SIM,"runs/ppo_v17")).st_mtime)))

# ---------- 2. 题目文件 mtime ----------
print("\n== 题目文件 mtime（v17 env 启动 21:16:27 为界）")
cuts = []
for pat in ["scripts/cards.json", "scripts/game_engine.gd", "scripts/game_levels.gd",
            "scripts/test_engine.gd", "scripts/battle_scene.gd", "tools/sim/decks_g21.json",
            "runs/decks_g21.json", "scripts/ui_theme.gd", "data/cards.json", "cards.json"]:
    fp = os.path.join(r"E:/work/card_rogue", pat)
    if os.path.exists(fp):
        m = os.stat(fp).st_mtime
        flag = "⚠️ 晚于21:16" if m > time.mktime(time.strptime("2026-12-07 21:16:27", "%Y-%m-%d %H:%M:%S")) else "ok"
        print("  %-32s %s %s" % (pat, time.strftime("%m-%d %H:%M:%S", time.localtime(m)), flag))

# ---------- 3. 目录存在性 ----------
print("\n== 目录")
for d in ["ppo_v16", "ppo_v17", "ppo_v18", "macro_s25", "macro_s26"]:
    print("  runs/%-10s %s" % (d, "存在" if os.path.isdir(os.path.join(SIM, "runs", d)) else "无"))

# ---------- 4. env 日志 ----------
print("\n== env 日志")
for port in [8791, 8797, 8801, 8802, 8796, 8798, 8799, 8800, 8805]:
    fp = os.path.join(SIM, "runs/_env%d.log" % port)
    if os.path.exists(fp):
        st = os.stat(fp)
        data = open(fp, "rb").read()
        try:
            txt = data.decode("utf-8", "ignore")
        except Exception:
            txt = ""
        print("  %d: %dB mtime %s 监听成功=%d SCRIPT_ERROR=%d" % (
            port, st.st_size, time.strftime("%H:%M:%S", time.localtime(st.st_mtime)),
            txt.count("监听 成功"), txt.count("SCRIPT ERROR")))
    else:
        print("  %d: 无日志" % port)

# ---------- 5. 快照 ----------
print("\n== ckpt")
for f in ["runs/ppo_v17/last.pt", "runs/ppo_v16/last.pt", "runs/_snap_v16_3782.pt", "runs/_snap_v15_2832.pt"]:
    fp = os.path.join(SIM, f)
    print("  %-28s %s" % (f, ("%.1fMB %s" % (os.stat(fp).st_size/1e6, time.strftime("%m-%d %H:%M", time.localtime(os.stat(fp).st_mtime)))) if os.path.exists(fp) else "无"))
