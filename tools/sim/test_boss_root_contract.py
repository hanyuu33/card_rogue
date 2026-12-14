"""Read-only contract examples for _boss_root_gate.ps1. Never authorizes a run."""
import json
import math
import sys
from pathlib import Path
import unittest

RUNS = Path(__file__).resolve().parent / "runs"


def read(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def boss_map(rows):
    result = {}
    for row in rows:
        seed = row["seed"]
        rooms = row["rooms"]
        n = rooms["boss"]["n"] if "boss" in rooms else 0
        if (type(seed) is not int or seed in result or not isinstance(rooms, dict)
                or type(n) is not int or n < 0):
            raise ValueError("invalid game")
        result[seed] = int(n > 0)
    return result


def example(blocks, load, filename="eval_016.json"):
    # Fixtures only reach the t-test with 12 roots (df=11).
    roots, panels, paths, pairs = {}, set(), set(), set()
    try:
        for block in blocks:
            r, p = str(block["root"]), str(block["panel"])
            if not r.strip() or not p.strip() or (r, p) in pairs:
                raise ValueError("invalid block")
            pairs.add((r, p))
            panels.add(p)
            arms = []
            for key in ("control", "mixed"):
                path = RUNS / block[key] / filename
                if path in paths:
                    raise ValueError("reused arm")
                paths.add(path)
                arms.append(boss_map(load(path)))
            c, t = arms
            keys = block["seeds"]
            row = roots.setdefault(r, {})
            if (not keys or len(keys) != len(c) or set(keys) != c.keys()
                    or c.keys() != t.keys() or row.keys() & c.keys()):
                raise ValueError("unpaired or repeated seed")
            row.update({s: t[s] - c[s] for s in keys})
    except (OSError, TypeError, ValueError, KeyError):
        return 1, "input"
    n = sum(map(len, roots.values()))
    if filename != "eval_016.json" or n < 288 or len(panels) < 2:
        return 3, "design"
    if len(roots) < 12:
        return 3, "k"
    if len(set().union(*roots.values())) != n:
        return 3, "seed_overlap"
    values = [sum(row.values()) / len(row) for row in roots.values()]
    if len(set(values)) == 1:
        return 3, "variance"
    if len(values) != 12:
        raise AssertionError("outside fixture domain")
    mean = sum(values) / 12
    lower = mean - 2.200985160082949 * math.sqrt(sum((v - mean)**2 for v in values) / 132)
    return (0, "pass") if lower > 0 else (2, "fail")


def fixture(k=12, offset=1, overlap=False, layer=1):
    blocks, files = [], {}
    for r in range(k):
        for p in range(2):
            seeds = [32*r + 16*p + j + 1 for j in range(16)]
            if overlap and (r, p) == (1, 1):
                seeds[0] = 1
            block = dict(root=r, panel=p, seeds=seeds)
            for arm in ("control", "mixed"):
                block[arm] = f"case_{r}_{p}_{arm}"
                delta = (r + offset) * (1 if arm == "mixed" else -1)
                files[RUNS / block[arm] / "eval_016.json"] = [
                    dict(seed=s, layer=layer, rooms={"boss": {"n": int(p == 0 and j < delta)}})
                    for j, s in enumerate(seeds)]
            blocks.append(block)
    return blocks, files


class Contract(unittest.TestCase):
    def test_selftest(self):
        self.assertEqual(self.run_case(), (0, "pass"))
        self.assertEqual(self.run_case(offset=-6), (2, "fail"))
        self.assertEqual(self.run_case(k=11), (3, "k"))

    def run_case(self, **kwargs):
        blocks, files = fixture(**kwargs)
        return example(blocks, files.__getitem__)

    def test_disjoint_pass(self):
        self.assertEqual(self.run_case(), (0, "pass"))

    def test_disjoint_fail(self):
        self.assertEqual(self.run_case(offset=-6), (2, "fail"))

    def test_k_before_overlap(self):
        self.assertEqual(self.run_case(k=11, overlap=True), (3, "k"))

    def test_overlap(self):
        for layer in (1, 3):
            self.assertEqual(self.run_case(overlap=True, layer=layer), (3, "seed_overlap"))

    def test_bad_input(self):
        blocks, files = fixture()
        files[RUNS / blocks[0]["mixed"] / "eval_016.json"][0]["seed"] = 999999
        self.assertEqual(example(blocks, files.__getitem__), (1, "input"))

    def test_history(self):
        # History reports ineligibility and completes successfully if all five parse.
        def registered(r, e, c, t):
            keys = list(boss_map(read(RUNS / c / filename)))
            return dict(root=r, panel=e, control=c, mixed=t, seeds=keys)

        filename = "eval_016.json"
        blocks = [registered(r, e, f"deck_aux_C_s{r}_es{e}", f"deck_aux_M_s{r}_es{e}")
                  for r, e in [(121011, 55000), (121011, 55001), (121011, 55002), (121012, 55000)]]
        self.assertEqual(example(blocks, read, filename), (3, "k"))
        filename = "eval_000.json"
        for name in ("dose", "pool"):
            blocks = [dict(b, root=r, panel=b["name"]) for r in (121011, 121012)
                      for b in read(RUNS / f"_{name}_manifest_s{r}.json")]
            self.assertEqual(example(blocks, read, filename), (3, "design"))
        for name, start, first, arm in (("macro_a_v1", 121021, 55014, "update"),
                                        ("cogrowth_v1", 121031, 55018, "mixed")):
            blocks = [registered(r, e, f"{name}/s{r}_control_es{e}", f"{name}/s{r}_{arm}_es{e}")
                      for r in (start, start + 1) for e in range(first, first + 3)]
            self.assertEqual(example(blocks, read, filename), (3, "design"))


def case_code(name):
    if name in ("SelfTest", "History"):
        method = "test_selftest" if name == "SelfTest" else "test_history"
        return 0 if Contract(method).run().wasSuccessful() else 1
    options = {"Pass": {}, "Fail": {"offset": -6}, "Short": {"k": 11, "overlap": True},
               "Overlap": {"overlap": True}, "Layer": {"overlap": True, "layer": 3},
               "Bad": {}}
    if name not in options:
        return 1
    blocks, files = fixture(**options[name])
    if name == "Bad":
        files[RUNS / blocks[0]["mixed"] / "eval_016.json"][0]["seed"] = 999999
    code, reason = example(blocks, files.__getitem__)
    print(reason)
    return code


if __name__ == "__main__":
    sys.exit(case_code(sys.argv[1]) if len(sys.argv) == 2 else 1)
