# -*- coding: utf-8 -*-
"""守护式连打：游戏进程挂了会自动重启并从存档续上，直到通关或用完重试次数。

    python drive.py                     # 森林精魄 + 种子 BS59QLWU0Z，最多 3 次重开
    python drive.py 机械之心 2 --seed=XXXX
    python drive.py -q                  # 安静（不打印逐手）

为什么还要一层「守护」：headless 游戏是 bash 会话的子进程，会话一换（上下文压缩、
窗口重开）就一起没了。实测 18:56 起的一局跑到 19:20 在「第 1 层 n20 巧克力 5、70 满血」
被整体杀掉 —— 不是打输，是进程消失。所以：
  · 每次进地图就 `/save`（autorun 里加的），进程没了也能 `load` 回来；
  · 这里负责「探活 → 重启 → 续档 → 继续跑」。
"""
import os
import sys
import time
import traceback

import ai_cli as A
import autorun as R
import fullrun as FR
import launch as L


def stamp(msg):
    print("%s %s" % (time.strftime("%H:%M:%S"), msg), flush=True)


def alive(timeout=2.0):
    try:
        A.ping(timeout)
        return True
    except Exception:  # noqa: BLE001
        return False


def ensure_game():
    if alive():
        return True
    stamp("接口没反应，重新拉起 headless 游戏")
    try:
        L.launch(L.DEFAULT_PORT, headless=True)
    except Exception as e:  # noqa: BLE001
        stamp("启动失败：%s" % e)
        return False
    for _ in range(20):
        if alive():
            stamp("游戏已就绪")
            return True
        time.sleep(1.0)
    return False


def resume_or_new(cls, seed):
    """标题页时优先续档（有存档且**不是残血**），否则开新局。

    ⚠️ 别无条件续档：上一局死前存的是「血 36/75 站在地图上」，
    续上去 40 秒就被打死，等于白烧一次重开名额（R998 实测第 1 次尝试就这样）。
    """
    s = A.snapshot()
    scene = s.get("scene")
    if scene not in ("title", "opening", "curtain"):
        stamp("已在局中：%s 第 %s 层" % (scene, s.get("layer")))
        return s
    try:
        rep = A._post("/load", {})
        s = A.snapshot()
        hp, mx = s.get("hp") or 0, s.get("max_hp") or 1
        if s.get("scene") not in ("title", "opening") and hp / max(1, mx) >= 0.55:
            stamp("续档成功：%s 第 %s 层 HP %s/%s 种子 %s" % (
                s.get("scene"), s.get("layer"), hp, mx, s.get("seed") or "?"))
            return s
        stamp("存档太残（HP %s/%s），直接开新局" % (hp, mx))
    except Exception as e:  # noqa: BLE001
        stamp("续档失败：%s" % e)
    return FR.fresh_start(cls, seed)


def main(argv):
    cls, tries, seed, quiet = "森林精魄", 3, "BS59QLWU0Z", False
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
        stamp("=== 第 %d/%d 次：%s %s ===" % (att, tries, cls, seed or "（随机）"))
        if not ensure_game():
            stamp("游戏起不来，放弃")
            return 1
        try:
            s = resume_or_new(cls, seed)
            if s.get("scene") == "run_summary":
                A.act_reply("b0")
                s = resume_or_new(cls, seed)
            res, layer = FR.one_run(cls, quiet)
        except Exception:  # noqa: BLE001
            stamp("!! 跑动中出异常（多半是进程被端了），准备重启续档")
            traceback.print_exc()
            time.sleep(1.5)
            continue                     # 同一次尝试里重启，不消耗重开次数
        best = max(best, layer or 0)
        if res == "win":
            stamp("★ 通关：第 %s 层" % layer)
            return 0
        stamp("本次 %s，到第 %s 层" % (res, layer))
        time.sleep(1.0)
    stamp("### 未通，最好到第 %s 层" % best)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
