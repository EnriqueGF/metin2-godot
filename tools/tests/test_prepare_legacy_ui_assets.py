import hashlib
import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image


TOOLS_ROOT = Path(__file__).resolve().parents[1]
MODULE_PATH = TOOLS_ROOT / "prepare_legacy_ui_assets.py"
SPEC = importlib.util.spec_from_file_location("prepare_legacy_ui_assets", MODULE_PATH)
assert SPEC and SPEC.loader
assets = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = assets
SPEC.loader.exec_module(assets)


def sub_bytes(
    version: str = "2.0",
    image: str = "atlas.png",
    left: int = 1,
    top: int = 1,
    right: int = 4,
    bottom: int = 3,
) -> bytes:
    return (
        "title subImage\r\n"
        f"version {version}\r\n"
        f'image "{image}"\r\n'
        f"left {left}\r\n"
        f"top {top}\r\n"
        f"right {right}\r\n"
        f"bottom {bottom}\r\n"
    ).encode("ascii")


class SubImageParserTests(unittest.TestCase):
    def test_parses_v1_and_v2_with_exclusive_crop_dimensions(self):
        for version in ("1.0", "2.0"):
            with self.subTest(version=version):
                parsed = assets.parse_sub_image_bytes(
                    sub_bytes(version=version, image="Public.DDS"),
                    "fixture.sub",
                )
                self.assertEqual(parsed.version, version)
                self.assertEqual(parsed.image_reference, "Public.DDS")
                self.assertEqual(parsed.crop_box, (1, 1, 4, 3))
                self.assertEqual(parsed.size, (3, 2))

    def test_rejects_unknown_duplicate_missing_and_unsupported_fields(self):
        cases = {
            "unknown": sub_bytes() + b"mystery 1\n",
            "duplicate": sub_bytes() + b"left 2\n",
            "missing": b"title subImage\nversion 1.0\n",
            "version": sub_bytes(version="3.0"),
            "unquoted_image": sub_bytes().replace(b'"atlas.png"', b"atlas.png"),
            "negative": sub_bytes().replace(b"left 1", b"left -1"),
            "inverted": sub_bytes(left=4, right=1),
            "binary": sub_bytes() + b"\x00",
        }
        for label, data in cases.items():
            with self.subTest(label=label):
                with self.assertRaises(assets.AssetPreparationError):
                    assets.parse_sub_image_bytes(data, f"{label}.sub")


class CaseInsensitiveResolutionTests(unittest.TestCase):
    def test_resolves_components_case_insensitively(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            atlas = root / "Atlas"
            atlas.mkdir()
            expected = atlas / "Public.DDS"
            expected.write_bytes(b"dds")
            self.assertEqual(
                assets.resolve_case_insensitive(root, "atlas/public.dds"),
                expected,
            )

    def test_fails_closed_on_ambiguous_absolute_or_traversal_paths(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            exact = root / "Atlas.dds"
            exact.write_bytes(b"one")
            (root / "atlas.DDS").write_bytes(b"two")
            self.assertEqual(assets.resolve_case_insensitive(root, "Atlas.dds"), exact)
            for reference in ("ATLAS.dds", "../Atlas.dds", "/Atlas.dds", "D:/Atlas.dds"):
                with self.subTest(reference=reference):
                    with self.assertRaises(assets.AssetPreparationError):
                        assets.resolve_case_insensitive(root, reference)

    def test_v1_uses_legacy_ui_root_and_v2_uses_sub_directory(self):
        with tempfile.TemporaryDirectory() as temporary:
            pack = Path(temporary) / "pack"
            ui_root = pack / "etc" / "Ymir Work" / "UI"
            v1_directory = ui_root / "Public"
            v2_directory = pack / "locale_es" / "locale" / "es" / "ui" / "select"
            v1_directory.mkdir(parents=True)
            v2_directory.mkdir(parents=True)
            v1_image = ui_root / "Public.DDS"
            v2_image = v2_directory / "Select.DDS"
            v1_image.write_bytes(b"v1")
            v2_image.write_bytes(b"v2")
            v1_sub = v1_directory / "button.sub"
            v2_sub = v2_directory / "name.sub"
            self.assertEqual(
                assets.resolve_sub_image_source(
                    pack,
                    v1_sub,
                    assets.parse_sub_image_bytes(sub_bytes("1.0", "public.dds")),
                ),
                v1_image,
            )
            self.assertEqual(
                assets.resolve_sub_image_source(
                    pack,
                    v2_sub,
                    assets.parse_sub_image_bytes(sub_bytes("2.0", "select.dds")),
                ),
                v2_image,
            )


class AssetPreparationTests(unittest.TestCase):
    def _make_fixture(self, root: Path) -> tuple[Path, tuple[object, ...]]:
        pack = root / "pack"
        fixture = pack / "Fixture"
        fixture.mkdir(parents=True)
        image_path = fixture / "Atlas.PNG"
        image = Image.new("RGBA", (4, 3))
        for y in range(3):
            for x in range(4):
                image.putpixel((x, y), (x * 40, y * 70, x + y, 255 - x * 10))
        image.save(image_path, format="PNG")
        (fixture / "One.SUB").write_bytes(sub_bytes(image="aTlAs.PnG"))
        catalog = (
            assets.AssetSpec("fixture_one", "fixture/one.sub", "fixture/one.png"),
        )
        return pack, catalog

    def test_crop_manifest_and_rerun_are_deterministic(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack, catalog = self._make_fixture(root)
            output = root / "generated" / "ui"
            first = assets.prepare_assets(
                pack,
                output,
                catalog=catalog,
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            first_manifest_bytes = (output / "manifest.json").read_bytes()
            first_output_hash = hashlib.sha256((output / "fixture/one.png").read_bytes()).hexdigest()
            with Image.open(output / "fixture/one.png") as converted:
                self.assertEqual(converted.mode, "RGBA")
                self.assertEqual(converted.size, (3, 2))
                self.assertEqual(converted.getpixel((0, 0)), (40, 70, 2, 245))
                self.assertEqual(converted.getpixel((2, 1)), (120, 140, 5, 225))

            second = assets.prepare_assets(
                pack,
                output,
                catalog=catalog,
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            self.assertEqual(first, second)
            self.assertEqual(first_manifest_bytes, (output / "manifest.json").read_bytes())
            self.assertEqual(
                first_output_hash,
                hashlib.sha256((output / "fixture/one.png").read_bytes()).hexdigest(),
            )
            manifest = json.loads(first_manifest_bytes)
            entry = manifest["assets"][0]
            self.assertEqual(entry["sub_version"], "2.0")
            self.assertEqual(entry["image_resource"], "Fixture/Atlas.PNG")
            self.assertEqual(entry["crop"]["width"], 3)
            self.assertEqual(entry["output_sha256"], first_output_hash)
            self.assertRegex(entry["sub_sha256"], r"^[0-9a-f]{64}$")
            self.assertRegex(entry["image_sha256"], r"^[0-9a-f]{64}$")

    def test_direct_image_conversion_is_hashed_and_metadata_free(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack, _catalog = self._make_fixture(root)
            catalog = (
                assets.DirectAssetSpec(
                    "fixture_direct",
                    "fixture/atlas.png",
                    "fixture/direct.png",
                ),
            )
            output = root / "generated" / "ui"
            manifest = assets.prepare_assets(
                pack,
                output,
                catalog=catalog,
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            entry = manifest["assets"][0]
            self.assertEqual(entry["direct_resource"], "Fixture/Atlas.PNG")
            self.assertNotIn("sub_resource", entry)
            self.assertEqual(entry["output_size"], [4, 3])
            with Image.open(output / "fixture/direct.png") as converted:
                self.assertEqual(converted.mode, "RGBA")
                self.assertEqual(converted.size, (4, 3))
                self.assertEqual(converted.info, {})

    def test_preflight_error_publishes_nothing(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack, catalog = self._make_fixture(root)
            broken_catalog = catalog + (
                assets.AssetSpec("missing", "fixture/missing.sub", "fixture/missing.png"),
            )
            output = root / "generated" / "ui"
            with self.assertRaises(assets.AssetPreparationError):
                assets.prepare_assets(
                    pack,
                    output,
                    catalog=broken_catalog,
                    client_commit="a" * 40,
                    config_sha256="b" * 64,
                )
            self.assertFalse(output.exists())

    def test_output_directory_symlink_is_rejected_before_conversion(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack, catalog = self._make_fixture(root)
            target = root / "external"
            target.mkdir()
            output = root / "generated" / "ui"
            output.parent.mkdir()
            try:
                output.symlink_to(target, target_is_directory=True)
            except OSError as exc:
                self.skipTest(f"symlinks no disponibles: {exc}")
            with self.assertRaises(assets.AssetPreparationError):
                assets.prepare_assets(
                    pack,
                    output,
                    catalog=catalog,
                    client_commit="a" * 40,
                    config_sha256="b" * 64,
                )
            self.assertEqual(list(target.iterdir()), [])

    def test_refuses_to_replace_modified_or_unmanaged_outputs(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack, catalog = self._make_fixture(root)
            output = root / "generated" / "ui"
            output.mkdir(parents=True)
            sentinel = output / "sentinel.txt"
            sentinel.write_text("user data", encoding="utf-8")
            with self.assertRaises(assets.AssetPreparationError):
                assets.prepare_assets(
                    pack,
                    output,
                    catalog=catalog,
                    client_commit="a" * 40,
                    config_sha256="b" * 64,
                )
            self.assertEqual(sentinel.read_text(encoding="utf-8"), "user data")

            sentinel.unlink()
            output.rmdir()
            assets.prepare_assets(
                pack,
                output,
                catalog=catalog,
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            converted = output / "fixture/one.png"
            converted.write_bytes(b"tampered")
            with self.assertRaises(assets.AssetPreparationError):
                assets.prepare_assets(
                    pack,
                    output,
                    catalog=catalog,
                    client_commit="a" * 40,
                    config_sha256="b" * 64,
                )
            self.assertEqual(converted.read_bytes(), b"tampered")

    def test_managed_output_can_follow_an_expanded_catalog(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack, catalog = self._make_fixture(root)
            output = root / "generated" / "ui"
            assets.prepare_assets(
                pack,
                output,
                catalog=catalog,
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            expanded = catalog + (
                assets.AssetSpec(
                    "fixture_two",
                    "fixture/one.sub",
                    "fixture/two.png",
                ),
            )
            manifest = assets.prepare_assets(
                pack,
                output,
                catalog=expanded,
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            self.assertEqual(len(manifest["assets"]), 2)
            self.assertTrue((output / "fixture/one.png").is_file())
            self.assertTrue((output / "fixture/two.png").is_file())

    def test_canonical_catalog_contains_every_required_spanish_asset(self):
        ids = {spec.asset_id for spec in assets.CANONICAL_ASSETS}
        required = {
            "login_background",
            "select_background",
            "login_board",
            "warrior_label",
            "empire_flag_a",
            "empire_flag_b",
            "empire_flag_c",
            "parameter_slot_00",
            "parameter_slot_01",
            "parameter_slot_03",
            "parameter_slot_05",
        }
        required.update(
            f"button_{size}_{state}"
            for size in ("large", "xlarge", "middle", "small", "xsmall")
            for state in ("01", "02", "03")
        )
        required.update(f"close_button_{state}" for state in ("01", "02", "03"))
        required.update(
            {
                "taskbar_base",
                "taskbar_gauge",
                "taskbar_exp_gauge",
                "taskbar_exp_point",
                "taskbar_slot_base",
                "taskbar_quick_board",
                "taskbar_hp_fill",
                "taskbar_sp_fill",
                "taskbar_st_fill",
                "minimap_frame",
                "minimap_open",
            }
        )
        required.update(f"taskbar_key_{key}" for key in ("1", "2", "3", "4", "f1", "f2", "f3", "f4"))
        required.update(
            f"taskbar_{group}_{state}"
            for group in (
                "mouse",
                "character",
                "inventory",
                "community",
                "system",
                "chat",
                "quick_up",
                "quick_down",
                "send_chat",
            )
            for state in ("01", "02", "03")
        )
        required.update(
            f"vkey_{key}_{state}"
            for key in ("at", "backspace", "enter", "shift", "space", "normal")
            for state in ("01", "02", "03")
        )
        required.update(
            f"minimap_{group}_{state}"
            for group in ("scale_up", "scale_down", "close", "atlas")
            for state in ("default", "over", "down")
        )
        # Ventana de inventario.
        required.update({"inventory_equipment_base", "inventory_money_icon"})
        required.update(
            f"inventory_tab_{size}_{state}"
            for size in ("large", "small")
            for state in ("01", "02", "03")
        )
        # Fondo board 9-slice (base + 4 esquinas + 4 bordes).
        required.add("board_base")
        required.update(
            f"board_corner_{corner}"
            for corner in ("lefttop", "righttop", "leftbottom", "rightbottom")
        )
        required.update(
            f"board_line_{side}" for side in ("top", "bottom", "left", "right")
        )
        # Ventana de personaje.
        required.update({"character_box_face", "character_skill_board"})
        required.update(
            f"character_face_{clazz}"
            for clazz in ("warrior", "assassin", "sura", "shaman")
        )
        required.update(f"character_skill_tab_{state}" for state in ("01", "02", "03"))
        required.update(
            f"character_btn_plus_{state}" for state in ("up", "over", "down")
        )
        required.update(
            f"character_btn_minus_{state}" for state in ("up", "over", "down")
        )
        required.update(
            f"character_label_{label}"
            for label in ("level", "cur_exp", "last_exp", "std", "ext", "uppt")
        )
        required.update(f"character_tab_{index}" for index in ("1", "2", "3", "4"))
        # Pantalla de carga.
        required.update(f"loading_frame_{frame:02d}" for frame in range(24))
        required.update({"loading_gauge_empty", "loading_gauge_full"})
        # Cinturón de acceso rápido (overlay del parche w21).
        required.add("belt_bg")
        required.update(
            f"belt_expand_{state}"
            for state in ("normal", "over", "down", "disabled")
        )
        required.update(
            f"belt_minimize_{state}"
            for state in ("normal", "over", "down", "disabled")
        )
        required.update(f"belt_slot_{state}" for state in ("normal", "disabled"))
        # Iconos de item (un .tga completo por vnum bajo icon/icon/item/): espada,
        # pociones roja P/M/G, azul M/G y los cuatro materiales de loot de campo.
        required.add("item_icon_10")
        required.update(
            f"item_icon_{vnum}"
            for vnum in (27001, 27002, 27003, 27005, 27006, 30028, 30004, 30010, 30038)
        )
        # Cursores del juego (recortes de cursor/*.sub sobre Cursor.dds).
        required.update({"cursor_normal", "cursor_camera"})
        self.assertEqual(ids, required)
        self.assertEqual(len(assets.CANONICAL_ASSETS), 196)

    def test_item_icons_are_registered_as_direct_full_images(self):
        # Los iconos de item se publican como imágenes completas directas (no
        # recortes de un sheet), igual que el cinturón, y salen de sus .tga por
        # vnum. Se verifica el registro exacto y que materializan en el manifest
        # con un tamaño válido al ejecutar la preparación sobre un pack de prueba.
        expected = {
            "item_icon_10": "icon/icon/item/00010.tga",
            "item_icon_27001": "icon/icon/item/27001.tga",
            "item_icon_27002": "icon/icon/item/27002.tga",
            "item_icon_27003": "icon/icon/item/27003.tga",
            "item_icon_27005": "icon/icon/item/27005.tga",
            "item_icon_27006": "icon/icon/item/27006.tga",
            "item_icon_30028": "icon/icon/item/30028.tga",
            "item_icon_30004": "icon/icon/item/30004.tga",
            "item_icon_30010": "icon/icon/item/30010.tga",
            "item_icon_30038": "icon/icon/item/30038.tga",
        }
        by_id = {spec.asset_id: spec for spec in assets.CANONICAL_ASSETS}
        item_specs = []
        for asset_id, image_resource in expected.items():
            spec = by_id.get(asset_id)
            self.assertIsInstance(spec, assets.DirectAssetSpec)
            self.assertEqual(spec.image_resource, image_resource)
            item_specs.append(spec)

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack = root / "pack"
            # La espada es 32×64; las pociones y los materiales son 32×32.
            sizes = {asset_id: (32, 32) for asset_id in expected}
            sizes["item_icon_10"] = (32, 64)
            for spec in item_specs:
                source = pack / spec.image_resource
                source.parent.mkdir(parents=True, exist_ok=True)
                Image.new("RGBA", sizes[spec.asset_id], (10, 20, 30, 255)).save(
                    source, format="TGA"
                )
            output = root / "generated" / "ui"
            manifest = assets.prepare_assets(
                pack,
                output,
                catalog=tuple(item_specs),
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            records = {entry["id"]: entry for entry in manifest["assets"]}
            for asset_id in expected:
                self.assertIn(asset_id, records)
                entry = records[asset_id]
                self.assertEqual(entry["output_size"], list(sizes[asset_id]))
                self.assertGreater(entry["output_size"][0], 0)
                self.assertGreater(entry["output_size"][1], 0)
                self.assertTrue((output / entry["output"]).is_file())

    def test_cursors_are_registered_as_sub_crops_of_cursor_atlas(self):
        # cursor_normal y cursor_camera son recortes 32×32 (v1.0) del atlas
        # etc/ymir work/ui/Cursor.dds. Se verifica el registro exacto y que la
        # preparación resuelve la imagen v1 (Cursor.dds bajo la raíz UI virtual)
        # y publica cada recorte con su alpha intacto.
        expected = {
            "cursor_normal": (
                "etc/ymir work/ui/cursor/cursor.sub",
                (0, 0, 32, 32),
            ),
            "cursor_camera": (
                "etc/ymir work/ui/cursor/cursor_camera_rotate.sub",
                (96, 0, 128, 32),
            ),
        }
        by_id = {spec.asset_id: spec for spec in assets.CANONICAL_ASSETS}
        cursor_specs = []
        for asset_id, (sub_resource, _crop) in expected.items():
            spec = by_id.get(asset_id)
            self.assertIsInstance(spec, assets.AssetSpec)
            self.assertEqual(spec.sub_resource, sub_resource)
            cursor_specs.append(spec)

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pack = root / "pack"
            ui_root = pack / "etc" / "ymir work" / "ui"
            cursor_dir = ui_root / "cursor"
            cursor_dir.mkdir(parents=True)
            # Atlas 256×64 con un gradiente translúcido para que cada recorte y
            # su canal alfa sean distinguibles. Se guarda como Cursor.dds pero el
            # contenido es PNG (Pillow no serializa DDS fiable); el pipeline
            # detecta el formato por magic bytes, no por extensión.
            atlas = Image.new("RGBA", (256, 64))
            for y in range(64):
                for x in range(256):
                    atlas.putpixel((x, y), (x % 256, y * 4, 0, 128 + (x % 128)))
            atlas.save(ui_root / "Cursor.dds", format="PNG")
            (cursor_dir / "cursor.sub").write_bytes(
                sub_bytes("1.0", "Cursor.dds", 0, 0, 32, 32)
            )
            (cursor_dir / "cursor_camera_rotate.sub").write_bytes(
                sub_bytes("1.0", "Cursor.dds", 96, 0, 128, 32)
            )
            output = root / "generated" / "ui"
            manifest = assets.prepare_assets(
                pack,
                output,
                catalog=tuple(cursor_specs),
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )
            records = {entry["id"]: entry for entry in manifest["assets"]}
            for asset_id, (_sub, crop) in expected.items():
                self.assertIn(asset_id, records)
                entry = records[asset_id]
                self.assertEqual(entry["sub_version"], "1.0")
                self.assertEqual(entry["image_reference"], "Cursor.dds")
                self.assertEqual(entry["output_size"], [32, 32])
                converted_path = output / entry["output"]
                self.assertTrue(converted_path.is_file())
                with Image.open(converted_path) as converted:
                    self.assertEqual(converted.mode, "RGBA")
                    self.assertEqual(converted.size, (32, 32))
                    self.assertEqual(
                        converted.getpixel((0, 0)),
                        atlas.getpixel((crop[0], crop[1])),
                    )


class SourceLayoutTests(unittest.TestCase):
    def test_default_config_prefers_local_then_example(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = root / "config"
            config.mkdir()
            example = config / "source-layout.example.json"
            example.write_text("{}", encoding="utf-8")
            self.assertEqual(assets.default_config_path(root), example)
            local = config / "source-layout.local.json"
            local.write_text("{}", encoding="utf-8")
            self.assertEqual(assets.default_config_path(root), local)

    def test_source_layout_requires_pinned_client_commit(self):
        with tempfile.TemporaryDirectory() as temporary:
            config = Path(temporary) / "source-layout.json"
            config.write_text(json.dumps({"client_root": "/tmp/client"}), encoding="utf-8")
            with self.assertRaises(assets.AssetPreparationError):
                assets.load_source_layout(config)


if __name__ == "__main__":
    unittest.main()
