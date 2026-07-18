import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
MODULE_PATH = TOOLS_ROOT / "build_city_gr2_batch_assets.py"
SPEC = importlib.util.spec_from_file_location("build_city_gr2_batch_assets", MODULE_PATH)
assert SPEC and SPEC.loader
batch = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = batch
SPEC.loader.exec_module(batch)


class CityGr2BatchAssetTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.asset = {
            "expected_placements": 2,
            "id": "fixture",
            "resource": "fixture/model.gr2",
            "source_physical": "Zone/fixture/model.gr2",
            "source_sha256": "a" * 64,
        }
        self.metadata = {
            "coordinate_policy": "raw_granny",
            "meshes": [
                {
                    "materials": [{}],
                    "rigid": True,
                    "triangle_groups": [{}],
                }
            ],
            "model_initial_placement_applied": False,
            "models": [{}],
            "totals": {"indices": 3, "meshes": 1, "triangles": 1, "vertices": 3},
        }
        for run in (1, 2):
            run_dir = self.root / "fixture" / f"run-{run}"
            run_dir.mkdir(parents=True)
            (run_dir / "output.obj").write_text("obj\n", encoding="utf-8")
            (run_dir / "output.mtl").write_text("mtl\n", encoding="utf-8")
            (run_dir / "output.json").write_text(
                json.dumps(self.metadata, sort_keys=True), encoding="utf-8"
            )

    def tearDown(self):
        self.temporary.cleanup()

    def test_raw_runs_are_equal_and_rigid(self):
        result = batch.verify_raw_asset(self.root, self.asset)
        self.assertEqual(result["totals"]["triangles"], 1)
        self.assertEqual(result["totals"]["material_groups"], 1)

    def test_raw_hash_mismatch_fails_closed(self):
        (self.root / "fixture" / "run-2" / "output.obj").write_text(
            "changed\n", encoding="utf-8"
        )
        with self.assertRaisesRegex(batch.BatchAssetError, "not deterministic"):
            batch.verify_raw_asset(self.root, self.asset)

    def test_non_rigid_metadata_fails_closed(self):
        self.metadata["meshes"][0]["rigid"] = False
        with self.assertRaisesRegex(batch.BatchAssetError, "non-rigid"):
            batch.validate_metadata(self.metadata, "fixture")

    def test_spec_requires_exact_placement_summary(self):
        spec_path = self.root / "spec.json"
        spec_path.write_text(
            json.dumps(
                {
                    "assets": [self.asset],
                    "expected_additional_placements": 3,
                    "schema": "metin2.city_gr2_rigid_batch",
                    "schema_version": 1,
                }
            ),
            encoding="utf-8",
        )
        with self.assertRaisesRegex(batch.BatchAssetError, "placement total mismatch"):
            batch.load_spec(spec_path)


if __name__ == "__main__":
    unittest.main()
