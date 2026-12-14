"""Offline CPU regression for collect_parallel and compute_gae. No server or weights."""
import random
import sys
import unittest
from pathlib import Path

import numpy as np
import torch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import train_ppo as T
from _verify_gae_landed import make_real_buf


class Battle:
    def __init__(self, hp, terminal, shift):
        self.initial = hp
        self.terminal = terminal
        self.shift = shift
        self.episode = 0

    def reset(self, **kwargs):
        self.episode += 1
        self.t = 0
        self.hp = self.initial - 10 * (self.episode - 1)
        return self.obs()

    def obs(self):
        return dict(hp=self.hp, max_hp=100, actions=[["end", 0, 0]],
                    done=self.terminal and self.t == 2, reward=0.3 + self.shift)

    def step(self, action):
        if action != ["end", 0, 0]:
            raise ValueError(action)
        self.t += 1
        self.hp -= 1
        return self.obs()


def hp_policy(x):
    # Value is current HP fraction, so pre-step and post-step values differ.
    return x.new_zeros((len(x), T.ACTION_DIM)), x[:, 1]


def sample(shift):
    buf = T.Rollout(6)
    stats = T.collect_parallel(
        [Battle(70, False, 0), Battle(50 + shift, True, shift)],
        hp_policy, torch.device("cpu"), buf, ["fixture"], random.Random(7),
        max_steps=2)
    return buf, stats


class TestGAE(unittest.TestCase):
    def test_absolute_targets(self):
        for done, expected in [(0, [0.297, 0.597]), (1, [0, 0.3])]:
            with self.subTest(done=done):
                buf = make_real_buf([0.3], [0.3], [done],
                                    trunc=[1 - done], boot=[0.3 * (1 - done)])
                adv, ret = T.compute_gae(buf, 0.99, 0.95)
                np.testing.assert_allclose([adv[0], ret[0]], expected, atol=1e-6, rtol=0)

    def test_parallel_boundaries(self):
        outputs = []
        for shift in (0, 5):
            buf, stats = sample(shift)
            self.assertEqual((buf.n, stats["steps"], stats["games"]), (6, 6, 4))
            # Each worker collects two steps then one capacity-limited step.
            # Worker 2 terminates exactly at max_steps in its first battle.
            np.testing.assert_array_equal(buf.d, [0, 0, 0, 0, 1, 0])
            np.testing.assert_array_equal(buf.trunc, [0, 1, 1, 0, 0, 1])
            boots = np.array([0, .68, .59, 0, 0, (39 + shift) / 100])
            np.testing.assert_allclose(buf.boot, boots, atol=1e-6, rtol=0)
            adv, ret = T.compute_gae(buf, 0.99, 0.95)
            # Hand-computed with gamma=.99, lambda=.95, including non-boundary steps.
            targets = np.array([1.2494496, .9732, .8841] + (
                [.606405, .3, .6861] if shift == 0 else [10.311381, 5.3, 5.7356]))
            np.testing.assert_allclose(ret, targets, atol=1e-6, rtol=0)
            np.testing.assert_allclose(adv, targets - buf.v, atol=1e-6, rtol=0)
            outputs.append((adv, ret))
        for base, changed in zip(*outputs):
            self.assertFalse(np.array_equal(base[3:], changed[3:]))
            np.testing.assert_array_equal(base[:3], changed[:3])


if __name__ == "__main__":
    unittest.main()
