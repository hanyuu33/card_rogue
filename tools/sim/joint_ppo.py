"""Fine-tune both policies on complete difficulty-0 runs. Run from tools/sim.

SIM_OBS_CTX=1 python joint_ppo.py --out runs/joint_example --godot <Godot.exe>
Use --iters 0 with a fresh output directory for a paired-seed evaluation.
"""

import argparse
from collections import Counter, namedtuple
from concurrent.futures import ProcessPoolExecutor
from contextlib import ExitStack, contextmanager
from functools import partial
import json
import math
import multiprocessing
import os
from pathlib import Path
import random
import socket
import subprocess
import time
from types import SimpleNamespace

import numpy as np
import torch

import _eval016_trace as eval_trace
import macro_ppo as macro
import intel
from macro_encode import deck_power as deck_power_of_run, IDX_OPT_DAGGER
import train_ppo as combat
from run_env_client import RunEnvClient, wait_port
from solver import PolicySolver


MAX_DECISIONS = 220
MAX_BATTLE = 400
card_power_weight = 0.0   # 抓卡战力塑形权重，worker 初始化时按 --card-power 覆盖
rand_prob = 0.0           # 局外盲抓概率（店长 12-08 口径 0.3），随机步不进 buffer
deck_phi_beta = 0.0
freeze_battle = False
use_macro_spans = False
l1_survival = False
l1_deck_supervision = False
macro_temperature = 1.0
# 店长 12-10 密集中间奖励（默认全 0 = 旧行为；worker 初始化时按参数覆盖）：
alive_step_reward = 0.0   # 战斗里每活过一回合给的分
alive_survive_only = False  # 只给打赢下来的战斗回合发分；死掉的战斗不发
layer_bonus = 0.0         # 进二/三层时额外给的分（环境侧已有 R_LAYER_STEP=15）
boss_hit_reward = 0.0     # 对三层 Boss（启示者）每造成 1% 敌方最大血量伤害给的分
# 店长 12-10「一层开局不裸」起步包（0 = 裸初始卡组，旧行为）：
starter_cards = 0         # 开局直接抓 N 次战斗奖励三选一（走真实 queue_card_reward）
starter_events = 0        # 开局给 N 次事件等价收益（不厚卡组形态）
starter_fatigue = 0       # 开局额外塞 N 张疲惫 9149（用于 5 张 + 疲惫 的厚卡组版）
l2_course = False         # 二层课程：固定 D13 实战构筑直接落二层（与起步包互斥）
l2_course_keys = 0        # 二层课程起点预设信物件数：0=空；2=预置6061/6062只差匕首6063，验证买1件过层
# 店长 12-11 凌晨：信物增量给分（训练侧塑形，不改游戏/strict-keys）。
# 探针实证：90~110 金进店、匕首 75 金摆在桌上，策略 12/12 次都买了 70 金的 +5 上限，
# 因为上限有即时环境分而信物只在 strict-keys 终局才有用。给中间信号让局外学会买。
key_reward = 0.0          # 每新增 1 件信物给的分（0 = 关闭）
shop_force_explore = False  # 只在训练时的商店场景强制选择匕首示范动作
demo_loss_weight = 0.0     # 匕首示范监督损失权重（0=关闭监督更新）
GAE_GAMMA = 0.998         # 与 train_batch 的 compute_gae 同值，随机步回报折现用
ROOT = Path(__file__).resolve().parents[2]
DEVICE = "cpu"            # 全局 device：主进程与 spawn worker 各自按 --device 设定（店长 12-10 GPU 改造）
# 正式 eval_016 同局事件留存（默认关闭；仅 --trace-016-plan 显式开启时使用）。
_TRACE_CTX = None          # worker 内当前被跟踪的 eval 回合上下文（含 expected / artifacts）
_TRACE_IDENTITIES = {}     # worker 内实际加载并绑定过身份的权重（role -> {path, sha256}）
_TRACE_INTEL = None        # worker 初始化时绑定的 intel 评估器身份
# 12-18 第 22 轮 c：starter-v1 逐局起手隔离（纯 Python，默认关闭，--starter-v1-arm 显式开启）。
STARTER_V1_VERSION = "starter-v1"
STARTER_V1_SEED = 120912
STARTER_V1_ROUNDS = 16
STARTER_V1_EPISODES = 12
STARTER_V1_EVAL_EVERY = 6
STARTER_V1_EVAL_GAMES = 24
STARTER_V1_WORKERS = 1
STARTER_V1_DIFF = 13
STARTER_V1_STARTER = (5, 0, 0, False, 0)
STARTER_V1_ARMS = ("A", "B")
STARTER_V1_PURPOSES = ("train", "eval_normal", "eval_traced")
STARTER_V1_EVAL_ROUNDS = (0, 6, 12, 16)
FROZEN_EVAL_PANELS = 3
FROZEN_EVAL_GAMES = 96
StarterContext = namedtuple(
    "StarterContext",
    "version arm purpose iteration train_seed eval_seed panel diff seeds counts paths snapshot")


@contextmanager
def training_slot(workers):
    """Serialize memory-intensive Windows worker pools, including external launchers."""
    if os.name != "nt" or workers < 4:
        yield
        return
    import ctypes
    from ctypes import wintypes
    api = ctypes.WinDLL("kernel32", use_last_error=True)
    create = api.CreateMutexW
    create.argtypes = [ctypes.c_void_p, wintypes.BOOL, wintypes.LPCWSTR]
    create.restype = wintypes.HANDLE
    wait = api.WaitForSingleObject
    wait.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    wait.restype = wintypes.DWORD
    api.ReleaseMutex.argtypes = api.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = create(None, False, r"Local\card_rogue_joint_ppo_worker_pool")
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        result = wait(handle, 0)
        if result == 258:  # WAIT_TIMEOUT
            print("Waiting for the active card_rogue training pool.", flush=True)
            result = wait(handle, 0xffffffff)
        if result not in (0, 128):  # acquired, or previous owner exited abnormally
            raise ctypes.WinError(ctypes.get_last_error())
        try:
            yield
        finally:
            api.ReleaseMutex(handle)
    finally:
        api.CloseHandle(handle)


def start_envs(stack, godot, directory, count, strict_keys=False, *, single_battle=False):
    # Use private ephemeral ports. Only stop processes created by this call.
    ports = None if single_battle else multiprocessing.get_context("spawn").Queue()
    for i in range(count):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        log_name = "env_deck_aux.log" if single_battle else f"env_{i}.log"
        log = stack.enter_context((directory / log_name).open("wb"))
        script = "env_server.gd" if single_battle else "run_env.gd"
        cmd = [godot, "--headless", "--path", str(ROOT), "--script",
               f"res://tools/sim/{script}", f"--port={port}"]
        if strict_keys and not single_battle:
            cmd.append("--strict-keys")
        process = subprocess.Popen(
            cmd, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        stack.callback(stop_env, process)
        if single_battle:
            return port
        ports.put(port)
    return ports


def stop_env(process):
    if process.poll() is None:
        process.terminate()
        process.wait(timeout=15)


def init_worker(ports, guard, card_power_w=0.0, rand_p=0.0, intel_path=None, device="cpu",
                phi_beta=0.0, frozen=False, temperature=1.0, macro_spans=False, survival=False,
                alive_reward=0.0, alive_survive=False, layer_b=0.0, boss_hit=0.0,
                start_cards=0, start_events=0, start_fatigue=0, deck_teacher=False,
                course_l2=False, key_rew=0.0, shop_explore=False, course_l2_keys=0, trace_init=None):
    global env, loaded, guard_enabled, card_power_weight, rand_prob, DEVICE, deck_phi_beta, freeze_battle
    global macro_temperature, use_macro_spans, l1_survival
    global alive_step_reward, alive_survive_only, layer_bonus, boss_hit_reward
    global starter_cards, starter_events, starter_fatigue, l2_course, key_reward
    global shop_force_explore, l1_deck_supervision, l2_course_keys
    global _TRACE_IDENTITIES, _TRACE_INTEL
    l2_course = bool(course_l2)
    l2_course_keys = int(course_l2_keys)
    key_reward = float(key_rew)
    shop_force_explore = bool(shop_explore)
    l1_deck_supervision = deck_teacher
    starter_cards = int(start_cards)
    starter_events = int(start_events)
    starter_fatigue = int(start_fatigue)
    l1_survival = survival
    use_macro_spans = macro_spans
    alive_step_reward = float(alive_reward)
    alive_survive_only = bool(alive_survive)
    layer_bonus = float(layer_b)
    boss_hit_reward = float(boss_hit)
    torch.set_num_threads(1)
    port = ports.get(timeout=30)
    wait_port(port)
    env = RunEnvClient(port=port, timeout=40)
    loaded = None
    guard_enabled = guard
    card_power_weight = float(card_power_w)
    rand_prob = float(rand_p)
    deck_phi_beta, freeze_battle = phi_beta, frozen
    macro_temperature = temperature
    DEVICE = device
    _TRACE_IDENTITIES = {}
    _TRACE_INTEL = None
    if trace_init and not intel_path:
        raise RuntimeError("trace_016 requires --intel")
    if intel_path:
        if trace_init:
            before = eval_trace.bind_artifact(intel_path, "intel")
            intel.init(intel_path)
            after = eval_trace.bind_artifact(intel_path, "intel")
            if before != after:
                raise RuntimeError(f"intel artifact changed during load: {intel_path}")
            eval_trace.check_expected(trace_init.get("expected") or {}, "intel", after)
            _TRACE_INTEL = after
        else:
            intel.init(intel_path)


def load_route(path, hidden=None, progress_aux=False, elite_l1_bias=None):
    """加载局外权重；hidden 由存档自带或参数指定，扩容时走 expand_warm_start。

    旧存档（s2/s3）没有 hidden 字段 → 默认 128；新存档写入 hidden 后，
    指定更大的 hidden 即可把网络扩容并把旧权重搬到左上角。
    intel_dim 由存档自带或环境变量决定：输入扩列同样走 expand_warm_start
    （新列置 0，与 hidden 扩容一起一步到位，第一步输出与旧网络等价）。
    """
    st = torch.load(path, map_location="cpu", weights_only=False)
    h = int(hidden if hidden is not None else st.get("hidden", 128))
    idim = int(getattr(intel, "INTEL_DIM", 0))
    has_progress = 'progress.weight' in st['model']
    # 店长 12-10：一层精英先验，默认 0=不启用；给定值则为可学习参数的初值。
    net = macro.MacroPolicy(hidden=h, intel_dim=idim, progress_aux=progress_aux or has_progress,
                            elite_l1_bias=0.0 if elite_l1_bias is None else elite_l1_bias)
    old_idim = int(st.get("intel_dim", 0))
    # R1036：选项输入维也可能变（OPT_DIM 158→159：二选一多一维 `take_key`）。
    # `load_state_dict` 即使 strict=False 也不接受 shape 不同的张量，所以这里必须先看
    # 选项塔第一层的输入宽 —— 只有 three 一个参数受影响，其余层都能整份照搬。
    opt_same = True
    if 'o.0.weight' in st['model']:
        opt_same = int(st['model']['o.0.weight'].shape[1]) == int(macro.OPT_DIM)
    if h == int(st.get("hidden", 128)) and idim == old_idim and opt_same:
        state = dict(st['model'])
        if progress_aux and not has_progress:
            state.update({f'progress.{k}': v for k, v in net.progress.state_dict().items()})
        # 老 checkpoint 没有 elite_l1_bias 这个 key：strict=False 跳过，保留上面设的初值。
        net.load_state_dict(state, strict=False)
    else:
        macro.expand_warm_start(net, st["model"])
    return net


def _load_bound(role, path, loader, expected):
    """Bind path+SHA256 before and after an actual load; reject drift or plan mismatch."""
    before = eval_trace.bind_artifact(path, role)
    result = loader(path)
    after = eval_trace.bind_artifact(path, role)
    if before != after:
        raise RuntimeError(f"{role} artifact changed during load: {path}")
    eval_trace.check_expected(expected, role, after)
    return result, after


def _load_traced(paths):
    """Traced eval_016 weight loading: no filename-only cache, no post-hoc cache identity."""
    global loaded, route, fighter, _TRACE_IDENTITIES
    ctx = _TRACE_CTX or {}
    expected = ctx.get("expected") or {}
    identities = {}
    current = eval_trace.bind_artifact(paths[0], "macro")
    cached = _TRACE_IDENTITIES.get("macro")
    if loaded is not None and paths[0] == loaded[0] and route is not None and cached is not None:
        if cached != current:
            raise RuntimeError(f"macro artifact drift: {paths[0]}")
        eval_trace.check_expected(expected, "macro", current)
        identities["macro"] = current
    else:
        route, identities["macro"] = _load_bound(
            "macro", paths[0], lambda p: load_route(p).eval().to(DEVICE), expected)
    if paths[1] == "auto":
        raise RuntimeError("trace_016 requires a learned battle checkpoint")
    current = eval_trace.bind_artifact(paths[1], "battle")
    cached = _TRACE_IDENTITIES.get("battle")
    if loaded is not None and paths[1] == loaded[1] and fighter is not None and cached is not None:
        if cached != current:
            raise RuntimeError(f"battle artifact drift: {paths[1]}")
        eval_trace.check_expected(expected, "battle", current)
        identities["battle"] = current
    else:
        fighter, identities["battle"] = _load_bound(
            "battle", paths[1], lambda p: PolicySolver(p, device=DEVICE).model, expected)
    loaded = paths
    if _TRACE_INTEL is None:
        raise RuntimeError("intel artifact identity unknown for traced eval_016")
    intel_now = eval_trace.bind_artifact(_TRACE_INTEL["path"], "intel")
    if intel_now != _TRACE_INTEL:
        raise RuntimeError("intel artifact drift since worker init")
    eval_trace.check_expected(expected, "intel", intel_now)
    identities["intel"] = intel_now
    _TRACE_IDENTITIES = identities
    ctx["artifacts"] = identities


class BattleGuard:
    """Retry a different legal action after a no-op or repeated empty turns."""

    def __init__(self):
        self.rejected = set()
        self.passes = 0
        self.interventions = 0

    def filter(self, actions):
        blocked = self.rejected.copy()
        if self.passes >= 2:
            blocked.add(actions.index_of(["end", 0, 0]))
        blocked.intersection_update(actions.idx2act)
        if blocked and len(blocked) < len(actions):
            actions.mask[list(blocked)] = False
            self.interventions += 1

    def observe(self, obs, nxt, index, action):
        if nxt["scene"] != "battle" or nxt["run"]["n_battles"] > obs["run"]["n_battles"]:
            self.rejected.clear()
            self.passes = 0
            return
        b, after = obs["battle"], nxt["battle"]
        if b["sig"] == after["sig"] and b["actions"] == after["actions"]:
            self.rejected.add(index)
            return
        self.rejected.clear()
        if action[0] == "end" and b["hp"] == after["hp"] and b["hp_opp"] == after["hp_opp"]:
            self.passes += 1
        else:
            self.passes = 0


def battle_step(obs, train, records, guard):
    b = obs["battle"]
    actions = combat.ActionMap(b)
    if not len(actions):
        raise RuntimeError(f"No encodable action: {b.get('actions')}")
    if guard_enabled:
        guard.filter(actions)
    state = combat.encode_state(b)
    index, lp, value = combat.act(fighter, state, actions.mask, DEVICE, greedy=not train)
    action = actions.action_of(index)
    nxt = env.bstep(action)
    if guard_enabled:
        guard.observe(obs, nxt, index, action)
    if train:
        before, after = obs["run"], nxt["run"]
        ended = after["n_battles"] > before["n_battles"]
        if ended:
            # The post-win heal belongs to the run. Use the room ledger for combat.
            kind = obs["battle_info"]["node"]
            previous = before["by_type"].get(kind, {}).get("loss", 0)
            hp = obs["battle_info"]["hp0"] - (after["by_type"][kind]["loss"] - previous)
        else:
            hp = nxt["battle"]["hp"]
        reward = 4.0 * (hp - b["hp"]) / max(1, obs["battle_info"]["max0"]) - 0.006
        if ended:
            reward += 3.0 if after["n_won"] > before["n_won"] else -3.0
        records.append((state, actions.mask, index, lp, value, reward, ended))
    return nxt


def _require_starter(ok, message):
    if not ok:
        raise ValueError(message)


def _freeze_snapshot(snapshot):
    if snapshot is None:
        return None
    _require_starter(isinstance(snapshot, dict) and set(snapshot) == {"macro", "battle", "intel"},
                     "starter snapshot must bind exactly macro/battle/intel")
    out = []
    for role in ("battle", "intel", "macro"):
        item = snapshot[role]
        _require_starter(isinstance(item, dict) and set(item) == {"path", "sha256"}
                         and isinstance(item["path"], str) and bool(item["path"])
                         and isinstance(item["sha256"], str) and len(item["sha256"]) == 64
                         and all(c in "0123456789abcdef" for c in item["sha256"]),
                         f"starter snapshot role {role} must bind path and lowercase sha256")
        out.append((role, item["path"], item["sha256"]))
    return tuple(out)


def _thaw_snapshot(snapshot):
    if snapshot is None:
        return None
    return {role: {"path": path, "sha256": sha} for role, path, sha in snapshot}


def starter_round_counts(arm, iteration):
    """Ordered per-episode starter_cards for one training round (1..16). A=5; B=6x3+6x7 shuffled."""
    _require_starter(arm in STARTER_V1_ARMS, f"starter arm must be A or B: {arm!r}")
    _require_starter(type(iteration) is int and 1 <= iteration <= STARTER_V1_ROUNDS,
                     f"starter round must be int 1..{STARTER_V1_ROUNDS}: {iteration!r}")
    if arm == "A":
        return [5] * STARTER_V1_EPISODES
    counts = [3] * 6 + [7] * 6
    random.Random(f"starter-v1/{STARTER_V1_SEED}/{iteration}").shuffle(counts)
    return counts


def starter_v1_schedule(seed=STARTER_V1_SEED, eval_seed=55000, iters=STARTER_V1_ROUNDS,
                        episodes=STARTER_V1_EPISODES, games=STARTER_V1_EVAL_GAMES):
    """Frozen RNG streams for starter-v1: identical formulas to run_training 1130-1133."""
    rng = random.Random(eval_seed)
    validation = [rng.randint(1, 10 ** 9) for _ in range(games)]
    train_seeds = random.Random(seed).sample(range(10 ** 9 + 1, 2 * 10 ** 9), iters * episodes)
    b_rounds = {it: starter_round_counts("B", it) for it in range(1, iters + 1)}
    return {"validation": validation, "train_seeds": train_seeds, "b_rounds": b_rounds}


def validate_starter_context(ctx):
    _require_starter(type(ctx) is StarterContext, "starter context must be a StarterContext")
    _require_starter(ctx.version == STARTER_V1_VERSION, f"starter context version: {ctx.version!r}")
    _require_starter(ctx.arm in STARTER_V1_ARMS, f"starter context arm: {ctx.arm!r}")
    _require_starter(ctx.purpose in STARTER_V1_PURPOSES, f"starter context purpose: {ctx.purpose!r}")
    _require_starter(type(ctx.train_seed) is int and ctx.train_seed == STARTER_V1_SEED,
                     f"starter train_seed must be {STARTER_V1_SEED}")
    _require_starter(type(ctx.eval_seed) is int and ctx.eval_seed > 0,
                     "starter eval_seed must be a positive int")
    _require_starter(type(ctx.diff) is int and ctx.diff == STARTER_V1_DIFF,
                     f"starter diff must be {STARTER_V1_DIFF}")
    iteration = ctx.iteration
    _require_starter(type(iteration) is int, "starter iteration must be int")
    if ctx.purpose == "train":
        _require_starter(1 <= iteration <= STARTER_V1_ROUNDS, "starter train round must be 1..16")
        want_len = STARTER_V1_EPISODES
        _require_starter(ctx.panel is None, "starter train context has no panel")
        _require_starter(ctx.snapshot is None, "starter train context has no snapshot")
    elif ctx.purpose == "eval_normal":
        _require_starter(iteration in STARTER_V1_EVAL_ROUNDS, "starter eval_normal round must be 0/6/12/16")
        want_len = STARTER_V1_EVAL_GAMES
        _require_starter(ctx.panel is None, "starter eval_normal context has no panel")
        _require_starter(ctx.snapshot is None, "starter eval_normal context has no snapshot")
    else:
        _require_starter(iteration == 16, "starter eval_traced iteration must be 16")
        want_len = FROZEN_EVAL_GAMES
        _require_starter(type(ctx.panel) is int and ctx.panel > 0 and ctx.panel == ctx.eval_seed,
                         "starter eval_traced panel must equal eval_seed")
        _require_starter(ctx.snapshot is not None, "starter eval_traced context needs a snapshot")
    seeds = ctx.seeds
    _require_starter(isinstance(seeds, tuple) and len(seeds) == want_len,
                     f"starter seeds must be a tuple of {want_len}")
    _require_starter(all(type(s) is int and s > 0 for s in seeds), "starter seeds must be positive ints")
    _require_starter(len(set(seeds)) == len(seeds), "starter seeds must be unique")
    counts = ctx.counts
    _require_starter(isinstance(counts, tuple) and len(counts) == want_len,
                     f"starter counts must be a tuple of {want_len}")
    _require_starter(all(type(c) is int and c in (3, 5, 7) for c in counts),
                     "starter counts must be 3/5/7 ints")
    if ctx.purpose == "train":
        _require_starter(list(counts) == starter_round_counts(ctx.arm, iteration),
                         "starter train counts do not match the arm/round assignment")
    else:
        _require_starter(all(c == 5 for c in counts), "starter eval counts must all be 5")
    paths = ctx.paths
    _require_starter(isinstance(paths, tuple) and len(paths) == 2
                     and all(isinstance(p, str) and p for p in paths),
                     "starter paths must be two strings")
    if ctx.purpose == "eval_traced":
        snap = _thaw_snapshot(ctx.snapshot)
        _require_starter(snap["macro"]["path"] == paths[0] and snap["battle"]["path"] == paths[1],
                         "starter traced paths must equal the frozen snapshot paths")
    return ctx


def make_starter_context(purpose, arm, paths, iteration, seeds, counts, *, train_seed=STARTER_V1_SEED,
                         eval_seed=55000, panel=None, snapshot=None):
    """Build an immutable per-batch context (arm/panel/seed order/snapshot identity)."""
    ctx = StarterContext(version=STARTER_V1_VERSION, arm=arm, purpose=purpose, iteration=iteration,
                         train_seed=train_seed, eval_seed=eval_seed, panel=panel, diff=STARTER_V1_DIFF,
                         seeds=tuple(seeds), counts=tuple(counts),
                         paths=(str(paths[0]), str(paths[1])), snapshot=_freeze_snapshot(snapshot))
    return validate_starter_context(ctx)


def build_starter_jobs(ctx):
    """Production constructor: ordered 8-tuples (paths, seed, train, diff, purpose, iteration, index, count)."""
    validate_starter_context(ctx)
    train = ctx.purpose == "train"
    return [(ctx.paths, seed, train, ctx.diff, ctx.purpose, ctx.iteration, index, count)
            for index, (seed, count) in enumerate(zip(ctx.seeds, ctx.counts))]


def validate_starter_batch(jobs, ctx, *, it=None, recorder=None):
    """Whole-batch check before map: length, uniqueness, order, per-item binding and recorder binding."""
    validate_starter_context(ctx)
    jobs = list(jobs)
    expected = build_starter_jobs(ctx)
    _require_starter(len(jobs) == len(expected),
                     f"starter batch length mismatch: {len(jobs)} != {len(expected)}")
    for pos, job in enumerate(jobs):
        _require_starter(isinstance(job, tuple) and len(job) == 8,
                         f"starter batch item {pos} must be an 8-tuple")
        _require_starter(job == expected[pos],
                         f"starter batch item {pos} does not match the context binding")
    if len({job[1] for job in jobs}) != len(jobs):
        raise ValueError("starter batch seeds are not unique")
    _require_starter([job[6] for job in jobs] == list(range(len(jobs))),
                     "starter batch index order must be 0..count-1")
    if it is not None:
        _require_starter(type(it) is int and it == ctx.iteration,
                         f"starter batch iteration mismatch: it={it!r} ctx={ctx.iteration}")
    if ctx.purpose == "train":
        _require_starter(recorder is None, "starter train batch cannot carry a trace recorder")
    elif ctx.purpose == "eval_normal":
        _require_starter(recorder is None, "starter eval_normal batch cannot carry a trace recorder")
    else:
        _require_starter(recorder is not None, "starter eval_traced batch requires a trace recorder")
        plan = getattr(recorder, "plan", None)
        _require_starter(isinstance(plan, dict), "starter traced batch recorder has no plan")
        _require_starter(plan.get("arm") == ctx.arm,
                         f"recorder plan arm {plan.get('arm')!r} != context arm {ctx.arm!r}")
        _require_starter(plan.get("panel") == ctx.panel,
                         f"recorder plan panel {plan.get('panel')!r} != context panel {ctx.panel!r}")
        _require_starter(plan.get("iteration") == 16, "recorder plan iteration must be 16")
        _require_starter(list(plan.get("ordered_map_seeds") or []) == list(ctx.seeds),
                         "recorder plan ordered_map_seeds must equal the context seed order")
        _require_starter(plan.get("starter") == {"cards": 5, "events": 0, "fatigue": 0,
                                                 "l2_course": False, "l2_course_keys": 0},
                         "recorder plan starter must be locked to 5/0/0/False/0")
        expected = getattr(recorder, "expected", None)
        _require_starter(expected == _thaw_snapshot(ctx.snapshot),
                         "recorder expected artifacts must equal the context snapshot identity")
    return jobs


def decode_job(job, ctx=None):
    """Decode a legacy 4-tuple (ctx must be None) or an extended 8-tuple bound to an explicit context."""
    _require_starter(isinstance(job, (tuple, list)), f"job must be a tuple, got {type(job).__name__}")
    job = tuple(job)
    if len(job) == 4:
        _require_starter(ctx is None, "starter-v1 context rejects legacy 4-tuple jobs")
        paths, seed, train, diff = job
        return {"legacy": True, "paths": paths, "seed": seed, "train": train, "diff": diff,
                "purpose": None, "iteration": None, "index": None, "count": None, "starter": None}
    if len(job) != 8:
        raise ValueError(f"job must be a 4-tuple (legacy) or an 8-tuple (starter-v1): len={len(job)}")
    if ctx is None:
        raise ValueError("extended 8-tuple job requires an explicit starter-v1 context")
    validate_starter_context(ctx)
    paths, seed, train, diff, purpose, iteration, index, count = job
    _require_starter(type(purpose) is str and purpose in STARTER_V1_PURPOSES,
                     f"starter job purpose invalid: {purpose!r}")
    _require_starter(type(train) is bool, f"starter job train flag must be bool, got {type(train).__name__}")
    for name, value in (("seed", seed), ("diff", diff), ("iteration", iteration),
                        ("index", index), ("count", count)):
        _require_starter(type(value) is int,
                         f"starter job {name} must be a strict int, got {type(value).__name__}")
    _require_starter(isinstance(paths, (tuple, list)) and len(paths) == 2
                     and all(isinstance(p, str) and p for p in paths),
                     "starter job paths must be two nonempty strings")
    _require_starter(tuple(paths) == ctx.paths, "starter job paths do not match the context")
    _require_starter(purpose == ctx.purpose, f"starter job purpose {purpose!r} != context {ctx.purpose!r}")
    _require_starter(train is (purpose == "train"), "starter job train flag does not match purpose")
    _require_starter(diff == ctx.diff and iteration == ctx.iteration,
                     "starter job diff/iteration do not match the context")
    _require_starter(0 <= index < len(ctx.seeds), f"starter job index out of range: {index}")
    _require_starter(seed == ctx.seeds[index] and count == ctx.counts[index],
                     f"starter job seed/count mismatch at index {index}: {seed}/{count}")
    return {"legacy": False, "paths": tuple(paths), "seed": seed, "train": train, "diff": diff,
            "purpose": purpose, "iteration": iteration, "index": index, "count": count,
            "starter": (count, 0, 0, False, 0)}


def dispatch_starter_batch(pool, ctx, *, it=None, recorder=None):
    """Production dispatch for starter-v1 batches: construct -> validate whole batch -> map."""
    validate_starter_context(ctx)
    jobs = build_starter_jobs(ctx)
    validate_starter_batch(jobs, ctx, it=it, recorder=recorder)
    if ctx.purpose == "train":
        return list(pool.map(partial(episode, starter_ctx=ctx), jobs))
    return eval_batch(pool, jobs, ctx.iteration if it is None else it, recorder, starter_ctx=ctx)


def validate_starter_v1_cli(args, error):
    """Single-variable gate for --starter-v1-arm; called before training_slot and again in run_training."""
    arm = getattr(args, "starter_v1_arm", None)
    if arm is None:
        return
    checks = [
        (arm in STARTER_V1_ARMS, "--starter-v1-arm must be A or B"),
        (type(args.seed) is int and args.seed == STARTER_V1_SEED, f"--seed must be {STARTER_V1_SEED}"),
        (args.iters == STARTER_V1_ROUNDS, f"--iters must be {STARTER_V1_ROUNDS}"),
        (args.episodes == STARTER_V1_EPISODES, f"--episodes must be {STARTER_V1_EPISODES}"),
        (args.eval_every == STARTER_V1_EVAL_EVERY, f"--eval-every must be {STARTER_V1_EVAL_EVERY}"),
        (args.games == STARTER_V1_EVAL_GAMES, f"--games must be {STARTER_V1_EVAL_GAMES}"),
        (args.workers == STARTER_V1_WORKERS, f"--workers must be {STARTER_V1_WORKERS}"),
        (args.diff == STARTER_V1_DIFF, f"--diff must be {STARTER_V1_DIFF}"),
        (args.strict_keys is True, "--strict-keys required"),
        (os.getenv("SIM_OBS_CTX") == "1" and os.getenv("SIM_INTEL") == "1",
         "SIM_OBS_CTX=1 and SIM_INTEL=1 required"),
        (bool(args.intel), "--intel required"),
        (args.battle != "auto", "a learned --battle checkpoint is required"),
        (not args.freeze_macro and not args.freeze_battle, "both models must stay updatable"),
        ((args.starter_cards, args.starter_events, args.starter_fatigue) == (5, 0, 0),
         "starter flags must be locked to 5/0/0"),
        (not args.l2_course and args.l2_course_keys == 0, "course/key presets must stay off"),
        (not args.paired_survival, "--paired-survival is rejected"),
        (not args.l1_frontier and not args.fail_curriculum and not args.curriculum,
         "seed/curriculum replay flags are rejected"),
        (not args.battle_deck_aux and args.battle_step_budget == 0,
         "single-battle auxiliary flags are rejected"),
        (getattr(args, "trace_016_plan", None) is None, "in-training --trace-016-plan is rejected"),
        (not args.l1_deck_teacher and not args.l1_survival and not args.fatal_map_credit,
         "extra training shaping flags are rejected"),
        (not args.shop_force_explore and args.demo_loss_weight == 0,
         "demo supervision flags are rejected"),
    ]
    for ok, message in checks:
        if not ok:
            error(f"--starter-v1-arm {arm}: {message}")


@torch.no_grad()
def episode(job, fork=None, starter_ctx=None):
    global loaded, route, fighter, _TRACE_IDENTITIES
    decoded = decode_job(job, starter_ctx)
    paths, seed, train, diff = decoded["paths"], decoded["seed"], decoded["train"], decoded["diff"]
    if _TRACE_CTX is not None:
        _load_traced(paths)
    else:
        if loaded is None or paths[0] != loaded[0]:
            route = load_route(paths[0]).eval().to(DEVICE)
            _TRACE_IDENTITIES.pop("macro", None)
        if loaded is None or paths[1] != loaded[1]:
            fighter = (PolicySolver(paths[1], device=DEVICE).model
                       if paths[1] != "auto" else None)
            _TRACE_IDENTITIES.pop("battle", None)
        loaded = paths
    torch.manual_seed(seed)
    rnd = random.Random(seed ^ 0x5EED)   # 盲抓专用，与 torch 采样独立、按 seed 可复现
    if decoded["legacy"]:
        obs = env.reset(difficulty=diff, seed=seed, battle="ext" if fighter else "auto",
                        starter_cards=starter_cards, starter_events=starter_events,
                        starter_fatigue=starter_fatigue, l2_course=l2_course,
                        l2_course_keys=l2_course_keys)
    else:
        _count, _events, _fatigue, _course, _course_keys = decoded["starter"]
        obs = env.reset(difficulty=diff, seed=seed, battle="ext" if fighter else "auto",
                        starter_cards=_count, starter_events=_events,
                        starter_fatigue=_fatigue, l2_course=_course,
                        l2_course_keys=_course_keys)
    route_data, fights = [], []
    guard = BattleGuard()
    decisions = 0
    cut = ""
    shape = train and deck_phi_beta > 0
    # Both frozen-battle arms use the same macro time axis, including blind decisions.
    fold_spans = train and (shape or freeze_battle or use_macro_spans)
    phi = intel.deck_potential(tuple(sorted(obs['run']['deck_ids']))) if shape else 0.0
    spans = []
    shape_delta = Counter()
    policy_samples = {}
    deck_pairs = []
    demo_labels = []
    pending_demo_reward = 0.0
    fatal_choices = []
    battle_actions = 0
    layer3_boss_loss = None
    initial_layer = int(obs["run"]["layer"])   # 店长12-10 层突破奖励的起点层
    carry = 1.0          # 盲抓步的回报折现因子，累进最近一条 AI 步
    last_ai = -1         # route_data 里最近一条 AI 步的下标
    while not obs["done"] and decisions < MAX_DECISIONS:
        g = macro.encode_global(obs)
        if intel.INTEL_ON:
            # 战力情报拼到 g 后面：画像(11关胜率/掉血)+长远(3档相似度)。
            # 作为观测特征交给局外网络自己组合，不写死成奖励公式（情报官原则）。
            g = np.concatenate([g, intel.encode(obs.get("run") or {})]).astype(np.float32)
        mat, n = macro.encode_options(obs)
        if not n:
            cut = "no_options"
            break
        opts, mask = macro.pad_opts(mat, n)
        # 店长 12-08 口径：训练时 rand_prob 概率纯随机选合法选项保多样性，
        # 该步不写 buffer / 不产生梯度；评估（train=False）永远贪心。
        is_rand = train and rand_prob > 0.0 and rnd.random() < rand_prob
        # 强制购买提供独立的动作标签，购买回报按跳过的决策步折叠。
        force_idx = None
        if train and shop_force_explore and str(obs["scene"]).startswith("shop"):
            for _i, _opt in enumerate(obs["opts"][:n]):
                if str(_opt.get("key", "")) == "dagger":
                    force_idx = _i
                    is_rand = False
                    break
        is_demo = force_idx is not None
        if is_rand:
            action = rnd.randrange(n)
            logp = value = 0.0
        else:
            if train and l1_deck_supervision:
                from l1_deck_teacher import preference
                pair = preference(obs, n)
                if pair is not None:
                    deck_pairs.append((len(route_data), *pair))
            counts = policy_samples.setdefault(obs["scene"], Counter()) if train else None
            if is_demo:
                action = int(force_idx)
            else:
                action, logp, value, _ = macro.pick_action(route, g, opts, mask, DEVICE, greedy=not train,
                                                           temp=macro_temperature if train else 1.0,
                                                           sample_counts=counts)
        if (fork is not None and "state" not in fork and n > 1
                and obs["run"]["layer"] == 1 and obs["scene"] == fork["scene"]):
            fork["state"] = (g, opts, mask)
            fork["top"] = action
            if fork["alternative"]:
                roll = random.Random(seed ^ 0x8B34).randrange(n - 1)
                action = roll + (roll >= action)
            fork["action"] = action
        # 抓卡战力塑形（店长口径：评「整套卡组变强多少」，非单卡固定分）。
        # 只在局外决策点比较前后 deck_power，战斗内 bstep 不参与。
        pw0 = deck_power_of_run(obs["run"]) if card_power_weight else 0.0
        initial_run = obs["run"]
        map_options = obs["opts"][:n] if obs["scene"] == "map" else ()
        keys0 = int(obs["run"].get("keys", 0))
        obs = env.step(action)
        pw1 = deck_power_of_run(obs["run"]) if card_power_weight else 0.0
        decisions += 1
        reward = obs["reward"] + card_power_weight * (pw1 - pw0)
        # 店长 12-11：信物是 strict-keys 的硬门槛，但中间没有正反馈 →
        # 局外理性地拿 70 金买 +5 上限，也不买 75 金的匕首。这里补训练侧增量分。
        if train and key_reward:
            dk = int(obs["run"].get("keys", 0)) - keys0
            if dk > 0:
                reward += key_reward * dk
        # 店长12-10：突破层数额外给分。初始层记在 initial_layer，每次 layer 抬升都发。
        # 环境侧 R_LAYER_STEP=15 已经在 _next_layer 给过，这是叠加的密集档。
        if train and layer_bonus and int(obs["run"]["layer"]) > int(initial_layer):
            reward += layer_bonus * (int(obs["run"]["layer"]) - int(initial_layer))
            initial_layer = int(obs["run"]["layer"])
        steps = 0
        pending_alive_steps = 0
        # One route decision includes the entire battle and its settlement.
        while obs["scene"] == "battle" and not obs["done"]:
            before = obs['run']
            fought = before['n_battles']
            won = int(before.get('n_won', 0))
            final_boss = before['layer'] == 3 and obs['battle_info']['node'] == 'boss'
            # 店长12-10：对启示者（三层 boss）造成的伤害给微小分。
            # hp_opp 是敌方当前血量，回合间下降量 / 敌方最大血量 = 造成伤害占比。
            boss_hp_before = float(obs["battle"].get("hp_opp", 0)) if (boss_hit_reward and final_boss and obs.get("battle")) else None
            boss_max_hp = float(obs["battle_info"].get("max0", 0)) if boss_hp_before is not None else 0.0
            obs = battle_step(obs, train and not freeze_battle, fights, guard)
            reward += obs["reward"]
            if train and alive_step_reward and obs.get("battle") is not None:
                if alive_survive_only:
                    # 只记账，等战斗结算确认赢了再发；精英里边打边死不再拿这笔钱。
                    pending_alive_steps += 1
                else:
                    reward += alive_step_reward   # 旧口径：每个战斗步都给分
            if train and boss_hp_before is not None and obs.get("battle") is not None:
                boss_hp_after = float(obs["battle"].get("hp_opp", boss_hp_before))
                dmg_pct = max(0.0, boss_hp_before - boss_hp_after) / max(1.0, boss_max_hp) * 100.0
                reward += boss_hit_reward * dmg_pct
            steps += 1
            battle_actions += 1
            if obs["run"]["n_battles"] > fought:
                steps = 0
                if train and alive_survive_only and alive_step_reward and pending_alive_steps:
                    if int(obs["run"].get("n_won", 0)) > won:
                        reward += alive_step_reward * pending_alive_steps
                    pending_alive_steps = 0
                if final_boss:
                    layer3_boss_loss = (obs['run']['by_type']['boss']['loss']
                                        - before['by_type'].get('boss', {}).get('loss', 0))
            if obs["scene"] == "battle" and steps >= MAX_BATTLE:
                cut = "battle_cap"
                if train and not freeze_battle:
                    *prefix, r, _ = fights[-1]
                    fights[-1] = (*prefix, r - 3, True)
                break
        if (train and not is_rand and map_options and initial_run["layer"] == 1
                and obs["done"] and obs["run"]["hp"] <= 0 and decisions <= 8
                and map_options[action].get("type") == "elite"):
            for i, option in enumerate(map_options):
                if (not option.get("cleared") and
                        option.get("type") in ("rest", "event", "chest", "bigchest", "shop", "battle")):
                    fatal_choices.append((len(route_data), i, action))
        if train and l1_survival and initial_run["layer"] == 1:
            # Reward only the first crossing and charge actual settled battle damage.
            # The ledger excludes healing on victory and contains all completed fights.
            before_rooms = initial_run["by_type"]
            lost_hp = sum(room["loss"] - before_rooms.get(kind, {}).get("loss", 0)
                          for kind, room in obs["run"]["by_type"].items())
            reward += 15.0 * (obs["run"]["layer"] > 1) - 8.0 * lost_hp / max(1, initial_run["max_hp"])
        if shape:
            # Zero potential at the rollout boundary keeps discounted shaping telescoping.
            boundary = obs['done'] or cut or decisions >= MAX_DECISIONS or not obs['opts']
            phi_next = 0.0 if boundary else intel.deck_potential(tuple(sorted(obs['run']['deck_ids'])))
            reward += deck_phi_beta * (GAE_GAMMA * phi_next - phi)
            if not boundary and not is_rand:
                shape_delta['up' if phi_next > phi else 'down' if phi_next < phi else 'same'] += 1
            phi = phi_next
        if train:
            if is_demo:
                demo_labels.append((g, opts, mask, int(force_idx)))
            if is_rand or is_demo:
                # 跳过的决策步沿用盲抓的回报折叠规则。
                if last_ai >= 0:
                    og, oo, om, oa, olp, ov, orr = route_data[last_ai]
                    route_data[last_ai] = (og, oo, om, oa, olp, ov, orr + carry * reward)
                    carry *= GAE_GAMMA
                    if fold_spans:
                        spans[-1] += 1
                elif is_demo:
                    pending_demo_reward += carry * reward
                    carry *= GAE_GAMMA
            else:
                if pending_demo_reward:
                    reward += pending_demo_reward
                    pending_demo_reward = 0.0
                route_data.append((g, opts, mask, action, logp, value, reward))
                last_ai = len(route_data) - 1
                carry = GAE_GAMMA if fold_spans else 1.0
                if fold_spans:
                    spans.append(1)
        if cut:
            break
    result = obs["result"]
    run = obs["run"]
    if not obs["done"] and not cut:
        cut = "decision_cap"
    row = dict(seed=seed, result=result, cut=cut, layer=int(run["layer"]),
               decisions=decisions, rooms=run["by_type"], last=run["last_battle"],
               interventions=guard.interventions, stopped_at=obs.get("battle_info", {}).get("level", ""),
               keys=int(run['keys']), final_hp=run['hp'], max_hp=run['max_hp'],
               layer3_boss_loss=layer3_boss_loss, battle_actions=battle_actions)
    if train:
        row['policy_samples'] = policy_samples
        if fatal_choices:
            row["fatal_choices"] = fatal_choices
        if l1_deck_supervision:
            row['deck_pairs'] = deck_pairs
        if shop_force_explore:
            row['demo_labels'] = demo_labels
            if demo_labels and last_ai < 0:
                # 整局没有可接续的 AI 步时，保留示范回报供记录。
                row['unassigned_demo_reward'] = pending_demo_reward
    if shape:
        row['deck_phi_changes'] = dict(shape_delta)
    if fold_spans:
        row['macro_spans'] = spans
    if not train:
        return row, [], []
    if fights and not fights[-1][-1]:
        raise RuntimeError(f"Unclosed fight: {row}; "
                           f"route={len(route_data)} fights={len(fights)} last={fights[-1][-1]}")
    if not route_data:
        # 整局决策全被盲抓抽中（0.3^4≈0.8%，短局常见）：本局没有局外梯度样本，
        # 但战斗是真实打出来的，保留给战斗模型；train_batch 会跳过空 moves 行。
        # 旧代码把这种情况误判成「Unclosed trajectory」直接崩掉整批训练。
        return row, [], fights
    return row, route_data, fights


@torch.no_grad()
def traced_eval_episode(recorder, job, starter_ctx=None):
    """Formal eval_016 only: wrap the worker's current env, delegate once, record side trace."""
    global env, battle_step, _TRACE_CTX
    decoded = decode_job(job, starter_ctx)
    paths, seed, train, diff = decoded["paths"], decoded["seed"], decoded["train"], decoded["diff"]
    if train:
        raise RuntimeError("traced_eval_episode accepts evaluation jobs only")
    plan = recorder.plan
    if seed not in plan["ordered_map_seeds"]:
        raise RuntimeError(f"trace_016 map seed not in plan: {seed}")
    if not decoded["legacy"]:
        if decoded["purpose"] != "eval_traced":
            raise ValueError(f"traced_eval_episode requires eval_traced jobs, got {decoded['purpose']!r}")
        if plan.get("arm") != starter_ctx.arm:
            raise ValueError(f"plan arm {plan.get('arm')!r} != context arm {starter_ctx.arm!r}")
        if plan.get("panel") != starter_ctx.panel:
            raise ValueError(f"plan panel {plan.get('panel')!r} != context panel {starter_ctx.panel!r}")
        if plan.get("iteration") != 16:
            raise ValueError("traced_eval_episode requires plan iteration 16")
        if list(plan.get("ordered_map_seeds") or []) != list(starter_ctx.seeds):
            raise ValueError("plan ordered_map_seeds do not match the context seed order")
        if plan["ordered_map_seeds"][decoded["index"]] != seed:
            raise ValueError("plan seed[index] does not match the job seed")
        if (plan.get("starter") or {}) != {"cards": 5, "events": 0, "fatigue": 0,
                                           "l2_course": False, "l2_course_keys": 0}:
            raise ValueError("plan starter must be locked to 5/0/0/False/0")
        if getattr(recorder, "expected", None) != _thaw_snapshot(starter_ctx.snapshot):
            raise ValueError("recorder expected artifacts do not match the context snapshot")
    inner_env = env
    original_battle_step = battle_step
    core_ctx = dict(expected=recorder.expected)
    observed = eval_trace.ObservedClient(
        inner_env, key_fields=recorder.key_base, max_opts=macro.MAX_OPTS,
        artifacts_provider=lambda: core_ctx.get("artifacts"))

    def traced_battle_step(obs, train_flag, records, guard):
        battle = observed.core.active
        before = guard.interventions
        result = original_battle_step(obs, train_flag, records, guard)
        if not train_flag:
            eval_trace.record_guard_delta(battle, guard, before)
        return result

    env = observed
    battle_step = traced_battle_step
    _TRACE_CTX = core_ctx
    try:
        result = episode(job) if decoded["legacy"] else episode(job, starter_ctx=starter_ctx)
    finally:
        env = inner_env
        battle_step = original_battle_step
        _TRACE_CTX = None
    try:
        public = eval_trace.public_eval_row(result[0])
        observed.core.finish(public, extended=True)
        recorder.write_episode(seed, observed.core.rows)
    except Exception as exc:
        # Side-trace failure keeps the original row and exception, never reruns.
        recorder.anomaly(seed, "trace_error", repr(exc))
    return result


def eval_batch(pool, jobs, it, recorder=None, episode_fn=None, starter_ctx=None):
    """Eval dispatch; legacy traced only at it == 16. Starter-v1 batches decode from an explicit context."""
    episode_fn = episode if episode_fn is None else episode_fn
    jobs = list(jobs)
    if starter_ctx is not None:
        if episode_fn is not episode:
            raise ValueError("starter-v1 eval_batch does not accept an episode_fn override")
        validate_starter_context(starter_ctx)
        if starter_ctx.purpose == "train":
            raise ValueError("eval_batch rejects training jobs in starter-v1 mode")
        validate_starter_batch(jobs, starter_ctx, it=it, recorder=recorder)
        if starter_ctx.purpose == "eval_traced":
            return list(pool.map(partial(traced_eval_episode, recorder, starter_ctx=starter_ctx), jobs))
        return list(pool.map(partial(episode, starter_ctx=starter_ctx), jobs))
    if any(isinstance(job, (tuple, list)) and len(job) != 4 for job in jobs):
        raise ValueError("extended starter-v1 jobs require an explicit starter-v1 context")
    if recorder is not None and it == 16:
        return list(pool.map(partial(traced_eval_episode, recorder), jobs))
    return list(pool.map(episode_fn, jobs))


def trace_expected_artifacts(paths, intel_path):
    return {"macro": eval_trace.bind_artifact(paths[0], "macro"),
            "battle": eval_trace.bind_artifact(paths[1], "battle"),
            "intel": eval_trace.bind_artifact(intel_path, "intel")}


def _read_git_head():
    try:
        git_dir = ROOT / ".git"
        head = (git_dir / "HEAD").read_text(encoding="utf-8").strip()
        if head.startswith("ref: "):
            ref = head[5:].strip()
            path = git_dir / ref
            if path.is_file():
                return path.read_text(encoding="utf-8").strip()
            packed = git_dir / "packed-refs"
            if packed.is_file():
                for line in packed.read_text(encoding="utf-8").splitlines():
                    if line.endswith(" " + ref):
                        return line.split()[0]
            return None
        return head
    except OSError:
        return None


def _trace_context(args, plan, out, plan_file_sha256):
    here = Path(__file__).resolve().parent
    code = {}
    for name in ("joint_ppo.py", "_eval016_trace.py", "_trace_eval_entry.py", "macro_ppo.py",
                 "train_ppo.py", "run_env_client.py", "run_env.gd", "intel.py", "solver.py"):
        path = here / name
        if path.is_file():
            code[name] = eval_trace.sha256_file(path)
    return dict(run_id=plan["run_id"], purpose=plan["purpose"], train_seed=plan["train_seed"],
                arm=plan["arm"], panel=plan["panel"], eval_seed=plan["eval_seed"],
                iteration=plan["iteration"], ordered_map_seeds=plan["ordered_map_seeds"],
                frozen_macro=bool(args.freeze_macro), frozen_battle=bool(args.freeze_battle),
                difficulty=args.diff, strict_keys=bool(args.strict_keys),
                sim_obs_ctx=os.getenv("SIM_OBS_CTX"), sim_intel=os.getenv("SIM_INTEL"),
                starter=plan["starter"],
                config_sha256=eval_trace.sha256_file(Path(out) / "config.json"),
                plan_file_sha256=plan_file_sha256,
                code_sha256=code, git_head=_read_git_head(), created=time.time())


def make_trace_snapshot(path, plan, plan_file_sha256):
    """CLI snapshot carrier passed explicitly (never stored in args/vars(args)/config.json)."""
    return dict(path=str(Path(path).resolve()), plan=plan, plan_file_sha256=plan_file_sha256)


def verify_trace_plan_snapshot(trace_snapshot, error):
    """After the training slot: the plan file must still equal the CLI snapshot bytes."""
    if trace_snapshot is None:
        return None
    eval_trace.verify_trace_plan_file(trace_snapshot["path"], trace_snapshot["plan_file_sha256"], error)
    return trace_snapshot


def _frozen_fail(message):
    raise ValueError(str(message))


def _frozen_checkpoint_meta(path, role):
    try:
        st = torch.load(path, map_location="cpu", weights_only=False)
    except Exception as exc:
        raise ValueError(f"frozen {role} checkpoint unreadable: {path}: {exc}") from exc
    if not isinstance(st, dict):
        raise ValueError(f"frozen {role} checkpoint must be a state dict: {path}")
    it = st.get("iter")
    if type(it) is not int or it != 16:
        raise ValueError(f"frozen {role} checkpoint must be iteration 16, got {it!r}: {path}")
    if role == "macro":
        if type(st.get("hidden")) is not int or st["hidden"] <= 0:
            raise ValueError("frozen macro checkpoint is missing hidden")
        if "intel_dim" in st and int(st["intel_dim"]) != int(getattr(intel, "INTEL_DIM", 0)):
            raise ValueError("frozen macro checkpoint intel_dim mismatch")
    elif type(st.get("hidden")) is not int or st["hidden"] <= 0 or not st.get("arch"):
        raise ValueError("frozen battle checkpoint is missing arch/hidden")
    return {"iter": it, "hidden": st.get("hidden")}


def _check_frozen_snapshot(snapshot):
    for role in ("macro", "battle", "intel"):
        now = eval_trace.bind_artifact(snapshot[role]["path"], role)
        if now != snapshot[role]:
            raise ValueError(f"frozen {role} artifact drifted from the bound snapshot")


def _validate_panel_table(panel_table, arms, panels, games):
    if not isinstance(panel_table, dict) or set(panel_table) != set(arms):
        raise ValueError("panel_table must define exactly arms A and B")
    reference = None
    for arm in arms:
        table = panel_table[arm]
        if not isinstance(table, (list, tuple)) or len(table) != panels:
            raise ValueError(f"panel_table[{arm}] must contain {panels} panels")
        norm = []
        for panel in table:
            seeds = list(panel)
            if len(seeds) != games or any(type(s) is not int or not 1 <= s <= 10 ** 9 for s in seeds):
                raise ValueError(f"panel_table[{arm}] panels must be {games} ints in 1..1e9")
            if len(set(seeds)) != games:
                raise ValueError(f"panel_table[{arm}] panel seeds must be distinct")
            norm.append(seeds)
        if reference is None:
            reference = norm
        elif norm != reference:
            raise ValueError("both arms must share the same panel order")
    union = [seed for panel in reference for seed in panel]
    if len(union) != panels * games or len(set(union)) != panels * games:
        raise ValueError("the three panels must form a 288-seed union of distinct seeds")
    return reference


def frozen_eval_016(components, plan_snapshots, eval_params, pool, recorder_factory):
    """Read-only Python entry for starter-v1 frozen eval_016 (one arm: 3 panels x 96 games).

    No launcher, no run_training, no out/macro_000, no updates, no re-draw, no reuse of the
    internal evaluation. Any anomaly, missing row or drift raises immediately.
    """
    if not isinstance(components, dict) or set(components) != {"arm", "macro", "battle", "intel"}:
        raise ValueError("components must bind exactly arm/macro/battle/intel")
    arm = components["arm"]
    if arm not in STARTER_V1_ARMS:
        raise ValueError(f"frozen eval arm must be A or B: {arm!r}")
    if not isinstance(eval_params, dict):
        raise ValueError("eval_params must be a dict")
    need = ("train_seed", "eval_seed", "train_iters", "train_episodes", "eval_games",
            "difficulty", "strict_keys", "panel_table")
    if set(eval_params) != set(need):
        raise ValueError(f"eval_params keys mismatch: {sorted(set(eval_params) ^ set(need))}")
    if type(eval_params["train_seed"]) is not int or eval_params["train_seed"] != STARTER_V1_SEED:
        raise ValueError("frozen eval train_seed must be 120912")
    if type(eval_params["eval_seed"]) is not int or eval_params["eval_seed"] <= 0:
        raise ValueError("frozen eval eval_seed must be a positive int")
    if (eval_params["train_iters"] != STARTER_V1_ROUNDS
            or eval_params["train_episodes"] != STARTER_V1_EPISODES):
        raise ValueError("frozen eval train schedule must be 16 rounds x 12 episodes")
    if eval_params["eval_games"] != STARTER_V1_EVAL_GAMES:
        raise ValueError("frozen eval internal validation games must be 24")
    if eval_params["difficulty"] != STARTER_V1_DIFF or eval_params["strict_keys"] is not True:
        raise ValueError("frozen eval requires difficulty 13 and strict_keys true")
    table = _validate_panel_table(eval_params["panel_table"], STARTER_V1_ARMS, FROZEN_EVAL_PANELS,
                                  FROZEN_EVAL_GAMES)
    _frozen_checkpoint_meta(components["macro"], "macro")
    _frozen_checkpoint_meta(components["battle"], "battle")
    snapshot = {"macro": eval_trace.bind_artifact(components["macro"], "macro"),
                "battle": eval_trace.bind_artifact(components["battle"], "battle"),
                "intel": eval_trace.bind_artifact(components["intel"], "intel")}
    schedule = starter_v1_schedule(eval_params["train_seed"], eval_params["eval_seed"],
                                   eval_params["train_iters"], eval_params["train_episodes"],
                                   eval_params["eval_games"])
    blocked = set(schedule["train_seeds"]) | set(schedule["validation"])
    if not isinstance(plan_snapshots, (list, tuple)) or len(plan_snapshots) != FROZEN_EVAL_PANELS:
        raise ValueError("exactly three plan snapshots are required")
    plans = []
    run_ids = set()
    seen_panels = set()
    for index, snap in enumerate(plan_snapshots):
        if not isinstance(snap, dict) or set(snap) != {"path", "plan", "plan_file_sha256"}:
            raise ValueError("plan snapshot must bind exactly path/plan/plan_file_sha256")
        fresh_plan, fresh_sha = eval_trace.read_trace_plan_snapshot(snap["path"])
        if fresh_sha != snap["plan_file_sha256"] or fresh_plan != snap["plan"]:
            raise ValueError(f"plan snapshot {index} drifted from its file bytes")
        plan = fresh_plan
        fargs = SimpleNamespace(
            iters=0, starter_v1_arm=arm, freeze_macro=True, freeze_battle=True,
            snapshot_iteration=plan["iteration"], eval_seed=plan["eval_seed"],
            seed=plan["train_seed"], games=len(plan["ordered_map_seeds"]), strict_keys=True,
            intel=components["intel"], battle=components["battle"], macro=components["macro"],
            diff=plan["difficulty"], starter_cards=5, starter_events=0, starter_fatigue=0,
            l2_course=False, l2_course_keys=0)
        eval_trace.check_frozen_starter_plan(plan, fargs, _frozen_fail)
        eval_trace.check_plan_run(plan, fargs, list(plan["ordered_map_seeds"]),
                                  schedule["train_seeds"], _frozen_fail)
        if plan["arm"] != arm:
            raise ValueError(f"plan {index} arm {plan['arm']!r} != components arm {arm!r}")
        if plan["ordered_map_seeds"] != table[index]:
            raise ValueError(f"plan {index} ordered_map_seeds do not match the pre-registered panel table")
        if eval_trace.resolve_expected(plan) != snapshot:
            raise ValueError(f"plan {index} expected artifacts do not match the frozen components")
        if plan["run_id"] in run_ids:
            raise ValueError("panel run_ids must be distinct")
        if plan["panel"] in seen_panels:
            raise ValueError("panel identities must be distinct")
        run_ids.add(plan["run_id"])
        seen_panels.add(plan["panel"])
        if set(plan["ordered_map_seeds"]) & blocked:
            raise ValueError(f"plan {index} panel seeds collide with training/internal evaluation seeds")
        if set(plan["ordered_map_seeds"]) & set(plan["isolated_seeds"]):
            raise ValueError(f"plan {index} panel seeds collide with its isolated seed list")
        plans.append((snap, plan))
    union = [seed for _, p in plans for seed in p["ordered_map_seeds"]]
    if len(union) != 288 or len(set(union)) != 288:
        raise ValueError("the three panels must form a 288-seed union of distinct seeds")
    if set(union) & blocked:
        raise ValueError("panel union collides with training/internal evaluation seeds")
    if set(union) & set().union(*(set(p["isolated_seeds"]) for _, p in plans)):
        raise ValueError("panel union collides with an isolated seed list")
    paths = (snapshot["macro"]["path"], snapshot["battle"]["path"])
    results = []
    for index, (snap, plan) in enumerate(plans):
        ctx = make_starter_context("eval_traced", arm, paths, 16, plan["ordered_map_seeds"],
                                   [5] * len(plan["ordered_map_seeds"]),
                                   train_seed=eval_params["train_seed"],
                                   eval_seed=plan["eval_seed"], panel=plan["panel"], snapshot=snapshot)
        jobs = build_starter_jobs(ctx)
        recorder = recorder_factory(plan, index)
        if recorder is None or getattr(recorder, "plan", None) != plan:
            raise ValueError(f"recorder factory did not bind panel {index} to its plan")
        validate_starter_batch(jobs, ctx, it=16, recorder=recorder)
        eval_trace.verify_trace_plan_file(snap["path"], snap["plan_file_sha256"], _frozen_fail)
        _check_frozen_snapshot(snapshot)
        rows = eval_batch(pool, jobs, 16, recorder, starter_ctx=ctx)
        if len(rows) != len(jobs):
            raise ValueError(f"panel {index} returned {len(rows)} rows, expected {len(jobs)}")
        out_rows = []
        for pos, (res, job) in enumerate(zip(rows, jobs)):
            if not isinstance(res, (tuple, list)) or len(res) != 3 or not isinstance(res[0], dict):
                raise ValueError(f"panel {index} row {pos} malformed")
            if res[0].get("seed") != job[1]:
                raise ValueError(f"panel {index} row {pos} seed mismatch")
            out_rows.append(res[0])
        eval_trace.verify_trace_plan_file(snap["path"], snap["plan_file_sha256"], _frozen_fail)
        _check_frozen_snapshot(snapshot)
        _frozen_checkpoint_meta(components["macro"], "macro")
        _frozen_checkpoint_meta(components["battle"], "battle")
        results.append({"run_id": plan["run_id"], "panel": plan["panel"], "arm": arm,
                        "plan_sha256": snap["plan_file_sha256"], "rows": out_rows,
                        "recorder": recorder})
    return {"ok": True, "arm": arm, "snapshot": snapshot, "panels": results,
            "rows_total": sum(len(item["rows"]) for item in results)}


def paired_episode(job):
    paths, seed, train, diff = job
    if not train or not 10**9 < seed < 2 * 10**9:
        raise ValueError("Paired rollouts require a training seed")
    row, moves, fights = episode(job)
    scene = "map" if seed % 2 else "reward"
    first = dict(scene=scene, alternative=False)
    greedy = (paths, seed, False, diff)
    base, _, _ = episode(greedy, first)
    row["pair"] = dict(scene=scene, base=base)
    if "state" not in first:
        return row, moves, fights, None
    other = dict(scene=scene, alternative=True)
    alt, _, _ = episode(greedy, other)
    if (other.get("top") != first["top"] or
            not all(np.array_equal(a, b) for a, b in zip(first["state"], other["state"]))):
        row["pair"].update(alternative=alt, prefix_diverged=True)
        return row, moves, fights, None
    actions = (first["action"], other["action"])
    row["pair"].update(alternative=alt, actions=actions)

    def survival(r):
        # Prefer layer progression, then surviving more encounters before defeat.
        return r["layer"], sum(room["won"] for room in r["rooms"].values())

    one, two = survival(base), survival(alt)
    if one == two or base["cut"] or alt["cut"]:
        return row, moves, fights, None
    winner, loser = actions if one > two else actions[::-1]
    row["pair"]["winner"] = winner
    return row, moves, fights, (*first["state"], winner, loser)


def update_pairs(model, optimizer, labels):
    if not labels:
        return
    g, opts, mask, winners, losers = [torch.as_tensor(np.stack(column), device=DEVICE)
                                      for column in zip(*labels)]
    indices = torch.arange(len(labels), device=DEVICE)
    for _ in range(6):
        logits, _, _ = model(g, opts, mask)
        loss = torch.nn.functional.softplus(logits[indices, losers] - logits[indices, winners]).mean()
        optimizer.zero_grad()
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 0.5)
        optimizer.step()


def update_demo(model, optimizer, labels, weight=1.0, epochs=4):
    if not labels or not weight:
        return 0.0
    g, opts, mask, idx = [torch.as_tensor(np.stack(column), device=DEVICE)
                          for column in zip(*labels)]
    idx = idx.long()
    total = 0.0
    for _ in range(epochs):
        logits, _, _ = model(g, opts, mask)
        logp = torch.log_softmax(logits, dim=-1)
        chosen = logp.gather(-1, idx.unsqueeze(-1)).squeeze(-1)
        loss = -(chosen * weight).mean()
        optimizer.zero_grad()
        loss.backward()
        optimizer.step()
        total += float(loss.item())
    return total / epochs


def _budgeted_battles(batch, bbuf, budget, deck_aux, order_seed):
    records, boot, trunc, aux_metrics = deck_aux if deck_aux is not None else ((), (), (), None)
    quota = budget - len(records)
    if (budget != len(bbuf.r) or quota < 2 or
            (deck_aux is not None and not (len(records) >= 2 and len(records) == len(boot) == len(trunc)))):
        raise ValueError("Invalid battle budget or auxiliary quota/boundary fields")
    available = sum(len(fights) for _, _, fights in batch)
    if available < quota:
        raise ValueError(f"Natural battle step quota {quota} exceeds {available} available steps. "
                         "Reconfigure both arms with the same feasible budget or increase run collection.")
    order = list(batch)
    random.Random(order_seed).shuffle(order)
    cap = budget_cut = 0
    for row, _, fights in order:
        if not fights:
            continue
        if not fights[-1][-1]:
            raise ValueError(f"Unclosed natural battle stream for run seed {row.get('seed')}")
        keep = min(len(fights), quota - bbuf.n)
        for record in fights[:keep]:
            bbuf.add(*record)
        if keep < len(fights) and not fights[keep - 1][-1]:
            bbuf.boot[bbuf.n - 1] = fights[keep][4]
            bbuf.trunc[bbuf.n - 1] = 1
            budget_cut += 1
        if keep == len(fights) and row.get("cut") == "battle_cap":
            cap += 1
        if bbuf.n == quota:
            break
    run_metrics = None
    if aux_metrics is not None:
        rooms = Counter()
        for row, _, _ in batch:
            rooms.update({kind: room["n"] for kind, room in row.get("rooms", {}).items()})
        interventions = sum(row.get("interventions", 0) for row, _, _ in batch)
        terminals = int(bbuf.d[:quota].sum())
        mask_actions = int(bbuf.m[:quota].sum())
        run_metrics = dict(actions=quota, segments=terminals + budget_cut,
                           terminated=terminals - cap, truncated=budget_cut,
                           battle_cap=cap, legal_mask_actions=mask_actions,
                           mean_legal_actions=mask_actions / quota,
                           deck_format={"instances": terminals + budget_cut},
                           pool_hits=0, collected_actions=available, collected_rooms=dict(rooms),
                           collected_interventions=interventions,
                           collected_intervention_rate=interventions / available)
    for record, value, truncated in zip(records, boot, trunc):
        if (truncated not in (0, 1) or (record[-1] and truncated) or
                (not truncated and value != 0)):
            raise ValueError("Invalid auxiliary terminal/bootstrap boundary")
        bbuf.add(*record)
        bbuf.boot[bbuf.n - 1], bbuf.trunc[bbuf.n - 1] = value, truncated
    if (bbuf.n != budget or not (bbuf.d[-1] or bbuf.trunc[-1]) or
            np.any(bbuf.a < 0) or np.any(bbuf.a >= bbuf.m.shape[1]) or
            not all(np.isfinite(field).all() for field in (bbuf.s, bbuf.lp, bbuf.v, bbuf.r, bbuf.boot)) or
            not bbuf.m[np.arange(bbuf.n), bbuf.a].all()):
        raise ValueError("Invalid budgeted battle batch: check capacity, final boundary, values and masks")
    if aux_metrics is not None:
        boundaries = (bbuf.d[quota:] + bbuf.trunc[quota:]).astype(bool)
        lengths = np.diff(np.r_[0, np.flatnonzero(boundaries) + 1])
        if (aux_metrics["actions"] != len(records) or
                aux_metrics["segments"] != len(lengths) or
                aux_metrics["terminated"] != int(bbuf.d[quota:].sum()) or
                aux_metrics["truncated"] != int(bbuf.trunc[quota:].sum()) or
                list(lengths) != [segment["actions"] for segment in aux_metrics["battles"]]):
            raise ValueError("Auxiliary source metrics do not match battle boundaries")
        return {"run": run_metrics, "deck_aux": aux_metrics}
    return None


def _update_battles(fight_net, fight_opt, bbuf, budgeted):
    if bbuf is None or not bbuf.n:
        return None
    adv, ret = combat.compute_gae(bbuf, 0.995, 0.97)
    if budgeted and not (np.isfinite(adv).all() and np.isfinite(ret).all()):
        raise RuntimeError("Non-finite budgeted battle advantages or returns")
    return combat.update(fight_net, fight_opt, bbuf, adv, ret, DEVICE, 3, 256, 0.15, 0.01)


def train_batch(batch, route_net, fight_net, route_opt, fight_opt, temperature=1.0, entropy_coef=0.01, isolate_heads=False,
                macro_gae_lambda=0.97, demo_loss_weight=0.0, *, deck_aux=None, battle_step_budget=0,
                battle_order_seed=0, freeze_macro=False):
    # 缓冲区宽度必须跟随当前局外网络（热启动扩容后可能是 GLOBAL_DIM+intel_dim），
    # 不能固定用 GLOBAL_DIM，否则 199 维情报观测写不进 174 维缓冲。
    mbuf = macro.MacroBuf(sum(len(m) for _, m, _ in batch),
                          g_dim=route_net.g[0].in_features)
    if (battle_step_budget < 0 or (battle_step_budget and fight_opt is None)
            or (deck_aux is not None and not battle_step_budget)):
        raise ValueError("A battle budget requires an updating battle model and auxiliary samples need a budget")
    bbuf = combat.Rollout(battle_step_budget or sum(len(b) for _, _, b in batch)) if fight_opt is not None else None
    progress = np.zeros((len(mbuf.r), 2), dtype=np.float32) if route_net.progress is not None else None
    demo_labels = []
    demo_enabled = False
    for row, moves, fights in batch:
        if 'demo_labels' in row:
            demo_enabled = True
            demo_labels.extend(row['demo_labels'])
        # 全盲抓局没有局外样本：跳过局外写入，否则 mbuf.n=0 时 d[-1]/r[-1]
        # 会误标上一局的末尾；战斗轨迹照常入 bbuf。
        if moves:
            start = mbuf.n
            for move in moves:
                i = mbuf.n
                mbuf.g[i], mbuf.o[i], mbuf.m[i], mbuf.a[i], mbuf.lp[i], mbuf.v[i], mbuf.r[i] = move
                mbuf.n += 1
            mbuf.d[mbuf.n - 1] = 1
            if row["cut"]:
                mbuf.r[mbuf.n - 1] += macro.CUT_PENALTY
            if 'macro_spans' in row:
                mbuf.span[start:mbuf.n] = row['macro_spans']
            mbuf.out[start:mbuf.n] = float(row["result"].startswith("通关"))
            if progress is not None:
                progress[start:mbuf.n] = ((row['layer'] - 1) / 2,
                                         np.clip(row['final_hp'] / max(1, row['max_hp']), 0, 1))
        if bbuf is not None and not battle_step_budget:
            for record in fights:
                bbuf.add(*record)
    battle_sources = None
    if battle_step_budget:
        battle_sources = _budgeted_battles(batch, bbuf, battle_step_budget, deck_aux, battle_order_seed)
    if freeze_macro:
        bloss = _update_battles(fight_net, fight_opt, bbuf, battle_step_budget)
        if bloss is not None and not np.isfinite(bloss):
            raise RuntimeError("Non-finite PPO loss")
        stats = dict(macro_steps=mbuf.n, battle_steps=bbuf.n if bbuf is not None else 0,
                     battle_actions=sum(row.get('battle_actions', 0) for row, _, _ in batch),
                     macro_loss=0.0, battle_loss=round(bloss, 4) if bloss is not None else None,
                     demo_sup_loss=0.0)
        if battle_sources is not None:
            stats["battle_sources"] = battle_sources
        return stats
    # Independent boundaries: one GAE trace per run, one per battle.
    adv, ret = macro.compute_gae(mbuf, GAE_GAMMA, macro_gae_lambda)
    # 关闭强制探索时，兼容已有参数对自然购买动作的 PPO 权重。
    legacy_policy_weights = None
    if not demo_enabled and demo_loss_weight and mbuf.n:
        actions = mbuf.a[:mbuf.n]
        dagger_purchases = mbuf.o[np.arange(mbuf.n), actions, IDX_OPT_DAGGER] > 0.5
        if dagger_purchases.any():
            legacy_policy_weights = torch.ones(mbuf.n, device=DEVICE, dtype=torch.float32)
            legacy_policy_weights[dagger_purchases] = float(demo_loss_weight)
    mloss = macro.update(route_net, route_opt, mbuf, adv, ret, DEVICE, 3, 128, 0.15, entropy_coef,
                         progress_targets=progress, temperature=temperature, isolate_heads=isolate_heads,
                         policy_weights=legacy_policy_weights)
    dloss = update_demo(route_net, route_opt, demo_labels, weight=demo_loss_weight)
    bloss = _update_battles(fight_net, fight_opt, bbuf, battle_step_budget)
    if not np.isfinite(mloss) or (bloss is not None and not np.isfinite(bloss)):
        raise RuntimeError("Non-finite PPO loss")
    if not np.isfinite(dloss):
        raise RuntimeError("Non-finite demo supervision loss")
    stats = dict(macro_steps=mbuf.n, battle_steps=bbuf.n if bbuf is not None else 0,
                battle_actions=sum(row.get('battle_actions', 0) for row, _, _ in batch),
                macro_loss=round(mloss, 4), battle_loss=round(bloss, 4) if bloss is not None else None,
                demo_sup_loss=round(dloss, 4))
    if battle_sources is not None:
        stats["battle_sources"] = battle_sources
    return stats


def report(directory, name, rows, **extra):
    with (directory / f"{name}.json").open("w", encoding="utf-8") as file:
        json.dump([eval_trace.public_eval_row(row) for row in rows], file, ensure_ascii=False)
    rooms = {}
    for row in rows:
        for kind, stats in row["rooms"].items():
            rooms.setdefault(kind, Counter()).update(stats)
    summary = dict(name=name, runs=len(rows), clear=sum(r["result"].startswith("通关") for r in rows),
                   layer2=sum(r["layer"] >= 2 for r in rows), layer3=sum(r["layer"] >= 3 for r in rows),
                   three_keys=sum(r.get('keys') == 3 for r in rows),
                   clear_boss_loss_le50=sum(r['result'].startswith('通关')
                                            and r.get('layer3_boss_loss') is not None
                                            and r['layer3_boss_loss'] <= 50 for r in rows),
                   early_elite_losses=sum(r['layer'] == 1 and r['decisions'] <= 8
                                          and r['rooms'].get('elite', {}).get('n', 0) > 0
                                          and r['rooms']['elite']['won'] == 0 for r in rows),
                   cut=sum(bool(r["cut"]) for r in rows), rooms=rooms, **extra)
    line = json.dumps(summary, ensure_ascii=False)
    print(line, flush=True)
    with (directory / "metrics.jsonl").open("a", encoding="utf-8") as file:
        file.write(line + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--l1-deck-teacher", action="store_true",
                        help="Distill first-layer counterfactual deck preferences on training rollouts.")
    parser.add_argument("--l1-frontier", type=Path,
                        help="Replay early elite losses, boss attempts and crossings from training seeds.")
    parser.add_argument("--fatal-map-credit", action="store_true",
                        help="Credit other forward routes at observed fatal early elite choices during training.")
    parser.add_argument("--macro-lr", type=float, default=1e-4)
    parser.add_argument("--macro-gae-lambda", type=float, default=0.97,
                        help="Macro eligibility trace decay per elapsed decision.")
    parser.add_argument("--paired-survival", action="store_true",
                        help="Credit the first multi-option map or reward choice using paired training-seed continuations.")
    parser.add_argument("--l1-survival", action="store_true",
                        help="Training-only macro return: add 15 on crossing L1 and charge up to 8 per HP bar lost in battle.")
    parser.add_argument("--macro-spans", action="store_true",
                        help="Use elapsed macro steps for discounted blind decisions in joint training.")
    parser.add_argument("--isolate-macro-heads", action="store_true",
                        help="Reserve shared macro features for PPO and clip actor and critic gradients separately.")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--macro", default="runs/macro_s30/last.pt")
    parser.add_argument("--battle", default="runs/ppo_v19/best.pt")
    parser.add_argument("--macro-hidden", type=int, default=0,
                        help="局外网络 hidden 宽度；0=沿用存档自带（旧档 128），>0=扩容到此宽度并迁移旧权重（如 256）")
    parser.add_argument("--intel", default="",
                        help="战力评估器权重路径（如 runs/power_net_iter2.pt）；给定则情报向量拼进局外观测。"
                             "需同时设环境变量 SIM_INTEL=1。留空=不带情报（旧行为）")
    parser.add_argument("--card-power", type=float, default=0.0,
                        help="抓卡战力塑形权重：按抓前抓后整套卡组的上下文战力差发分（非单卡固定分）。"
                             "0=关闭（旧行为），建议 0.3~1.0")
    parser.add_argument("--rand-prob", type=float, default=0.0,
                        help="训练时局外盲抓概率（店长 12-08 口径 0.3）：随机步不进 buffer，"
                             "回报折现归到上一个 AI 步，保证多样性。评估恒贪心")
    parser.add_argument('--deck-phi-beta', type=float, default=0.0,
                        help='Scale deck-profile potential shaping in macro training only')
    parser.add_argument('--freeze-battle', action='store_true',
                        help='Use the original greedy battle checkpoint throughout training')
    parser.add_argument("--battle-deck-aux", action="store_true", default=False)
    parser.add_argument("--battle-deck-pool", default="")
    parser.add_argument("--battle-deck-layer", type=int, default=2)
    parser.add_argument("--battle-deck-share", type=float, default=0.20)
    parser.add_argument("--battle-step-budget", type=int, default=0)
    parser.add_argument("--freeze-macro", action="store_true", default=False)
    parser.add_argument('--progress-aux', action='store_true',
                        help='Predict final layer and remaining HP from the macro value features')
    parser.add_argument('--macro-entropy', type=float, default=0.01,
                        help='Macro policy entropy coefficient during PPO updates')
    parser.add_argument('--macro-temperature', type=float, default=1.0,
                        help='Macro training sampling and PPO temperature; greedy eval is unchanged')
    parser.add_argument('--macro-start-scale', type=float, default=1.0,
                        help='Multiply the loaded macro policy readout once before training')
    parser.add_argument('--elite-l1-bias', type=float, default=0.0,
                        help='一层精英选项的 logit 先验偏置（店长12-10）。负值让弱卡组先绕开精英、'
                             '活下来养卡；是可学习参数，训练会按需抬回。0=关闭（旧行为）')
    parser.add_argument('--alive-step', type=float, default=0.0,
                        help='战斗里每活过一回合给的分（店长12-10 密集中间奖励）。0=关闭')
    parser.add_argument('--alive-survive-only', action='store_true',
                        help='存活口径：每回合先记账，只有打赢的战斗才结算这些分；'
                             '死掉的精英不发步数奖励。需配合 --alive-step')
    parser.add_argument('--layer-bonus', type=float, default=0.0,
                        help='进二/三层时额外给的分；环境侧已有 R_LAYER_STEP=15，这是叠加档。0=关闭')
    parser.add_argument('--boss-hit', type=float, default=0.0,
                        help='对三层 Boss（启示者）造成敌方最大血量 1%% 伤害给的分。0=关闭')
    parser.add_argument('--starter-cards', type=int, default=0,
                        help='开局直接抓 N 次战斗奖励三选一（一层开局不裸；卡组会变厚）。0=裸初始卡组')
    parser.add_argument('--starter-events', type=int, default=0,
                        help='开局给 N 次事件等价收益（35%%卡/25%%×80金/30%%道具/10%%巧克力，'
                             '出处 R200 委托兑付）；不污染卡组，与 --starter-cards 等价形态')
    parser.add_argument('--starter-fatigue', type=int, default=0,
                        help='开局额外塞 N 张疲惫 9149（厚卡组版：5 张奖励卡 + 疲惫）')
    parser.add_argument('--l2-course', action='store_true',
                        help='二层课程：从固定 D13 实战构筑（71血/90金/4遗物/24张）直接落二层，'
                             '专练选路与信物；与 --starter-* 互斥。训练与评估同口径')
    parser.add_argument('--key-reward', type=float, default=0.0,
                        help='训练侧每拿到 1 件信物给的分数（0=关闭）。'
                             '评估永远不额外给分，避免把 eval 口径改假')
    parser.add_argument('--l2-course-keys', type=int, default=0,
                        help='二层课程起点预设信物件数：0=空；2=预置6061/6062只差匕首6063，验证买1件过层。需配 --l2-course')
    parser.add_argument('--shop-force-explore', action='store_true',
                        help='训练时在商店场景强制「买屠戮匕首」作监督示范，购买回报折叠进 AI 步。'
                             '评估保持贪心。')
    parser.add_argument('--demo-loss-weight', type=float, default=0.0,
                        help='开启强制探索时的匕首示范监督损失权重（0=关闭监督更新）。'
                             '关闭强制探索时沿用对自然购买动作的 PPO 权重。')
    parser.add_argument("--starter-v1-arm", choices=("A", "B"), default=None,
                        help="starter-v1 逐局起手隔离臂（A=恒5；B=每轮 6x3+6x7 均值5）。默认关=旧行为")
    parser.add_argument("--workers", type=int, default=6)
    parser.add_argument("--iters", type=int, default=12)
    parser.add_argument("--episodes", type=int, default=12)
    parser.add_argument("--eval-every", type=int, default=6)
    parser.add_argument("--games", type=int, default=24)
    parser.add_argument("--seed", type=int, default=120912)
    parser.add_argument("--eval-seed", type=int, default=55000)
    parser.add_argument("--guard", action="store_true", help="Mask stalled actions during training and evaluation")
    parser.add_argument("--curriculum", type=Path, help="Prior training directory, replay up to half a batch from layer 2+")
    parser.add_argument("--fail-curriculum", action="append", type=Path, default=[],
                        help="失败驱动重启：从这些历史目录按 situation 分桶+失败权重重放 seed（可多次给）。"
                             "默认关闭，对不带此参数的训练（如正在跑的 s6）零影响")
    parser.add_argument("--fail-share", type=float, default=0.5,
                        help="fail-curriculum 每批替换为失败重放 seed 的比例（默认 0.5，与 --curriculum 同口径）")
    parser.add_argument("--diff", type=int, default=0,
                        help="整局难度档 0~13（默认 0=轻松；13=昂贵且三层上锁，需 3 信物）")
    parser.add_argument("--device", default="auto",
                        help="Torch device: auto（有 CUDA 则用 cuda）/ cpu / cuda（店长 12-10 GPU 改造）")
    parser.add_argument("--strict-keys", action="store_true",
                        help="严格信物口径：信物不齐且三层上锁时终局判负，保留 near +10。"
                             "需环境进程带 --strict-keys，本脚本自动透传")
    parser.add_argument("--trace-016-plan", type=Path, default=argparse.SUPPRESS,
                        help="预注册清单路径：显式开启正式 eval_016 同局事件留存（默认关闭，旧 CLI/配置/锁不变）")
    args = parser.parse_args()
    validate_starter_v1_cli(args, parser.error)
    if not 0 <= args.diff < 14:
        parser.error("--diff 必须在 0~13")
    if not math.isfinite(args.deck_phi_beta) or args.deck_phi_beta < 0:
        parser.error('--deck-phi-beta must be finite and nonnegative')
    if not math.isfinite(args.macro_entropy) or args.macro_entropy < 0:
        parser.error('--macro-entropy must be finite and nonnegative')
    if not math.isfinite(args.macro_temperature) or args.macro_temperature < 1e-6:
        parser.error('--macro-temperature must be finite and at least 1e-6')
    if not math.isfinite(args.macro_lr) or args.macro_lr <= 0:
        parser.error("--macro-lr must be positive and finite")
    if not 0 <= args.macro_gae_lambda <= 1:
        parser.error("--macro-gae-lambda must be in [0, 1]")
    if not math.isfinite(args.macro_start_scale) or not 0 < args.macro_start_scale <= 1:
        parser.error('--macro-start-scale must be in (0, 1]')
    if args.deck_phi_beta and (not intel.INTEL_ON or not args.intel or args.card_power):
        parser.error('--deck-phi-beta requires SIM_INTEL=1 and --intel, and excludes --card-power')
    if args.l1_deck_teacher and (not intel.INTEL_ON or not args.intel):
        parser.error("--l1-deck-teacher requires SIM_INTEL=1 and --intel")
    if os.getenv("SIM_OBS_CTX") != "1" or (args.iters and args.battle == "auto"):
        parser.error("Set SIM_OBS_CTX=1 and use a learned battle policy for training.")
    if min(args.workers, args.games, args.episodes, args.eval_every) < 1 or args.iters < 0:
        parser.error("Invalid batch size, worker count or iteration count.")
    if args.battle_step_budget < 0 or (args.battle_step_budget and
                                      (args.battle_step_budget < 2 or args.freeze_battle or not args.iters)):
        parser.error("--battle-step-budget requires at least 2 steps and an updating battle policy")
    if args.battle_deck_aux:
        if args.battle == "auto" or args.freeze_battle or not args.iters:
            parser.error("--battle-deck-aux requires a learned, updating battle policy")
        if not args.battle_deck_pool or not Path(args.battle_deck_pool).is_file():
            parser.error("--battle-deck-aux requires an existing --battle-deck-pool file")
        if args.battle_deck_layer < 1 or not 0 < args.battle_deck_share < 1 or not args.battle_step_budget:
            parser.error("--battle-deck-aux requires a positive layer, share in (0, 1) and a step budget")
        aux_steps = int(args.battle_step_budget * args.battle_deck_share)
        if min(aux_steps, args.battle_step_budget - aux_steps) < 2:
            parser.error("--battle-deck-aux needs at least two steps from each source")
    trace_snapshot = None
    if getattr(args, "trace_016_plan", None) is not None:
        _trace_plan, _trace_digest = eval_trace.read_trace_plan_snapshot(args.trace_016_plan)
        eval_trace.check_plan_cli(_trace_plan, args, parser.error)
        trace_snapshot = make_trace_snapshot(args.trace_016_plan, _trace_plan, _trace_digest)
    with training_slot(args.workers):
        verify_trace_plan_snapshot(trace_snapshot, parser.error)
        run_training(args, parser, trace_snapshot)


def run_training(args, parser, trace_snapshot=None):
    if getattr(args, "trace_016_plan", None) is not None and trace_snapshot is None:
        parser.error("--trace-016-plan requires the CLI plan snapshot; refusing to continue")
    validate_starter_v1_cli(args, parser.error)
    torch.set_num_threads(1)
    torch.manual_seed(args.seed)
    global DEVICE
    if args.device == "auto":
        DEVICE = "cuda" if torch.cuda.is_available() else "cpu"
    else:
        DEVICE = args.device
    if DEVICE.startswith("cuda") and not torch.cuda.is_available():
        parser.error("--device=%s 但 torch 无 CUDA（请确认安装 +cu128 版）" % DEVICE)
    print("device=%s" % DEVICE, flush=True)
    paths = (args.macro, args.battle)
    route_net = load_route(paths[0], hidden=args.macro_hidden or None,
                           progress_aux=args.progress_aux,
                           elite_l1_bias=args.elite_l1_bias).to(DEVICE)
    if args.macro_start_scale != 1.0:
        # Preserve initial action ordering. The optimizer subsequently learns at T=1.
        with torch.no_grad():
            route_net.score[-1].weight.mul_(args.macro_start_scale)
            route_net.score[-1].bias.mul_(args.macro_start_scale)
    route_opt = fight_net = fight_opt = None
    if args.iters:
        if not args.freeze_macro:
            route_opt = torch.optim.Adam(route_net.parameters(), lr=args.macro_lr, eps=1e-5)
        if not args.freeze_battle:
            fight_net = PolicySolver(paths[1], device=DEVICE).model.train()
            fight_opt = torch.optim.Adam(fight_net.parameters(), lr=4e-5, eps=1e-5)
    args.out.mkdir(parents=True, exist_ok=False)
    config = vars(args).copy()
    if not args.battle_deck_aux:
        for key in ("battle_deck_aux", "battle_deck_pool", "battle_deck_layer", "battle_deck_share"):
            del config[key]
    if not args.battle_step_budget:
        del config["battle_step_budget"]
    if not args.freeze_macro:
        del config["freeze_macro"]
    if getattr(args, "trace_016_plan", None) is None:
        config.pop("trace_016_plan", None)
    if getattr(args, "starter_v1_arm", None) is None:
        config.pop("starter_v1_arm", None)
    (args.out / "config.json").write_text(json.dumps(config, default=str, indent=2), encoding="utf-8")
    # 扩容/加载后的初始权重先落一份到新目录：worker 在 it=0 评估时会读 paths[0]，
    # 必须让它们拿到与 route_net 同宽的网络（否则扩容后 eval 仍跑 128 的旧权重）。
    boost = int(route_net.g[0].out_features)
    idim = int(getattr(route_net, "intel_dim", 0))
    paths = (str(args.out / "macro_000.pt"), paths[1])
    torch.save(dict(model={k: v.detach().cpu() for k, v in route_net.state_dict().items()},
                    iter=0, hidden=boost, intel_dim=idim), paths[0])
    print("局外网络 hidden=%d（初始权重已落到 %s）" % (boost, paths[0]))
    rng = random.Random(args.eval_seed)
    validation = [rng.randint(1, 10**9) for _ in range(args.games)]
    # Reserve a disjoint range for training, including any future holdout tests.
    train_seeds = random.Random(args.seed).sample(range(10**9 + 1, 2 * 10**9), args.iters * args.episodes)
    if args.starter_v1_arm:
        _starter_schedule = starter_v1_schedule(args.seed, args.eval_seed, args.iters,
                                                args.episodes, args.games)
        if validation != _starter_schedule["validation"] or train_seeds != _starter_schedule["train_seeds"]:
            parser.error("starter-v1 schedule drifted from the frozen RNG stream")
    if args.l1_frontier:
        from fail_curriculum import frontier_seeds
        if args.curriculum or args.fail_curriculum or args.episodes < 8:
            parser.error("--l1-frontier needs its own seed schedule and at least eight episodes")
        train_seeds = frontier_seeds(train_seeds, args.episodes, args.l1_frontier, args.seed)
    if args.fail_curriculum:
        import fail_curriculum as fc
        _buckets = fc.collect_history(args.fail_curriculum)
        if not _buckets:
            parser.error("--fail-curriculum 目录里没有可重放的训练 seed")
        print("[fail-cur] situation 分桶：\n%s" % fc.summary(_buckets), flush=True)
        train_seeds = fc.resample_seeds(train_seeds, args.episodes,
                                        args.fail_curriculum, args.seed, args.fail_share)
        print("[fail-cur] 已按失败权重重排 train_seeds（每批替换 %d 个）"
              % max(1, int(args.episodes * args.fail_share)), flush=True)
    if args.curriculum:
        advanced = sorted({r["seed"] for file in args.curriculum.glob("train_*.json")
                           for r in json.loads(file.read_text(encoding="utf-8"))
                           if r["layer"] >= 2 and 10**9 < r["seed"] < 2 * 10**9})
        if not advanced:
            parser.error("No layer 2+ training seeds")
        replay = random.Random(args.seed + 1)
        k = min(len(advanced), args.episodes // 2)
        for start in range(0, len(train_seeds), args.episodes):
            train_seeds[start:start + k] = replay.sample(advanced, k)
    trace_plan = None
    trace_recorder = None
    if trace_snapshot is not None:
        trace_plan = trace_snapshot["plan"]
        eval_trace.check_plan_run(trace_plan, args, validation, train_seeds, parser.error)
        verify_trace_plan_snapshot(trace_snapshot, parser.error)
        trace_recorder = eval_trace.TraceRecorder.begin(
            args.out, trace_plan,
            _trace_context(args, trace_plan, args.out, trace_snapshot["plan_file_sha256"]))
    with ExitStack() as stack:
        if args.battle_deck_aux:
            import battle_deck_aux

            port = start_envs(stack, args.godot, args.out, 1, single_battle=True)
            wait_port(port)
            aux_env = battle_deck_aux.DeckAuxClient(port=port, timeout=40)
            stack.callback(aux_env.close)
            try:
                aux_schedule = battle_deck_aux.build_schedule(args.battle_deck_pool, aux_env.levels(),
                                                              args.battle_deck_layer, args.diff)
            except ValueError as exc:
                parser.error(str(exc))
            aux_steps = int(args.battle_step_budget * args.battle_deck_share)
        ports = start_envs(stack, args.godot, args.out, args.workers,
                           strict_keys=args.strict_keys)
        pool = stack.enter_context(ProcessPoolExecutor(args.workers, initializer=init_worker,
                                                       initargs=(ports, args.guard, args.card_power, args.rand_prob,
                                                                 args.intel or None, DEVICE, args.deck_phi_beta,
                                                                 args.freeze_battle, args.macro_temperature, args.macro_spans, args.l1_survival,
                                                                 args.alive_step, args.alive_survive_only,
                                                                 args.layer_bonus, args.boss_hit,
                                                                 args.starter_cards, args.starter_events,
                                                                 args.starter_fatigue, args.l1_deck_teacher,
                                                                 args.l2_course, args.key_reward,
                                                                 args.shop_force_explore, args.l2_course_keys,
                                                                 {"expected": trace_recorder.expected}
                                                                 if trace_recorder is not None else None),
                                                       mp_context=multiprocessing.get_context("spawn")))
        for it in range(args.iters + 1):
            if it:
                t0 = time.monotonic()
                seeds = train_seeds[(it - 1) * args.episodes:it * args.episodes]
                labels = []
                if args.starter_v1_arm:
                    counts = starter_round_counts(args.starter_v1_arm, it)
                    bctx = make_starter_context("train", args.starter_v1_arm, paths, it, seeds, counts,
                                                train_seed=args.seed, eval_seed=args.eval_seed)
                    batch = dispatch_starter_batch(pool, bctx, it=it)
                else:
                    jobs = ((paths, seed, True, args.diff) for seed in seeds)
                    if args.paired_survival:
                        results = list(pool.map(paired_episode, jobs))
                        batch = [result[:3] for result in results]
                        labels = [result[3] for result in results if result[3] is not None]
                        del results
                    else:
                        batch = list(pool.map(episode, jobs))
                deck_aux = None
                if args.battle_deck_aux:
                    deck_aux = battle_deck_aux.collect(aux_env, aux_schedule, fight_net, DEVICE,
                                                       aux_steps, args.seed, it, max_steps=MAX_BATTLE)
                stats = train_batch(batch, route_net, fight_net, route_opt, fight_opt,
                                    temperature=args.macro_temperature, entropy_coef=args.macro_entropy,
                                    isolate_heads=args.isolate_macro_heads, macro_gae_lambda=args.macro_gae_lambda,
                                    demo_loss_weight=args.demo_loss_weight, deck_aux=deck_aux,
                                    battle_step_budget=args.battle_step_budget,
                                    battle_order_seed=f"battle-order:{args.seed}:{it}",
                                    freeze_macro=args.freeze_macro)
                if args.paired_survival and not args.freeze_macro:
                    update_pairs(route_net, route_opt, labels)
                    stats["paired_labels"] = len(labels)
                if args.l1_deck_teacher and not args.freeze_macro:
                    labels = [(*moves[t][:3], win, lose) for row, moves, _ in batch
                              for t, win, lose in row["deck_pairs"]]
                    update_pairs(route_net, route_opt, labels)
                    stats["deck_labels"] = len(labels)
                if args.fatal_map_credit and not args.freeze_macro:
                    labels = [(*moves[t][:3], alt, fatal) for row, moves, _ in batch
                              for t, alt, fatal in row.get("fatal_choices", ())]
                    update_pairs(route_net, route_opt, labels)
                    stats["fatal_labels"] = len(labels)
                battle_path = paths[1] if args.freeze_battle else str(args.out / f'battle_{it:03}.pt')
                macro_path = paths[0] if args.freeze_macro else str(args.out / f'macro_{it:03}.pt')
                paths = (macro_path, battle_path)
                if not args.freeze_macro:
                    torch.save(dict(model={k: v.detach().cpu() for k, v in route_net.state_dict().items()},
                                    iter=it, hidden=boost, intel_dim=idim), paths[0])
                if fight_net is not None:
                    torch.save(dict(model={k: v.detach().cpu() for k, v in fight_net.state_dict().items()},
                                    iter=it, arch=fight_net.arch, hidden=fight_net.hidden), paths[1])
                report(args.out, f"train_{it:03}", [r[0] for r in batch],
                       seconds=round(time.monotonic() - t0, 1), **stats)
                del batch
            if it % args.eval_every == 0 or it == args.iters:
                eval_recorder = trace_recorder if it == 16 else None
                if args.starter_v1_arm:
                    ectx = make_starter_context(
                        "eval_normal", args.starter_v1_arm, paths, it, validation,
                        [5] * len(validation), train_seed=args.seed, eval_seed=args.eval_seed)
                    rows = [r[0] for r in dispatch_starter_batch(pool, ectx, it=it, recorder=None)]
                else:
                    rows = [r[0] for r in eval_batch(
                        pool, ((paths, seed, False, args.diff) for seed in validation), it, eval_recorder)]
                report(args.out, f"eval_{it:03}", rows)
                if eval_recorder is not None:
                    try:
                        eval_recorder.finalize(args.out / f"eval_{it:03}.json",
                                               trace_expected_artifacts(paths, args.intel))
                    except Exception as exc:
                        print(f"[trace_016] finalize failed: {exc!r}", flush=True)
                        eval_recorder.anomaly(None, "finalize_error", repr(exc))


if __name__ == "__main__":
    main()
