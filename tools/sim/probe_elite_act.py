"""同一局对拍：模型与启发式在**同一 seed / 同一卡组 / 同一血量**下的第一个分叉。

为什么要这个（R1034）
--------------------
尺子量出「模型在精英·易 28%，启发式 39%」。但「差 11 个点」不指向任何改动 ——
必须知道**它到底做错了哪一手**。

两次实验排除了两条常见解释：
  * 以为是训练不够 → 用启发式的赢局做纯行为克隆，CE 压到 0.156（逐手一致率 ~85%），
    精英胜率仍然只有 **4%**。说明不是「没学会老师」，而是逐手小误差在 40 步里滚成崩盘。
  * 以为是评估错乱 → 同一 `ActionMap`、同一 ckpt arch，映射不会两边不一样。

于是只剩一个可查的问题：**模型和老师在关键局面上选了不同的动作**。
本探针把两边逐手对齐，打印第一个分叉处的完整局面（回合 / 能量 / 手牌 / 场上），
以及双方各自选了哪个动作 —— 那才是能改的东西。

用法
    python probe_elite_act.py --ckpt runs/ppo_v11/best.pt --tier 精英·易 \
        --level 计量工坊 --games 1 --port 8795 --decks runs/decks_g21.json
    python probe_elite_act.py --ckpt ... --diff-only        # 只打印分叉点
"""
import argparse
import random

import numpy as np
import torch

from deck_pool import DeckPool
from encode import ActionMap, encode_state
from env_client import EnvClient
from solver import load_solver
from train_ppo import Policy, act


def brief(a):
    k = str(a[0]) if a else "?"
    if k in ("attack", "move") and len(a) >= 3:
        return "%s %d→%d" % (k, int(a[1]), int(a[2]))
    if k in ("play", "spell", "effect") and len(a) >= 3:
        return "%s 手牌%d→%d" % (k, int(a[1]), int(a[2]))
    return "%s" % (list(a),)


def snapshot(obs):
    hand = obs.get("hand") or []
    board = obs.get("board") or []
    opp = [u for u in board if not int(u.get("own", 0))]
    own = [u for u in board if int(u.get("own", 0))]
    return ("回合%d %s 能量%d 我血%d/%d 敌血%d/%d\n"
            "      手牌 %s\n"
            "      我方 %s\n"
            "      敌方 %s"
            % (int(obs.get("turn", 0)), str(obs.get("side", "")), int(obs.get("energy", 0)),
               int(obs.get("hp", 0)), int(obs.get("max_hp", 0)),
               int(obs.get("hp_opp", 0)), int(obs.get("max_hp_opp", 0)),
               ["%s(%d费,%d/%d)" % (str(c.get("name", ""))[:6], int(c.get("cost", 0)),
                                   int(c.get("pow", 0)), int(c.get("hp", 0))) for c in hand],
               ["%s %d/%d%s" % (str(u.get("name", ""))[:8], int(u.get("pow", 0)),
                                int(u.get("hp", 0)), " 已动" if int(u.get("tap", 0)) else "")
                for u in own],
               ["%s %d/%d" % (str(u.get("name", ""))[:8], int(u.get("pow", 0)),
                              int(u.get("hp", 0))) for u in opp]))


def play(env, policy, level, kw, seed, max_steps=400, model=None, solver=None,
         device=None, greedy=True, trace=None):
    obs = env.reset(level=level, seed=seed, **kw)
    hp0, mx0 = obs["hp"], obs["max_hp"]
    steps = 0
    while not obs["done"] and steps < max_steps:
        steps += 1
        if solver is not None:
            a = solver.act(obs)
        else:
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, _, _ = act(model, s, am.mask, device, greedy=greedy)
            a = am.action_of(idx)
        if a is None:
            break
        if trace is not None:
            trace.append((snapshot(obs), list(a)))
        obs = env.step(a)
    return obs, hp0, mx0, steps


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", default="runs/ppo_v11/best.pt")
    ap.add_argument("--tier", default="精英·易")
    ap.add_argument("--level", default="")
    ap.add_argument("--games", type=int, default=1)
    ap.add_argument("--diff-only", action="store_true")
    ap.add_argument("--port", type=int, default=8795)
    ap.add_argument("--decks", default="runs/decks_g21.json")
    ap.add_argument("--seed", type=int, default=20260101)
    args = ap.parse_args()

    torch.set_num_threads(1)
    device = torch.device("cpu")
    st = torch.load(args.ckpt, map_location="cpu", weights_only=False)
    model = Policy(int(st.get("hidden", 256)), str(st.get("arch", "v1")))
    model.load_state_dict(st["model"])
    model.to(device).eval()
    teacher = load_solver("heuristic")
    print("模型 %s（iter %s） vs 启发式" % (args.ckpt, st.get("iter", "?")))

    env = EnvClient(port=args.port)
    pool = DeckPool.load(args.decks) if args.decks else None
    rnd = random.Random(args.seed)
    lv_all = [l["name"] for l in env.levels() if l["tier_name"] == args.tier]
    if args.level:
        lv_all = [args.level]

    for g in range(args.games):
        lv = lv_all[g % len(lv_all)]
        kw = {}
        if pool is not None:
            e = pool.sample(args.tier, rnd, near=False)
            if e:
                if e.get("deck_cards"):
                    kw["deck_cards"] = e["deck_cards"]
                else:
                    kw["deck_ids"] = [int(x) for x in e.get("deck") or []]
                if int(e.get("hp") or 0) > 0:
                    kw["hp"] = int(e["hp"])
                if int(e.get("max_hp") or 0) > 0:
                    kw["max_hp"] = int(e["max_hp"])
                if e.get("relics"):
                    kw["relics"] = [int(x) for x in e["relics"]]
        seed = rnd.randint(1, 10 ** 9)

        t_teacher, t_model = [], []
        o1, hp0, mx0, n1 = play(env, None, lv, kw, seed, solver=teacher,
                                trace=t_teacher)
        o2, _, _, n2 = play(env, None, lv, kw, seed, model=model, device=device,
                            greedy=True, trace=t_model)
        print("\n%s  进 %d/%d  启发式：%s（%d 手，终 %d 血） 模型：%s（%d 手，终 %d 血）"
              % (lv, hp0, mx0, o1.get("result"), n1, o1["hp"],
                 o2.get("result"), n2, o2["hp"]))

        # 逐手对齐：两边都是同一 seed 的确定性推演，第一个不同的动作就是分叉点
        k = 0
        while k < min(len(t_teacher), len(t_model)):
            a1 = t_teacher[k][1]
            a2 = t_model[k][1]
            if brief(a1) != brief(a2):
                break
            k += 1
        if k >= min(len(t_teacher), len(t_model)):
            print("  两边动作序列完全一致（%d 手内）" % k)
            continue
        print("  ✂ 第 %d 手分叉（此前 %d 手完全一致）：" % (k + 1, k))
        if not args.diff_only:
            print("    局面：\n      " + t_teacher[k][0].replace("\n", "\n      "))
        print("    启发式选 %s" % brief(t_teacher[k][1]))
        print("    模型选   %s" % brief(t_model[k][1]))
    env.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
