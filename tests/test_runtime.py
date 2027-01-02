"""Run the bundled AdaptivityAI inside a real Lua 5.4+ runtime with stubbed Roblox APIs.

Needs the optional `lupa` package (pip install lupa). Skipped when it is missing,
so the normal CI test run is unaffected.
"""

import importlib.util
import json
import re
import shutil
import tempfile
import unittest
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "tests" / "runtime"

try:
    from lupa import LuaRuntime
except ImportError:  # pragma: no cover - optional dependency
    LuaRuntime = None

SPEC = importlib.util.spec_from_file_location("adaptivity_bundle", ROOT / "tools" / "bundle.py")
bundler = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(bundler)


def transpile(src: str) -> str:
    """Luau compound assignment (x += 1) -> plain Lua, so the runtime can execute it."""
    return re.sub(
        r"(?<![=<>~])([A-Za-z_][\w.]*(?:\[[^\]\n]+\])?)\s*([+\-*/])=(?!=)",
        lambda m: f"{m.group(1)} = {m.group(1)} {m.group(2)} ",
        src,
    )


def to_py(t):
    if not hasattr(t, "items"):
        return t
    items = list(t.items())
    keys = sorted(k for k, _ in items)
    if items and all(isinstance(k, int) for k in keys) and keys == list(range(1, len(items) + 1)):
        return [to_py(v) for _, v in sorted(items)]
    return {str(k): to_py(v) for k, v in items}


def to_lua(lua, v):
    if isinstance(v, dict):
        return lua.table_from({k: to_lua(lua, x) for k, x in v.items()})
    if isinstance(v, list):
        return lua.table_from({i + 1: to_lua(lua, x) for i, x in enumerate(v)})
    return v


@unittest.skipUnless(LuaRuntime is not None, "lupa not installed (pip install lupa)")
class RuntimeTests(unittest.TestCase):
    def run_scenario(self, scenario: str, seed: dict[str, str] | None = None):
        fs = Path(tempfile.mkdtemp(prefix="adaptivity-fs-"))
        self.addCleanup(shutil.rmtree, fs, True)
        (fs / "AdaptivityAI" / "brains").mkdir(parents=True)
        for rel, content in (seed or {}).items():
            (fs / rel).write_text(content, encoding="utf-8")

        def real(rel):
            return fs / rel

        lua = LuaRuntime(unpack_returned_tuples=True, register_eval=False)
        api = {
            "readfile": lambda p: real(p).read_text(encoding="utf-8"),
            "writefile": lambda p, d: (real(p).parent.mkdir(parents=True, exist_ok=True), real(p).write_text(d, encoding="utf-8"), None)[-1],
            "isfile": lambda p: real(p).is_file(),
            "isfolder": lambda p: real(p).is_dir(),
            "makefolder": lambda p: real(p).mkdir(parents=True, exist_ok=True),
            "delfile": lambda p: real(p).unlink(),
            "listfiles": lambda p: lua.table_from([f"{p}/{x.name}" for x in sorted(real(p).iterdir())]) if real(p).is_dir() else lua.table_from([]),
            "guid": lambda: str(uuid.uuid4()),
            "jsonenc": lambda v: json.dumps(to_py(v), sort_keys=True),
            "jsondec": lambda s: to_lua(lua, json.loads(s)),
        }
        for name, fn in api.items():
            lua.globals()["__py_" + name] = fn
        lua.execute((RUNTIME / "stubs.lua").read_text(encoding="utf-8"))

        marker = '__require("entrypoint")'
        bundle = transpile(bundler.build()).rstrip()
        self.assertTrue(bundle.endswith(marker))
        program = bundle[: -len(marker)] + marker + "\n" + transpile((RUNTIME / scenario).read_text(encoding="utf-8"))
        lua.execute(program)  # raises on any failed assertion or runtime error
        return fs

    def test_brain_lifecycle(self):
        self.run_scenario("brain_scenarios.lua")

    def test_tuning_and_optimizers(self):
        self.run_scenario("tune_scenarios.lua")

    def test_gui_press_learning_and_replay(self):
        self.run_scenario("ui_scenarios.lua")

    def test_world_touch_learning_and_replay(self):
        self.run_scenario("world_scenarios.lua")

    def test_combat_learning_and_replay(self):
        self.run_scenario("combat_scenarios.lua")

    def test_platforms_cooldowns_and_enemy_behavior(self):
        self.run_scenario("advanced_scenarios.lua")

    def test_training_thinking_speed_and_raycasts(self):
        self.run_scenario("training_scenarios.lua")

    def test_route_markers_raycast_paths_and_clones(self):
        self.run_scenario("route_scenarios.lua")

    def test_hazards_gaps_launch_jumps_and_observer(self):
        self.run_scenario("hazard_scenarios.lua")

    def test_movable_button_fit_and_layout_reset(self):
        self.run_scenario("layout_scenarios.lua")

    def test_brain_export_import_and_first_run_setting(self):
        self.run_scenario("share_scenarios.lua")

    def test_legacy_import(self):
        legacy = (RUNTIME / "legacy_fixture.json").read_text(encoding="utf-8")
        self.run_scenario("legacy_scenarios.lua", seed={"AdaptivityAI/brain_111.json": legacy})


if __name__ == "__main__":
    unittest.main()
