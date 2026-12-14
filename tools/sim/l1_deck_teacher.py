"""Training-only card preferences from counterfactual early-deck profiles."""
from functools import lru_cache

import intel
from power_lt import BANDS


@lru_cache(maxsize=4096)
def profile(deck, hp, max_hp, relic_count):
    # PowerNet uses relic count, current HP fraction and maximum HP.
    p = intel._net.profile(deck, relics=range(relic_count), hp=hp, max_hp=max_hp)
    win, loss = dict(p["win"]), dict(p["loss"])
    return tuple(sum(table[k] for k in BANDS[band]) / len(BANDS[band]) * scale
                 for band in ("normal", "elite")
                 for table, scale in ((win, 1), (loss, -0.01)))


def preference(obs, n):
    run = obs["run"]
    if run["layer"] != 1 or obs["scene"] != "reward":
        return None
    options = obs["opts"][:n]
    card_entries = {o["entry"] for o in options if o.get("op") == "pick"}
    if not card_entries:
        return None
    deck = tuple(sorted(int(c["id"] if isinstance(c, dict) else c) for c in run["deck_ids"]))
    context = (run["hp"], run["max_hp"], len(run.get("relics") or ()))
    candidates = {}
    for i, o in enumerate(options):
        if o.get("entry") not in card_entries:
            continue
        if o.get("op") == "pick" and o.get("card"):
            cards = tuple(sorted((*deck, int(o["card"]))))
        elif o.get("op") == "skip":
            cards = deck
        else:
            continue
        candidates[i] = profile(cards, *context)
    # Supervise only strict Pareto improvements in both encounter bands.
    pairs = []
    for i, better in candidates.items():
        for j, worse in candidates.items():
            if options[i]["entry"] != options[j]["entry"]:
                continue
            diff = [x - y for x, y in zip(better, worse)]
            if min(diff) >= 0 and max(diff) >= 0.02:
                pairs.append((sum(diff), i, j))
    return max(pairs)[1:] if pairs else None
