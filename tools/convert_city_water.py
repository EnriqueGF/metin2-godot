#!/usr/bin/env python3
"""Convierte los water.wtr por sector en franjas de agua por mapa.

Formato fuente (CTerrainImpl::LoadWaterMapFile): cabecera {magic=5426 u16,
width u16, height u16, layers u8}, mapa de bytes width×height (0xFF = sin
agua, si no índice de capa) y una altura por capa (long o word, en unidades
fuente). Cada sector cubre 128×128 texels de 2 m.

Salida: ``generated/maps/<map>/water.json`` con franjas fusionadas por fila en
metros Godot (origen en el centro del mapa, +x este, +z sur invertido).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
from pathlib import Path
from typing import Any, Iterable

from audit_sources import (
    CITY_MAPS,
    find_child_casefold,
    load_config,
    locate_client_map,
    parse_token_file,
    setting_projection,
)

WATER_MAGIC = 5426
WATER_SIDE = 128
CELL_METERS = 2.0
SOURCE_UNITS_PER_METER = 100.0


class WaterConversionError(RuntimeError):
    """A water input is missing or inconsistent."""


def parse_sector_water(path: Path) -> tuple[bytes, list[float]]:
    payload = path.read_bytes()
    if len(payload) < 7:
        raise WaterConversionError(f"water map too short: {path}")
    magic, width, height, layers = struct.unpack_from("<HHHB", payload, 0)
    if magic != WATER_MAGIC:
        raise WaterConversionError(f"bad water magic {magic} in {path}")
    if width != WATER_SIDE or height != WATER_SIDE:
        raise WaterConversionError(f"bad water size {width}x{height} in {path}")
    body = payload[7:]
    map_bytes = width * height
    if len(body) < map_bytes:
        raise WaterConversionError(f"short water map in {path}")
    water_map = body[:map_bytes]
    rest = body[map_bytes:]
    heights: list[float] = []
    if layers > 0:
        if len(rest) == 4 * layers:
            values = struct.unpack(f"<{layers}l", rest)
        elif len(rest) == 2 * layers:
            values = struct.unpack(f"<{layers}H", rest)
        else:
            raise WaterConversionError(
                f"unexpected water height payload ({len(rest)} bytes, "
                f"{layers} layers) in {path}"
            )
        heights = [value / SOURCE_UNITS_PER_METER for value in values]
    return water_map, heights


def convert_map(pack_root: Path, output_root: Path, spec: Any) -> dict[str, Any]:
    map_dir = locate_client_map(pack_root, spec)
    if map_dir is None:
        raise WaterConversionError(f"cannot locate canonical map for {spec.map_name}")
    setting_path = find_child_casefold(map_dir, "setting.txt")
    if setting_path is None:
        raise WaterConversionError(f"map has no setting.txt: {map_dir}")
    setting = setting_projection(parse_token_file(setting_path))
    size_x, size_y = int(setting["map_size"][0]), int(setting["map_size"][1])
    map_width_m = size_x * WATER_SIDE * CELL_METERS
    map_height_m = size_y * WATER_SIDE * CELL_METERS

    strips: list[dict[str, float]] = []
    sectors_with_water = 0
    for sector_y in range(size_y):
        for sector_x in range(size_x):
            sector_name = f"{sector_x:03d}{sector_y:03d}"
            sector_dir = find_child_casefold(map_dir, sector_name)
            if sector_dir is None:
                raise WaterConversionError(f"missing sector {sector_name}")
            water_path = find_child_casefold(sector_dir, "water.wtr")
            if water_path is None:
                continue
            water_map, heights = parse_sector_water(water_path)
            if not heights:
                continue
            sector_has_water = False
            for row in range(WATER_SIDE):
                column = 0
                while column < WATER_SIDE:
                    layer = water_map[row * WATER_SIDE + column]
                    if layer == 0xFF or layer >= len(heights):
                        column += 1
                        continue
                    run_start = column
                    while (
                        column < WATER_SIDE
                        and water_map[row * WATER_SIDE + column] == layer
                    ):
                        column += 1
                    sector_has_water = True
                    cell_x0 = sector_x * WATER_SIDE + run_start
                    cell_x1 = sector_x * WATER_SIDE + column
                    cell_y = sector_y * WATER_SIDE + row
                    strips.append(
                        {
                            "x0": cell_x0 * CELL_METERS - map_width_m * 0.5,
                            "x1": cell_x1 * CELL_METERS - map_width_m * 0.5,
                            "z_near": map_height_m * 0.5 - cell_y * CELL_METERS,
                            "z_far": map_height_m * 0.5 - (cell_y + 1) * CELL_METERS,
                            "height": heights[layer],
                        }
                    )
            if sector_has_water:
                sectors_with_water += 1

    output_path = output_root / spec.map_name / "water.json"
    document = {
        "schema": "metin2.city_water",
        "schema_version": 1,
        "map_name": spec.map_name,
        "strips": strips,
        "summary": {
            "strips": len(strips),
            "sectors_with_water": sectors_with_water,
        },
    }
    output_path.write_text(
        json.dumps(document, ensure_ascii=False, indent=1, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    checksum = hashlib.sha256(output_path.read_bytes()).hexdigest()
    document["sha256"] = checksum
    return document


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
    parser.add_argument(
        "--maps",
        nargs="*",
        choices=[spec.map_name for spec in CITY_MAPS],
    )
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    config = load_config(args.config)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    pack_root = client_root / "bin" / "pack"
    selected = set(args.maps or [spec.map_name for spec in CITY_MAPS])
    for spec in CITY_MAPS:
        if spec.map_name not in selected:
            continue
        document = convert_map(pack_root, args.output_root, spec)
        print(
            "WATER_OK map=%s strips=%d sectors=%d"
            % (
                spec.map_name,
                document["summary"]["strips"],
                document["summary"]["sectors_with_water"],
            )
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
