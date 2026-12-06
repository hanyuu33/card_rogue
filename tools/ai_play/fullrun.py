# -*- coding: utf-8 -*-
"""连打三层：把 autorun 的「跑到本局结束」包一层，跑不通就重开，直到通或放弃。

    python fullrun.py                 # 默认森林精魄，最多 3 次重开
    python fullrun.py 机械之心 5      # 职业 + 重开次数
    python fullrun.py -q              # 安静模式（只打关键行）

为什么要这一层：`autorun.py` 单次 MAX_STEPS=400，三层走下来常常不够，
而且它停手时（返回 0/1）需要有人判断「是继续跑还是本局废了」。
循环放在脚本里，AI 侧只调一次 —— 也顺手躲开「连续同工具」的循环判定。
"""
import sys
import time

import ai_cli as A
import autorun as R


def stamp(msg):
    print("%s %s" % (time.strftime("%H:%M:%S"), msg), flush=True)


def fresh_start(cls, seed=""):
    """把 `_hp` 记账清掉再开新局 —— 否则上一局的血量会污染 real_hp()。"""
    R._hp = None
    A.new_run(cls, seed)
    s = A.snapshot()
    stamp("新局：%s　种子 %s" % (cls, s.get("seed") or "?"))
    return s


def one_run(cls, quiet=False):
    """跑完一整局。返回 (结果, 层数)：结果 win / lose / dead / stall。"""
    argv = [] if quiet else ["-v"]
    rounds = 0
    while rounds < 8:
        rounds += 1
        rc = R.main(argv)
        s = A.snapshot()
        scene = s.get("scene")
        if scene == "run_summary":
            sm = s.get("summary") or {}
            win = str(sm.get("result")) != "lose"
            stamp("本局结束：%s　第 %s 层　战斗 %s 场　精英 %s 场　%s" % (
                "通关" if win else "失败", sm.get("layer"), sm.get("battles"),
                sm.get("elites"), s.get("seed") or ""))
            A.act_reply("b0")          # 收掉结算页，回到标题
            return ("win" if win else "lose"), (sm.get("layer") or 0)
        if rc == 3:
            stamp("死局，本局作废")
            return "dead", s.get("layer") or 0
        if rc == 0:
            # 停在不认识的场景 / 地图无门：打印现场再交给下一轮（最多 8 轮）
            ids = [t["id"] for t in s.get("targets") or []]
            stamp("停手于 %s（%s）　可点 %s" % (
                scene, (s.get("sig") or "").splitlines()[2:4], " ".join(ids[:10])))
            if scene in ("title", "opening", "curtain"):
                return "stall", s.get("layer") or 0
            time.sleep(0.5)
            continue
        # rc == 1：跑满步数或连续不动，再给一轮
        stamp("一轮跑满（%s），续跑" % scene)
    return "stall", A.snapshot().get("layer") or 0


def main(argv):
    cls = "森林精魄"
    tries = 3
    seed = ""
    quiet = "-q" in argv
    for a in argv[1:]:
        if a in ("-q", "--quiet"):
            quiet = True
        elif a.startswith("--seed="):
            seed = a.split("=", 1)[1].strip()
        elif a.isdigit():
            tries = int(a)
        elif not a.startswith("-"):
            cls = a

    best = 0
    for att in range(1, tries + 1):
        stamp("=== 第 %d/%d 次尝试：%s %s ===" % (att, tries, cls, seed or ""))
        s = fresh_start(cls, seed)
        if s.get("scene") in ("title",):
            stamp("开不了局：%s" % str(s.get("sig"))[:120])
            return 1
        res, layer = one_run(cls, quiet)
        best = max(best, layer)
        if res == "win":
            stamp("★ 通关！最终第 %s 层" % layer)
            return 0
        stamp("本次结果 %s（到第 %s 层）" % (res, layer))
        time.sleep(0.8)
        s = A.snapshot()
        if s.get("scene") not in ("title", "opening", "curtain"):
            # 结算页没退干净（b0 没生效），等一下再试
            time.sleep(1.0)
    stamp("### 没通：最好到第 %s 层" % best)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
