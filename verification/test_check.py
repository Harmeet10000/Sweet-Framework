"""Negative controls for the verification runner itself. Run after setup.sh all."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import check


class CheckRunner(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.project = self.work / "verification"
        self.project.mkdir(parents=True)
        self.reports = self.project / "reports"
        self.reports.mkdir()
        self.source = check.HERE
        paths = patch.multiple(
            check, ROOT=self.work, HERE=self.project, REPORTS=self.reports
        )
        paths.start()
        self.addCleanup(paths.stop)

    def test_bad_observations(self):
        expected = {0: [0, 0, 0, 0, 0]}
        for rows in ("", "0 3 0 0 0 0", "0 0 0 0 0 0\n0 0 0 0 0 0"):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                check.compare(expected, rows)

    def test_wrong_failure_is_not_a_control(self):
        with self.assertRaisesRegex(ValueError, "wrong-error"):
            check.run(
                "wrong-error",
                [sys.executable, "-c", "raise SystemExit(12)"],
                self.work,
                12,
                "Invariant Agreement is violated",
            )

    def test_timeout(self):
        with self.assertRaises(TimeoutError):
            check.run(
                "timeout",
                [sys.executable, "-c", "import time; time.sleep(2)"],
                self.work,
                timeout=0.02,
            )

    def test_missing_tool(self):
        script = shutil.copy(self.source / "check.py", self.project)
        result = subprocess.run(
            [sys.executable, script, "http"],
            capture_output=True,
            env={**os.environ, "XDG_CACHE_HOME": str(self.work)},
            check=False,
        )
        self.assertEqual(result.returncode, 2)
        self.assertEqual(json.loads(result.stdout)["status"], "inconclusive")

    def test_admitted_proof(self):
        shutil.copytree(self.source / "lean", self.project / "lean")
        module = self.project / "lean/Sweet/Arena.lean"
        text = module.read_text()
        module.write_text(
            text[: text.index("  unfold reserve")]
            + "  sorry\n\n"
            + text[text.index("theorem reset_invalidates") :]
        )
        with self.assertRaisesRegex(ValueError, "untrusted theorem reserve_live"):
            check.arena(self.work)
        self.assertIn("sorryAx", (self.reports / "audit.log").read_text())


if __name__ == "__main__":
    unittest.main()
