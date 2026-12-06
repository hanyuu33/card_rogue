# -*- coding: utf-8 -*-
"""等 ppo_v11 收尾 → 重启四个战斗环境（装上新回报）→ 起 ppo_v12（残血 + 新回报）。

为什么要脚本接力，而不是「等人来手动切」
--------------------------------------
v11 正在跑 400 轮，中途打断会丢掉优化器状态；而**改了 `battle_driver.gd` 不重启环境
等于没改** —— 常驻进程在启动那一刻就把脚本编进去了（今天已经踩过一次：
`macro_s11` 白跑 24 轮，跑的全是旧环境逻辑）。所以顺序必须是：

    等 v11 退出 → 杀 8791/8797/8801/8802 上的环境 → 用新代码重起 → 再从 v11/best.pt 起 v12

本脚本把这四步串成一条，跑完自己退出。`run_env`（整局）那边是 `macro_s12` 在跑，
不归它管。

相对 `chain_v12.py` 的差别：多了「重启战斗环境」这一步。没有这一步，v12 会继续用
旧回报（掉血 0.10 / 敌方 0.02 / 无步成本），也就没法验证 R1034 的判断。
"""

import os
import shutil
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
V11_PID = 24948
PORTS = (8791, 8797, 8801, 8802)


def alive(pid):
    try:
        out = subprocess.run(["tasklist", "/FI", "PID eq %d" % pid],
                             capture_output=True, text=True, errors="ignore").stdout
    except OSError:
        return False
    return str(pid) in out


def kill_port(port):
    """杀掉监听该端口的进程（Windows）。找不到就当他已经没了。"""
    try:
        out = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "(Get-NetTCPConnection -LocalPort %d -State Listen -ErrorAction SilentlyContinue)"
             ".OwningProcess" % port],
            capture_output=True, text=True, errors="ignore").stdout
    except OSError:
        return
    for tok in out.split():
        if tok.strip().isdigit():
            subprocess.run(["taskkill", "/F", "/PID", tok.strip()],
                           capture_output=True, text=True)


def main():
    t0 = time.time()
    while alive(V11_PID):
        if time.time() - t0 > 10800:
            print("等了三小时还没结束，放弃接力")
            return 1
        time.sleep(30)
    print("ppo_v11 已结束，重启战斗环境（装 R1034 的新回报）")
    for p in PORTS:
        kill_port(p)
    time.sleep(2)
    for p in PORTS:
        log = os.path.join(SIM, "runs", "_env%d.log" % p)
        f = open(log, "wb")
        subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                          "--script", "res://tools/sim/env_server.gd", "--port=%d" % p],
                         cwd=ROOT, stdout=f, stderr=f)
    print("四个战斗环境已重起，等它们 listen …")
    time.sleep(14)

    out = os.path.join(SIM, "runs", "ppo_v12")
    os.makedirs(out, exist_ok=True)
    best = os.path.join(SIM, "runs", "ppo_v11", "best.pt")
    if not os.path.exists(best):
        print("找不到 %s，不接力" % best)
        return 1
    shutil.copy2(best, os.path.join(out, "last.pt"))
    print("已把 v11/best.pt 复制为 v12/last.pt")

    cmd = [
        sys.executable, "train_ppo.py",
        "--iters", "700", "--steps", "12288", "--eval-games", "40",
        "--curriculum", "0",
        "--tiers", "普通·易,普通·难,精英·易,精英·难,Boss",
        "--tier-weight", "普通·易:0.5,普通·难:0.8,精英·易:1.5,精英·难:3,Boss:3",
        "--decks", "runs/decks_g21.json",
        "--out", "runs/ppo_v12",
        "--port", "8791", "--ports", "8797,8801,8802",
        "--device", "cpu", "--arch", "v2", "--hidden", "384",
        "--resume", "--hp-ratio", "0.25,1.0",
    ]
    print("启动：" + " ".join(cmd))
    with open(os.path.join(SIM, "runs", "ppo_v12", "train.log"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, stdout=f, stderr=f)


if __name__ == "__main__":
    sys.exit(main())
