# -*- coding: utf-8 -*-
"""HP 迁移筛查执行器（严格按 `_hp_transfer_2355_prereg.md`，codex 2026-12-14 23:55 Q2 授权）。

阶段（各自可单独跑，便于跨轮拆分）：
  --hash              只核输入哈希
  --arm C|T           跑一臂训练 60 iter（C=0.08/8893，T=0.10/8894），核 7 点曲线 + 6 快照 + 末点有限值
  --eval              一次同题三键 200 局（C/T/I，hp-ratio 0.08，seed0 191003）
  --report            只读配对核验 + 写 `_hp_transfer_2355_result.md`

判据（预注册，不得事后改）：
  主比较 T−C 净胜 >= 16/200 且双侧 exact McNemar p<0.05；护栏 T−I 净胜 >= 10/200。
  任一门槛失败 => 关闭这条迁移假设，禁止加局/换血量/换评估点。

退出码：0 完成；2 参数/哈希；3 目录已占用；5 端口占用；7 完整性；8 训练/评估失败。
"""
import argparse
import hashlib
import json
import math
import os
import re
import subprocess
import sys

SIM = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable
ENV = {"SIM_OBS_CTX": "1", "SIM_INTEL": "1"}

ROOT = os.path.join(SIM, "runs", "_hp_transfer_2355_s5")
ARM_PORT = {"C": 8893, "T": 8894}
ARM_HP = {"C": "0.08", "T": "0.10"}
EVAL_PORT = 8903
EVAL_SEED0 = 191003
EVAL_GAMES = 200
EVAL_HP = "0.08"
INIT = "runs/_ckpt_w070c50/best_00_启示者.pt"
DECK = "runs/_iv_d7_lean.json"
HASHES = {
    DECK: "CD6F2FBFE070F7EA8FC230C6A9EAC9BDE9BF5B702879FE748276A66C4E113159",
    INIT: "FE589AC7ED2FD0F3CA0CA83864E4BFD2F4727B40BBD1B1F19CE7187CB9A50C19",
}

COMMON = ["--max-steps", "500", "--per-combo", "60", "--steps", "2048",
          "--eval-every", "10", "--games", "40", "--stage", "1", "--save-every", "10",
          "--kill-bonus-hp", "15", "--kill-escort-repeat",
          "--ckpt", INIT,
          "--loss-per-pct", "0.7", "--loss-cap-hp", "50", "--loss-cap-mult", "1",
          "--lr", "1e-4", "--ent", "0.03", "--seed", "5"]

CURVE_ITERS = list(range(0, 61, 10))
SNAPS = list(range(10, 61, 10))

NETWIN_MAIN = 16      # 8pp/200
NETWIN_GUARD = 10     # 5pp/200
ALPHA = 0.05


def sha256(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""):
            h.update(c)
    return h.hexdigest().upper()


def listening_pids(port):
    try:
        out = subprocess.run(["netstat", "-ano"], capture_output=True, text=True,
                             errors="ignore").stdout
    except OSError:
        return set()
    pat = re.compile(r":%d\s+0\.0\.0\.0:0\s+LISTENING\s+(\d+)" % port)
    return {int(m.group(1)) for line in out.splitlines() for m in [pat.search(line)] if m}


def ports_free(ports):
    return [p for p in ports if not listening_pids(p)]


def kill_pids(pids):
    for pid in sorted(pids):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)], capture_output=True)


def check_hash():
    bad = []
    for p, want in HASHES.items():
        got = sha256(os.path.join(SIM, p))
        ok = got == want
        print("%-40s %s %s" % (p, "OK " if ok else "BAD", got[:16]))
        if not ok:
            bad.append(p)
    return bad


def mcnemar(a, b):
    n10 = sum(1 for x, y in zip(a, b) if x == 1 and y == 0)
    n01 = sum(1 for x, y in zip(a, b) if x == 0 and y == 1)
    n = n10 + n01
    if n == 0:
        return n10, n01, 1.0
    k = min(n10, n01)
    p = 2.0 * sum(math.comb(n, i) for i in range(k + 1)) / (2 ** n)
    return n10, n01, min(1.0, p)


def check_arm(d):
    """曲线 7 点 0..60、6 份快照、末点权重无 nan/inf。"""
    probs = []
    curve = os.path.join(d, "curve.json")
    if not os.path.isfile(curve):
        return ["缺 curve.json"], None
    try:
        data = json.load(open(curve, encoding="utf-8"))["results"][0]
    except Exception as ex:
        return ["curve.json 不可解析：%s" % ex], None
    pts = [row.get("iter") for row in data.get("curve", [])]
    if pts != CURVE_ITERS:
        probs.append("曲线点 %s != %s" % (pts, CURVE_ITERS))
    for it in SNAPS:
        if not os.path.isfile(os.path.join(d, "snap_%03d_启示者.pt" % it)):
            probs.append("缺 snap_%03d" % it)
    last = os.path.join(d, "snap_060_启示者.pt")
    if os.path.isfile(last):
        try:
            import torch
            sd = torch.load(last, map_location="cpu")
            bad = [k for k, v in sd.items() if hasattr(v, "isfinite") and not bool(v.isfinite().all())]
            if bad:
                probs.append("末点含非有限值 %d 个张量" % len(bad))
        except Exception as ex:
            probs.append("末点权重不可读：%s" % ex)
    return probs, data


def arm(name):
    if name not in ARM_PORT:
        print("!! 非法臂 %s" % name)
        return 2
    bad = check_hash()
    if bad:
        print("!! 输入哈希漂移，拒绝开训：%s" % bad)
        return 2
    d = os.path.join(ROOT, name)
    if os.path.isdir(d) and any(os.scandir(d)):
        print("!! 目录已有产物，拒绝覆盖：%s" % d)
        return 3
    port = ARM_PORT[name]
    busy = ports_free([port])
    if not busy:
        print("!! 端口 %d 被占用，拒绝启动（不杀监听进程）" % port)
        return 5
    os.makedirs(d, exist_ok=True)

    cmd = ([PY, "-u", "combo_train.py", "--decks", DECK, "--hp-ratio", ARM_HP[name]]
           + COMMON + ["--port", str(port), "--save-ckpt", d,
                       "--out", os.path.join(d, "curve.json")])
    logp = os.path.join(d, "train.log")
    print("[%s] 开训 hp-ratio=%s port=%d -> %s" % (name, ARM_HP[name], port, d), flush=True)
    before = listening_pids(port)
    with open(logp, "w", encoding="utf-8") as lf:
        rc = subprocess.run(cmd, cwd=SIM, env={**os.environ, **ENV},
                            stdout=lf, stderr=subprocess.STDOUT).returncode
    mine = listening_pids(port) - before
    if mine:
        print("[%s] 清理本次新增监听 %s" % (name, sorted(mine)), flush=True)
        kill_pids(mine)
    print("[%s] 训练 rc=%d" % (name, rc), flush=True)
    if rc != 0:
        return 8
    probs, data = check_arm(d)
    print("[%s] 完整性：%s" % (name, "PASS" if not probs else "；".join(probs)), flush=True)
    if data:
        print("[%s] best_iter=%s best_loss=%s curve=%s"
              % (name, data.get("best_iter"), data.get("best_loss"),
                 [(r["iter"], round(r.get("eval", 0), 3)) for r in data.get("curve", [])]), flush=True)
    return 0 if not probs else 7


def evalrun():
    outs = [os.path.join(SIM, "runs", "_hp_transfer_2355_eval_flags.json"),
            os.path.join(SIM, "runs", "_hp_transfer_2355_eval_side.jsonl")]
    for p in outs:
        if os.path.exists(p):
            print("!! 评估产物已存在，拒绝覆盖：%s" % p)
            return 3
    for name in ("C", "T"):
        ck = os.path.join(ROOT, name, "snap_060_启示者.pt")
        if not os.path.isfile(ck):
            print("!! 缺 %s 末点权重" % name)
            return 7
    if ports_free([EVAL_PORT]) != [EVAL_PORT]:
        print("!! 端口 %d 被占用" % EVAL_PORT)
        return 5
    cmd = [PY, "-u", "_probe_flags_side.py", "--port", str(EVAL_PORT),
           "--games", str(EVAL_GAMES), "--hp-ratio", EVAL_HP,
           "--seed0", str(EVAL_SEED0), "--max-steps", "500",
           "--out", "runs/_hp_transfer_2355_eval_flags.json",
           "--side", "runs/_hp_transfer_2355_eval_side.jsonl",
           "--ckpt", "C=%s" % os.path.join(ROOT, "C", "snap_060_启示者.pt"),
           "--ckpt", "T=%s" % os.path.join(ROOT, "T", "snap_060_启示者.pt"),
           "--ckpt", "I=%s" % INIT]
    logp = os.path.join(SIM, "runs", "_hp_transfer_2355_eval.log")
    print("评估开跑：", " ".join(cmd[3:]), flush=True)
    before = listening_pids(EVAL_PORT)
    with open(logp, "w", encoding="utf-8") as lf:
        rc = subprocess.run(cmd, cwd=SIM, env={**os.environ, **ENV},
                            stdout=lf, stderr=subprocess.STDOUT).returncode
    mine = listening_pids(EVAL_PORT) - before
    if mine:
        print("清理本次新增监听 %s" % sorted(mine), flush=True)
        kill_pids(mine)
    print("评估 rc=%d" % rc, flush=True)
    return 0 if rc == 0 else 8


def check_eval():
    fp = os.path.join(SIM, "runs", "_hp_transfer_2355_eval_flags.json")
    sp = os.path.join(SIM, "runs", "_hp_transfer_2355_eval_side.jsonl")
    probs = []
    if not os.path.isfile(fp):
        return ["缺 flags.json"], None, None
    fl = json.load(open(fp, encoding="utf-8"))
    for k in ("C", "T", "I"):
        got = fl.get(k, {}).get("flags")
        if not got:
            probs.append("缺 %s.flags" % k)
        elif len(got) != EVAL_GAMES:
            probs.append("%s 局数 %d != %d" % (k, len(got), EVAL_GAMES))
        elif any(x not in (0, 1) for x in got):
            probs.append("%s 含非二值" % k)
        elif sum(got) != fl[k].get("wins"):
            probs.append("%s wins != sum(flags)" % k)
    side = []
    if not os.path.isfile(sp):
        probs.append("缺旁档")
    else:
        side = [json.loads(x) for x in open(sp, encoding="utf-8") if x.strip()]
        idx = {}
        for r in side:
            idx.setdefault(r["ckpt"], {})[r["k"]] = r
        for k in ("C", "T", "I"):
            got = idx.get(k, {})
            if sorted(got) != list(range(EVAL_GAMES)):
                probs.append("%s 旁档 k 有缺/重（%d 条）" % (k, len(got)))
                continue
            for i in range(EVAL_GAMES):
                want = EVAL_SEED0 + i * 104729
                if got[i]["seed"] != want or got[i]["kwargs"].get("seed") != want:
                    probs.append("%s k=%d seed 不符" % (k, i))
                    break
                if bool(got[i]["win"]) != bool(fl[k]["flags"][i]):
                    probs.append("%s k=%d 终局与 flags 不一致" % (k, i))
                    break
        for i in range(EVAL_GAMES):
            ks = {json.dumps(idx[k][i]["kwargs"], sort_keys=True, ensure_ascii=False)
                  for k in ("C", "T", "I") if i in idx.get(k, {})}
            if len(ks) > 1:
                probs.append("k=%d 三键 reset 参数不一致" % i)
                break
    return probs, fl, side


def report():
    probs, fl, side = check_eval()
    if probs:
        print("!! 评估数据不合法：" + "；".join(probs))
        return 7
    fc, ft, fi = fl["C"]["flags"], fl["T"]["flags"], fl["I"]["flags"]
    n10_tc, n01_tc, p_tc = mcnemar(ft, fc)          # 方向固定：T 胜 C
    n10_ti, n01_ti, p_ti = mcnemar(ft, fi)          # 方向固定：T 胜 I
    net_tc, net_ti = n10_tc - n01_tc, n10_ti - n01_ti
    main_ok = net_tc >= NETWIN_MAIN and p_tc < ALPHA and n10_tc > n01_tc
    guard_ok = net_ti >= NETWIN_GUARD
    passed = main_ok and guard_ok

    def wr(k):
        return 100.0 * fl[k]["wins"] / fl[k]["games"]

    L = []
    L.append("# HP 迁移筛查结果（训练 0.10 → 验收 0.08；预注册冻结于 2026-12-14 23:59）")
    L.append("")
    L.append("题面 `runs/_iv_d7_lean.json` 首条；验收 hp-ratio **0.08**、`--seed0 191003`、%d 局/键、max-steps 500。" % EVAL_GAMES)
    L.append("")
    L.append("| 键 | 含义 | 胜 | 局 | 胜率 | 掉血 | 步数 |")
    L.append("|---|---|---|---|---|---|---|")
    names = {"C": "对照（0.08 训练）", "T": "处理（0.10 训练）", "I": "未训练起权"}
    for k in ("C", "T", "I"):
        L.append("| %s | %s | %d | %d | %.1f%% | %.1f | %.0f |"
                 % (k, names[k], fl[k]["wins"], fl[k]["games"], wr(k),
                    fl[k]["loss_hp_mean"], fl[k]["steps_mean"]))
    L.append("")
    L.append("| 比较 | 净胜 | 独胜:独负 | 双侧 exact p | 门槛 | 达标 |")
    L.append("|---|---|---|---|---|---|")
    L.append("| T−C（主） | %+d/200 | %d:%d | %.4g | ≥%d 且 p<%.2f | %s |"
             % (net_tc, n10_tc, n01_tc, p_tc, NETWIN_MAIN, ALPHA, "✓" if main_ok else "✗"))
    L.append("| T−I（护栏） | %+d/200 | %d:%d | %.4g | ≥%d | %s |"
             % (net_ti, n10_ti, n01_ti, p_ti, NETWIN_GUARD, "✓" if guard_ok else "✗"))
    L.append("")
    L.append("**判定：%s**" % ("通过 → 唤醒另行预注册的独立面板（271003）+ 多训练 seed 复核；本轮不得换权重"
                              if passed else
                              "不通过 → 关闭这条迁移假设（禁止加局、换血量、换评估点）"))
    L.append("")
    L.append("附：C−I 仅作描述（`%+d`，%d:%d，p=%.4g），不参与判据。"
             % (lambda a, b, p: (a - b, a, b, p))(*mcnemar(fc, fi)))
    L.append("方向约定：净胜 = 前者独胜 − 后者独胜；面板 191003 属「已接触」，p 只作筛查。")
    txt = "\n".join(L) + "\n"
    open(os.path.join(SIM, "_hp_transfer_2355_result.md"), "w", encoding="utf-8", newline="\n").write(txt)
    json.dump(dict(main=dict(net=net_tc, n10=n10_tc, n01=n01_tc, p=p_tc, ok=main_ok),
                   guard=dict(net=net_ti, n10=n10_ti, n01=n01_ti, p=p_ti, ok=guard_ok),
                   passed=bool(passed), wr={k: fl[k]["wins"] for k in ("C", "T", "I")}),
              open(os.path.join(SIM, "runs", "_hp_transfer_2355_report.json"), "w",
                   encoding="utf-8"), ensure_ascii=False, indent=1)
    print(txt)
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hash", action="store_true")
    ap.add_argument("--arm", default="")
    ap.add_argument("--eval", action="store_true")
    ap.add_argument("--report", action="store_true")
    a = ap.parse_args()
    if a.hash:
        return 0 if not check_hash() else 2
    if a.arm:
        return arm(a.arm.upper())
    if a.eval:
        return evalrun()
    if a.report:
        return report()
    print("需要 --hash / --arm C|T / --eval / --report")
    return 2


if __name__ == "__main__":
    sys.exit(main())
