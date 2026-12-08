# -*- coding: utf-8 -*-
"""启示者三阶段课程接力（店长 12-08 口径）：
  阶段1 = 整局虚拟血量训练（v19/best 起点）；
  阶段2 = 继承阶段1通过例的残局场面（前缀重放）；
  阶段3 = 继承阶段2通过例的残局场面（前缀重放）。
策略继承（12-08 14:46 补齐）：阶段N 的 --ckpt = 阶段N-1 训出的 new_solver.pt，
即前缀用「上一阶段训出来的战斗器」greedy 从开局打到目标阶段，不只是场面继承，
连「用谁打出的通过例」也逐阶段继承。每阶段 --save-ckpt 存本阶段战斗器。
即「阶段N 的通过例」= 阶段N-1 战斗器成功推进到 N+1 阶段的那条路径，场面原样继承。
wave2 已 DONE（历史等待逻辑保留），用 8816 独立端口，不抢核，不碰 v19 巡检线。
"""
import io, json, os, subprocess, sys, time

SIM = 'E:/work/card_rogue/tools/sim/'
B = SIM + 'runs/'
PY = sys.executable
PORT = 8816
WAVE2_LOG = B + '_combo_ctx_wave2_vh_30.log'
WAVE2_DONE = 'DONE →'
DECKS = B + '_revelator_4decks.json'

# ── 1) 挑 4 套启示者卡组（不同张数优先，全 judge_win<0.5）──────────────
pool = json.load(io.open(B + '_pool_s29ctx_d0.json', encoding='utf-8'))['runs']
ver = json.load(io.open(B + '_ctx_verdict_d0.json', encoding='utf-8'))['results']
vi = {int(r['i']): r for r in ver}

def winof(r):
    vd = r.get('verdict')
    return float(vd.get('win', 0)) if isinstance(vd, dict) else 0.0

aps = [(i, p, winof(vi[i])) for i, p in enumerate(pool)
       if p['level'] == '启示者' and i in vi and winof(vi[i]) < 0.5]
aps.sort(key=lambda x: (x[2], len(x[1]['deck'])))
picked, seen = [], set()
for i, p, w in aps:
    n = len(p['deck'])
    if n in seen:
        continue
    seen.add(n)
    picked.append((i, p, w))
    if len(picked) >= 4:
        break
for i, p, w in aps:
    if any(p is x[1] for x in picked):
        continue
    picked.append((i, p, w))
    if len(picked) >= 4:
        break

runs = []
for i, p, w in picked:
    e = dict(p)
    e['judge_win'] = round(w, 4)
    e['judge_index'] = i
    runs.append(e)
with io.open(DECKS, 'w', encoding='utf-8', newline='\n') as f:
    json.dump({'meta': {'note': '启示者4套：三阶段课程，张数优先多样',
                        'source': 'runs/_pool_s29ctx_d0.json'}, 'runs': runs},
              f, ensure_ascii=False, indent=1)
print('启示者卡组池 %d 套：' % len(runs),
      [(e['judge_index'], len(e['deck']), e['judge_win']) for e in runs], flush=True)

# ── 2) 等 wave2 腾核（日志出 DONE 即收；90 分钟上限防死等）──────────────
t0 = time.time()
while time.time() - t0 < 5400:
    if os.path.exists(WAVE2_LOG):
        tail = io.open(WAVE2_LOG, encoding='utf-8', errors='replace').read()[-2000:]
        if WAVE2_DONE in tail:
            print('wave2 已 DONE，开始三阶段课程', flush=True)
            break
    time.sleep(20)
else:
    print('wave2 等超时（90min），放弃接力', flush=True)
    raise SystemExit(1)

# ── 3) 依次跑阶段 1 / 2 / 3（策略逐阶段继承）────────────────────────────
# 不用 --resume：每阶段从头跑，保证 save-ckpt 的每套 pt 齐全、平均出的
# new_solver.pt 完整（旧 stage1 没存权重，断点续跑只会得到残缺战斗器）。
base = [PY, '-u', 'combo_train.py', '--decks', DECKS,
        '--virtual-hp', '--max-steps', '120', '--per-combo', '30',
        '--steps', '2048', '--eval-every', '5', '--games', '12',
        '--port', str(PORT)]
CKPT_STAGE1 = 'runs/ppo_v19/best.pt'  # 阶段1 起点冻结 v19/best
for stage in (1, 2, 3):
    out = B + '_revelator_stage%d.json' % stage
    logp = B + '_revelator_stage%d.log' % stage
    ckpt_dir = B + '_ckpt_stage%d' % stage
    solver = ckpt_dir + '/new_solver.pt'
    # 阶段N 的起点 = 阶段N-1 训出的战斗器（阶段1 用 v19/best）
    ckpt_in = CKPT_STAGE1 if stage == 1 else (B + '_ckpt_stage%d/new_solver.pt' % (stage - 1))
    if stage > 1 and not os.path.exists(ckpt_in):
        print('阶段%d 缺上一阶段战斗器 %s，停止接力' % (stage, ckpt_in), flush=True)
        raise SystemExit(2)
    cmd = base + ['--stage', str(stage), '--ckpt', ckpt_in,
                  '--save-ckpt', ckpt_dir, '--out', out]
    env = os.environ.copy()
    env['SIM_OBS_CTX'] = '1'
    print('=== 阶段%d 启动 %s ===' % (stage, ' '.join(cmd[2:])), flush=True)
    with io.open(logp, 'ab') as lf:
        lf.write(('=== 续跑(策略继承: %s) %s ===\n' % (ckpt_in, time.strftime('%H:%M:%S'))).encode('utf-8'))
        lf.flush()
        rc = subprocess.call(cmd, cwd=SIM, stdout=lf, stderr=subprocess.STDOUT, env=env)
    print('阶段%d 结束 rc=%d → %s' % (stage, rc, out), flush=True)
    if rc != 0:
        print('阶段%d 异常，停止后续接力' % stage, flush=True)
        raise SystemExit(rc)
    if not os.path.exists(solver):
        print('阶段%d 未产出 %s，停止后续接力' % (stage, solver), flush=True)
        raise SystemExit(3)
    print('阶段%d 战斗器 %s 就绪，作为阶段%d 起点' % (stage, solver, stage + 1), flush=True)
print('=== 三阶段课程全收 ===', flush=True)
