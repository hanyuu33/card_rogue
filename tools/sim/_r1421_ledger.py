"""R1421 P0-1：汇总历史逐 seed 配对结果，估计真实不一致率 q 的分布。

做法：扫描 runs/*/eval_016.json，按「评估 seed 集合」分组，同组内任意两臂做逐 seed 配对，
统计「到过 Boss 战」（rooms.boss.n>0）的 b（仅 A 胜）/ c（仅 B 胜）/ both / neither，
得到 q = (b+c)/n。q 是精确 McNemar 的信息量来源，也是评估预算规划的关键输入。

输出：runs/_r1421_ledger.json + 控制台摘要。
"""
import glob
import itertools
import json
import os
import statistics

METRIC = "boss"


def reached_boss(row):
    rooms = row.get("rooms") or {}
    return int((rooms.get("boss") or {}).get("n", 0)) > 0


def main():
    groups = {}
    for f in glob.glob("runs/*/eval_016.json"):
        try:
            rows = json.load(open(f, encoding="utf-8"))
        except Exception:
            continue
        if len(rows) < 48:
            continue
        seeds = tuple(sorted(int(r["seed"]) for r in rows))
        groups.setdefault(seeds, {})[os.path.dirname(f).replace("\\", "/")] = {
            int(r["seed"]): r for r in rows
        }

    pairs = []
    for seeds, arms in groups.items():
        names = sorted(arms)
        for a, b in itertools.combinations(names, 2):
            ra, rb = arms[a], arms[b]
            shared = sorted(set(ra) & set(rb))
            if len(shared) < 48:
                continue
            nb = nc = both = neither = 0
            for s in shared:
                x, y = reached_boss(ra[s]), reached_boss(rb[s])
                if x and not y:
                    nb += 1
                elif y and not x:
                    nc += 1
                elif x and y:
                    both += 1
                else:
                    neither += 1
            n = len(shared)
            pairs.append(dict(a=a, b=b, n=n, only_a=nb, only_b=nc, both=both,
                              neither=neither, q=(nb + nc) / n,
                              rate_a=(nb + both) / n, rate_b=(nc + both) / n))

    if not pairs:
        print("LEDGER_EMPTY")
        return

    qs = sorted(p["q"] for p in pairs)
    ns = sorted({p["n"] for p in pairs})

    def quant(x):
        i = min(len(qs) - 1, max(0, int(round(x * (len(qs) - 1)))))
        return qs[i]

    summary = dict(
        pairs=len(pairs),
        panels=len(groups),
        panel_sizes=ns,
        q_mean=round(statistics.fmean(qs), 4),
        q_median=round(statistics.median(qs), 4),
        q_p10=round(quant(0.10), 4),
        q_p25=round(quant(0.25), 4),
        q_p75=round(quant(0.75), 4),
        q_p90=round(quant(0.90), 4),
        q_max=round(qs[-1], 4),
        q_min=round(qs[0], 4),
    )
    print("LEDGER", json.dumps(summary, ensure_ascii=False))

    top = sorted(pairs, key=lambda p: -p["q"])[:6]
    print("\n最高不一致率配对：")
    for p in top:
        print(f"  q={p['q']:.3f} n={p['n']} onlyA={p['only_a']} onlyB={p['only_b']} "
              f"rateA={p['rate_a']:.3f} rateB={p['rate_b']:.3f}")
        print(f"    A={p['a']}")
        print(f"    B={p['b']}")

    # 仅看「同名不同剂量/配置」的相邻配对（名字最相近者），更接近真实干预比较
    print("\n分层：按不一致对数排序（前 10）")
    for p in sorted(pairs, key=lambda p: -(p["only_a"] + p["only_b"]))[:10]:
        print(f"  n_d={p['only_a']+p['only_b']:3d} q={p['q']:.3f} n={p['n']} "
              f"| {p['a'].split('/')[-1]} vs {p['b'].split('/')[-1]}")

    os.makedirs("runs", exist_ok=True)
    with open("runs/_r1421_ledger.json", "w", encoding="utf-8") as f:
        json.dump(dict(summary=summary, pairs=pairs), f, ensure_ascii=False, indent=1)
    print("\nWROTE runs/_r1421_ledger.json")


if __name__ == "__main__":
    main()
