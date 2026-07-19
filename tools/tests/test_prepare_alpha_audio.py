import hashlib
import importlib.util
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS_ROOT = Path(__file__).resolve().parents[1]
if str(TOOLS_ROOT) not in sys.path:
    sys.path.insert(0, str(TOOLS_ROOT))
MODULE_PATH = TOOLS_ROOT / "prepare_alpha_audio.py"
SPEC = importlib.util.spec_from_file_location("prepare_alpha_audio", MODULE_PATH)
assert SPEC and SPEC.loader
audio = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = audio
SPEC.loader.exec_module(audio)


def wav_bytes(payload: bytes = b"\x01\x02\x03\x04") -> bytes:
    return b"RIFF" + b"\x24\x00\x00\x00" + b"WAVE" + b"fmt " + payload


def mp3_bytes(payload: bytes = b"\x00" * 8) -> bytes:
    return b"\xff\xfb\x90\x00" + payload


def fixture_catalog() -> tuple:
    return (
        audio.AudioAssetSpec(
            "bgm_field",
            "bgm",
            "bgm/m2bg.mp3",
            map_ids=(1, 21),
            role="field",
            evidence="fixture",
        ),
        audio.AudioAssetSpec("ui_click", "ui", "sound/ui/click.wav"),
        audio.AudioAssetSpec(
            "sfx_dog_damage_1", "sfx", "sound/monster/stray_dog/damage_1.wav"
        ),
    )


def build_fake_pack(root: Path) -> Path:
    pack = root / "pack"
    # El BGM canónico se resuelve desde bin/BGM (hermano de bin/pack), no desde el
    # overlay del pack: bin/BGM es la biblioteca de música completa del cliente.
    (root / "BGM").mkdir(parents=True)
    (root / "BGM" / "m2bg.mp3").write_bytes(mp3_bytes())
    (pack / "Sound" / "sound" / "ui").mkdir(parents=True)
    (pack / "Sound" / "sound" / "ui" / "click.wav").write_bytes(wav_bytes(b"clic"))
    dog = pack / "Sound" / "sound" / "monster" / "stray_dog"
    dog.mkdir(parents=True)
    (dog / "damage_1.wav").write_bytes(wav_bytes(b"dogd"))
    return pack


class CatalogValidationTests(unittest.TestCase):
    def test_canonical_catalog_is_valid_and_bounded(self):
        audio.validate_catalog(audio.CANONICAL_AUDIO_ASSETS)
        self.assertLessEqual(len(audio.CANONICAL_AUDIO_ASSETS), audio.MAX_ASSETS)
        by_id = {spec.asset_id: spec for spec in audio.CANONICAL_AUDIO_ASSETS}
        # CITY1 (a1/b1/c1) => enter_the_east.mp3; CITY2 (a3/b3/c3) => back_to_back.mp3
        # (server/gamefiles/data/settings.lua). M2BG.mp3 no es la música de ninguna ciudad.
        self.assertEqual(by_id["bgm_city1"].map_ids, (1, 21, 41))
        self.assertEqual(by_id["bgm_city1"].resource, "bgm/enter_the_east.mp3")
        self.assertEqual(by_id["bgm_city2"].map_ids, (3, 23, 43))
        self.assertEqual(by_id["bgm_city2"].resource, "bgm/back_to_back.mp3")
        # Cada uno de los seis mapas City tiene BGM, sin solapes ni huecos.
        covered: set[int] = set()
        for spec in audio.CANONICAL_AUDIO_ASSETS:
            if spec.role == "field":
                self.assertTrue(covered.isdisjoint(spec.map_ids))
                covered.update(spec.map_ids)
        self.assertEqual(covered, set(audio.CITY_MAP_NAMES))
        # La pantalla de login usa login_window.mp3 (no M2BG ni characterselect).
        self.assertEqual(by_id["bgm_intro_login"].resource, "bgm/login_window.mp3")
        self.assertEqual(by_id["bgm_intro_select"].resource, "bgm/characterselect.mp3")

    def test_canonical_catalog_has_faithful_attack_swing_sets(self):
        # El swing sale del modo de arma: puño (hand_*) sin arma, espada 1 mano
        # (w_1h_c_*) con arma. Cada id debe salir del wav canónico correspondiente.
        by_id = {spec.asset_id: spec for spec in audio.CANONICAL_AUDIO_ASSETS}
        expected = {
            "sfx_attack_fist_1": "sound/common/swing/hand_1.wav",
            "sfx_attack_fist_2": "sound/common/swing/hand_2.wav",
            "sfx_attack_sword1h_1": "sound/common/swing/w_1h_c_1.wav",
            "sfx_attack_sword1h_2": "sound/common/swing/w_1h_c_2.wav",
            "sfx_attack_sword1h_3": "sound/common/swing/w_1h_c_3.wav",
        }
        for asset_id, resource in expected.items():
            self.assertIn(asset_id, by_id, asset_id)
            self.assertEqual(by_id[asset_id].resource, resource, asset_id)
            self.assertEqual(by_id[asset_id].category, "sfx", asset_id)
            self.assertTrue(by_id[asset_id].evidence, asset_id)
        # No debe quedar el id de swing genérico anterior (solo espada).
        for stale_id in ("sfx_attack_swing_1", "sfx_attack_swing_2", "sfx_attack_swing_3"):
            self.assertNotIn(stale_id, by_id, stale_id)

    def test_canonical_catalog_has_player_and_event_sounds(self):
        # Voces del jugador (guerrero) + cues de evento del cliente original. Cada id
        # debe salir del wav canónico exacto documentado en su provenance.
        by_id = {spec.asset_id: spec for spec in audio.CANONICAL_AUDIO_ASSETS}
        expected = {
            # Daño y muerte del JUGADOR (guerrero, modo general): 4 daños + 1 muerte.
            "sfx_player_damage_1": ("sfx", "sound/pc/warrior/voice/damage_1.wav"),
            "sfx_player_damage_2": ("sfx", "sound/pc/warrior/voice/damage_2.wav"),
            "sfx_player_damage_3": ("sfx", "sound/pc/warrior/voice/damage_3.wav"),
            "sfx_player_damage_4": ("sfx", "sound/pc/warrior/voice/damage_4.wav"),
            "sfx_player_dead": ("sfx", "sound/pc/warrior/voice/dead_1.wav"),
            # Subir de nivel (banda sonora del efecto EFFECT_LEVELUP).
            "sfx_levelup": ("sfx", "sound/effect/etc/levelup_1/levelup1_1.wav"),
            # Comer poción, dinero (yang), coger y soltar ítem.
            "ui_eat_potion": ("ui", "sound/ui/eat_potion.wav"),
            "ui_money": ("ui", "sound/ui/money.wav"),
            "ui_pick": ("ui", "sound/ui/pick.wav"),
            "ui_drop": ("ui", "sound/ui/drop.wav"),
        }
        for asset_id, (category, resource) in expected.items():
            self.assertIn(asset_id, by_id, asset_id)
            self.assertEqual(by_id[asset_id].category, category, asset_id)
            self.assertEqual(by_id[asset_id].resource, resource, asset_id)
            self.assertTrue(by_id[asset_id].evidence, asset_id)
        # Los sonidos del jugador y de UI no llevan map_ids ni rol (solo BGM).
        for asset_id in expected:
            self.assertEqual(by_id[asset_id].map_ids, (), asset_id)
            self.assertEqual(by_id[asset_id].role, "", asset_id)

    def test_rejects_invalid_catalog_entries(self):
        cases = {
            "empty": (),
            "duplicate_id": (
                audio.AudioAssetSpec("ui_click", "ui", "sound/a.wav"),
                audio.AudioAssetSpec("ui_click", "ui", "sound/b.wav"),
            ),
            "bad_category": (
                audio.AudioAssetSpec("ui_click", "voice", "sound/a.wav"),
            ),
            "bad_extension": (
                audio.AudioAssetSpec("ui_click", "ui", "sound/a.ogg"),
            ),
            "traversal": (
                audio.AudioAssetSpec("ui_click", "ui", "../sound/a.wav"),
            ),
            "absolute": (
                audio.AudioAssetSpec("ui_click", "ui", "/sound/a.wav"),
            ),
            "bgm_without_role": (
                audio.AudioAssetSpec("bgm_x", "bgm", "bgm/a.mp3", map_ids=(1,)),
            ),
            "unknown_map_id": (
                audio.AudioAssetSpec(
                    "bgm_x", "bgm", "bgm/a.mp3", map_ids=(2,), role="field"
                ),
            ),
            "duplicate_map_ids": (
                audio.AudioAssetSpec(
                    "bgm_x", "bgm", "bgm/a.mp3", map_ids=(1, 1), role="field"
                ),
            ),
            "map_ids_on_sfx": (
                audio.AudioAssetSpec("sfx_x", "sfx", "sound/a.wav", map_ids=(1,)),
            ),
            "too_many": tuple(
                audio.AudioAssetSpec(f"sfx_{index}", "sfx", f"sound/{index}.wav")
                for index in range(audio.MAX_ASSETS + 1)
            ),
        }
        for label, catalog in cases.items():
            with self.subTest(label=label):
                with self.assertRaises(audio.AudioPreparationError):
                    audio.validate_catalog(catalog)


class PreparationTests(unittest.TestCase):
    def setUp(self):
        self._temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self._temporary.cleanup)
        self.root = Path(self._temporary.name)
        self.pack = build_fake_pack(self.root)
        self.output = self.root / "generated" / "audio"

    def prepare(self, catalog=None):
        return audio.prepare_audio_assets(
            self.pack,
            self.output,
            catalog=catalog or fixture_catalog(),
            client_commit="a" * 40,
            config_sha256="b" * 64,
        )

    def test_copies_bit_exact_and_writes_manifest(self):
        manifest = self.prepare()
        self.assertEqual(manifest["schema_version"], audio.SCHEMA_VERSION)
        self.assertEqual(manifest["tool"], audio.TOOL_NAME)
        self.assertEqual(manifest["client_commit"], "a" * 40)
        self.assertEqual(len(manifest["assets"]), 3)

        by_id = {record["id"]: record for record in manifest["assets"]}
        bgm = by_id["bgm_field"]
        self.assertEqual(bgm["category"], "bgm")
        self.assertEqual(bgm["resource"], "BGM/m2bg.mp3")
        self.assertEqual(bgm["map_ids"], [1, 21])
        self.assertEqual(bgm["map_names"], ["metin2_map_a1", "metin2_map_b1"])
        self.assertEqual(bgm["output"], "bgm/bgm_field.mp3")
        self.assertNotIn("map_ids", by_id["ui_click"])

        for record in manifest["assets"]:
            published = self.output / record["output"]
            self.assertTrue(published.is_file())
            digest = hashlib.sha256(published.read_bytes()).hexdigest()
            self.assertEqual(digest, record["output_sha256"])
            self.assertEqual(digest, record["source_sha256"])
        self.assertEqual(
            (self.output / "bgm" / "bgm_field.mp3").read_bytes(), mp3_bytes()
        )
        on_disk = json.loads((self.output / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(on_disk, json.loads(json.dumps(manifest)))

    def test_republish_is_deterministic(self):
        self.prepare()
        first = (self.output / "manifest.json").read_bytes()
        self.prepare()
        self.assertEqual((self.output / "manifest.json").read_bytes(), first)

    def test_resolves_resources_case_insensitively(self):
        catalog = (
            audio.AudioAssetSpec("ui_click", "ui", "SOUND/UI/Click.WAV"),
        )
        manifest = self.prepare(catalog=catalog)
        self.assertEqual(manifest["assets"][0]["resource"], "Sound/sound/ui/click.wav")

    def test_fails_closed_on_unresolvable_resource(self):
        catalog = (
            audio.AudioAssetSpec("ui_click", "ui", "sound/ui/missing.wav"),
        )
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare(catalog=catalog)
        self.assertFalse(self.output.exists())

    def test_fails_closed_on_ambiguous_overlay_resource(self):
        duplicate = self.pack / "patch2" / "sound" / "ui"
        duplicate.mkdir(parents=True)
        (duplicate / "click.wav").write_bytes(wav_bytes(b"dup!"))
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()

    def test_fails_closed_on_corrupt_audio_headers(self):
        (self.pack / "Sound" / "sound" / "ui" / "click.wav").write_bytes(b"not audio")
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()
        (self.pack / "Sound" / "sound" / "ui" / "click.wav").write_bytes(wav_bytes())
        (self.root / "BGM" / "m2bg.mp3").write_bytes(b"\x00\x00mp3?")
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()

    def test_fails_closed_on_empty_source_file(self):
        (self.pack / "Sound" / "sound" / "ui" / "click.wav").write_bytes(b"")
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()

    def test_rejects_tampered_managed_output(self):
        self.prepare()
        (self.output / "ui" / "ui_click.wav").write_bytes(wav_bytes(b"evil"))
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()

    def test_rejects_unmanaged_or_foreign_output(self):
        self.output.mkdir(parents=True)
        (self.output / "stray.wav").write_bytes(wav_bytes())
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()
        shutil.rmtree(self.output)
        self.prepare()
        manifest_path = self.output / "manifest.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["tool"] = "otra_herramienta.py"
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaises(audio.AudioPreparationError):
            self.prepare()

    def test_rejects_output_inside_sources(self):
        with self.assertRaises(audio.AudioPreparationError):
            audio.prepare_audio_assets(
                self.pack,
                self.pack / "generated",
                catalog=fixture_catalog(),
                client_commit="a" * 40,
                config_sha256="b" * 64,
            )


class SourceLayoutTests(unittest.TestCase):
    def test_loads_valid_layout_and_hashes_bytes(self):
        with tempfile.TemporaryDirectory() as temporary:
            config_path = Path(temporary) / "layout.json"
            payload = json.dumps(
                {
                    "client_root": "/tmp/cliente",
                    "expected": {"client_commit": "c" * 40},
                }
            ).encode("utf-8")
            config_path.write_bytes(payload)
            config, digest = audio.load_source_layout(config_path)
            self.assertEqual(config["client_root"], "/tmp/cliente")
            self.assertEqual(digest, hashlib.sha256(payload).hexdigest())

    def test_rejects_layouts_without_canonical_commit(self):
        cases = {
            "no_client_root": {"expected": {"client_commit": "c" * 40}},
            "no_commit": {"client_root": "/tmp/cliente"},
            "short_commit": {
                "client_root": "/tmp/cliente",
                "expected": {"client_commit": "abc"},
            },
        }
        for label, payload in cases.items():
            with self.subTest(label=label):
                with tempfile.TemporaryDirectory() as temporary:
                    config_path = Path(temporary) / "layout.json"
                    config_path.write_text(json.dumps(payload), encoding="utf-8")
                    with self.assertRaises(audio.AudioPreparationError):
                        audio.load_source_layout(config_path)


if __name__ == "__main__":
    unittest.main()
