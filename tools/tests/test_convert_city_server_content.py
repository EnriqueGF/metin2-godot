import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "convert_city_server_content.py"
SPEC = importlib.util.spec_from_file_location(
    "convert_city_server_content", MODULE_PATH
)
assert SPEC and SPEC.loader
content = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = content
SPEC.loader.exec_module(content)


class CityServerContentTests(unittest.TestCase):
    def test_manifest_schema_is_explicit(self):
        self.assertEqual(content.SCHEMA_NAME, "metin2.city_server_content")
        self.assertEqual(content.SCHEMA_VERSION, 1)

    def test_parse_duration_matches_legacy_suffix_accumulation(self):
        self.assertEqual(content.parse_legacy_duration("1h2m3s"), 3723)
        self.assertEqual(content.parse_legacy_duration("15s"), 15)
        self.assertEqual(content.parse_legacy_duration("600"), 0)

    def test_parse_regen_mob_and_aggressive_group(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "regen.txt"
            path.write_text(
                "m 10 20 2 3 0 4 5s 100 1 101\n"
                "ga 30 40 1 1 0 2 1m 75 2 9001 // inline\n",
                encoding="ascii",
            )
            parsed = content.parse_regen_file(
                path,
                "regen.txt",
                1,
                (409600, 896000),
                (1024, 1280),
            )
            self.assertEqual(len(parsed), 2)
            self.assertEqual(parsed[0]["type"], "mob")
            self.assertEqual(parsed[0]["bounds_local_source_units"], [800, 1700, 1200, 2300])
            self.assertEqual(parsed[0]["center_global_source_units"], [410600, 898000])
            self.assertEqual(parsed[0]["center_godot_xz_meters"], [-502.0, 620.0])
            self.assertEqual(parsed[0]["regen_seconds"], 5)
            self.assertTrue(parsed[1]["aggressive"])
            self.assertEqual(parsed[1]["regen_seconds"], 60)

    def test_parse_exception_stops_after_z_section(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "regen.txt"
            path.write_text("e 10 20 2 3 7\n", encoding="ascii")
            parsed = content.parse_regen_file(
                path,
                "regen.txt",
                1,
                (0, 0),
                (100, 100),
            )
            self.assertEqual(parsed[0]["type"], "exception")
            self.assertNotIn("vnum", parsed[0])

    def test_town_general_and_empire_positions(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Town.txt"
            path.write_text(
                "597 682\n597 682\n80 601\n80 601\n",
                encoding="ascii",
            )
            town = content.parse_town(path, (409600, 896000), (1024, 1280))
            self.assertEqual(
                town["general"]["global_source_units"],
                [469300, 964200],
            )
            self.assertEqual(
                town["general"]["godot_xz_meters"],
                [85.0, -42.0],
            )
            self.assertEqual(set(town["by_empire"]), {"Shinsoo", "Chunjo", "Jinno"})


if __name__ == "__main__":
    unittest.main()
