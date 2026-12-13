"""Observe the real SIM_INTEL=1 smoke at sampling and update boundaries."""
import os
from unittest.mock import patch

import _smoke_demo_patch as smoke


def main():
    if any(os.environ.get(k) != "1" for k in ("SIM_INTEL", "SIM_OBS_CTX")):
        raise RuntimeError("Set SIM_INTEL=1 and SIM_OBS_CTX=1 before starting Python")
    smoke.CHECKPOINTS = smoke.Path("runs/_smoke_demo_intel_191x")
    smoke.CHECKPOINTS.mkdir()
    pick = smoke.mp.pick_action
    update = smoke.J.train_batch
    picks = batches = demos = 0

    def check(g, net):
        width = net.g[0].in_features
        if g.shape != (199,) or width != 199 or not smoke.np.isfinite(g).all():
            raise RuntimeError(f"bad global input {g.shape}, policy width {width}")

    def observe_pick(net, g, *args, **kwargs):
        nonlocal picks
        check(g, net)
        picks += 1
        return pick(net, g, *args, **kwargs)

    def observe_update(batch, net, *args, **kwargs):
        nonlocal batches, demos
        if len(batch) != 6:
            raise RuntimeError("expected six episodes")
        count = 0
        for row, moves, _ in batch:
            for move in moves:
                check(move[0], net)
            for label in row["demo_labels"]:
                check(label[0], net)
                count += 1
        stats = update(batch, net, *args, **kwargs)
        batches += 1
        demos += count
        print(f"width_batch={batches} games=6 labels={count} update={net.g[0].in_features}",
              flush=True)
        return stats

    with patch.object(smoke.mp, "pick_action", observe_pick), \
            patch.object(smoke.J, "train_batch", observe_update):
        rc = smoke.main()
    if rc or batches != 3 or not picks or not demos:
        return 1
    print(f"INTEL_WIDTH_OK picks={picks} labels={demos} width=199")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
