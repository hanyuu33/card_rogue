# -*- coding: utf-8 -*-
"""追加式补丁：给 combo_train.py 加「分阶段继承场面」支持（默认关闭）。
只插入新函数 + 主循环内 4 处小改；--stage 1 时行为逐字不变。
"""
import io

P = 'E:/work/card_rogue/tools/sim/combo_train.py'
d = io.open(P, encoding='utf-8', newline='').read()

# ── 1) 在 _loss_base 前插入阶段工具函数 ──────────────────────────────────
anchor = 'def _loss_base(kw):'
assert d.count(anchor) == 1, d.count(anchor)
helper = '''# ── 分阶段继承场面（店长 12-08 口径：2 阶段继承 1 阶段全部场面，3 阶段继承 2 阶段效果卡）──
# 做法：用冻结 v19/best 从开局 greedy 打到目标阶段，记下动作前缀；之后每局
# reset(同 seed) → 重放前缀 → 场面/效果卡/手牌原样继承，再在这上面训练与评估。
# 阶段信号 = obs.enemy_effects_ids（9201/9202/9203），引擎转阶段唯一口换卡，可靠。
REVELATOR_EFFECT = {1: 9201, 2: 9202, 3: 9203}


def phase_of(obs):
    eff = obs.get("enemy_effects_ids", []) or []
    for ph in (3, 2, 1):
        if REVELATOR_EFFECT[ph] in eff:
            return ph
    return 0


def make_prefix(env, model, device, kw, target, seed, max_steps, virtual):
    """用给定权重从开局贪心走到 target 阶段，返回动作前缀；走不到返回 None。"""
    obs = env.reset(seed=seed, **env_kw(kw))
    if not obs.get("ok", True):
        return None
    acts = []
    g = 0
    while phase_of(obs) < target and not obs.get("done") and g < max_steps:
        s = encode_state(obs)
        am = ActionMap(obs)
        idx, _, _ = act(model, s, am.mask, device, greedy=True)
        a = am.action_of(idx)
        if a is None:
            break
        acts.append(list(a))
        obs = env.step(a)
        g += 1
    if phase_of(obs) < target:
        return None
    return {"seed": seed, "acts": acts,
            "phase": phase_of(obs), "steps": g,
            "boss_hp": next((u["hp"] for u in obs.get("board", [])
                             if u["id"] == 9200 and u["own"] == 0), None),
            "board_n": len(obs.get("board", []))}


def replay_prefix(env, prefix, kw):
    """重放前缀，回到上阶段末尾的真实场面。返回 obs。"""
    obs = env.reset(seed=prefix["seed"], **env_kw(kw))
    for a in prefix["acts"]:
        if obs.get("done"):
            break
        obs = env.step(a)
    return obs


def eval_from_prefix(env, model, device, kw, games, prefix, max_steps, virtual):
    """阶段题面的贪心评估：每局重放同一前缀，从继承场面起算损血。"""
    wins, loss = 0, []
    for k in range(games):
        obs = replay_prefix(env, prefix, kw)
        if not obs.get("ok", True):
            continue
        hp0 = obs["hp"]
        lb = _loss_base(kw)
        g = 0
        while not obs["done"] and g < max_steps:
            g += 1
            s = encode_state(obs)
            am = ActionMap(obs)
            idx, _, _ = act(model, s, am.mask, device, greedy=True)
            a = am.action_of(idx)
            if a is None:
                break
            obs = env.step(a)
        wins += 1 if obs.get("result") == "胜利" else 0
        loss.append((hp0 - obs["hp"]) / lb * 100.0)
    n = max(1, games)
    return wins / n, (statistics.mean(loss) if loss else 0.0)


def collect_from_prefix(env, model, device, buf, kw, steps, rnd, prefix, max_steps, virtual):
    """阶段题面的采样：每局重放同一前缀，从继承场面起算损血梯度。"""
    stats = {"games": 0, "wins": 0, "hp_loss": 0.0}
    while not buf.full():
        obs = replay_prefix(env, prefix, kw)
        if not obs.get("ok", True):
            break
        hp0 = obs["hp"]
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
                dmg = max(0, prev_hp - nobs["hp"])
                rew = -dmg / lb * 100.0 * VIRTUAL_HP_LOSS_PER_PCT + VIRTUAL_STEP_COST
            else:
                rew = nobs["reward"]
            buf.add(s, am.mask, idx, logp, val, rew, nobs["done"])
            obs = nobs
        stats["games"] += 1
        stats["wins"] += 1 if obs.get("result") == "胜利" else 0
        stats["hp_loss"] += (hp0 - obs["hp"]) / lb * 100.0
    return stats


'''
d = d.replace(anchor, helper + anchor, 1)

# ── 2) argparse 加 --stage ───────────────────────────────────────────────
a = '    ap.add_argument("--max-steps", type=int, default=400,'
assert d.count(a) == 1, d.count(a)
d = d.replace(a, '    ap.add_argument("--stage", type=int, default=1, choices=[1, 2, 3],\n'
                  '                    help="3 阶段课程：2=继承1阶段场面, 3=继承2阶段场面（默认1=整局）")\n'
                  + a, 1)

# ── 3) 主循环：按组合生成前缀（目标阶段用冻结权重）；stage>1 才走 ────────
a = '        w0, l0 = fixed_eval(env, model, device, kw, args.games, max_steps=args.max_steps, virtual=args.virtual_hp)'
b = '''        prefix = None
        if args.stage > 1:
            prefix = make_prefix(env, model, device, kw, args.stage,
                                 87000 + ci * 104729, args.max_steps * 4, args.virtual_hp)
            if prefix is None:
                print("  组合%02d %-10s 阶段%d前缀未走到（跳过）" % (ci, e["level"][:10], args.stage), flush=True)
                continue
            print("  组合%02d %-10s 阶段%d前缀 %d步 本体hp=%s 场面%d单位" % (
                ci, e["level"][:10], args.stage, prefix["steps"],
                prefix["boss_hp"], prefix["board_n"]), flush=True)
        if prefix is not None:
            w0, l0 = eval_from_prefix(env, model, device, kw, args.games, prefix, args.max_steps, args.virtual_hp)
        else:
            w0, l0 = fixed_eval(env, model, device, kw, args.games, max_steps=args.max_steps, virtual=args.virtual_hp)'''
assert d.count(a) == 1, d.count(a)  # 初始 eval（循环内是关键字参数版）
d = d.replace(a, b, 1)

a = '            st = fixed_collect(env, model, device, buf, kw, args.steps, rnd, max_steps=args.max_steps, virtual=args.virtual_hp)'
b = '''            if prefix is not None:
                st = collect_from_prefix(env, model, device, buf, kw, args.steps, rnd, prefix, args.max_steps, args.virtual_hp)
            else:
                st = fixed_collect(env, model, device, buf, kw, args.steps, rnd, max_steps=args.max_steps, virtual=args.virtual_hp)'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

a = '                w, l = fixed_eval(env, model, device, kw, args.games, max_steps=args.max_steps, virtual=args.virtual_hp)'
b = '''                if prefix is not None:
                    w, l = eval_from_prefix(env, model, device, kw, args.games, prefix, args.max_steps, args.virtual_hp)
                else:
                    w, l = fixed_eval(env, model, device, kw, args.games, max_steps=args.max_steps, virtual=args.virtual_hp)'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

# ── 4) result 记录 stage/prefix ──────────────────────────────────────────
a = '        results.append({"level": e["level"], "tier": e.get("tier"),'
b = '''        results.append({"stage": args.stage,
                        "prefix": {k: prefix[k] for k in ("phase", "steps", "boss_hp", "board_n")} if prefix else None,
                        "level": e["level"], "tier": e.get("tier"),'''
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

# ── 5) meta 记 stage ─────────────────────────────────────────────────────
a = '                        "max_steps": args.max_steps,'
b = '                        "max_steps": args.max_steps, "stage": args.stage,'
assert d.count(a) == 1, d.count(a)
d = d.replace(a, b, 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(d)
print('PATCHED combo_train.py: +stage tools, default stage=1 无行为变化')
