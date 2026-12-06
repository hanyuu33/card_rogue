"""把卡组池里的每套牌「削薄」到固定张数，用来验证「卡组太胖是否拖累胜率」。

用法：
    python trim_decks.py --src runs/decks_macro_s15.json --out runs/decks_thin20.json --keep 20

为什么要这个对照
----------------
局外策略在 20 局里买卡 71 次、抓牌 187 张，牌堆从 17 张滚到 26~50 张。
胖子卡组的问题是**抽到关键牌的频率被摊薄**（每回合只抽固定张数），
而这类代价在「一局能不能赢」上体现得很晚，训练信号里几乎看不见。
所以先做**同一批牌、只改张数**的对照：胜率若明显上升，说明该往
「鼓励删卡 / 抑制乱买」的方向调，而不是继续调卡种偏好。

削薄规则（可复现、不看胜负）
--------------------------
按卡牌「静态价值」排序：盟友/工事用 power + health/4，
技能/效果/场地用正则从 effect_text 折出的伤害/治疗（同 `macro_encode.card_db`）。
保留前 `--keep` 张。**不重排顺序**（保留原卡组顺序，避免引入额外变量）。

⚠️ 只用于对照评测，别拿削薄后的池子去训练 —— 那不是策略自己攒出来的牌。
"""
import argparse
import json
import os

import macro_encode as M


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="runs/decks_macro_s15.json")
    ap.add_argument("--out", default="runs/decks_thin.json")
    ap.add_argument("--keep", type=int, default=20)
    args = ap.parse_args()

    db = M.card_db()
    d = load(args.src)
    runs = d["runs"] if isinstance(d, dict) else d

    def value(cid):
        m = db.get(int(cid))
        if not m:
            return 0.0
        if m["kind"] in ("盟友", "工事"):
            return m["pow"] + m["hp"] / 4.0
        return m["dmg"] * 1.0 + m["heal"] * 0.5 + m["buff"] * 2.0

    sizes, kept_sizes = [], []
    out_runs = []
    for r in runs:
        ids = r.get("deck") or r.get("deck_cards") or []
        ids = [int(x.get("id") if isinstance(x, dict) else x) for x in ids]
        if not ids:
            continue
        sizes.append(len(ids))
        if len(ids) <= args.keep:
            keep_ids = list(ids)
        else:
            # 只按价值挑，不重排：在原顺序里保留价值最高的一批
            order = sorted(range(len(ids)), key=lambda i: (-value(ids[i]), i))
            chosen = set(order[: args.keep])
            keep_ids = [c for i, c in enumerate(ids) if i in chosen]
        kept_sizes.append(len(keep_ids))
        nr = dict(r)
        if "deck" in nr:
            nr["deck"] = keep_ids
        else:
            nr["deck_cards"] = keep_ids
        out_runs.append(nr)

    out = dict(d) if isinstance(d, dict) else {"meta": {}}
    out["runs"] = out_runs
    out.setdefault("meta", {})
    out["meta"]["trimmed_from"] = os.path.basename(args.src)
    out["meta"]["keep"] = args.keep
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)

    n = len(kept_sizes)
    print("源池 %d 套 | 原张数 均 %.1f（min %d / max %d）→ 削到 %d（均 %.1f）"
          % (n, sum(sizes) / max(1, len(sizes)), min(sizes), max(sizes),
             args.keep, sum(kept_sizes) / max(1, n)))
    print("已写", args.out)


if __name__ == "__main__":
    main()
