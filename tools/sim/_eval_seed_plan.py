"""互斥清单离线预检（2026-12-15 01:55 档 codex Q3 立项 a，纯离线）。

规格来源：_codex_1215_0155_result.md §Q3-1
- 按根序、板序从 121507 递增尝试「面板生成器种子」（= joint_ppo 的 --eval-seed）
- 24 根 × 5 板 × 96 题；板内重复、与已选/保留题集相交 → 整板跳过并记录原因
- 冻结 11520 个唯一题号、生成参数、根、板、清单哈希
- 生成逻辑必须与 joint_ppo.py:932-934 一致：rng = random.Random(eval_seed);
  validation = [rng.randint(1, 10**9) for _ in range(games)]
- 零训练、零端口、零模拟器

说明：本轮不生成两臂训练/回放路径（尚无新干预，无实际 run 目录），仅冻结题单；
「固定第 16 轮权重独立回放五板」待有 run 目录后按 §Q3-2 执行。
"""
import hashlib
import json
import random
from pathlib import Path

ROOTS = 24
PANELS = 5
GAMES = 96
START_SEED = 121507
OUT = Path(__file__).resolve().parent / "runs" / "_eval_seed_plan.json"
SPACE = 10 ** 9


def panel_seeds(eval_seed: int, games: int = GAMES):
    rng = random.Random(eval_seed)
    return [rng.randint(1, SPACE) for _ in range(games)]


def load_existing_evals():
    """已接触过的评估题集（历史 eval_*.json 里的 seed），仅作报告，不作排除。"""
    seen = {}
    for p in sorted(Path(__file__).resolve().parent.glob("runs/**/eval_*.json")):
        try:
            rows = json.loads(p.read_text(encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(rows, list):
            continue
        for r in rows:
            s = r.get("seed")
            if type(s) is int:
                seen.setdefault(s, []).append(str(p.relative_to(Path(__file__).resolve().parent)))
    return seen


def main():
    used = set()          # 已选全部题号
    plan = []
    skipped = []
    cursor = START_SEED

    for root in range(ROOTS):
        for panel in range(PANELS):
            while True:
                ev = cursor
                cursor += 1
                seeds = panel_seeds(ev)
                if len(set(seeds)) != GAMES:
                    skipped.append({"root": root, "panel": panel, "eval_seed": ev, "why": "duplicate_within_panel"})
                    continue
                hit = used.intersection(seeds)
                if hit:
                    skipped.append({"root": root, "panel": panel, "eval_seed": ev,
                                    "why": f"intersect_selected({len(hit)})"})
                    continue
                used.update(seeds)
                plan.append({"root": root, "panel": panel, "eval_seed": ev, "seeds": seeds})
                break

    # 根间交集：逐根集合两两求交（24 根 276 对，规模小，直接算）
    per_root = {}
    for e in plan:
        per_root.setdefault(e["root"], set()).update(e["seeds"])
    root_ids = sorted(per_root)
    pair_hits = []
    for i in range(len(root_ids)):
        for j in range(i + 1, len(root_ids)):
            inter = per_root[root_ids[i]] & per_root[root_ids[j]]
            if inter:
                pair_hits.append({"a": root_ids[i], "b": root_ids[j], "n": len(inter), "sample": sorted(inter)[:3]})

    total = len(plan) * GAMES
    uniq = len(used)
    payload_hash = hashlib.sha256(
        json.dumps([[e["root"], e["panel"], e["eval_seed"], e["seeds"]] for e in plan],
                   separators=(",", ":")).encode()
    ).hexdigest().upper()

    existing = load_existing_evals()
    overlap_existing = len(used & set(existing))

    print(f"panels={len(plan)} seeds={total} unique={uniq} skipped_attempts={len(skipped)}")
    print(f"cross_root_pairs_with_overlap={len(pair_hits)}")
    print(f"overlap_with_previously_used_eval_seeds={overlap_existing}")
    print(f"manifest_sha256={payload_hash}")
    print(f"eval_seed_range={plan[0]['eval_seed']}..{plan[-1]['eval_seed']}")

    ok = (len(plan) == ROOTS * PANELS and uniq == total and not pair_hits)
    payload = {
        "spec": {"roots": ROOTS, "panels": PANELS, "games_per_panel": GAMES,
                 "start_eval_seed": START_SEED, "seed_space": [1, SPACE],
                 "generator": "random.Random(eval_seed).randint(1, 10**9) x games",
                 "source": "joint_ppo.py:932-934"},
        "ok": ok,
        "totals": {"panels": len(plan), "seeds": total, "unique": uniq,
                   "cross_root_pairs_with_overlap": len(pair_hits),
                   "overlap_with_previous_evals": overlap_existing},
        "manifest_sha256": payload_hash,
        "skipped": skipped,
        "cross_root_hits": pair_hits,
        "plan": plan,
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    print(f"-> {OUT} ({OUT.stat().st_size} bytes)")
    if not ok:
        raise SystemExit(2)


if __name__ == "__main__":
    main()
