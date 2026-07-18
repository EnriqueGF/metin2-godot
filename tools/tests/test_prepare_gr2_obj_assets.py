import importlib.util
import sys
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "prepare_gr2_obj_assets.py"
SPEC = importlib.util.spec_from_file_location("prepare_gr2_obj_assets", MODULE_PATH)
assert SPEC and SPEC.loader
assets = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = assets
SPEC.loader.exec_module(assets)


class PrepareGr2ObjAssetTests(unittest.TestCase):
    def test_map_line_preserves_texture_path_with_spaces(self):
        match = assets.MAP_LINE.match(
            r"map_Kd D:\\Ymir Work\\zone\\a\\building\\hotel 01.dds"
        )
        self.assertIsNotNone(match)
        assert match is not None
        self.assertEqual(match.group("prefix"), "map_Kd ")
        self.assertEqual(
            match.group("path"),
            r"D:\\Ymir Work\\zone\\a\\building\\hotel 01.dds",
        )

    def test_flip_vt_vertical_converts_directx_uvs_to_obj_convention(self):
        obj_text = "mtllib model.mtl\nv 0 0 0\nvt 0.25 0.10\nvt 0.5 0.75 0.0\nf 1 1 1\n"
        flipped, count = assets.flip_vt_vertical(obj_text)
        self.assertEqual(count, 2)
        lines = flipped.splitlines()
        self.assertEqual(lines[2], "vt 0.25 0.9")
        self.assertEqual(lines[3], "vt 0.5 0.25 0.0")
        self.assertEqual(lines[0], "mtllib model.mtl")
        self.assertEqual(lines[4], "f 1 1 1")

    def test_flip_vt_vertical_rejects_untextured_or_malformed_obj(self):
        with self.assertRaises(RuntimeError):
            assets.flip_vt_vertical("v 0 0 0\nf 1 1 1\n")
        with self.assertRaises(RuntimeError):
            assets.flip_vt_vertical("vt 0.25\n")

    def test_safe_texture_name_is_stable_and_avoids_casefold_collision(self):
        occupied: dict[str, str] = {}
        first = assets.safe_texture_name("zone/a/Stone.dds", occupied)
        repeated = assets.safe_texture_name("zone/a/Stone.dds", occupied)
        collision = assets.safe_texture_name("zone/b/stone.dds", occupied)
        self.assertEqual(first, "Stone.png")
        self.assertEqual(repeated, first)
        self.assertNotEqual(collision.casefold(), first.casefold())
        self.assertRegex(collision, r"^stone-[0-9a-f]{10}\.png$")


if __name__ == "__main__":
    unittest.main()
