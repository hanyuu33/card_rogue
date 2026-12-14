"""隔离树守卫 v2（R1420 / codex Q4：必须固化，失败即停止）。

背景（2026-12-14 R1400）：`--l2-course` 的实现 `_setup_l2_course()` 是工作区未提交的 124 行改动，
隔离树由 `git archive HEAD` 生成 → 开关变成 no-op，训练落在层一默认卡组，整批两臂作废。
本守卫把「树对齐 → 补丁可证 → 启动前配置 → 首评层级硬停 → 首训 → 逐轮 → 终评」串成闸门。

子命令：
    tree       建树后：工作区与树逐文件 SHA-256 一致（`_` 前缀分析脚本不计）
    patch      补丁后：树的 joint_ppo.py 只含预注册补丁（逐行差异 + 符号）
    prelaunch  启动前：config 字段、三个权重指纹、初始 macro 权重
    eval0      首评硬停：eval_000 全 96 局 layer>=2 且 max_hp>=71（二层课程指纹）、seed 精确
    train1     首训：train_001 局数、seed 唯一、layer>=2、预算填满
    iters      逐轮：每轮局数与 battle_steps、训练 seed ⊂ 预注册清单、无重复
    final      终评：eval_016 无缺局/重复/跨面板污染、训练与评估 seed 交集 0
    all        以上按顺序全跑（缺文件即失败）

任一失败 → 打印 GUARD_FAIL 并以非零码退出，供启动器 `set -e` 阻断后续臂。
"""
import argparse
import difflib
import hashlib
import json
import os
import sys

WATCH = [("scripts", (".gd",)), ("tools/sim", (".gd", ".py"))]
FAILS = []


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def fail(msg):
    FAILS.append(msg)
    print(f"  FAIL  {msg}")


def ok(msg):
    print(f"  ok    {msg}")


def finish(name):
    if FAILS:
        print(f"GUARD_FAIL {name} n={len(FAILS)}")
        return 1
    print(f"GUARD_OK {name}")
    return 0


def iter_watch(repo):
    """只看参与运行的正规源码；`_` 前缀是本项目约定的一次性分析脚本，不参与运行。"""
    for sub, exts in WATCH:
        base = os.path.join(repo, sub)
        if not os.path.isdir(base):
            continue
        for name in sorted(os.listdir(base)):
            if name.startswith("_"):
                continue
            if name.endswith(exts) and os.path.isfile(os.path.join(base, name)):
                yield os.path.join(sub, name).replace("\\", "/")


# ---------------------------------------------------------------- tree
def cmd_tree(a):
    print("[tree] 工作区 ↔ 隔离树 逐文件哈希")
    missing, differ, same, allowed = [], [], 0, []
    allow = set(a.allow_differ)
    for rel in iter_watch(a.repo):
        src, dst = os.path.join(a.repo, rel), os.path.join(a.tree, rel)
        if not os.path.exists(dst):
            missing.append(rel)
            continue
        if sha(src) != sha(dst):
            (allowed if rel in allow else differ).append(rel)
        else:
            same += 1
    print(f"  same={same} differ={len(differ)} missing={len(missing)} allowed={len(allowed)}")
    for rel in allowed:
        print(f"  allow {rel}")
    for rel in missing:
        fail(f"missing {rel}")
    for rel in differ:
        fail(f"differ {rel}")
    if a.require_l2_course:
        p = os.path.join(a.tree, "tools/sim/run_env.gd")
        n = 0
        if os.path.exists(p):
            with open(p, encoding="utf-8", errors="replace") as f:
                n = f.read().count("_setup_l2_course")
        if n < 2:
            fail(f"_setup_l2_course count={n} need>=2")
        else:
            ok(f"_setup_l2_course count={n}")
    return finish("tree")


# ---------------------------------------------------------------- patch
def cmd_patch(a):
    print("[patch] 隔离树补丁可证性")
    tree_f = os.path.join(a.tree, a.file)
    repo_f = os.path.join(a.repo, a.file)
    if not os.path.exists(tree_f):
        fail(f"missing {a.file}")
        return finish("patch")
    if a.expect_sha and sha(tree_f) != a.expect_sha:
        fail(f"{a.file} sha={sha(tree_f)[:16]} expect={a.expect_sha[:16]}")
    else:
        ok(f"{a.file} sha={sha(tree_f)[:16]}")
    txt = open(tree_f, encoding="utf-8", errors="replace").read()
    for sym in a.require_symbol:
        if sym not in txt:
            fail(f"symbol missing: {sym}")
        else:
            ok(f"symbol {sym} x{txt.count(sym)}")
    if os.path.exists(repo_f):
        old = open(repo_f, encoding="utf-8", errors="replace").read().splitlines()
        new = txt.splitlines()
        changed = [l for l in difflib.unified_diff(old, new, lineterm="", n=0)
                   if l[:1] in "+-" and not l.startswith(("+++", "---"))]
        fp = hashlib.sha256("\n".join(sorted(changed)).encode("utf-8")).hexdigest()
        print(f"  changed_lines={len(changed)} limit={a.max_changed} changed_sha={fp[:16]}")
        if len(changed) > a.max_changed:
            fail(f"changed_lines {len(changed)} > {a.max_changed}")
        if a.expect_changed_sha:
            (ok if fp == a.expect_changed_sha else
             fail(f"changed_sha {fp[:16]} != expect {a.expect_changed_sha[:16]}"))
        elif a.allow_marker:
            bad = [l for l in changed if not any(m in l for m in a.allow_marker)]
            if bad:
                for l in bad[:6]:
                    fail(f"unapproved diff: {l[:100]}")
            else:
                ok("all changed lines carry approved marker")
    return finish("patch")


# ---------------------------------------------------------------- prelaunch
def cmd_prelaunch(a):
    print("[prelaunch] 启动前配置与权重指纹")
    cfg_p = os.path.join(a.arm_dir, "config.json")
    if not os.path.exists(cfg_p):
        fail("config.json missing")
        return finish("prelaunch")
    c = load(cfg_p)
    for key, want in (("seed", a.train_root), ("eval_seed", a.eval_seed),
                      ("battle_step_budget", a.budget), ("episodes", a.episodes),
                      ("games", a.panel_size)):
        got = c.get(key)
        (ok if got == want else fail)(f"{key}={got} expect={want}")
    for key in ("freeze_macro", "l2_course", "strict_keys"):
        if not c.get(key):
            fail(f"{key} not enabled (={c.get(key)})")
        else:
            ok(f"{key}=True")
    if int(c.get("workers") or 0) > a.max_workers:
        fail(f"workers={c.get('workers')} > {a.max_workers}")
    for spec in a.weight:
        name, _, want = spec.partition("=")
        p = c.get(name)
        if not p or not os.path.exists(p):
            fail(f"weight {name} path missing ({p})")
            continue
        got = sha(p)
        (ok if not want or got == want else fail)(f"weight {name} {got[:16]} expect={(want or 'any')[:16]}")
    m0 = os.path.join(a.arm_dir, "macro_000.pt")
    if a.expect_macro000:
        if not os.path.exists(m0):
            fail("macro_000.pt missing")
        else:
            (ok if sha(m0) == a.expect_macro000 else fail)(f"macro_000 {sha(m0)[:16]}")
    return finish("prelaunch")


# ---------------------------------------------------------------- post stages
def _seeds(rows):
    return [int(r["seed"]) for r in rows]


def _check_eval(rows, a, label, need_course):
    if len(rows) != a.panel_size:
        fail(f"{label} n={len(rows)} expect={a.panel_size}")
    want = list(range(a.eval_seed, a.eval_seed + a.panel_size))
    got = sorted(_seeds(rows))
    if got != want:
        miss = sorted(set(want) - set(got))[:5]
        extra = sorted(set(got) - set(want))[:5]
        fail(f"{label} seed mismatch missing={miss} extra={extra}")
    else:
        ok(f"{label} seeds exact {a.eval_seed}..{a.eval_seed + a.panel_size - 1}")
    if len(set(got)) != len(got):
        fail(f"{label} duplicate seeds")
    if need_course:
        low_layer = [r["seed"] for r in rows if int(r.get("layer") or 0) < 2]
        low_hp = [r["seed"] for r in rows if int(r.get("max_hp") or 0) < 71]
        (ok if not low_layer else fail)(f"{label} layer>=2 fails={len(low_layer)} {low_layer[:3]}")
        (ok if not low_hp else fail)(f"{label} max_hp>=71 fails={len(low_hp)} {low_hp[:3]}")


def cmd_eval0(a):
    print("[eval0] 首评层级硬停")
    p = os.path.join(a.arm_dir, "eval_000.json")
    if not os.path.exists(p):
        fail("eval_000.json missing")
        return finish("eval0")
    _check_eval(load(p), a, "eval_000", True)
    return finish("eval0")


def cmd_train1(a):
    print("[train1] 首训")
    p = os.path.join(a.arm_dir, "train_001.json")
    if not os.path.exists(p):
        fail("train_001.json missing")
        return finish("train1")
    rows = load(p)
    if len(rows) != a.episodes:
        fail(f"train_001 n={len(rows)} expect={a.episodes}")
    else:
        ok(f"train_001 n={len(rows)}")
    got = _seeds(rows)
    if len(set(got)) != len(got):
        fail("train_001 duplicate seeds")
    low = [r["seed"] for r in rows if int(r.get("layer") or 0) < 2]
    (ok if not low else fail)(f"train_001 layer>=2 fails={len(low)} {low[:3]}")
    mp = os.path.join(a.arm_dir, "metrics.jsonl")
    steps = None
    if os.path.exists(mp):
        for line in open(mp, encoding="utf-8"):
            d = json.loads(line)
            if d.get("name") == "train_001":
                steps = d.get("battle_steps")
    if steps != a.budget:
        fail(f"train_001 battle_steps={steps} expect={a.budget}")
    else:
        ok(f"train_001 battle_steps={steps}")
    return finish("train1")


def cmd_iters(a):
    print("[iters] 逐轮预算与 seed 清单")
    mp = os.path.join(a.arm_dir, "metrics.jsonl")
    if not os.path.exists(mp):
        fail("metrics.jsonl missing")
        return finish("iters")
    seen = []
    n_iter = 0
    for line in open(mp, encoding="utf-8"):
        d = json.loads(line)
        name = d.get("name") or ""
        if not name.startswith("train_"):
            continue
        n_iter += 1
        if d.get("battle_steps") != a.budget:
            fail(f"{name} battle_steps={d.get('battle_steps')} expect={a.budget}")
        p = os.path.join(a.arm_dir, f"{name}.json")
        if not os.path.exists(p):
            fail(f"{name}.json missing")
            continue
        rows = load(p)
        if len(rows) != a.episodes:
            fail(f"{name} n={len(rows)} expect={a.episodes}")
        low = [r["seed"] for r in rows if int(r.get("layer") or 0) < 2]
        if low:
            fail(f"{name} layer>=2 fails={len(low)}")
        seen += _seeds(rows)
    if a.expected_seeds and os.path.exists(a.expected_seeds):
        spec = load(a.expected_seeds)["seeds"][str(a.train_root)]["train"]
        exp = set(int(x) for x in spec)
        outside = [s for s in seen if s not in exp]
        if outside:
            fail(f"train seeds outside prereg list: {len(outside)} e.g. {outside[:3]}")
        else:
            ok(f"all {len(seen)} train seeds within prereg list")
        if len(set(seen)) != len(seen):
            fail("duplicate train seeds across iters")
    if n_iter != a.iters:
        fail(f"train iters={n_iter} expect={a.iters}")
    else:
        ok(f"train iters={n_iter} x {a.episodes} episodes")
    return finish("iters")


def cmd_final(a):
    print("[final] 终评完整性")
    p = os.path.join(a.arm_dir, f"eval_{a.iters:03d}.json")
    if not os.path.exists(p):
        fail(f"{os.path.basename(p)} missing")
        return finish("final")
    rows = load(p)
    _check_eval(rows, a, os.path.basename(p), False)
    train_seeds = set()
    for name in os.listdir(a.arm_dir):
        if name.startswith("train_") and name.endswith(".json"):
            train_seeds.update(_seeds(load(os.path.join(a.arm_dir, name))))
    inter = train_seeds & set(_seeds(rows))
    (ok if not inter else fail)(f"train∩eval = {len(inter)}")
    return finish("final")


def cmd_all(a):
    rc = 0
    for fn in (cmd_eval0, cmd_train1, cmd_iters, cmd_final):
        rc |= fn(a)
    return rc


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)

    t = sub.add_parser("tree")
    t.add_argument("--tree", required=True)
    t.add_argument("--repo", default="E:/work/card_rogue")
    t.add_argument("--require-l2-course", action="store_true")
    t.add_argument("--allow-differ", action="append", default=["tools/sim/joint_ppo.py"])
    t.set_defaults(fn=cmd_tree)

    p = sub.add_parser("patch")
    p.add_argument("--tree", required=True)
    p.add_argument("--repo", default="E:/work/card_rogue")
    p.add_argument("--file", default="tools/sim/joint_ppo.py")
    p.add_argument("--expect-sha", default="")
    p.add_argument("--require-symbol", action="append", default=[])
    p.add_argument("--allow-marker", action="append", default=["SIM_EXP1400"])
    p.add_argument("--expect-changed-sha", default="")
    p.add_argument("--max-changed", type=int, default=8)
    p.set_defaults(fn=cmd_patch)

    common = dict()
    for name, fn in (("prelaunch", cmd_prelaunch), ("eval0", cmd_eval0), ("train1", cmd_train1),
                     ("iters", cmd_iters), ("final", cmd_final), ("all", cmd_all)):
        s = sub.add_parser(name)
        s.add_argument("--arm-dir", required=True)
        s.add_argument("--train-root", type=int, default=0)
        s.add_argument("--eval-seed", type=int, default=0)
        s.add_argument("--budget", type=int, default=1024)
        s.add_argument("--episodes", type=int, default=24)
        s.add_argument("--iters", type=int, default=16)
        s.add_argument("--panel-size", type=int, default=96)
        s.add_argument("--max-workers", type=int, default=4)
        s.add_argument("--weight", action="append", default=[])
        s.add_argument("--expect-macro000", default="")
        s.add_argument("--expected-seeds", default="")
        s.set_defaults(fn=fn)

    a = ap.parse_args()
    sys.exit(a.fn(a))


if __name__ == "__main__":
    main()
