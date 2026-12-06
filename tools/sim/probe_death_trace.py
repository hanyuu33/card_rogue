"""死亡轨迹探针（R1032）：把一局走成一行「房间序列 + 每步血量」。

为什么需要
----------
`run_stats` 只给总量（普通战 55 场 / 13.7 血、精英 3/8 胜），看不出**死因的排列顺序**。
而优化的方向完全取决于排列：

  - 普战 4 场 × 14 = 56 血，然后在 19 血进精英 → 该练「普战少挨打」或「别进精英」；
  - 普战只损 20，但一路没回血点、篝火用不上 → 该修「篝火 / 回血节点」的收益；
  - 血够但被某个特定敌人清空 → 该练那一个对手（战斗侧）。

另外顺带纠正一个算错的数：一层是 `COLS=7`、起点在第 0 列，
**一层只有 6 个房间**，不是 6~7 场战斗（房间里还有事件 / 商店 / 宝箱）。

结算口径
--------
不靠 `scene == "battle"`（`--battle auto` 时战斗在环境内部一次解决，这个 scene 根本不出现），
而是看 `run.n_battles` **有没有增加** —— 增加了就说明刚打完一场，
用「那一步之前的血 − 现在的血」记损失。这样在 auto / ext 两种模式下都成立。

用法
    python probe_death_trace.py --ckpt runs/macro_s10/best.pt --port 8811 --games 12
    python probe_death_trace.py --ckpt runs/macro_s10/best.pt --port 8811 --games 12 --verbose
"""
import argparse
import random
import sys

from run_env_client import RunEnvClient, wait_port
from run_stats import ModelChooser


TAG = {"battle": "战", "elite": "精", "boss": "王", "event": "事",
       "chest": "箱", "shop": "店", "camp": "火", "rest": "火"}


def tag_of(x):
    t = str(x.get("type", "?"))
    if bool(x.get("hidden")) or t in ("unknown", ""):
        return "?"
    return TAG.get(t, t[:1])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--games", type=int, default=12)
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--ckpt", default="runs/macro_s10/best.pt")
    ap.add_argument("--sample", action="store_true", help="按概率采样（默认贪心）")
    ap.add_argument("--temp", type=float, default=1.0)
    ap.add_argument("--max-decisions", type=int, default=220)
    ap.add_argument("--port", type=int, default=8811)
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()

    chooser = ModelChooser(args.ckpt, greedy=not args.sample, temp=args.temp)

    wait_port(args.port)
    env = RunEnvClient(port=args.port)
    rnd = random.Random(9001)

    deaths = {}
    loss_by = {}
    hp_at_elite = []
    hp_at_boss = []
    rooms_per_layer = []
    n_clear = 0

    for g in range(args.games):
        chooser.reset()
        o = env.reset(difficulty=args.diff, seed=rnd.randint(1, 10 ** 9), battle="auto")
        mhp = int(o["run"]["max_hp"])
        st = 0
        steps = []
        cur_layer = int(o["run"].get("layer", 1))
        rooms = 0
        last_tag = "?"
        nb = int(o["run"].get("n_battles", 0))

        while not o["done"] and st < args.max_decisions:
            sc = o["scene"]
            if sc == "battle":
                # 只有接外部求解器时才会出现；本探针不支持，停在这里并报出来
                steps.append("[外部战斗 scene，探针不处理]")
                break
            if sc == "map":
                opts = o["opts"]
                a = chooser.choose(o, rnd)
                pick = opts[a] if a is not None and a < len(opts) else opts[0]
                last_tag = tag_of(pick)
                rooms += 1
                if last_tag == "精":
                    hp_at_elite.append(int(o["run"]["hp"]))
                if last_tag == "王":
                    hp_at_boss.append(int(o["run"]["hp"]))
                if args.verbose:
                    print("    [层%d] 选项 %s → 选 %s（血 %d）"
                          % (cur_layer,
                             ["%s%s" % (tag_of(x), "✓" if int(x.get("cleared", 0)) else "")
                              for x in opts], last_tag, int(o["run"]["hp"])))
                a = int(pick["i"])
            else:
                a = chooser.choose(o, rnd)
                if a is None or a >= len(o["opts"]):
                    a = 0
                if args.verbose:
                    print("    [%s] %s" % (sc, [str(x.get("label", ""))[:14]
                                               for x in o["opts"]]))

            nb0, hp0 = nb, int(o["run"]["hp"])
            o = env.step(int(a))
            st += 1
            nb = int(o["run"].get("n_battles", 0))
            if nb > nb0:
                d = hp0 - int(o["run"]["hp"])
                steps.append("%s %d→%d(-%d)" % (last_tag, hp0, int(o["run"]["hp"]), d))
                loss_by.setdefault(last_tag, []).append(d)
            if int(o["run"].get("layer", 1)) != cur_layer:
                rooms_per_layer.append(rooms)
                steps.append("‖L%d" % int(o["run"].get("layer", 1)))
                cur_layer = int(o["run"].get("layer", 1))
                rooms = 0
        rooms_per_layer.append(rooms)

        if o["done"]:
            res = str(o.get("result") or "")
            if "clear" in res or "win" in res or int(o["run"].get("layer", 1)) > 3:
                v = "通关"
                n_clear += 1
            else:
                v = "死于「%s」" % last_tag
                deaths[last_tag] = deaths.get(last_tag, 0) + 1
        else:
            v = "截断（%d 步）" % st
            deaths["截断"] = deaths.get("截断", 0) + 1
        print("局%02d 终L%d 血%3d/%3d 金%3d 结局=%s  result=%r scene=%s cur=%s\n      %s"
              % (g + 1, int(o["run"].get("layer", 1)), int(o["run"]["hp"]), mhp,
                 int(o["run"]["gold"]), v, o.get("result"), o.get("scene"),
                 o["run"].get("cur"), " ".join(steps) or "-"))

    env.close()
    print("\n=== 死因 ===")
    print("通关 %d/%d   %s" % (n_clear, args.games, deaths))
    for k, v in sorted(loss_by.items()):
        if v:
            print("%s：%d 场，均损 %.1f（min %d / max %d）"
                  % (k, len(v), sum(v) / len(v), min(v), max(v)))
    if hp_at_elite:
        print("进精英时血量：%s（均 %.1f）"
              % (sorted(hp_at_elite), sum(hp_at_elite) / len(hp_at_elite)))
    if hp_at_boss:
        print("进 Boss 时血量：%s（均 %.1f）"
              % (sorted(hp_at_boss), sum(hp_at_boss) / len(hp_at_boss)))
    if rooms_per_layer:
        print("每层走过房间数：%s（均 %.2f）"
              % (rooms_per_layer, sum(rooms_per_layer) / len(rooms_per_layer)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
