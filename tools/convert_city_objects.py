#!/usr/bin/env python3
"""Convierte las colocaciones areadata de City1/City2 a manifiestos deterministas."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable

from audit_sources import (
    CITY_MAPS,
    FILE_REFERENCE_KEYS,
    build_property_index,
    build_virtual_resource_index,
    decode_legacy_text,
    find_child_casefold,
    load_config,
    locate_client_map,
    normalize_resource_reference,
    parse_token_file,
    setting_projection,
)


CELLS_PER_TILE = 128
SOURCE_UNITS_PER_METER = 100
OBJECT_NAME = re.compile(r"^Object(?P<index>\d{3})$")


class ObjectConversionError(RuntimeError):
    """Error de formato o integridad que impide una conversión fiable."""


@dataclass(frozen=True)
class AreaObject:
    index: int
    source_position: tuple[float, float, float]
    crc: int
    rotation_yaw_pitch_roll: tuple[float, float, float]
    height_bias: float
    portal_ids: tuple[int, ...]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def finite_float(value: str, context: str) -> float:
    try:
        parsed = float(value)
    except ValueError as error:
        raise ObjectConversionError(f"{context}: invalid float {value!r}") from error
    if not math.isfinite(parsed):
        raise ObjectConversionError(f"{context}: non-finite float {value!r}")
    return parsed


def parse_rotation(value: str, context: str) -> tuple[float, float, float]:
    if "#" not in value:
        return (0.0, 0.0, finite_float(value, context))
    components = value.split("#")
    if len(components) != 3:
        raise ObjectConversionError(
            f"{context}: rotation must have yaw#pitch#roll, got {value!r}"
        )
    return tuple(
        finite_float(component, f"{context} component {index}")
        for index, component in enumerate(components)
    )  # type: ignore[return-value]


def parse_object_block(name: str, lines: list[str], source: Path) -> AreaObject:
    match = OBJECT_NAME.fullmatch(name)
    if match is None:
        raise ObjectConversionError(f"{source}: invalid object name {name!r}")
    if len(lines) < 4:
        raise ObjectConversionError(
            f"{source}: {name} has {len(lines)} data lines, expected at least 4"
        )

    position_tokens = lines[0].split()
    if len(position_tokens) != 3:
        raise ObjectConversionError(
            f"{source}: {name} position must contain exactly three components"
        )
    position = tuple(
        finite_float(component, f"{source}: {name} position")
        for component in position_tokens
    )
    try:
        crc = int(lines[1], 10)
    except ValueError as error:
        raise ObjectConversionError(f"{source}: {name} has invalid CRC") from error
    if not 0 <= crc <= 0xFFFFFFFF:
        raise ObjectConversionError(f"{source}: {name} CRC is outside uint32")

    rotation = parse_rotation(lines[2], f"{source}: {name} rotation")
    height_bias = finite_float(lines[3], f"{source}: {name} height bias")
    portal_tokens: list[str] = []
    for line in lines[4:]:
        portal_tokens.extend(line.split())
    try:
        portal_ids = tuple(int(value, 10) for value in portal_tokens)
    except ValueError as error:
        raise ObjectConversionError(f"{source}: {name} has invalid portal ID") from error
    if any(value < 0 or value > 255 for value in portal_ids):
        raise ObjectConversionError(f"{source}: {name} portal ID is outside uint8")

    return AreaObject(
        index=int(match.group("index")),
        source_position=position,  # type: ignore[arg-type]
        crc=crc,
        rotation_yaw_pitch_roll=rotation,
        height_bias=height_bias,
        portal_ids=portal_ids,
    )


def parse_area_objects(path: Path) -> list[AreaObject]:
    lines = [
        line.strip()
        for line in decode_legacy_text(path.read_bytes()).splitlines()
        if line.strip()
    ]
    if not lines or lines[0].casefold() != "areadatafile":
        raise ObjectConversionError(f"{path}: missing AreaDataFile header")

    parsed: list[AreaObject] = []
    current_name: str | None = None
    current_lines: list[str] = []
    declared_count: int | None = None

    for line in lines[1:]:
        if line.startswith("Start "):
            if current_name is not None:
                raise ObjectConversionError(f"{path}: nested object block")
            parts = line.split()
            if len(parts) != 2:
                raise ObjectConversionError(f"{path}: malformed Start line {line!r}")
            current_name = parts[1]
            current_lines = []
            continue
        if line.casefold() == "end object":
            if current_name is None:
                raise ObjectConversionError(f"{path}: End Object without Start")
            parsed.append(parse_object_block(current_name, current_lines, path))
            current_name = None
            current_lines = []
            continue
        if current_name is not None:
            current_lines.append(line)
            continue
        if line.casefold().startswith("objectcount "):
            count_tokens = line.split()
            if len(count_tokens) != 2:
                raise ObjectConversionError(f"{path}: malformed ObjectCount")
            try:
                declared_count = int(count_tokens[1], 10)
            except ValueError as error:
                raise ObjectConversionError(f"{path}: invalid ObjectCount") from error
            continue
        raise ObjectConversionError(f"{path}: unexpected line outside block: {line!r}")

    if current_name is not None:
        raise ObjectConversionError(f"{path}: unterminated object block {current_name}")
    if declared_count is None:
        raise ObjectConversionError(f"{path}: missing ObjectCount")
    if declared_count != len(parsed):
        raise ObjectConversionError(
            f"{path}: ObjectCount={declared_count}, parsed={len(parsed)}"
        )
    expected_indices = list(range(declared_count))
    actual_indices = [item.index for item in parsed]
    if actual_indices != expected_indices:
        raise ObjectConversionError(
            f"{path}: object indices are not contiguous: {actual_indices[:20]}"
        )
    return parsed


def source_to_godot_position(
    source_position: tuple[float, float, float],
    height_bias: float,
    map_size_source: tuple[int, int],
) -> list[float]:
    x, y, z = source_position
    half_width, half_height = map_size_source[0] * 0.5, map_size_source[1] * 0.5
    return [
        (x - half_width) / SOURCE_UNITS_PER_METER,
        (z + height_bias) / SOURCE_UNITS_PER_METER,
        (y + half_height) / SOURCE_UNITS_PER_METER,
    ]


def select_property_resource(fields: dict[str, str]) -> tuple[str | None, str | None]:
    matches = [
        (key, normalize_resource_reference(value))
        for key, value in fields.items()
        if key in FILE_REFERENCE_KEYS and value.strip()
    ]
    if len(matches) > 1:
        raise ObjectConversionError(
            f"property declares multiple primary resources: {[key for key, _ in matches]}"
        )
    return matches[0] if matches else (None, None)


def build_catalog_entry(
    crc: int,
    property_path: Path,
    property_root: Path,
    fields: dict[str, str],
    aliases: dict[str, str],
    spellings: dict[str, list[str]],
) -> dict[str, Any]:
    resource_key, declared_resource = select_property_resource(fields)
    selected_resource = aliases.get(declared_resource, declared_resource)
    physical = spellings.get(selected_resource or "", [])
    if declared_resource is not None and not physical:
        raise ObjectConversionError(
            f"property CRC {crc} references unresolved asset {declared_resource}"
        )
    return {
        "crc": crc,
        "property_path": property_path.relative_to(property_root).as_posix(),
        "property_sha256": sha256_file(property_path),
        "property_type": fields.get("propertytype", "Unknown"),
        "property_name": fields.get("propertyname", ""),
        "resource_key": resource_key,
        "declared_resource": declared_resource,
        "selected_resource": selected_resource,
        "alias_applied": (
            declared_resource is not None and selected_resource != declared_resource
        ),
        "selected_physical": physical[0] if physical else None,
        "overridden_physical": physical[1:],
        "render_status": "requires_offline_conversion"
        if declared_resource is not None
        else "metadata_only",
    }


def convert_map(
    spec: Any,
    pack_root: Path,
    property_index: dict[int, list[Path]],
    fields_by_path: dict[Path, dict[str, str]],
    property_root: Path,
    aliases: dict[str, str],
    spellings: dict[str, list[str]],
    client_commit: str | None,
) -> dict[str, Any]:
    map_root = locate_client_map(pack_root, spec)
    if map_root is None:
        raise ObjectConversionError(f"cannot locate client map {spec.map_name}")
    setting_path = find_child_casefold(map_root, "setting.txt")
    if setting_path is None:
        raise ObjectConversionError(f"{spec.map_name}: missing setting.txt")
    settings = setting_projection(parse_token_file(setting_path))
    map_size_tiles = settings.get("map_size")
    cell_scale = settings.get("cell_scale")
    if (
        not isinstance(map_size_tiles, list)
        or len(map_size_tiles) != 2
        or not all(isinstance(value, int) and value > 0 for value in map_size_tiles)
        or not isinstance(cell_scale, int)
        or cell_scale <= 0
    ):
        raise ObjectConversionError(f"{spec.map_name}: invalid map size or cell scale")
    map_size_source = (
        int(map_size_tiles[0]) * CELLS_PER_TILE * cell_scale,
        int(map_size_tiles[1]) * CELLS_PER_TILE * cell_scale,
    )

    instances: list[dict[str, Any]] = []
    tile_sources: list[dict[str, Any]] = []
    used_crcs: set[int] = set()
    type_counts: dict[str, int] = {}
    membership_errors: list[str] = []

    for tile_y in range(int(map_size_tiles[1])):
        for tile_x in range(int(map_size_tiles[0])):
            tile_name = f"{tile_x:03d}{tile_y:03d}"
            tile_root = map_root / tile_name
            area_path = find_child_casefold(tile_root, "areadata.txt")
            if area_path is None:
                raise ObjectConversionError(f"{spec.map_name}/{tile_name}: missing areadata")
            objects = parse_area_objects(area_path)
            tile_sources.append(
                {
                    "tile": tile_name,
                    "instance_count": len(objects),
                    "areadata_sha256": sha256_file(area_path),
                }
            )
            minimum_x = tile_x * CELLS_PER_TILE * cell_scale
            maximum_x = (tile_x + 1) * CELLS_PER_TILE * cell_scale
            minimum_y = tile_y * CELLS_PER_TILE * cell_scale
            maximum_y = (tile_y + 1) * CELLS_PER_TILE * cell_scale
            for item in objects:
                property_paths = property_index.get(item.crc, [])
                if len(property_paths) != 1:
                    raise ObjectConversionError(
                        f"{spec.map_name}: CRC {item.crc} resolves to {len(property_paths)} properties"
                    )
                property_type = fields_by_path[property_paths[0]].get(
                    "propertytype", "Unknown"
                )
                source_x, source_y, _ = item.source_position
                source_map_y = -source_y
                inside_tile = (
                    minimum_x <= source_x <= maximum_x
                    and minimum_y <= source_map_y <= maximum_y
                )
                if not inside_tile:
                    membership_errors.append(f"{tile_name}/Object{item.index:03d}")
                type_counts[property_type] = type_counts.get(property_type, 0) + 1
                used_crcs.add(item.crc)
                instances.append(
                    {
                        "id": f"{spec.server_id}:{tile_name}:{item.index:03d}",
                        "tile": tile_name,
                        "object_index": item.index,
                        "crc": item.crc,
                        "property_type": property_type,
                        "source_position": list(item.source_position),
                        "source_rotation_yaw_pitch_roll_degrees": list(
                            item.rotation_yaw_pitch_roll
                        ),
                        "height_bias_source_units": item.height_bias,
                        "portal_ids": list(item.portal_ids),
                        "godot_position_meters": source_to_godot_position(
                            item.source_position,
                            item.height_bias,
                            map_size_source,
                        ),
                        "inside_declared_tile": inside_tile,
                    }
                )

    if membership_errors:
        raise ObjectConversionError(
            f"{spec.map_name}: {len(membership_errors)} objects outside their tile: "
            f"{membership_errors[:20]}"
        )
    catalog = [
        build_catalog_entry(
            crc,
            property_index[crc][0],
            property_root,
            fields_by_path[property_index[crc][0]],
            aliases,
            spellings,
        )
        for crc in sorted(used_crcs)
    ]
    return {
        "schema_version": 1,
        "tool": "convert_city_objects.py",
        "source": {
            "client_commit": client_commit,
            "city_map": {
                "key": spec.key,
                "empire": spec.empire,
                "city": spec.city,
                "map_name": spec.map_name,
                "client_pack": spec.client_pack,
                "server_id": spec.server_id,
            },
            "setting_sha256": sha256_file(setting_path),
            "tiles": tile_sources,
        },
        "coordinates": {
            "source_units_per_meter": SOURCE_UNITS_PER_METER,
            "map_size_tiles": list(map_size_tiles),
            "map_size_source_units": list(map_size_source),
            "map_size_meters": [
                map_size_source[0] / SOURCE_UNITS_PER_METER,
                map_size_source[1] / SOURCE_UNITS_PER_METER,
            ],
            "source_to_godot": "x-half_width, z+height_bias, y+half_height; then /100",
            "rotation_policy": (
                "raw yaw/pitch/roll preserved; final Godot basis requires golden comparison"
            ),
        },
        "summary": {
            "instances": len(instances),
            "unique_properties": len(used_crcs),
            "instances_by_property_type": dict(sorted(type_counts.items())),
            "temporary_visuals_required": len(instances),
        },
        "catalog": catalog,
        "instances": instances,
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
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    pack_root = client_root / "bin" / "pack"
    property_overlay = find_child_casefold(pack_root, "Property")
    property_root = (
        find_child_casefold(property_overlay, "property")
        if property_overlay is not None
        else None
    )
    if property_root is None:
        raise ObjectConversionError("cannot locate Property/property")
    property_index, fields_by_path = build_property_index(property_root)
    _, spellings = build_virtual_resource_index(pack_root)
    aliases = {
        normalize_resource_reference(source): normalize_resource_reference(target)
        for source, target in config.get("asset_aliases", {}).items()
    }

    total_instances = 0
    for spec in CITY_MAPS:
        manifest = convert_map(
            spec,
            pack_root,
            property_index,
            fields_by_path,
            property_root,
            aliases,
            spellings,
            config.get("expected", {}).get("client_commit"),
        )
        output_path = args.output_root / spec.map_name / "objects_manifest.json"
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        count = int(manifest["summary"]["instances"])
        total_instances += count
        print(
            f"{spec.map_name}: {count} instances, "
            f"{manifest['summary']['unique_properties']} properties, "
            f"sha256={sha256_file(output_path)}"
        )
    print(f"City object conversion OK: {total_instances} instances")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
