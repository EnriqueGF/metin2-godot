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
MODULE_PATH = TOOLS_ROOT / "build_character_glb.py"
SPEC = importlib.util.spec_from_file_location("build_character_glb", MODULE_PATH)
assert SPEC and SPEC.loader
builder = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = builder
SPEC.loader.exec_module(builder)


def identity_transform() -> dict:
    return {
        "flags": 7,
        "position": [0.0, 0.0, 0.0],
        "orientation": [0.0, 0.0, 0.0, 1.0],
        "scale_shear": [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]],
    }


def sample_metadata() -> dict:
    root_ibm = [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 1.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, -10.0, 1.0],
    ]
    child_ibm = [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 1.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, -30.0, 1.0],
    ]
    frame = [identity_transform(), identity_transform()]
    return {
        "kind": "character",
        "coordinate_policy": "raw_granny",
        "animation_sample_rate_hz": 30.0,
        "skeleton": {
            "name": "TestSkeleton",
            "bone_count": 2,
            "bones": [
                {
                    "index": 0,
                    "name": "Root",
                    "parent_index": -1,
                    "local_transform": identity_transform(),
                    "inverse_world_4x4_rows": root_ibm,
                },
                {
                    "index": 1,
                    "name": "Child",
                    "parent_index": 0,
                    "local_transform": identity_transform(),
                    "inverse_world_4x4_rows": child_ibm,
                },
            ],
        },
        "meshes": [
            {
                "index": 0,
                "name": "body",
                "rigid": False,
                "vertex_count": 3,
                "index_count": 3,
                "bone_bindings": ["Root", "Child"],
                "materials": [
                    {
                        "binding_index": 0,
                        "name": "skin",
                        "texture_from_file": "",
                        "diffuse_texture_from_file": "",
                        "opacity_texture_from_file": "",
                    }
                ],
                "triangle_groups": [
                    {"material_index": 0, "first_triangle": 0, "triangle_count": 1}
                ],
                "positions": [[0.0, 0.0, 10.0], [1.0, 0.0, 10.0], [0.0, 1.0, 30.0]],
                "normals": [[0.0, 0.0, 1.0], [0.0, 0.0, 1.0], [0.0, 0.0, 1.0]],
                "uvs": [[0.0, 0.0], [1.0, 0.0], [0.0, 1.0]],
                "bone_weights": [[255, 0, 0, 0], [128, 127, 0, 0], [0, 255, 0, 0]],
                "bone_indices": [[0, 0, 0, 0], [0, 1, 0, 0], [1, 0, 0, 0]],
                "indices": [0, 1, 2],
            }
        ],
        "animations": [
            {
                "name": "wait",
                "source": "wait.gr2",
                "duration": 1.0 / 30.0,
                "time_step": 1.0 / 30.0,
                "frame_count": 2,
                "frames": [frame, frame],
            }
        ],
    }


def parse_glb(path: Path) -> dict:
    payload = path.read_bytes()
    magic, version, _total = struct.unpack_from("<III", payload, 0)
    assert magic == 0x46546C67 and version == 2
    json_length, json_type = struct.unpack_from("<II", payload, 12)
    assert json_type == 0x4E4F534A
    return json.loads(payload[20:20 + json_length])


class BuildCharacterGlbTests(unittest.TestCase):
    def build(self) -> tuple[dict, dict]:
        with tempfile.TemporaryDirectory() as workdir:
            work = Path(workdir)
            (work / "client" / "bin" / "pack").mkdir(parents=True)
            config_path = work / "layout.json"
            config_path.write_text(
                json.dumps({"client_root": str(work / "client")}), encoding="utf-8"
            )
            metadata_path = work / "output.json"
            metadata_path.write_text(json.dumps(sample_metadata()), encoding="utf-8")
            output_dir = work / "portable"
            manifest = builder.build_character_glb(
                metadata_path, output_dir, config_path, "magick"
            )
            gltf = parse_glb(output_dir / "model.glb")
            return manifest, gltf

    def test_builds_skinned_glb_with_animations(self):
        manifest, gltf = self.build()
        self.assertEqual(manifest["skeleton"]["bones"], 2)
        self.assertEqual(manifest["totals"]["animations"], ["wait"])
        self.assertEqual(len(gltf["skins"]), 1)
        self.assertEqual(gltf["skins"][0]["joints"], [0, 1])
        self.assertEqual(len(gltf["animations"]), 1)
        # 2 huesos × 3 canales (T, R, S)
        self.assertEqual(len(gltf["animations"][0]["channels"]), 6)
        primitive = gltf["meshes"][0]["primitives"][0]
        for attribute in ("POSITION", "NORMAL", "TEXCOORD_0", "JOINTS_0", "WEIGHTS_0"):
            self.assertIn(attribute, primitive["attributes"])

    def test_rest_pose_derives_from_inverse_bind(self):
        _manifest, gltf = self.build()
        # La raíz debe reposar en la traslación bind (0,0,10), no en la
        # identidad que declara LocalTransform.
        root = next(node for node in gltf["nodes"] if node.get("name") == "Root")
        child = next(node for node in gltf["nodes"] if node.get("name") == "Child")
        self.assertAlmostEqual(root["translation"][2], 10.0, places=4)
        self.assertAlmostEqual(child["translation"][2], 20.0, places=4)

    def test_weights_are_normalized(self):
        _manifest, gltf = self.build()
        weights_accessor = gltf["meshes"][0]["primitives"][0]["attributes"]["WEIGHTS_0"]
        accessor = gltf["accessors"][weights_accessor]
        self.assertEqual(accessor["componentType"], 5126)
        self.assertEqual(accessor["count"], 3)


if __name__ == "__main__":
    unittest.main()
