#!/usr/bin/env python3
"""Convierte las tablas canónicas de gameplay del 0.4.1 a JSON determinista.

Entradas (source canónica, solo lectura):
- server/gamefiles/conf/mob_proto.txt        (cp949, tab-separated)
- server/gamefiles/conf/item_proto.txt       (cp949, tab-separated)
- server/gamefiles/conf/mob_names_es.txt     (latin-1)
- server/gamefiles/conf/item_names_es.txt    (latin-1)
- client/bin/pack/locale_es/locale/es/skilltable.txt (cp949, CRLF)
- server/src/game/src/constants.cpp          (JobInitialPoints, exp_table,
                                              aiExpLossPercents)

Salidas bajo generated/gameplay/ (gitignored): mob-proto.json, item-proto.json,
skill-proto.json, progression.json y manifest.json con sha256 de entradas y
salidas. El puerto Godot debe consumir/contrastar estos JSON, nunca valores
transcritos a mano (ver CLAUDE.md y tools/check_gameplay_parity.py).
"""

from __future__ import annotations

import argparse
import ast
import hashlib
import json
import re
from pathlib import Path
from typing import Any

from audit_sources import load_config

SCHEMA_NAME = "metin2.gameplay_protos"
SCHEMA_VERSION = 1

MOB_INT_COLUMNS = (
    "LEVEL",
    "ST",
    "DX",
    "HT",
    "IQ",
    "DAMAGE_MIN",
    "DAMAGE_MAX",
    "MAX_HP",
    "REGEN_CYCLE",
    "REGEN_PERCENT",
    "GOLD_MIN",
    "GOLD_MAX",
    "EXP",
    "DEF",
    "ATTACK_SPEED",
    "MOVE_SPEED",
    "AGGRESSIVE_HP_PCT",
    "AGGRESSIVE_SIGHT",
    "ATTACK_RANGE",
    "DROP_ITEM",
    "RESURRECTION_VNUM",
    # ENCHANT_* = probabilidad % de aplicar el efecto al golpear (char_resist.cpp:
    # 234-240 ApplyMobAttribute → POINT_*_PCT; NormalAttackAffect battle.cpp:603).
    "ENCHANT_CURSE",
    "ENCHANT_SLOW",
    "ENCHANT_POISON",
    "ENCHANT_STUN",
    "ENCHANT_CRITICAL",
    "ENCHANT_PENETRATE",
)
MOB_TEXT_COLUMNS = ("RANK", "TYPE", "BATTLE_TYPE", "AI_FLAG", "RACE_FLAG", "FOLDER", "ON_CLICK")

# item_proto.txt tiene cabecera parcialmente en coreano: se mapea por posición.
ITEM_COLUMNS = (
    "vnum",
    "name_kr",
    "type",
    "subtype",
    "size",
    "anti_flag",
    "flag",
    "wear_flag",
    "immune_flag",
    "price_buy",
    "price_sell",
    "refine",
    "refine_set",
    "magic_pct",
    "limit_type0",
    "limit_value0",
    "limit_type1",
    "limit_value1",
    "addon_type0",
    "addon_value0",
    "addon_type1",
    "addon_value1",
    "addon_type2",
    "addon_value2",
    "value0",
    "value1",
    "value2",
    "value3",
    "value4",
    "value5",
    "specular",
    "socket",
    "attu_addon",
)
ITEM_INT_FIELDS = {
    "price_buy",
    "price_sell",
    "refine",
    "refine_set",
    "magic_pct",
    "limit_value0",
    "limit_value1",
    "addon_value0",
    "addon_value1",
    "addon_value2",
    "value0",
    "value1",
    "value2",
    "value3",
    "value4",
    "value5",
    "specular",
    "socket",
    "attu_addon",
}

# skilltable.txt (PythonSkill.cpp TABLE_TOKEN_TYPE_*): columnas 1-based usadas.
SKILL_COLUMNS_1BASED = {
    "name_kr": 2,
    "job": 3,
    "affect_poly_target": 7,
    "point_poly": 8,
    "sp_cost_poly": 9,
    "duration_poly": 10,
    "duration_sp_cost_poly": 11,
    "cooldown_poly": 12,
    "flags": 15,
}
# skill_power.txt nivel 1 = 5 -> k = 0.05 (char_skill.cpp:1597).
SKILL_LEVEL1_K = 5 / 100.0

JOB_ORDER = ("warrior", "assassin", "sura", "shaman")
JOB_POINT_FIELDS = (
    "st",
    "ht",
    "dx",
    "iq",
    "max_hp",
    "max_sp",
    "hp_per_ht",
    "sp_per_iq",
    "hp_per_lv_begin",
    "hp_per_lv_end",
    "sp_per_lv_begin",
    "sp_per_lv_end",
    "max_stamina",
    "stamina_per_con",
    "stamina_per_lv_begin",
    "stamina_per_lv_end",
)


class GameplayProtoError(RuntimeError):
    """Entrada canónica no interpretable sin perder semántica."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def parse_int(value: str, context: str) -> int:
    text = value.strip()
    if not text:
        return 0
    try:
        return int(text, 10)
    except ValueError as error:
        raise GameplayProtoError(f"{context}: entero inválido {value!r}") from error


def parse_mob_proto(path: Path) -> dict[str, Any]:
    text = path.read_bytes().decode("cp949", errors="replace")
    lines = [line for line in text.splitlines() if line.strip()]
    if not lines:
        raise GameplayProtoError(f"{path}: vacío")
    header = lines[0].split("\t")
    index = {name.strip(): position for position, name in enumerate(header)}
    for required in ("VNUM",) + MOB_INT_COLUMNS + MOB_TEXT_COLUMNS:
        if required not in index:
            raise GameplayProtoError(f"{path}: falta la columna {required}")
    mobs: dict[str, Any] = {}
    for line in lines[1:]:
        cells = line.split("\t")

        def cell(name: str) -> str:
            position = index[name]
            return cells[position] if position < len(cells) else ""

        vnum = parse_int(cell("VNUM"), f"{path.name} VNUM")
        entry: dict[str, Any] = {"vnum": vnum, "name_kr": cell("NAME").strip()}
        for name in MOB_TEXT_COLUMNS:
            entry[name.lower()] = cell(name).strip()
        for name in MOB_INT_COLUMNS:
            entry[name.lower()] = parse_int(cell(name), f"{path.name} vnum={vnum} {name}")
        mobs[str(vnum)] = entry
    return mobs


def parse_item_proto(path: Path) -> dict[str, Any]:
    text = path.read_bytes().decode("cp949", errors="replace")
    lines = [line for line in text.splitlines() if line.strip()]
    if len(lines) < 2:
        raise GameplayProtoError(f"{path}: vacío")
    items: dict[str, Any] = {}
    for line in lines[1:]:
        cells = line.split("\t")
        if len(cells) < len(ITEM_COLUMNS):
            cells = cells + [""] * (len(ITEM_COLUMNS) - len(cells))
        entry: dict[str, Any] = {}
        vnums: list[int] = []
        for position, name in enumerate(ITEM_COLUMNS):
            raw = cells[position].strip()
            if name == "vnum":
                # El parser original admite rangos A~B (p.ej. peinados): la
                # misma fila define todos los vnums del rango.
                if "~" in raw:
                    begin_text, end_text = raw.split("~", 1)
                    begin = parse_int(begin_text, f"{path.name} vnum")
                    end = parse_int(end_text, f"{path.name} vnum")
                    if end < begin:
                        raise GameplayProtoError(f"{path.name}: rango invertido {raw!r}")
                    vnums = list(range(begin, end + 1))
                    entry["vnum_range"] = raw
                else:
                    vnums = [parse_int(raw, f"{path.name} vnum")]
            elif name in ITEM_INT_FIELDS:
                entry[name] = parse_int(raw, f"{path.name} vnum={vnums} {name}")
            else:
                entry[name] = raw
        for vnum in vnums:
            items[str(vnum)] = {**entry, "vnum": vnum}
    return items


def parse_names(path: Path) -> dict[str, str]:
    text = path.read_bytes().decode("latin-1")
    names: dict[str, str] = {}
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) < 2 or not parts[0].strip().isdigit():
            continue
        names[str(int(parts[0]))] = parts[1].strip()
    return names


def evaluate_poly(poly: str, k: float) -> float | None:
    """Evalúa un polinomio de skilltable (aritmética + variable k).

    Devuelve None si usa variables de combate (atk, lv, number(...)...) que no
    son evaluables de forma estática.
    """
    text = poly.strip()
    if not text:
        return None
    try:
        tree = ast.parse(text, mode="eval")
    except SyntaxError:
        return None
    allowed = (
        ast.Expression,
        ast.BinOp,
        ast.UnaryOp,
        ast.Add,
        ast.Sub,
        ast.Mult,
        ast.Div,
        ast.USub,
        ast.UAdd,
        ast.Constant,
        ast.Name,
        ast.Load,
    )
    for node in ast.walk(tree):
        if not isinstance(node, allowed):
            return None
        if isinstance(node, ast.Name) and node.id != "k":
            return None
        if isinstance(node, ast.Constant) and not isinstance(node.value, (int, float)):
            return None
    return float(eval(compile(tree, "<poly>", "eval"), {"__builtins__": {}}, {"k": k}))


def parse_skilltable(path: Path) -> dict[str, Any]:
    text = path.read_bytes().decode("cp949", errors="replace")
    skills: dict[str, Any] = {}
    for line in text.splitlines():
        cells = line.split("\t")
        if not cells or not cells[0].strip().isdigit():
            continue
        vnum = int(cells[0].strip())

        def cell(position_1based: int) -> str:
            position = position_1based - 1
            return cells[position].strip() if position < len(cells) else ""

        entry: dict[str, Any] = {"vnum": vnum}
        for name, position in SKILL_COLUMNS_1BASED.items():
            entry[name] = cell(position)
        sp_cost = evaluate_poly(entry["sp_cost_poly"], SKILL_LEVEL1_K)
        cooldown = evaluate_poly(entry["cooldown_poly"], SKILL_LEVEL1_K)
        # El servidor trunca a entero al aplicar el coste (char_skill.cpp:2416).
        entry["sp_cost_level1"] = None if sp_cost is None else int(sp_cost)
        entry["cooldown_seconds_level1"] = None if cooldown is None else cooldown
        skills[str(vnum)] = entry
    if not skills:
        raise GameplayProtoError(f"{path}: sin filas de skill")
    return skills


def extract_int_block(text: str, marker: str, context: str) -> list[int]:
    start = text.find(marker)
    if start < 0:
        raise GameplayProtoError(f"{context}: no se encontró {marker!r}")
    open_brace = text.find("{", start)
    close_brace = text.find("};", open_brace)
    if open_brace < 0 or close_brace < 0:
        raise GameplayProtoError(f"{context}: bloque {marker!r} sin llaves")
    block = text[open_brace:close_brace]
    # Descarta comentarios para no capturar números de "// 1 - 10".
    block = re.sub(r"//[^\n]*", "", block)
    block = re.sub(r"/\*.*?\*/", "", block, flags=re.DOTALL)
    return [int(number) for number in re.findall(r"\d+", block)]


def parse_constants(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="replace")
    job_numbers = extract_int_block(text, "JobInitialPoints[JOB_MAX_NUM]", path.name)
    per_job = len(JOB_POINT_FIELDS)
    if len(job_numbers) != per_job * len(JOB_ORDER):
        raise GameplayProtoError(
            f"{path.name}: JobInitialPoints tiene {len(job_numbers)} enteros, "
            f"se esperaban {per_job * len(JOB_ORDER)}"
        )
    job_initial_points = {}
    for job_index, job in enumerate(JOB_ORDER):
        row = job_numbers[job_index * per_job : (job_index + 1) * per_job]
        job_initial_points[job] = dict(zip(JOB_POINT_FIELDS, row))
    exp_table = extract_int_block(text, "const DWORD exp_table[PLAYER_EXP_TABLE_MAX + 1]", path.name)
    exp_loss = extract_int_block(
        text, "const int aiExpLossPercents[PLAYER_EXP_TABLE_MAX + 1]", path.name
    )
    if len(exp_table) != len(exp_loss):
        raise GameplayProtoError(
            f"{path.name}: exp_table ({len(exp_table)}) y aiExpLossPercents "
            f"({len(exp_loss)}) difieren en longitud"
        )
    # % de EXP/drop por delta de nivel mob-jugador (constants.cpp:223-256), índice
    # = clamp((nivel_mob + 15) - nivel_jugador, 0, 30) — constants.h:104-107.
    percent_by_delta = extract_int_block(
        text, "const int aiPercentByDeltaLev[MAX_EXP_DELTA_OF_LEV]", path.name
    )
    if len(percent_by_delta) != 31:
        raise GameplayProtoError(
            f"{path.name}: aiPercentByDeltaLev debe tener 31 entradas, hay "
            f"{len(percent_by_delta)}"
        )
    return {
        "job_initial_points": job_initial_points,
        "exp_table": exp_table,
        "exp_loss_percents": exp_loss,
        "percent_by_delta_level": percent_by_delta,
    }


def parse_mob_groups(path: Path) -> dict[str, Any]:
    """group.txt (cp949): Group { Leader <name> <vnum>; Vnum <id>; k <name> <vnum> }.

    Espejo de CMobManager::LoadGroup (mob_manager.cpp:309): el líder es el
    PRIMER mob spawneado y los miembros van en orden. El nombre es descriptivo.
    """
    raw = path.read_text(encoding="cp949", errors="replace").replace("\r", "")
    groups: dict[str, Any] = {}
    name = ""
    leader = 0
    vnum = 0
    members: list[int] = []
    for line in raw.split("\n"):
        text = line.strip()
        if text.startswith("Group"):
            parts = text.split(None, 1)
            name = parts[1].strip() if len(parts) > 1 else ""
            leader, vnum, members = 0, 0, []
        elif text.startswith("Leader"):
            trailing = re.findall(r"(\d+)\s*$", text)
            if not trailing:
                raise GameplayProtoError(f"group.txt: Leader sin vnum: {text!r}")
            leader = int(trailing[0])
        elif text.startswith("Vnum"):
            digits = re.findall(r"(\d+)", text)
            if not digits:
                raise GameplayProtoError(f"group.txt: Vnum ilegible: {text!r}")
            vnum = int(digits[0])
        elif re.match(r"^\d+[\t ]", text):
            trailing = re.findall(r"(\d+)\s*$", text)
            if trailing:
                members.append(int(trailing[0]))
        elif text.startswith("}"):
            if vnum <= 0 or leader <= 0:
                raise GameplayProtoError(
                    f"group.txt: grupo {name!r} sin vnum o líder"
                )
            groups[str(vnum)] = {
                "name": name,
                "leader": leader,
                "members": members,
            }
    return groups


def parse_mob_group_groups(path: Path) -> dict[str, Any]:
    """group_group.txt (cp949): Group { Vnum <id>; k <group_vnum> <prob> }.

    Espejo de CMobManager::LoadGroupGroup (mob_manager.cpp:248): cada entrada es
    un grupo candidato con probabilidad acumulativa (prob=1 si falta;
    ADD_MOB_GROUP_GROUP_PROB). GetMember elige uno al azar por prob.
    """
    raw = path.read_text(encoding="cp949", errors="replace").replace("\r", "")
    group_groups: dict[str, Any] = {}
    name = ""
    vnum = 0
    entries: list[dict[str, int]] = []
    for line in raw.split("\n"):
        text = line.strip()
        if text.startswith("Group"):
            parts = text.split(None, 1)
            name = parts[1].strip() if len(parts) > 1 else ""
            vnum, entries = 0, []
        elif text.startswith("Vnum"):
            digits = re.findall(r"(\d+)", text)
            if not digits:
                raise GameplayProtoError(f"group_group.txt: Vnum ilegible: {text!r}")
            vnum = int(digits[0])
        elif re.match(r"^\d+[\t ]", text):
            digits = re.findall(r"(\d+)", text)
            if len(digits) >= 2:
                group_vnum = int(digits[1])
                prob = int(digits[2]) if len(digits) >= 3 else 1
                if group_vnum > 0 and prob > 0:
                    entries.append({"group": group_vnum, "prob": prob})
        elif text.startswith("}"):
            if vnum <= 0:
                raise GameplayProtoError(f"group_group.txt: nodo {name!r} sin vnum")
            group_groups[str(vnum)] = {"name": name, "entries": entries}
    return group_groups


def write_json(path: Path, payload: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def convert(config: dict[str, Any], output_dir: Path) -> dict[str, Any]:
    client_root = Path(config["client_root"]).expanduser().resolve()
    server_root = Path(config["server_root"]).expanduser().resolve()
    conf = server_root / "gamefiles" / "conf"
    inputs = {
        "mob_proto": conf / "mob_proto.txt",
        "item_proto": conf / "item_proto.txt",
        "mob_names_es": conf / "mob_names_es.txt",
        "item_names_es": conf / "item_names_es.txt",
        "skilltable_es": client_root
        / "bin"
        / "pack"
        / "locale_es"
        / "locale"
        / "es"
        / "skilltable.txt",
        "constants_cpp": server_root / "src" / "game" / "src" / "constants.cpp",
        "mob_group": server_root / "gamefiles" / "data" / "group.txt",
        "mob_group_group": server_root / "gamefiles" / "data" / "group_group.txt",
    }
    for name, path in inputs.items():
        if not path.is_file():
            raise GameplayProtoError(f"entrada {name} ausente: {path}")

    mobs = parse_mob_proto(inputs["mob_proto"])
    items = parse_item_proto(inputs["item_proto"])
    mob_names = parse_names(inputs["mob_names_es"])
    item_names = parse_names(inputs["item_names_es"])
    skills = parse_skilltable(inputs["skilltable_es"])
    progression = parse_constants(inputs["constants_cpp"])
    mob_groups = parse_mob_groups(inputs["mob_group"])
    mob_group_groups = parse_mob_group_groups(inputs["mob_group_group"])

    for vnum, entry in mobs.items():
        entry["name_es"] = mob_names.get(vnum, "")
    for vnum, entry in items.items():
        entry["name_es"] = item_names.get(vnum, "")

    common = {"schema": SCHEMA_NAME, "schema_version": SCHEMA_VERSION}
    outputs = {
        "mob-proto.json": {**common, "kind": "mob_proto", "mobs": mobs},
        "item-proto.json": {**common, "kind": "item_proto", "items": items},
        "skill-proto.json": {
            **common,
            "kind": "skill_proto",
            "level1_k": SKILL_LEVEL1_K,
            "skills": skills,
        },
        "progression.json": {**common, "kind": "progression", **progression},
        "mob-groups.json": {
            **common,
            "kind": "mob_groups",
            "groups": mob_groups,
            "group_groups": mob_group_groups,
        },
    }
    for filename, payload in outputs.items():
        write_json(output_dir / filename, payload)

    manifest = {
        **common,
        "kind": "manifest",
        "counts": {
            "mobs": len(mobs),
            "items": len(items),
            "skills": len(skills),
            "exp_table_entries": len(progression["exp_table"]),
            "mob_groups": len(mob_groups),
            "mob_group_groups": len(mob_group_groups),
        },
        "inputs": {
            name: {"path": str(path), "sha256": sha256_file(path)}
            for name, path in sorted(inputs.items())
        },
        "outputs": {
            filename: {"sha256": sha256_file(output_dir / filename)}
            for filename in sorted(outputs)
        },
    }
    write_json(output_dir / "manifest.json", manifest)
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    repo_root = Path(__file__).resolve().parent.parent
    parser.add_argument(
        "--config",
        type=Path,
        default=repo_root / "config" / "source-layout.local.json",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=repo_root / "generated" / "gameplay",
    )
    arguments = parser.parse_args()
    manifest = convert(load_config(arguments.config), arguments.output_dir)
    print(
        "GAMEPLAY_PROTOS_OK mobs=%d items=%d skills=%d groups=%d group_groups=%d"
        % (
            manifest["counts"]["mobs"],
            manifest["counts"]["items"],
            manifest["counts"]["skills"],
            manifest["counts"]["mob_groups"],
            manifest["counts"]["mob_group_groups"],
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
