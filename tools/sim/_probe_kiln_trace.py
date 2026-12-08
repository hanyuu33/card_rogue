# -*- coding: utf-8 -*-
"""鸭子窑 win=0 精细探针：追踪窑血/陶瓷鸭数/敌方本体HP，定位卡点。"""
import json, sys
sys.path.insert(0, '.')
from env_client import EnvClient
from encode import encode_state, ActionMap
from train_ppo import Policy, act
import torch

B = 'runs/'
pool = json.load(open(B + '_combo_ctx_wave2.json', encoding='utf-8'))['runs']
e = [x for x in pool if x['level'] == '鸭子窑'][0]
print('题面 level=%s deck_n=%d judge_win=%.2f' % (
    e['level'], len(e['deck']), e['judge_win']))

env = EnvClient(port=8814)
kw = dict(level=e['level'], hp=1000000, max_hp=1000000,
          relics=e.get('relics', []), difficulty=e.get('difficulty', 0),
          deck_cards=e['deck_cards'])
m = torch.load(B + 'ppo_v19/best.pt', map_location='cpu', weights_only=False)
model = Policy(384, 'v2'); model.load_state_dict(m['model']); model.eval()

def board_stat(obs):
    board = obs.get('board', [])
    kiln = [u for u in board if isinstance(u, dict) and u.get('id') == 9025]
    ducks = [u for u in board if isinstance(u, dict) and u.get('id') == 9026]
    return len(kiln), sum(u.get('hp', 0) for u in kiln), len(ducks)

obs = env.reset(seed=92000, **kw)
print('board sample', json.dumps(obs['board'][:1], ensure_ascii=False)[:300])
k, kh, d = board_stat(obs)
print('step   0 窑=%d/%dhp 陶瓷鸭=%d 本体=%s/%s done=%s' % (
    k, kh, d, obs.get('hp_opp'), obs.get('max_hp_opp'), obs['done']))

g = 0
while not obs['done'] and g < 120:
    g += 1
    s = encode_state(obs); am = ActionMap(obs)
    idx, _, _ = act(model, s, am.mask, 'cpu', greedy=True)
    a = am.action_of(idx)
    if a is None:
        print('no action @', g); break
    obs = env.step(a)
    if g % 20 == 0:
        k, kh, d = board_stat(obs)
        print('step %3d 窑=%d/%dhp 陶瓷鸭=%d 本体=%s/%s 玩家=%d done=%s result=%s' % (
            g, k, kh, d, obs.get('hp_opp'), obs.get('max_hp_opp'),
            obs['hp'], obs['done'], obs.get('result')))

k, kh, d = board_stat(obs)
print('FINAL step=%d 窑=%d/%dhp 陶瓷鸭=%d 本体=%s/%s done=%s result=%s' % (
    g, k, kh, d, obs.get('hp_opp'), obs.get('max_hp_opp'),
    obs['done'], obs.get('result')))
