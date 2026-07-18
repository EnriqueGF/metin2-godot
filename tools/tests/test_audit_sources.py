import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).resolve().parents[1] / "audit_sources.py"
SPEC = importlib.util.spec_from_file_location("audit_sources", MODULE_PATH)
assert SPEC and SPEC.loader
audit_sources = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = audit_sources
SPEC.loader.exec_module(audit_sources)


class ParserTests(unittest.TestCase):
    def test_normalize_resource_reference(self):
        self.assertEqual(
            audit_sources.normalize_resource_reference(r'D:\\Ymir Work\\Zone\\A\\house.gr2'),
            "ymir work/zone/a/house.gr2",
        )

    def test_parse_area_crcs_ignores_positions_and_count(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "areadata.txt"
            path.write_text(
                "Start Object000\n    1.0 2.0 3.0\n    123456\n"
                "    0.0#0.0#0.0\nEnd Object\nObjectCount 1\n",
                encoding="ascii",
            )
            self.assertEqual(audit_sources.parse_area_crcs(path), [123456])

    def test_setting_projection_normalizes_texture_path(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "setting.txt"
            path.write_text(
                "CellScale 200\nHeightScale 0.5\nMapSize 4 5\n"
                r"BasePosition 409600 896000" + "\n" + r"TextureSet textureset\\metin2_A1.txt" + "\n",
                encoding="ascii",
            )
            result = audit_sources.setting_projection(audit_sources.parse_token_file(path))
            self.assertEqual(result["map_size"], [4, 5])
            self.assertEqual(result["texture_set"], "metin2_a1.txt")

    def test_decode_legacy_cp949(self):
        self.assertEqual(audit_sources.decode_legacy_text("공용".encode("cp949")), "공용")

    def test_resource_index_respects_pack_index_priority(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Index").write_text("patch1 ZIP\nzone ZIP\n", encoding="ascii")
            for overlay in ("Zone", "patch1"):
                resource = root / overlay / "ymir work" / "shared.dds"
                resource.parent.mkdir(parents=True)
                resource.write_bytes(overlay.encode("ascii"))
            _, spellings = audit_sources.build_virtual_resource_index(root)
            self.assertEqual(
                spellings["ymir work/shared.dds"],
                [
                    "patch1/ymir work/shared.dds",
                    "Zone/ymir work/shared.dds",
                ],
            )


if __name__ == "__main__":
    unittest.main()
