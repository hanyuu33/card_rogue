"""接力守夜：等两段跑完，自动拉起下一段（都按 detached 起，不占会话）。

为什么要有这个：`chain_v14.py` 和 `resume_macro.py` 都是**阻塞**脚本
（`subprocess.call` 等到训练结束才返回）。如果直接挂在会话里跑，
会话一清就跟着死 —— 上一轮两条训练停在 814 / 167 就是这么来的。
所以这里把它俩当「被 detach 的一次性作业」启动，各自内部怎么等、怎么阻塞都无所谓。

顺序（店长口径：先战斗后局外）：
  1. ppo_v13 到 950 → 起 `chain_v14.py --src ppo_v13 --dst ppo_v14 --iter 950`
  2. macro_s18 到 300 → 起 `resume_macro.py --src macro_s18 --dst macro_s19 --iters 300`
     ⚠️ resume_macro 不自己等 s18 收尾（它会立刻杀端口重起环境），
        所以**必须由这里等到 s18 真正停下**再放它出去。

用法：python _chain_next.py          # 前台守夜（调试用）
      python _spawn_chain.py         # detached 守夜（正常用法）
"""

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


def last_iter(rel):
    fp = os.path.join(SIM, "runs", rel, "log.csv")
    if not os.path.exists(fp):
        return 0, 1e9
    it = 0
    with open(fp, encoding="utf-8", errors="replace") as f:
        for ln in f:
            if ln.strip() and not ln.startswith("iter"):
                it = int(ln.split(",")[0])
    return it, time.time() - os.path.getmtime(fp)


def is_running(rel, target):
    it, age = last_iter(rel)
    return it < target and age < 300


def spawn(script, extra, tag):
    f = open(LOG, "ab")
    p = subprocess.Popen([sys.executable, "-u", script] + extra, cwd=SIM,
                         stdout=f, stderr=subprocess.STDOUT, creationflags=0x00000008)
    say("  起 %s（PID %d）" % (tag, p.pid))
    return p.pid


def main():
    say("守夜开始：等 ppo_v13→950、macro_s18→300")
    done_v13 = done_s18 = False
    t0 = time.time()
    while not (done_v13 and done_s18):
        if time.time() - t0 > 90 * 60:
            say("守夜超时（90 分钟），退出，交给下一轮巡检")
            return 1
        it13, _ = last_iter("ppo_v13")
        it18, _ = last_iter("macro_s18")
        run13 = is_running("ppo_v13", 950)
        run18 = is_running("macro_s18", 300)
        if not done_v13 and not run13:
            if it13 >= 950:
                say("v13 收尾（迭代 %d），起 v14" % it13)
            else:
                say("⚠️ v13 没到 950 就停了（迭代 %d）—— 仍接力，别让战斗空转" % it13)
            spawn("chain_v14.py", ["--src", "ppo_v13", "--dst", "ppo_v14",
                                   "--iter", str(max(it13, 1))], "chain_v14")
            done_v13 = True
        if not done_s18 and not run18:
            if it18 >= 299:
                say("s18 收尾（迭代 %d），起 s19" % it18)
                spawn("resume_macro.py", ["--src", "macro_s18", "--dst", "macro_s19",
                                          "--iters", "300"], "resume_macro(s19)")
            else:
                say("⚠️ s18 没到 300 就停了（迭代 %d）—— 不接 s19，先查为什么停" % it18)
            done_s18 = True
        if not (done_v13 and done_s18):
            time.sleep(30)
    say("守夜完成，两段接力已放出。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
