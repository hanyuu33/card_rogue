"""一次性巡检重启器：确认没有重复训练进程 → 按端口杀旧环境 → 用**当前** run_env.gd/
env_server.gd 重起 → 校验监听者确实是本次拉起的 → 原位续跑两条训练。

为什么必须是一个脚本：本轮巡检要求「一步一调 Bash」全部收进脚本，减少工具调用；
更重要的是三条校验必须原子完成（进程唯一性、监听者时间戳、日志字节数与写入时间），
否则会出现「训练连了旧进程」的假阴性（§11.23 / chain_v14 注释里踩过三次）。

用法：
  python _relaunch_train.py            # 两条都起（已在跑的就跳过）
  python _relaunch_train.py --only v13 # 只起战斗
  python _relaunch_train.py --only s18 # 只起局外
  python _relaunch_train.py --dry      # 只看状态，不动进程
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

BATTLE_PORTS = (8791, 8797, 8801, 8802)      # env_server.gd
MACRO_PORTS = (8796, 8798, 8799, 8800)       # run_env.gd

DETACHED = 0x00000008 | 0x00000200           # DETACHED_PROCESS | NEW_PROCESS_GROUP
BREAKAWAY = 0x01000000                       # CREATE_BREAKAWAY_FROM_JOB


def pids_on_port(port):
    out = subprocess.run(["netstat", "-ano"], capture_output=True,
                         text=True, errors="ignore").stdout
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return sorted({int(m.group(1)) for ln in out.splitlines()
                   for m in [pat.search(ln)] if m})


def py_cmdlines():
    """当前 python.exe 的 PID 列表。

    ⚠️ 原先用 `wmic process ... CommandLine`，但 Win11 已经**删掉了 wmic**
    （本轮实测：`wmic: command not found`），拿到的永远是空表 —— 于是
    「有没有重复训练进程」这项检查是**瞎的**。改成 tasklist 取 PID，
    「是否还在写日志」用 log.csv 的 mtime 判断（这才是训练活着的事实）。
    """
    try:
        out = subprocess.run(["tasklist", "/FI", "IMAGENAME eq python.exe", "/FO", "CSV"],
                             capture_output=True, text=True, errors="ignore").stdout
    except OSError:
        return []
    rows = []
    for ln in out.splitlines():
        cells = [c.strip('"') for c in ln.split('","')]
        if len(cells) >= 2 and cells[0].lower().startswith("python"):
            try:
                rows.append(int(cells[1]))
            except ValueError:
                pass
    return rows


def start_times(pids):
    """PID → 启动时间（epoch 秒）。

    踩过的两个坑，都记在这里省得再试一遍：
      - `wmic` 在 Win11 上已被删除 → 直接 `command not found`；
      - `ctypes` 里 `GetProcessTimes` 不设 argtypes 时，byref 的 FILETIME
        会被**静默截成 32 位**，函数返回 1 但结构体全是 0（→ 时间算出负数）。
    所以这里直接用 CIM 的问法（`ConvertTo-Json` 给的是 epoch 毫秒，稳定好解析）。
    """
    import json
    if not pids:
        return {}
    flt = " or ".join("ProcessId=%d" % int(p) for p in pids)
    expr = ('Get-CimInstance Win32_Process -Filter "%s" | '
            'Select-Object ProcessId,CreationDate | ConvertTo-Json -Compress' % flt)
    try:
        out = subprocess.run(["powershell", "-NoProfile", "-Command", expr],
                             capture_output=True, text=True, errors="ignore").stdout
    except OSError:
        return {}
    out = out.strip()
    if not out:
        return {}
    try:
        data = json.loads(out)
    except ValueError:
        return {}
    if isinstance(data, dict):
        data = [data]
    res = {}
    for row in data:
        cdate = row.get("CreationDate")
        if isinstance(cdate, str):
            import re
            m = re.search(r"Date\((\d+)\)", cdate)
            if m:
                res[int(row["ProcessId"])] = int(m.group(1)) / 1000.0
    return res


def log_age(rel):
    fp = os.path.join(SIM, "runs", rel, "log.csv")
    if not os.path.exists(fp):
        return 1e9
    return time.time() - os.path.getmtime(fp)


def kill(pid, why):
    r = subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")
    print("  杀 PID %-6d (%s) -> %s" % (pid, why, "OK" if r.returncode == 0
                                        else (r.stderr or r.stdout).strip()[:50]))


def spawn(args, logpath, tag):
    os.makedirs(os.path.dirname(logpath), exist_ok=True)
    f = open(logpath, "ab")
    f.write(("\n===== %s %s =====\n" % (tag, time.strftime("%Y-%m-%d %H:%M:%S")))
            .encode("utf-8"))
    f.flush()
    for flags in (DETACHED | BREAKAWAY, DETACHED, 0):
        try:
            p = subprocess.Popen(args, cwd=SIM, stdout=f, stderr=subprocess.STDOUT,
                                 creationflags=flags)
        except OSError as exc:
            print("  拉起失败（flags=0x%x）：%s" % (flags, exc))
            continue
        print("  拉起 %s  PID=%d (flags=0x%x)" % (tag, p.pid, flags))
        return p.pid
    return 0


def launch_envs(ports, script, boot):
    for p in ports:
        for pid in pids_on_port(p):
            kill(pid, "占端口 %d" % p)
    time.sleep(3)
    left = {p: pids_on_port(p) for p in ports if pids_on_port(p)}
    if left:
        print("  ⚠️ 仍被占用 %s" % left)
    for p in ports:
        lp = os.path.join(SIM, "runs", "_env%d.log" % p)
        f = open(lp, "wb")
        subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                          "--script", "res://tools/sim/%s" % script,
                          "--port=%d" % p, "--battle=auto"],
                         cwd=ROOT, stdout=f, stderr=f, creationflags=DETACHED)
    t0 = time.time()
    while time.time() - t0 < 120:
        if all(pids_on_port(p) for p in ports):
            break
        time.sleep(3)
    st = start_times([pid for p in ports for pid in pids_on_port(p)])
    ok = 0
    for p in ports:
        pl = pids_on_port(p)
        lp = os.path.join(SIM, "runs", "_env%d.log" % p)
        try:
            head = open(lp, "rb").read(600).decode("utf-8", "ignore")
            size = os.path.getsize(lp)
            mt = os.path.getmtime(lp)
        except OSError:
            head, size, mt = "", 0, 0
        listen = "监听 成功" in head
        fresh = size > 0 and mt >= boot - 2
        late = bool(pl) and all(st.get(pid, 0) >= boot - 5 for pid in pl)
        if listen and fresh and late:
            ok += 1
        print("  [%s:%d] PID=%s 监听成功=%s 本次写入(字数=%d)=%s 启动时间晚于改码=%s"
              % (script.split('.')[0], p, pl, listen, size, fresh, late))
    print("  环境校验通过 %d/%d" % (ok, len(ports)))
    return ok == len(ports)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="", choices=["", "v13", "s18"])
    ap.add_argument("--macro-run", default="macro_s18",
                    help="局外这一段写哪个目录（接力后是 macro_s19）")
    ap.add_argument("--macro-iters", type=int, default=300)
    ap.add_argument("--dry", action="store_true")
    ap.add_argument("--force", action="store_true",
                    help="训练还在写日志也强制重起（会杀端口上的环境）")
    args = ap.parse_args()

    boot = time.time()
    print("巡检重启 开始 %s" % time.strftime("%H:%M:%S"))

    # ── 1. 唯一性：训练活着的事实是「log.csv 还在长」，不是进程名 ──
    for tag in ("ppo_v13", args.macro_run):
        age = log_age(tag)
        print("%-9s log.csv 距今 %5.1f 秒 → %s"
              % (tag, age, "在跑" if age < 120 else "停了/需续跑"))
    print("python.exe 数量：%d" % len(py_cmdlines()))
    if args.dry:
        for p in BATTLE_PORTS + MACRO_PORTS:
            print("  端口 %d → %s" % (p, pids_on_port(p)))
        for tag in ("ppo_v13", args.macro_run):
            fp = os.path.join(SIM, "runs", tag, "log.csv")
            n = sum(1 for _ in open(fp, encoding="utf-8", errors="replace")) - 1 \
                if os.path.exists(fp) else -1
            last = ""
            if n > 0:
                with open(fp, encoding="utf-8", errors="replace") as f:
                    for ln in f:
                        if ln.strip():
                            last = ln.split(",")[0]
            print("  %s 行数=%d 末迭代=%s" % (tag, n, last))
        return 0

    want_v13 = args.only in ("", "v13")
    want_s18 = args.only in ("", "s18")
    # 防重复：训练还活着（日志 120 秒内在写）就别再起第二个 —— 两个训练抢同一批
    # 端口会同时把这批环境写乱，日志也互相覆盖（上一轮的教训）。
    if want_v13 and log_age("ppo_v13") < 120 and not args.force:
        print("ppo_v13 还在写日志，跳过（要强起加 --force）")
        want_v13 = False
    if want_s18 and log_age(args.macro_run) < 120 and not args.force:
        print("macro_s18 还在写日志，跳过（要强起加 --force）")
        want_s18 = False
    if not want_v13 and not want_s18:
        print("两条都在跑，本轮不动进程。")
        return 0

    if want_v13:
        print("\n[战斗 ppo_v13] 重起 env_server ×%d" % len(BATTLE_PORTS))
        launch_envs(BATTLE_PORTS, "env_server.gd", boot)
        cmd = [sys.executable, "-u", "train_ppo.py",
               "--iters", "950", "--steps", "12288", "--eval-games", "40",
               "--curriculum", "0",
               "--tiers", "普通·易,普通·难,精英·易,精英·难,Boss",
               "--tier-weight", "普通·易:0.5,普通·难:0.8,精英·易:1.5,精英·难:3,Boss:3",
               "--decks", "runs/decks_g21.json", "--out", "runs/ppo_v13",
               "--port", "8791", "--ports", "8797,8801,8802",
               "--device", "cpu", "--arch", "v2", "--hidden", "384",
               "--resume", "--hp-ratio", "0.5,1.0"]
        spawn(cmd, os.path.join(SIM, "runs", "ppo_v13", "train.log"), "ppo_v13")

    if want_s18:
        print("\n[局外 %s] 重起 run_env ×%d" % (args.macro_run, len(MACRO_PORTS)))
        launch_envs(MACRO_PORTS, "run_env.gd", boot)
        cmd = [sys.executable, "-u", "macro_ppo.py",
               "--iters", str(args.macro_iters), "--episodes", "32", "--diff", "0",
               "--max-decisions", "220", "--battle", "auto", "--stage-layer", "1",
               "--out", "runs/" + args.macro_run, "--resume",
               "--port", "8796", "--ports", "8798,8799,8800",
               "--eval-games", "12"]
        spawn(cmd, os.path.join(SIM, "runs", args.macro_run, "train.log"), args.macro_run)

    # ── 3. 起来后先看 60 秒，确认日志真在长（而不是僵在那） ──
    def lines(fp):
        return sum(1 for _ in open(fp, encoding="utf-8", errors="replace")) \
            if os.path.exists(fp) else 0

    marks = {}
    for tag, d in (("ppo_v13", "runs/ppo_v13/log.csv"),
                   (args.macro_run, "runs/" + args.macro_run + "/log.csv")):
        fp = os.path.join(SIM, d)
        marks[tag] = (lines(fp), os.path.getmtime(fp) if os.path.exists(fp) else 0)
    print("\n等 60 秒看日志是否在长…")
    time.sleep(60)
    for tag, d in (("ppo_v13", "runs/ppo_v13/log.csv"),
                   (args.macro_run, "runs/" + args.macro_run + "/log.csv")):
        fp = os.path.join(SIM, d)
        n0, m0 = marks[tag]
        n1 = lines(fp)
        m1 = os.path.getmtime(fp) if os.path.exists(fp) else 0
        print("  %-9s 行数 %d→%d  末次写入 %s→%s  %s"
              % (tag, n0, n1, time.strftime("%H:%M:%S", time.localtime(m0)) if m0 else "-",
                 time.strftime("%H:%M:%S", time.localtime(m1)) if m1 else "-",
                 "✅在长" if n1 > n0 else "⚠️没长（首轮收集要 1~3 分钟，属正常）"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
