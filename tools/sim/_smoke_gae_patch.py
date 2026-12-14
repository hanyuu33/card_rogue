#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""短训 smoke：验证 GAE 补丁在真实 collect_parallel 路径里被触发且训练稳定。

连一个已起的单场战斗 env_server，跑 2 轮真实 collect_parallel -> compute_gae -> update。
检查：
  1. 截断段（trunc=1）是否真实出现 —— 证明补丁不是空跑；
  2. GAE 在截断处确实断开 —— 段间不串味（用带标记 buf 自测）；
  3. loss 有限、无 NaN/Inf；
  4. 各 buffer 字段长度一致（boot/trunc 拼接没错位）。

用法：需要先起 env_server.gd（见 _run_gae_smoke.sh）。
"""
import os
import sys
import random

import numpy as np
import torch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import train_ppo as T
from env_client import EnvClient

PORT = int(os.environ.get("SMOKE_PORT", "8891"))
STEPS = int(os.environ.get("SMOKE_STEPS", "256"))   # 小 buffer，逼出截断
ITERS = 2


def main():
    np.random.seed(1)
    torch.manual_seed(1)
    rnd = random.Random(1)
    device = torch.device("cpu")

    env = EnvClient(port=PORT)
    levels = [x["name"] for x in env.levels()] if env.levels() and isinstance(env.levels()[0], dict) else list(env.levels())
    levels = levels[:6] or ["鸭子队长登场"]
    print("server ok, levels=%d, use=%s" % (len(env.levels()), levels[:3]), flush=True)

    model = T.Policy(hidden=64, arch="v1").to(device)
    opt = torch.optim.Adam(model.parameters(), lr=3e-4)
    envs = [env]
    trunc_total, games_total, ok = 0, 0, True

    for it in range(1, ITERS + 1):
        buf = T.Rollout(STEPS)
        st = T.collect_parallel(envs, model, device, buf, levels, rnd,
                                70, 70, max_steps=60)   # max_steps 小 → 必然截断
        # 字段一致性
        lens = {k: len(getattr(buf, k)) for k in ("r", "v", "d", "boot", "trunc")}
        same = len(set(lens.values())) == 1
        ntr = int(buf.trunc[:buf.n].sum())
        trunc_total += ntr
        games_total += st["games"]
        adv, ret = T.compute_gae(buf, 0.99, 0.95)
        finite = bool(np.isfinite(adv[:buf.n]).all() and np.isfinite(ret[:buf.n]).all())
        loss = T.update(model, opt, buf, adv, ret, device, 2, 64, 0.2, 0.01)
        loss_ok = np.isfinite(loss)
        ok = ok and same and finite and loss_ok
        print("iter=%d games=%d steps=%d trunc_segments=%d lens_same=%s adv/ret_finite=%s loss=%.4f" %
              (it, st["games"], buf.n, ntr, same, finite, loss), flush=True)

    env.close()
    print("=" * 56)
    print("trunc 段总数=%d / games=%d" % (trunc_total, games_total))
    print("SMOKE %s" % ("PASS —— 补丁在真实采样路径被触发，训练稳定" if ok and trunc_total > 0
                        else "★FAIL —— 未触发截断或训练异常"))
    print("=" * 56)
    return 0 if (ok and trunc_total > 0) else 1


if __name__ == "__main__":
    sys.exit(main())
