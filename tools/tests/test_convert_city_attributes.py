import hashlib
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
MODULE_PATH = TOOLS_ROOT / "convert_city_attributes.py"
SPEC = importlib.util.spec_from_file_location("convert_city_attributes", MODULE_PATH)
assert SPEC and SPEC.loader
converter = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = converter
SPEC.loader.exec_module(converter)

FIXTURE_PATH = (
    Path(__file__).parent
    / "fixtures"
    / "attributes"
    / "synthetic_city_v1.json"
)


class IdentityDecompressor:
    def decompress(self, compressed: bytes, expected_size: int) -> bytes:
        if len(compressed) != expected_size:
            raise converter.ConversionError("identity fixture size mismatch")
        return compressed


def load_fixture():
    return json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))


def make_client_payload(fixture):
    side = converter.CLIENT_ATTR_SIDE
    payload = bytearray(side * side)
    covered_rows = set()
    for band in fixture["source_bands"]:
        for y in range(band["y_start"], band["y_end"]):
            payload[y * side : (y + 1) * side] = bytes([band["value"]]) * side
            covered_rows.add(y)
    if covered_rows != set(range(side)):
        raise AssertionError("fixture bands do not cover every row")
    return bytes(payload)


def make_server_payload(client_payload, scale_factor, clear_mask):
    client_side = converter.CLIENT_ATTR_SIDE
    server_side = client_side * scale_factor
    values = []
    for server_y in range(server_side):
        client_y = server_y // scale_factor
        for server_x in range(server_side):
            client_x = server_x // scale_factor
            value = client_payload[client_y * client_side + client_x]
            values.append(value & ~clear_mask)
    return struct.pack(f"<{len(values)}I", *values)


def write_client_attr(path, payload):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(
        struct.pack(
            "<HHH",
            converter.CLIENT_ATTR_MAGIC,
            converter.CLIENT_ATTR_SIDE,
            converter.CLIENT_ATTR_SIDE,
        )
        + payload
    )


def write_identity_server_attr(path, atlas, section_width, section_height):
    width = section_width * converter.SERVER_SECTION_SIDE
    encoded = bytearray(struct.pack("<ii", section_width, section_height))
    for section_y in range(section_height):
        for section_x in range(section_width):
            section = bytearray()
            for local_y in range(converter.SERVER_SECTION_SIDE):
                source_start = (
                    (
                        (section_y * converter.SERVER_SECTION_SIDE + local_y) * width
                        + section_x * converter.SERVER_SECTION_SIDE
                    )
                    * 4
                )
                section.extend(
                    atlas[
                        source_start : source_start
                        + converter.SERVER_SECTION_SIDE * 4
                    ]
                )
            if len(section) != converter.SERVER_SECTION_BYTES:
                raise AssertionError("bad synthetic section")
            encoded.extend(struct.pack("<i", len(section)))
            encoded.extend(section)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(encoded)


def write_settings(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        "\n".join(
            (
                "ScriptType MapSetting",
                "CellScale 200",
                "HeightScale 0.500000",
                "ViewRadius 128",
                "MapSize 1 1",
                "BasePosition 0 0",
                "TextureSet fixture.txt",
                "Environment fixture.msenv",
                "",
            )
        ),
        encoding="utf-8",
    )


class CityAttributeConversionTests(unittest.TestCase):
    def setUp(self):
        self.fixture = load_fixture()
        self.client_payload = make_client_payload(self.fixture)
        projection = self.fixture["server_projection"]
        self.scale_factor = projection["scale_factor"]
        self.server_payload = make_server_payload(
            self.client_payload,
            self.scale_factor,
            projection["clear_mask"],
        )

    def test_read_client_attr_is_exact_and_rejects_trailing_bytes(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "attr.atr"
            write_client_attr(path, self.client_payload)
            self.assertEqual(converter.read_client_attr(path), self.client_payload)
            path.write_bytes(path.read_bytes() + b"x")
            with self.assertRaisesRegex(converter.ConversionError, "expected"):
                converter.read_client_attr(path)

    def test_read_client_attr_rejects_wrong_magic(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "attr.atr"
            write_client_attr(path, self.client_payload)
            encoded = bytearray(path.read_bytes())
            struct.pack_into("<H", encoded, 0, converter.CLIENT_ATTR_MAGIC + 1)
            path.write_bytes(encoded)
            with self.assertRaisesRegex(converter.ConversionError, "invalid.*header"):
                converter.read_client_attr(path)

    def test_server_sections_are_reassembled_in_xy_order(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "server_attr"
            write_identity_server_attr(path, self.server_payload, 4, 4)
            grid = converter.read_server_attr(
                path,
                (4, 4),
                IdentityDecompressor(),
            )
            self.assertEqual((grid.width, grid.height), (512, 512))
            self.assertEqual(grid.data, self.server_payload)
            self.assertEqual(len(grid.compressed_sizes), 16)

    def test_server_attr_rejects_trailing_bytes(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "server_attr"
            write_identity_server_attr(path, self.server_payload, 4, 4)
            path.write_bytes(path.read_bytes() + b"trailing")
            with self.assertRaisesRegex(converter.ConversionError, "trailing bytes"):
                converter.read_server_attr(
                    path,
                    (4, 4),
                    IdentityDecompressor(),
                )

    def test_comparison_accepts_runtime_object_normalization(self):
        comparison = converter.compare_grids(
            self.client_payload,
            256,
            256,
            self.server_payload,
            512,
            512,
            self.scale_factor,
        )
        self.assertTrue(comparison["strict_pass"])
        self.assertEqual(comparison["core_flag_mismatch_cells"], 0)
        self.assertEqual(comparison["static_payload_mismatch_cells"], 0)
        self.assertEqual(comparison["raw_mismatch_cells"], 128 * 256 * 4)

    def test_comparison_diagnoses_core_flag_mismatch(self):
        corrupted = bytearray(self.server_payload)
        first = struct.unpack_from("<I", corrupted, 0)[0]
        struct.pack_into("<I", corrupted, 0, first ^ converter.FLAG_BLOCK)
        comparison = converter.compare_grids(
            self.client_payload,
            256,
            256,
            bytes(corrupted),
            512,
            512,
            self.scale_factor,
        )
        self.assertFalse(comparison["strict_pass"])
        self.assertEqual(comparison["core_flag_mismatch_cells"], 1)
        self.assertEqual(comparison["strict_mismatch_cells"], 1)
        self.assertFalse(comparison["diagnostic_samples_truncated"])
        self.assertEqual(comparison["diagnostic_samples"][0]["server_cell"], [0, 0])

    def test_end_to_end_conversion_is_byte_deterministic(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            client_root = root / "client"
            server_root = root / "server"
            map_name = "synthetic_map"
            client_map = client_root / "bin" / "pack" / "FixturePack" / map_name
            server_map = server_root / "gamefiles" / "data" / "map" / map_name
            write_settings(client_map / "Setting.txt")
            write_settings(server_map / "setting.txt")
            write_client_attr(
                client_map / "000000" / "attr.atr",
                self.client_payload,
            )
            write_identity_server_attr(
                server_map / "server_attr",
                self.server_payload,
                4,
                4,
            )
            config = {
                "client_root": str(client_root),
                "server_root": str(server_root),
                "expected": {
                    "client_commit": "synthetic-client",
                    "server_commit": "synthetic-server",
                },
            }
            spec = converter.CityMap(
                "synthetic_city",
                "Fixture",
                1,
                map_name,
                "FixturePack",
                999,
            )
            first_root = root / "first"
            second_root = root / "second"
            first = converter.convert_map(
                config,
                spec,
                first_root,
                IdentityDecompressor(),
            )
            second = converter.convert_map(
                config,
                spec,
                second_root,
                IdentityDecompressor(),
            )
            self.assertTrue(first["comparison"]["strict_pass"])
            self.assertEqual(first, second)
            for name in (
                "client_attributes_u8.bin",
                "server_attributes_le_u32.bin",
                "collision_manifest.json",
            ):
                first_bytes = (first_root / map_name / name).read_bytes()
                second_bytes = (second_root / map_name / name).read_bytes()
                self.assertEqual(
                    hashlib.sha256(first_bytes).digest(),
                    hashlib.sha256(second_bytes).digest(),
                )


if __name__ == "__main__":
    unittest.main()
