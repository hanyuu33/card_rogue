# -*- coding: utf-8 -*-
"""配对比较两份 `_eval_battle_ckpt.py` 输出（同 seed0/levels/games => 同卡组同关卡）。

用法：python tools/sim/_cmp_battle_eval.py runs/base.json runs/sft.json
"""
import json
import sys


def main():
    a, b = sys.argv[1], sys.argv[2]
    da, db = json.load(open(a, encoding="utf-8")), json.load(open(b, encoding="utf-8"))
    ra = {r["tag"]: r for r in da["rows"]}
    rb = {r["tag"]: r for r in db["rows"]}
    tags = sorted(set(ra) & set(rb))
    assert len(tags) == len(ra) == len(rb), "tag 集合不一致"

    def rate(rows, keys):
        w = sum(1 for k in keys if rows[k]["won"])
        return w, len(keys)

    wa, na = rate(ra, tags)
    wb, nb = rate(rb, tags)
    wa_only = sum(1 for k in tags if ra[k]["won"] and not rb[k]["won"])
    wb_only = sum(1 for k in tags if rb[k]["won"] and not ra[k]["won"])
    both = sum(1 for k in tags if ra[k]["won"] and rb[k]["won"])
    print("A win %d/%d (%.2f%%)  B win %d/%d (%.2f%%)  diff=%+.2fpp" % (
        wa, na, 100.0 * wa / na, wb, nb, 100.0 * wb / nb, 100.0 * (wb - wa) / na))
    print("paired: both=%d  A_only=%d  B_only=%d  neither=%d" % (
        both, wa_only, wb_only, na - both - wa_only - wb_only))

    by_lv = {}
    for k in tags:
        lv = ra[k]["level"]
        d = by_lv.setdefault(lv, [0, 0, 0])
        d[0] += 1
        d[1] += 1 if ra[k]["won"] else 0
        d[2] += 1 if rb[k]["won"] else 0
    print("%-22s %4s %8s %8s %8s" % ("level", "n", "A_win", "B_win", "diff_pp"))
    for lv in sorted(by_lv):
        n, x, y = by_lv[lv]
        print("%-22s %4d %8d %8d %+8.1f" % (lv, n, x, y, 100.0 * (y - x) / n))


if __name__ == "__main__":
    main()
