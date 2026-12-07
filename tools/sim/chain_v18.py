"""接力 v17 -> v18：重启四个战斗环境（装 R1022/R1023 观测 + R992 规则）-> 以**新观测**起 ppo_v18。

和 chain_v14 的三处关键差异（每一处都是必须的，不是风格偏好）
------------------------------------------------------------
1. **不复制 last.pt**：v18 打开 `SIM_OBS_CTX=1`，STATE_DIM 1578 -> 2178，
   旧权重的第一层列数对不上，`--resume` 一定报形状错误。v18 是**从头训练**的干净基线。
2. **不传 `--resume`**：同上。副作用是 train_ppo 会新建 log.csv，迭代号从 **1** 起，
   而不是 4733 —— 换维度等于换编号体系。v18 段 = 1..950，v19 才是 951..1900。
3. **不传 `--level-weight`**：§11.52 店长已点头权重回 1。v16/v17 的 8/8 证据是
   「加了反而 -23pp」，v18 不背这个包袱。

等的是 `ppo_v17` 的 log.csv：迭代号到 `--iter` 或 mtime 超过 180s 判定已死，
两者任一满足就切段。切段时**先杀端口上的环境再拉起新的**，所以新脚本一定被加载。
"""

import argparse
import csv
import os
import re
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
PORTS = (8791, 8797, 8801, 8802)
LOG = os.path.join(SIM, "runs", "_chain_v18.log")


def say(msg):
    # 只 print：detach 时 stdout 已经重定向到 runs/_chain_v18.log（追加模式），
    # 再自己写一遍就会出现成对重复行（00:31:06 那两条就是这么来的）。
    print("[%s] %s" % (time.strftime("%m-%d %H:%M:%S"), msg), flush=True)


def last_iter(path):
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


def fresh(path, secs=180):
    """log.csv 还在写 -> 这一段活着。"""
    if not os.path.exists(path):
        return False
    return (time.time() - os.path.getmtime(path)) < secs


def rows(path):
    if not os.path.exists(path):
        return 0
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return sum(1 for ln in f if ln.strip())


def pids_on_port(port):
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


def restart_envs():
    say("重启四个战斗环境（装 R1022/R1023 观测 + R992/R993/R1017 规则）")
    for p in PORTS:
        for pid in pids_on_port(p):
            r = subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                               capture_output=True, text=True, errors="ignore")
            say("  [%d] 杀 PID %d -> %s" % (p, pid, "OK" if r.returncode == 0
                                           else r.stderr.strip()[:60]))
    time.sleep(3)
    for p in PORTS:
        left = pids_on_port(p)
        if left:
            say("  [%d] ⚠️ 仍被占用 PID %s —— 新进程会绑不上端口" % (p, left))

    boot = time.time()
    for p in PORTS:
        f = open(os.path.join(SIM, "runs", "_env%d.log" % p), "wb")
        subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                          "--script", "res://tools/sim/env_server.gd", "--port=%d" % p],
                         cwd=ROOT, stdout=f, stderr=f)
    say("  四个环境已拉起，等 listen…")

    t1 = time.time()
    ok = 0
    while time.time() - t1 < 120:
        ok = sum(1 for p in PORTS if pids_on_port(p))
        if ok == len(PORTS):
            break
        time.sleep(3)
    if ok != len(PORTS):
        say("⚠️ 只有 %d/%d 个端口在听，继续起训练（train_ppo 会自己报错）" % (ok, len(PORTS)))

    # 三件套：监听成功 + 日志是本次写的 + 字节数非 0
    good = 0
    for p in PORTS:
        logp = os.path.join(SIM, "runs", "_env%d.log" % p)
        head, size = "", 0
        try:
            size = os.path.getsize(logp)
            with open(logp, "rb") as f:
                head = f.read(400).decode("utf-8", "ignore")
        except OSError:
            pass
        listen = "监听 成功" in head
        newer = size > 0 and os.path.getmtime(logp) >= boot - 2
        good += 1 if (listen and newer) else 0
        say("  [%d] 监听成功=%s 本次写入=%s 字节=%d" % (p, listen, bool(newer), size))
    return good


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="ppo_v17")
    ap.add_argument("--dst", default="ppo_v18")
    ap.add_argument("--iter", type=int, default=4732, help="上一段收尾迭代号")
    ap.add_argument("--iters", type=int, default=950, help="新一段跑多少轮（新编号从 1 起）")
    ap.add_argument("--wait-hours", type=float, default=8.0)
    ap.add_argument("--detach", action="store_true", help="再 fork 一份并立即返回")
    ap.add_argument("--dry", action="store_true", help="只打印计划，不杀不起")
    ap.add_argument("--_child", action="store_true", help=argparse.SUPPRESS)
    args = ap.parse_args()

    src = os.path.join(SIM, "runs", args.src)
    dst = os.path.join(SIM, "runs", args.dst)
    src_log = os.path.join(src, "log.csv")
    dst_log = os.path.join(dst, "log.csv")

    if args.detach:
        os.makedirs(os.path.join(SIM, "runs"), exist_ok=True)
        fh = open(LOG, "ab")
        env = dict(os.environ)
        env["SIM_OBS_CTX"] = "1"          # 关键：train_ppo 由此继承新观测维度
        child = [sys.executable, "-u", os.path.abspath(__file__)]
        for a in sys.argv[1:]:
            if a != "--detach":
                child.append(a)
        child.append("--_child")
        flags = 0
        if os.name == "nt":
            flags = subprocess.CREATE_NEW_PROCESS_GROUP | subprocess.DETACHED_PROCESS
        pr = subprocess.Popen(child, cwd=SIM, stdout=fh, stderr=subprocess.STDOUT,
                              env=env, creationflags=flags, close_fds=True)
        print("v18 守夜已 detached：PID %d（等 %s 到 %d 后接 %s）"
              % (pr.pid, args.src, args.iter, args.dst))
        return 0

    os.makedirs(dst, exist_ok=True)
    if fresh(dst_log):
        say("⚠️ %s 已经在写日志，不重复启动。" % args.dst)
        return 0
    if rows(dst_log) > 0:
        bak = dst_log + ".prev%d" % int(time.time())
        os.replace(dst_log, bak)
        say("旧 %s 已改名 %s（本次是从头起的干净段）" % (os.path.basename(dst_log), os.path.basename(bak)))

    if args.dry:
        has_warm = os.path.exists(os.path.join(dst, "last.pt"))
        plan = ("warm 续训 %d..%d（--resume）" % (args.iter + 1, args.iter + args.iters)
                if has_warm else "从头 %d 轮（1..%d，无 --resume）" % (args.iters, args.iters))
        say("[dry] 等 %s 到 %d（当前 %d），之后重启 4 环境 + %s + 无 --level-weight"
            % (args.src, args.iter, last_iter(src_log), plan))
        return 0

    say("等 %s 收尾：目标 %d，当前 %d，存活=%s"
        % (args.src, args.iter, last_iter(src_log), fresh(src_log)))
    t0 = time.time()
    while True:
        it = last_iter(src_log)
        alive = fresh(src_log)
        if it >= args.iter or not alive:
            say("%s 收尾（迭代 %d，存活=%s，等了 %.0fs）"
                % (args.src, it, alive, time.time() - t0))
            break
        if time.time() - t0 > args.wait_hours * 3600:
            say("等了 %.1f 小时，放弃" % args.wait_hours)
            return 1
        try:
            with open(LOG, "a", encoding="utf-8") as f:
                f.write("[%s] 等待中：%s iter %d / %d\n"
                        % (time.strftime("%H:%M:%S"), args.src, it, args.iter))
        except OSError:
            pass
        time.sleep(60)

    if rows(src_log) == 0:
        say("⚠️ %s 一行都没有，仍按计划起新段（不空转）" % args.src)
    else:
        # 段尾快照，供离线评估（不入 git）
        snap = os.path.join(SIM, "runs", "_snap_%s_%d.pt" % (args.src, args.iter))
        try:
            import shutil
            for name in ("last.pt", "best.pt"):
                p = os.path.join(src, name)
                if os.path.exists(p):
                    shutil.copy2(p, snap.replace(".pt", "_%s" % name))
        except OSError as e:
            say("快照失败：%s" % e)

    good = restart_envs()
    if good < len(PORTS):
        say("⚠️ 环境三件套只有 %d/4 通过 —— 照旧起训练，但先记下" % good)

    # ── warm start：warm_v18.py 已经把 v17 权重补到 2178 列写进 dst/last.pt ──
    # 有这份 ckpt 就 --resume（编号接着 4733..），没有就从头（1..950）。
    warm = os.path.join(dst, "last.pt")

    def build(use_resume):
        cmd = [
            sys.executable, "-u", "train_ppo.py",
            "--iters", str(args.iter + args.iters if use_resume else args.iters),
            "--steps", "12288",
            "--eval-games", "40",
            "--curriculum", "0",
            "--tiers", "普通·易,普通·难,精英·易,精英·难,Boss",
            "--tier-weight", "普通·易:0.5,普通·难:0.8,精英·易:1.5,精英·难:3,Boss:3",
            "--decks", "runs/decks_g21.json",
            "--out", "runs/" + os.path.basename(dst),
            "--port", "8791", "--ports", "8797,8801,8802",
            "--device", "cpu", "--arch", "v2", "--hidden", "384",
            "--hp-ratio", "0.5,1.0",
            # 刻意不写 --level-weight：§11.52 权重回 1
        ]
        if use_resume:
            cmd.append("--resume")
        return cmd

    def run(use_resume, tag):
        cmd = build(use_resume)
        say("启动(%s)：" % tag + " ".join(cmd))
        say("SIM_OBS_CTX=%s（期望 STATE_DIM=2178）" % os.environ.get("SIM_OBS_CTX", "未设置"))
        with open(os.path.join(dst, "train.log"), "wb") as f:
            p = subprocess.Popen(cmd, cwd=SIM, stdout=f, stderr=f)
        t0 = time.time()
        while time.time() - t0 < 300:
            if rows(os.path.join(dst, "log.csv")) >= 2:
                say("%s 已落第一轮（用了 %.0fs）" % (tag, time.time() - t0))
                return p
            if p.poll() is not None:
                say("⚠️ %s 启动后退出 code=%s" % (tag, p.returncode))
                try:
                    with open(os.path.join(dst, "train.log"), "rb") as f:
                        tail = f.read()[-600:].decode("utf-8", "ignore")
                    say("train.log 尾：" + tail.replace("\n", " | ")[-500:])
                except OSError:
                    pass
                return p
            time.sleep(5)
        say("⚠️ %s 300s 内没落第二轮（进程在=%s），继续观察" % (tag, p.poll() is None))
        return p

    use_resume = os.path.exists(warm)
    p = run(use_resume, "warm" if use_resume else "fresh")
    if p.poll() is not None and use_resume:
        bad = warm + ".bad%d" % int(time.time())
        try:
            os.replace(warm, bad)
            say("warm ckpt 已改名 %s" % os.path.basename(bad))
        except OSError:
            pass
        say("退回从头训练（1..%d）" % args.iters)
        p = run(False, "fresh-fallback")
    if p.poll() is None:
        return p.wait()
    return p.returncode


if __name__ == "__main__":
    sys.exit(main())
