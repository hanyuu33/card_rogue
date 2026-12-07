"""定位实验：s15 与 s18 的**行为**到底一不一样。

背景：macro_s15/16/17/18 四段、22,688 局，`stage_ok/runs` 恒在 30.8~31.3%，
层均恒 1.310~1.314，精英掉血恒 63.0~63.8 —— 一致到小数点后两位，
不像「学得慢」，像「行为根本没变」。光看汇总分不开两种解释：

  (a) 策略冻结：梯度没把行为推动过（reward 边际为零 / 特征表达不够）；
  (b) 环境封顶：行为变了但结果被同一堵墙截断（stage_layer 1 的截断判定）。

诊断办法：同种子、同环境，让两个 ckpt 各走 3 局，**逐步比对「站在哪个节点、
选了哪个选项」**。若序列几乎逐条相同，就是 (a)；若选择不同而结局相同，就是 (b)。

用法：python _probe_stage_frozen.py --ports 8805 --games 3
"""

import argparse
import os
import re
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
DETACHED = 0x00000008


def pids_on_port(port):
    out = subprocess.run(["netstat", "-ano"], capture_output=True,
                         text=True, errors="ignore").stdout
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return sorted({int(m.group(1)) for ln in out.splitlines()
                   for m in [pat.search(ln)] if m})


def run_diag(ckpt, port, games, seed0, maxdec):
    cmd = [sys.executable, "-u", "diag_macro.py", "--ckpt", ckpt, "--port", str(port),
           "--games", str(games), "--seed0", str(seed0),
           "--max-decisions", str(maxdec)]
    r = subprocess.run(cmd, cwd=SIM, capture_output=True, text=True,
                       errors="ignore", encoding="utf-8")
    return r.stdout + (("\n[stderr]\n" + r.stderr) if r.stderr.strip() else "")


def parse(text):
    """→ [ [(节点, 选择), ...], ... ] 每局一条"""
    games, cur = [], None
    for ln in text.splitlines():
        m = re.search(r"处「(.*?)」", ln)
        if m:
            cur = m.group(1)
        m = re.match(r"\s+→ 选 \[(\d+)\] (.*)$", ln)
        if m:
            games.append((cur, m.group(2)))
            continue
        if "══ 第" in ln:
            cur = None
    # 按局切开：用「结局：」出现次数分组
    return games


def split_games(text):
    out, buf = [], []
    for ln in text.splitlines():
        if "══ 第" in ln:
            buf = []
            out.append(buf)
            continue
        m = re.search(r"处「(.*?)」", ln)
        if m and out:
            buf.append(("node", m.group(1)))
        m = re.match(r"\s+→ 选 \[(\d+)\] (.*)$", ln)
        if m and out:
            buf.append(("pick", m.group(2)))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ports", default="8805")
    ap.add_argument("--games", type=int, default=3)
    ap.add_argument("--seed0", type=int, default=777000)
    ap.add_argument("--max-decisions", type=int, default=120)
    ap.add_argument("--a", default="runs/macro_s15/best.pt")
    ap.add_argument("--b", default="runs/macro_s18/best.pt")
    args = ap.parse_args()
    port = int(args.ports.split(",")[0])

    boot = time.time()
    for pid in pids_on_port(port):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")
    lp = os.path.join(SIM, "runs", "_env%d.log" % port)
    f = open(lp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/run_env.gd",
                      "--port=%d" % port, "--battle=auto"],
                     cwd=ROOT, stdout=f, stderr=f, creationflags=DETACHED)
    t0 = time.time()
    while time.time() - t0 < 90 and not pids_on_port(port):
        time.sleep(2)
    head = open(lp, "rb").read(400).decode("utf-8", "ignore") if os.path.exists(lp) else ""
    print("诊断环境 %d：监听成功=%s 本次写入=%s" % (
        port, "监听 成功" in head, os.path.getmtime(lp) >= boot - 2))

    ta = run_diag(args.a, port, args.games, args.seed0, args.max_decisions)
    tb = run_diag(args.b, port, args.games, args.seed0, args.max_decisions)
    out = os.path.join(SIM, "runs", "_frozen_s15_vs_s18.txt")
    with open(out, "w", encoding="utf-8") as fh:
        fh.write("### %s\n%s\n\n### %s\n%s\n" % (args.a, ta, args.b, tb))
    print("原始轨迹已写 %s" % out)

    ga, gb = split_games(ta), split_games(tb)
    print("\n%-5s %-12s %-12s %-10s" % ("局", "s15 决策/结局层", "s18 决策/结局层", "选择序列一致"))
    for i in range(min(len(ga), len(gb))):
        # 只比「选了什么」，不比节点（节点会因血/金差异漂移）
        sa = [v for k, v in ga[i] if k == "pick"]
        sb = [v for k, v in gb[i] if k == "pick"]
        n = min(len(sa), len(sb))
        same = sum(1 for x in range(n) if sa[x] == sb[x])
        pre = 0
        for x in range(n):
            if sa[x] == sb[x]:
                pre += 1
            else:
                break
        la = _layer_of(ta, i)
        lb = _layer_of(tb, i)
        print("%-5d %-12s %-12s 前 %d 条相同/共 %d（%.0f%%，前缀 %d）"
              % (i + 1, "%d 步 / 层 %s" % (len(sa), la), "%d 步 / 层 %s" % (len(sb), lb),
                 same, n, 100.0 * same / max(1, n), pre))

    for pid in pids_on_port(port):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")
    print("诊断环境已关。")
    return 0


def _layer_of(text, idx):
    games = text.split("══ 第")
    if idx + 1 >= len(games):
        return "?"
    m = re.search(r"结局：.*?层 (\d+)", games[idx + 1])
    return m.group(1) if m else "?"


if __name__ == "__main__":
    sys.exit(main())
