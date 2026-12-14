"""Opt-in live regression. Run from tools/sim in a fresh git archive.
Supply matching .godot/global_script_class_cache.cfg or import the project first.
Reserve localhost:8891 exclusively. From archive root run Godot 4.3 with
--headless --path . --script res://tools/sim/env_server.gd --port=8891
Set SIM_OBS_CTX=1 SIM_INTEL=1 SIM_OBS_LEVEL=0 before starting both processes.
Run python -I -B -X utf8 _test_gae_live.py with ROUNDS_MAX_STEPS/ROUNDS_ITERS
60/3, 20/2, 1/2. At 20/1 ROUND_FAULT=boot or noop must fail specifically
at terminal_value or adam. Clear ROUND_FAULT and repeat 20/2. No checkpoints.
"""
import os
import random
import sys
from copy import deepcopy

import numpy as np
import torch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import train_ppo as T
from env_client import EnvClient

MAX_STEPS = int(os.getenv("ROUNDS_MAX_STEPS", "60"))
ITERS = int(os.getenv("ROUNDS_ITERS", "3"))
G = 0.99
episodes = []
fault = os.getenv("ROUND_FAULT", "")


def check(ok, tag):
    if not ok:
        raise RuntimeError("AUDIT_FAIL " + tag)


class Trace(EnvClient):
    def reset(self, *args, **kwargs):
        obs = super().reset(*args, **kwargs)
        episodes.append([deepcopy(obs)])
        return obs

    def step(self, action):
        obs = super().step(action)
        episodes[-1].append(deepcopy(obs))
        return obs


@torch.no_grad()
def verify(model, buf, ret):
    n = buf.n
    check(n == 256 and len(episodes) >= 2, "coverage")
    i = cap = full = natural = 0
    errors = []
    for ep in episodes:
        length = len(ep) - 1
        check(0 < length <= MAX_STEPS, "length")
        for j, obs in enumerate(ep[1:], 1):
            done = bool(obs["done"])
            end = j == length
            check(i < n and (end or not done), "early_done")
            check(buf.d[i] == done and buf.trunc[i] == (end and not done), "flags")
            check(np.array_equal(buf.s[i], T.encode_state(ep[j-1])), "state")
            if done:
                natural += 1
            elif end:
                if length == MAX_STEPS:
                    cap += 1
                else:
                    check(i == n-1, "short_interior")
                    full += 1
                v = model(torch.from_numpy(T.encode_state(obs))[None])[1].item()
                if fault == "boot" and not errors:
                    buf.boot[i] += 1
                errors.append(abs(float(buf.boot[i]) - v))
                check(np.isfinite(v) and errors[-1] <= 1e-5, "terminal_value")
                check(abs(float(ret[i]) - (float(buf.r[i]) + G*v)) <= 1e-5, "target")
            i += 1
    check(i == n and errors, "trace")
    if MAX_STEPS == 1:
        check(cap == n, "stress")
    if MAX_STEPS == 20:
        check(cap > 0 and full == 1, "mixed")
    if MAX_STEPS == 60:
        check(natural > 0 and full == 1, "tail")
    masks = torch.from_numpy(buf.m[:n])
    acts = torch.from_numpy(buf.a[:n]).long()
    check((acts >= 0).all() and (acts < masks.size(1)).all(), "action_range")
    check((masks.sum(1) >= 2).any() and masks[torch.arange(n), acts].all(), "actions")
    logits = model(torch.from_numpy(buf.s[:n]))[0]
    lp = logits.masked_fill(~masks, -torch.inf).log_softmax(1)[torch.arange(n), acts]
    check(torch.isfinite(lp).all() and (lp - torch.from_numpy(buf.lp[:n])).abs().max() <= 1e-5, "old_logp")
    print("TRACE", natural, cap, full, "max_boot_error", max(errors))
    episodes.clear()


def audited(model, opt, buf, adv, ret, device):
    verify(model, buf, ret)
    params = list(model.parameters())
    before = {p: p.detach().clone() for p in params}
    steps = {p: int(opt.state.get(p, {}).get("step", 0)) for p in params}
    norms = []

    def record(*unused):
        check(all(p.grad is not None and torch.isfinite(p.grad).all() for p in params), "grad")
        norms.append(sum(p.grad.square().sum().item() for p in params)**0.5)
        check(np.isfinite(norms[-1]) and norms[-1] > 0, "grad_norm")

    entropy = []
    hook = opt.register_step_pre_hook(record)
    try:
        loss = 0. if fault == "noop" else T.update(model, opt, buf, adv, ret, device, 2, 64, 0.2, 0.01, ent_out=entropy)
    finally:
        hook.remove()
    check(len(norms) == 8 and all(int(opt.state[p]["step"]) == steps[p]+8 for p in params), "adam")
    check(all(torch.isfinite(p).all() for p in params), "params")
    for head in (model.pi, model.v):
        check(any(not torch.equal(before[p], p) for p in head.parameters()), "head")
    check(np.isfinite(loss) and len(entropy) == 1 and np.isfinite(entropy[0]), "loss_entropy")
    print("UPDATE adam=8 both_heads=changed grad_range", min(norms), max(norms))
    return loss


def main():
    check(fault in ("", "boot", "noop") and MAX_STEPS in (1, 20, 60) and ITERS > 0, "config")
    check([os.getenv(k) for k in ("SIM_OBS_CTX", "SIM_INTEL", "SIM_OBS_LEVEL")] == ["1", "1", "0"], "obs")
    np.random.seed(1)
    torch.manual_seed(1)
    rnd = random.Random(1)
    device = torch.device("cpu")
    env = Trace(port=8891)
    try:
        raw = env.levels()
        check(len(raw) >= 6, "levels")
        levels = [x["name"] if isinstance(x, dict) else x for x in raw[:6]]
        model = T.Policy(hidden=64, arch="v1").to(device)
        opt = torch.optim.Adam(model.parameters(), lr=3e-4)
        for _ in range(ITERS):
            buf = T.Rollout(256)
            T.collect_parallel([env], model, device, buf, levels, rnd, 70, 70, max_steps=MAX_STEPS)
            adv, ret = T.compute_gae(buf, G, 0.95)
            audited(model, opt, buf, adv, ret, device)
    finally:
        env.close()
    print("GAE_LIVE_OK", ITERS, MAX_STEPS)


if __name__ == "__main__":
    main()
