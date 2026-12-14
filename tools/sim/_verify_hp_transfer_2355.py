# -*- coding: utf-8 -*-
"""独立复核 HP 迁移筛查的原始产物（不复用执行器函数）。"""
import json
import math

FL = "runs/_hp_transfer_2355_eval_flags.json"
SIDE = "runs/_hp_transfer_2355_eval_side.jsonl"
SEED0 = 191003
STEP = 104729
N = 200

fl = json.load(open(FL, encoding="utf-8"))
side = [json.loads(x) for x in open(SIDE, encoding="utf-8") if x.strip()]
print("keys=%s  side_lines=%d" % (sorted(fl), len(side)))

idx = {}
for r in side:
    idx.setdefault(r["ckpt"], {})[r["k"]] = r

ok_all = True
for k in ("C", "T", "I"):
    f = fl[k]["flags"]
    g = idx[k]
    c1 = len(f) == N and sum(f) == fl[k]["wins"] and set(f) <= {0, 1}
    c2 = sorted(g) == list(range(N)) and len(g) == N
    c3 = all(g[i]["seed"] == SEED0 + i * STEP and g[i]["kwargs"]["seed"] == g[i]["seed"]
             for i in range(N))
    c4 = all(bool(g[i]["win"]) == bool(f[i]) for i in range(N))
    hp0 = sorted({r["hp0"] for r in g.values()})
    print("%-2s games=%d sum=%d wins=%d hp0=%s seeds_ok=%s flags==side=%s k完整=%s 全合法=%s"
          % (k, len(f), sum(f), fl[k]["wins"], hp0, c3, c4, c2, c1 and c2 and c3 and c4))
    ok_all = ok_all and c1 and c2 and c3 and c4

bad = [i for i in range(N)
       if len({json.dumps(idx[k][i]["kwargs"], sort_keys=True) for k in ("C", "T", "I")}) != 1]
print("同 k 三键 kwargs 不一致的局数 =", len(bad))


def mc(a, b):
    n10 = sum(1 for x, y in zip(a, b) if x == 1 and y == 0)
    n01 = sum(1 for x, y in zip(a, b) if x == 0 and y == 1)
    n = n10 + n01
    k = min(n10, n01)
    p = 1.0 if n == 0 else min(1.0, 2.0 * sum(math.comb(n, i) for i in range(k + 1)) / 2 ** n)
    return n10, n01, p


fC, fT, fI = fl["C"]["flags"], fl["T"]["flags"], fl["I"]["flags"]
for nm, (a, b) in (("T-C", (fT, fC)), ("T-I", (fT, fI)), ("C-I", (fC, fI))):
    n10, n01, p = mc(a, b)
    print("%-4s 前者独胜=%2d 后者独胜=%2d 净胜=%+3d 双侧p=%.4f" % (nm, n10, n01, n10 - n01, p))

net_tc = mc(fT, fC)[0] - mc(fT, fC)[1]
net_ti = mc(fT, fI)[0] - mc(fT, fI)[1]
main_ok = net_tc >= 16 and mc(fT, fC)[2] < 0.05
guard_ok = net_ti >= 10
print("预注册判定：主比较 %s（净胜 %+d/200，门槛≥16 且 p<0.05）；护栏 %s（净胜 %+d/200，门槛≥10）"
      % ("达标" if main_ok else "未达标", net_tc, "达标" if guard_ok else "未达标", net_ti))
print("结论：%s" % ("通过" if (main_ok and guard_ok) else "不通过 → 关闭该迁移假设"))
print("数据完整：%s" % ("是" if ok_all and not bad else "否"))
