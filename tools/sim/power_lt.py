"""长远情报：与「打某档关卡最强的构筑」的相似度。

设计（店长 12-10 02:00 口径）：
  当前卡组是否和「打后面关卡/boss 容易的构筑」相似 -> 长远潜力。
  抓卡前后各查一次，相似度增量 = 该抉择的长远优劣。

这是确定性检索，不训练：
  - 原型 = from 画像数据集里按该档胜率筛 top 卡组的「剥初始卡 + IDF 加权」构成向量均值；
  - 查询 = 当前卡组构成向量与原型的余弦相似度（多维：boss / 精英 / 普通）。

评估器 profile() 把这些相似度作为「长远情报」维度一并输出，交给局外自己组合判断，
不输出单一结论（遵循「情报官而非裁判」原则）。

构建：python power_lt.py --build --data runs/_power_dataset_v2.json --out runs/power_lt.json
"""
import argparse, json, math, os, collections
import numpy as np

SIM = os.path.dirname(os.path.abspath(__file__))
STARTER = {8001, 8002, 8003, 8004}
# 各档代表关（来自裁决性关卡筛查）
BANDS = {
    "boss": ["远古虚骨龙", "普罗诺亚之影", "队长与巫师"],
    "elite": ["哈气骑士团", "巨炮防线", "执法者的审判", "百眼动员", "重锤阵线", "队长与巫师"],
    "normal": ["量产流水线", "亡灵军团", "双机炮阵"],
}
_cache = None


def _deck_cnt(deck):
    c = collections.Counter()
    for raw in deck or []:
        cid = raw.get("id") if isinstance(raw, dict) else raw
        try: cid = int(cid)
        except (TypeError, ValueError): continue
        if cid in STARTER: continue
        c[cid] += 1
    return c


def build(data_path, out_path, top_frac=0.15):
    d = json.load(open(data_path, encoding="utf-8"))
    rows = d["rows"]
    levels = list(d["meta"]["exams"])
    by = {}
    for r in rows:
        di = r["di"]
        e = by.setdefault(di, dict(deck=r.get("deck") or [], w=collections.defaultdict(list)))
        e["w"][r["level"]].append(r["win"])

    decks = []
    for di, e in by.items():
        cnt = _deck_cnt(e["deck"])
        score = {lv: statistics_mean(e["w"].get(lv, [0.5])) for lv in levels}
        decks.append(dict(cnt=cnt, score=score))
    N = len(decks)
    df = collections.Counter()
    for x in decks:
        for c in x["cnt"]: df[c] += 1
    idf = {c: math.log((N + 1) / (n + 1)) + 1.0 for c, n in df.items()}

    def vec(cnt):
        v = {c: n * idf[c] for c, n in cnt.items() if c in idf}
        nm = math.sqrt(sum(x * x for x in v.values())) or 1.0
        return {c: x / nm for c, x in v.items()}

    protos, meta = {}, {}
    for band, lvs in BANDS.items():
        lvs = [lv for lv in lvs if lv in levels]
        if not lvs: continue
        for x in decks:
            x["_band"] = statistics_mean([x["score"][lv] for lv in lvs])
        strong = sorted(decks, key=lambda x: -x["_band"])[:max(4, int(N * top_frac))]
        acc = collections.defaultdict(float)
        for x in strong:
            for c, w in vec(x["cnt"]).items(): acc[c] += w
        nm = math.sqrt(sum(w * w for w in acc.values())) or 1.0
        protos[band] = {c: w / nm for c, w in acc.items()}
        meta[band] = dict(n_strong=len(strong),
                          band_win=round(statistics_mean([x["_band"] for x in strong]), 3))
    out = dict(protos=protos, idf=idf, meta=meta, starter=sorted(STARTER))
    json.dump(out, open(out_path, "w", encoding="utf-8"), ensure_ascii=False)
    print("原型库 → %s" % out_path, flush=True)
    for band, m in meta.items():
        print("  %-6s top%d套 该档胜率%.2f" % (band, m["n_strong"], m["band_win"]), flush=True)
    return out


def statistics_mean(xs):
    return sum(xs) / max(1, len(xs))


def load(path=None):
    global _cache
    if _cache is None:
        p = path or os.path.join(SIM, "runs/power_lt.json")
        st = json.load(open(p, encoding="utf-8"))
        # JSON 把 dict 的整数 key 转成字符串，查询用整数，这里统一转回
        st["idf"] = {int(k): v for k, v in st["idf"].items()}
        st["protos"] = {band: {int(c): w for c, w in proto.items()}
                        for band, proto in st["protos"].items()}
        _cache = st
    return _cache


def query(deck_ids, path=None):
    """返回 {band: 相似度}：这套卡组像不像打该档最强的构筑。0~1，越大越像。"""
    st = load(path)
    idf = st["idf"]
    cnt = _deck_cnt(deck_ids)
    v = {int(c): n * idf.get(int(c), 1.0) for c, n in cnt.items() if int(c) in idf}
    nm = math.sqrt(sum(x * x for x in v.values())) or 1.0
    v = {c: x / nm for c, x in v.items()}
    out = {}
    for band, proto in st["protos"].items():
        # 余弦：只累加两边共有的卡（原型已归一，v 已归一）
        s = sum(w * proto.get(c, 0.0) for c, w in v.items())
        out[band] = round(s, 4)
    return out


def delta(deck_before, card_id, path=None):
    """抓某张卡前后的长远增量：{band: after-before}。正=更像强构筑=长远变好。"""
    b = query(deck_before, path)
    a = query(list(deck_before) + [card_id], path)
    return {band: round(a[band] - b[band], 4) for band in b}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", action="store_true")
    ap.add_argument("--data", default="runs/_power_dataset_v2.json")
    ap.add_argument("--out", default="runs/power_lt.json")
    ap.add_argument("--demo", action="store_true")
    args = ap.parse_args()
    if args.build:
        build(os.path.join(SIM, args.data), os.path.join(SIM, args.out))
    if args.demo:
        st = load(os.path.join(SIM, args.out))
        starter = [8001]*5 + [8002]*5 + [8003]*2 + [8004]
        print("初始13张:", query(starter))
        print("  抓力量卡9001:", delta(starter, 9001))
        print("  抓木栅栏8001:", delta(starter, 8001))
    return 0


if __name__ == "__main__":
    main()
