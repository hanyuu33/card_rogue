# -*- coding: utf-8 -*-
"""店长 12-08：把所有"龟缩超时"关纳入虚拟满损血范式 + 训练产出新战斗器。

判据（runs/_timeout_levels.json，虚拟血量 120 步 × 6 局）：
  超时率 >= 0.33 且 损血 < 30%  → 龟缩关（19 关，含鸭子窑）
  启示者 30.9% / 量产铁砧 98.7% / 废料场 136.9% / 龙族巢穴 32.6% → 机制墙或硬仗，单列不纳。

改动全部默认关闭或向后兼容：
  * VIRTUAL_GOALS 扩展只在 --virtual-hp 时生效；非虚拟的巡检线 goal_of 返回 None。
  * 启示者不在表里 → 三阶段 stage2/3 重读文件时 reward 逐字不变。
  * --save-ckpt 默认空 → 不保存，老命令行为不变。
"""
import io

P = 'E:/work/card_rogue/tools/sim/combo_train.py'
d = io.open(P, encoding='utf-8', newline='').read()

# ── 1) VIRTUAL_GOALS 扩展 ──
a = '''VIRTUAL_GOALS = {
    "鸭子窑": {"target_id": 9025, "goal_bonus": 7.0, "timeout_full_loss": True},
}'''
TIMEOUT_LEVELS = [
    '鸭子窑', '普罗诺亚之影', '机械巨鸭', '队长与巫师', '计量工坊',
    '鸭之暗面', '鸭蛋投手', '弓手与骑士', '巫师的召唤', '重锤阵线',
    '恶魔鸭', '哈气骑士团', '远古虚骨龙', '巨炮防线', '使魔鸭群',
    '骑士冲锋', '白魔法鸭护阵', '鸭子队长登场', '百臂工场',
]
lines = ['VIRTUAL_GOALS = {',
         '    "鸭子窑": {"target_id": 9025, "goal_bonus": 7.0, "timeout_full_loss": True},']
for lv in TIMEOUT_LEVELS:
    if lv == '鸭子窑':
        continue
    lines.append('    "%s": {"timeout_full_loss": True},' % lv)
lines.append('}')
b = '\n'.join(lines)
assert d.count(a) == 1, ('VIRTUAL_GOALS', d.count(a))
d = d.replace(a, b, 1)

# ── 2) target_id 缺失保护（无目标关只做超时满损血）──
a = '''    tid = goal["target_id"]
    tb, tm = _target_hp(prev_obs, tid)
    ta, _ = _target_hp(nobs, tid)
    if tb > ta:
        rew += (tb - ta) / tm * float(goal["goal_bonus"])'''
b = '''    tid = goal.get("target_id")
    if tid is not None:
        tb, tm = _target_hp(prev_obs, tid)
        ta, _ = _target_hp(nobs, tid)
        if tb > ta:
            rew += (tb - ta) / tm * float(goal.get("goal_bonus", 7.0))'''
assert d.count(a) == 1, ('target_id guard', d.count(a))
d = d.replace(a, b, 1)

# ── 3) 新增 --save-ckpt 参数 ──
a = '''    ap.add_argument("--max-steps", type=int, default=400,
                    help="每局步数上限（虚拟模式的死循环停止条件；默认 400）")
    args = ap.parse_args()'''
b = '''    ap.add_argument("--max-steps", type=int, default=400,
                    help="每局步数上限（虚拟模式的死循环停止条件；默认 400）")
    ap.add_argument("--save-ckpt", default="",
                    help="训练产出战斗器权重目录：每组合存 .pt，最后平均成 new_solver.pt（供 policy: 加载）")
    args = ap.parse_args()'''
assert d.count(a) == 1, ('arg', d.count(a))
d = d.replace(a, b, 1)

# ── 4) 每组合结束存一份权重 ──
a = '''        _dump_results(args, results, t_all, final=False)

    _dump_results(args, results, t_all, final=True)'''
b = '''        if args.save_ckpt:
            os.makedirs(args.save_ckpt, exist_ok=True)
            _pt = os.path.join(args.save_ckpt, "%02d_%s.pt" % (ci, e["level"]))
            torch.save({"model": model.state_dict(), "iter": 0,
                        "arch": args.arch, "hidden": args.hidden,
                        "level": e["level"], "combo": ci}, _pt)

        _dump_results(args, results, t_all, final=False)

    if args.save_ckpt and results:
        import glob
        _files = sorted(glob.glob(os.path.join(args.save_ckpt, "[0-9][0-9]_*.pt")))
        if _files:
            _acc = None
            for _f in _files:
                _sd = torch.load(_f, map_location="cpu", weights_only=False)["model"]
                if _acc is None:
                    _acc = {k: v.clone().float() for k, v in _sd.items()}
                else:
                    for _k in _acc:
                        _acc[_k] += _sd[_k].float()
            for _k in _acc:
                _acc[_k] /= len(_files)
            torch.save({"model": _acc, "iter": 0, "arch": args.arch,
                        "hidden": args.hidden, "level": "AVG",
                        "source": [os.path.basename(f) for f in _files]},
                       os.path.join(args.save_ckpt, "new_solver.pt"))
            print("新战斗器 → %s/new_solver.pt（%d 份权重平均）" % (
                args.save_ckpt, len(_files)), flush=True)

    _dump_results(args, results, t_all, final=True)'''
assert d.count(a) == 1, ('save ckpt', d.count(a))
d = d.replace(a, b, 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(d)
print('OK: 龟缩关 %d 个 + target_id 保护 + --save-ckpt(权重平均)' % len(TIMEOUT_LEVELS))
