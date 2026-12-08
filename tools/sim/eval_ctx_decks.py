# -*- coding: utf-8 -*-
"""判定「全观测策略产出的卡组对不对」—— 用强战斗求解器逐套评估固定题面胜率。

口径（店长 2026-12-08）：
  - 素材 = s28/s29 全观测 macro + 30% 随机探索采出的真实卡组快照；
  - 裁判 = 强战斗求解器（默认 v19/best，比 v18 更成熟），**不用**训练起点策略自评；
  - 判定 = 每套快照固定其 关卡/血量/遗物/完整卡实例(deck_cards 含附魔)，打 N 局看胜率；
  - 每评一套就增量写盘，便于边采边判、发现方向跑偏可早停。

用法：
  SIM_OBS_CTX=1 python eval_ctx_decks.py --decks runs/_pool_s29ctx_d0.json \
      --solver policy:runs/ppo_v19/best.pt --games 12 --port 8813 \
      --limit 60 --out runs/_ctx_verdict_d0.json
"""

import argparse
import json
import os
import random
import statistics

import revelator_score as rscore
import subprocess
import time

from env_client import EnvClient

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.expanduser("~/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe")


def listening(port):
    import socket
    try:
        s = socket.create_connection(("127.0.0.1", port), timeout=1)
        s.close()
        return True
    except OSError:
        return False


def ensure_env(port):
    if listening(port):
        print("复用端口 %d" % port, flush=True)
        return
    logp = os.path.join(SIM, "runs", "_env%d.log" % port)
    f = open(logp, "wb")
    subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                      "--script", "res://tools/sim/env_server.gd", "--port=%d" % port],
                     cwd=ROOT, stdout=f, stderr=f)
    t0 = time.time()
    while time.time() - t0 < 120:
        if listening(port):
            time.sleep(2)
            return
        time.sleep(2)
    raise RuntimeError("env 端口 %d 起不来" % port)


def make_solver(spec):
    from solver import load_solver
    return load_solver(spec, device="cpu", greedy=True)


## Boss 关血量损失的低权重：赢局 loss = 掉血% × 该系数；输/超时仍记满 100。
## 局外 AI 由此既能分清「赢没赢」，又能读到「赢这套 Boss 要耗多少血」。
BOSS_HP_WEIGHT = 0.25


def play_fixed(env, solver, snap, games, seed0):
    """固定一套快照的题面，强求解器打 games 局。
    Boss 关（店长 12-08）：损失主导是 lose 与超时，血量以低权重保留——
        win   -> loss = 掉血% × BOSS_HP_WEIGHT
        lose  -> loss = 100
        超时(跑满上限未 win) -> loss = 100
    普通/精英关沿用旧口径（全额掉血%）。启示者阶段1/2看损血是训练侧
    (combo_train.py --stage) 的特例，这里整局打启示者按 Boss 口径。"""
    wins, losses, steps = 0, [], []
    dmg_rec, phase_rec = [], []
    level = str(snap.get("level") or "")
    _kt = rscore.key_target(level)
    is_key_target = bool(_kt)
    is_boss = snap.get("tier") == "Boss"
    hp = int(snap.get("hp") or 70)
    max_hp = int(snap.get("max_hp") or hp)
    relics = [int(x) for x in (snap.get("relics") or [])]
    cards = snap.get("deck_cards") or None
    deck_ids = [int(x) for x in (snap.get("deck") or [])]
    diff = int(snap.get("difficulty") if snap.get("difficulty") is not None else 13)
    for k in range(games):
        kw = dict(level=level, seed=seed0 + k * 104729, hp=hp,
                  max_hp=max_hp, relics=relics, difficulty=diff)
        if cards:
            kw["deck_cards"] = cards
        elif deck_ids:
            kw["deck_ids"] = deck_ids
        solver.reset()
        obs = env.reset(**kw)
        if not obs.get("ok", True):
            losses.append(100.0)
            continue
        boss0 = rscore.boss_hp(obs, _kt[0])[0] if is_key_target else 0
        g = 0
        while not obs.get("done") and g < 400:
            g += 1
            a = solver.act(obs)
            if a is None:
                break
            obs = env.step(a)
        win = obs.get("result") == "胜利"
        wins += 1 if win else 0
        if is_key_target:
            # 关键敌人关（启示者/母舰/鸭子窑/恶魔鸭）：启示者阶段1/2 全额、阶段3 低权重，
            # 其余无阶段全额损血；本体伤害正梯度抵扣（加法，不会被 clamp 抹平）。
            cum = (hp - int(obs.get("hp", hp))) / max(1, max_hp) * 100.0
            if not win:
                cum = 100.0  # 输/超时基数记满，再扣本体伤害分
            loss, dmg, ph = rscore.episode_loss(cum, obs, boss0, win, target_id=_kt[0])
            losses.append(loss)
            dmg_rec.append(dmg)
            phase_rec.append(ph)
        elif is_boss:
            # 其他 Boss：赢局血量低权重保留，输/超时记满（血量多少都不算数）
            if win:
                losses.append((hp - int(obs.get("hp", hp))) / max(1, max_hp)
                              * 100.0 * BOSS_HP_WEIGHT)
            else:
                losses.append(100.0)
        else:
            losses.append((hp - int(obs.get("hp", hp))) / max(1, max_hp) * 100.0)
        steps.append(g)
    n = max(1, games)
    verdict = dict(win=wins / n, loss=statistics.mean(losses) if losses else 0.0,
                   steps=statistics.mean(steps) if steps else 0.0)
    if is_key_target and dmg_rec:
        verdict["boss_damage"] = statistics.mean(dmg_rec)
        verdict["phase"] = max(phase_rec)
    return verdict


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--decks", required=True)
    ap.add_argument("--solver", default="policy:runs/ppo_v19/best.pt")
    ap.add_argument("--games", type=int, default=12)
    ap.add_argument("--port", type=int, default=8813)
    ap.add_argument("--limit", type=int, default=0, help="最多评几套（0=全部）")
    ap.add_argument("--seed0", type=int, default=424242)
    ap.add_argument("--out", default="runs/_ctx_verdict.json")
    ap.add_argument("--resume", action="store_true",
                    help="跳过输出文件里已评过的索引，只补新增快照")
    args = ap.parse_args()

    d = json.load(open(args.decks, encoding="utf-8"))
    runs = d.get("runs") if isinstance(d, dict) else d
    runs = list(runs or [])
    if args.limit > 0:
        runs = runs[:args.limit]
    print("素材 %d 套；裁判 %s；每套 %d 局" % (len(runs), args.solver, args.games), flush=True)

    ensure_env(args.port)
    env = EnvClient(port=args.port)
    solver = make_solver(args.solver)
    have = {str(l.get("name")) for l in env.levels()}
    results = []
    done = set()
    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    if args.resume and os.path.exists(args.out):
        try:
            old = json.load(open(args.out, encoding="utf-8")).get("results") or []
            results = list(old)
            done = {int(r["i"]) for r in results}
            print("续跑：已评 %d 套，跳过" % len(done), flush=True)
        except Exception as ex:
            print("续跑读取失败，从头评：%s" % ex, flush=True)
            results, done = [], set()

    def dump(final=False):
        by = {}
        for r in results:
            by.setdefault(r["tier"], []).append(r["verdict"]["win"])
        summary = {t: round(sum(v) / len(v), 3) for t, v in by.items() if v}
        json.dump({"meta": {"decks": args.decks, "solver": args.solver,
                            "games": args.games, "ctx": os.environ.get("SIM_OBS_CTX", "0"),
                            "n": len(results), "summary_by_tier": summary},
                   "results": results},
                  open(args.out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
        if final:
            print("DONE → %s（%d 套）" % (args.out, len(results)), flush=True)

    for i, snap in enumerate(runs):
        if i in done:
            continue
        lv = str(snap.get("level") or "")
        if lv not in have:
            print("  [%d] 跳过（关卡不在环境）: %s" % (i, lv), flush=True)
            continue
        t0 = time.perf_counter()
        v = play_fixed(env, solver, snap, args.games, args.seed0 + i * 7919)
        results.append({"i": i, "level": lv, "tier": snap.get("tier"),
                        "deck_n": len(snap.get("deck") or []),
                        "hp": int(snap.get("hp") or 0),
                        "relics": snap.get("relics") or [],
                        "verdict": v, "secs": round(time.perf_counter() - t0, 1)})
        print("  [%d] %-14s %-8s 胜率 %.0f%% 掉血 %.0f%% %.1fs"
              % (i, lv[:14], str(snap.get("tier"))[:8],
                 100 * v["win"], v["loss"], time.perf_counter() - t0), flush=True)
        dump()
    dump(final=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
