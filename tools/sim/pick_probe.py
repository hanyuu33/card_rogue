# -*- coding: utf-8 -*-
"""定向验证 4 类「随机对局撞不到」的待选：revive / regret / merge / cannonize。

这 4 类要求特定场面（弃牌区有盟友 / 弃牌区有其他职业卡 / 卡组有素体 / 有量产型代达罗斯），
随机打 30 局都撞不到 → 用服务端的 probe 先把材料摆好，再走**同一条真实 pick 路径**。

判定标准：
  1. probe 之后 pending 必须等于预期那一类；
  2. 每一步 pick 都被接受（不抛 RuntimeError、不出现 ok:false）；
  3. 选完后 pending 必须清掉（不留在面板上）。
"""

import sys

from env_client import EnvClient

CASES = ["revive", "regret", "merge", "cannonize"]


def check(env, kind, seed=99001):
    env.reset(level="爆炎鸭阵", seed=seed, hp=70)
    o = env.probe(kind)
    got = env.pending(o)
    if got != kind:
        return "probe 后待选是 %r，预期 %r" % (got, kind)
    labels = env.pick_labels(o)
    # 有待选时**只**能给 pick —— 否则训练器会挑到普通动作，选择被静默跳过。
    stray = [a for a in o.get("actions", []) if a[0] != "pick"]
    if stray:
        return "有待选时仍返回了 %d 个非 pick 动作：%s" % (len(stray), stray[:4])
    trace = []
    guard = 0
    while env.pending(o) and guard < 40:
        acts = env.picks(o)
        if not acts:
            return "待选 %s 没有任何 pick 动作" % kind
        a = acts[0]
        lab = dict(labels).get(a[2], "code=%s" % a[2])
        o = env.step(a)
        trace.append("%s → %s" % (lab, env.pending(o) or "（清空）"))
        labels = env.pick_labels(o)
        guard += 1
    if env.pending(o):
        return "选了 %d 步仍未清掉" % guard
    return None, trace


def main():
    env = EnvClient()
    bad = 0
    for kind in CASES:
        r = check(env, kind)
        if isinstance(r, str):
            print("[FAIL] %-11s %s" % (kind, r))
            bad += 1
        else:
            print("[ OK ] %-11s 选 %d 步清空 │ %s" % (kind, len(r[1]), " ；".join(r[1][:6])))
    env.close()
    print("\n%s" % ("全部通过。" if not bad else "%d 项失败。" % bad))
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())
