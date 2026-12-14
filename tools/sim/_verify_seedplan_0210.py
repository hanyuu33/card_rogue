"""独立复核冻结题单（2026-12-15 02:10 档，纯离线，零训练/端口/模拟器）。

与 _eval_seed_plan.py 完全独立实现：不 import 它、不复用它的函数，只读磁盘产物重算。
用途：① 给 codex 硬化生成器之前的冻结件做一份第三方基线；
      ② 硬化后重生成时，用它断言「结果与原冻结哈希逐字节一致」。

断言项（任一失败 → 退出码非零）：
  A. runs/_eval_seed_plan.json 结构：120 板 / 11520 题 / 全唯一
  B. 清单 payload 哈希 == 冻结值 512BA0D8…BA642
  C. 每板 96 题、题号在 [1, 1e9]、无板内重复
  D. 跨根 276 对逐对求交为空
  E. 与历史 runs/**/eval_*.json 的 seed 交集为空（独立的解析实现）
  F. 与 eval_seed 反推一致：random.Random(eval_seed) 重放必须逐题等于清单
"""
import hashlib
import json
import random
import sys
from pathlib import Path

SIM = Path(__file__).resolve().parent
MANIFEST = SIM / "runs" / "_eval_seed_plan.json"
FROZEN_SHA = "512BA0D8A46A73BED024D3715BBF10667B8A9461966A7DFF12E84F4D079BA642"
SPACE = 10 ** 9
GAMES = 96
ROOTS = 24
PANELS = 5


def fail(msg, code=2):
    print(f"FAIL: {msg}")
    raise SystemExit(code)


def historical_seeds():
    """独立解析：不用异常吞掉，坏件单独计数并列出。"""
    seen = set()
    files = sorted((SIM / "runs").rglob("eval_*.json"))
    bad = []
    rows_total = 0
    for p in files:
        try:
            data = json.loads(p.read_text(encoding="utf-8"))
        except Exception as e:  # noqa: BLE001
            bad.append(f"{p.relative_to(SIM)}: {type(e).__name__}")
            continue
        if not isinstance(data, list):
            bad.append(f"{p.relative_to(SIM)}: not-a-list")
            continue
        for r in data:
            if isinstance(r, dict):
                s = r.get("seed")
                if type(s) is int:
                    seen.add(s)
                    rows_total += 1
    return seen, files, bad, rows_total


def main():
    if not MANIFEST.exists():
        fail(f"清单不存在：{MANIFEST}")
    doc = json.loads(MANIFEST.read_text(encoding="utf-8"))
    plan = doc["plan"]

    # A. 结构
    if len(plan) != ROOTS * PANELS:
        fail(f"面板数 {len(plan)} != {ROOTS * PANELS}")
    all_seeds = [s for e in plan for s in e["seeds"]]
    if len(all_seeds) != ROOTS * PANELS * GAMES:
        fail(f"题号总数 {len(all_seeds)}")
    if len(set(all_seeds)) != len(all_seeds):
        fail("题号有重复")

    # B. 哈希（与生成器同一规范化方式，独立重算）
    payload = [[e["root"], e["panel"], e["eval_seed"], e["seeds"]] for e in plan]
    got = hashlib.sha256(json.dumps(payload, separators=(",", ":")).encode()).hexdigest().upper()
    if got != FROZEN_SHA:
        fail(f"清单哈希 {got} != 冻结 {FROZEN_SHA}")
    if doc.get("manifest_sha256") != FROZEN_SHA:
        fail("文档内 manifest_sha256 与冻结值不符")

    # C. 每板形状 + F. 由 eval_seed 重放
    for e in plan:
        if len(e["seeds"]) != GAMES:
            fail(f"root{e['root']} panel{e['panel']} 题数 {len(e['seeds'])}")
        if len(set(e["seeds"])) != GAMES:
            fail(f"root{e['root']} panel{e['panel']} 板内重复")
        if any(not (1 <= s <= SPACE) for s in e["seeds"]):
            fail(f"root{e['root']} panel{e['panel']} 题号越界")
        rng = random.Random(e["eval_seed"])
        replay = [rng.randint(1, SPACE) for _ in range(GAMES)]
        if replay != e["seeds"]:
            fail(f"root{e['root']} panel{e['panel']} 重放不一致")

    # D. 跨根交集
    per_root = {}
    for e in plan:
        per_root.setdefault(e["root"], set()).update(e["seeds"])
    roots = sorted(per_root)
    pairs = 0
    for i in range(len(roots)):
        for j in range(i + 1, len(roots)):
            pairs += 1
            inter = per_root[roots[i]] & per_root[roots[j]]
            if inter:
                fail(f"根 {roots[i]}/{roots[j]} 交集 {len(inter)}")
    if pairs != 276:
        fail(f"根对数 {pairs} != 276")

    # E. 历史交集
    hist, files, bad, rows = historical_seeds()
    overlap = set(all_seeds) & hist
    if overlap:
        fail(f"与历史评估题集交集 {len(overlap)}（样例 {sorted(overlap)[:3]}）")

    evs = [e["eval_seed"] for e in plan]
    print(f"panels={len(plan)} seeds={len(all_seeds)} unique={len(set(all_seeds))}")
    print(f"manifest_sha256={got} (== frozen)")
    print(f"cross_root_pairs={pairs} overlap=0")
    print(f"replay_by_eval_seed=identical ({len(plan)}/{len(plan)})")
    print(f"history_files={len(files)} history_bad={len(bad)} history_rows={rows} history_seeds={len(hist)}")
    if bad:
        print("history_bad_detail=" + "; ".join(bad[:5]))
    print(f"eval_seed_range={min(evs)}..{max(evs)}")
    print("RESULT=PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
