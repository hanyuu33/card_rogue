"""进 Boss 资源探针（R1028）：把「赢不了 Boss」拆成「手里有什么」。

为什么要这个脚本
----------------
`probe_ladder` 已经把 `stage_ok` 拆成 ①P(走到 Boss) × ②P(赢 Boss)，
但下一步最容易犯的错是**去调战斗策略**，而实测桌上摆着另一件事：

    同一批 Boss 关卡，强制喂 130 血：合计胜率 10% → 36%
    （远古虚骨龙 17% → 70%，叛逃机械 0% → 50%）

也就是说 Boss 的胜负**主要由进场血量决定**，而进场血量是局外经济的产物。
所以真正要量的是：走到 Boss 那一刻，`max_hp / hp / 遗物数 / 牌数 / 剩余金币`
各是多少，以及它们跟「赢没赢」的相关性。

口径
----
- 资源快照取自**第一次进入 boss 战斗的那一帧**（`scene == "battle"` 且
  `battle.type == "boss"`），不是终局回读，避免被死亡后的状态污染。
- 分组统计用 `max_hp` 四分位，直接看「上限越高是不是越能赢」。
- 同时打印精英房的同口径快照 —— 精英是 Boss 之前最后一次大掉血，
  要区分「没血进来」和「精英把血打光了」。

用法
    python probe_boss_res.py --ckpt runs/macro_s7/best.pt --port 8794 --games 40
    python probe_boss_res.py --ckpt ... --battle ext --solver policy:runs/ppo_v10/best.pt
"""
import argparse
import collections
import random

import torch

from macro_ppo import (MacroPolicy, RunEnvClient, encode_global, encode_options,
                       pad_opts, warm_start)


def snap(run):
    return {
        "hp": int(run.get("hp", 0)),
        "max_hp": int(run.get("max_hp", 0)),
        "relics": len(run.get("relics") or []),
        "deck": int(run.get("deck", 0)),
        "gold": int(run.get("gold", 0)),
        "layer": int(run.get("layer", 0)),
    }


def quartile_report(rows, key, label):
    """按 key 四分位分组，看每组 Boss 胜率。"""
    if len(rows) < 4:
        print("   %s：样本 %d 太少，跳过分组" % (label, len(rows)))
        return
    vals = sorted(r[key] for r in rows)
    q = [vals[len(vals) // 4], vals[len(vals) // 2], vals[3 * len(vals) // 4]]
    print("   %s 分组（四分位切点 %s）：" % (label, q))
    for lo, hi, name in ((-10 ** 9, q[0], "低"), (q[0], q[1], "中低"),
                         (q[1], q[2], "中高"), (q[2], 10 ** 9, "高")):
        g = [r for r in rows if lo <= r[key] < hi]
        if not g:
            continue
        w = sum(1 for r in g if r["won"])
        print("     %-3s %3d 场 %s 中位 %d → 胜 %2d (%3.0f%%)"
              % (name, len(g), label, sorted(r[key] for r in g)[len(g) // 2],
                 w, 100.0 * w / len(g)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", required=True)
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--games", type=int, default=40)
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--max-decisions", type=int, default=260)
    ap.add_argument("--seed0", type=int, default=77100)
    ap.add_argument("--sample", action="store_true")
    ap.add_argument("--battle", default="auto", choices=["auto", "ext"])
    ap.add_argument("--solver", default="")
    args = ap.parse_args()

    st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
    model = MacroPolicy()
    warm_start(model, st["model"])
    model.eval()

    solver = None
    if args.battle == "ext":
        from solver import load_solver
        solver = load_solver(args.solver)
        solver.reset()

    env = RunEnvClient(port=args.port)
    rnd = random.Random(args.seed0)

    boss_rows = []      # 每次进 Boss 一行
    elite_rows = []
    ends = collections.Counter()

    for gi in range(args.games):
        o = env.reset(difficulty=args.diff, seed=rnd.randint(1, 10 ** 9),
                      battle=args.battle)
        step = 0
        bguard = 0
        snap0 = None        # 进这场战斗时的资源快照
        bt0 = None          # 进这场战斗前的 by_type 计数
        while not o["done"] and step < args.max_decisions:
            if o["scene"] == "battle":
                b = o.get("battle")
                if not b:
                    break
                if solver is None:
                    break           # auto 模式下环境内部结算，看不到逐场快照
                if snap0 is None:
                    run0 = o.get("run") or {}
                    snap0 = snap(run0)
                    bt0 = run0.get("by_type") or {}
                bguard += 1
                if bguard > 400:
                    break
                o = env.bstep(solver.act(b))
                if o["scene"] != "battle":
                    # 战斗结束：用 by_type 增量反推这一场是什么房型、赢没赢
                    run2 = o.get("run") or {}
                    bt = run2.get("by_type") or {}
                    kind, won = "", False
                    for k, v in bt.items():
                        dn = int(v.get("n", 0)) - int((bt0 or {}).get(k, {}).get("n", 0))
                        if dn > 0:
                            kind = k
                            dw = int(v.get("won", 0)) - int((bt0 or {}).get(k, {}).get("won", 0))
                            won = dw > 0
                    row = dict(snap0)
                    row["won"] = won
                    row["loss_pct"] = 100.0 * (snap0["hp"] - int(run2.get("hp", 0))) \
                        / max(1, snap0["max_hp"])
                    if kind == "boss":
                        boss_rows.append(row)
                    elif kind == "elite":
                        elite_rows.append(row)
                    snap0 = None
                    bt0 = None
                continue

            bguard = 0
            g = encode_global(o)
            mat, n = encode_options(o)
            if n == 0:
                break
            opts, mask = pad_opts(mat, n)
            with torch.no_grad():
                logits, _, _ = model(torch.from_numpy(g).unsqueeze(0),
                                     torch.from_numpy(opts).unsqueeze(0),
                                     torch.from_numpy(mask).unsqueeze(0))
            a = int(torch.distributions.Categorical(logits=logits[0]).sample()
                    if args.sample else torch.argmax(logits[0]))
            if a >= n:
                a = n - 1
            o = env.step(a)
            step += 1
        ends[str(o.get("result", ""))[:6]] += 1

    env.close()
    print("局数 %d │ 结局 %s" % (args.games, dict(ends)))
    if args.battle != "ext":
        print("⚠ battle=auto 时环境内部结算战斗，探针看不到逐场快照；"
              "请用 --battle ext --solver ... 才能量资源。")
    for label, rows in (("Boss", boss_rows), ("精英", elite_rows)):
        print("\n【%s】进场 %d 次" % (label, len(rows)))
        if not rows:
            continue
        w = sum(1 for r in rows if r["won"])
        print("   胜 %d/%d = %.0f%%" % (w, len(rows), 100.0 * w / len(rows)))
        for key, name in (("max_hp", "上限"), ("hp", "实际血量"),
                          ("relics", "遗物数"), ("deck", "牌数"), ("gold", "剩余金")):
            med = sorted(r[key] for r in rows)[len(rows) // 2]
            print("   中位 %-6s %d" % (name, med))
        quartile_report(rows, "max_hp", "上限")
        quartile_report(rows, "hp", "血量")
        quartile_report(rows, "relics", "遗物")


if __name__ == "__main__":
    main()
