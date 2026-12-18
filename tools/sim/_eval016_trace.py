"""正式 eval_016 同局事件留存（纯 Python，默认关闭，仅 --trace-016-plan 显式开启）。

本模块不导入 torch / joint_ppo：worker 与离线测试都能直接使用。
旧入口 `_trace_eval_entry.py` 复用这里的 snapshot / TraceEventCore / record_guard_delta，
但保留它自己的 TraceClient、旧文件格式（每行只有 seed 键）与独占写入。

开启后的正式路径只旁听原有 RPC 回复，不新增 RPC、不重跑、不改抽样：
- 输出固定在新任务 `out/trace_016/`：manifest.json、pending.json、traces/<map_seed>.jsonl、
  anomalies/、最终 status.json（全部核齐才写 complete 并另写 complete.json）。
- 每条事件带五元键 train_seed / panel / map_seed / arm / iteration + seq + event。
- 任何异常都留档并阻断 complete，整块标未知；崩溃只留 pending，无完成凭据一律未知。
"""

from collections import Counter
from copy import deepcopy
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import time

sys.dont_write_bytecode = True

TRACE_DIRNAME = "trace_016"
PLAN_FIELDS = ("run_id", "purpose", "train_seed", "arm", "panel", "eval_seed", "iteration",
               "ordered_map_seeds", "starter", "difficulty", "strict_keys", "expected",
               "isolated_seeds")
STARTER_FIELDS = ("cards", "events", "fatigue", "l2_course", "l2_course_keys")
PURPOSES = ("diagnostic", "screening", "confirmation")
# 12-18 第 22 轮 c：starter-v1 冻结外评入口的锁定值（旧计划字段与旧 4 次合法性保持不变）。
STARTER_V1_ARMS = ("A", "B")
STARTER_V1_STARTER = {"cards": 5, "events": 0, "fatigue": 0, "l2_course": False, "l2_course_keys": 0}
FROZEN_PANEL_GAMES = 96
FROZEN_SNAPSHOT_ITERATION = 16
ARTIFACT_ROLES = ("macro", "battle", "intel")
SNAPSHOT_FIELDS = ("scene", "layer", "node_id", "hp", "max_hp", "gold", "keys", "relics",
                   "deck_ids", "n_battles", "n_won")
_MISSING = object()


def _require(ok, message):
    if not ok:
        raise ValueError(message)


def sha256_file(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def canonical(obj):
    return json.dumps(obj, sort_keys=True, ensure_ascii=False)


def canonical_sha(obj):
    return hashlib.sha256(canonical(obj).encode("utf-8")).hexdigest()


def snapshot(obs):
    run = obs["run"]
    return dict(scene=obs["scene"], layer=run["layer"], node_id=run["cur"],
                hp=run["hp"], max_hp=run["max_hp"], gold=run["gold"],
                keys=run["keys"], relics=deepcopy(run["relics"]),
                deck_ids=sorted(run["deck_ids"]), n_battles=run["n_battles"],
                n_won=run["n_won"])


def public_eval_row(row):
    """正式 JSON 行与 terminal.eval 共用的行视图：仅排除 demo_labels。"""
    return {key: value for key, value in row.items() if key != "demo_labels"}


def bind_artifact(path, role=None):
    """Bind an artifact by resolved path + SHA256 (never by filename alone)."""
    p = Path(path)
    if not p.is_file():
        raise ValueError(f"artifact missing for {role or 'artifact'}: {p}")
    return {"path": str(p.resolve()), "sha256": sha256_file(p)}


def resolve_expected(plan):
    return {role: {"path": str(Path(item["path"]).resolve()), "sha256": item["sha256"].lower()}
            for role, item in plan["expected"].items()}


def check_expected(expected, role, binding):
    """If the plan pins this frozen role, the actual loaded artifact must match it."""
    if role not in (expected or {}):
        return
    want = expected[role]
    if binding.get("path") != want.get("path") or binding.get("sha256") != want.get("sha256"):
        raise ValueError(f"{role} artifact does not match plan expected identity: "
                         f"{binding} != {want}")


def _validate_trace_plan(raw):
    """Strictly validate a decoded trace_016 plan (shared by file/snapshot readers)."""
    _require(isinstance(raw, dict), "trace plan must be a JSON object")
    _require(set(raw) == set(PLAN_FIELDS),
             f"trace plan keys mismatch: {sorted(set(raw) ^ set(PLAN_FIELDS))}")
    _require(isinstance(raw["run_id"], str) and raw["run_id"].strip(),
             "run_id must be a nonempty string")
    _require(raw["purpose"] in PURPOSES, f"purpose must be one of {PURPOSES}")
    _require(type(raw["train_seed"]) is int and raw["train_seed"] > 0,
             "train_seed must be a positive int")
    _require(isinstance(raw["arm"], str) and raw["arm"].strip(), "arm must be a nonempty string")
    _require(type(raw["panel"]) is int and raw["panel"] > 0, "panel must be a positive int")
    _require(type(raw["eval_seed"]) is int and raw["eval_seed"] == raw["panel"],
             "eval_seed must equal panel")
    _require(type(raw["iteration"]) is int and raw["iteration"] == 16, "iteration must be 16")
    seeds = raw["ordered_map_seeds"]
    _require(isinstance(seeds, list) and seeds, "ordered_map_seeds must be a nonempty list")
    _require(all(type(s) is int and 1 <= s <= 10**9 for s in seeds),
             "ordered_map_seeds must be ints in 1..1000000000")
    _require(len(set(seeds)) == len(seeds), "ordered_map_seeds must be unique")
    _require(raw["panel"] not in seeds, "panel must not collide with map seeds")
    starter = raw["starter"]
    _require(isinstance(starter, dict) and set(starter) == set(STARTER_FIELDS),
             "starter keys mismatch")
    _require(all(type(starter[k]) is int and starter[k] >= 0 for k in ("cards", "events", "fatigue")),
             "starter counts must be nonnegative ints")
    _require(type(starter["l2_course"]) is bool and starter["l2_course"] is False,
             "l2_course must be false")
    _require(type(starter["l2_course_keys"]) is int and starter["l2_course_keys"] == 0,
             "l2_course_keys must be 0")
    _require(starter["cards"] > 0,
             "starter_cards must be positive: fixed starter (initial deck only) is not allowed; "
             "events and fatigue are only add-ons")
    _require(type(raw["difficulty"]) is int and 0 <= raw["difficulty"] < 14,
             "difficulty must be in 0..13")
    _require(raw["strict_keys"] is True, "strict_keys must be true")
    expected = raw["expected"]
    _require(isinstance(expected, dict) and set(expected) <= set(ARTIFACT_ROLES),
             "expected roles must be a subset of macro/battle/intel")
    _require("intel" in expected, "expected must bind the frozen intel artifact")
    for role, item in expected.items():
        _require(isinstance(item, dict) and set(item) == {"path", "sha256"},
                 f"expected[{role}] needs exactly path and sha256")
        _require(isinstance(item["path"], str) and item["path"].strip(),
                 f"expected[{role}].path must be a nonempty string")
        _require(isinstance(item["sha256"], str) and re.fullmatch(r"[0-9a-f]{64}", item["sha256"]),
                 f"expected[{role}].sha256 must be 64 lowercase hex chars")
    isolated = raw["isolated_seeds"]
    _require(isinstance(isolated, list) and all(type(s) is int and s > 0 for s in isolated),
             "isolated_seeds must be positive ints")
    _require(len(set(isolated)) == len(isolated), "isolated_seeds must be unique")
    return json.loads(json.dumps(raw))


def _read_trace_plan_bytes(path):
    path = Path(path)
    try:
        return path.read_bytes()
    except OSError as exc:
        raise ValueError(f"trace plan unreadable: {path}: {exc}") from exc


def _decode_trace_plan(data, path):
    try:
        raw = json.loads(data.decode("utf-8"))
    except Exception as exc:
        raise ValueError(f"trace plan unreadable: {path}: {exc}") from exc
    return _validate_trace_plan(raw)


def read_trace_plan(path):
    """Read and strictly validate a pre-registered trace_016 plan."""
    return _decode_trace_plan(_read_trace_plan_bytes(path), Path(path))


def read_trace_plan_snapshot(path):
    """Single read_bytes() snapshot: decode, strict validation, raw-bytes SHA256.

    Returns (plan, plan_file_sha256). The digest covers the exact bytes read (never a
    canonical JSON re-serialization), so later rewrites/newlines/deletes are detectable.
    """
    data = _read_trace_plan_bytes(path)
    plan = _decode_trace_plan(data, Path(path))
    return plan, hashlib.sha256(data).hexdigest()


def verify_trace_plan_file(path, expected_sha256, error):
    """Require the plan file to be byte-identical to the validated CLI snapshot."""
    try:
        data = Path(path).read_bytes()
    except OSError as exc:
        return error(f"trace plan file missing or unreadable after validation: {path}: {exc}")
    actual = hashlib.sha256(data).hexdigest()
    if actual != expected_sha256:
        return error(f"trace plan file changed after validation: {path} "
                     f"(expected sha256 {expected_sha256}, got {actual})")
    return actual


def _check_expected_roles(plan, args, error):
    """Plan expected roles must match the frozen/updating mode actually requested."""
    if getattr(args, "starter_v1_arm", None) is not None:
        if not args.freeze_macro or not args.freeze_battle:
            error("starter-v1 frozen entry requires --freeze-macro and --freeze-battle")
        want = set(ARTIFACT_ROLES)
    elif args.freeze_macro:
        error("--trace-016-plan rejects freeze_macro: frozen macro identity conflicts with "
              "the runtime macro copy saved as out/macro_000.pt")
        want = None
    else:
        want = {"intel", "battle"} if args.freeze_battle else {"intel"}
    if want is not None and set(plan["expected"]) != want:
        error(f"plan expected roles mismatch: missing={sorted(want - set(plan['expected']))} "
              f"extra={sorted(set(plan['expected']) - want)}")


def _check_plan_common(plan, args, error):
    """CLI checks shared by the legacy training entry and the frozen starter-v1 entry."""
    starter = plan["starter"]
    if args.eval_seed != plan["panel"] or args.eval_seed != plan["eval_seed"]:
        error("--eval-seed must equal the plan panel/eval_seed")
    if args.seed != plan["train_seed"]:
        error("--seed must equal the plan train_seed")
    if args.games != len(plan["ordered_map_seeds"]):
        error("--games must equal len(ordered_map_seeds)")
    if not args.strict_keys:
        error("--trace-016-plan requires --strict-keys")
    if os.getenv("SIM_OBS_CTX") != "1" or os.getenv("SIM_INTEL") != "1":
        error("--trace-016-plan requires SIM_OBS_CTX=1 and SIM_INTEL=1")
    if not args.intel:
        error("--trace-016-plan requires --intel")
    if args.battle == "auto":
        error("--trace-016-plan requires a learned --battle checkpoint")
    if args.l2_course or args.l2_course_keys or starter["l2_course"] or starter["l2_course_keys"]:
        error("--trace-016-plan rejects l2 course starts")
    if (args.starter_cards, args.starter_events, args.starter_fatigue) != (
            starter["cards"], starter["events"], starter["fatigue"]):
        error("starter flags do not match the plan starter")
    if args.diff != plan["difficulty"]:
        error("--diff must equal the plan difficulty")


def check_plan_cli(plan, args, error):
    """Arg-level checks; `error` behaves like argparse.ArgumentParser.error (raises)."""
    _check_expected_roles(plan, args, error)
    if args.iters < 16:
        error("--trace-016-plan requires --iters >= 16 so eval_016 is produced")
    if not (16 % args.eval_every == 0 or 16 == args.iters):
        error("--trace-016-plan requires the original eval branch to trigger at it=16")
    _check_plan_common(plan, args, error)


def check_frozen_starter_plan(plan, args, error):
    """Independent checks for the starter-v1 frozen eval_016 entry (no training, both models frozen)."""
    arm = getattr(args, "starter_v1_arm", None)
    if arm not in STARTER_V1_ARMS:
        error("starter-v1 frozen entry requires an explicit starter-v1 arm (A or B)")
    elif plan["arm"] != arm:
        error(f"plan arm {plan['arm']!r} does not match the context arm {arm!r}")
    if args.iters != 0:
        error("starter-v1 frozen entry refuses training: --iters must be 0")
    if not args.freeze_macro or not args.freeze_battle:
        error("starter-v1 frozen entry requires both --freeze-macro and --freeze-battle")
    if getattr(args, "snapshot_iteration", None) != FROZEN_SNAPSHOT_ITERATION:
        error("starter-v1 frozen entry requires the actual snapshot iteration to be 16")
    if plan["iteration"] != FROZEN_SNAPSHOT_ITERATION:
        error("starter-v1 frozen plan iteration must be 16")
    if plan["starter"] != STARTER_V1_STARTER:
        error("starter-v1 frozen plan starter must be locked to 5/0/0/False/0")
    if ((args.starter_cards, args.starter_events, args.starter_fatigue) != (5, 0, 0)
            or bool(args.l2_course) or args.l2_course_keys != 0):
        error("starter-v1 frozen CLI starter must be locked to 5/0/0/False/0")
    if len(plan["ordered_map_seeds"]) != FROZEN_PANEL_GAMES or args.games != FROZEN_PANEL_GAMES:
        error("starter-v1 frozen panels must each have exactly 96 games")
    _check_expected_roles(plan, args, error)
    _check_plan_common(plan, args, error)


def check_plan_run(plan, args, validation, train_seeds, error):
    """Run-level checks done before start_envs: actual validation order, isolation, frozen ids."""
    if list(validation) != list(plan["ordered_map_seeds"]):
        error("validation order/seeds do not match the plan ordered_map_seeds")
    if len(set(validation)) != len(validation):
        error("validation seeds are not unique")
    block = {plan["panel"], plan["eval_seed"], *plan["ordered_map_seeds"]}
    isolated = set(plan["isolated_seeds"])
    if block & isolated:
        error(f"plan block collides with isolated seeds: {sorted(block & isolated)}")
    if block & set(train_seeds):
        error(f"plan eval block collides with training seeds: {sorted(block & set(train_seeds))}")
    _check_expected_roles(plan, args, error)
    roles = {"macro": (args.macro, args.freeze_macro),
             "battle": (args.battle, args.freeze_battle),
             "intel": (args.intel, True)}
    for role, want in resolve_expected(plan).items():
        actual_path, frozen = roles[role]
        if not frozen:
            error(f"plan expected binds frozen {role} identity but --freeze-{role} is not set")
        actual = bind_artifact(actual_path, role)
        if actual != want:
            error(f"{role} artifact does not match plan expected identity: {actual} != {want}")


def record_guard_delta(battle, guard, before):
    """Record guard interventions delta onto the battle that the action belonged to."""
    delta = guard.interventions - before
    if delta and battle is not None:
        battle["guard_interventions"] += delta
        battle["guard_action_indices"].append(battle["battle_actions"])
    return delta


class TraceEventCore:
    """Per-episode event construction + counter verification (shared by old and new paths)."""

    def __init__(self, max_opts):
        self.max_opts = int(max_opts)
        self.key_fields = {}
        self.rows = []
        self.last = None
        self.active = None
        self.location = None
        self.room_type = None
        self.decisions = 0
        self.seed = 0
        self.extended = False   # True only for formal eval_016 events (adds last_battle etc.)

    def add(self, event, **fields):
        row = dict(**self.key_fields, seq=len(self.rows), event=event, **fields)
        self.rows.append(row)
        return row

    def begin(self, obs, seed, extra=None):
        self.seed = seed
        self.rows = []
        self.last = obs
        self.active = None
        self.location = None
        self.room_type = None
        self.decisions = 0
        fields = dict(state=snapshot(obs),
                      deck_ids_semantics="multiset; enchantments and permanent growth are not identified")
        if extra:
            fields.update(extra)
        self.add("reset", **fields)
        self.enter_battle(obs)

    def locate(self, obs, chosen=None):
        run = obs["run"]
        location = (run["layer"], run["cur"])
        if location != self.location:
            self.location = location
            self.room_type = None
        if chosen and chosen.get("kind") == "move" and chosen.get("id") == run["cur"]:
            if chosen.get("type") not in (None, "", "unknown"):
                self.room_type = chosen["type"]
        if obs.get("battle_info"):
            self.room_type = obs["battle_info"]["node"]
        elif self.room_type is None and obs["scene"] in ("event", "shop", "shop_pick"):
            self.room_type = "shop" if obs["scene"].startswith("shop") else "event"
        return self.room_type

    def record_step(self, before, idx, obs):
        options = before["opts"]
        selected = deepcopy(options[int(idx)])
        entry = snapshot(before)
        source_type = self.locate(before)
        self.decisions += 1
        room_type = self.locate(obs, selected if entry["layer"] == obs["run"]["layer"] else None)
        self.add("decision", decision=self.decisions, layer=obs["run"]["layer"],
                 node_id=obs["run"]["cur"], room_type=room_type,
                 level=(obs.get("battle_info") or {}).get("level"),
                 source_room_type=source_type, before=entry, after=snapshot(obs),
                 options=deepcopy(options), policy_option_count=min(len(options), self.max_opts),
                 selected_index=int(idx), selected=selected)
        self.last = obs
        self.enter_battle(obs)
        return obs

    def enter_battle(self, obs):
        if obs["scene"] != "battle" or obs["done"]:
            return
        info = obs["battle_info"]
        state = snapshot(obs)
        state.update(hp=info["hp0"], max_hp=info["max0"])
        fields = dict(
            decision=self.decisions, layer=state["layer"],
            node_id=state["node_id"], room_type=info["node"], level=info["level"],
            tier=info["tier"], entry=state, settlement=None, n_battles_delta=0,
            n_won_delta=0, battle_actions=0, actions=[], guard_interventions=0,
            guard_action_indices=[], truncated=False, cut="")
        if self.extended:
            fields["last_battle"] = ""
        self.active = self.add("battle", **fields)

    def record_bstep(self, action, obs):
        battle = self.active
        battle["battle_actions"] += 1
        battle["actions"].append(list(action))
        run = obs["run"]
        n = run["n_battles"] - battle["entry"]["n_battles"]
        if n:
            # The battle ledger string has exact HP, including net healing.
            match = re.search(r"\((\d+)\)$", run["last_battle"])
            updates = dict(settlement=snapshot(obs), n_battles_delta=n,
                           n_won_delta=run["n_won"] - battle["entry"]["n_won"],
                           combat_end_hp=int(match[1]) if match else None)
            if self.extended:
                updates["last_battle"] = run["last_battle"]
            battle.update(**updates)
            self.active = None
            self.locate(obs)
            self.enter_battle(obs)
        self.last = obs
        return obs

    def verify(self, row):
        if self.active is not None:
            battle = self.last["battle"]
            self.active.update(truncated=bool(row["cut"]), cut=row["cut"],
                               last_combat_hp=battle["hp"], last_combat_max_hp=battle["max_hp"])
        battles = [event for event in self.rows if event["event"] == "battle"]
        if (row["seed"] != self.seed or row["decisions"] != self.decisions
                or row["battle_actions"] != sum(event["battle_actions"] for event in battles)
                or row["interventions"] != sum(event["guard_interventions"] for event in battles)
                or self.last["run"]["n_battles"] - self.rows[0]["state"]["n_battles"]
                != sum(event["n_battles_delta"] for event in battles)
                or self.last["run"]["n_won"] - self.rows[0]["state"]["n_won"]
                != sum(event["n_won_delta"] for event in battles)):
            raise RuntimeError(f"Trace counters do not match eval for seed {self.seed}")

    def finish(self, row, extended=False):
        self.verify(row)
        if extended:
            self.add("terminal", done=not bool(row["cut"]), result=row["result"], cut=row["cut"],
                     truncated=bool(row["cut"]), state=snapshot(self.last), eval=row)
        else:
            self.add("terminal", eval=row, truncated=bool(row["cut"]), state=snapshot(self.last))
        return self.rows


class ObservedClient:
    """Wrap the worker's current env (including AuditClient) and observe each RPC once."""

    def __init__(self, inner, key_fields, max_opts, artifacts_provider=None):
        self.inner = inner
        self.core = TraceEventCore(max_opts)
        self.core.extended = True
        self.key_fields = dict(key_fields)
        self.artifacts_provider = artifacts_provider
        self.seed = 0

    def __getattr__(self, name):
        return getattr(self.inner, name)

    @staticmethod
    def _request(args, kwargs, seed):
        def pick(key, index, default):
            if key in kwargs:
                return kwargs[key]
            return args[index] if len(args) > index else default
        return dict(difficulty=pick("difficulty", 0, 0), seed=seed,
                    battle=pick("battle", 4, "auto"),
                    starter_cards=pick("starter_cards", 5, 0),
                    starter_events=pick("starter_events", 6, 0),
                    starter_fatigue=pick("starter_fatigue", 7, 0),
                    l2_course=bool(pick("l2_course", 8, False)),
                    l2_course_keys=pick("l2_course_keys", 9, 0))

    def reset(self, *args, **kwargs):
        obs = self.inner.reset(*args, **kwargs)
        seed = kwargs.get("seed", args[1] if len(args) > 1 else 0)
        self.seed = seed
        self.core.key_fields = dict(self.key_fields)
        self.core.key_fields["map_seed"] = seed
        extra = dict(request=self._request(args, kwargs, seed))
        artifacts = self.artifacts_provider() if self.artifacts_provider else None
        if artifacts is not None:
            extra["artifacts"] = artifacts
        self.core.begin(obs, seed, extra=extra)
        return obs

    def step(self, idx):
        before = self.core.last
        obs = self.inner.step(idx)
        self.core.record_step(before, idx, obs)
        return obs

    def bstep(self, action):
        obs = self.inner.bstep(action)
        self.core.record_bstep(action, obs)
        return obs

    def finish(self, public_row, extended=True):
        return self.core.finish(public_row, extended=extended)


def _write_json_exclusive(path, obj):
    with Path(path).open("x", encoding="utf-8") as stream:
        json.dump(obj, stream, ensure_ascii=False, indent=2)


class TraceRecorder:
    """Owns out/trace_016/ (manifest, pending, traces, anomalies, final status)."""

    def __init__(self, trace_dir, plan):
        self.trace_dir = str(trace_dir)
        self.plan = json.loads(json.dumps(plan))
        self.expected = resolve_expected(self.plan)
        self.key_base = dict(train_seed=self.plan["train_seed"], panel=self.plan["panel"],
                             arm=self.plan["arm"], iteration=self.plan["iteration"])

    @classmethod
    def begin(cls, out_dir, plan, context=None):
        out = Path(out_dir)
        trace_dir = out / TRACE_DIRNAME
        trace_dir.mkdir(exist_ok=False)
        (trace_dir / "traces").mkdir(exist_ok=False)
        (trace_dir / "anomalies").mkdir(exist_ok=False)
        manifest = dict(context or {})
        manifest.update(run_id=plan["run_id"], plan=plan, plan_sha256=canonical_sha(plan),
                        created=time.time())
        _write_json_exclusive(trace_dir / "manifest.json", manifest)
        _write_json_exclusive(trace_dir / "pending.json",
                              dict(run_id=plan["run_id"], status="pending", created=time.time()))
        return cls(trace_dir, plan)

    def write_episode(self, map_seed, rows):
        path = Path(self.trace_dir) / "traces" / f"{map_seed}.jsonl"
        with path.open("x", encoding="utf-8") as stream:
            for row in rows:
                stream.write(json.dumps(row, ensure_ascii=False) + "\n")
                stream.flush()

    def anomaly(self, map_seed, kind, detail):
        directory = Path(self.trace_dir) / "anomalies"
        directory.mkdir(parents=True, exist_ok=True)
        item = dict(map_seed=map_seed, kind=str(kind), detail=str(detail)[:400], time=time.time())
        base = f"{map_seed if map_seed is not None else 'global'}"
        for n in range(1000):
            name = f"{base}.json" if n == 0 else f"{base}.{n}.json"
            try:
                _write_json_exclusive(directory / name, item)
                return directory / name
            except FileExistsError:
                continue
        raise RuntimeError("too many anomalies for one key")

    def finalize(self, eval_path, expected_artifacts):
        anomalies = []
        eval_rows = None
        try:
            eval_rows = json.loads(Path(eval_path).read_text(encoding="utf-8"))
        except Exception as exc:
            anomalies.append(dict(map_seed=None, reason="eval_unreadable", detail=repr(exc)[:200]))
        expected = {role: dict(item) for role, item in (expected_artifacts or {}).items()}
        for role, want in self.expected.items():
            if expected.get(role) != want:
                anomalies.append(dict(map_seed=None, reason="plan_artifact_mismatch", detail=role))
        if set(expected) != set(ARTIFACT_ROLES):
            anomalies.append(dict(map_seed=None, reason="expected_artifacts_incomplete",
                                  detail=sorted(expected)))
        result = validate_trace_block(self.plan, eval_rows, self.trace_dir, expected)
        anomalies.extend(result["anomalies"])
        files = {}
        for path in sorted(Path(self.trace_dir).rglob("*")):
            if path.is_file():
                files[path.relative_to(self.trace_dir).as_posix()] = sha256_file(path)
        complete = bool(result["complete"]) and not anomalies
        status = dict(run_id=self.plan["run_id"], status="complete" if complete else "unknown",
                      complete=complete, coverage=result["coverage"], anomalies=anomalies,
                      artifacts=expected, files=files, finished=time.time())
        _write_json_exclusive(Path(self.trace_dir) / "status.json", status)
        if complete:
            _write_json_exclusive(Path(self.trace_dir) / "complete.json",
                                  dict(run_id=self.plan["run_id"], status="complete", files=files))
        return status


def _valid_snapshot(obj):
    return (isinstance(obj, dict) and set(obj) == set(SNAPSHOT_FIELDS)
            and isinstance(obj["scene"], str)
            and type(obj["layer"]) is int and type(obj["node_id"]) is int
            and type(obj["hp"]) in (int, float) and type(obj["max_hp"]) in (int, float)
            and type(obj["gold"]) is int and type(obj["keys"]) is int
            and isinstance(obj["relics"], list) and isinstance(obj["deck_ids"], list)
            and type(obj["n_battles"]) is int and type(obj["n_won"]) is int)


def _diff_fields(a, b):
    if not isinstance(a, dict) or not isinstance(b, dict):
        return ["<type>"]
    out = []
    for key in sorted(set(a) | set(b), key=str):
        if key not in a or key not in b or canonical(a[key]) != canonical(b[key]):
            out.append(str(key))
    return out


def _validate_events(plan, seed, events, eval_row, expected_artifacts):
    errs = []

    def bad(reason, detail=""):
        errs.append(dict(map_seed=seed, reason=reason, detail=str(detail)[:200]))

    if not isinstance(events, list) or not events:
        bad("trace_empty")
        return errs
    keys = dict(train_seed=plan["train_seed"], panel=plan["panel"], arm=plan["arm"],
                iteration=plan["iteration"])
    reset_seen = terminal_seen = decisions = 0
    battles = []
    types = []
    for i, ev in enumerate(events):
        if not isinstance(ev, dict):
            bad("event_not_object", i)
            continue
        for key, want in keys.items():
            if key not in ev or type(ev[key]) is not type(want) or ev[key] != want:
                bad("key_mismatch", f"{i}:{key}")
        if "map_seed" not in ev or type(ev["map_seed"]) is not int or ev["map_seed"] != seed:
            bad("key_mismatch", f"{i}:map_seed")
        if "seq" not in ev or type(ev["seq"]) is not int or ev["seq"] != i:
            bad("seq_break", f"{i}:{ev.get('seq')}")
        etype = ev.get("event")
        types.append(etype)
        if etype == "reset":
            reset_seen += 1
            if i != 0:
                bad("reset_not_first", i)
            if not _valid_snapshot(ev.get("state")):
                bad("reset_state_invalid", i)
            request = ev.get("request")
            if not isinstance(request, dict):
                bad("reset_request_missing", i)
            else:
                starter = plan["starter"]
                want_req = dict(difficulty=plan["difficulty"], seed=seed, battle="ext",
                                starter_cards=starter["cards"], starter_events=starter["events"],
                                starter_fatigue=starter["fatigue"], l2_course=False,
                                l2_course_keys=0)
                if canonical(request) != canonical(want_req):
                    bad("reset_request_mismatch", canonical(request))
            if expected_artifacts is not None:
                artifacts = ev.get("artifacts")
                if not isinstance(artifacts, dict):
                    bad("artifacts_missing", i)
                elif canonical(artifacts) != canonical(expected_artifacts):
                    bad("artifacts_mismatch", ",".join(sorted(artifacts)))
        elif etype == "decision":
            decisions += 1
            if ev.get("decision") != decisions:
                bad("decision_number", f"{i}:{ev.get('decision')}")
            for field in ("before", "after"):
                if not _valid_snapshot(ev.get(field)):
                    bad("decision_snapshot_invalid", f"{i}:{field}")
            options = ev.get("options")
            if not isinstance(options, list) or not options:
                bad("decision_options_invalid", i)
            if type(ev.get("selected_index")) is not int or not isinstance(ev.get("selected"), dict):
                bad("decision_selected_invalid", i)
            count = ev.get("policy_option_count")
            if type(count) is not int or not isinstance(options, list) or not 1 <= count <= len(options):
                bad("decision_policy_count_invalid", i)
        elif etype == "battle":
            if not _valid_snapshot(ev.get("entry")):
                bad("battle_entry_invalid", i)
            actions = ev.get("actions")
            if not isinstance(actions, list):
                bad("battle_actions_invalid", i)
            if type(ev.get("battle_actions")) is not int or ev.get("battle_actions") != len(actions or []):
                bad("battle_actions_count", i)
            if type(ev.get("n_battles_delta")) is not int or ev.get("n_battles_delta") not in (0, 1):
                bad("battle_delta_invalid", i)
            if type(ev.get("n_won_delta")) is not int or ev.get("n_won_delta") not in (0, 1):
                bad("battle_win_delta_invalid", i)
            if type(ev.get("guard_interventions")) is not int or not isinstance(ev.get("guard_action_indices"), list):
                bad("battle_guard_invalid", i)
            if ev.get("settlement") is None:
                if not (ev.get("truncated") is True and ev.get("n_battles_delta") == 0
                        and ev.get("n_won_delta") == 0):
                    bad("battle_unsettled", i)
            else:
                if not _valid_snapshot(ev.get("settlement")):
                    bad("battle_settlement_invalid", i)
                if ev.get("truncated") is not False or ev.get("n_battles_delta") != 1:
                    bad("battle_settlement_delta", i)
                if ev.get("cut"):
                    bad("battle_cut_on_settled", i)
                entry = ev.get("entry") if isinstance(ev.get("entry"), dict) else {}
                settle = ev.get("settlement") if isinstance(ev.get("settlement"), dict) else {}
                if ev.get("n_battles_delta") == 1 and isinstance(entry.get("n_battles"), int) \
                        and isinstance(settle.get("n_battles"), int) \
                        and settle["n_battles"] - entry["n_battles"] != 1:
                    bad("battle_ledger_delta_mismatch", i)
                if ev.get("n_won_delta") == 1 and isinstance(entry.get("n_won"), int) \
                        and isinstance(settle.get("n_won"), int) \
                        and settle["n_won"] - entry["n_won"] != 1:
                    bad("battle_win_delta_mismatch", i)
                if not isinstance(ev.get("last_battle"), str) or not ev.get("last_battle"):
                    bad("battle_last_battle_missing", i)
            battles.append(ev)
        elif etype == "terminal":
            terminal_seen += 1
            if i != len(events) - 1:
                bad("terminal_not_last", i)
            for field in ("done", "result", "cut", "truncated", "state", "eval"):
                if field not in ev:
                    bad("terminal_field_missing", field)
            if not isinstance(ev.get("eval"), dict):
                bad("terminal_eval_missing", i)
            if not _valid_snapshot(ev.get("state")):
                bad("terminal_state_invalid", i)
            if ev.get("truncated") is not bool(ev.get("cut")):
                bad("terminal_truncated_mismatch", i)
            if ev.get("done") is not (not ev.get("cut")):
                bad("terminal_done_mismatch", i)
        else:
            bad("unknown_event", f"{i}:{etype}")
    if reset_seen != 1:
        bad("reset_count", reset_seen)
    if terminal_seen != 1:
        bad("terminal_count", terminal_seen)
    if types[:1] != ["reset"]:
        bad("first_event_not_reset", types[:1])
    if types[-1:] != ["terminal"]:
        bad("last_event_not_terminal", types[-1:])
    if not isinstance(eval_row, dict):
        bad("eval_row_missing")
        return errs
    term = next((ev for ev in events if isinstance(ev, dict) and ev.get("event") == "terminal"), None)
    if term is not None and isinstance(term.get("eval"), dict):
        diff = _diff_fields(term["eval"], eval_row)
        if diff:
            bad("terminal_eval_mismatch", ",".join(diff))
    total_battles = sum(ev.get("n_battles_delta", 0) for ev in battles
                        if type(ev.get("n_battles_delta")) is int)
    total_wins = sum(ev.get("n_won_delta", 0) for ev in battles
                     if type(ev.get("n_won_delta")) is int)
    total_actions = sum(ev.get("battle_actions", 0) for ev in battles
                        if type(ev.get("battle_actions")) is int)
    total_inter = sum(ev.get("guard_interventions", 0) for ev in battles
                      if type(ev.get("guard_interventions")) is int)
    rooms = eval_row.get("rooms")
    if not isinstance(rooms, dict):
        bad("eval_rooms_invalid")
    else:
        room_n = sum(r.get("n", 0) for r in rooms.values()
                     if isinstance(r, dict) and type(r.get("n")) is int)
        room_won = sum(r.get("won", 0) for r in rooms.values()
                       if isinstance(r, dict) and type(r.get("won")) is int)
        if total_battles != room_n:
            bad("battle_total_mismatch", f"{total_battles}!={room_n}")
        if total_wins != room_won:
            bad("win_total_mismatch", f"{total_wins}!={room_won}")
        by_type, by_won = Counter(), Counter()
        for ev in battles:
            if ev.get("settlement") is not None:
                by_type[ev.get("room_type")] += 1
                if ev.get("n_won_delta") == 1:
                    by_won[ev.get("room_type")] += 1
        for kind, stats in rooms.items():
            if not isinstance(stats, dict):
                continue
            if by_type.get(kind, 0) != stats.get("n", 0):
                bad("room_type_n_mismatch", f"{kind}:{by_type.get(kind, 0)}!={stats.get('n', 0)}")
            if by_won.get(kind, 0) != stats.get("won", 0):
                bad("room_type_won_mismatch", f"{kind}:{by_won.get(kind, 0)}!={stats.get('won', 0)}")
    if type(eval_row.get("decisions")) is not int or eval_row["decisions"] != decisions:
        bad("decision_count_mismatch", f"{decisions}!={eval_row.get('decisions')}")
    if type(eval_row.get("battle_actions")) is not int or eval_row["battle_actions"] != total_actions:
        bad("battle_actions_mismatch", f"{total_actions}!={eval_row.get('battle_actions')}")
    if type(eval_row.get("interventions")) is not int or eval_row["interventions"] != total_inter:
        bad("interventions_mismatch", f"{total_inter}!={eval_row.get('interventions')}")
    settled_battles = [ev for ev in battles if ev.get("settlement") is not None]
    expected_last = settled_battles[-1].get("last_battle") if settled_battles else ""
    if eval_row.get("last") != expected_last:
        bad("eval_last_mismatch", f"{expected_last!r}!={eval_row.get('last')!r}")
    reset_ev = next((ev for ev in events if isinstance(ev, dict) and ev.get("event") == "reset"
                     and isinstance(ev.get("state"), dict)), None)
    if reset_ev is not None and term is not None and isinstance(term.get("state"), dict):
        base = reset_ev["state"]
        for field, delta in (("n_battles", total_battles), ("n_won", total_wins)):
            if type(base.get(field)) is int and term["state"].get(field) != base[field] + delta:
                bad("final_count_mismatch", f"{field}:{term['state'].get(field)}!={base[field] + delta}")
    cut = eval_row.get("cut", "")
    if cut:
        bad("truncated", f"cut={cut}")
    for ev in battles:
        if ev.get("truncated") is True:
            bad("truncated_battle", ev.get("room_type"))
    if term is not None and isinstance(term.get("state"), dict) and len(events) >= 2:
        last_ev = events[-2]
        if isinstance(last_ev, dict) and last_ev.get("event") == "battle" \
                and last_ev.get("settlement") is not None:
            diff = _diff_fields(term["state"], last_ev["settlement"])
            if diff:
                bad("terminal_state_mismatch", ",".join(diff))
        elif isinstance(last_ev, dict) and last_ev.get("event") == "decision" \
                and _valid_snapshot(last_ev.get("after")):
            diff = _diff_fields(term["state"], last_ev["after"])
            if diff:
                bad("terminal_state_mismatch", ",".join(diff))
    return errs


def validate_trace_block(plan, eval_rows, trace_dir, expected_artifacts=None):
    """Validate a whole arm/panel block against formal eval rows. Never deletes evidence."""
    anomalies = []
    trace_dir = Path(trace_dir)
    planned = list(plan["ordered_map_seeds"])
    planned_set = set(planned)
    rows_by_seed = {}
    if eval_rows is None:
        anomalies.append(dict(map_seed=None, reason="eval_missing", detail=""))
    elif not isinstance(eval_rows, list):
        anomalies.append(dict(map_seed=None, reason="eval_invalid", detail=type(eval_rows).__name__))
    else:
        for row in eval_rows:
            if not isinstance(row, dict) or type(row.get("seed")) is not int:
                anomalies.append(dict(map_seed=None, reason="eval_invalid_row", detail=str(row)[:120]))
                continue
            seed = row["seed"]
            if seed in rows_by_seed:
                anomalies.append(dict(map_seed=seed, reason="eval_duplicate_seed", detail=""))
            elif seed not in planned_set:
                anomalies.append(dict(map_seed=seed, reason="eval_extra_seed", detail=""))
            else:
                rows_by_seed[seed] = row
        for seed in planned:
            if seed not in rows_by_seed:
                anomalies.append(dict(map_seed=seed, reason="eval_missing_seed", detail=""))
    present = {}
    traces_dir = trace_dir / "traces"
    if traces_dir.is_dir():
        for path in sorted(traces_dir.iterdir()):
            if path.is_file() and path.name.endswith(".jsonl"):
                stem = path.name[:-6]
                if not stem.isdigit() or str(int(stem)) != stem:
                    anomalies.append(dict(map_seed=None, reason="trace_unexpected_file", detail=path.name))
                    continue
                seed = int(stem)
                if seed in present:
                    anomalies.append(dict(map_seed=seed, reason="trace_duplicate_file", detail=path.name))
                    continue
                present[seed] = path
            else:
                anomalies.append(dict(map_seed=None, reason="trace_unexpected_file", detail=path.name))
    else:
        anomalies.append(dict(map_seed=None, reason="traces_dir_missing", detail=str(traces_dir)))
    for seed in planned:
        if seed not in present:
            anomalies.append(dict(map_seed=seed, reason="trace_missing", detail=""))
    for seed in sorted(present):
        if seed not in planned_set:
            anomalies.append(dict(map_seed=seed, reason="trace_extra", detail=""))
    anomalies_dir = trace_dir / "anomalies"
    if anomalies_dir.is_dir():
        for path in sorted(anomalies_dir.iterdir()):
            try:
                item = json.loads(path.read_text(encoding="utf-8"))
                anomalies.append(dict(map_seed=item.get("map_seed"),
                                      reason="worker_" + str(item.get("kind")),
                                      detail=str(item.get("detail"))[:200]))
            except Exception:
                anomalies.append(dict(map_seed=None, reason="worker_anomaly_unreadable", detail=path.name))
    if not (trace_dir / "pending.json").is_file():
        anomalies.append(dict(map_seed=None, reason="pending_missing", detail=""))
    complete_count = 0
    parsed = {}
    for seed in planned:
        if seed not in present:
            continue
        try:
            events = [json.loads(line) for line in
                      present[seed].read_text(encoding="utf-8").splitlines() if line.strip()]
        except Exception as exc:
            anomalies.append(dict(map_seed=seed, reason="trace_unreadable", detail=repr(exc)[:200]))
            continue
        errs = _validate_events(plan, seed, events, rows_by_seed.get(seed), expected_artifacts)
        anomalies.extend(errs)
        if not errs:
            parsed[seed] = events
            complete_count += 1
    complete = (not anomalies and complete_count == len(planned) and bool(planned)
                and len(rows_by_seed) == len(planned))
    return dict(complete=complete, anomalies=anomalies, parsed=parsed,
                coverage=dict(complete=complete_count, planned=len(planned)))


def validate_trace_pair(plan_a, plan_b, result_a, result_b):
    """Two validated blocks pair only if they differ in arm alone and start identically."""
    anomalies = []
    if plan_a["arm"] == plan_b["arm"]:
        anomalies.append(dict(map_seed=None, reason="pair_same_arm", detail=plan_a["arm"]))
    for field in ("train_seed", "panel", "eval_seed", "iteration", "ordered_map_seeds",
                  "starter", "difficulty", "strict_keys"):
        if plan_a[field] != plan_b[field]:
            anomalies.append(dict(map_seed=None, reason="pair_plan_mismatch", detail=field))
    if not result_a.get("complete") or not result_b.get("complete"):
        anomalies.append(dict(map_seed=None, reason="pair_incomplete", detail=""))
    pairs = 0
    paired = []
    for seed in plan_a["ordered_map_seeds"]:
        ea = (result_a.get("parsed") or {}).get(seed)
        eb = (result_b.get("parsed") or {}).get(seed)
        if not ea or not eb:
            anomalies.append(dict(map_seed=seed, reason="pair_missing", detail=""))
            continue
        ra, rb = ea[0], eb[0]
        ok = True
        for field in ("train_seed", "panel", "map_seed", "iteration", "seq", "event", "state",
                      "request", "deck_ids_semantics"):
            if canonical(ra.get(field, _MISSING)) != canonical(rb.get(field, _MISSING)):
                anomalies.append(dict(map_seed=seed, reason="pair_starter_mismatch", detail=field))
                ok = False
        if ok:
            pairs += 1
            paired.append(seed)
    complete = not anomalies and pairs == len(plan_a["ordered_map_seeds"]) and bool(plan_a["ordered_map_seeds"])
    return dict(complete=complete, pairs=pairs, paired=paired, anomalies=anomalies)
