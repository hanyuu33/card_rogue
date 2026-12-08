# -*- coding: utf-8 -*-
"""一次性补丁：combo_train.py 加「虚拟血量 + 不判负 + 只训损血」模式。

默认关闭；v19 巡检线与原 combo 行为逐字不变。
二进制精确替换，每处断言唯一命中；LF 写盘。
"""
import io

DST = 'E:/work/card_rogue/tools/sim/combo_train.py'
data = io.open(DST, 'r', encoding='utf-8', newline='').read()
assert '\r' not in data, '源文件含 CR，先确认换行符'


def rep(old, new, tag):
    global data
    n = data.count(old)
    assert n == 1, '%s: 命中 %d 次（应为 1）' % (tag, n)
    data = data.replace(old, new, 1)
    print('OK', tag)


rep(
    "SIM = os.path.dirname(os.path.abspath(__file__))\n",
    """## 店长 12-08：纯战斗训练改「虚拟血量 + 不判负 + 只看损血」范式。
## 玩家 hp 设成远大于一局总输出的虚拟值 → hp 打不到 0 → 引擎不会判负；
## 战斗只由「敌方胜利条件（击破 Boss / 清场）」或 --max-steps 停止。
## reward 在 Python 侧改成纯损血（不动 battle_driver.gd，v19 全局口径不受影响）。
VIRTUAL_HP = 1000000
## 与 battle_driver.gd 的 HP_LOSS_PER_PCT / STEP_COST 同口径（仅虚拟模式自算 reward 用）。
VIRTUAL_HP_LOSS_PER_PCT = 0.07
VIRTUAL_STEP_COST = -0.010

SIM = os.path.dirname(os.path.abspath(__file__))
""",
    '常量',
)

rep("def make_kw(e, hp_ratio=1.0):", "def make_kw(e, hp_ratio=1.0, virtual=False):", 'make_kw 签名')

rep(
    """    if hp_ratio < 1.0:
        kw["hp"] = max(1, int(round(kw["hp"] * hp_ratio)))
    return kw
""",
    """    if virtual:
        # 虚拟血量：真实血量只作损血分母（_loss_base）；env 里 hp/max_hp 都换成虚拟大值。
        # max_hp 必须一起换，否则回血被 mini(max_hp_self, ...) 夹回真实上限。
        kw["_loss_base"] = max(1, int(kw["hp"]))
        kw["hp"] = VIRTUAL_HP
        kw["max_hp"] = VIRTUAL_HP
    elif hp_ratio < 1.0:
        kw["hp"] = max(1, int(round(kw["hp"] * hp_ratio)))
    return kw


def _loss_base(kw):
    \"\"\"损血分母：虚拟模式用真实进场血量，标准模式沿用 max_hp。\"\"\"
    return int(kw.get("_loss_base", kw.get("max_hp", 70)))
""",
    'make_kw 虚拟分支 + _loss_base',
)

rep(
    "def fixed_collect(env, model, device, buf, kw, steps, rnd, max_steps=400):",
    "def fixed_collect(env, model, device, buf, kw, steps, rnd, max_steps=400, virtual=False):",
    'fixed_collect 签名',
)

rep(
    """        hp0 = obs["hp"]
        guard = 0
        while not obs["done"] and guard < max_steps and not buf.full():
            guard += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, logp, val = act(model, s, am.mask, device)
            a = am.action_of(idx)
            if a is None:
                break
            nobs = env.step(a)
            buf.add(s, am.mask, idx, logp, val, nobs["reward"], nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        stats["hp_loss"] += (hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0
""",
    """        hp0 = obs["hp"]
        lb = _loss_base(kw)
        guard = 0
        while not obs["done"] and guard < max_steps and not buf.full():
            guard += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, logp, val = act(model, s, am.mask, device)
            a = am.action_of(idx)
            if a is None:
                break
            prev_hp = obs["hp"]
            nobs = env.step(a)
            if virtual:
                # 只训练最终损血：每步掉血 / 真实血量基准 + 时间成本；胜负/击杀奖励全去掉。
                dmg = max(0, prev_hp - nobs["hp"])
                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
            else:
                rew = nobs["reward"]
            buf.add(s, am.mask, idx, logp, val, rew, nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        stats["hp_loss"] += (hp0 - obs["hp"]) / lb * 100.0
""",
    'fixed_collect 虚拟 reward',
)

rep(
    "def fixed_eval(env, model, device, kw, games, seed0=92000):",
    "def fixed_eval(env, model, device, kw, games, seed0=92000, max_steps=400, virtual=False):",
    'fixed_eval 签名',
)

rep(
    """        hp0 = obs["hp"]
        g = 0
        while not obs["done"] and g < 400:
""",
    """        hp0 = obs["hp"]
        lb = _loss_base(kw)
        g = 0
        while not obs["done"] and g < max_steps:
""",
    'fixed_eval 步数上限 + 分母',
)

rep(
    """        wins += 1 if obs.get("result") == "胜利" else 0
        loss.append((hp0 - obs["hp"]) / max(1, obs["max_hp"]) * 100.0)
""",
    """        wins += 1 if obs.get("result") == "胜利" else 0
        loss.append((hp0 - obs["hp"]) / lb * 100.0)
""",
    'fixed_eval 损血分母',
)

rep(
    """    ap.add_argument("--resume", action="store_true",
                    help="断点续跑：跳过 --out 里已完成的组合（按 combo_key），结果累积保留")
    args = ap.parse_args()
""",
    """    ap.add_argument("--resume", action="store_true",
                    help="断点续跑：跳过 --out 里已完成的组合（按 combo_key），结果累积保留")
    ap.add_argument("--virtual-hp", action="store_true",
                    help="虚拟血量不判负、只训练损血：玩家 hp 设 1e6，胜负改由击破 Boss/清场或 --max-steps 决定")
    ap.add_argument("--max-steps", type=int, default=400,
                    help="每局步数上限（虚拟模式的死循环停止条件；默认 400）")
    args = ap.parse_args()
""",
    'CLI 参数',
)

rep("        kw = make_kw(e, args.hp_ratio)", "        kw = make_kw(e, args.hp_ratio, virtual=args.virtual_hp)", 'main make_kw')
rep("    w0, l0 = fixed_eval(env, model, device, kw, args.games)",
    "    w0, l0 = fixed_eval(env, model, device, kw, args.games, args.max_steps, args.virtual_hp)", 'main w0')
rep("            st = fixed_collect(env, model, device, buf, kw, args.steps, rnd)",
    "            st = fixed_collect(env, model, device, buf, kw, args.steps, rnd, args.max_steps, args.virtual_hp)", 'main collect')
rep("                w, l = fixed_eval(env, model, device, kw, args.games)",
    "                w, l = fixed_eval(env, model, device, kw, args.games, args.max_steps, args.virtual_hp)", 'main eval')

rep(
    '                        "hidden": args.hidden, "total_secs": round(time.perf_counter() - t_all, 1)},',
    '                        "hidden": args.hidden, "virtual_hp": args.virtual_hp,\n'
    '                        "max_steps": args.max_steps,\n'
    '                        "total_secs": round(time.perf_counter() - t_all, 1)},',
    'meta',
)

io.open(DST, 'w', encoding='utf-8', newline='\n').write(data)
print('PATCHED', DST, len(data), 'chars')
