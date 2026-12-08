import csv, os, time, datetime

BASE = os.path.dirname(os.path.abspath(__file__))
RUNS = os.path.join(BASE, "runs")

def stat(path, n=None):
    rows = []
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        r = csv.DictReader(f)
        for row in r:
            rows.append(row)
    if n is not None:
        rows = rows[-n:]
    def avg(k):
        vals = [float(x[k]) for x in rows if x.get(k) not in (None, "", "nan")]
        return sum(vals) / len(vals) if vals else float("nan")
    return {
        "n": len(rows),
        "iter_first": rows[0]["iter"] if rows else "-",
        "iter_last": rows[-1]["iter"] if rows else "-",
        "greedy": avg("greedy_winrate"),
        "greedy_hp": avg("greedy_hp_loss"),
        "avg_steps": avg("avg_steps"),
        "sec": avg("sec"),
        "sample": avg("sample_winrate"),
    }

print("=== ppo_v19 log.csv ===")
p = os.path.join(RUNS, "ppo_v19", "log.csv")
for label, n in [("full", None), ("near100", 100), ("near20", 20), ("near10", 10)]:
    s = stat(p, n)
    print(f"{label:8s} n={s['n']:4d} iter {s['iter_first']}->{s['iter_last']} greedy={s['greedy']:.4f} greedy_hp={s['greedy_hp']:.2f} steps={s['avg_steps']:.2f} sample={s['sample']:.4f} sec={s['sec']:.1f}")

# 续训标记
tl = os.path.join(RUNS, "ppo_v19", "train.log")
print("\n=== train.log 续训标记 ===")
try:
    with open(tl, "r", encoding="utf-8", errors="replace") as f:
        hits = [ln.strip() for ln in f if "续训" in ln or "5683" in ln]
    for h in hits[-5:]:
        print(h[:200])
except Exception as e:
    print("ERR", e)

# env 状态
print("\n=== 战斗 env 日志 ===")
for port in [8791, 8797, 8801, 8802]:
    lp = os.path.join(BASE, f"_env{port}.log")
    if not os.path.exists(lp):
        print(f"{port}: 无日志"); continue
    sz = os.path.getsize(lp)
    mt = datetime.datetime.fromtimestamp(os.path.getmtime(lp)).strftime("%m-%d %H:%M:%S")
    ok = False
    try:
        with open(lp, "rb") as f:
            data = f.read()
        ok = ("监听".encode("utf-8")) in data or ("成功".encode("utf-8")) in data
    except Exception as e:
        print(e)
    print(f"{port}: size={sz} mtime={mt} listen_bytes={ok}")

print("\n=== 局外 env 日志 ===")
for port in [8796, 8798, 8799, 8800]:
    lp = os.path.join(BASE, f"_env{port}.log")
    if not os.path.exists(lp):
        print(f"{port}: 无日志"); continue
    sz = os.path.getsize(lp)
    mt = datetime.datetime.fromtimestamp(os.path.getmtime(lp)).strftime("%m-%d %H:%M:%S")
    print(f"{port}: size={sz} mtime={mt}")

print("\nnow:", datetime.datetime.now().strftime("%m-%d %H:%M:%S"))
