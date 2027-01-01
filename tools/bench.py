#!/usr/bin/env python3
"""Benchmark the AdaptivityAI hot paths in the Lua runtime (needs: pip install lupa).

Prints one BENCH line per measurement. The numbers are for this machine and the
Lua runtime (lupa), not Luau on a phone or PC. Use them to compare two versions
of the code on the same machine, not as absolute game performance.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))

import test_runtime as runtime  # noqa: E402


def main() -> int:
    if runtime.LuaRuntime is None:
        print("lupa is not installed: python -m pip install lupa")
        return 1
    case = runtime.RuntimeTests("run_scenario")
    try:
        case.run_scenario("bench_scenarios.lua")
    finally:
        case.doCleanups()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
