"""On-policy single-battle rollouts from exact-match run snapshots."""

from collections import Counter, defaultdict
from hashlib import sha256
import json
import math
from pathlib import Path
import random

import numpy as np
import torch

from deck_pool import DeckPool
from env_client import EnvClient
import train_ppo as combat


class DeckAuxClient(EnvClient):
    """Keep the existing step API and count server-side forced end turns."""

    auto_ends = 0

    def _rpc(self, req):
        reply = super()._rpc(req)
        if req["cmd"] == "step" and reply.get("auto_end"):
            self.auto_ends += 1
        return reply


def build_schedule(path, levels, layer, difficulty):
    """Validate the target stratum and index tier -> level -> deck ID multiset."""
    if type(layer) is not int or layer < 1 or type(difficulty) is not int or not 0 <= difficulty < 14:
        raise ValueError("Invalid deck auxiliary layer or difficulty")
    if not path or not Path(path).is_file():
        raise ValueError(f"Deck auxiliary pool file does not exist: {path!r}")
    catalog = {level["name"]: level for level in levels}
    # DeckPool filters entries with empty decks (and predates the deck_ids alias).
    # Inspect the source too, so empty/invalid entries cannot disappear silently.
    try:
        source = json.loads(Path(path).read_text(encoding="utf-8"))
        entries = source if isinstance(source, list) else source.get("runs") or source.get("entries") or []
        if not isinstance(entries, list) or any(not isinstance(entry, dict) for entry in entries):
            raise ValueError("Expected a list of snapshot objects")
        pool = DeckPool.load(path)
        if pool is None:
            raise ValueError("Pool became unavailable")
    except (AttributeError, OSError, TypeError, ValueError) as exc:
        raise ValueError(f"Invalid deck auxiliary pool {path}: {exc}") from exc
    entries = [entry for bucket in pool.by_tier.values() for entry in bucket] + [
        entry for entry in entries if not (entry.get("deck") or entry.get("deck_cards"))
    ]
    strata = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    skipped = Counter()
    known_ids = None
    for i, entry in enumerate(entries):
        tier = entry.get("tier")
        context = f"Deck auxiliary snapshot #{i + 1} ({entry.get('level')!r})"
        entry_layer, entry_diff = entry.get("layer"), entry.get("difficulty")
        if (type(entry_layer) is not int or entry_layer < 1 or
                type(entry_diff) is not int or not 0 <= entry_diff < 14):
            raise ValueError(f"{context}: invalid layer/difficulty")
        if entry_layer != layer or entry_diff != difficulty:
            skipped["layer" if entry_layer != layer else "difficulty"] += 1
            continue
        name = entry.get("level")
        level = catalog.get(name) if isinstance(name, str) else None
        tier_i = entry.get("tier_i", level["tier"] if level else None)
        if not level or tier != level["tier_name"] or type(tier_i) is not int or tier_i != level["tier"]:
            raise ValueError(f"{context}: unknown level or tier mismatch ({tier!r})")
        hp, max_hp, relics = (entry.get(key) for key in ("hp", "max_hp", "relics"))
        if (type(hp) is not int or type(max_hp) is not int or not 0 < hp <= max_hp
                or not isinstance(relics, list) or any(type(r) is not int for r in relics)):
            raise ValueError(f"{context}: invalid hp/max_hp/relics")

        cards = entry.get("deck_cards")
        if cards is not None and not isinstance(cards, list):
            raise ValueError(f"{context}: expected a list of card instances")
        ids = entry.get("deck_ids", entry.get("deck"))
        if cards:
            if any(not isinstance(card, dict) for card in cards):
                raise ValueError(f"{context}: expected card instance objects")
            ids = [card.get("id") for card in cards]
        if not isinstance(ids, list) or not ids or any(type(cid) is not int or cid <= 0 for cid in ids):
            raise ValueError(f"{context}: missing deck or invalid card IDs")
        if not cards:
            if known_ids is None:
                repo = json.loads(Path(__file__).resolve().parents[2].joinpath("cards.json").read_text(
                    encoding="utf-8"))
                known_ids = {card["id"] for card in (repo if isinstance(repo, list) else repo["cards"])}
            if set(ids) - known_ids:
                raise ValueError(f"{context}: unknown legacy card IDs {sorted(set(ids) - known_ids)}")
        fingerprint = sha256(json.dumps(sorted(ids)).encode()).hexdigest()
        payload = dict(level=name, hp=hp, max_hp=max_hp, relics=relics, difficulty=entry_diff)
        payload["deck_cards" if cards else "deck_ids"] = cards if cards else ids
        ratio = hp / max_hp
        hp_bucket = "<0.50" if ratio < 0.5 else "0.50-0.75" if ratio < 0.75 else "0.75-1.00"
        meta = dict(layer=layer, tier=tier, level=name, fingerprint=fingerprint, hp_bucket=hp_bucket,
                    deck_format="instances" if cards else "ids", pool_hit=True)
        strata[tier][name][fingerprint].append((payload, meta))
    if not strata:
        raise ValueError(f"Empty deck auxiliary bucket: layer={layer}, difficulty={difficulty}, "
                         f"excluded={dict(skipped)}")
    return strata, dict(skipped)


def _snapshots(strata, rng):
    """Rotate tiers and levels, drawing deck groups uniformly within each level."""
    tiers = sorted(strata)
    rng.shuffle(tiers)
    levels = {tier: sorted(strata[tier]) for tier in tiers}
    for names in levels.values():
        rng.shuffle(names)
    visited = Counter()
    remaining_decks = {}
    while True:
        for tier in tiers:
            name = levels[tier][visited[tier] % len(levels[tier])]
            visited[tier] += 1
            groups = strata[tier][name]
            key = tier, name
            if not remaining_decks.get(key):
                remaining_decks[key] = sorted(groups)
                rng.shuffle(remaining_decks[key])
            yield rng.choice(groups[remaining_decks[key].pop()])


def collect(env, schedule, model, device, steps, seed, iteration, max_steps=400):
    """Return (records, boot, trunc, metrics) for an exact auxiliary step quota."""
    if steps < 2 or max_steps < 1:
        raise ValueError("Deck auxiliary collection needs >=2 steps and a positive battle cap")
    strata, excluded = schedule
    if not strata:
        raise ValueError("Empty deck auxiliary schedule")
    rng = random.Random(f"deck-aux:{seed}:{iteration}")
    policy_seed = random.Random(f"deck-aux-policy:{seed}:{iteration}").getrandbits(63)
    records, boot, trunc, segments = [], [], [], []
    was_training = model.training
    cuda_devices = list(range(torch.cuda.device_count())) if torch.cuda.is_initialized() else []
    with torch.random.fork_rng(devices=cuda_devices), torch.no_grad():
        torch.random.default_generator.manual_seed(policy_seed)
        if cuda_devices:
            torch.cuda.manual_seed_all(policy_seed)
        model.eval()
        try:
            for payload, meta in _snapshots(strata, rng):
                seed_env = rng.randint(1, 10**9)
                start = len(records)
                masked_actions = rejected_actions = 0
                auto_ends = getattr(env, "auto_ends", 0)
                try:
                    obs = env.reset(seed=seed_env, **payload)
                    if obs["done"]:
                        raise ValueError("reset returned a finished battle")
                    for step in range(1, max_steps + 1):
                        state, actions = _observation(obs)
                        action, logp, value = combat.act(model, state, actions.mask, device, greedy=False)
                        if actions.action_of(action) is None or not actions.mask[action]:
                            raise ValueError("Policy selected an action outside its legal mask")
                        nxt = env.step(actions.action_of(action))
                        ended = bool(nxt["done"])
                        reward_hp = nxt["hp"]
                        if ended:
                            reward_hp = min(payload["hp"], max(0, reward_hp))
                        reward = 4.0 * (reward_hp - obs["hp"]) / payload["max_hp"] - 0.006
                        if ended:
                            if nxt["result"] not in ("胜利", "失败"):
                                raise ValueError(f"Unknown terminal battle result: {nxt['result']!r}")
                            reward += 3.0 if nxt["result"] == "胜利" else -3.0
                        truncated = not ended and (step == max_steps or len(records) + 1 == steps)
                        bootstrap = 0.0
                        if truncated:
                            next_state, _ = _observation(nxt)
                            _, next_value = model(torch.from_numpy(next_state).to(device).unsqueeze(0))
                            bootstrap = float(next_value.item())
                        if not all(map(math.isfinite, (logp, value, reward, bootstrap))):
                            raise ValueError("Non-finite auxiliary logp/value/reward/bootstrap")
                        records.append((state, actions.mask, action, logp, value, reward, ended))
                        boot.append(bootstrap)
                        trunc.append(truncated)
                        masked_actions += int(actions.mask.sum())
                        rejected_actions += not nxt.get("exec", True)
                        obs = nxt
                        if ended or truncated:
                            break
                except (OSError, RuntimeError, ValueError, KeyError, TypeError) as exc:
                    raise RuntimeError(f"Deck auxiliary {meta['level']} seed={seed_env}, "
                                       f"step={len(records) - start}: {exc}") from exc
                segments.append(dict(meta, actions=len(records) - start, terminated=ended,
                                     truncated=truncated, legal_mask_actions=masked_actions,
                                     rejected_actions=rejected_actions,
                                     interventions=getattr(env, "auto_ends", 0) - auto_ends))
                if len(records) == steps:
                    break
        finally:
            model.train(was_training)
    interventions = sum(segment["interventions"] for segment in segments)
    metrics = dict(actions=len(records), segments=len(segments), terminated=sum(rec[-1] for rec in records),
                   truncated=sum(trunc), legal_mask_actions=sum(s["legal_mask_actions"] for s in segments),
                   interventions=interventions, intervention_rate=interventions / len(records),
                   rejected_actions=sum(s["rejected_actions"] for s in segments),
                   pool_hits=len(segments), excluded=excluded, battles=segments)
    metrics["mean_legal_actions"] = metrics["legal_mask_actions"] / len(records)
    for field in ("layer", "tier", "level", "fingerprint", "hp_bucket", "deck_format"):
        metrics[field] = dict(Counter(segment[field] for segment in segments))
    return records, boot, trunc, metrics


def _observation(obs):
    actions = combat.ActionMap(obs)
    if not actions.mask.any():
        raise ValueError("Nonterminal observation has no encodable legal actions")
    state = combat.encode_state(obs)
    if not np.isfinite(state).all():
        raise ValueError("Non-finite encoded battle state")
    return state, actions
