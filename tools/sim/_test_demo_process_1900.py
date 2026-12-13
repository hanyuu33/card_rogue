"""Run actual demo entry points in subprocesses. Smoke uses synthetic batches."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import MagicMock

ROOT = Path(__file__).resolve().parent
# label presence by batch, supervision by batch, expected process status
CASES = {
    "verify": ("", (), 0),
    "verify_bad_empty": ("", (), 1),
    "positive": ("111", (1, 2, 3), 0),
    "empty_middle": ("101", (1, None, 3), 0),
    "empty_finite": ("101", (1, 0, 3), 0),
    "missing_middle": ("111", (1, None, 3), 1),
    "missing_key": ("111", (1, "omit", 3), 1),
    "zero": ("111", (0, 2, 3), 1),
    "negative": ("111", (1, 2, -1), 1),
    "nan": ("111", (1, float("nan"), 3), 1),
    "empty_inf": ("101", (1, float("inf"), 3), 1),
    "macro_nan": ("111", (1, 2, 3), 1),
    "no_trigger": ("000", (None, None, None), 1),
}


def child(name):
    flags, losses, _ = CASES[name]
    if not flags:
        if name == "verify_bad_empty":
            import joint_ppo as jp
            real = jp.update_demo
            jp.update_demo = lambda net, opt, labels, **kw: (
                real(net, opt, labels, **kw) if labels else 1.0)
        runpy.run_path(str(ROOT / "_verify_demo_landed.py"), run_name="__main__")
        return

    # Place the only label at the very end of each nonempty batch.
    rows = iter([{"demo_labels": [1] if flag == "1" and i == 5 else []}
                 for flag in flags for i in range(6)])
    stats = iter([dict(macro_steps=6,
                       macro_loss=float("nan") if name == "macro_nan" and i == 1 else 1,
                       **({} if value == "omit" else {"demo_sup_loss": value}))
                  for i, value in enumerate(losses)])
    sys.modules["joint_ppo"] = SimpleNamespace(
        intel=SimpleNamespace(INTEL_ON=True, INTEL_DIM=25, init=MagicMock()),
        start_envs=MagicMock(), episode=lambda args: (next(rows), [1], []),
        train_batch=lambda *args, **kwargs: next(stats))
    for mod in ("macro_ppo", "run_env_client", "torch"):
        sys.modules[mod] = MagicMock()
    runpy.run_path(str(ROOT / "_smoke_demo_patch.py"), run_name="__main__")


def main():
    failures = 0
    for name, (flags, _, expected) in CASES.items():
        with TemporaryDirectory() as tmp:
            p = subprocess.run([sys.executable, "-B", "-X", "utf8",
                                str(Path(__file__).resolve()), name],
                               cwd=tmp if flags else ROOT, capture_output=True,
                               env=dict(os.environ, PYTHONIOENCODING="utf-8",
                                        SIM_INTEL="1", SIM_OBS_CTX="1"), timeout=180)
        out = p.stdout.decode("utf8")
        err = p.stderr.decode("utf8", errors="replace")
        summary = "总结：存在 FAIL" if expected else "总结：全部 PASS"
        ok = (p.returncode == expected and out.count("总结：") == 1
              and out.strip().splitlines()[-1].startswith(summary)
              and "Traceback" not in err and "SMOKE ERROR" not in out)
        if flags:
            ok &= (out.count("iter ") == 3 and f"总示范步采集={flags.count('1')}，" in out
                   and out.count("finite=False") == int(expected and name != "no_trigger")
                   and out.count("[FAIL]") == (2 if name == "no_trigger" else expected))
        else:
            ok &= (out.count("[PASS]") == 11 - expected and out.count("[FAIL]") == expected
                   and (not expected or "[FAIL] 无标签返回0" in out))
        failures += int(not ok)
        print(json.dumps(dict(case=name, expected=expected, rc=p.returncode, ok=ok,
                              stdout=out, stderr=err), ensure_ascii=False), flush=True)
    return int(failures != 0)


if __name__ == "__main__":
    if len(sys.argv) == 2:
        child(sys.argv[1])
    else:
        raise SystemExit(main())
