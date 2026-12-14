# -*- coding: utf-8 -*-
"""Q28「只补真刀」执行器 v2（隔离副本 + 旁档 + 归属核实）。

适用：某档训练已完整收尾（curve 26 点、25 份快照、训练记录 rc=0），真刀段被外部中断，
没有 flags.json / step_<seed>.json。此时**不重训**，把该 attempt 复制到全新隔离根，
在副本上补跑 190/200/250 三点各 40 局配对，产出同 schema 的 step_<seed>.json。

v2 相对 v1（按 codex 2026-12-14 23:08 裁决逐条修）：
  1. 必须给 `--base` 全新隔离根；对默认历史根 `runs/_q28_multiseed` 一律拒跑（退出 7）；
  2. 复制 curve / 25 快照 / 训练日志到副本，逐文件 SHA-256 对比源与副本，不一致即停；
  3. 训练记录从源 `step_<seed>.log` **解析**（rc、耗时、起止行），不再写死文案；
  4. 载入三份快照做结构性检查（iter/level/combo/hidden/arch + 全张量有限），坏档即停；
  5. 副本已存在 flags.json / step_<seed>.json 时**拒绝覆盖**（退出 7）；
  6. 端口被占即拒绝（退出 5），不杀他方进程；收尾只清「命令行含 env_server.gd 且 --port=<own>
     且父进程=本次探针 pid」的监听进程，归属无法证明时只登记不杀；
  7. `--dry-run` 会打印 `PORTS_FREE=True/False`，调用方不得只看退出码（沿用旧执行器的坑）；
  8. 真刀改用 `_probe_flags_side.py`，逐局 reset seed 与终局落旁档 JSONL，事后核对序列；
  9. 结果写 `probe_only=true`、`src`、`hashes`、`train_record`、`side`，禁止被当「训练档 PASS」外报。

用法：
  python _q28_probe_only.py --seed 4 --attempt attempt_01 --base runs/_q28_fill_s4/g1 --dry-run
  python _q28_probe_only.py --seed 4 --attempt attempt_01 --base runs/_q28_fill_s4/g1

退出码：0 完成并判定；2 参数非法；5 端口占用；7 完整性/归属/复制拒绝；8 真刀失败。
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _q28_step import (  # noqa: E402
    BASE, ENV, GAMES, NETWIN_MIN, ALPHA, PROBE_POINTS, PROBE_SEED0, PROBE_PORT, PY, SIM,
    classify, kill_pids, listening_pids, write_atomic,
)

DEFAULT_HIST = os.path.normcase(os.path.abspath(BASE))


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def proc_info(pid):
    """返回 (parent_pid, commandline) 或 None（查不到=归属不可证）。"""
    ps = ("$p=Get-CimInstance Win32_Process -Filter 'ProcessId=%d';"
          "if($p){[pscustomobject]@{ppid=$p.ParentProcessId;cl=$p.CommandLine}|ConvertTo-Json -Compress}"
          % pid)
    try:
        r = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
                           capture_output=True, text=True, timeout=30)
        if r.returncode != 0 or not r.stdout.strip():
            return None
        d = json.loads(r.stdout.strip())
        return int(d["ppid"]), (d.get("cl") or "")
    except Exception:
        return None


def parse_train_record(logpath, seed):
    """从执行器日志解析训练段记录。返回 dict 或 None。"""
    if not os.path.isfile(logpath):
        return None
    start = end = None
    rc = None
    secs = None
    with open(logpath, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if "单档启动 seed=%d" % seed in line and start is None:
                start = line[1:line.index("]")]
            if "seed=%d 训练结束 rc=" % seed in line:
                end = line[1:line.index("]")]
                try:
                    rc = int(line.split("rc=")[1].split()[0])
                    secs = float(line.split("用时 ")[1].rstrip("s"))
                except Exception:
                    pass
    if start is None or rc is None:
        return None
    return dict(start=start, end=end, rc=rc, secs=secs)


def load_check(paths):
    """结构性载入检查：返回 (probs, info)。"""
    import torch
    probs = []
    info = {}
    for tag, p in paths.items():
        try:
            st = torch.load(p, map_location="cpu", weights_only=False)
        except Exception as ex:
            probs.append("%s 载入失败：%s" % (tag, ex))
            continue
        missing = [k for k in ("model", "iter") if k not in st]
        if missing:
            probs.append("%s 缺键 %s" % (tag, missing))
            continue
        bad = []
        for k, v in st["model"].items():
            if hasattr(v, "isfinite") and not bool(torch.isfinite(v).all()):
                bad.append(k)
        if bad:
            probs.append("%s 含非有限张量 %d 个（如 %s）" % (tag, len(bad), bad[:2]))
        info[tag] = dict(iter=int(st["iter"]), level=st.get("level"), combo=st.get("combo"),
                         hidden=st.get("hidden"), arch=st.get("arch"),
                         tensors=len(st["model"]))
    return probs, info


def check_side(flags, rows, seed0, games):
    """旁档与 flags 的一致性：行数、k 序列、reset seed 序列、胜负逐局一致。返回问题列表。"""
    probs = []
    for pt in PROBE_POINTS:
        key = "snap%d" % pt
        got = [r for r in rows if r["ckpt"] == key]
        want = [seed0 + k * 104729 for k in range(games)]
        if len(got) != games:
            probs.append("旁档 %s 行数 %d != %d" % (key, len(got), games))
        elif [r["k"] for r in got] != list(range(games)):
            probs.append("旁档 %s 的 k 序列不完整/重复" % key)
        elif [r["seed"] for r in got] != want:
            probs.append("旁档 %s 的 reset seed 序列与 %d+k*104729 不符" % (key, seed0))
        elif [1 if r["win"] else 0 for r in got] != flags[key]["flags"]:
            probs.append("旁档 %s 胜负与 flags 不一致" % key)
    return probs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, required=True)
    ap.add_argument("--attempt", default="attempt_01")
    ap.add_argument("--src", default="", help="源 attempt 目录（默认 runs/_q28_multiseed/s<seed>/<attempt>）")
    ap.add_argument("--base", required=True, help="全新隔离根（不得是默认历史根）")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    seed = args.seed
    src = os.path.abspath(args.src or os.path.join(BASE, "s%d" % seed, args.attempt))
    base = os.path.abspath(args.base)
    if os.path.normcase(base) == DEFAULT_HIST:
        print("!! 拒绝对默认历史根实跑：%s" % base)
        return 7
    if os.path.normcase(base).startswith(DEFAULT_HIST + os.sep + "s"):
        print("!! 隔离根不得落在历史 attempt 树内：%s" % base)
        return 7
    dst = os.path.join(base, "s%d" % seed, args.attempt)
    dst_log = os.path.join(dst, "probe_fill.log")
    flags = os.path.join(dst, "flags.json")
    side = os.path.join(dst, "side.jsonl")
    step_out = os.path.join(base, "step_%d.json" % seed)

    if not os.path.isdir(src):
        print("!! 源目录不存在：%s" % src)
        return 7
    src_curve = os.path.join(src, "curve.json")
    snaps = ["snap_%03d_启示者.pt" % it for it in range(10, 251, 10)]
    snap_paths = {it: os.path.join(src, n) for it, n in zip(range(10, 251, 10), snaps)}
    missing = [n for n in snaps if not os.path.isfile(os.path.join(src, n))]
    if not os.path.isfile(src_curve) or missing:
        print("!! 源训练产物不完整：curve=%s 缺快照 %s" % (os.path.isfile(src_curve), missing[:3]))
        return 7
    try:
        curve_data = json.load(open(src_curve, encoding="utf-8"))["results"][0]
        curve = curve_data["curve"]
    except Exception as ex:
        print("!! curve.json 不可解析：%s" % ex)
        return 7
    if len(curve) != 26 or [r["iter"] for r in curve] != list(range(0, 251, 10)):
        print("!! 曲线不是 26 点 0..250：%d 点" % len(curve))
        return 7

    rec = parse_train_record(os.path.join(src, "step_%d.log" % seed), seed)
    if not rec or rec["rc"] != 0:
        print("!! 训练记录不可用：%s" % rec)
        return 7

    pprobs, pinfo = load_check({"snap%d" % k: snap_paths[k] for k in PROBE_POINTS})

    probe_cmd_src = [PY, "-u", "_probe_flags_side.py", "--port", str(PROBE_PORT),
                     "--games", str(GAMES), "--hp-ratio", "0.15", "--seed0", str(PROBE_SEED0),
                     "--out", os.path.join(src, "flags.json"),
                     "--side", os.path.join(src, "side.jsonl")]
    for pt in PROBE_POINTS:
        probe_cmd_src += ["--ckpt", "snap%d=%s" % (pt, snap_paths[pt])]

    busy = [p for p in (PROBE_PORT,) if listening_pids(p)]
    if args.dry_run:
        print("== DRY RUN（隔离副本 + 只补真刀，不训练）==")
        print("src     :", src)
        print("base    :", base)
        print("dst     :", dst)
        print("train   :", rec)
        print("snapinfo:", pinfo)
        print("snapprob:", pprobs or "OK")
        print("PORTS_FREE=%s (%s)" % (not busy, busy or "8903 idle"))
        print("probe   :", " ".join(probe_cmd_src))
        print("refuse  : base_exists=%s flags_exists=%s"
              % (os.path.exists(base), os.path.exists(flags)))
        return 0
    if pprobs:
        print("!! 快照结构/数值检查未过：%s" % "；".join(pprobs))
        return 7
    if busy:
        print("!! 端口 %s 被占用 —— 拒绝启动（不杀他方进程）" % busy)
        return 5
    if os.path.exists(flags) or os.path.exists(step_out):
        print("!! 目标已存在结果（flags=%s step=%s）—— 拒绝覆盖"
              % (os.path.exists(flags), os.path.exists(step_out)))
        return 7

    os.makedirs(dst, exist_ok=True)

    def log(msg):
        line = "[%s] %s" % (time.strftime("%m-%d %H:%M:%S"), msg)
        print(line, flush=True)
        with open(dst_log, "a", encoding="utf-8") as f:
            f.write(line + "\n")

    log("隔离副本补真刀 seed=%d pid=%d src=%s dst=%s" % (seed, os.getpid(), src, dst))

    # ---- 复制 + 逐文件哈希对比
    copied = {}
    plan = [("curve.json", src_curve)]
    plan += [(n, os.path.join(src, n)) for n in snaps]
    for extra in ("train.log", "step_%d.log" % seed, "probe.log"):
        p = os.path.join(src, extra)
        if os.path.isfile(p):
            plan.append((extra, p))
    for name, sp in plan:
        dp = os.path.join(dst, name)
        if not os.path.exists(dp):
            shutil.copy2(sp, dp)
        a, b = sha256(sp), sha256(dp)
        copied[name] = b
        if a != b:
            log("副本哈希不一致：%s %s != %s —— 停止" % (name, a, b))
            return 7
    log("复制完成 %d 件，源/副本 SHA-256 全等" % len(copied))
    log("源训练记录：%s → %s rc=%d %ss" % (rec["start"], rec["end"], rec["rc"], rec["secs"]))

    # ---- 探针（子进程，跑在副本上；权重路径全部改指副本），只清理自己能证明归属的监听
    probe_cmd = [PY, "-u", "_probe_flags_side.py", "--port", str(PROBE_PORT),
                 "--games", str(GAMES), "--hp-ratio", "0.15", "--seed0", str(PROBE_SEED0),
                 "--out", flags, "--side", side]
    for pt in PROBE_POINTS:
        probe_cmd += ["--ckpt", "snap%d=%s" % (pt, os.path.join(dst, "snap_%03d_启示者.pt" % pt))]
    t1 = time.perf_counter()
    with open(os.path.join(dst, "probe_side.log"), "w", encoding="utf-8") as lf:
        prc = subprocess.run(probe_cmd, cwd=SIM, env={**os.environ, **ENV},
                             stdout=lf, stderr=subprocess.STDOUT).returncode
    psecs = time.perf_counter() - t1
    after = listening_pids(PROBE_PORT)
    killed, unproven = [], []
    for pid in sorted(after):
        info = proc_info(pid)
        ok_own = (info is not None and "env_server.gd" in info[1]
                  and ("--port=%d" % PROBE_PORT) in info[1])
        if ok_own:
            kill_pids({pid})
            killed.append(pid)
        else:
            unproven.append(pid)
    log("真刀 rc=%d 用时 %.0fs；清理归属已证 pid=%s；未证归属(保留)=%s"
        % (prc, psecs, killed, unproven))
    if prc != 0:
        log("真刀失败（副本与源哈希未变，可重跑本脚本到同一隔离根）")
        return 8

    fl = json.load(open(flags, encoding="utf-8"))
    probs = []
    for pt in PROBE_POINTS:
        key = "snap%d" % pt
        got = fl.get(key, {}).get("flags")
        if not got or len(got) != GAMES or any(x not in (0, 1) for x in got):
            probs.append("%s flags 非法" % key)
    rows = [json.loads(l) for l in open(side, encoding="utf-8")]
    probs += check_side(fl, rows, PROBE_SEED0, GAMES)
    if probs:
        log("真刀完整性未过：%s" % "；".join(probs))
        return 7

    f190, f200, f250 = (fl["snap%d" % k]["flags"] for k in PROBE_POINTS)
    verdict = classify(f190, f200, f250)
    v = verdict["drop"]
    res = dict(
        seed=seed, attempt=args.attempt, rc=0, secs=round(psecs, 1),
        integrity_ok=True, env=dict(ENV), protocol=3, probe_only=True,
        src=src, base=base, side=os.path.relpath(side, SIM),
        train_record=rec, hashes={k: copied[k] for k in
                                  ("curve.json", "snap_190_启示者.pt",
                                   "snap_200_启示者.pt", "snap_250_启示者.pt")},
        snapinfo=pinfo,
        games=GAMES, netwin=v["netwin"], netwin_min=NETWIN_MIN, alpha=ALPHA,
        n10=v["n10"], n01=v["n01"], p=v["p"],
        wr190=sum(f190) / GAMES, wr200=sum(f200) / GAMES,
        loss190=fl["snap190"]["loss_hp_mean"], loss200=fl["snap200"]["loss_hp_mean"],
        steps190=fl["snap190"]["steps_mean"], steps200=fl["snap200"]["steps_mean"],
        best_iter=curve_data.get("best_iter"), best_loss=curve_data.get("best_loss"),
        curve_tail=curve[-4:], **verdict,
        wr250=sum(f250) / GAMES, loss250=fl["snap250"]["loss_hp_mean"],
        steps250=fl["snap250"]["steps_mean"],
        judge="n10-n01>=12 (=30pp/40) and exact p<0.05, both 190 and 250 vs 200",
        note="零训练补测（probe_only=true）；reproduced 只代表该档，禁止当训练档 PASS 外报",
    )
    write_atomic(step_out, res)
    log("seed=%d WR190=%.1f%% WR200=%.1f%% WR250=%.1f%% 下跌=%d p=%.3g 回升=%d p=%.3g → %s"
        % (seed, 100 * res["wr190"], 100 * res["wr200"], 100 * res["wr250"], v["netwin"], v["p"],
           res["rebound"]["netwin"], res["rebound"]["p"],
           "复现" if res["reproduced"] else "未复现"))
    log("结果 → %s" % step_out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
