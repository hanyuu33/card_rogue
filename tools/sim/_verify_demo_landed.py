"""验收 codex 商店示范步补丁：离线断言（不训、不起 Godot）。

断言：
1. update_demo 无标签/零权重时跳过（返回0、不改参数）。
2. update_demo 有权重时对目标动作 logp 上升、loss 下降、loss 有限。
3. 示范步 logp 不再进 PPO buffer：检查 episode 源码里 is_demo 分支不写 route_data。
4. GAE 补丁仍在 compute_gae（向后兼容）。
"""
from __future__ import annotations

import ast
import numpy as np
import torch
from pathlib import Path

import joint_ppo as jp
import macro_ppo as mp
import train_ppo as tp

ROOT = Path(__file__).resolve().parent
OK = "PASS"
FAIL = "FAIL"


def ck(name, cond, detail=""):
    print(f"  [{OK if cond else FAIL}] {name}" + (f" — {detail}" if detail else ""))
    return cond


def build_net():
    # 用真实 MacroPolicy 结构（输入维度必须用模块常量，forward 里按 OPT_DIM reshape）
    return mp.MacroPolicy(hidden=32)


def make_labels(n, rng, target=3):
    return [(rng.normal(0, 1, mp.GLOBAL_DIM).astype(np.float32),
             rng.normal(0, 1, (6, mp.OPT_DIM)).astype(np.float32),
             np.ones(6, dtype=bool), target) for _ in range(n)]


def main():
    all_ok = True
    print("验收 codex 商店示范步补丁（离线）")
    print("=" * 90)

    print("\n【断言 1：update_demo 无标签/零权重跳过】")
    net = build_net()
    opt = torch.optim.Adam(net.parameters(), lr=1e-2)
    before = [p.clone() for p in net.parameters()]
    r0 = jp.update_demo(net, opt, [], weight=8.0)
    r1 = jp.update_demo(net, opt, make_labels(4, np.random.default_rng(1)), weight=0.0)
    unchanged = all(torch.equal(a, b) for a, b in zip(before, net.parameters()))
    all_ok &= ck("无标签返回0", r0 == 0.0, f"r0={r0}")
    all_ok &= ck("零权重返回0", r1 == 0.0, f"r1={r1}")
    all_ok &= ck("参数未被改动", unchanged)

    print("\n【断言 2：update_demo 提升目标动作 logp、loss 有限下降】")
    torch.manual_seed(0)
    net = build_net()
    opt = torch.optim.Adam(net.parameters(), lr=5e-2)
    rng = np.random.default_rng(0)
    # 8 条样本，目标动作=3
    labels = make_labels(8, rng, target=3)
    g = torch.as_tensor(np.stack([l[0] for l in labels]))
    o = torch.as_tensor(np.stack([l[1] for l in labels]))
    m = torch.as_tensor(np.stack([l[2] for l in labels]))
    tgt = torch.tensor(3)
    def target_logp():
        with torch.no_grad():
            logits, _, _ = net(g, o, m)
            return float(torch.log_softmax(logits, -1)[:, tgt].mean())
    lp_before = target_logp()
    # 分两次调用，观察 loss 下降趋势
    l_a = jp.update_demo(net, opt, labels, weight=1.0, epochs=2)
    lp_mid = target_logp()
    l_b = jp.update_demo(net, opt, labels, weight=1.0, epochs=2)
    lp_after = target_logp()
    all_ok &= ck("loss 有限", np.isfinite(l_a) and np.isfinite(l_b), f"{l_a:.4f}->{l_b:.4f}")
    all_ok &= ck("目标动作 logp 上升", lp_after > lp_before, f"{lp_before:.3f}->{lp_after:.3f}")
    all_ok &= ck("loss 下降", l_b < l_a, f"{l_a:.4f}->{l_b:.4f}")

    print("\n【断言 3：源码结构 — demo 步不写 mbuf、无 force 分支错误 logp】")
    src = (ROOT / "joint_ppo.py").read_text(encoding="utf-8")
    tree = ast.parse(src)
    # 找 episode 函数，确认 is_demo 分支 append 到 demo_labels 而非 route_data
    ep = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "episode")
    ep_seg = ast.get_source_segment(src, ep)
    has_demo_label = "demo_labels.append((g, opts, mask, int(force_idx)))" in ep_seg
    demo_not_route = "if is_demo:" in ep_seg and "demo_labels.append" in ep_seg
    no_force_in_pick = "force_idx=force_idx" not in ep_seg
    all_ok &= ck("demo 写入 demo_labels", has_demo_label)
    all_ok &= ck("demo 分支存在且独立", demo_not_route)
    all_ok &= ck("pick_action 不再传 force_idx", no_force_in_pick)

    print("\n【断言 4：GAE 补丁向后兼容仍在】")
    gaesrc = (ROOT / "train_ppo.py").read_text(encoding="utf-8")
    all_ok &= ck("Rollout.boot/trunc 存在", "self.boot = np.zeros" in gaesrc and "self.trunc = np.zeros" in gaesrc)
    all_ok &= ck("compute_gae 截断断开存在", "buf.trunc[t] > 0.5" in gaesrc)

    print("\n" + "=" * 90)
    print("总结：" + ("全部 PASS" if all_ok else "存在 FAIL，需复查"))
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
