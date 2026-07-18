#!/usr/bin/env python3
"""Convierte Town y tablas regen de las seis City1/City2 a contenido autoritativo."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path
from typing import Any, Iterable

from audit_sources import CITY_MAPS, find_child_casefold, load_config, parse_token_file, setting_projection


REGEN_FILES = ("npc.txt", "regen.txt", "stone.txt", "boss.txt")
SCHEMA_NAME = "metin2.city_server_content"
SCHEMA_VERSION = 1
REGEN_TYPES = {
    "m": "mob",
    "g": "group",
    "ga": "group_aggressive",
    "e": "exception",
    "r": "group_group",
    "s": "anywhere",
}


class ServerContentError(RuntimeError):
    """Entrada de servidor no interpretable sin perder semántica."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def parse_legacy_duration(value: str) -> int:
    """Replica la acumulación h/m/s de regen.cpp, incluidos dígitos sin sufijo."""
    seconds = 0
    pending = 0
    for character in value:
        if character.isdigit():
            pending = pending * 10 + int(character)
        elif character == "h":
            seconds += pending * 3600
            pending = 0
        elif character == "m":
            seconds += pending * 60
            pending = 0
        elif character == "s":
            seconds += pending
            pending = 0
        else:
            raise ServerContentError(f"invalid regen duration {value!r}")
    return seconds


def parse_integer(value: str, context: str, minimum: int = 0) -> int:
    try:
        parsed = int(value, 10)
    except ValueError as error:
        raise ServerContentError(f"{context}: invalid integer {value!r}") from error
    if parsed < minimum:
        raise ServerContentError(f"{context}: value {parsed} is below {minimum}")
    return parsed


def parse_regen_file(
    path: Path,
    source_name: str,
    map_id: int,
    base_position: tuple[int, int],
    map_size_meters: tuple[int, int],
) -> list[dict[str, Any]]:
    entries: list[dict[str, Any]] = []
    text = path.read_bytes().decode("cp949", errors="replace")
    for line_number, raw_line in enumerate(text.splitlines(), 1):
        line = raw_line.split("//", 1)[0].strip()
        if not line:
            continue
        tokens = line.split()
        raw_type = tokens[0].casefold()
        if raw_type not in REGEN_TYPES:
            raise ServerContentError(
                f"{path}:{line_number}: unknown regen type {tokens[0]!r}"
            )
        expected_fields = 6 if raw_type == "e" else 11
        if len(tokens) != expected_fields:
            raise ServerContentError(
                f"{path}:{line_number}: {len(tokens)} fields, expected {expected_fields}"
            )

        center_x = parse_integer(tokens[1], f"{path}:{line_number} center_x")
        center_y = parse_integer(tokens[2], f"{path}:{line_number} center_y")
        half_x = parse_integer(tokens[3], f"{path}:{line_number} half_x")
        half_y = parse_integer(tokens[4], f"{path}:{line_number} half_y")
        z_section = parse_integer(tokens[5], f"{path}:{line_number} z_section")
        if z_section > 255:
            raise ServerContentError(f"{path}:{line_number}: z_section exceeds uint8")

        bounds_local_source = [
            (center_x - half_x) * 100,
            (center_y - half_y) * 100,
            (center_x + half_x) * 100,
            (center_y + half_y) * 100,
        ]
        entry: dict[str, Any] = {
            "id": f"{map_id}:{source_name}:{line_number}",
            "source_file": source_name,
            "source_line": line_number,
            "raw_type": raw_type,
            "type": REGEN_TYPES[raw_type],
            "center_local_source_units": [center_x * 100, center_y * 100],
            "center_global_source_units": [
                base_position[0] + center_x * 100,
                base_position[1] + center_y * 100,
            ],
            "center_godot_xz_meters": [
                center_x - map_size_meters[0] * 0.5,
                map_size_meters[1] * 0.5 - center_y,
            ],
            "bounds_local_source_units": bounds_local_source,
            "half_extent_meters": [half_x, half_y],
            "z_section": z_section,
        }
        if raw_type == "e":
            entries.append(entry)
            continue

        direction = parse_integer(tokens[6], f"{path}:{line_number} direction")
        if direction > 255:
            raise ServerContentError(f"{path}:{line_number}: direction exceeds uint8")
        percent = parse_integer(tokens[8], f"{path}:{line_number} percent")
        max_count = parse_integer(tokens[9], f"{path}:{line_number} max_count")
        vnum = parse_integer(tokens[10], f"{path}:{line_number} vnum", minimum=1)
        entry.update(
            {
                "direction": direction,
                "regen_time_raw": tokens[7],
                "regen_seconds": parse_legacy_duration(tokens[7]),
                "percent_legacy_ignored": percent,
                "max_count": max_count,
                "vnum": vnum,
                "aggressive": raw_type == "ga",
            }
        )
        entries.append(entry)
    return entries


def parse_town(
    path: Path,
    base_position: tuple[int, int],
    map_size_meters: tuple[int, int],
) -> dict[str, Any]:
    tokens: list[str] = []
    for raw_line in path.read_text(encoding="ascii").splitlines():
        line = raw_line.split("//", 1)[0].strip()
        if line:
            tokens.extend(line.split())
    if len(tokens) not in {2, 8}:
        raise ServerContentError(
            f"{path}: expected general spawn plus zero or three empire spawns"
        )
    values = [parse_integer(value, f"{path} Town") for value in tokens]

    def position(x: int, y: int) -> dict[str, list[float] | list[int]]:
        return {
            "local_source_units": [x * 100, y * 100],
            "global_source_units": [
                base_position[0] + x * 100,
                base_position[1] + y * 100,
            ],
            "godot_xz_meters": [
                x - map_size_meters[0] * 0.5,
                map_size_meters[1] * 0.5 - y,
            ],
        }

    result: dict[str, Any] = {"general": position(values[0], values[1])}
    if len(values) == 8:
        result["by_empire"] = {
            "Shinsoo": position(values[2], values[3]),
            "Chunjo": position(values[4], values[5]),
            "Jinno": position(values[6], values[7]),
        }
    else:
        result["by_empire"] = {}
    return result


def find_server_map_root(server_root: Path, map_name: str) -> Path:
    map_base = server_root / "gamefiles" / "data" / "map"
    result = find_child_casefold(map_base, map_name)
    if result is None:
        raise ServerContentError(f"cannot locate server map {map_name}")
    return result


def convert_map(spec: Any, server_root: Path, server_commit: str | None) -> dict[str, Any]:
    map_root = find_server_map_root(server_root, spec.map_name)
    setting_path = find_child_casefold(map_root, "Setting.txt")
    town_path = find_child_casefold(map_root, "Town.txt")
    if setting_path is None or town_path is None:
        raise ServerContentError(f"{spec.map_name}: missing Setting.txt or Town.txt")
    settings = setting_projection(parse_token_file(setting_path))
    if settings.get("map_size") is None or settings.get("base_position") is None:
        raise ServerContentError(f"{spec.map_name}: incomplete Setting.txt")
    map_size_tiles = tuple(int(value) for value in settings["map_size"])
    base_position = tuple(int(value) for value in settings["base_position"])
    if len(map_size_tiles) != 2 or len(base_position) != 2:
        raise ServerContentError(f"{spec.map_name}: invalid map/base dimensions")
    map_size_meters = (
        map_size_tiles[0] * 256,
        map_size_tiles[1] * 256,
    )

    sources: list[dict[str, Any]] = []
    spawns: list[dict[str, Any]] = []
    counts_by_type: dict[str, int] = {}
    counts_by_file: dict[str, int] = {}
    unique_vnums: set[int] = set()
    for file_name in REGEN_FILES:
        path = find_child_casefold(map_root, file_name)
        if path is None:
            raise ServerContentError(f"{spec.map_name}: missing {file_name}")
        parsed = parse_regen_file(
            path,
            file_name,
            spec.server_id,
            base_position,  # type: ignore[arg-type]
            map_size_meters,
        )
        sources.append(
            {
                "path": file_name,
                "sha256": sha256_file(path),
                "entries": len(parsed),
            }
        )
        counts_by_file[file_name] = len(parsed)
        for entry in parsed:
            spawn_type = str(entry["type"])
            counts_by_type[spawn_type] = counts_by_type.get(spawn_type, 0) + 1
            if "vnum" in entry:
                unique_vnums.add(int(entry["vnum"]))
        spawns.extend(parsed)

    town = parse_town(
        town_path,
        base_position,  # type: ignore[arg-type]
        map_size_meters,
    )
    return {
        "schema": SCHEMA_NAME,
        "schema_version": SCHEMA_VERSION,
        "tool": "convert_city_server_content.py",
        "source": {
            "server_commit": server_commit,
            "city_map": {
                "key": spec.key,
                "empire": spec.empire,
                "city": spec.city,
                "map_name": spec.map_name,
                "server_id": spec.server_id,
            },
            "setting_sha256": sha256_file(setting_path),
            "town_sha256": sha256_file(town_path),
            "regen_sources": sources,
            "oracle": {
                "parser": "server src/game/src/regen.cpp read_line",
                "town": "server src/game/src/sectree_manager.cpp LoadMapRegion",
            },
        },
        "coordinates": {
            "base_position_source_units": list(base_position),
            "map_size_tiles": list(map_size_tiles),
            "map_size_meters": list(map_size_meters),
            "regen_coordinate_unit_meters": 1,
            "note": "Canonical global coordinates add BasePosition; Godot XZ is map-centered.",
        },
        "town": town,
        "summary": {
            "spawn_rules": len(spawns),
            "unique_vnums": len(unique_vnums),
            "spawn_rules_by_file": dict(sorted(counts_by_file.items())),
            "spawn_rules_by_type": dict(sorted(counts_by_type.items())),
        },
        "unique_vnums": sorted(unique_vnums),
        "spawn_rules": spawns,
    }


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    local_config = project_root / "config" / "source-layout.local.json"
    example_config = project_root / "config" / "source-layout.example.json"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--config",
        type=Path,
        default=local_config if local_config.exists() else example_config,
    )
    parser.add_argument(
        "--output-root",
        type=Path,
        default=project_root / "generated" / "maps",
    )
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    config = load_config(args.config)
    server_root = Path(config["server_root"]).expanduser().resolve(strict=True)
    total_rules = 0
    for spec in CITY_MAPS:
        manifest = convert_map(
            spec,
            server_root,
            config.get("expected", {}).get("server_commit"),
        )
        output_path = (
            args.output_root / spec.map_name / "server_content_manifest.json"
        )
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        count = int(manifest["summary"]["spawn_rules"])
        total_rules += count
        print(
            f"{spec.map_name}: {count} spawn rules, "
            f"{manifest['summary']['unique_vnums']} vnums, "
            f"sha256={sha256_file(output_path)}"
        )
    print(f"City server content conversion OK: {total_rules} spawn rules")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
