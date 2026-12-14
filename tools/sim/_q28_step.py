# -*- coding: utf-8 -*-
"""队列28 末段断崖 · 多 seed 复现的「单档执行器」v3（一档一 seed，前台同步）。

v3 协议：seed 2/3/4 各 250 iter，V=173003 每点 40 局逐局配对。
190 和 250 各自比 200 净多赢 ≥12 且各自双侧 exact p<0.05 才算低谷复现。
三档完整后 ≥2/3 为跨 seed 复现。另报 190 对 250 的残余差距。
v2 相对 v1 草稿的七处修正（裁决逐条要求）：
  1. 每次运行使用独立 attempt 目录，绝不覆盖既有产物（含 17:30 被终止那次的 70 iter 证据）；
  2. 训练与真刀两阶段**同时**显式 `SIM_OBS_CTX=1` 与 `SIM_INTEL=1`；
  3. 启动前端口被占则**拒绝启动**，不杀监听进程；收尾只清理「本次启动新增」的监听进程；
  4. 顺序闸：seed 3/4 必须在前一 seed 的 step_*.json 通过完整性校验后才允许启动；
  5. 结果完整性检查：曲线 26 点且末点 iter==250、快照 ≥25 份、三组各 40 个二值；
  6. 判据改整数净胜差 `n10-n01 >= 12`，避免浮点比较漏判恰好 30pp；
  7. 原子完成标记：先写 `.tmp` 再 `os.replace`，中途被杀不会留下半份结果被误判。

用法：
    python _q28_step.py --seed 2 --dry-run     # 只打印将要执行的命令/目录/端口
    python _q28_step.py --selftest             # 自测：边界 11/12、缺局、重复、顺序、历史保护
    python _q28_step.py --seed 2               # 正式执行（须满足 Q3 开训条件）

退出码：0 完成并判定；2 非法 seed；5 端口占用；6 顺序闸拒绝；7 目录/完整性拒绝；8 训练或真刀失败。
"""
import argparse
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

SIM = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable
PORT = 8893
PROBE_PORT = 8903
BASE = os.path.join(SIM, "runs", "_q28_multiseed")

# 沿用原参数，仅延长预算（源：codex 2026-12-14 17:35 裁决 / _trace_1700 启动参数）
TRAIN_ARGS = [
    "--decks", "runs/_iv_d7_lean.json", "--hp-ratio", "0.15", "--max-steps", "500",
    "--per-combo", "250", "--steps", "2048", "--eval-every", "10", "--games", "40",
    "--stage", "1", "--save-every", "10",
    "--kill-bonus-hp", "15", "--kill-escort-repeat",
    "--ckpt", "runs/_ckpt_w070c50/best_00_启示者.pt",
    "--loss-per-pct", "0.7", "--loss-cap-hp", "50", "--loss-cap-mult", "1",
    "--lr", "1e-4", "--ent", "0.03",
]
LEGAL_SEEDS = (2, 3, 4)
PROBE_POINTS = (190, 200, 250)
PROBE_SEED0 = 173003
GAMES = 40
NETWIN_MIN = 12          # 40 局下 30pp = 12 局净胜差（整数实现，替代浮点 drop>=30.0）
ALPHA = 0.05
CURVE_LEN = 26           # iter 0..250，步长 10
ENV = {"SIM_OBS_CTX": "1", "SIM_INTEL": "1"}


# ---------------------------------------------------------------- 统计（纯函数，可自测）
def mcnemar(a, b):
    """返回 (仅a胜, 仅b胜, 双侧 exact p)。"""
    n10 = sum(1 for x, y in zip(a, b) if x == 1 and y == 0)
    n01 = sum(1 for x, y in zip(a, b) if x == 0 and y == 1)
    n = n10 + n01
    if n == 0:
        return n10, n01, 1.0
    k = min(n10, n01)
    p = 2.0 * sum(math.comb(n, i) for i in range(k + 1)) / (2 ** n)
    return n10, n01, min(1.0, p)


def judge(f190, f200, games=GAMES, netwin_min=NETWIN_MIN, alpha=ALPHA):
    """预注册判据的精确实现。返回 dict，含 ok / reason；数据不合法时 ok=False。"""
    if len(f190) != games or len(f200) != games:
        return dict(ok=False, reason="局数不足：%d/%d（要求各 %d）" % (len(f190), len(f200), games),
                    n10=None, n01=None, p=None, netwin=None)
    if any(x not in (0, 1) for x in list(f190) + list(f200)):
        return dict(ok=False, reason="非二值结果", n10=None, n01=None, p=None, netwin=None)
    n10, n01, p = mcnemar(f190, f200)
    netwin = n10 - n01
    ok = (netwin >= netwin_min) and (p < alpha) and n10 > n01
    return dict(ok=bool(ok), reason="", n10=n10, n01=n01, p=p, netwin=netwin,
                wr190=sum(f190) / games, wr200=sum(f200) / games)


def classify(f190, f200, f250):
    drop = judge(f190, f200)
    rebound = judge(f250, f200)
    residual = judge(f190, f250)
    if any(x["reason"] for x in (drop, rebound, residual)):
        raise ValueError("invalid paired flags")

    def counts(pair):
        return {k: pair[k] for k in ("ok", "n10", "n01", "netwin", "p")}

    return dict(drop=counts(drop), rebound=counts(rebound), residual=counts(residual),
                reproduced=drop["ok"] and rebound["ok"])



# ---------------------------------------------------------------- 进程/端口（只碰自己的）
def listening_pids(port):
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True, text=True,
                             errors="ignore").stdout
    except OSError:
        return set()
    pat = re.compile(r":%d\s+0\.0\.0\.0:0\s+LISTENING\s+(\d+)" % port)
    return {int(m.group(1)) for line in out.splitlines() for m in [pat.search(line)] if m}


def kill_pids(pids):
    killed = []
    for pid in sorted(pids):
        try:
            subprocess.run(["taskkill", "/F", "/PID", str(pid)], capture_output=True)
            killed.append(pid)
        except OSError:
            pass
    return killed


def ports_free(pair):
    return [p for p in pair if not listening_pids(p)]


# ---------------------------------------------------------------- 目录 / 完整性
def _nonempty(path):
    return os.path.isdir(path) and any(os.scandir(path))


def next_attempt(seed, base=None):
    """返回下一个未被占用的 attempt 目录；既有目录一律不覆盖。"""
    base = base or BASE
    sdir = os.path.join(base, "s%d" % seed)
    n = 1
    while True:
        cand = os.path.join(sdir, "attempt_%02d" % n)
        if not _nonempty(cand):
            return cand
        n += 1
        if n > 99:
            raise RuntimeError("attempt 目录耗尽")


def check_train(train_dir, curve_path):
    """训练侧完整性：曲线 26 点且末点 iter==250、快照 >=25 份。"""
    probs = []
    if not os.path.isfile(curve_path):
        return ["缺 curve.json"]
    try:
        data = json.load(open(curve_path, encoding="utf-8"))
        curve = data["results"][0]["curve"]
    except Exception as ex:
        return ["curve.json 不可解析：%s" % ex]
    if len(curve) != CURVE_LEN:
        probs.append("曲线点数 %d != %d" % (len(curve), CURVE_LEN))
    if [row.get("iter") for row in curve] != list(range(0, 251, 10)):
        probs.append("曲线必须覆盖 0..250，步长 10")
    for pt in range(10, 251, 10):
        if not os.path.isfile(os.path.join(train_dir, f"snap_{pt:03d}_启示者.pt")):
            probs.append("缺 snap_%03d" % pt)
    return probs


def check_probe(flags_path):
    """真刀侧完整性：三组各 40 个二值。"""
    if not os.path.isfile(flags_path):
        return ["缺 flags.json"], None
    try:
        fl = json.load(open(flags_path, encoding="utf-8"))
    except Exception as ex:
        return ["flags.json 不可解析：%s" % ex], None
    probs = []
    for pt in PROBE_POINTS:
        key = f"snap{pt}"
        got = fl.get(key, {}).get("flags")
        if not got:
            probs.append("缺 %s.flags" % key)
        elif len(got) != GAMES:
            probs.append("%s 局数 %d != %d" % (key, len(got), GAMES))
        elif any(x not in (0, 1) for x in got):
            probs.append("%s 含非二值" % key)
    return probs, fl


def order_gate(seed, base=None):
    """seed 3/4 必须在前一 seed 有通过完整性的 step 结果后才放行。"""
    base = base or BASE
    if seed == LEGAL_SEEDS[0]:
        return True, "首档"
    prev = os.path.join(base, "step_%d.json" % (seed - 1))
    if not os.path.isfile(prev):
        return False, "缺 seed %d 的结果（%s），按顺序闸拒绝" % (seed - 1, os.path.basename(prev))
    try:
        d = json.load(open(prev, encoding="utf-8"))
    except Exception as ex:
        return False, "seed %d 结果不可解析：%s" % (seed - 1, ex)
    if not d.get("integrity_ok") or d.get("protocol") != 3 or d.get("seed") != seed - 1:
        return False, "seed %d 结果完整性未通过" % (seed - 1)
    return True, "seed %d 已验收" % (seed - 1)


def write_atomic(path, obj):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=1)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)


# ---------------------------------------------------------------- 主流程
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--base", default="", help="仅自测用：替换产物根目录")
    args = ap.parse_args()

    if args.selftest:
        return selftest()
    if not args.seed:
        print("!! 需要 --seed（或 --selftest）")
        return 2
    seed = args.seed
    if seed not in LEGAL_SEEDS:
        print("!! seed=%d 不在预注册集合 %s 内，拒绝执行（不扩样）" % (seed, LEGAL_SEEDS))
        return 2

    base = args.base or BASE
    train_dir = next_attempt(seed, base)
    curve = os.path.join(train_dir, "curve.json")
    flags = os.path.join(train_dir, "flags.json")

    train_cmd = [PY, "-u", "combo_train.py"] + TRAIN_ARGS + [
        "--seed", str(seed), "--port", str(PORT), "--save-ckpt", train_dir, "--out", curve]
    probe_cmd = [PY, "-u", "_probe_flags_1600.py", "--port", str(PROBE_PORT),
                 "--games", str(GAMES), "--hp-ratio", "0.15", "--seed0", str(PROBE_SEED0),
                 "--out", flags]
    for pt in PROBE_POINTS:
        probe_cmd += ["--ckpt", "snap%d=%s" % (pt, os.path.join(train_dir, "snap_%03d_启示者.pt" % pt))]

    ok_order, why = order_gate(seed, base)
    busy = [p for p in (PORT, PROBE_PORT) if listening_pids(p)]

    if args.dry_run:
        print("== DRY RUN（不启动任何进程）==")
        print("attempt :", train_dir)
        print("order   :", "PASS(%s)" % why if ok_order else "REFUSE(%s)" % why)
        print("ports   :", "FREE" if not busy else "BUSY %s" % busy)
        print("env     :", ENV)
        print("train   :", " ".join(train_cmd))
        print("probe   :", " ".join(probe_cmd))
        print("judge   : 净胜局差 n10-n01 >= %d 且 exact p<%.2f（%d 局/点，190 和 250 对 200 均须通过）"
              % (NETWIN_MIN, ALPHA, GAMES))
        return 0

    if not ok_order:
        print("!! 顺序闸拒绝：%s" % why)
        return 6
    if busy:
        print("!! 端口被占用 %s —— 拒绝启动（不杀监听进程，等 queue29/他方释放）" % busy)
        return 5

    os.makedirs(train_dir, exist_ok=True)
    logpath = os.path.join(train_dir, "step_%d.log" % seed)

    def log(msg):
        line = "[%s] %s" % (time.strftime("%m-%d %H:%M:%S"), msg)
        print(line, flush=True)
        with open(logpath, "a", encoding="utf-8") as f:
            f.write(line + "\n")

    log("单档启动 seed=%d pid=%d attempt=%s（训练 %d / 真刀 %d，env=%s）"
        % (seed, os.getpid(), os.path.basename(train_dir), PORT, PROBE_PORT, ENV))

    before_train = listening_pids(PORT)
    t0 = time.perf_counter()
    with open(os.path.join(train_dir, "train.log"), "w", encoding="utf-8") as lf:
        rc = subprocess.run(train_cmd, cwd=SIM, env={**os.environ, **ENV},
                            stdout=lf, stderr=subprocess.STDOUT).returncode
    secs = time.perf_counter() - t0
    mine = listening_pids(PORT) - before_train
    if mine:
        log("清理本次新增监听 pid=%s" % sorted(mine))
        kill_pids(mine)
    log("seed=%d 训练结束 rc=%d 用时 %.0fs" % (seed, rc, secs))
    if rc != 0:
        log("训练非零退出，不探针、不判定（按重试预算整段重跑）")
        return 8

    probs = check_train(train_dir, curve)
    if probs:
        log("训练完整性未过：%s" % "；".join(probs))
        return 7

    before_probe = listening_pids(PROBE_PORT)
    t1 = time.perf_counter()
    with open(os.path.join(train_dir, "probe.log"), "w", encoding="utf-8") as lf:
        prc = subprocess.run(probe_cmd, cwd=SIM, env={**os.environ, **ENV},
                             stdout=lf, stderr=subprocess.STDOUT).returncode
    mine = listening_pids(PROBE_PORT) - before_probe
    if mine:
        log("清理本次新增监听 pid=%s" % sorted(mine))
        kill_pids(mine)
    log("seed=%d 真刀 rc=%d 用时 %.0fs" % (seed, prc, time.perf_counter() - t1))
    if prc != 0:
        log("真刀失败（训练已验收，可按同哈希快照重跑整套配对）")
        return 8

    pprobs, fl = check_probe(flags)
    if pprobs:
        log("真刀完整性未过：%s" % "；".join(pprobs))
        return 7

    f190, f200 = fl["snap190"]["flags"], fl["snap200"]["flags"]
    f250 = fl["snap250"]["flags"]
    verdict = classify(f190, f200, f250)
    v = verdict["drop"]

    data = json.load(open(curve, encoding="utf-8"))["results"][0]
    res = dict(
        seed=seed, attempt=os.path.basename(train_dir), rc=rc, secs=round(secs, 1),
        integrity_ok=True, env=dict(ENV),
        games=GAMES, netwin=v["netwin"], netwin_min=NETWIN_MIN, alpha=ALPHA,
        n10=v["n10"], n01=v["n01"], p=v["p"],
        wr190=sum(f190) / GAMES, wr200=sum(f200) / GAMES,
        loss190=fl["snap190"]["loss_hp_mean"], loss200=fl["snap200"]["loss_hp_mean"],
        steps190=fl["snap190"]["steps_mean"], steps200=fl["snap200"]["steps_mean"],
        best_iter=data.get("best_iter"), best_loss=data.get("best_loss"),
        curve_tail=data.get("curve", [])[-4:],
        protocol=3, **verdict,
        wr250=sum(f250) / GAMES, loss250=fl["snap250"]["loss_hp_mean"],
        steps250=fl["snap250"]["steps_mean"],
        judge="n10-n01>=12 (=30pp/40) and exact p<0.05, both 190 and 250 vs 200",
        note="单个 seed 不构成 2/3 结论，禁止单独对外报 PASS",
    )
    write_atomic(os.path.join(base, "step_%d.json" % seed), res)
    log("seed=%d WR190=%.1f%% WR200=%.1f%% WR250=%.1f%% 下跌=%d p=%.3g 回升=%d p=%.3g → %s"
        % (seed, 100 * res["wr190"], 100 * res["wr200"], 100 * res["wr250"], v["netwin"], v["p"],
           res["rebound"]["netwin"], res["rebound"]["p"],
           "复现" if res["reproduced"] else "未复现"))
    log("本档结束；三档集齐前不得总裁决")
    return 0


# ---------------------------------------------------------------- 自测
def selftest():
    print("== selftest ==")
    fails = []

    def ck(name, cond, extra=""):
        print(("PASS " if cond else "FAIL ") + name + (("  " + str(extra)) if extra else ""))
        if not cond:
            fails.append(name)

    # 1) 判据边界：净胜 11 不复现 / 12 复现（且 p 均 <0.05，证明边界来自净胜而非 p）
    f190 = [1] * 40
    for k in (11, 12):
        f200 = [0] * k + [1] * (40 - k)
        v = judge(f190, f200)
        ck("净胜%d → %s" % (k, "复现" if k >= 12 else "不复现"),
           v["ok"] is (k >= 12), dict(netwin=v["netwin"], p=round(v["p"], 6)))

    # 2) 缺局 / 非二值 → 不合法
    ck("39 局被拒", judge(f190[:39], f190[:39])["ok"] is False)
    ck("非二值被拒", judge([2] * 40, [0] * 40)["ok"] is False)
    ck("方向反了不复现(200 更好)", judge([0] * 40, [1] * 40)["ok"] is False)

    tmp = tempfile.mkdtemp(prefix="q28st_")
    try:
        base = os.path.join(tmp, "base")

        # 3) attempt 目录：不覆盖既有、递增
        s2 = os.path.join(base, "s2", "attempt_01")
        os.makedirs(s2)
        open(os.path.join(s2, "snap_010_x.pt"), "w").close()
        nxt = next_attempt(2, base)
        ck("attempt 不覆盖既有", os.path.basename(nxt) == "attempt_02", nxt)
        ck("历史 attempt 内容未变", os.path.isfile(os.path.join(s2, "snap_010_x.pt")))

        # 4) 训练完整性：逐一检查快照和曲线
        d = os.path.join(base, "s2", "attempt_02")
        os.makedirs(d)
        curve = os.path.join(d, "curve.json")
        for i in range(1, 19):          # 010..180，故意缺 190/200
            open(os.path.join(d, "snap_%03d_启示者.pt" % (i * 10)), "w").close()
        json.dump({"results": [{"curve": [{"iter": i * 10} for i in range(CURVE_LEN)]}]},
                  open(curve, "w"), ensure_ascii=False)
        p1 = check_train(d, curve)
        ck("缺 snap_190/200 被拒", any("snap_190" in x for x in p1) and any("snap_200" in x for x in p1), p1)
        open(os.path.join(d, "snap_200_启示者.pt"), "w").close()
        open(os.path.join(d, "snap_190_启示者.pt"), "w").close()
        for pt in range(210, 250, 10):
            open(os.path.join(d, f"snap_{pt}_启示者.pt"), "w").close()
        ck("缺快照 250", "缺 snap_250" in check_train(d, curve))
        open(os.path.join(d, "snap_250_启示者.pt"), "w").close()
        ck("25 份 + 26 点曲线全部通过", check_train(d, curve) == [], check_train(d, curve))

        # 5) 真刀完整性：39 局 → 拒
        fl = os.path.join(d, "flags.json")
        json.dump({"snap190": {"flags": [1] * 39}, "snap200": {"flags": [0] * 40}},
                  open(fl, "w"))
        pp, _ = check_probe(fl)
        ck("缺真刀 250", "缺 snap250.flags" in pp)
        low = [0] * 40
        high = [1] * 12 + [0] * 28
        ck("仅下降", not classify(high, low, low)["reproduced"])
        ck("仅上升", not classify(low, low, high)["reproduced"])
        ck("双侧各净胜12", classify(high, low, high)["reproduced"])
        ck("真刀 39 局被拒", any("39" in x for x in pp), pp)
        os.remove(fl)
        ck("缺 flags.json 被拒", check_probe(fl)[0] != [])

        # 6) 顺序闸：无 step_2 → 拒 seed 3；写入合规 step_2 → 放行
        ck("seed3 无前档被拒", order_gate(3, base)[0] is False, order_gate(3, base)[1])
        write_atomic(os.path.join(base, "step_2.json"), dict(integrity_ok=True, seed=2, protocol=3))
        ck("seed3 前档验收后放行", order_gate(3, base)[0] is True, order_gate(3, base)[1])
        write_atomic(os.path.join(base, "step_4.json"), dict(integrity_ok=False, seed=4))
        ck("seed4 前进但前档完整性未过 → 拒", order_gate(4, base)[0] is False)

        # 7) 原子写：不留 .tmp
        ck("无残留 .tmp", not any(f.endswith(".tmp") for f in os.listdir(base) if os.path.isfile(os.path.join(base, f))))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print("== %d 项失败 ==" % len(fails))
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main())
