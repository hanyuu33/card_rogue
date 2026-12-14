#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""验收：直接对落地后的 train_ppo.compute_gae + Rollout 重跑边界判据。

与 _verify_gae_boundary.py 的区别：那个用独立 compute_gae_seg 演示修复原理，
这个直接 import 改后的真实代码，确认补丁 A-D 真的落地生效、且向后兼容。

判据：改 B 的 reward/value，A 段 GAE 变化须 <= 1e-6。
不启 Godot、不训练。
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import train_ppo as T

GAMMA, LAM, TOL = 0.99, 0.95, 1e-6
RA, VA = [0.1, 0.2, 0.3], [0.5, 0.4, 0.3]
RB, VB = [1.0, 1.0, 2.0], [0.2, 0.1, 0.0]
RB2, VB2 = [5.0, -3.0, 9.0], [0.9, 0.8, 0.0]


def make_real_buf(r, v, d, trunc=None, boot=None):
    """用真实 Rollout 类，直接灌字段（绕过 add，便于精确构造边界）。"""
    b = T.Rollout(len(r))
    b.n = len(r)
    b.r[:len(r)] = np.asarray(r, dtype=np.float32)
    b.v[:len(r)] = np.asarray(v, dtype=np.float32)
    b.d[:len(r)] = np.asarray(d, dtype=np.float32)
    if trunc:
        b.trunc[:len(r)] = np.asarray(trunc, dtype=np.float32)
    if boot:
        b.boot[:len(r)] = np.asarray(boot, dtype=np.float32)
    return b


def delta_real(d, trunc=None, boot=None):
    d = d + [0, 0, 1]
    tr = ([0, 0, trunc] + [0, 0, 0]) if trunc is not None else None
    bo = ([0, 0, boot] + [0, 0, 0]) if boot is not None else None
    b1 = make_real_buf(RA + RB, VA + VB, d, tr, bo)
    b2 = make_real_buf(RA + RB2, VA + VB2, d, tr, bo)
    a1 = T.compute_gae(b1, GAMMA, LAM)[0]
    a2 = T.compute_gae(b2, GAMMA, LAM)[0]
    return float(np.max(np.abs(a1[:3] - a2[:3])))


def main():
    print("=" * 66)
    print("落地验收：真实 train_ppo.compute_gae + Rollout")
    print("=" * 66)
    # 结构自检
    probe = T.Rollout(4)
    print("  Rollout 有 boot 字段: %s ; trunc 字段: %s" %
          (hasattr(probe, "boot"), hasattr(probe, "trunc")))

    rows = []
    d0 = delta_real([0, 0, 1])                 # 真终止对照
    d1 = delta_real([0, 0, 0])                 # 截断但未回填 boot/trunc（旧行为）
    d2 = delta_real([0, 0, 0], trunc=1, boot=0.3)  # 正确标记截断
    rows.append(("真终止 d=1（对照）", d0, True))
    rows.append(("截断未回填（应仍污染=向后兼容）", d1, False))
    rows.append(("截断已正确 bootstrap", d2, True))

    for name, delta, expect_clean in rows:
        clean = delta <= TOL
        flag = "OK" if clean == expect_clean else "★异常"
        print("  %-32s A段GAE变化=%10.3e  %s  [%s]" %
              (name, delta, "干净" if clean else "污染", flag))

    ok = (rows[0][1] <= TOL and rows[1][1] > TOL and rows[2][1] <= TOL)
    print("=" * 66)
    print("验收判定: %s" % ("通过 —— A-D 落地生效且向后兼容" if ok else "★未通过，需复核补丁"))
    print("说明: 第2行'截断未回填仍污染'是预期的——collect 会在采样截断时回填 boot/trunc，")
    print("      直接构造不带标记的 buf 走的是旧路径，证明向后兼容没破坏。")
    print("=" * 66)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
