"""Run the pure Luau tests (tests/luau/*.lua) in the real Luau VM.

Needs a `luau` binary: set LUAU_BIN, or put it on PATH. Build one from
https://github.com/luau-lang/luau (`make luau`). Skipped when it is missing.
"""

import os
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LUAU_TESTS = ROOT / "tests" / "luau"
_CANDIDATE = os.environ.get("LUAU_BIN") or shutil.which("luau")
LUAU = _CANDIDATE if _CANDIDATE and os.path.isfile(_CANDIDATE) else None


@unittest.skipUnless(LUAU, "luau binary not found (set LUAU_BIN or put luau on PATH)")
class LuauVmTests(unittest.TestCase):
    def run_file(self, name: str):
        result = subprocess.run(
            [LUAU, name],
            cwd=LUAU_TESTS,
            capture_output=True,
            text=True,
            timeout=120,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL", result.stdout)

    def test_layout_math_in_real_luau(self):
        self.run_file("layout_test.lua")


if __name__ == "__main__":
    unittest.main()
