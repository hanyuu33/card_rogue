# -*- coding: utf-8 -*-
"""重启四个整局环境（装 R1036b 的商店死循环修复）→ 起 macro_s16。

为什么必须重启
--------------
常驻 Godot 进程在**启动那一刻**就把脚本编进去了。改了 `run_env.gd` 而不重启环境，
训练跑的仍是旧逻辑 —— 今天已经因此白跑过一次（`macro_s11` 24 轮）。

R1036b 修了什么（见 run_env.gd `_enter_shop_pick` / `_mark_shelf_dead` 注释）
--------------------------------------------------------------------------
1. `_enter_shop_pick` 原来**无参**调 `pick_targets()`，等于一律按「附魔」判据筛目标；
   `_shop_opts` 那边早就改成显式传参（附魔传 ench_id、删卡传 deleting=true），这里漏了。
   后果：删卡永远成交不了 → `_buy_row3` 只置 `_deleting`、不扣钱 → 回来算出空集合 →
   返回 false → `_cancel_pick()`，而「删除一张卡」原地重摆。
   实拍（`diag_macro`，s15 权重，一层商店，血 64/75、金 70、牌 17）：
   步 11~22 连点删除卡 12 次，金与牌数纹丝不动，整局被判「原地空转」白扔。
2. 兜底 `_mark_shelf_dead()`：失败时把该商品在**本店内存里**标成售罄，
   不依赖 `_pick_dead` 的字符串键是否对得上（`_shop_opts` 第一句就是 `if sold: continue`）。
   不写存档，避免售罄位漂到别家店。

s15 的成绩（20 局统计，前 100 轮）已经证明上一轮的回报改动方向对了：
层均 1.30（s14 1.25）、商店进入率 82.4%（59.7%）、删卡 24 次（0）、Boss 7/11（5/11）。
所以 s16 直接热启动 s15/best.pt，只换掉那个会白死的 bug。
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

    print("== 3/3 起 macro_s16（热启动 s15，层课程仍锁在 1）==")
    cmd = [sys.executable, "macro_ppo.py",
           "--iters", "400", "--episodes", "32", "--diff", "0",
           "--max-decisions", "220", "--battle", "auto",
           "--stage-layer", "1",
           "--ckpt", os.path.join(SIM, "runs", "macro_s15", "best.pt"),
           "--out", os.path.join(SIM, "runs", "macro_s16"),
           "--port", "8796", "--ports", "8798,8799,8800",
           "--eval-games", "12"]
    print("  " + " ".join(cmd[1:]))
    with open(os.path.join(SIM, "runs", "_s15.out"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, stdout=f, stderr=subprocess.STDOUT)


if __name__ == "__main__":
    sys.exit(main())
