# -*- coding: utf-8 -*-
"""重启四个整局环境（装 R1037 的精英计价修正）→ 起 macro_s17。

R1037 修了什么（见 run_env.gd `ROOM_WEIGHT` / `R_RELIC` 注释）
-------------------------------------------------------------
1. ROOM_WEIGHT.elite 0.6 → 1.0。精英掉血原来只按六折计，但精英掉的血
   直接决定下一个房间活不活得下来，与普通战同价才对。
   证据：probe_death_trace（s16 权重 8 局）精英 8 场均损 47.1 血（满血 70 的 67%），
   5/8 局死在精英；而账面 47×0.02×0.6 = −0.56，配遗物 +3.0 等于「送分」。
2. R_RELIC 3.0 → 1.5。去掉折扣后重算：赢 +1.5−1.34=+0.16，输 −10 还搭整层 15。
   s14（1.2，精英 0/36）层均 1.25 vs s16（3.0，精英 10/36、5/8 死在精英）1.30
   —— 多打精英没换来更深的层，虚高的遗物价只是把它拉进去送。
==== 以下为上一版（chain_s17）的说明，保留作对照 ====
s15 的成绩（20 局统计）：层均 1.30、商店进入率 82.4%、陷阱 90 次、Boss 7/11。
R1036b 修掉了「删卡第二步判据不同源」导致的 12 次空转白死。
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

    print("== 3/3 起 macro_s17（热启动 s16，层课程仍锁在 1）==")
    cmd = [sys.executable, "macro_ppo.py",
           "--iters", "400", "--episodes", "32", "--diff", "0",
           "--max-decisions", "220", "--battle", "auto",
           "--stage-layer", "1",
           "--ckpt", os.path.join(SIM, "runs", "macro_s16", "best.pt"),
           "--out", os.path.join(SIM, "runs", "macro_s17"),
           "--port", "8796", "--ports", "8798,8799,8800",
           "--eval-games", "12"]
    print("  " + " ".join(cmd[1:]))
    with open(os.path.join(SIM, "runs", "_s17.out"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, stdout=f, stderr=subprocess.STDOUT)


if __name__ == "__main__":
    sys.exit(main())
