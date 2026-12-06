# -*- coding: utf-8 -*-
"""编码层自检（R1003）：维度、值域、掩码一致性、往返一致、耗时。

判定标准（都会打印）：
  1. encode_state 出来是 float32[STATE_DIM]，无 NaN，值都在 [0,1]；
  2. ActionMap 的 mask 数量 == 去重后的合法动作数，且 idx2act 与 obs["actions"] 对得上；
  3. 一整局（含 pick）每一步都能编码，且掩码里**至少有 1** 个合法动作；
  4. 编码耗时足够低（不成为吞吐瓶颈 —— 服务端一步约 0.9ms）。
"""

import sys
import time

import numpy as np

from encode import (ACTION_DIM, ActionMap, STATE_DIM, action_to_index,
                    encode_state, legal_action_indices)
from env_client import EnvClient
from pick_smoke import DECK

fail = []


def check(cond, msg):
    if not cond:
        fail.append(msg)
        print("  [FAIL] %s" % msg)
    return cond


def audit_obs(obs, tag=""):
    v = encode_state(obs)
    check(v.shape == (STATE_DIM,), "%s 维度 %s != %d" % (tag, v.shape, STATE_DIM))
    check(v.dtype == np.float32, "%s dtype %s" % (tag, v.dtype))
    check(not np.isnan(v).any(), "%s 有 NaN" % tag)
    check(v.min() >= 0.0 and v.max() <= 1.0, "%s 值域越界 [%.3f, %.3f]" % (tag, v.min(), v.max()))
    am = ActionMap(obs)
    acts = obs.get("actions") or []
    uniq = {(a[0], a[1], a[2]) for a in acts}
    check(len(am) == len(uniq), "%s mask %d != 去重动作 %d" % (tag, len(am), len(uniq)))
    check(len(am) > 0, "%s 没有合法动作（对局未结束）" % tag)
    for i, a in am.idx2act.items():
        check(action_to_index(a, obs.get("pending_id", -1)) == i, "%s 往返不一致 idx=%d" % (tag, i))
    check(ACTION_DIM > 0, "ACTION_DIM")
    return v, am


def main():
    env = EnvClient()
    print("STATE_DIM=%d  ACTION_DIM=%d" % (STATE_DIM, ACTION_DIM))

    # ── 1. 单个观测
    o = env.reset(level="爆炎鸭阵", seed=88001, hp=70, deck_ids=DECK)
    print("\n[单帧] 回合 %s 手牌 %d 动作 %d" % (o["turn"], len(o["hand"]), len(o["actions"])))
    v, am = audit_obs(o, "reset")
    print("  状态非零维 %d/%d，掩码 %d 个" % (int((v != 0).sum()), STATE_DIM, int(am.mask.sum())))
    top = np.argsort(-v)[:6]
    print("  分量最大的 6 维：%s" % [(int(i), round(float(v[i]), 3)) for i in top])

    # ── 2. 整局（含 pick），统计编码覆盖
    import random
    rnd = random.Random(1)
    steps = 0
    picks = 0
    max_acts = 0
    while not o["done"] and steps < 400:
        v, am = audit_obs(o, "step%d" % steps)
        max_acts = max(max_acts, len(am))
        acts = o["actions"]
        a = rnd.choice(acts)
        if a[0] == "pick":
            picks += 1
        o = env.step(a)
        steps += 1
    print("\n[整局] %d 步（其中 pick %d）│ 最大合法动作数 %d │ 结果 %s"
          % (steps, picks, max_acts, o.get("result") or o.get("reason")))

    # ── 3. 编码耗时
    o = env.reset(level="爆炎鸭阵", seed=88002, hp=70, deck_ids=DECK)
    n = 2000
    t0 = time.perf_counter()
    for _ in range(n):
        encode_state(o)
    dt = time.perf_counter() - t0
    t1 = time.perf_counter()
    for _ in range(n):
        ActionMap(o)
    dt2 = time.perf_counter() - t1
    print("\n[耗时] encode_state %.1f µs/次 │ ActionMap %.1f µs/次 │ 合计 %.1f µs（服务端一步 ≈ 900 µs）"
          % (dt * 1e6 / n, dt2 * 1e6 / n, (dt + dt2) * 1e6 / n))

    env.close()
    print("\n%s" % ("编码层自检通过。" if not fail else "!!! %d 项失败" % len(fail)))
    return 0 if not fail else 1


if __name__ == "__main__":
    sys.exit(main())
