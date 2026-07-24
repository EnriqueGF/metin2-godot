#!/usr/bin/env python3
"""Contrasta el GameplayCatalog del port contra los protos canónicos convertidos.

Compara el volcado JSON del catálogo (godot/tools/dump_gameplay_catalog.gd)
con generated/gameplay/*.json (tools/convert_gameplay_protos.py). Cada valor
que el catálogo afirma como canónico debe coincidir campo a campo con la
source; los campos listados en `alpha_placeholder_fields` se omiten.

Severidades:
- MISMATCH  -> valor numérico/estructural divergente. Sale con código 1.
- NAME      -> deriva en un nombre visible (es). Aviso: sale 0, pero se lista.
- INFO      -> comparación omitida con motivo (p.ej. DROP_ITEM=0 en el proto).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

MELEE_MOB_FIELDS = {
    # campo del catálogo -> columna de mob_proto
    "level": "level",
    "st": "st",
    "dx": "dx",
    "ht": "ht",
    "base_def": "def",
    "max_hp": "max_hp",
    "damage_min": "damage_min",
    "damage_max": "damage_max",
    "gold_min": "gold_min",
    "gold_max": "gold_max",
    "exp_reward": "exp",
    "source_attack_range": "attack_range",
    "source_aggressive_sight": "aggressive_sight",
    "aggressive_hp_pct": "aggressive_hp_pct",
    "move_speed": "move_speed",
    "regen_cycle": "regen_cycle",
    "regen_percent": "regen_percent",
}
CLASS_STAT_FIELDS = {
    "strength": "st",
    "vitality": "ht",
    "dexterity": "dx",
    "intelligence": "iq",
    "base_max_hp": "max_hp",
    "base_max_sp": "max_sp",
}
ITEM_KIND_BY_TYPE = {
    "ITEM_WEAPON": "equipment",
    "ITEM_ARMOR": "equipment",
    "ITEM_USE": "consumable",
    "ITEM_MATERIAL": "material",
}
EQUIPMENT_SLOT_BY_WEAR = {
    "WEAR_WEAPON": "weapon",
    "WEAR_BODY": "body",
}


class ParityReport:
    def __init__(self) -> None:
        self.checks = 0
        self.mismatches: list[str] = []
        self.name_drifts: list[str] = []
        self.infos: list[str] = []

    def compare(self, context: str, catalog_value: Any, source_value: Any) -> None:
        self.checks += 1
        if catalog_value != source_value:
            self.mismatches.append(
                f"{context}: catálogo={catalog_value!r} source={source_value!r}"
            )

    def compare_name(self, context: str, catalog_value: str, source_value: str) -> None:
        self.checks += 1
        if catalog_value != source_value:
            self.name_drifts.append(
                f"{context}: catálogo={catalog_value!r} source={source_value!r}"
            )

    def info(self, message: str) -> None:
        self.infos.append(message)

    def mismatch(self, message: str) -> None:
        self.checks += 1
        self.mismatches.append(message)


def load_json(path: Path) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def check_progression(report: ParityReport, dump: dict, progression: dict) -> None:
    jobs = progression["job_initial_points"]
    for class_id, stats in dump["class_base_stats"].items():
        job = jobs.get(class_id)
        if job is None:
            report.mismatch(f"class_base_stats[{class_id}]: clase sin fila JobInitialPoints")
            continue
        for catalog_field, source_field in CLASS_STAT_FIELDS.items():
            report.compare(
                f"class_base_stats[{class_id}].{catalog_field}",
                int(stats[catalog_field]),
                job[source_field],
            )
        report.compare(f"hp_per_ht[{class_id}]", int(dump["hp_per_ht"]), job["hp_per_ht"])
        report.compare(f"sp_per_iq[{class_id}]", int(dump["sp_per_iq"]), job["sp_per_iq"])
    report.compare(
        "exp_table",
        [int(value) for value in dump["exp_table"]],
        progression["exp_table"],
    )
    report.compare(
        "exp_loss_percents",
        [int(value) for value in dump["exp_loss_percents"]],
        progression["exp_loss_percents"],
    )
    report.compare(
        "percent_by_delta_level",
        [int(value) for value in dump["percent_by_delta_level"]],
        progression["percent_by_delta_level"],
    )


def check_mobs(report: ParityReport, dump: dict, mobs: dict) -> None:
    for vnum, entry in sorted(dump["mobs"].items(), key=lambda pair: int(pair[0])):
        source = mobs.get(vnum)
        if source is None:
            report.mismatch(f"mob {vnum}: no existe en mob_proto.txt")
            continue
        placeholders = set(entry.get("alpha_placeholder_fields", []))
        for catalog_field, source_field in MELEE_MOB_FIELDS.items():
            if catalog_field in placeholders:
                report.info(f"mob {vnum}.{catalog_field}: alpha_placeholder, omitido")
                continue
            report.compare(
                f"mob {vnum}.{catalog_field}",
                int(entry[catalog_field]),
                source[source_field],
            )
        if "deterministic_drop" in placeholders and source["drop_item"] == 0:
            report.info(
                f"mob {vnum}.drop_vnum: DROP_ITEM=0 en el proto; drop Alpha "
                f"{entry['drop_vnum']} es una desviación registrada"
            )
        else:
            report.compare(f"mob {vnum}.drop_vnum", int(entry["drop_vnum"]), source["drop_item"])
        report.compare_name(f"mob {vnum}.display_name_es", entry["display_name_es"], source["name_es"])
    for vnum in dump["metin_stone_vnums"]:
        source = mobs.get(str(vnum))
        if source is None:
            report.mismatch(f"piedra metin {vnum}: no existe en mob_proto.txt")
        else:
            report.compare(f"piedra metin {vnum}.type", "STONE", source["type"])


def check_npcs(report: ParityReport, dump: dict, mobs: dict) -> None:
    for vnum, entry in sorted(dump["npcs"].items(), key=lambda pair: int(pair[0])):
        source = mobs.get(vnum)
        if source is None:
            report.mismatch(f"npc {vnum}: no existe en mob_proto.txt")
            continue
        report.compare(f"npc {vnum}.type", "NPC", source["type"])
        report.compare_name(f"npc {vnum}.display_name_es", entry["display_name_es"], source["name_es"])
    for vnum in dump["city_patrol_npc_vnums"]:
        if str(vnum) not in mobs:
            report.mismatch(f"patrulla {vnum}: no existe en mob_proto.txt")
        else:
            report.checks += 1


def check_items(report: ParityReport, dump: dict, items: dict) -> None:
    for vnum, entry in sorted(dump["items"].items(), key=lambda pair: int(pair[0])):
        source = items.get(vnum)
        if source is None:
            report.mismatch(f"item {vnum}: no existe en item_proto.txt")
            continue
        expected_kind = ITEM_KIND_BY_TYPE.get(source["type"])
        if expected_kind is None:
            report.info(f"item {vnum}: tipo {source['type']} sin mapeo de kind, omitido")
        else:
            report.compare(f"item {vnum}.kind", entry["kind"], expected_kind)
        expected_slot = EQUIPMENT_SLOT_BY_WEAR.get(source["wear_flag"], "")
        report.compare(f"item {vnum}.equipment_slot", entry["equipment_slot"], expected_slot)
        report.compare(
            f"item {vnum}.stackable",
            bool(entry["stackable"]),
            "ITEM_STACKABLE" in source["flag"],
        )
        if source["type"] == "ITEM_WEAPON":
            # Daño FÍSICO melee = VALUE3/VALUE4 (server battle.cpp:360-361
            # Item_GetDamage -> GetValue(3)/GetValue(4); cliente
            # PythonNetworkStreamPhaseGameActor.cpp:54-58 minPower=GetValue(3)).
            # VALUE1/VALUE2 es el ataque MÁGICO del arma, no el golpe básico.
            report.compare(f"item {vnum}.damage_min", int(entry["damage_min"]), source["value3"])
            report.compare(f"item {vnum}.damage_max", int(entry["damage_max"]), source["value4"])
        if source["type"] == "ITEM_ARMOR" and "defense" in entry:
            report.compare(f"item {vnum}.defense", int(entry["defense"]), source["value1"])
        if "heal_hp" in entry:
            report.compare(f"item {vnum}.heal_hp", int(entry["heal_hp"]), source["value0"])
        if "heal_sp" in entry:
            report.compare(f"item {vnum}.heal_sp", int(entry["heal_sp"]), source["value1"])
        report.compare_name(f"item {vnum}.display_name_es", entry["display_name_es"], source["name_es"])


def check_shop(report: ParityReport, dump: dict, items: dict) -> None:
    for vnum, price in sorted(dump["general_store_offers"].items(), key=lambda pair: int(pair[0])):
        source = items.get(vnum)
        if source is None:
            report.mismatch(f"oferta tienda {vnum}: no existe en item_proto.txt")
            continue
        if source["price_buy"] == 0:
            report.info(
                f"oferta tienda {vnum}: precio 0 en el proto; precio Alpha "
                f"{int(price)} es una desviación registrada"
            )
            continue
        report.compare(f"oferta tienda {vnum}.precio", int(price), source["price_buy"])


def check_skills(report: ParityReport, dump: dict, skills: dict) -> None:
    ticks_per_second = int(dump["skill_ticks_per_second"])
    for vnum, entry in sorted(dump["skills"].items(), key=lambda pair: int(pair[0])):
        source = skills.get(vnum)
        if source is None:
            report.mismatch(f"skill {vnum}: no existe en skilltable.txt")
            continue
        placeholders = set(entry.get("alpha_placeholder_fields", []))
        if source["sp_cost_level1"] is None:
            report.mismatch(f"skill {vnum}: SP_COST_POLY no evaluable {source['sp_cost_poly']!r}")
        elif "sp_cost" in placeholders:
            report.info(f"skill {vnum}.sp_cost: alpha_placeholder, omitido")
        else:
            report.compare(f"skill {vnum}.sp_cost", int(entry["sp_cost"]), source["sp_cost_level1"])
        if source["cooldown_seconds_level1"] is None:
            report.mismatch(f"skill {vnum}: COOLDOWN_POLY no evaluable {source['cooldown_poly']!r}")
        else:
            report.compare(
                f"skill {vnum}.cooldown_ticks",
                int(entry["cooldown_ticks"]),
                int(source["cooldown_seconds_level1"] * ticks_per_second),
            )
        if "power_percent" in placeholders:
            report.info(f"skill {vnum}.power_percent: alpha_placeholder, omitido")


def run(dump_path: Path, generated_dir: Path) -> int:
    dump = load_json(dump_path)
    mobs = load_json(generated_dir / "mob-proto.json")["mobs"]
    items = load_json(generated_dir / "item-proto.json")["items"]
    skills = load_json(generated_dir / "skill-proto.json")["skills"]
    progression = load_json(generated_dir / "progression.json")

    report = ParityReport()
    check_progression(report, dump, progression)
    check_mobs(report, dump, mobs)
    check_npcs(report, dump, mobs)
    check_items(report, dump, items)
    check_shop(report, dump, items)
    check_skills(report, dump, skills)

    for message in report.infos:
        print(f"INFO {message}")
    for message in report.name_drifts:
        print(f"NAME {message}")
    for message in report.mismatches:
        print(f"MISMATCH {message}")
    status = "OK" if not report.mismatches else "FAILED"
    print(
        f"METIN2_GAMEPLAY_PARITY_{status} checks={report.checks} "
        f"mismatches={len(report.mismatches)} name_drifts={len(report.name_drifts)} "
        f"skipped={len(report.infos)}"
    )
    return 0 if not report.mismatches else 1


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--dump",
        type=Path,
        default=repo_root / "generated" / "reports" / "gameplay-catalog-dump.json",
    )
    parser.add_argument(
        "--generated-dir",
        type=Path,
        default=repo_root / "generated" / "gameplay",
    )
    arguments = parser.parse_args()
    return run(arguments.dump, arguments.generated_dir)


if __name__ == "__main__":
    sys.exit(main())
