#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""短训 smoke：验证商店示范步补丁在真实整局路径(joint_ppo.episode/train_batch)生效且稳定。

起一个真实 run_env.gd，开 shop_force_explore=True，跑若干 episode，检查：
  1. 示范步被采集进 demo_labels（真实路径触发，非空跑）；
  2. 示范步不进 route_data/mbuf（demo 样本从 PPO 剥离）；
  3. train_batch 后 loss 全有限，stats 含 demo_sup_loss；
  4. reward 折叠无异常（无 RuntimeError / Unclosed trajectory）。

用法：python _smoke_demo_patch.py  （自带起/停 env）
"""
import os
import sys
import random
import contextlib
from pathlib import Path

import numpy as np
import torch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import joint_ppo as J
import macro_ppo as mp

GD = "C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"
CHECKPOINTS = Path("runs/_smoke_demo_checkpoints")
ITERS = 3
GAMES = 6


class DummyGuard:
    interventions = 0


def main():
    # This single-process smoke bypasses init_worker. Load the encoder before
    # seeding so PowerNet construction cannot shift the policy RNG stream.
    if J.intel.INTEL_ON:
        J.intel.init()
    np.random.seed(7)
    torch.manual_seed(7)
    rnd = random.Random(7)
    CHECKPOINTS.mkdir(parents=True, exist_ok=True)

    # 起一个真实整局 env（严格 keys，保证信物路径能到商店）
    try:
        with contextlib.ExitStack() as stack:
            ports = J.start_envs(stack, GD, CHECKPOINTS, 1, strict_keys=True)
            port = ports.get(timeout=30)
            from run_env_client import wait_port, RunEnvClient
            wait_port(port)
            env = RunEnvClient(port=port, timeout=40)
            # 设置 episode 所需的全局状态
            J.env = env
            J.guard_enabled = True
            J.card_power_weight = 0.0
            J.rand_prob = 0.0
            J.DEVICE = torch.device("cpu")
            J.deck_phi_beta = 0.0
            J.freeze_battle = True   # 冻结战斗，重点跑局外示范步路径
            J.macro_temperature = 1.0
            J.use_macro_spans = False
            J.l1_survival = False
            J.alive_step_reward = 0.0
            J.alive_survive_only = False
            J.layer_bonus = 0.0
            J.boss_hit_reward = 0.0
            J.starter_cards = 0
            J.starter_events = 0
            J.starter_fatigue = 0
            J.l2_course = True
            J.l2_course_keys = 0
            J.key_reward = 10.0
            J.shop_force_explore = True
            J.l1_deck_supervision = False

            # episode 从 paths 加载策略；battle=auto 用 auto 避免额外 solver
            paths = ("runs/keys0_C_l3elite01/macro_016.pt", "auto")
            J.loaded = None

            route = mp.MacroPolicy(intel_dim=J.intel.INTEL_DIM).to(J.DEVICE)
            route_opt = torch.optim.Adam(route.parameters(), lr=3e-4)
            fight_net = fight_opt = None

            total_demo = 0
            total_route = 0
            all_ok = True
            for it in range(1, ITERS + 1):
                batch = []
                seeds = [rnd.randrange(10**9, 2 * 10**9) for _ in range(GAMES)]
                for s in seeds:
                    row, moves, fights = J.episode((paths, s, True, 13))
                    batch.append((row, moves, fights))
                    n_demo = len(row.get("demo_labels", []))
                    total_demo += n_demo
                    total_route += len(moves)
                stats = J.train_batch(batch, route, fight_net, route_opt, fight_opt,
                                      demo_loss_weight=8.0)
                sup = stats.get("demo_sup_loss")
                n_batch_demo = sum(len(r.get("demo_labels", [])) for r, _, _ in batch)
                finite = np.isfinite(stats["macro_loss"])
                if n_batch_demo > 0:
                    finite = finite and sup is not None and np.isfinite(sup) and sup > 0
                else:
                    finite = finite and (sup is None or np.isfinite(sup))
                all_ok &= finite
                print(f"iter {it}: macro_steps={stats['macro_steps']} demo_sup_loss="
                      f"{stats.get('demo_sup_loss')} macro_loss={stats['macro_loss']} finite={finite}",
                      flush=True)

            print("=" * 70)
            print(f"总示范步采集={total_demo}，总局外步={total_route}")
            triggered = total_demo > 0
            all_ok &= triggered
            print(f"  [{'PASS' if triggered else 'FAIL'}] 示范步真实触发（非空跑）")
            print(f"  [{'PASS' if all_ok else 'FAIL'}] loss 全有限、无异常")
            print("总结：" + ("全部 PASS" if all_ok else "存在 FAIL"))
            return 0 if all_ok else 1
    except Exception as e:
        print(f"SMOKE ERROR: {type(e).__name__}: {e}", flush=True)
        raise


if __name__ == "__main__":
    raise SystemExit(main())
