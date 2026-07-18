import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "convert_city_objects.py"
SPEC = importlib.util.spec_from_file_location("convert_city_objects", MODULE_PATH)
assert SPEC and SPEC.loader
objects = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = objects
SPEC.loader.exec_module(objects)


class CityObjectConversionTests(unittest.TestCase):
    def test_parse_area_objects_preserves_rotation_bias_and_portals(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "areadata.txt"
            path.write_text(
                "AreaDataFile\n\n"
                "Start Object000\n"
                "  200.5 -300.25 400.75\n"
                "  4294967295\n"
                "  15.0#30.0#45.0\n"
                "  -12.5\n"
                "  1 2 255\n"
                "End Object\n"
                "ObjectCount 1\n",
                encoding="ascii",
            )
            parsed = objects.parse_area_objects(path)
            self.assertEqual(len(parsed), 1)
            self.assertEqual(parsed[0].index, 0)
            self.assertEqual(parsed[0].crc, 0xFFFFFFFF)
            self.assertEqual(parsed[0].source_position, (200.5, -300.25, 400.75))
            self.assertEqual(
                parsed[0].rotation_yaw_pitch_roll,
                (15.0, 30.0, 45.0),
            )
            self.assertEqual(parsed[0].height_bias, -12.5)
            self.assertEqual(parsed[0].portal_ids, (1, 2, 255))

    def test_parse_legacy_single_rotation_as_roll(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "areadata.txt"
            path.write_text(
                "AreaDataFile\n"
                "Start Object000\n"
                "0 0 0\n1\n90\n0\n"
                "End Object\nObjectCount 1\n",
                encoding="ascii",
            )
            parsed = objects.parse_area_objects(path)
            self.assertEqual(parsed[0].rotation_yaw_pitch_roll, (0.0, 0.0, 90.0))

    def test_parse_rejects_mismatched_count(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "areadata.txt"
            path.write_text("AreaDataFile\nObjectCount 1\n", encoding="ascii")
            with self.assertRaisesRegex(objects.ObjectConversionError, "ObjectCount"):
                objects.parse_area_objects(path)

    def test_source_to_godot_position_centers_and_flips_map_y(self):
        self.assertEqual(
            objects.source_to_godot_position(
                (51200.0, -64000.0, 17500.0),
                -50.0,
                (102400, 128000),
            ),
            [0.0, 174.5, 0.0],
        )

    def test_select_property_resource_rejects_ambiguity(self):
        with self.assertRaisesRegex(objects.ObjectConversionError, "multiple"):
            objects.select_property_resource(
                {"buildingfile": "a.gr2", "effectfile": "b.mse"}
            )


if __name__ == "__main__":
    unittest.main()
