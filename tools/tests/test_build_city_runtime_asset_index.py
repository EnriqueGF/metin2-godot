import importlib.util
import json
import struct
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "build_city_runtime_asset_index.py"
SPEC = importlib.util.spec_from_file_location("build_city_runtime_asset_index", MODULE_PATH)
assert SPEC and SPEC.loader
indexer = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = indexer
SPEC.loader.exec_module(indexer)


class BuildCityRuntimeAssetIndexTests(unittest.TestCase):
    @staticmethod
    def minimal_glb() -> bytes:
        document = json.dumps(
            {"asset": {"version": "2.0"}},
            separators=(",", ":"),
        ).encode("utf-8")
        document += b" " * (-len(document) % 4)
        size = 12 + 8 + len(document)
        return (
            struct.pack("<4sII", b"glTF", 2, size)
            + struct.pack("<I4s", len(document), b"JSON")
            + document
        )

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        (self.root / "config").mkdir()
        (self.root / "generated" / "maps" / "fixture_map").mkdir(parents=True)
        (self.root / "generated" / "assets").mkdir(parents=True)
        self.glb = self.root / "generated" / "assets" / "fixture.glb"
        self.glb.write_bytes(self.minimal_glb())
        self.metadata = self.root / "generated" / "assets" / "metadata.json"
        self.metadata.write_text(
            json.dumps(
                {
                    "art_tool_info": {"units_per_meter": 100},
                    "coordinate_policy": "raw_granny",
                    "meshes": [{"rigid": True}],
                    "model_initial_placement_applied": False,
                    "models": [
                        {
                            "initial_placement": {
                                "flags": 1,
                                "orientation": [0, 0, 0, 1],
                                "position": [0, 0, -2],
                                "scale_shear": [
                                    [1, 0, 0],
                                    [0, 1, 0],
                                    [0, 0, 1],
                                ],
                            },
                            "mesh_indices": [0],
                            "name": "fixture",
                        }
                    ],
                    "totals": {"triangles": 12},
                },
                sort_keys=True,
            ),
            encoding="utf-8",
        )
        self.spec = self.root / "config" / "assets.json"
        self.spec.write_text(
            json.dumps(
                {
                    "assets": [
                        {
                            "extractor_metadata_path": "generated/assets/metadata.json",
                            "glb_path": "generated/assets/fixture.glb",
                            "id": "fixture",
                            "resource": "fixture/model.gr2",
                        }
                    ],
                    "schema_version": 1,
                }
            ),
            encoding="utf-8",
        )
        self.manifest = (
            self.root / "generated" / "maps" / "fixture_map" / "objects_manifest.json"
        )
        self.manifest.write_text(
            json.dumps(
                {
                    "catalog": [
                        {"crc": 11, "selected_resource": "fixture/model.gr2"}
                    ],
                    "instances": [{"crc": 11}, {"crc": 11}],
                    "schema_version": 1,
                    "source": {"city_map": {"map_name": "fixture_map"}},
                    "summary": {"instances": 2},
                },
                sort_keys=True,
            ),
            encoding="utf-8",
        )
        self.output = self.root / "generated" / "city-assets" / "index.json"

    def tearDown(self):
        self.temporary.cleanup()

    def build(self):
        return indexer.build_index(
            self.root,
            self.spec,
            self.root / "generated" / "maps",
            self.output,
        )

    def test_index_is_deterministic_and_counts_selected_resource_placements(self):
        first = self.build()
        indexer.write_index(first, self.output)
        first_bytes = self.output.read_bytes()
        second = self.build()
        indexer.write_index(second, self.output)
        self.assertEqual(self.output.read_bytes(), first_bytes)
        self.assertEqual(second["summary"]["mapped_placements"], 2)
        self.assertEqual(second["summary"]["object_instances"], 2)
        self.assertEqual(second["summary"]["placeholder_placements"], 0)
        self.assertEqual(second["summary"]["mapped_placements_by_map"], {"fixture_map": 2})
        self.assertEqual(second["assets"][0]["crcs"], [11])
        self.assertEqual(second["assets"][0]["glb_path"], "../assets/fixture.glb")

    def test_unreferenced_configured_resource_is_rejected(self):
        spec = json.loads(self.spec.read_text(encoding="utf-8"))
        spec["assets"][0]["resource"] = "fixture/absent.gr2"
        self.spec.write_text(json.dumps(spec), encoding="utf-8")
        with self.assertRaisesRegex(indexer.AssetIndexError, "not selected"):
            self.build()

    def test_non_identity_scale_shear_is_rejected_closed(self):
        metadata = json.loads(self.metadata.read_text(encoding="utf-8"))
        metadata["models"][0]["initial_placement"]["scale_shear"][0][0] = 2
        self.metadata.write_text(json.dumps(metadata), encoding="utf-8")
        with self.assertRaisesRegex(indexer.AssetIndexError, "identity scale/shear"):
            self.build()

    def test_asset_path_outside_generated_is_rejected(self):
        external_glb = self.root / "fixture.glb"
        external_glb.write_bytes(self.minimal_glb())
        spec = json.loads(self.spec.read_text(encoding="utf-8"))
        spec["assets"][0]["glb_path"] = "fixture.glb"
        self.spec.write_text(json.dumps(spec), encoding="utf-8")
        with self.assertRaisesRegex(indexer.AssetIndexError, "outside"):
            self.build()

    def test_invalid_glb_json_is_rejected(self):
        damaged = bytearray(self.minimal_glb())
        damaged[20] = ord("!")
        self.glb.write_bytes(damaged)
        with self.assertRaisesRegex(indexer.AssetIndexError, "GLB JSON"):
            self.build()


if __name__ == "__main__":
    unittest.main()
