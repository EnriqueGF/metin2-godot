import importlib.util
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "convert_city_terrain_layers.py"
SPEC = importlib.util.spec_from_file_location("convert_city_terrain_layers", MODULE_PATH)
assert SPEC and SPEC.loader
layers = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = layers
SPEC.loader.exec_module(layers)


class ConvertCityTerrainLayersTests(unittest.TestCase):
    def test_read_tile_core_strips_one_texel_border(self):
        side = layers.TILE_RAW_SIDE
        payload = bytearray(side * side)
        for row in range(side):
            for column in range(side):
                payload[row * side + column] = (row * 7 + column) % 251
        with tempfile.NamedTemporaryFile(suffix=".raw") as source:
            source.write(bytes(payload))
            source.flush()
            core = layers.read_tile_core(Path(source.name))
        self.assertEqual(len(core), layers.TILE_CORE * layers.TILE_CORE)
        self.assertEqual(core[0], payload[1 * side + 1])
        self.assertEqual(core[-1], payload[256 * side + 256])

    def test_read_tile_core_rejects_wrong_size(self):
        with tempfile.NamedTemporaryFile(suffix=".raw") as source:
            source.write(b"\x00" * 100)
            source.flush()
            with self.assertRaises(layers.LayerConversionError):
                layers.read_tile_core(Path(source.name))

    def test_write_png_roundtrip_gray(self):
        with tempfile.TemporaryDirectory() as workdir:
            path = Path(workdir) / "test.png"
            data = bytes(range(16))
            layers.write_png(path, 4, 4, data, 1)
            payload = path.read_bytes()
            self.assertTrue(payload.startswith(b"\x89PNG"))
            width, height = struct.unpack(">II", payload[16:24])
            self.assertEqual((width, height), (4, 4))
            idat_offset = payload.index(b"IDAT") + 4
            idat_length = struct.unpack(">I", payload[idat_offset - 8:idat_offset - 4])[0]
            decompressed = zlib.decompress(
                payload[idat_offset:idat_offset + idat_length]
            )
            rows = [decompressed[row * 5:(row + 1) * 5] for row in range(4)]
            for row_index, row in enumerate(rows):
                self.assertEqual(row[0], 0)
                self.assertEqual(row[1:], data[row_index * 4:(row_index + 1) * 4])

    def test_parse_textureset_reads_scales(self):
        content = (
            "TextureSet\n\nTextureCount 2\n"
            "Start Texture001\n    \"d:\\a\\one.dds\"\n    5.0\n    5.0\n"
            "    0.0\n    0.0\n    0\n    0\n    0\nEnd Texture001\n"
            "Start Texture002\n    \"d:\\a\\two.dds\"\n    8.0\n    6.0\n"
            "    0.0\n    0.0\n    0\n    0\n    0\nEnd Texture002\n"
        )
        with tempfile.NamedTemporaryFile(
            mode="w", suffix=".txt", encoding="cp1252", delete=False
        ) as source:
            source.write(content)
            name = source.name
        try:
            textures = layers.parse_textureset(Path(name))
        finally:
            Path(name).unlink()
        self.assertEqual(len(textures), 2)
        self.assertEqual(textures[0]["index"], 1)
        self.assertEqual(textures[1]["u_scale"], 8.0)

    def test_parse_msenv_extracts_groups(self):
        content = (
            "ScriptType EnvrionmentData\n"
            "Group Fog\n{\n    Enable 1\n    NearDistance 5000.0\n"
            "    FarDistance 20000.0\n    Color 0.8 0.9 1.0 1.0\n}\n"
        )
        with tempfile.NamedTemporaryFile(
            mode="w", suffix=".msenv", encoding="cp1252", delete=False
        ) as source:
            source.write(content)
            name = source.name
        try:
            parsed = layers.parse_msenv(Path(name))
        finally:
            Path(name).unlink()
        self.assertIn("Fog", parsed)
        self.assertEqual(parsed["Fog"]["NearDistance"], [5000.0])
        self.assertEqual(parsed["Fog"]["Color"], [0.8, 0.9, 1.0, 1.0])


if __name__ == "__main__":
    unittest.main()
