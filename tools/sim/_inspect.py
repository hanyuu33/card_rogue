"""巡检读数：全部指标从 log.csv 全量算（§11.30 口径），不看 12 局 eval 抽样。

  ppo_v13  : greedy_winrate / sample_winrate / 掉血 的分段趋势（每 20 轮一档）
  macro_s18: stage_ok/runs（越过第 1 层比例）、avg_layer 加权、战斗胜率、三类掉血

用法：python _inspect.py [--run ppo_v13] [--win 20]
"""

import argparse
import csv
import os

SIM = os.path.dirname(os.path.abspath(__file__))


def load(rel):
    fp = os.path.join(SIM, "runs", rel, "log.csv")
    rows = []
    with open(fp, encoding="utf-8", errors="replace") as f:
        for r in csv.DictReader(f):
            rows.append(r)
    return rows


def fnum(r, k, d=None):
    v = r.get(k, "")
    if v in ("", "None", None):
        return d
    try:
        return float(v)
    except ValueError:
        return d


def win_table(rows, win, cols):
    out = []
    i = 0
    while i < len(rows):
        seg = rows[i:i + win]
        it0, it1 = int(seg[0]["iter"]), int(seg[-1]["iter"])
        line = [it0, it1, len(seg)]
        for k, mode in cols:
            vals = [v for v in (fnum(r, k) for r in seg) if v is not None]
            if not vals:
                line.append(None)
            elif mode == "mean":
                line.append(sum(vals) / len(vals))
            else:
                line.append(sum(vals))
        out.append(line)
        i += win
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--win", type=int, default=20)
    args = ap.parse_args()

    # ── 战斗 ──
    rows = load("ppo_v13")
    secs = sum(fnum(r, "sec", 0.0) for r in rows)
    print("=== ppo_v13 ===")
    print("行数 %d  迭代 %s→%s  累计训练耗时 %.1f 分钟"
          % (len(rows), rows[0]["iter"], rows[-1]["iter"], secs / 60.0))
    print("%5s %5s %4s %8s %8s %8s %8s %8s" % ("it0", "it1", "n", "训练胜",
                                               "贪心胜", "采样胜", "贪损", "训练掉血"))
    for ln in win_table(rows, args.win,
                        [("train_winrate", "mean"), ("greedy_winrate", "mean"),
                         ("sample_winrate", "mean"), ("greedy_hp_loss", "mean"),
                         ("train_hp_loss", "mean")]):
        i0, i1, n = ln[0], ln[1], ln[2]
        g, s, t = ln[4], ln[5], ln[3]
        gl, tl = ln[6], ln[7]
        print("%5d %5d %4d %7.1f%% %7.1f%% %7.1f%% %8.1f %8.1f"
              % (i0, i1, n, 100 * t, 100 * g, 100 * s, gl, tl))
    best = max(rows, key=lambda r: fnum(r, "greedy_winrate", 0))
    print("贪心最高：迭代 %s  %s  掉血 %s"
          % (best["iter"], best["greedy_winrate"], best["greedy_hp_loss"]))
    tail = rows[-5:]
    print("末 5 轮贪心胜：%s" % " ".join(r["greedy_winrate"] for r in tail))

    # ── 局外 ──
    rows = load("macro_s18")
    secs = sum(fnum(r, "sec", 0.0) for r in rows)
    print("\n=== macro_s18 ===")
    print("行数 %d  迭代 %s→%s  累计训练耗时 %.1f 分钟"
          % (len(rows), rows[0]["iter"], rows[-1]["iter"], secs / 60.0))
    print("%5s %5s %5s %6s %8s %9s %7s %7s %7s"
          % ("it0", "it1", "局", "stage", "越一层", "层均(加权)", "战斗胜",
             "普损", "精损"))
    for ln in win_table(rows, args.win,
                        [("runs", "sum"), ("stage_ok", "sum"),
                         ("avg_layer", "mean"), ("battle_won", "sum"),
                         ("battle_n", "sum"), ("hp_loss_battle", "mean"),
                         ("hp_loss_elite", "mean")]):
        i0, i1, n = ln[0], ln[1], ln[2]
        runs, s_ok, lay, bw, bn, pl, el = ln[3], ln[4], ln[5], ln[6], ln[7], ln[8], ln[9]
        print("%5d %5d %5d %6d %7.1f%% %8.2f %6.1f%% %7s %7s"
              % (i0, i1, runs, s_ok, 100.0 * s_ok / max(1, runs), lay,
                 100.0 * bw / max(1, bn), "%s" % (round(pl, 1) if pl else "-"),
                 "%s" % (round(el, 1) if el else "-")))
    tot_runs = sum(fnum(r, "runs", 0) for r in rows)
    tot_ok = sum(fnum(r, "stage_ok", 0) for r in rows)
    lay_w = sum(fnum(r, "avg_layer", 0) * fnum(r, "runs", 0) for r in rows) / max(1, tot_runs)
    print("全量：%d 局  越一层 %d (%.1f%%)  层均 %.2f  通关 %d"
          % (tot_runs, tot_ok, 100.0 * tot_ok / max(1, tot_runs), lay_w,
             sum(fnum(r, "clear", 0) for r in rows)))


if __name__ == "__main__":
    main()
