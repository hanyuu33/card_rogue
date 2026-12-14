# -*- coding: utf-8 -*-
"""`_q28_probe_only.py` v2 的负测与一致性单测（不训练、不跑真刀、不碰历史产物）。

覆盖 codex 2026-12-14 23:08 Q2 点名的六项：隔离根拒绝、缺快照、错 rc、重复输出、忙端口、旁档错序列。
全部在临时目录里造假件，跑完即删；真实产物只读。
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile

SIM = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable
EXE = os.path.join(SIM, "_q28_probe_only.py")
HIST = os.path.join(SIM, "runs", "_q28_multiseed")
REAL_SRC = os.path.join(HIST, "s4", "attempt_01")

fails = []


def ck(name, cond, extra=""):
    print(("PASS " if cond else "FAIL ") + name + (("  " + str(extra)) if extra else ""))
    if not cond:
        fails.append(name)


def run(args):
    r = subprocess.run([PY, "-u", EXE] + args, cwd=SIM, capture_output=True, text=True,
                       encoding="utf-8", errors="replace", timeout=300)
    return r.returncode, (r.stdout or "") + (r.stderr or "")


def make_fake_src(root, *, drop=None, rc=0, curve_points=26):
    src = os.path.join(root, "s9", "attempt_01")
    os.makedirs(src, exist_ok=True)
    curve = dict(results=[dict(curve=[dict(iter=i * 10) for i in range(curve_points)],
                               best_iter=10, best_loss=1.0)])
    json.dump(curve, open(os.path.join(src, "curve.json"), "w", encoding="utf-8"))
    for it in range(10, 251, 10):
        n = "snap_%03d_启示者.pt" % it
        if drop and it == drop:
            continue
        if it in (190, 200, 250):
            # 真权重（结构性载入要用），从真实源取，避免造假档
            shutil.copy2(os.path.join(REAL_SRC, n), os.path.join(src, n))
        else:
            open(os.path.join(src, n), "wb").write(b"x")
    with open(os.path.join(src, "step_9.log"), "w", encoding="utf-8") as f:
        f.write("[12-14 10:00:00] 单档启动 seed=9 pid=1 attempt=attempt_01（训练 8893 / 真刀 8903，env={}）\n")
        f.write("[12-14 10:10:00] seed=9 训练结束 rc=%d 用时 600s\n" % rc)
    return src


tmp = tempfile.mkdtemp(prefix="q28neg_")
try:
    # 1) 拒绝对默认历史根实跑
    rc, out = run(["--seed", "4", "--base", HIST, "--dry-run"])
    ck("默认历史根被拒(7)", rc == 7, rc)

    # 2) 缺快照 → 7
    src = make_fake_src(os.path.join(tmp, "a"), drop=120)
    rc, out = run(["--seed", "9", "--src", src, "--base", os.path.join(tmp, "a", "g"), "--dry-run"])
    ck("缺快照被拒(7)", rc == 7, rc)
    ck("缺快照报错文案", "缺快照" in out, out.strip().splitlines()[-1:] or "")

    # 3) 训练 rc!=0 → 7
    src_b = make_fake_src(os.path.join(tmp, "b"), rc=1)
    rc, out = run(["--seed", "9", "--src", src_b, "--base", os.path.join(tmp, "b", "g"), "--dry-run"])
    ck("错 rc 被拒(7)", rc == 7, rc)
    ck("错 rc 文案含记录", "训练记录不可用" in out, out.strip().splitlines()[-1:] or "")

    # 4) 曲线点数不对 → 7
    src_c = make_fake_src(os.path.join(tmp, "c"), curve_points=20)
    rc, out = run(["--seed", "9", "--src", src_c, "--base", os.path.join(tmp, "c", "g"), "--dry-run"])
    ck("曲线点数不对被拒(7)", rc == 7, rc)

    # 5) 忙端口：dry-run 必须显式写 PORTS_FREE=False（不看退出码）
    #    注意：`listening_pids` 只认 netstat 里 `:8903  0.0.0.0:0  LISTENING`，
    #    所以占位必须绑 0.0.0.0（绑 127.0.0.1 时本机还会给 WinError 10013）。
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    bound = None
    for addr in ("0.0.0.0", ""):
        try:
            s.bind((addr, 8903))
            bound = addr
            break
        except OSError as ex:
            print("   绑定 %r:8903 失败：%s" % (addr, ex))
    if bound is None:
        print("SKIP 忙端口（本机不允许绑定 8903）")
    else:
        s.listen(1)
        try:
            src_d = make_fake_src(os.path.join(tmp, "d"))
            rc, out = run(["--seed", "9", "--src", src_d, "--base", os.path.join(tmp, "d", "g"), "--dry-run"])
            ck("忙端口 dry-run 报 PORTS_FREE=False", "PORTS_FREE=False" in out,
               [l for l in out.splitlines() if "PORTS_FREE" in l])
            rc2, out2 = run(["--seed", "9", "--src", src_d, "--base", os.path.join(tmp, "d", "g")])
            ck("忙端口实跑被拒(5)", rc2 == 5, rc2)
        finally:
            s.close()

    # 6) 重复输出（真实隔离根已有 flags/step）→ 7
    real_base = os.path.join(SIM, "runs", "_q28_fill_s4", "g1")
    if os.path.isfile(os.path.join(real_base, "step_4.json")):
        rc, out = run(["--seed", "4", "--base", real_base])
        ck("已存在结果拒绝覆盖(7)", rc == 7, rc)
        ck("拒绝覆盖文案", "拒绝覆盖" in out, [l for l in out.splitlines() if "拒绝覆盖" in l][:1])
    else:
        print("SKIP 重复输出（隔离根缺 step_4.json）")

    # 7) 旁档错序列 / 错胜负 / 缺行 → check_side 必须逐项抓到
    sys.path.insert(0, SIM)
    from _q28_probe_only import check_side
    from _q28_step import GAMES, PROBE_SEED0 as S0

    def mk_rows(seed_shift=0, flip=False, drop_last=False, dup_k=False):
        rows = []
        for pt in (190, 200, 250):
            for k in range(GAMES):
                r = dict(ckpt="snap%d" % pt, k=k, seed=S0 + k * 104729 + (seed_shift if k == 0 else 0),
                         win=(k % 2 == 0))
                rows.append(r)
        if flip:
            rows[5]["win"] = not rows[5]["win"]
        if drop_last:
            rows.pop()
        if dup_k:
            rows[1]["k"] = rows[0]["k"]
        return rows

    flags = {}
    for pt in (190, 200, 250):
        flags["snap%d" % pt] = dict(flags=[1 if k % 2 == 0 else 0 for k in range(GAMES)])
    ck("旁档正例通过", check_side(flags, mk_rows(), S0, GAMES) == [])
    ck("旁档 seed 偏移被抓", any("reset seed" in x for x in check_side(flags, mk_rows(seed_shift=1), S0, GAMES)))
    ck("旁档胜负不一致被抓", any("胜负" in x for x in check_side(flags, mk_rows(flip=True), S0, GAMES)))
    ck("旁档缺行被抓", any("行数" in x for x in check_side(flags, mk_rows(drop_last=True), S0, GAMES)))
    ck("旁档 k 重复被抓", any("k 序列" in x for x in check_side(flags, mk_rows(dup_k=True), S0, GAMES)))
finally:
    shutil.rmtree(tmp, ignore_errors=True)

print("")
print("NEGTEST", "OK" if not fails else "FAIL %d" % len(fails))
sys.exit(0 if not fails else 1)
