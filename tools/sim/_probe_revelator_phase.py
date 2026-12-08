# -*- coding: utf-8 -*-
"""探针：确认启示者阶段信号（enemy_effects_ids 9201/9202/9203）+ 转阶段前缀可抓。
用 8815 独立 env，不碰 wave2(8814)/巡检线。跑几局 greedy，记录每次阶段切换的步号、
当时本体血量、场面单位数、效果卡，验证「重放前缀继承场面」的地基。
"""
import io, json, sys, random, time
sys.path.insert(0, 'E:/work/card_rogue/tools/sim')
from env_client import EnvClient
from combo_train import ensure_env
from encode import encode_state, ActionMap
from train_ppo import Policy, act
import torch

SIM = 'E:/work/card_rogue/tools/sim/'
B = SIM + 'runs/'
PORT = 8815
ensure_env(PORT)
env = EnvClient(port=PORT)

# 用启示者原卡组（wave2 之外的旧 low 池第0套，或 pool 里任一套启示者）
low = json.load(io.open(B + '_combo_ctx_low.json', encoding='utf-8'))['runs']
ent = next(r for r in low if r['level'] == '启示者')
m = torch.load(B + 'ppo_v19/best.pt', map_location='cpu', weights_only=False)
model = Policy(384, 'v2'); model.load_state_dict(m['model']); model.eval()

def phase_of(obs):
    eff = obs.get('enemy_effects_ids', [])
    if 9203 in eff: return 3
    if 9202 in eff: return 2
    if 9201 in eff: return 1
    return 0

def boss_hp(obs):
    for u in obs.get('board', []):
        if u['id'] == 9200 and u['own'] == 0:
            return u['hp']
    return None

kw = dict(level=ent['level'], hp=int(ent['hp']), max_hp=int(ent['max_hp']),
          relics=[int(x) for x in ent['relics']], difficulty=int(ent.get('difficulty', 0)),
          deck_cards=ent['deck_cards'])
for g in range(3):
    seed = 70000 + g * 131
    obs = env.reset(seed=seed, **kw)
    prev = phase_of(obs)
    print('局%d seed=%d 起手 phase=%d 本体hp=%s 敌效果=%s' % (
        g, seed, prev, boss_hp(obs), obs.get('enemy_effects_ids')), flush=True)
    steps = 0
    marks = []
    while not obs.get('done') and steps < 200:
        s = encode_state(obs); am = ActionMap(obs)
        idx, _, _ = act(model, s, am.mask, 'cpu', greedy=True)
        a = am.action_of(idx)
        if a is None:
            break
        obs = env.step(a)
        steps += 1
        cur = phase_of(obs)
        if cur != prev:
            nboard = len(obs.get('board', []))
            marks.append(dict(step=steps, from_phase=prev, to_phase=cur,
                              boss_hp=boss_hp(obs), board_n=nboard,
                              enemy_effects=obs.get('enemy_effects_ids')))
            print('  → %d步 phase %d→%d 本体hp=%s 场面%d单位 敌效果=%s' % (
                steps, prev, cur, boss_hp(obs), nboard, obs.get('enemy_effects_ids')), flush=True)
            prev = cur
    print('  结束 %d步 result=%s 末phase=%d' % (steps, obs.get('result'), phase_of(obs)), flush=True)
print('DONE')
