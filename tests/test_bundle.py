import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("chatmind_bundle", ROOT / "tools" / "bundle.py")
bundler = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(bundler)


class BundleTests(unittest.TestCase):
    def test_bundle_is_deterministic(self):
        self.assertEqual(bundler.build(), bundler.build())

    def test_bundle_includes_all_source_modules_and_entrypoint(self):
        output = bundler.build()
        for module_id in bundler.module_files():
            self.assertIn(f'__factories["{module_id}"]', output)
        self.assertIn('__factories["entrypoint"]', output)
        self.assertTrue(output.endswith('__require("entrypoint")\n'))

    def test_bundle_rewrites_runtime_module_paths(self):
        output = bundler.build()
        self.assertNotIn("require(script.Parent", output)
        self.assertIn('__require("modules/models")', output)
        self.assertIn('__require("modules/utils")', output)

    def test_all_source_requires_resolve(self):
        for path in [*bundler.module_files().values(), ROOT / "src" / "main.client.lua"]:
            module_id = "entrypoint" if path.name == "main.client.lua" else f"modules/{path.stem}"
            with self.subTest(path=path):
                bundler.transform(path, module_id, bundler.module_files())


if __name__ == "__main__":
    unittest.main()
