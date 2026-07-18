import importlib.util
import struct
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "convert_city_terrain.py"
SPEC = importlib.util.spec_from_file_location("convert_city_terrain", MODULE_PATH)
assert SPEC and SPEC.loader
converter = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = converter
SPEC.loader.exec_module(converter)


def write_height_tile(path: Path, tile_x: int, tile_y: int, corrupt_left: bool = False) -> None:
    values = [65535] * (converter.RAW_SIDE * converter.RAW_SIDE)
    for local_y in range(converter.CORE_SIDE):
        for local_x in range(converter.CORE_SIDE):
            global_x = tile_x * converter.CELLS_PER_TILE + local_x
            global_y = tile_y * converter.CELLS_PER_TILE + local_y
            value = global_y * 257 + global_x
            if corrupt_left and local_x == 0:
                value += 1
            values[(local_y + 1) * converter.RAW_SIDE + local_x + 1] = value
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(struct.pack(f"<{len(values)}H", *values))


class TerrainConversionTests(unittest.TestCase):
    def test_read_height_core_ignores_padding(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "height.raw"
            write_height_tile(path, 0, 0)
            core = converter.read_height_core(path)
            self.assertEqual(len(core), converter.CORE_SIDE**2)
            self.assertEqual(core[0], 0)
            self.assertEqual(core[converter.CORE_SIDE + 1], 258)

    def test_stitch_height_tiles_verifies_shared_edge(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_height_tile(root / "000000" / "height.raw", 0, 0)
            write_height_tile(root / "001000" / "height.raw", 1, 0)
            samples, dimensions, tiles = converter.stitch_height_tiles(root, [2, 1])
            self.assertEqual(dimensions["width"], 257)
            self.assertEqual(dimensions["height"], 129)
            self.assertEqual(dimensions["overlap_samples_compared"], 129)
            self.assertEqual(dimensions["overlap_samples_equal"], 129)
            self.assertEqual(len(samples), 257 * 129)
            self.assertEqual([item["tile"] for item in tiles], ["000000", "001000"])

    def test_stitch_height_tiles_rejects_seam_mismatch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_height_tile(root / "000000" / "height.raw", 0, 0)
            write_height_tile(root / "001000" / "height.raw", 1, 0, corrupt_left=True)
            with self.assertRaisesRegex(converter.ConversionError, "seam mismatch"):
                converter.stitch_height_tiles(root, [2, 1])

    def test_stitch_height_tiles_can_preserve_first_edge_with_diagnostics(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_height_tile(root / "000000" / "height.raw", 0, 0)
            write_height_tile(root / "001000" / "height.raw", 1, 0, corrupt_left=True)
            samples, dimensions, _ = converter.stitch_height_tiles(
                root,
                [2, 1],
                seam_policy="prefer_first",
            )
            self.assertEqual(dimensions["seam_mismatch_samples"], 129)
            self.assertEqual(dimensions["seam_max_abs_raw_delta"], 1)
            self.assertEqual(dimensions["overlap_samples_equal"], 0)
            self.assertEqual(samples[128], 128)


if __name__ == "__main__":
    unittest.main()
