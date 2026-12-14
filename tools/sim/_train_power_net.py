# -*- coding: utf-8 -*-
"""训练战力「画像」评估器 f(卡组,遗物,血量) -> 11 关 × (胜率, 掉血)。

店长 2026-12-10 定稿：评估器是「情报官」而非「裁判」——
  不输出一个标量战力替局外做判断，而是把当前战力的多维情报摊给局外：
  每档裁决性关卡的胜率与预计掉血。局外再结合它看到的地图(下一关/剩余精英池/boss层)
  自行组合判断——当前战力 / 选项增量含路线boss / 长远价值 / 走这关多少损失 /
  血量够不够打boss，全都能从画像的对应分量回答。

  - 数据源 = _build_power_dataset.py / _score_power_decks.py 的实战打分；
  - 输入编码 = macro_encode.card_db/deck_stats 同源；
  - 输出 = 11 关的 (win, loss) 两条向量；
  - 关卡是固定维度（不是输入查询参数）——画像一次性给出全部关的分量；
  - 战斗模型更新 → 重跑基线 → 重训本网络（重新蒸馏，非静态补丁）。

2026-12-11 改动（店长 10:31「评估器要学到足够多卡组种类」）：
  - **缺关卡位不再当假标签学**：原来没打过的关一律填 win=0.5 / loss=100%，等于往损失里灌噪声。
    现在按观测 mask 计算（BCE/MSE 都只在该关有实测时计入），并用 mask 分母归一。
    mask 全 1 时与原实现数值等价，所以默认行为不变。
  - `--cover` 暴露为参数：有 mask 后，低覆盖卡组也可以合法参与训练（默认仍 0.6 保持可比）。
  - 报告里同时打印 val 与全量的 masked MAE，便于跨数据集比较。

局外查询接口：
  profile(deck_ids, relics, hp, max_hp) -> list[(level, win, loss)]，
  局外按 level 取分量，组合出它需要的判断。

用法：
  python _train_power_net.py --data runs/_power_dataset_iter.json --out runs/power_net_iter3.pt --epochs 400
"""
import argparse
import json
import os
import random

import torch
import torch.nn as nn

import macro_encode as me

SIM = os.path.dirname(os.path.abspath(__file__))
KINDS = ["盟友", "技能", "效果", "工事", "场地"]


def encode_deck(deck_ids):
    """卡组输入向量（与 macro_encode.deck_stats 同源）。"""
    run = {"deck_ids": [int(x) for x in deck_ids]}
    ds = me.deck_stats(run)
    cnt = [ds["cnt"].get(k, 0) / max(1, ds["total"]) for k in KINDS]
    return cnt + [
        ds["avg_cost"] / 6.0, ds["avg_pow"] / 20.0, ds["avg_hp"] / 40.0,
        ds["focus"], min(1.0, ds["total"] / 40.0), min(1.0, ds["n"] / 40.0),
    ]


class PowerNet(nn.Module):
    """输出 11 关 × (win, loss) 画像。"""

    def __init__(self, deck_dim, n_level, hidden=96):
        super().__init__()
        self.n_level = n_level
        self.body = nn.Sequential(
            nn.Linear(deck_dim + 3, hidden), nn.ReLU(),
            nn.Linear(hidden, hidden), nn.ReLU(),
        )
        # 每关两个输出：win(sigmoid 前 logit) 与 loss(0~1 回归)
        self.win_head = nn.Linear(hidden, n_level)
        self.loss_head = nn.Linear(hidden, n_level)

    def forward(self, deck, rh):
        z = self.body(torch.cat([deck, rh], dim=-1))
        return torch.sigmoid(self.win_head(z)), self.loss_head(z).clamp(0.0, 1.0)

    def profile(self, deck_ids, relics=(), hp=100, max_hp=100):
        """局外查询：战力情报表（情报官，不替局外下结论）。

        返回 dict：
          win   : [(level, 胜率), ...]  按 levels 顺序
          loss  : [(level, 掉血%), ...]
          lt    : {band: 相似度}  这套卡组像不像「打该档最强的构筑」
                   （boss/elite/normal 分开报，越大越像 = 长远越能打）
        抉择的长远优劣 = 抓前后两次 lt 的差（由局外自行组合判断）。
        """
        self.eval()
        d = torch.tensor([encode_deck(deck_ids)], dtype=torch.float32)
        rh = torch.tensor([[min(1.0, len(relics) / 8.0), hp / max(1, max_hp),
                            min(1.0, max_hp / 200.0)]], dtype=torch.float32)
        with torch.no_grad():
            w, l = self(d, rh)
        win = [(lv, float(w[0, i])) for i, lv in enumerate(LEVELS_CACHE)]
        loss = [(lv, max(0.0, float(l[0, i]) * 100.0)) for i, lv in enumerate(LEVELS_CACHE)]
        try:
            import power_lt
            lt = power_lt.query(deck_ids)
        except Exception:
            lt = {}
        return dict(win=win, loss=loss, lt=lt)


LEVELS_CACHE = []


def masked_metrics(pw, yw, pl, yl, m):
    """按观测 mask 计算 BCE+MSE 与两项 MAE（mask 全 1 时等价于原 mean 实现）。"""
    den = m.sum().clamp(min=1.0)
    bce_term = (((pw.clamp(1e-6, 1 - 1e-6).log() * yw
                  + (1 - pw).clamp(1e-6, 1 - 1e-6).log() * (1 - yw)) * -1.0) * m).sum() / den
    mse_term = (((pl - yl) ** 2) * m).sum() / den
    wmae = ((pw - yw).abs() * m).sum() / den
    lmae = ((pl - yl).abs() * m).sum() / den
    return bce_term + mse_term, float(wmae), float(lmae) * 100.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default="runs/_power_dataset_v2.json")
    ap.add_argument("--out", default="runs/power_net.pt")
    ap.add_argument("--epochs", type=int, default=400)
    ap.add_argument("--hidden", type=int, default=96)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--cover", type=float, default=0.6,
                    help="卡组至少覆盖多少比例关卡才纳入训练（有 mask，可下调）")
    ap.add_argument("--quote", type=float, default=0.2, help="验证集比例")
    args = ap.parse_args()

    global LEVELS_CACHE
    data = json.load(open(os.path.join(SIM, args.data), encoding="utf-8"))
    levels = list(data["meta"]["exams"])
    LEVELS_CACHE = levels
    lidx = {lv: i for i, lv in enumerate(levels)}
    # 兼容新旧数据集：迭代版用 gid，旧版用 di
    idkey = "gid" if (data.get("rows") and "gid" in data["rows"][0]) else "di"
    seen, uniq = set(), []
    for r in data.get("rows") or []:
        key = (r[idkey], r["level"])
        if key in seen:
            continue
        seen.add(key)
        uniq.append(r)
    rows = uniq
    print("样本 %d 条（主键 %s），画像维度 %d 关" % (len(rows), idkey, len(levels)), flush=True)

    # 按卡组 id 聚合成一条画像样本：一个卡组 → 11 关的 win/loss
    by_di = {}
    for r in rows:
        by_di.setdefault(r[idkey], {"deck": r["deck"], "relics": r.get("relics") or [],
                                    "hp": r.get("hp", 100), "max_hp": r.get("max_hp", 100),
                                    "w": {}, "l": {}})
        by_di[r[idkey]]["w"][r["level"]] = float(r["win"])
        by_di[r[idkey]]["l"][r["level"]] = float(r["loss"])
    samples = []
    for di, d in by_di.items():
        if len(d["w"]) < len(levels) * args.cover:   # 至少覆盖 cover 比例关卡
            continue
        wvec = [d["w"].get(lv, 0.5) for lv in levels]
        lvec = [min(100.0, d["l"].get(lv, 100.0)) / 100.0 for lv in levels]
        wmask = [1.0 if lv in d["w"] else 0.0 for lv in levels]   # 缺关卡位不参与损失
        samples.append((d, wvec, lvec, wmask))
    print("可用画像样本 %d 套卡组（覆盖阈值 %.0f%%）" % (len(samples), args.cover * 100), flush=True)
    if not samples:
        print("没有可用样本，退出")
        return 1

    X_deck = torch.tensor([encode_deck(s[0]["deck"]) for s in samples], dtype=torch.float32)
    X_rh = torch.tensor([[min(1.0, len(s[0]["relics"]) / 8.0),
                          s[0]["hp"] / max(1, s[0]["max_hp"]),
                          min(1.0, s[0]["max_hp"] / 200.0)] for s in samples],
                        dtype=torch.float32)
    y_w = torch.tensor([s[1] for s in samples], dtype=torch.float32)
    y_l = torch.tensor([s[2] for s in samples], dtype=torch.float32)
    y_m = torch.tensor([s[3] for s in samples], dtype=torch.float32)

    random.seed(args.seed)
    idx = list(range(len(samples)))
    random.shuffle(idx)
    n_val = max(1, int(len(idx) * args.quote))
    val_idx, train_idx = idx[:n_val], idx[n_val:]

    torch.manual_seed(args.seed)
    net = PowerNet(X_deck.shape[1], len(levels), args.hidden)
    opt = torch.optim.Adam(net.parameters(), lr=3e-3, weight_decay=1e-4)

    best, best_state = 1e9, None
    for ep in range(args.epochs):
        net.train()
        random.shuffle(train_idx)
        for s in range(0, len(train_idx), 16):
            b = train_idx[s:s + 16]
            pw, pl = net(X_deck[b], X_rh[b])
            loss, _, _ = masked_metrics(pw, y_w[b], pl, y_l[b], y_m[b])
            opt.zero_grad()
            loss.backward()
            opt.step()
        net.eval()
        with torch.no_grad():
            vw, vl = net(X_deck[val_idx], X_rh[val_idx])
            vloss, wmae, lmae = masked_metrics(vw, y_w[val_idx], vl, y_l[val_idx], y_m[val_idx])
        if float(vloss) < best:
            best = float(vloss)
            best_state = {k: v.clone() for k, v in net.state_dict().items()}
        if (ep + 1) % 50 == 0:
            print("ep%3d val=%.4f winMAE=%.3f lossMAE=%.1f%%" % (ep + 1, float(vloss), wmae, lmae), flush=True)

    net.load_state_dict(best_state)
    net.eval()
    with torch.no_grad():
        aw, al = net(X_deck[val_idx], X_rh[val_idx])
        _, wmae, lmae = masked_metrics(aw, y_w[val_idx], al, y_l[val_idx], y_m[val_idx])
        fw, fl = net(X_deck, X_rh)
        _, fwmae, flmae = masked_metrics(fw, y_w, fl, y_l, y_m)
    print("最佳: val winMAE=%.3f lossMAE=%.1f%% | 全量 winMAE=%.3f lossMAE=%.1f%%"
          % (wmae, lmae, fwmae, flmae), flush=True)

    torch.save({"model": net.state_dict(), "levels": levels, "hidden": args.hidden,
                "deck_dim": X_deck.shape[1], "n": len(samples),
                "val_winMAE": round(wmae, 4), "full_winMAE": round(fwmae, 4)},
               os.path.join(SIM, args.out))
    print("→ %s" % args.out, flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
