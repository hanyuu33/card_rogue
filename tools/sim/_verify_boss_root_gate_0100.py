"""独立复核 _boss_root_gate.ps1 的语义与历史回填表（2026-12-15 01:00 档）。

不复用 codex 的脚本，按任务书/报告规定的口径自行实现：
- 主判定：到过 Boss（rooms.boss.n > 0），固定 eval_016.json（历史行按报告为 eval_000.json）
- 根内按对取（处理 - 对照）均值；根间等权；双侧 95% t 区间下界 > 0 才 pass
- 至少 2 面板、合计 >= 288 对、k >= 12
输出与报告 §2 表格逐格对比。
"""
import json
import math
from pathlib import Path

RUNS = Path(__file__).resolve().parent / "runs"


# ---- 与 _boss_root_gate.ps1 同式的 t 分位数（二分法 50 次，正则化不完全 beta） ----
def t975(df: int) -> float:
    lo, hi = 0.0, math.pi / 2
    x = 0.0
    for _ in range(50):
        x = (lo + hi) / 2
        s, c = math.sin(x), math.cos(x)
        if df % 2:
            a, b, i = x, math.pi / 2, 2
        else:
            a, b, i = s, 1.0, 3
        while i < df:
            a = ((i - 1) * a + s * (c ** (i - 1))) / i
            b = (i - 1) * b / i
            i += 2
        if a / b < 0.95:
            lo = x
        else:
            hi = x
    return math.sqrt(df) * math.tan(x)


def root_test(values):
    k = len(values)
    if k < 12:
        return ("INELIGIBLE:k", None)
    mean = sum(values) / k
    ss = sum((v - mean) ** 2 for v in values)
    if len(set(values)) == 1:
        return ("INELIGIBLE:variance", None)
    lower = mean - t975(k - 1) * math.sqrt(ss / (k * (k - 1)))
    return (f"mean={mean} lower95={lower} pass={str(lower > 0)}", (mean, lower))


def boss_map(run_dir: str, fname: str):
    path = RUNS / run_dir / fname
    rows = json.loads(path.read_text(encoding="utf-8"))
    out = {}
    for g in rows:
        seed = g["seed"]
        assert isinstance(seed, int) and seed not in out, (path, seed)
        rooms = g["rooms"]
        n = rooms.get("boss", {}).get("n", 0)
        assert isinstance(n, int) and n >= 0, (path, seed, n)
        out[seed] = 1 if n > 0 else 0
    return out


def measure(blocks, fname):
    roots, panels, dirs = {}, set(), set()
    total = left = right = 0
    for b in blocks:
        r = str(b["root"])
        assert str(b["panel"]).strip() and r.strip()
        for d in (b["control"], b["mixed"]):
            p = str((RUNS / d / fname).resolve())
            assert p not in dirs, "reused path"
            dirs.add(p)
        c = boss_map(b["control"], fname)
        t = boss_map(b["mixed"], fname)
        row = roots.setdefault(r, {"seen": set(), "delta": 0, "panels": set()})
        row["panels"].add(str(b["panel"]))
        panels.add(str(b["panel"]))
        keys = list(c) if b["seeds"] is None else b["seeds"]
        assert keys and len(keys) == len(c) == len(t), (b["panel"], len(keys), len(c), len(t))
        for k in keys:
            assert k in c and k in t, f"unpaired {k}"
            row["seen"].add(k)
            d = t[k] - c[k]
            row["delta"] += d
            total += 1
            if d < 0:
                left += 1
            elif d > 0:
                right += 1
    per_root = []
    for r in sorted(roots):
        row = roots[r]
        per_root.append(row["delta"] / len(row["seen"]))
        print(f"  root={r} pairs={len(row['seen'])} delta={row['delta']} panels={len(row['panels'])}")
    print(f"  n={total} onlyC={left} onlyT={right} k={len(roots)} panels={len(panels)} file={fname}")
    equal_root_pp = sum(per_root) / len(per_root) * 100
    verdict, _ = root_test(per_root) if (fname == "eval_016.json" and total >= 288 and len(panels) >= 2) else ("INELIGIBLE:design", None)
    return {
        "roots": sorted(roots),
        "pairs": {r: len(roots[r]["seen"]) for r in roots},
        "total": total,
        "onlyC": left,
        "onlyT": right,
        "k": len(roots),
        "panels": len(panels),
        "equal_root_pp": equal_root_pp,
        "verdict": verdict,
    }


def main():
    print("=== 自测口径 ===")
    print("t975(11) =", t975(11), "expect 2.20098516")
    print("t975(12) =", t975(12), "expect 2.17881283")
    assert abs(t975(11) - 2.20098516) < 1e-7, t975(11)
    assert abs(t975(12) - 2.17881283) < 1e-7, t975(12)
    print("root_test(1..12):", root_test(list(range(1, 13)))[0], "expect pass=True")
    print("root_test(-6..5):", root_test(list(range(-6, 6)))[0], "expect pass=False")
    print("root_test(1..11):", root_test(list(range(1, 12)))[0], "expect INELIGIBLE:k")

    print("\n=== 历史回填（与报告 §2 表格逐格比对） ===")
    results = {}

    blocks = []
    for r in (121011, 121012):
        for e in range(55000, 55003):
            if r == 121012 and e != 55000:
                continue
            blocks.append({"root": r, "panel": e,
                           "control": f"deck_aux_C_s{r}_es{e}",
                           "mixed": f"deck_aux_M_s{r}_es{e}", "seeds": None})
    print("[方案 C / deck_aux]")
    results["方案C"] = measure(blocks, "eval_016.json")

    for name in ("dose", "pool"):
        blocks = []
        for r in (121011, 121012):
            man = json.loads((RUNS / f"_{name}_manifest_s{r}.json").read_text(encoding="utf-8"))
            for p in man:
                blocks.append({"root": r, "panel": p["name"], "control": p["control"],
                               "mixed": p["mixed"], "seeds": p["seeds"]})
        print(f"[{name}]")
        results[name] = measure(blocks, "eval_000.json")

    for name, start, first, arm in (("macro_a_v1", 121021, 55014, "update"),
                                    ("cogrowth_v1", 121031, 55018, "mixed")):
        blocks = []
        for r in range(start, start + 2):
            for e in range(first, first + 3):
                blocks.append({"root": r, "panel": e,
                               "control": f"{name}/s{r}_control_es{e}",
                               "mixed": f"{name}/s{r}_{arm}_es{e}", "seeds": None})
        print(f"[{name}]")
        results[name] = measure(blocks, "eval_000.json")

    print("\n=== 汇总对比（报告 §2） ===")
    expect = {
        "方案C": (["121011", "121012"], {"121011": 288, "121012": 96}, 7, 10, 1.5625),
        "dose": (["121011", "121012"], {"121011": 288, "121012": 288}, 14, 16, 0.3472),
        "pool": (["121011", "121012"], {"121011": 288, "121012": 288}, 12, 6, -1.0417),
        "macro_a_v1": (["121021", "121022"], {"121021": 288, "121022": 288}, 19, 12, -1.2153),
        "cogrowth_v1": (["121031", "121032"], {"121031": 288, "121032": 288}, 31, 30, -0.1736),
    }
    ok = True
    total_pairs = 0
    for key, (roots, pairs, onlyC, onlyT, pp) in expect.items():
        got = results[key]
        total_pairs += got["total"]
        checks = [
            ("roots", got["roots"] == roots, got["roots"]),
            ("pairs", got["pairs"] == pairs, got["pairs"]),
            ("onlyC", got["onlyC"] == onlyC, got["onlyC"]),
            ("onlyT", got["onlyT"] == onlyT, got["onlyT"]),
            ("pp", abs(got["equal_root_pp"] - pp) < 5e-4, round(got["equal_root_pp"], 4)),
        ]
        bad = [c for c in checks if not c[1]]
        ok &= not bad
        print(f"{key}: {'OK' if not bad else 'MISMATCH ' + str(bad)}")
    print(f"\nTOTAL_PAIRS={total_pairs} (expect 2688)")
    print("ALL_TABLE_OK =", ok and total_pairs == 2688)
    print("VERDICTS:", {k: v["verdict"] for k, v in results.items()})


if __name__ == "__main__":
    main()
