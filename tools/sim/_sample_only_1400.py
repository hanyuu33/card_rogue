"""R1400: sample-only re-collection of two real joint training batches.

Spec (codex 13:21 second decision, "限定采样"):
  - runs/deck_aux_C_s121011_es55000 and _s121012_es55000: config.json + train_001.json
    original-order 24 seeds each (48 unique).
  - Reload each run's original initial models (run macro_000.pt + config --battle),
    record weight hashes, D13, strict-keys, LEVEL=0.
  - Reuse joint training distribution sampling and battle records; DO NOT touch the
    training entry, optimizer, update, aux, eval or weight saving.
  - Only call joint_ppo._budgeted_battles(batch, bbuf, 1024, None, f"battle-order:{seed}:1"),
    dump r/v/d/trunc/boot + provenance/boundaries + the first unkept record's V.
  - Recompute three variants (NEW / OLD0 / OLDN) with 0.995/0.97 on the same track.
  - battle_cap is a penalised terminal by code; list it separately.

Run from tools/sim:  python _sample_only_1400.py --workers 4
"""
import os

os.environ["SIM_OBS_CTX"] = "1"
os.environ["SIM_INTEL"] = "1"
os.environ.pop("SIM_OBS_LEVEL", None)

import argparse
import hashlib
import json
import multiprocessing
import random
import shutil
import time
from concurrent.futures import ProcessPoolExecutor
from contextlib import ExitStack
from pathlib import Path
from types import SimpleNamespace

import numpy as np
import torch

import joint_ppo as J
import train_ppo as combat

GAMMA, LAM = 0.995, 0.97
BUDGET = 1024
RUNS = [
    ("deck_aux_C_s121011_es55000", 121011),
    ("deck_aux_C_s121012_es55000", 121012),
]
GODOT = r"C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"


def sha16(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def worker_args(cfg):
    """init_worker positional bundle, mirrored from joint_ppo.main()."""
    return dict(
        guard=bool(cfg.get("guard", True)),
        card_power_w=float(cfg.get("card_power", 0.0)),
        rand_p=float(cfg.get("rand_prob", 0.0)),
        intel_path=cfg.get("intel") or None,
        device=str(cfg.get("device", "cpu")),
        phi_beta=float(cfg.get("deck_phi_beta", 0.0)),
        frozen=bool(cfg.get("freeze_battle", False)),
        temperature=float(cfg.get("macro_temperature", 1.0)),
        macro_spans=bool(cfg.get("macro_spans", False)),
        survival=bool(cfg.get("l1_survival", False)),
        alive_reward=float(cfg.get("alive_step", 0.0)),
        alive_survive=bool(cfg.get("alive_survive_only", False)),
        layer_b=float(cfg.get("layer_bonus", 0.0)),
        boss_hit=float(cfg.get("boss_hit", 0.0)),
        start_cards=int(cfg.get("starter_cards", 0)),
        start_events=int(cfg.get("starter_events", 0)),
        start_fatigue=int(cfg.get("starter_fatigue", 0)),
        deck_teacher=bool(cfg.get("l1_deck_teacher", False)),
        course_l2=bool(cfg.get("l2_course", False)),
        key_rew=float(cfg.get("key_reward", 0.0)),
        shop_explore=bool(cfg.get("shop_force_explore", False)),
        course_l2_keys=int(cfg.get("l2_course_keys", 0)),
    )


def init_shim(ports, kw):
    J.init_worker(ports, kw["guard"], kw["card_power_w"], kw["rand_p"], kw["intel_path"],
                  kw["device"], kw["phi_beta"], kw["frozen"], kw["temperature"],
                  kw["macro_spans"], kw["survival"], kw["alive_reward"], kw["alive_survive"],
                  kw["layer_b"], kw["boss_hit"], kw["start_cards"], kw["start_events"],
                  kw["start_fatigue"], kw["deck_teacher"], kw["course_l2"], kw["key_rew"],
                  kw["shop_explore"], kw["course_l2_keys"])


def variant(buf, boot_mode, trunc_mode):
    """Copy the buffer, then apply NEW / OLD0 / OLDN boot+trunc conventions."""
    b = combat.Rollout(buf.n)
    b.s[:buf.n], b.m[:buf.n], b.a[:buf.n] = buf.s[:buf.n], buf.m[:buf.n], buf.a[:buf.n]
    b.lp[:buf.n], b.v[:buf.n], b.r[:buf.n] = buf.lp[:buf.n], buf.v[:buf.n], buf.r[:buf.n]
    b.d[:buf.n] = buf.d[:buf.n]
    b.boot[:buf.n] = buf.boot[:buf.n] if boot_mode == "new" else 0.0
    b.trunc[:buf.n] = buf.trunc[:buf.n] if trunc_mode == "new" else 0.0
    b.n = buf.n
    adv, ret = combat.compute_gae(b, GAMMA, LAM)
    return adv, ret


def compare(tag, a, b, idx_cut):
    diff = np.abs(a - b)
    nz = (np.abs(a) > 1e-6) & (np.abs(b) > 1e-6)
    opp = int(np.sum(nz & (np.sign(a) != np.sign(b))))
    return dict(
        pair=tag,
        max_abs_all=float(diff.max()) if len(diff) else 0.0,
        max_abs_at_cut=float(diff[idx_cut]) if idx_cut is not None else None,
        opposite_sign_steps=opp,
        zero_touch_steps=int(np.sum((np.abs(a) <= 1e-6) ^ (np.abs(b) <= 1e-6))),
        strict_zero_side=int(np.sum((np.abs(a) > 1e-6) & (np.abs(b) <= 1e-6))),
        argmax_step=int(diff.argmax()) if len(diff) else None,
    )


def run_batch(stack, name, run_seed, workers, out_root):
    run_dir = Path("runs") / name
    cfg = json.loads((run_dir / "config.json").read_text(encoding="utf-8"))
    rows = json.loads((run_dir / "train_001.json").read_text(encoding="utf-8"))
    seeds = [int(r["seed"]) for r in rows]

    out = out_root / name
    out.mkdir(parents=True, exist_ok=False)

    macro_path = run_dir / "macro_000.pt"
    battle_path = Path(cfg["battle"])
    hashes = dict(macro=sha16(macro_path), battle=sha16(battle_path),
                  macro_path=str(macro_path), battle_path=str(battle_path),
                  intel=sha16(Path(cfg["intel"])) if cfg.get("intel") else None)

    kw = worker_args(cfg)
    ports = J.start_envs(stack, GODOT, out, workers, strict_keys=bool(cfg.get("strict_keys", True)))
    pool = stack.enter_context(ProcessPoolExecutor(
        workers, initializer=init_shim, initargs=(ports, kw),
        mp_context=multiprocessing.get_context("spawn")))

    paths = (str(macro_path), str(battle_path))
    jobs = [(paths, s, True, int(cfg.get("diff", 13))) for s in seeds]
    t0 = time.monotonic()
    batch = list(pool.map(J.episode, jobs))
    sample_seconds = round(time.monotonic() - t0, 2)

    # Provenance: replicate _budgeted_battles' own ordering (len-dependent only).
    order = list(batch)
    random.Random(f"battle-order:{run_seed}:1").shuffle(order)
    prov, cursor, cut_row = [], 0, None
    for row, _, fights in order:
        if not fights:
            continue
        keep = min(len(fights), BUDGET - cursor)
        for k in range(keep):
            prov.append(dict(seed=int(row["seed"]), local=k, cut=row.get("cut", ""),
                             final=(k == len(fights) - 1)))
        cursor += keep
        if keep < len(fights):
            cut_row = dict(seed=int(row["seed"]), kept=keep, total=len(fights),
                           first_unkept_v=float(fights[keep][4]),
                           last_kept_final=bool(fights[keep - 1][-1]),
                           last_kept_r=float(fights[keep - 1][5]))
        if cursor == BUDGET:
            break
    assert cursor == BUDGET, cursor

    bbuf = combat.Rollout(BUDGET)
    sources = J._budgeted_battles(batch, bbuf, BUDGET, None, f"battle-order:{run_seed}:1")

    idx_cut = int(np.flatnonzero(bbuf.trunc[:bbuf.n])[0]) if bbuf.trunc[:bbuf.n].any() else None
    boot_ok = None
    if cut_row is not None and idx_cut is not None:
        boot_ok = abs(float(bbuf.boot[idx_cut]) - cut_row["first_unkept_v"]) <= 1e-6

    adv_new, ret_new = variant(bbuf, "new", "new")
    adv_o0, ret_o0 = variant(bbuf, "old", "new")
    adv_on, ret_on = variant(bbuf, "old", "old")

    cut_gamma_v = float(GAMMA * bbuf.boot[idx_cut]) if idx_cut is not None else 0.0
    report = dict(
        batch=name, run_seed=run_seed, n=int(bbuf.n), budget=BUDGET,
        available=int(sum(len(f) for _, _, f in batch)),
        episodes=len(batch), seeds=seeds, unique_seeds=len(set(seeds)),
        sample_seconds=sample_seconds, hashes=hashes,
        env=dict(diff=int(cfg.get("diff", 13)), strict_keys=bool(cfg.get("strict_keys", True)),
                 obs_level=os.getenv("SIM_OBS_LEVEL", "0"), intel=cfg.get("intel")),
        sources=sources,
        trunc_positions=[int(i) for i in np.flatnonzero(bbuf.trunc[:bbuf.n])],
        done_positions=int(bbuf.d[:bbuf.n].sum()),
        budget_cut=cut_row, boot_matches_first_unkept=boot_ok,
        gamma_boot_at_cut=cut_gamma_v,
        nonzero_gamma_boot=bool(abs(cut_gamma_v) > 1e-6),
        battle_cap_kept=sum(1 for p in prov if p["cut"] == "battle_cap"),
        battle_cap_rows=[p["seed"] for p in prov if p["cut"] == "battle_cap"],
        cut_at_last_slot=(idx_cut == bbuf.n - 1) if idx_cut is not None else None,
        comparisons=[compare("NEW-OLD0", adv_new, adv_o0, idx_cut),
                     compare("NEW-OLDN", adv_new, adv_on, idx_cut),
                     compare("OLD0-OLDN", adv_o0, adv_on, idx_cut)],
        ret_comparisons=[compare("NEW-OLD0", ret_new, ret_o0, idx_cut)],
    )

    # Recursion check on the cut segment: diff(k steps back) == (gamma*lam)^k * gamma*boot
    rec = None
    if idx_cut is not None and cut_gamma_v:
        seg_start = 0
        for t in range(idx_cut - 1, -1, -1):
            if bbuf.d[t] > 0.5 or bbuf.trunc[t] > 0.5:
                seg_start = t + 1
                break
        worst = 0.0
        for k in range(idx_cut - seg_start + 1):
            expect = (GAMMA * LAM) ** k * cut_gamma_v
            got = float(adv_new[idx_cut - k] - adv_o0[idx_cut - k])
            worst = max(worst, abs(got - expect))
        rec = dict(segment_start=seg_start, length=idx_cut - seg_start + 1,
                   worst_abs_error=worst, ok=bool(worst <= 1e-5))
    report["recursion"] = rec

    # Soft fidelity check against the original batch rows (labelled as such, not a claim).
    orig = {int(r["seed"]): r for r in rows}
    same = dict(result=0, cut=0, decisions=0, battle_actions=0)
    for row, _, _ in batch:
        o = orig.get(int(row["seed"]))
        if not o:
            continue
        same["result"] += int(row["result"] == o["result"])
        same["cut"] += int((row.get("cut") or "") == (o.get("cut") or ""))
        same["decisions"] += int(row["decisions"] == o["decisions"])
        same["battle_actions"] += int(row.get("battle_actions") == o.get("battle_actions"))
    report["original_row_match"] = same

    np.savez_compressed(out / "buffer.npz", r=bbuf.r[:bbuf.n], v=bbuf.v[:bbuf.n],
                        d=bbuf.d[:bbuf.n], trunc=bbuf.trunc[:bbuf.n], boot=bbuf.boot[:bbuf.n],
                        adv_new=adv_new, adv_old0=adv_o0, adv_oldn=adv_on,
                        ret_new=ret_new, ret_old0=ret_o0, ret_oldn=ret_on)
    (out / "provenance.json").write_text(json.dumps(prov, ensure_ascii=False, indent=1), encoding="utf-8")
    (out / "config.json").write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
    (out / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    shutil.copy2(Path(__file__), out / "_sample_only_1400.py")
    return report


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--out", default="runs/_sample_only_1400")
    args = ap.parse_args()
    out_root = Path(args.out)
    out_root.mkdir(parents=True, exist_ok=False)
    reports = []
    with ExitStack() as stack:
        for name, seed in RUNS:
            rep = run_batch(stack, name, seed, args.workers, out_root)
            reports.append(rep)
            print(json.dumps({k: rep[k] for k in ("batch", "n", "available", "trunc_positions",
                                                  "cut_at_last_slot", "nonzero_gamma_boot",
                                                  "boot_matches_first_unkept", "battle_cap_kept",
                                                  "sample_seconds")}, ensure_ascii=False), flush=True)
    verdict = []
    for rep in reports:
        c = rep["comparisons"][0]
        ok = bool(rep["nonzero_gamma_boot"] and c["opposite_sign_steps"] > 0
                  and rep["boot_matches_first_unkept"])
        verdict.append(dict(batch=rep["batch"], awake=ok,
                            opposite=c["opposite_sign_steps"],
                            max_abs_at_cut=c["max_abs_at_cut"],
                            old0_eq_oldn=(rep["comparisons"][2]["max_abs_all"] == 0.0)))
    summary = dict(reports=[{k: r[k] for k in ("batch", "n", "available", "budget_cut",
                                               "trunc_positions", "boot_matches_first_unkept",
                                               "gamma_boot_at_cut", "nonzero_gamma_boot",
                                               "battle_cap_kept", "comparisons",
                                               "recursion", "original_row_match")}
                            for r in reports],
                   verdict=verdict,
                   both_awake=all(v["awake"] for v in verdict))
    (out_root / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")
    print("SAMPLE_ONLY_1400 " + json.dumps(verdict, ensure_ascii=False), flush=True)
    print("BOTH_AWAKE " + str(summary["both_awake"]), flush=True)


if __name__ == "__main__":
    main()
