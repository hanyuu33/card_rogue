# -*- coding: utf-8 -*-
"""队列28 末段断崖 · 多 seed 复现（codex 17:35 预注册）。

裁决原文要点（写死在这里，避免口径漂移）：
  · 新训练 seed = 2 / 3 / 4，各 200 iter，严格串行；
  · 完整复用 `_trace_1700` 启动参数，只换 --seed 与输出路径；
  · --save-every 10；真刀只测 iter 190 与 200 两点；
  · 真刀 --seed0 173003（步长 104729），每点 40 局，逐局配对；
  · 单 seed 判据：WR190 − WR200 ≥ 30pp 且双侧 exact McNemar p<0.05（方向为 200 更差）= 一次复现；
    实现为整数净胜差 `n10-n01 >= 12`（40 局下即 30pp），避免浮点比较漏判恰好 30pp（codex 2026-12-14 18:05）；
  · 2/3 复现 = PASS；1/3、0/3 = 未通过。三个 seed 跑完再裁决，不提前停、不加 seed、不合并总体 p。
  · 缺任一有效 seed（训练/真刀失败）时 **禁止总裁决**，只登记 INCOMPLETE（同上裁决）。

用法：python _q28_multiseed.py
产物：runs/_q28_multiseed/s2|s3|s4/{curve.json,snap_*.pt,flags.json}、runs/_q28_multiseed_result.json
"""
import json
import math
import os
import re
import subprocess
import sys
import time

SIM = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable
PORT = 8893
PROBE_PORT = 8903
BASE = os.path.join(SIM, "runs", "_q28_multiseed")
STATE = os.path.join(SIM, "runs", "_q28_multiseed_state.json")
QLOG = os.path.join(SIM, "runs", "_q28_multiseed.log")

# _trace_1700 的原始启动参数（逐项照抄，仅 seed / 路径可换）
TRAIN_ARGS = [
    "--decks", "runs/_iv_d7_lean.json", "--hp-ratio", "0.15", "--max-steps", "500",
    "--per-combo", "200", "--steps", "2048", "--eval-every", "10", "--games", "40",
    "--stage", "1", "--save-every", "10",
    "--kill-bonus-hp", "15", "--kill-escort-repeat",
    "--ckpt", "runs/_ckpt_w070c50/best_00_启示者.pt",
    "--loss-per-pct", "0.7", "--loss-cap-hp", "50", "--loss-cap-mult", "1",
    "--lr", "1e-4", "--ent", "0.03",
]
SEEDS = [2, 3, 4]
PROBE_POINTS = [190, 200]
PROBE_SEED0 = 173003


def log(msg):
    line = "[%s] %s" % (time.strftime("%m-%d %H:%M:%S"), msg)
    print(line, flush=True)
    with open(QLOG, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def write_state(**kw):
    d = dict(updated_at=time.strftime("%Y-%m-%d %H:%M:%S"), pid=os.getpid())
    d.update(kw)
    with open(STATE, "w", encoding="utf-8") as f:
        json.dump(d, f, ensure_ascii=False, indent=1)


def mcnemar(a, b):
    """a,b: 同为 0/1 列表。返回 (仅a胜, 仅b胜, 双侧 exact p)。"""
    n10 = sum(1 for x, y in zip(a, b) if x == 1 and y == 0)
    n01 = sum(1 for x, y in zip(a, b) if x == 0 and y == 1)
    n = n10 + n01
    if n == 0:
        return n10, n01, 1.0
    k = min(n10, n01)
    p = 2.0 * sum(math.comb(n, i) for i in range(k + 1)) / (2 ** n)
    return n10, n01, min(1.0, p)


def reap(port):
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True, text=True,
                             errors="ignore").stdout
    except OSError:
        return
    pat = re.compile(r":%d\s+0\.0\.0\.0:0\s+LISTENING\s+(\d+)" % port)
    for line in out.splitlines():
        m = pat.search(line)
        if m:
            subprocess.run(["taskkill", "/F", "/PID", m.group(1)], capture_output=True)


def train(seed, outdir):
    os.makedirs(outdir, exist_ok=True)
    curve = os.path.join(outdir, "curve.json")
    cmd = [PY, "-u", "combo_train.py"] + TRAIN_ARGS + [
        "--seed", str(seed), "--port", str(PORT),
        "--save-ckpt", outdir, "--out", curve,
    ]
    logf = os.path.join(outdir, "train.log")
    t0 = time.perf_counter()
    with open(logf, "w", encoding="utf-8") as lf:
        rc = subprocess.run(cmd, cwd=SIM, env={**os.environ, "SIM_OBS_CTX": "1"},
                            stdout=lf, stderr=subprocess.STDOUT).returncode
    secs = time.perf_counter() - t0
    reap(PORT)
    log("seed=%d 训练结束 rc=%d 用时 %.0fs" % (seed, rc, secs))
    return rc, secs, curve


def probe(seed, outdir):
    flags = os.path.join(outdir, "flags.json")
    cmd = [PY, "-u", "_probe_flags_1600.py", "--port", str(PROBE_PORT),
           "--games", "40", "--hp-ratio", "0.15", "--seed0", str(PROBE_SEED0),
           "--out", flags]
    for pt in PROBE_POINTS:
        cmd += ["--ckpt", "snap%d=%s" % (pt, os.path.join(outdir, "snap_%03d_启示者.pt" % pt))]
    logf = os.path.join(outdir, "probe.log")
    with open(logf, "w", encoding="utf-8") as lf:
        rc = subprocess.run(cmd, cwd=SIM, env={**os.environ, "SIM_OBS_CTX": "1"},
                            stdout=lf, stderr=subprocess.STDOUT).returncode
    reap(PROBE_PORT)
    log("seed=%d 真刀 rc=%d" % (seed, rc))
    if rc != 0:
        return None
    return json.load(open(flags, encoding="utf-8"))


def main():
    os.makedirs(BASE, exist_ok=True)
    log("多 seed 复现启动 pid=%d：seed=%s，训练 %d / 真刀 %d" % (os.getpid(), SEEDS, PORT, PROBE_PORT))
    summary = {"judged_by": "WR190-WR200>=30pp and exact p<0.05 (200 worse)", "seeds": {}}
    reproduced = 0
    for i, seed in enumerate(SEEDS, 1):
        outdir = os.path.join(BASE, "s%d" % seed)
        write_state(seed=seed, idx=i, total=len(SEEDS), status="training")
        rc, secs, curve = train(seed, outdir)
        if rc != 0:
            summary["seeds"][str(seed)] = dict(rc=rc, error="train_failed")
            json.dump(summary, open(os.path.join(BASE, "result.json"), "w", encoding="utf-8"),
                      ensure_ascii=False, indent=1)
            continue
        data = json.load(open(curve, encoding="utf-8"))["results"][0]
        write_state(seed=seed, idx=i, total=len(SEEDS), status="probing")
        fl = probe(seed, outdir)
        if not fl:
            summary["seeds"][str(seed)] = dict(rc=rc, secs=secs, error="probe_failed",
                                               best_iter=data.get("best_iter"),
                                               best_loss=data.get("best_loss"))
            continue
        f190, f200 = fl["snap190"]["flags"], fl["snap200"]["flags"]
        wr190 = sum(f190) / len(f190)
        wr200 = sum(f200) / len(f200)
        n10, n01, p = mcnemar(f190, f200)
        drop_pp = 100.0 * (wr190 - wr200)
        # codex 2026-12-14 18:05：判据改整数净胜差（40 局下 30pp = 12 局），避免浮点比较漏判恰好 30pp
        netwin = n10 - n01
        ok = (netwin >= 12) and (p < 0.05) and (n10 > n01)
        reproduced += 1 if ok else 0
        summary["seeds"][str(seed)] = dict(
            rc=rc, secs=round(secs, 1),
            wr190=round(wr190, 4), wr200=round(wr200, 4), drop_pp=round(drop_pp, 1),
            netwin=netwin, netwin_min=12,
            mcnemar_190_only=n10, mcnemar_200_only=n01, p=p,
            loss190=fl["snap190"]["loss_hp_mean"], loss200=fl["snap200"]["loss_hp_mean"],
            steps190=fl["snap190"]["steps_mean"], steps200=fl["snap200"]["steps_mean"],
            best_iter=data.get("best_iter"), best_loss=data.get("best_loss"),
            curve_tail=data.get("curve", [])[-4:],
            reproduced=bool(ok),
        )
        log("seed=%d  WR190=%.1f%% WR200=%.1f%% 净胜=%d p=%.3g → %s"
            % (seed, 100 * wr190, 100 * wr200, netwin, p, "复现" if ok else "未复现"))
        json.dump(summary, open(os.path.join(BASE, "result.json"), "w", encoding="utf-8"),
                  ensure_ascii=False, indent=1)
        time.sleep(3)
    # codex 2026-12-14 18:05：缺任一有效 seed 时禁止总裁决（不得用 2/3 口径掩盖缺档）
    valid = [s for s in SEEDS if "reproduced" in summary["seeds"].get(str(s), {})]
    invalid = [s for s in SEEDS if s not in valid]
    if invalid:
        verdict = ("INCOMPLETE：缺有效 seed %s，禁止总裁决（已复现 %d/%d 仅登记，不作结论）"
                   % (invalid, reproduced, len(valid)))
    elif reproduced >= 2:
        verdict = "PASS：>=2/3 复现，进入末段更新机制排查"
    else:
        verdict = "未通过：复现不足 2/3，末段固定机制假说按预注册处理"
    summary["reproduced"] = reproduced
    summary["valid_seeds"] = valid
    summary["invalid_seeds"] = invalid
    summary["verdict"] = verdict
    json.dump(summary, open(os.path.join(BASE, "result.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    log("全部结束：%d/3 复现 → %s" % (reproduced, verdict))
    write_state(seed="-", status="finished", reproduced=reproduced)


if __name__ == "__main__":
    main()
