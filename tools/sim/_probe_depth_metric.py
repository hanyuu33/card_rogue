# -*- coding: utf-8 -*-
"""深度/严重度型配对指标的检出力（纯离线、只读、可复跑）。

背景
----
12-12 的「高事件率候选指标」筛选只测了 10 个 **二值** 指标，结论是换二值指标救不活
阴性（事件率高 ≠ 分歧多）。但整局评估记录除了 boss_visited 这类二值外，还带
**有序/连续** 的推进量：战斗胜场数 sum(rooms[*].won)、进场战数 sum(rooms[*].n)、
到达层数 layer、局外决策数 decisions、战斗动作数 battle_actions、信物 keys。

问题：在同样 288 对规模的五组历史实验上，这些「深度指标」的配对噪声 s 是否显著
小于主判定「到过 Boss」？若把 MDE80 用「每单位深度折算多少 pp 到达率」换算到同一把尺，
是否比现主判定更灵敏（更适合当训练先导指标）？历史五组干预里有哪组在深度上其实有
可检出效应（此前只看二值主判定可能漏掉）？

方法（口径完全沿用 _audit_resolution_mde.py / _probe_highrate_metric.py）
--------------------------------------------------------------------
- 五个实验的配对块逐条复用 `_probe_highrate_metric.experiment_blocks()`（同一批
  run 目录、同一 checkpoint/面板/seed 集）；不新增任何数据。
- 每个指标按 (block, seed) 配对 d = trt - ctrl；mean(d)、s=样本标准差(ddof=1)、
  CI95 半宽 = 1.96*s/sqrt(n)、MDE80 = 2.80*s/sqrt(n)。
- 换算到 pp：在五组实验的**对照臂**局面上做 OLS  boss_visited ~ a + b*metric，
  斜率 b 表示「该深度指标 +1 单位对应的到过 Boss 概率增量」；于是
  `MDE80_pp_eq = MDE80_metric * b * 100`。这是把深度尺子换算成主判定尺子的
  一阶近似（不是因果斜率，只用于比较分辨率）。
- 自检：把二值 boss_visited 用同一配对引擎重算，输出应与
  `_probe_highrate_metric.py` 的「到过Boss」五行一致（无参数、无随机）。

用法：python -I -B -S _probe_depth_metric.py
"""
from __future__ import annotations

import json
import math
from pathlib import Path

RUNS = Path(__file__).resolve().parent / "runs"


# ---------- 数据 / 配对块（对齐 _probe_highrate_metric.py） ----------
def load(path: Path):
    rows = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(rows, list) or not rows:
        raise ValueError(f"{path}: empty")
    return rows


def manifest(path: Path):
    specs = json.loads(path.read_text(encoding="utf-8"))
    return {sp["name"]: sp for sp in specs}


def experiment_blocks():
    d1 = []
    for seed, panels in (("s121011", ("es55000", "es55001", "es55002")),
                         ("s121012", ("es55000",))):
        for p in panels:
            d1.append((RUNS / f"deck_aux_C_{seed}_{p}",
                       RUNS / f"deck_aux_M_{seed}_{p}", "eval_016.json", None,
                       f"方案C {seed} {p}"))
    yield "①方案C 真实卡组", d1

    d2 = []
    for seed in ("s121011", "s121012"):
        mf = manifest(RUNS / f"_dose_manifest_{seed}.json")
        for name, sp in mf.items():
            d2.append((RUNS / sp["control"], RUNS / sp["mixed"], "eval_000.json", sp["seeds"],
                       f"预算 {seed} {name}"))
    yield "②预算 16→32", d2

    d3 = []
    for seed in ("s121011", "s121012"):
        mf = manifest(RUNS / f"_pool_manifest_{seed}.json")
        for name, sp in mf.items():
            d3.append((RUNS / sp["control"], RUNS / sp["mixed"], "eval_000.json", sp["seeds"],
                       f"补池 {seed} {name}"))
    yield "③补池 原vs补", d3

    d4 = []
    for seed in ("s121021", "s121022"):
        for p in ("es55014", "es55015", "es55016"):
            d4.append((RUNS / f"macro_a_v1/{seed}_control_{p}",
                       RUNS / f"macro_a_v1/{seed}_update_{p}", "eval_000.json", None,
                       f"macro {seed} {p}"))
    yield "④macro 冻vs更", d4

    d5 = []
    for seed in ("s121031", "s121032"):
        for p in ("es55018", "es55019", "es55020"):
            d5.append((RUNS / f"cogrowth_v1/{seed}_control_{p}",
                       RUNS / f"cogrowth_v1/{seed}_mixed_{p}", "eval_000.json", None,
                       f"共成长 {seed} {p}"))
    yield "⑤共成长 冻vs解冻", d5


# ---------- 指标 ----------
def _rooms(g):
    r = g.get("rooms")
    return r if isinstance(r, dict) else {}


def m_boss_visited(g):
    b = _rooms(g).get("boss")
    return 1.0 if (b and b.get("n", 0) > 0) else 0.0


def m_won_battles(g):      # 胜场数（普通/精英/Boss 各算 1）
    return float(sum(int(v.get("won", 0) or 0) for v in _rooms(g).values()))


def m_entered_battles(g):  # 进场战数
    return float(sum(int(v.get("n", 0) or 0) for v in _rooms(g).values()))


def m_weighted_wins(g):    # 加权推进分：普通胜 1 / 精英胜 2 / Boss 胜 3
    w = {"battle": 1, "elite": 2, "boss": 3}
    return float(sum(w.get(k, 1) * int(v.get("won", 0) or 0) for k, v in _rooms(g).items()))


def m_layer(g):
    return float(int(g.get("layer", 0)))


def m_keys(g):
    return float(int(g.get("keys", 0)))


def m_decisions(g):
    return float(int(g.get("decisions", 0)))


def m_battle_actions(g):
    return float(int(g.get("battle_actions", 0)))


def m_loss_total(g):
    """每战掉血合计（败场 loss 含致死那场；胜场 loss 为掉的血）。"""
    return float(sum(int(v.get("loss", 0) or 0) for v in _rooms(g).values()))


METRICS = [
    ("到过Boss(主判定,二值)", m_boss_visited),
    ("胜场数 won_battles", m_won_battles),
    ("进场战数 entered", m_entered_battles),
    ("加权胜分 w_wins", m_weighted_wins),
    ("到达层数 layer", m_layer),
    ("信物 keys", m_keys),
    ("决策数 decisions", m_decisions),
    ("战斗动作 battle_acts", m_battle_actions),
]


# ---------- 统计 ----------
def paired_blocks(blocks, metric):
    """返回 [(label, keys, diff_vals, ctrl_vals, trt_vals, objs_c, objs_t)]。"""
    out = []
    for cd, td, fname, sf, label in blocks:
        c = load(cd / fname)
        t = load(td / fname)
        cm = {g["seed"]: g for g in c}
        tm = {g["seed"]: g for g in t}
        keys = sorted(set(cm) & set(tm)) if sf is None else sorted(set(sf))
        miss = set(keys) - (set(cm) & set(tm))
        if miss:
            raise ValueError(f"missing paired seeds {sorted(miss)[:5]} in {cd.name}")
        ds = [metric(tm[k]) - metric(cm[k]) for k in keys]
        out.append((label, keys, ds,
                    [metric(cm[k]) for k in keys], [metric(tm[k]) for k in keys],
                    [cm[k] for k in keys], [tm[k] for k in keys]))
    return out


def summarize(ds):
    n = len(ds)
    if n == 0:
        return None
    mean = sum(ds) / n
    var = sum((x - mean) ** 2 for x in ds) / (n - 1) if n > 1 else 0.0
    s = math.sqrt(max(var, 0.0))
    half = 1.96 * s / math.sqrt(n)
    mde = 2.80 * s / math.sqrt(n)
    return dict(n=n, mean=mean, s=s, half=half, mde=mde)


def ols_slope(xs, ys):
    n = len(xs)
    mx = sum(xs) / n
    my = sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    sxy = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    b = sxy / sxx if sxx > 0 else 0.0
    a = my - b * mx
    ss_tot = sum((y - my) ** 2 for y in ys)
    ss_res = sum((y - (a + b * x)) ** 2 for x, y in zip(xs, ys))
    r2 = 1 - ss_res / ss_tot if ss_tot > 0 else 1.0
    return a, b, r2


def main():
    exps = list(experiment_blocks())
    print("深度型配对指标检出力 = 同五组历史实验、同配对块，比较连续/有序指标的 MDE")
    print("MDE80=2.80*s/sqrt(n)（指标原单位）；MDE80_pp_eq=MDE80*slope*100（按对照臂 OLS 折算到到过Boss pp）")
    print()

    # 0. 口径自检：二值主判定与 _probe_highrate_metric 的五行一致
    selfcheck = []
    for exp_name, blocks in exps:
        ds = []
        for label, keys, d, *_ in paired_blocks(blocks, m_boss_visited):
            ds.extend(d)
        st = summarize(ds)
        oC = sum(1 for x in ds if x == -1)
        oM = sum(1 for x in ds if x == 1)
        selfcheck.append((exp_name, st["n"], oC, oM, st["mean"] * 100, st["s"], st["mde"] * 100))
    print("--- 口径自检：二值主判定配对复算（onlyC/M 应与 _probe_highrate_metric 同） ---")
    for name, n, oC, oM, diff, s, mde in selfcheck:
        print(f"  {name:<18} n={n:>4} onlyC/M={oC:>3}/{oM:<3} 差={diff:+6.2f}pp s={s:.4f} MDE80={mde:5.2f}pp")
    # 硬断言防止读错文件：总配对数与五实验构成（288+576+576+576+672? -> 实测见下行）
    assert sum(r[1] for r in selfcheck) == 2688, "total paired seeds must be 2688"
    print(f"  [自检] 总配对 {sum(r[1] for r in selfcheck)} 对（应 2688）")
    print()

    # 1. 换算斜率（在对照臂局面上 OLS）
    slopes = {}
    pooled_x, pooled_y = [], []
    print("--- 换算斜率：对照臂局面上 OLS  boss_visited ~ a + b*metric ---")
    for name, metric in METRICS:
        if metric is m_boss_visited:
            continue
        xs, ys = [], []
        for exp_name, blocks in exps:
            for label, keys, ds, cv, tv, oc, ot in paired_blocks(blocks, metric):
                xs.extend(cv)
                ys.extend(float(m_boss_visited(g)) for g in oc)
        a, b, r2 = ols_slope(xs, ys)
        slopes[name] = b
        pooled_x.extend(xs)
        pooled_y.extend(ys)
        print(f"  {name:<22} slope={b*100:+6.2f} pp/单位  R2={r2:.3f}  (对照臂局面 n={len(xs)})")
    print()

    # 2. 每实验 × 每指标
    table = {}  # name -> list of rows per experiment
    grand = {}
    for exp_name, blocks in exps:
        rows = []
        for name, metric in METRICS:
            ds = []
            for label, keys, dd, *_ in paired_blocks(blocks, metric):
                ds.extend(dd)
            st = summarize(ds)
            rows.append((name, st))
            g = grand.setdefault(name, [])
            g.extend(ds)
        table[exp_name] = rows

    print("=" * 122)
    print("【逐实验】差=trt-ctrl（指标原单位），括号为 MDE80；* 表示 |差| ≥ MDE80（单实验刚够 80% 功效）")
    hdr = "  ".join(f"{i}" for i in range(1, len(METRICS) + 1))
    print(f"  列序: " + " | ".join(f"{i}={n}" for i, (n, _) in enumerate(METRICS, 1)))
    print()
    for exp_name, rows in table.items():
        parts = []
        for name, st in rows:
            flag = "*" if (name != METRICS[0][0] and abs(st["mean"]) >= st["mde"]) else " "
            parts.append(f"{st['mean']:+.3f}({st['mde']:.3f}){flag}")
        print(f"{exp_name:<18}" + " ".join(f"{p:>22}" for p in parts))
    print()

    # 3. 跨五实验汇总：原单位 MDE + 折算 pp
    print("=" * 122)
    print("【跨五实验合计 2688 对】按 MDE80_pp_eq 升序（越小越灵敏；主判定自身作基准）")
    print(f"{'指标':<24}{'n':>6}{'均值C':>9}{'差(原单位)':>12}{'s':>8}{'CI半':>9}{'MDE80':>9}{'slope pp/单位':>13}{'MDE80 pp_eq':>12}{'N±1pp_eq':>10}")
    ranked = []
    base_st = summarize(grand[METRICS[0][0]])
    for name, metric in METRICS:
        st = summarize(grand[name])
        is_base = metric is m_boss_visited
        b = 1.0 if is_base else slopes[name]
        mde_pp = (st["mde"] if is_base else st["mde"] * b) * 100
        ci_pp = (st["half"] if is_base else st["half"] * b) * 100
        diff_pp = (st["mean"] if is_base else st["mean"] * b) * 100
        ctrl_x = []
        for exp_name, blocks in exps:
            for label, keys, ds, cv, tv, oc, ot in paired_blocks(blocks, metric):
                ctrl_x.extend(cv)
        n1 = math.ceil((1.96 * b * st["s"] / 0.01) ** 2) if st["s"] > 0 else 0
        mean_c = sum(ctrl_x) / len(ctrl_x)
        ranked.append((mde_pp, name, is_base, st, b, mean_c, ci_pp, diff_pp, n1))
    for mde_pp, name, is_base, st, b, mean_c, ci_pp, diff_pp, n1 in sorted(ranked):
        tag = "  <-- 主判定" if is_base else ("" if name != "到达层数 layer" else "  (非单调,见 §注)")
        print(f"{name:<24}{st['n']:>6}{mean_c:>9.3f}{st['mean']:>+12.4f}{st['s']:>8.3f}"
              f"{st['half']:>9.4f}{st['mde']:>9.4f}{b*100:>+13.2f}{mde_pp:>12.2f}{n1:>10}{tag}")
    print()

    # 4. 方向一致性：折算 pp_eq 的逐实验点差符号
    print("=" * 122)
    print("【逐实验折算效应（pp_eq，trt-ctrl 点估计）】正值=处理臂利，看跨实验是否同向")
    for name, metric in METRICS:
        is_base = metric is m_boss_visited
        b = 1.0 if is_base else slopes[name]
        vals = []
        for exp_name, blocks in exps:
            ds = []
            for label, keys, dd, *_ in paired_blocks(blocks, metric):
                ds.extend(dd)
            vals.append(summarize(ds)["mean"] * b * 100)
        same = sum(1 for v in vals if v > 0)
        print(f"  {name:<24} " + " ".join(f"{v:+6.2f}" for v in vals) + f"   正:{same}/5")
    print()

    # 5. 校准表：胜场数 -> 到过Boss概率（对照臂）
    print("=" * 122)
    print("【校准】对照臂 胜场数 k -> 到过Boss 概率（五实验合计，诊断用）")
    byk = {}
    for exp_name, blocks in exps:
        for label, keys, dd, cv, tv, oc, ot in paired_blocks(blocks, m_won_battles):
            for g in oc:
                k = int(round(m_won_battles(g)))
                byk.setdefault(k, [0, 0])
                byk[k][0] += 1
                byk[k][1] += int(m_boss_visited(g))
    for k in sorted(byk):
        cnt, hit = byk[k]
        if cnt >= 15:
            print(f"  胜场 k={k:>2}: n={cnt:>5}  到过Boss={hit/cnt*100:6.2f}%")
    print()


if __name__ == "__main__":
    main()
