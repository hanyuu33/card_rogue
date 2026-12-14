# -*- coding: utf-8 -*-
"""P1「选点离线验证」运行器（零训练）。

三个模式：
  --freeze            生成/复核 `_p1_freeze_2300.json`（6 个快照 + sha256）
  --panel V|F         跑一个面板（每快照 40 局，旁档落盘），逐件复核冻结哈希
  --report            合并 V+F 做 80 对配对、双侧精确 McNemar、Holm(k=3)，写结果 md

严格按 `_p1_bestsel_prereg.md`：固定 6 点、不扫 25 点、不改阈值、不追加局数。
"""
import argparse
import hashlib
import json
import math
import os
import subprocess
import sys

SIM = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable
FREEZE = os.path.join(SIM, "_p1_freeze_2300.json")
PANELS = {"V": (173003, 40), "F": (191003, 40)}   # 描述阶段
SEEDS = {2: "runs/_q28_multiseed/s2/attempt_01",
         3: "runs/_q28_multiseed/s3/attempt_02",
         4: "runs/_q28_multiseed/s4/attempt_01"}


def sha256(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""):
            h.update(c)
    return h.hexdigest()


def freeze():
    out = {}
    for s, d in SEEDS.items():
        cv = json.load(open(os.path.join(SIM, d, "curve.json"), encoding="utf-8"))["results"][0]
        bi = cv["best_iter"]
        for tag, it in (("best", bi), ("last", 250)):
            rel = "%s/snap_%03d_启示者.pt" % (d, it)
            out["s%d_%s" % (s, tag)] = dict(seed=s, tag=tag, iter=it, path=rel,
                                            sha256=sha256(os.path.join(SIM, rel)),
                                            best_iter=bi, best_loss=cv.get("best_loss"))
    json.dump(out, open(FREEZE, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    for k, v in out.items():
        print("%-8s iter=%-3d sha=%s" % (k, v["iter"], v["sha256"][:16]))
    print("freeze →", FREEZE)
    return 0


def load_freeze():
    fz = json.load(open(FREEZE, encoding="utf-8"))
    bad = []
    for k, v in fz.items():
        p = os.path.join(SIM, v["path"])
        if not os.path.isfile(p):
            bad.append("%s 缺文件" % k)
        elif sha256(p) != v["sha256"]:
            bad.append("%s 哈希漂移" % k)
    if bad:
        print("!! 冻结清单校验失败：%s" % "；".join(bad))
        return None
    return fz


def panel(name):
    fz = load_freeze()
    if fz is None:
        return 7
    seed0, games = PANELS[name]
    out = os.path.join(SIM, "runs", "_p1_%s_flags.json" % name)
    side = os.path.join(SIM, "runs", "_p1_%s_side.jsonl" % name)
    if os.path.exists(out) or os.path.exists(side):
        print("!! 面板 %s 已有产物，拒绝覆盖（%s / %s）" % (name, out, side))
        return 7
    cmd = [PY, "-u", "_probe_flags_side.py", "--port", "8903",
           "--games", str(games), "--hp-ratio", "0.15", "--seed0", str(seed0),
           "--out", out, "--side", side]
    for k in sorted(fz, key=lambda x: (fz[x]["seed"], fz[x]["tag"])):
        cmd += ["--ckpt", "%s=%s" % (k, fz[k]["path"])]
    print("run:", " ".join(cmd))
    rc = subprocess.run(cmd, cwd=SIM, env={**os.environ, "SIM_OBS_CTX": "1", "SIM_INTEL": "1"}).returncode
    print("panel %s rc=%d" % (name, rc))
    return 0 if rc == 0 else 8


def mcnemar(a, b):
    n10 = sum(1 for x, y in zip(a, b) if x == 1 and y == 0)
    n01 = sum(1 for x, y in zip(a, b) if x == 0 and y == 1)
    n = n10 + n01
    if n == 0:
        return n10, n01, 1.0
    k = min(n10, n01)
    p = 2.0 * sum(math.comb(n, i) for i in range(k + 1)) / (2 ** n)
    return n10, n01, min(1.0, p)


def holm(ps):
    order = sorted(range(len(ps)), key=lambda i: ps[i])
    m = len(ps)
    adj = [1.0] * m
    running = 0.0
    for rank, i in enumerate(order):
        val = min(1.0, (m - rank) * ps[i])
        running = max(running, val)
        adj[i] = running
    return adj


def report():
    fz = load_freeze()
    if fz is None:
        return 7
    flags = {}
    for name in PANELS:
        flags[name] = json.load(open(os.path.join(SIM, "runs", "_p1_%s_flags.json" % name),
                                     encoding="utf-8"))
    rows = []
    for s in sorted(SEEDS):
        per_panel = {}
        tot10 = tot01 = 0
        for name in PANELS:
            f = flags[name]
            fb, fl = f["s%d_best" % s]["flags"], f["s%d_last" % s]["flags"]
            n10, n01, p = mcnemar(fl, fb)   # 方向固定：last(250) 胜 best
            per_panel[name] = dict(n10=n10, n01=n01, p=p,
                                   wr_best=sum(fb) / len(fb), wr_last=sum(fl) / len(fl),
                                   games=len(fb))
            tot10 += n10
            tot01 += n01
        _, _, p_all = mcnemar(
            [x for name in PANELS for x in flags[name]["s%d_last" % s]["flags"]],
            [x for name in PANELS for x in flags[name]["s%d_best" % s]["flags"]])
        rows.append(dict(seed=s, n10=tot10, n01=tot01, netwin=tot10 - tot01, p=p_all,
                         per_panel=per_panel))
    adj = holm([r["p"] for r in rows])
    passed = 0
    for r, a in zip(rows, adj):
        r["p_holm"] = a
        r["ok"] = (r["netwin"] >= 8) and (a < 0.05) and (r["n10"] > r["n01"])
        passed += 1 if r["ok"] else 0
    third_ok = all(r["netwin"] >= 0 for r in rows)

    lines = ["# P1 选点离线验证结果（描述阶段 V+F，80 对/档）", ""]
    lines.append("口径：`250` vs 各自 `best`，方向固定 250 更好；净胜 ≥8/80 且 Holm 校正 p<0.05。")
    lines.append("")
    lines.append("| seed | best_iter | n10(250胜) | n01(best胜) | 净胜 | 原始 p | Holm p | 达标 |")
    lines.append("|---|---|---|---|---|---|---|---|")
    for r in rows:
        lines.append("| %d | %d | %d | %d | %+d | %.4g | %.4g | %s |"
                     % (r["seed"], fz["s%d_best" % r["seed"]]["iter"], r["n10"], r["n01"],
                        r["netwin"], r["p"], r["p_holm"], "✓" if r["ok"] else "✗"))
    lines.append("")
    lines.append("| seed | 面板 V best/last | 面板 F best/last |")
    lines.append("|---|---|---|")
    for r in rows:
        pv = r["per_panel"]["V"]
        pf = r["per_panel"]["F"]
        lines.append("| %d | %.1f%% / %.1f%% | %.1f%% / %.1f%% |"
                     % (r["seed"], 100 * pv["wr_best"], 100 * pv["wr_last"],
                        100 * pf["wr_best"], 100 * pf["wr_last"]))
    lines.append("")
    lines.append("**判读**：达标档数 %d/3，第三档净胜非负=%s ⇒ %s"
                 % (passed, third_ok,
                    "可进入独立验收（271003）" if (passed >= 2 and third_ok)
                    else "不达标，停止选点议题、维持基线（不追加局数/seed）"))
    txt = "\n".join(lines) + "\n"
    open(os.path.join(SIM, "_p1_bestsel_result.md"), "w", encoding="utf-8", newline="\n").write(txt)
    json.dump(dict(rows=rows, passed=passed, third_nonneg=third_ok),
              open(os.path.join(SIM, "runs", "_p1_report.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    print(txt)
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--freeze", action="store_true")
    ap.add_argument("--panel", choices=sorted(PANELS), default="")
    ap.add_argument("--report", action="store_true")
    a = ap.parse_args()
    if a.freeze:
        return freeze()
    if a.panel:
        return panel(a.panel)
    if a.report:
        return report()
    print("需要 --freeze / --panel V|F / --report")
    return 2


if __name__ == "__main__":
    sys.exit(main())
