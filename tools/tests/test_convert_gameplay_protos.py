"""Tests de convert_gameplay_protos y check_gameplay_parity con fixtures mínimos."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import check_gameplay_parity
import convert_gameplay_protos as protos

MOB_HEADER = (
    "VNUM\tNAME\tRANK\tTYPE\tBATTLE_TYPE\tLEVEL\tSIZE\tAI_FLAG\tMOUNT_CAPACITY\t"
    "RACE_FLAG\tIMMUNE_FLAG\tEMPIRE\tFOLDER\tON_CLICK\tST\tDX\tHT\tIQ\tDAMAGE_MIN\t"
    "DAMAGE_MAX\tMAX_HP\tREGEN_CYCLE\tREGEN_PERCENT\tGOLD_MIN\tGOLD_MAX\tEXP\tDEF\t"
    "ATTACK_SPEED\tMOVE_SPEED\tAGGRESSIVE_HP_PCT\tAGGRESSIVE_SIGHT\tATTACK_RANGE\t"
    "DROP_ITEM\tRESURRECTION_VNUM\tENCHANT_CURSE\tENCHANT_SLOW\tENCHANT_POISON\t"
    "ENCHANT_STUN\tENCHANT_CRITICAL\tENCHANT_PENETRATE"
)
MOB_ROW_101 = (
    "101\t??\tPAWN\tMONSTER\tMELEE\t1\t\t\t0\tANIMAL\t\t0\tstray_dog\t0\t3\t6\t5\t2\t"
    "20\t24\t126\t6\t7\t18\t27\t15\t4\t100\t100\t0\t2000\t175\t0\t0\t0\t0\t0\t0\t5\t0"
)
ITEM_ROW_10 = (
    "10\tsword\tITEM_WEAPON\tWEAPON_SWORD\t2\tANTI_MUDANG\tITEM_TUNABLE\tWEAR_WEAPON\t"
    "NONE\t0\t0\t11\t1\t15\tLEVEL\t0\tLIMIT_NONE\t0\tAPPLY_ATT_SPEED\t22\tAPPLY_NONE\t"
    "0\tAPPLY_NONE\t0\t0\t15\t19\t13\t15\t0\t0\t1\t0"
)
ITEM_ROW_RANGE = ITEM_ROW_10.replace("10\tsword", "70~72\thair", 1)
SKILL_ROW_1 = (
    "1\tskillname\t1\t1\t1\t0\tHP\t-(1.1*atk+(0.5*atk+1.5*str)*k)\t40+100*k\t\t\t12\t"
    "\t\tATTACK,USE_MELEE_DAMAGE\t\tNONE\t\t"
)
CONSTANTS_SNIPPET = """
TJobInitialPoints JobInitialPoints[JOB_MAX_NUM] =
{
\t{   6,  4,  3,  3,  600,   200,     40,    20,    36, 44,     18, 22,     800,      5,      1, 3  }, // JOB_WARRIOR
\t{   4,  3,  6,  3,  650,   200,     40,    20,    36, 44,     18, 22,     800,      5,      1, 3  }, // JOB_ASSASSIN
\t{   5,  3,  3,  5,  650,   200,     40,    20,    36, 44,     18, 22,     800,      5,      1, 3  }, // JOB_SURA
\t{   3,  4,  3,  6,  700,   200,     40,    20,    36, 44,     18, 22,     800,      5,      1, 3  }  // JOB_SHAMAN
};
const DWORD exp_table[PLAYER_EXP_TABLE_MAX + 1] =
{
\t0,\t//\t0
\t300,
\t800,\t// 1 - 10
};
const int aiExpLossPercents[PLAYER_EXP_TABLE_MAX + 1] =
{
\t0,
\t5, 4, // 1 - 2
};
const int aiPercentByDeltaLev[MAX_EXP_DELTA_OF_LEV] =
{
\t1, 5, 10, 20, 30, 50, 70, 80, 85, 90,
\t92, 94, 96, 98, 100, 100, 105, 110, 115, 120,
\t125, 130, 135, 140, 145, 150, 155, 160, 165, 170,
\t180,
};
"""


def write_fixture(directory: Path, name: str, text: str, encoding: str) -> Path:
    path = directory / name
    path.write_bytes(text.encode(encoding))
    return path


class MobProtoTests(unittest.TestCase):
    def test_parses_columns_and_empty_cells(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(
                Path(tmp), "mob_proto.txt", MOB_HEADER + "\n" + MOB_ROW_101 + "\n", "cp949"
            )
            mobs = protos.parse_mob_proto(path)
        entry = mobs["101"]
        self.assertEqual(entry["level"], 1)
        self.assertEqual(entry["st"], 3)
        self.assertEqual(entry["max_hp"], 126)
        self.assertEqual(entry["gold_min"], 18)
        self.assertEqual(entry["gold_max"], 27)
        self.assertEqual(entry["exp"], 15)
        self.assertEqual(entry["def"], 4)
        self.assertEqual(entry["aggressive_sight"], 2000)
        self.assertEqual(entry["attack_range"], 175)
        self.assertEqual(entry["drop_item"], 0)
        self.assertEqual(entry["folder"], "stray_dog")

    def test_missing_column_is_an_error(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(Path(tmp), "mob_proto.txt", "VNUM\tNAME\n1\tx\n", "cp949")
            with self.assertRaises(protos.GameplayProtoError):
                protos.parse_mob_proto(path)


GROUP_FIXTURE = """Group\tL01_perros
{
\tLeader\tWildhund\t101
\tVnum\t101
\t1\tWildhund\t101
\t2\tWildhund\t101
}
Group\tL03_lobo_perros
{
\tLeader\tWolf\t102
\tVnum\t102
\t1\tWildhund\t101
\t2\tWildhund\t101
}
"""
GROUP_GROUP_FIXTURE = """Group\ta1_01
{
\tVnum\t101
\t1\t101\t1
\t2\t171\t1
}
"""


class MobGroupTests(unittest.TestCase):
    def test_parses_groups_with_leader_and_members(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(Path(tmp), "group.txt", GROUP_FIXTURE, "cp949")
            groups = protos.parse_mob_groups(path)
        self.assertEqual(groups["101"]["leader"], 101)
        self.assertEqual(groups["101"]["members"], [101, 101])
        self.assertEqual(groups["102"]["leader"], 102)
        self.assertEqual(groups["102"]["members"], [101, 101])

    def test_group_without_leader_is_an_error(self) -> None:
        broken = "Group\tx\n{\n\tVnum\t9\n}\n"
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(Path(tmp), "group.txt", broken, "cp949")
            with self.assertRaises(protos.GameplayProtoError):
                protos.parse_mob_groups(path)

    def test_parses_group_groups_with_probs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(Path(tmp), "group_group.txt", GROUP_GROUP_FIXTURE, "cp949")
            group_groups = protos.parse_mob_group_groups(path)
        self.assertEqual(
            group_groups["101"]["entries"],
            [{"group": 101, "prob": 1}, {"group": 171, "prob": 1}],
        )


class ItemProtoTests(unittest.TestCase):
    def test_parses_values_by_position(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(
                Path(tmp), "item_proto.txt", "HEADER\n" + ITEM_ROW_10 + "\n", "cp949"
            )
            items = protos.parse_item_proto(path)
        entry = items["10"]
        self.assertEqual(entry["type"], "ITEM_WEAPON")
        self.assertEqual(entry["wear_flag"], "WEAR_WEAPON")
        self.assertEqual(entry["price_buy"], 0)
        self.assertEqual(entry["value1"], 15)
        self.assertEqual(entry["value2"], 19)

    def test_expands_vnum_ranges(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(
                Path(tmp), "item_proto.txt", "HEADER\n" + ITEM_ROW_RANGE + "\n", "cp949"
            )
            items = protos.parse_item_proto(path)
        self.assertEqual(sorted(items), ["70", "71", "72"])
        self.assertEqual(items["71"]["vnum"], 71)
        self.assertEqual(items["71"]["vnum_range"], "70~72")


class NamesTests(unittest.TestCase):
    def test_reads_latin1_and_skips_header(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(
                Path(tmp), "item_names_es.txt", "VNUM\tNAME\n27001\tPoción Roja(P)\n", "latin-1"
            )
            names = protos.parse_names(path)
        self.assertEqual(names, {"27001": "Poción Roja(P)"})


class SkillTableTests(unittest.TestCase):
    def test_evaluates_level1_polynomials(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = write_fixture(Path(tmp), "skilltable.txt", SKILL_ROW_1 + "\r\n", "cp949")
            skills = protos.parse_skilltable(path)
        entry = skills["1"]
        # 40+100*k con k=0.05 -> 45; cooldown constante 12 s.
        self.assertEqual(entry["sp_cost_level1"], 45)
        self.assertEqual(entry["cooldown_seconds_level1"], 12.0)
        self.assertEqual(entry["point_poly"], "-(1.1*atk+(0.5*atk+1.5*str)*k)")

    def test_poly_with_combat_variables_is_not_evaluable(self) -> None:
        self.assertIsNone(protos.evaluate_poly("-(1.1*atk+str*k)", 0.05))
        self.assertIsNone(protos.evaluate_poly("number(500,700)*k", 0.05))
        self.assertEqual(protos.evaluate_poly("50+130*k", 0.05), 56.5)


class ConstantsTests(unittest.TestCase):
    def test_extracts_jobs_and_tables(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "constants.cpp"
            path.write_text(CONSTANTS_SNIPPET, encoding="utf-8")
            progression = protos.parse_constants(path)
        warrior = progression["job_initial_points"]["warrior"]
        self.assertEqual(warrior["st"], 6)
        self.assertEqual(warrior["max_hp"], 600)
        self.assertEqual(progression["job_initial_points"]["shaman"]["iq"], 6)
        # Los números de los comentarios (// 1 - 10) no deben colarse.
        self.assertEqual(progression["exp_table"], [0, 300, 800])
        self.assertEqual(progression["exp_loss_percents"], [0, 5, 4])


class ParityTests(unittest.TestCase):
    def test_detects_numeric_mismatch_and_name_drift(self) -> None:
        report = check_gameplay_parity.ParityReport()
        dump_mobs = {
            "mobs": {
                "101": {
                    "level": 1,
                    "st": 3,
                    "dx": 6,
                    "ht": 5,
                    "base_def": 4,
                    "max_hp": 999,
                    "damage_min": 20,
                    "damage_max": 24,
                    "gold_min": 18,
                    "gold_max": 27,
                    "exp_reward": 15,
                    "source_attack_range": 175,
                    "source_aggressive_sight": 2000,
                    "aggressive_hp_pct": 0,
                    "move_speed": 100,
                    "regen_cycle": 6,
                    "regen_percent": 7,
                    "drop_vnum": 27001,
                    "display_name_es": "Perro",
                    "alpha_placeholder_fields": ["deterministic_drop"],
                }
            },
            "metin_stone_vnums": [],
        }
        source_mobs = {
            "101": {
                "level": 1,
                "st": 3,
                "dx": 6,
                "ht": 5,
                "def": 4,
                "max_hp": 126,
                "damage_min": 20,
                "damage_max": 24,
                "gold_min": 18,
                "gold_max": 27,
                "exp": 15,
                "attack_range": 175,
                "aggressive_sight": 2000,
                "aggressive_hp_pct": 0,
                "move_speed": 100,
                "regen_cycle": 6,
                "regen_percent": 7,
                "drop_item": 0,
                "name_es": "Perro Salvaje",
                "type": "MONSTER",
            }
        }
        check_gameplay_parity.check_mobs(report, dump_mobs, source_mobs)
        self.assertEqual(len(report.mismatches), 1)
        self.assertIn("max_hp", report.mismatches[0])
        self.assertEqual(len(report.name_drifts), 1)
        # DROP_ITEM=0 con placeholder de drop es INFO, no mismatch.
        self.assertTrue(any("drop" in message for message in report.infos))


if __name__ == "__main__":
    unittest.main()
