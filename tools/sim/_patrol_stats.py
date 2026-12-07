# -*- coding: utf-8 -*-
"""巡检统计：v14 贪心窗口 + macro 各段全量（只用 log.csv，§11.30 口径）。"""
import csv
import os
import statistics as st
import sys

SIM = os.path.dirname(os.path.abspath(__file__))


def g(r, k):
    v = r.get(k, "")
    return None if v in ("", "None", None) else float(v)


def ppo_windows(rel, width=40, tail=200):
    fp = os.path.join(SIM, "runs", rel, "log.csv")
    rows = list(csv.DictReader(open(fp, encoding="utf-8", errors="replace")))
    print("=== %s 贪心窗口（%d 轮/窗，末 %d 轮）===" % (rel, width, tail))
    print("列:", list(rows[0].keys())[:15])
    start = max(0, len(rows) - tail)
    for lo in range(start, len(rows), width):
        w = rows[lo:lo + width]
        if len(w) < 10:
            continue
        gw = [g(r, "greedy_winrate") for r in w if g(r, "greedy_winrate") is not None]
        tr = [g(r, "train_winrate") for r in w if g(r, "train_winrate") is not None]
        bl = [g(r, "greedy_hp_loss") for r in w if g(r, "greedy_hp_loss") is not None]
        print("%4d-%4d 贪胜=%s 训胜=%s 贪损=%s"
              % (int(w[0]["iter"]), int(w[-1]["iter"]),
                 "%.3f" % st.mean(gw) if gw else "-",
                 "%.3f" % st.mean(tr) if tr else "-",
                 "%.1f" % st.mean(bl) if bl else "-"))


def macro(rel):
    fp = os.path.join(SIM, "runs", rel, "log.csv")
    if not os.path.exists(fp):
        return
    rs = list(csv.DictReader(open(fp, encoding="utf-8", errors="replace")))
    runs = sum(g(r, "runs") or 0 for r in rs)
    ok = sum(g(r, "stage_ok") or 0 for r in rs)
    lay = sum((g(r, "avg_layer") or 0) * (g(r, "runs") or 0) for r in rs) / max(1, runs)
    bw = sum(g(r, "battle_won") or 0 for r in rs)
    bn = sum(g(r, "battle_n") or 0 for r in rs)
    el = [g(r, "hp_loss_elite") for r in rs if g(r, "hp_loss_elite") is not None]
    bl = [g(r, "hp_loss_battle") for r in rs if g(r, "hp_loss_battle") is not None]
    bo = [g(r, "hp_loss_boss") for r in rs if g(r, "hp_loss_boss") is not None]
    cut = sum(g(r, "cut") or 0 for r in rs)
    print("%-9s 轮=%3d 局=%5d 越一层=%5.1f%% 层均=%.3f 战=%5.1f%% 普损=%4.1f "
          "精损=%4.1f B损=%4.1f 删卡=%d"
          % (rel, len(rs), runs, 100 * ok / max(1, runs), lay,
             100 * bw / max(1, bn),
             st.mean(bl) if bl else -1, st.mean(el) if el else -1,
             st.mean(bo) if bo else -1, cut))


if __name__ == "__main__":
    which = sys.argv[1:] or ["ppo_v14", "macro_s22"]
    for rel in which:
        if rel.startswith("ppo_"):
            ppo_windows(rel)
            print()
        else:
            macro(rel)
