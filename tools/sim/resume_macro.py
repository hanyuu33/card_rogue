"""续跑局外（macro）训练：重启 4 个整局环境 → 从上一段 ckpt 接到新一段。

为什么单独写一个：`chain_s17.py` 把「热启动 ckpt」硬编码成 `macro_s16/best.pt`
并且 `--out` 固定 `macro_s17`，续跑（从 s17 的 last.pt 接着跑、写到 s18）改不动参数。
这里只做三件事，参数全部显式：

  1. 按端口杀旧 `run_env`（端口独占，监听该端口的必然是环境进程，直接杀安全）；
  2. 用**当前** `run_env.gd` 重新拉起（常驻进程启动那刻就把脚本编进去了，
     改过 run_env.gd 就必须重启，否则训练连的是旧代码）；
  3. 起 `macro_ppo --ckpt <src>/last.pt --out runs/<dst>`，日志写 `<dst>/train.log`。

用法：
  python resume_macro.py --src macro_s17 --dst macro_s18 --iters 300
"""

import argparse
import os
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")
PORTS = (8796, 8798, 8799, 8800)


def pids_on_port(port):
    """枚举监听该端口的 PID（Windows：netstat -ano）。"""
    import re
    out = subprocess.run(["netstat", "-ano"], capture_output=True,
                         text=True, errors="ignore").stdout
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for ln in out.splitlines() for m in [pat.search(ln)] if m]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="macro_s17")
    ap.add_argument("--dst", default="macro_s18")
    ap.add_argument("--iters", type=int, default=300)
    ap.add_argument("--episodes", type=int, default=32)
    ap.add_argument("--stage-layer", type=int, default=1)
    ap.add_argument("--eval-games", type=int, default=12)
    ap.add_argument("--rand-prob", type=float, default=0.0,
                    help="局外随机探索概率（店长 12-08 起用 0.3）：随机步照常推进、"
                         "不进 buffer / 不记损失；透传给 macro_ppo.py")
    ap.add_argument("--no-restart-env", action="store_true",
                    help="不杀/不重启 4 个 run_env，直接复用当前在听的端口"
                         "（env 代码未变、且已有训练依赖时用它）")
    ap.add_argument("--ckpt-name", default="last.pt",
                    help="从 src 里选哪份权重热启：last.pt（默认）/ best.pt（按 clear*10+stage_ok 挑的最好一次）")
    ap.add_argument("--ctx", action="store_true",
                    help="开全观测 SIM_OBS_CTX=1（全局 38→174）。必须配合**重启 env**"
                         "（旧 env 进程吐不出 tools/cls/boss/map_left），否则新增维度恒 0")
    args = ap.parse_args()

    src = os.path.join(SIM, "runs", args.src)
    dst = os.path.join(SIM, "runs", args.dst)
    ckpt = os.path.join(src, args.ckpt_name)
    if not os.path.exists(ckpt):
        print("找不到 %s" % ckpt)
        return 1

    env = os.environ.copy()
    if args.ctx:
        env["SIM_OBS_CTX"] = "1"
        print("全观测 SIM_OBS_CTX=1（GLOBAL 38→174）已设；务必重启 env 才能吐全字段")
    else:
        env.pop("SIM_OBS_CTX", None)
    print("热启权重：%s" % ckpt)

    boot = time.time()
    if args.no_restart_env:
        listening = [p for p in PORTS if pids_on_port(p)]
        print("复用现有整局环境：%d/%d 在听（%s）"
              % (len(listening), len(PORTS), ",".join(map(str, listening))))
        if len(listening) != len(PORTS):
            print("⚠️ 端口没齐，macro_ppo 的 wait_port 会等；缺的端口需人工补")
    else:
        for p in PORTS:
            for pid in pids_on_port(p):
                # ⚠️ 2026-12-07 修正：这里原来写的是 `"//F"`。双斜杠是 **Git Bash** 的写法，
                #    从 Python 直接交给 taskkill 时它会把 `//F` 当成文件名 → **杀不掉任何进程**，
                #    而脚本不看返回码，照印「杀 PID」。结果：旧 run_env 还占着端口，新起的
                #    四个全部「监听 失败 22」，测试连的还是旧进程（§11.23 的老坑换了张脸）。
                r = subprocess.run(["taskkill", "/F", "/T", "/PID", str(pid)],
                                   capture_output=True, text=True, errors="ignore")
                print("  [%d] 杀 PID %d -> %s"
                      % (p, pid, "OK" if r.returncode == 0
                         else (r.stderr or r.stdout).strip()[:50]))
        time.sleep(3)
        for p in PORTS:
            left = pids_on_port(p)
            if left:
                print("  [%d] ⚠️ 仍被占用 %s" % (p, left))

        for p in PORTS:
            f = open(os.path.join(SIM, "runs", "_env%d.log" % p), "wb")
            subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                              "--script", "res://tools/sim/run_env.gd",
                              "--port=%d" % p, "--battle=auto"],
                             cwd=ROOT, stdout=f, stderr=f,
                             creationflags=0x00000008)
        t0 = time.time()
        ok = 0
        while time.time() - t0 < 120:
            ok = sum(1 for p in PORTS if pids_on_port(p))
            if ok == len(PORTS):
                break
            time.sleep(3)
        print("整局环境 %d/%d 在听（%.0fs）" % (ok, len(PORTS), time.time() - t0))
        # 校验「是本次拉起的」：日志头里有监听成功，且文件是新写的
        for p in PORTS:
            lp = os.path.join(SIM, "runs", "_env%d.log" % p)
            try:
                head = open(lp, "rb").read(400).decode("utf-8", "ignore")
            except OSError:
                head = ""
            print("  [%d] 监听成功=%s 本次写入=%s"
                  % (p, "监听 成功" in head, bool(head) and os.path.getmtime(lp) >= boot - 2))
        if ok != len(PORTS):
            print("⚠️ 端口没齐，仍继续起训练（macro_ppo 自己会 wait_port）")

    os.makedirs(dst, exist_ok=True)
    cmd = [sys.executable, "-u", "macro_ppo.py",   # -u：train.log 需要实时可读
           "--iters", str(args.iters), "--episodes", str(args.episodes),
           "--diff", "0", "--max-decisions", "220", "--battle", "auto",
           "--stage-layer", str(args.stage_layer),
           "--rand-prob", str(args.rand_prob),
           "--ckpt", ckpt, "--out", dst,
           "--port", "8796", "--ports", "8798,8799,8800",
           "--eval-games", str(args.eval_games)]
    print("启动：" + " ".join(cmd[1:]))
    with open(os.path.join(dst, "train.log"), "wb") as f:
        return subprocess.call(cmd, cwd=SIM, env=env,
                               stdout=f, stderr=subprocess.STDOUT)


if __name__ == "__main__":
    sys.exit(main())
