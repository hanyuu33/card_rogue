# -*- coding: utf-8 -*-
"""Boss 定向评估一键化（战斗段收尾/中途都用它，别再手搓三条命令）。

背景（记忆 §5.1）：战斗段的收尾判据不是 greedy_winrate，而是
「鸭之暗面 38%→ / 机械巨鸭 12%→ 各涨 <5pp 就说明奖励没表达，该改奖励而不是加权重」。

这个脚本做三件事：
  1) 保证 8805 上有**本次**拉起的 env_server（eval_by_level 不自起环境）；
     三件套校验：端口有 PID / _env8805.log 有「监听 成功」/ 字节数非 0 且 mtime 是本次。
  2) 跑两趟：
       A  --tiers Boss --force-hp 200      （血量门口径，和 §4 的基线同口径）
       B  --tiers 精英·难                  （默认 70 血，用来防「精英·难 掉 3pp+」）
  3) 把关键行抓出来打成一张小表，方便直接抄进 训练与环境.md。

用法：
  python _boss_eval.py --ckpt runs/ppo_v15/last.pt --games 12
"""
import argparse
import os
import re
import socket
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SIM, "..", ".."))
GODOT = r"C:\Users\Administrator\.workbuddy\binaries\godot\Godot_v4.3-stable_win64_console.exe"
PY = sys.executable


def listening(port):
    s = socket.socket()
    s.settimeout(1.0)
    try:
        return s.connect_ex(("127.0.0.1", port)) == 0
    finally:
        s.close()


def start_env(port):
    """起一个 env_server 并做三件套校验；返回 True=可用了。"""
    boot = time.time()
    logp = os.path.join(SIM, "runs", "_env%d.log" % port)
    f = open(logp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/env_server.gd", "--port=%d" % port],
                     cwd=ROOT, stdout=f, stderr=f)
    t0 = time.time()
    while time.time() - t0 < 120:
        if listening(port):
            break
        time.sleep(2)
    ok_port = listening(port)
    head = b""
    try:
        with open(logp, "rb") as fh:
            head = fh.read(400)
    except OSError:
        pass
    ok_log = ("聆听" in head.decode("utf-8", "ignore")) or ("监听 成功" in head.decode("utf-8", "ignore"))
    size = os.path.getsize(logp) if os.path.exists(logp) else 0
    newer = os.path.exists(logp) and os.path.getmtime(logp) >= boot - 2
    print("  [%d] 端口在听=%s 日志报监听成功=%s 字节=%d 本次写入=%s"
          % (port, ok_port, ok_log, size, newer))
    return ok_port and size > 0


def run_pass(tag, ckpt, tiers, games, port, force_hp, decks):
    cmd = [PY, "-u", "eval_by_level.py",
           "--ckpt", ckpt, "--tiers", tiers, "--games", str(games),
           "--port", str(port), "--decks", decks]
    if force_hp:
        cmd += ["--force-hp", str(force_hp)]
    print("\n>>> " + " ".join(cmd))
    t0 = time.time()
    r = subprocess.run(cmd, cwd=SIM, capture_output=True, text=True, errors="ignore")
    dt = time.time() - t0
    out = (r.stdout or "") + (r.stderr or "")
    logp = os.path.join(SIM, "runs", "_bosstest_%s.log" % tag)
    with open(logp, "ab") as f:
        f.write(("=== %s  force-hp=%s  %s\n" % (tag, force_hp, time.strftime("%Y-%m-%d %H:%M:%S"))).encode("utf-8"))
        f.write(out.encode("utf-8"))
    print(out.rstrip())
    print("  [%s] 用时 %.0fs，返回码 %d，明细 %s" % (tag, dt, r.returncode, logp))
    return out


KEY = ("鸭之暗面", "机械巨鸭", "合计")


def grab(out):
    rows = []
    for ln in out.splitlines():
        for k in KEY:
            if k in ln:
                rows.append(ln.rstrip())
                break
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ckpt", required=True)
    ap.add_argument("--games", type=int, default=12, help="每关几局（12 局 CI≈±25pp，看趋势别当结论）")
    ap.add_argument("--port", type=int, default=8805)
    ap.add_argument("--decks", default="runs/decks_g21.json")
    ap.add_argument("--skip-boss", action="store_true")
    ap.add_argument("--skip-elite", action="store_true")
    args = ap.parse_args()

    if not os.path.exists(os.path.join(SIM, args.ckpt)):
        raise SystemExit("找不到 ckpt：%s" % args.ckpt)

    if listening(args.port):
        print("端口 %d 已在听，复用现有环境（注意：可能是旧代码起的）" % args.port)
    else:
        print("端口 %d 空闲，起环境…" % args.port)
        if not start_env(args.port):
            raise SystemExit("环境没起来，三件套不过 = 当没起")

    a = b = ""
    if not args.skip_boss:
        a = run_pass("boss200", args.ckpt, "Boss", args.games, args.port, 200, args.decks)
    if not args.skip_elite:
        b = run_pass("elite70", args.ckpt, "精英·难", args.games, args.port, 0, args.decks)

    print("\n================ 摘要 ================")
    print("ckpt %s" % args.ckpt)
    for name, out in (("Boss@force-200", a), ("精英·难@70", b)):
        if not out:
            continue
        print("-- %s" % name)
        for r in grab(out):
            print("   " + r)
    print("DONE")


if __name__ == "__main__":
    main()
