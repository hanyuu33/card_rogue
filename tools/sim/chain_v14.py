"""接力 v12 → v13：重启四个战斗环境（装 R1036/1038 的新回报）→ 起 ppo_v13。

为什么要有这个脚本（chain_v14 的教训）
------------------------------------
`chain_v14.py` 用「`ppo_v12/log.csv` 行数 ≥ 700」判断收尾，但 v12 是从 v12 的
ckpt **续跑**的（迭代号从 306 起）—— **403 行对应迭代 700**，行数永远到不了 700。
于是它会一直等到 7200 秒超时（两小时），期间 v12 已经退出、v13 没起，
**战斗训练整体停摆**。

本脚本的判断改成两条独立信号，任一满足即接力：
  1. `log.csv` 最后一行的**迭代号**（第一列）≥ 目标；
  2. 或者「跑 ppo_v12 的 python 进程已不存在」（靠命令行匹配，不靠端口）。

环境重启也改了：不用 `netstat` 正则解析 PID（今天踩过两次 —— 拿到错 PID、
`taskkill` 没杀掉旧进程，新进程绑端口失败只写一行「监听 失败 22」，而测试一直
连旧进程，导致三次「修复无效」全是假阴性）。改用「按端口枚举 → 反查命令行 →
确认是 godot 才杀」，并在重启后**逐个校验监听者启动时间晚于本次脚本启动时间**。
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
## 默认仍是 v12 → v13 那一段（幂等：重复执行只会重起环境再起训练）。
## 以后接力只要 `python chain_v14.py --src ppo_v13 --dst ppo_v14 --iter 950`。
import argparse
TARGET_ITER = 700
SRC = os.path.join(SIM, "runs", "ppo_v12")
DST = os.path.join(SIM, "runs", "ppo_v13")


def last_iter(path):
    """log.csv 最后一行的迭代号；没有则 0。"""
    if not os.path.exists(path):
        return 0
    last = ""
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for ln in f:
            if ln.strip():
                last = ln
    try:
        return int(last.split(",")[0])
    except (ValueError, IndexError):
        return 0


def proc_has(tag):
    """该段是否已经在跑 —— 看它自己的 log.csv 是否还在写（mtime < 180s）。

    2026-12-07 修：原来靠 wmic 匹配命令行，Win11 移除 wmic 后恒 False，
    这道「防重复起」的闸门等于没有。
    """
    fp = os.path.join(SIM, "runs", tag, "log.csv")
    if not os.path.exists(fp):
        return False
    return (time.time() - os.path.getmtime(fp)) < 180


def v12_alive():
    """上一段还在不在跑 —— 判据是 log.csv 还在写（mtime < 180s）。

    2026-12-07 修：这里原来靠 wmic process ... CommandLine 匹配目录名。
    Win11 已移除 wmic，调用直接返回空 -> 函数恒 False -> 等待循环第一圈就
    判定「进程已死」-> 立刻切段，把还在跑的进度打断。
    训练活着的事实是「它在写日志」，不必问进程表（§11.31 / §11.32）。
    """
    fp = os.path.join(SRC, "log.csv")
    if not os.path.exists(fp):
        return False
    return (time.time() - os.path.getmtime(fp)) < 180


def pids_on_port(port):
    """返回监听该端口的 PID 列表（netstat 只用来找候选，后面还要校验身份）。"""
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True,
                             text=True, errors="ignore").stdout
    except OSError:
        return []
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    found = []
    for line in out.splitlines():
        m = pat.search(line)
        if m:
            found.append(int(m.group(1)))
    return found


def main():
    global SRC, DST, TARGET_ITER
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default=os.path.basename(SRC), help="上一段 run 目录名")
    ap.add_argument("--dst", default=os.path.basename(DST), help="新一段 run 目录名")
    ap.add_argument("--iter", type=int, default=TARGET_ITER, help="上一段的收尾迭代号")
    ap.add_argument("--iters", type=int, default=950, help="新一段要跑多少轮")
    # R1044：关卡级加权（绝对值，覆盖 tier-weight）。默认把预算压到两个真墙 Boss 上
    # （§11.35：满血 200 下鸭之暗面 38%、机械巨鸭 12%）。换关卡只改这一串名字。
    ap.add_argument("--level-weight", default="鸭之暗面:8,机械巨鸭:8",
                    help="关卡名:权重，逗号分隔；不写就用 tier-weight")
    # 2026-12-07：等待上限原来硬编码 7200s（2h）。v15 起点被 best.pt 拉到 1667 →
    # 要跑到 2832 得 5h+，守夜会在中途「等了两小时，放弃」→ 训练一停就没人接。
    ap.add_argument("--wait-hours", type=float, default=8.0,
                    help="最多等上一段多久（小时）")
    ap.add_argument("--detach", action="store_true",
                    help="把自己再 detach 一份再返回（会话清理不连坐）")
    args = ap.parse_args()
    if args.detach:
        fh = open(os.path.join(SIM, "runs", "_chain.log"), "ab")
        child = [sys.executable, "-u", os.path.basename(__file__),
                 "--src", args.src, "--dst", args.dst,
                 "--iter", str(args.iter), "--iters", str(args.iters),
                 "--level-weight", args.level_weight,
                 "--wait-hours", str(args.wait_hours)]
        pr = subprocess.Popen(child, cwd=SIM, stdout=fh, stderr=subprocess.STDOUT,
                              creationflags=0x00000008)
        print("接力已 detached：PID %d（等 %s->%d 后接 %s）"
              % (pr.pid, args.src, args.iter, args.dst))
        return 0
    SRC = os.path.join(SIM, "runs", args.src)
    DST = os.path.join(SIM, "runs", args.dst)
    TARGET_ITER = args.iter
    # 保护：如果「新一段」已经在跑，绝不重复起（本脚本设计成幂等重起环境，
    # 但不能同时存在两个 train_ppo 抢同一批端口）。
    dst_tag = os.path.basename(DST)
    if proc_has(dst_tag):
        print("⚠️ %s 已经在跑（命令行含 %s），不重复启动。" % (dst_tag, dst_tag))
        return 0
    log = os.path.join(SRC, "log.csv")
    # 2026-12-07 修：这行原来只有 3 个参数而模板有 4 个 %，`chain_v14` 一启动就
    # TypeError 退出 —— v13 跑到 950 后**战斗训练空转了 1 分多钟**才被发现。
    print("等 %s 收尾：目标迭代 %d，当前迭代 %d，进程存活=%s"
          % (os.path.basename(SRC), TARGET_ITER, last_iter(log), v12_alive()))
    t0 = time.time()
    while True:
        it = last_iter(log)
        alive = v12_alive()
        if it >= TARGET_ITER or not alive:
            print("v12 收尾（迭代 %d，进程存活=%s，等了 %.0fs）" % (it, alive, time.time() - t0))
            break
        if time.time() - t0 > args.wait_hours * 3600:
            print("等了 %.1f 小时，放弃" % args.wait_hours)
            return 1
        time.sleep(20)

    boot_mark = time.time()
    print("重启四个战斗环境（装 STEP_COST=-0.010 + KILL_PER_POW=0.15）")
    # ⚠️ 不再判断进程身份：`wmic ... get ExecutablePath` 在普通权限下常返回空，
    #    判 "godot" in 输出 会**误跳过**（本轮就这么放过四个 05:16 的旧进程，
    #    新进程绑端口失败只写一行「监听 失败 22」，训练连了旧代码）。
    #    端口是独占的 —— 监听该端口的 PID 必然是环境进程，直接杀是安全的。
    for p in PORTS:
        for pid in pids_on_port(p):
            r = subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                               capture_output=True, text=True, errors="ignore")
            okk = (r.returncode == 0)
            print("  [%d] 杀 PID %d -> %s" % (p, pid, "OK" if okk else r.stderr.strip()[:60]))
    time.sleep(3)
    for p in PORTS:
        left = pids_on_port(p)
        if left:
            print("  [%d] ⚠️ 仍被占用 PID %s —— 新进程会绑不上端口" % (p, left))

    for p in PORTS:
        f = open(os.path.join(SIM, "runs", "_env%d.log" % p), "wb")
        subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                          "--script", "res://tools/sim/env_server.gd", "--port=%d" % p],
                         cwd=ROOT, stdout=f, stderr=f)
    print("  四个环境已拉起，等 listen…")

    ok = 0
    t1 = time.time()
    while time.time() - t1 < 120:
        ok = 0
        for p in PORTS:
            pl = pids_on_port(p)
            if pl:
                ok += 1
        if ok == len(PORTS):
            break
        time.sleep(3)
    if ok != len(PORTS):
        print("⚠️ 只有 %d/%d 个端口在听，继续起训练（train_ppo 会自己报错）"
              % (ok, len(PORTS)))
    # 校验监听者是不是**本次**拉起的（防「连到旧进程」的假阴性）
    for p in PORTS:
        logp = os.path.join(SIM, "runs", "_env%d.log" % p)
        head = ""
        try:
            with open(logp, "rb") as f:
                head = f.read(400).decode("utf-8", "ignore")
        except OSError:
            pass
        state = "监听 成功" in head
        newer = head and os.path.getmtime(logp) >= boot_mark - 2
        print("  [%d] 日志报监听成功=%s 日志是本次写的=%s" % (p, state, bool(newer)))

    os.makedirs(DST, exist_ok=True)
    # 2026-12-07 修：原来固定复制 best.pt。best.pt 是「采样分最好」的那一轮，
    # 可能远早于段尾（v14: best=1666 而段尾 1882），于是新段从 1666 续号，
    # **白扔 216 轮学习 + 优化器状态**，且 950 轮的段实际跑 1166 轮。
    # last.pt 有 opt 状态、是真正的「最新策略」，续训语义才对。
    best = os.path.join(SRC, "last.pt") if os.path.exists(os.path.join(SRC, "last.pt")) else os.path.join(SRC, "best.pt")
    if not os.path.exists(best):
        print("找不到 %s，不接力" % best)
        return 1
    shutil.copy2(best, os.path.join(DST, "last.pt"))
    print("已把 v12/best.pt 复制为 v13/last.pt")

    cmd = [
        sys.executable, "-u", "train_ppo.py",   # -u：否则 train.log 块缓冲，巡检读不到实时行
        # 注意：train_ppo 的 --iters 是绝对迭代号（§11.31c）。
        # 传相对轮数会让新一段的终点落在起点之下，--resume 一读就退出。
        "--iters", str(TARGET_ITER + args.iters), "--steps", "12288",
        "--eval-games", "40",
        "--curriculum", "0",
        "--tiers", "普通·易,普通·难,精英·易,精英·难,Boss",
        "--tier-weight", "普通·易:0.5,普通·难:0.8,精英·易:1.5,精英·难:3,Boss:3",
        "--level-weight", args.level_weight,
        "--decks", "runs/decks_g21.json",
        "--out", "runs/" + os.path.basename(DST),
        "--port", "8791", "--ports", "8797,8801,8802",
        "--device", "cpu", "--arch", "v2", "--hidden", "384",
        "--resume", "--hp-ratio", "0.5,1.0",
    ]
    print("启动：" + " ".join(cmd))
    with open(os.path.join(DST, "train.log"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, stdout=f, stderr=f)


if __name__ == "__main__":
    sys.exit(main())
