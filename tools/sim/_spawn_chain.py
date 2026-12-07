"""把 `_chain_next.py` 以 detached 方式放出去，然后立刻返回。

会话清理会连坐子进程（上一轮两条训练就死在 814 / 167），
所以守夜进程必须脱离会话独立活着 —— 这也是店长「两条训练不停」的硬要求。

用法：python _spawn_chain.py
"""

import os
import subprocess
import sys

SIM = os.path.dirname(os.path.abspath(__file__))
LOG = os.path.join(SIM, "runs", "_chain.log")


def main():
    f = open(LOG, "ab")
    p = subprocess.Popen([sys.executable, "-u", "_chain_next.py"], cwd=SIM,
                         stdout=f, stderr=subprocess.STDOUT,
                         creationflags=0x00000008)   # DETACHED_PROCESS
    print("守夜已 detached：PID %d，日志 %s" % (p.pid, LOG))
    return 0


if __name__ == "__main__":
    sys.exit(main())
