import io
import json
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import _eval_seed_plan as plan


class SeedPlan(unittest.TestCase):
    def test_bad_history(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "eval_bad.json"
            with self.assertRaises(ValueError):
                plan.exclusions(Path(tmp))
            for text in ("{", "{}", "[]", "[null]", "[{}]", '[{"seed":true}]',
                         '[{"seed":1,"seed":2}]', '[{"seed":0}]', '[{"seed":1},{"seed":1}]'):
                path.write_text(text, encoding="utf-8")
                with self.subTest(text=text), self.assertRaises(ValueError):
                    plan.read_eval(path)

    def test_whole_panel(self):
        first = plan.panel_seeds(plan.START_SEED)
        result = plan.generate({first[0]: {"history", "reserved"}})
        self.assertTrue(result["ok"])
        self.assertEqual(result["skipped"][0], dict(
            root=0, panel=0, eval_seed=plan.START_SEED, why=["intersect_excluded"],
            hits=1, sample=first[:1], source=["history", "reserved"]))
        self.assertEqual(result["plan"][0]["eval_seed"], plan.START_SEED + 1)

    def test_quarantine_reasons(self):
        before = plan.OUT.read_bytes()
        self.assertEqual(plan.sha(before), plan.FILE_SHA)
        with TemporaryDirectory() as tmp, patch.object(sys, "argv", ["plan"]), \
                patch.object(plan, "exclusions", return_value={239790827: {"extra"}}), \
                patch.object(plan, "generate") as generate:
            changed = Path(tmp) / "changed.json"
            changed.write_bytes(before + b" ")
            with patch.object(plan, "OUT", changed), patch.object(sys, "stderr", io.StringIO()) as err:
                self.assertEqual(plan.main(), 3)
                self.assertIn("frozen file changed; quarantine", err.getvalue())
                self.assertNotIn("frozen_overlap", err.getvalue())
            with patch.object(sys, "stderr", io.StringIO()) as err:
                self.assertEqual(plan.main(), 3)
                hit, stop = err.getvalue().splitlines()
                self.assertEqual(json.loads(hit), dict(
                    root=0, panel=0, eval_seed=121507, why=["frozen_overlap"],
                    hits=1, sample=[239790827], source=["extra"]))
                self.assertEqual(stop, "STOP: retire and preregister")
            generate.assert_not_called()
        self.assertEqual(before, plan.OUT.read_bytes())

    def test_codes(self):
        with patch.object(sys, "argv", ["plan", "--unknown"]):
            self.assertEqual(plan.main(), 1)
        before = plan.OUT.read_bytes()
        with patch.object(sys, "argv", ["plan"]):
            with patch.object(plan, "exclusions", side_effect=PermissionError()), \
                    patch.object(plan, "generate") as generate:
                self.assertEqual(plan.main(), 3)
                generate.assert_not_called()
            with patch.object(plan, "exclusions", return_value={239790827: {"extra"}}), \
                    patch.object(plan, "generate") as generate:
                self.assertEqual(plan.main(), 3)
                generate.assert_not_called()
            with patch.object(plan, "FROZEN", "bad"), patch.object(plan, "exclusions", return_value={}):
                self.assertEqual(plan.main(), 2)
            self.assertEqual(plan.main(), 0)
        self.assertEqual(before, plan.OUT.read_bytes())


if __name__ == "__main__":
    unittest.main()
