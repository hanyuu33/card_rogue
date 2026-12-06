# -*- coding: utf-8 -*-
"""等 ppo_v12 收尾 → 重启四个战斗环境（装 R1036 的 STEP_COST）→ 起 ppo_v13。

为什么要脚本接力
----------------
常驻 Godot 进程在启动那一刻就把脚本编进去了，改了 `battle_driver.gd` 不重启
等于没改（今天已经踩过一次，`macro_s11` 白跑 24 轮）。而 v12 正跑到 536/700，
中途打断会丢优化器状态。所以顺序是：

    等 log.csv 到 700 行 → 杀 8791/8797/8801/8802 → 用新代码重起 → 起 v13

R1036 改了什么
--------------
`STEP_COST` -0.004 → -0.010。实拍证据（`probe_elite_act`，v12 iter 497）：
「鸭子窑」对面只有一座 0 攻 / 100 血的产卵建筑，第一手就分叉 ——
启发式出「树人 3 费 3/8」，模型出「木栅栏 2 费 0/8」，随后磨 **236 手**磨到 0 血；
启发式 81 手赢、剩 52 血。

为什么原来的 0.004 压不住：这两手在**当步**完全同分（都不掉血、敌方也不掉血，
只剩 -0.004），分水岭要等几十个回合才出现，而 155 手的差只值 0.62 分
（WIN_BONUS 的 31%），埋在价值噪声里。0.010 之后：80 手赢 = -0.8、236 手 = -2.36，
差 1.56 ≈ WIN_BONUS 的 78%。

相对 `chain_v13` 的差别
----------------------
- v13 不再用 `--hp-ratio 0.25,1.0`（v12 的贪心胜率一直在 0.33~0.43 徘徊，
  残血课程喂了太多必死局），收窄到 `0.5,1.0`：仍然练「带伤进门」，但不把算力
  全花在 1/4 血的绝望局上。
"""

import os
import re
import shutil
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
PORTS = (8791, 8797, 8801, 8802)
TARGET_LINES = 700          # ppo_v12 的 --iters，log.csv 到这么多行就是收尾


def pid_on_port(port):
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


def csv_lines(path):
    if not os.path.exists(path):
        return 0
    with open(path, "rb") as f:
        return sum(1 for _ in f)


def main():
    log = os.path.join(SIM, "runs", "ppo_v12", "log.csv")
    print("等 ppo_v12 跑到 %d 行（当前 %d）…" % (TARGET_LINES, csv_lines(log)))
    t0 = time.time()
    while csv_lines(log) < TARGET_LINES:
        if time.time() - t0 > 7200:
            print("等了两小时还没到，放弃接力")
            return 1
        time.sleep(30)
    print("v12 已收尾（%d 行），重启战斗环境装 STEP_COST=-0.010" % csv_lines(log))
    for p in PORTS:
        pid = pid_on_port(p)
        if pid is None:
            continue
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True)
        print("  [%d] 已杀 PID %d" % (p, pid))
    time.sleep(2)
    for p in PORTS:
        f = open(os.path.join(SIM, "runs", "_env%d.log" % p), "wb")
        subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                          "--script", "res://tools/sim/env_server.gd", "--port=%d" % p],
                         cwd=ROOT, stdout=f, stderr=f)
        print("  [%d] 已拉起" % p)
    t0 = time.time()
    while time.time() - t0 < 90:
        if sum(1 for p in PORTS if pid_on_port(p)) == len(PORTS):
            print("  四个端口已全部 listen（%.0fs）" % (time.time() - t0))
            break
        time.sleep(3)

    out = os.path.join(SIM, "runs", "ppo_v13")
    os.makedirs(out, exist_ok=True)
    best = os.path.join(SIM, "runs", "ppo_v12", "best.pt")
    if not os.path.exists(best):
        print("找不到 %s，不接力" % best)
        return 1
    shutil.copy2(best, os.path.join(out, "last.pt"))
    print("已把 v12/best.pt 复制为 v13/last.pt")

    cmd = [
        sys.executable, "train_ppo.py",
        "--iters", "950", "--steps", "12288", "--eval-games", "40",
        "--curriculum", "0",
        "--tiers", "普通·易,普通·难,精英·易,精英·难,Boss",
        "--tier-weight", "普通·易:0.5,普通·难:0.8,精英·易:1.5,精英·难:3,Boss:3",
        "--decks", "runs/decks_g21.json",
        "--out", "runs/ppo_v13",
        "--port", "8791", "--ports", "8797,8801,8802",
        "--device", "cpu", "--arch", "v2", "--hidden", "384",
        "--resume", "--hp-ratio", "0.5,1.0",
    ]
    print("启动：" + " ".join(cmd))
    with open(os.path.join(SIM, "runs", "ppo_v13", "train.log"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, stdout=f, stderr=f)


if __name__ == "__main__":
    sys.exit(main())
