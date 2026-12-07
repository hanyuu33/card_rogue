# -*- coding: utf-8 -*-
"""局外接力守夜：等某一段跑完，再把它的收尾 ckpt 接到下一段。

为什么需要：`resume_macro.py` 是**阻塞**脚本，而且它不自己等上一段收尾
（一启动就按端口杀环境重起）。所以「等到 sN 真停下」这件事必须有人做，
否则会在训练还没写完时把环境抽走。

判活的唯一判据与 §11.31 一致：**log.csv 还在写**（mtime < 180s）。
Win11 已删 wmic，任何「查进程命令行」的路子都是瞎的。

用法：
  python _watch.py --src macro_s20 --dst macro_s21 --target 300
  python _watch.py --src macro_s20 --dst macro_s21 --target 300 --detach
"""

import argparse
import os
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
LOG = os.path.join(SIM, "runs", "_chain.log")


def say(msg):
    line = "[%s] %s" % (time.strftime("%H:%M:%S"), msg)
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(line + "\n")
        f.flush()


def last_iter_age(rel):
    fp = os.path.join(SIM, "runs", rel, "log.csv")
    if not os.path.exists(fp):
        # ⚠️ 2026-12-07 修：原来返回 (0, 1e9)，age 直接大于 180 →
        #    新起的段还没写第一行就被判「已结束」，立刻接力到下一段，
        #    等于一跳两段。文件不存在应该算「还没开始写」，继续等。
        return 0, 0.0
    it = 0
    with open(fp, encoding="utf-8", errors="replace") as f:
        for ln in f:
            if ln.strip() and not ln.startswith("iter"):
                try:
                    it = int(ln.split(",")[0])
                except ValueError:
                    pass
    return it, time.time() - os.path.getmtime(fp)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", required=True)
    ap.add_argument("--dst", required=True)
    ap.add_argument("--target", type=int, required=True)
    ap.add_argument("--iters", type=int, default=300)
    ap.add_argument("--detach", action="store_true",
                    help="把自己再 detach 一份，然后立刻返回（会话清理不连坐）")
    args = ap.parse_args()

    if args.detach:
        f = open(LOG, "ab")
        p = subprocess.Popen([sys.executable, "-u", "_watch.py",
                              "--src", args.src, "--dst", args.dst,
                              "--target", str(args.target),
                              "--iters", str(args.iters)],
                             cwd=SIM, stdout=f, stderr=subprocess.STDOUT,
                             creationflags=0x00000008)
        print("守夜已 detached：PID %d（等 %s→%d 后接 %s）"
              % (p.pid, args.src, args.target, args.dst))
        return 0

    say("守夜：等 %s 到 %d 收尾，接 %s" % (args.src, args.target, args.dst))
    t0 = time.time()
    while True:
        it, age = last_iter_age(args.src)
        if it >= args.target:
            say("  %s 到 %d（迭代 %d），接力 %s" % (args.src, args.target, it, args.dst))
            break
        if age > 180:
            say("  %s 停在迭代 %d（%.0fs 没写日志）—— 按「已结束」接力，"
                "但这不是正常收尾，下一轮要看为什么断" % (args.src, it, age))
            break
        if time.time() - t0 > 3 * 3600:
            say("  守夜超时 3 小时，退出，交给下一轮巡检")
            return 1
        time.sleep(20)

    f = open(LOG, "ab")
    p = subprocess.Popen([sys.executable, "-u", "resume_macro.py",
                          "--src", args.src, "--dst", args.dst,
                          "--iters", str(args.iters)],
                         cwd=SIM, stdout=f, stderr=subprocess.STDOUT,
                         creationflags=0x00000008)
    say("  起 resume_macro(%s→%s) PID %d" % (args.src, args.dst, p.pid))
    return 0


if __name__ == "__main__":
    sys.exit(main())
