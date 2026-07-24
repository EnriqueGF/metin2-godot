"""Tests unitarios del planificador de extracción masiva GR2."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import build_gr2_mass_plan as plan


class HelpersTests(unittest.TestCase):
    def test_sanitize_id(self) -> None:
        self.assertEqual(plan.sanitize_id("A1-009-Hotel"), "a1-009-hotel")
        self.assertEqual(plan.sanitize_id("ob 7 03"), "ob-7-03")
        # Nunca puede empezar por guion ni quedar vacío.
        self.assertTrue(plan.sanitize_id("-raro-")[0].isalnum())
        self.assertTrue(plan.sanitize_id("ñ"))

    def test_resource_path_strips_pack_dir(self) -> None:
        self.assertEqual(
            plan.resource_path("Zone/ymir work/zone/b/obj/hay_01.gr2"),
            "ymir work/zone/b/obj/hay_01.gr2",
        )

    def test_is_skeletal(self) -> None:
        self.assertTrue(plan.is_skeletal("Monster/ymir work/monster/wolf/wolf.gr2"))
        self.assertFalse(plan.is_skeletal("Zone/ymir work/zone/b/obj/hay_01.gr2"))

    def test_character_group_with_ymir_work(self) -> None:
        self.assertEqual(
            plan.character_group("Monster/ymir work/monster/wolf/00.gr2"),
            "Monster/ymir work/monster/wolf",
        )

    def test_character_group_without_ymir_work(self) -> None:
        self.assertEqual(
            plan.character_group("season1/season1/npc/naoki/00.gr2"),
            "season1/season1/npc/naoki",
        )
        self.assertIsNone(plan.character_group("Zone/ymir work/zone/b/obj/hay_01.gr2"))

    def test_motion_id_maps_known_numeric_motions(self) -> None:
        self.assertEqual(plan.motion_id("00"), "general_wait")
        self.assertEqual(plan.motion_id("20"), "general_attack")
        self.assertEqual(plan.motion_id("31"), "motion_31")
        self.assertEqual(plan.motion_id("Wait"), "wait")


class RigidSpecTests(unittest.TestCase):
    def test_batches_are_exactly_ten_with_padding(self) -> None:
        import json
        import tempfile

        pending = [
            {"source_physical": f"Zone/ymir work/zone/b/obj/thing{i:02d}.gr2", "sha256": "ab" * 32}
            for i in range(12)
        ]
        padding = [
            {
                "id": f"pad{i}-pad",
                "resource": f"pad{i}.gr2",
                "source_physical": f"Zone/pad{i}.gr2",
                "source_sha256": "cd" * 32,
                "expected_placements": 0,
                "padding": True,
            }
            for i in range(10)
        ]
        with tempfile.TemporaryDirectory() as tmp:
            units = plan.build_rigid_specs(pending, padding, Path(tmp))
            self.assertEqual([unit["status"] for unit in units], ["pending", "pending"])
            for unit in units:
                spec = json.loads(Path(unit["spec"]).read_text(encoding="utf-8"))
                self.assertEqual(len(spec["assets"]), 10)
                self.assertEqual(spec["expected_additional_placements"], 0)
                ids = [asset["id"] for asset in spec["assets"]]
                self.assertEqual(len(ids), len(set(ids)))


if __name__ == "__main__":
    unittest.main()
