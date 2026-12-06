# -*- coding: utf-8 -*-
"""重启四个整局环境（装 R1036 的回报改动）→ 起 macro_s15。

为什么必须重启
--------------
常驻 Godot 进程在**启动那一刻**就把脚本编进去了。改了 `run_env.gd` 的回报常量
而不重启环境，训练跑的仍然是旧逻辑 —— 今天已经因此白跑过一次（`macro_s11`
24 轮）。所以：杀端口 → 用新代码重起 → 等 listen → 再起训练。

R1036 改了什么（见 run_env.gd 常量注释）
---------------------------------------
- `R_GOLD_LEFT` 0.02 → 0.005：这条是「每花 1 金少罚 0.02」，对**所有**商品一视同仁，
  s14 于是把钱买成了 121 个陷阱（+5 上限只有 26 次、删卡 0 次），卡组滚到 27 张。
  退回近乎中性，把学分交给定向的 R_MAXHP / R_RELIC。
- `R_MAXHP_PER_POINT` 0.20 → 0.30：金币罚分退掉后，「买 +5 上限」只剩 +1.0，
  而一场普通战损就是 −0.3 —— 得让它明显压过噪声。
- `R_RELIC` 1.2 → 3.0：s14 里 36 个精英节点**一个没进**（精英均损 44 血 ≈ −1.2，
  遗物 1.2，净收益 ≈ 0），遗物恒为 0 → Boss 只有 5/11 胜。抬到 3.0 让吃精英转正。

`macro_s14` 已跑满 400 轮（层均 1.22），本脚本不用等谁，直接接力。
"""

import os
import re
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
PORTS = (8796, 8798, 8799, 8800)


def pid_on_port(port):
    """Windows: 从 netstat 里取监听该端口的 PID。拿不到就当没有。"""
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True,
                             text=True, errors="ignore").stdout
    except OSError:
        return None
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    for line in out.splitlines():
        m = pat.search(line)
        if m:
            return int(m.group(1))
    return None


def main():
    print("== 1/3 杀掉四个整局环境 ==")
    for p in PORTS:
        pid = pid_on_port(p)
        if pid is None:
            print("  [%d] 没在监听，跳过" % p)
            continue
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True)
        print("  [%d] 已杀 PID %d" % (p, pid))
    time.sleep(2)

    print("== 2/3 用新回报重起（--battle auto）==")
    for p in PORTS:
        log = os.path.join(SIM, "runs", "_env%d.log" % p)
        f = open(log, "wb")
        subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                          "--script", "res://tools/sim/run_env.gd",
                          "--port=%d" % p, "--battle=auto"],
                         cwd=ROOT, stdout=f, stderr=f)
        print("  [%d] 已拉起" % p)
    # 等端口真正 listen：整局环境要装载 CardRepo，比战斗环境慢
    t0 = time.time()
    while time.time() - t0 < 120:
        ready = sum(1 for p in PORTS if pid_on_port(p))
        if ready == len(PORTS):
            print("  四个端口已全部 listen（%.0fs）" % (time.time() - t0))
            break
        time.sleep(3)
    else:
        print("  ⚠️ 120s 内没全部 listen，仍然继续（训练侧自己会 wait_port）")

    print("== 3/3 起 macro_s15（热启动 s14，层课程仍锁在 1）==")
    cmd = [sys.executable, "macro_ppo.py",
           "--iters", "400", "--episodes", "32", "--diff", "0",
           "--max-decisions", "220", "--battle", "auto",
           "--stage-layer", "1",
           "--ckpt", os.path.join(SIM, "runs", "macro_s14", "best.pt"),
           "--out", os.path.join(SIM, "runs", "macro_s15"),
           "--port", "8796", "--ports", "8798,8799,8800",
           "--eval-games", "12"]
    print("  " + " ".join(cmd[1:]))
    with open(os.path.join(SIM, "runs", "_s15.out"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, stdout=f, stderr=subprocess.STDOUT)


if __name__ == "__main__":
    sys.exit(main())
