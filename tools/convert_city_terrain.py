#!/usr/bin/env python3
"""Convierte los heightfields City1/City2 a R16 determinista por sector y mapa.

El resultado conserva las muestras uint16 originales en orden de raster y
genera un manifiesto con escala, coordenadas, rango y hashes. No modifica las
fuentes.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
from dataclasses import asdict
from pathlib import Path
from typing import Any, Iterable, Sequence

from audit_sources import (
    CITY_MAPS,
    CityMap,
    find_child_casefold,
    load_config,
    locate_client_map,
    parse_token_file,
    setting_projection,
)


RAW_SIDE = 131
CORE_SIDE = 129
CELLS_PER_TILE = 128
SOURCE_UNITS_PER_METER = 100


class ConversionError(RuntimeError):
    pass


def read_height_core(path: Path) -> tuple[int, ...]:
    data = path.read_bytes()
    expected_bytes = RAW_SIDE * RAW_SIDE * 2
    if len(data) != expected_bytes:
        raise ConversionError(
            f"{path}: expected {expected_bytes} bytes, found {len(data)}"
        )
    raw = struct.unpack(f"<{RAW_SIDE * RAW_SIDE}H", data)
    return tuple(
        raw[(y + 1) * RAW_SIDE + x + 1]
        for y in range(CORE_SIDE)
        for x in range(CORE_SIDE)
    )


def stitch_height_tiles(
    map_root: Path,
    map_size: Sequence[int],
    seam_policy: str = "reject",
) -> tuple[tuple[int, ...], dict[str, Any], list[dict[str, Any]]]:
    if len(map_size) != 2 or int(map_size[0]) <= 0 or int(map_size[1]) <= 0:
        raise ConversionError(f"Invalid map size: {map_size}")
    if seam_policy not in {"reject", "prefer_first"}:
        raise ConversionError(f"Invalid seam policy: {seam_policy}")

    tile_count_x, tile_count_y = int(map_size[0]), int(map_size[1])
    width = tile_count_x * CELLS_PER_TILE + 1
    height = tile_count_y * CELLS_PER_TILE + 1
    atlas: list[int | None] = [None] * (width * height)
    atlas_owner: list[str | None] = [None] * (width * height)
    overlap_samples_compared = 0
    overlap_samples_equal = 0
    seam_mismatches: list[dict[str, Any]] = []
    tiles: list[dict[str, Any]] = []

    for tile_y in range(tile_count_y):
        for tile_x in range(tile_count_x):
            tile_name = f"{tile_x:03d}{tile_y:03d}"
            tile_root = find_child_casefold(map_root, tile_name)
            if tile_root is None:
                raise ConversionError(f"Missing terrain tile {tile_name} in {map_root}")
            height_path = find_child_casefold(tile_root, "height.raw")
            if height_path is None:
                raise ConversionError(f"Missing {tile_name}/height.raw")

            source_bytes = height_path.read_bytes()
            core = read_height_core(height_path)
            tiles.append(
                {
                    "tile": tile_name,
                    "source_sha256": hashlib.sha256(source_bytes).hexdigest(),
                }
            )
            for local_y in range(CORE_SIDE):
                destination_y = tile_y * CELLS_PER_TILE + local_y
                source_row = local_y * CORE_SIDE
                destination_row = destination_y * width
                for local_x in range(CORE_SIDE):
                    destination_x = tile_x * CELLS_PER_TILE + local_x
                    index = destination_row + destination_x
                    value = core[source_row + local_x]
                    previous = atlas[index]
                    if previous is None:
                        atlas[index] = value
                        atlas_owner[index] = tile_name
                    elif previous == value:
                        overlap_samples_compared += 1
                        overlap_samples_equal += 1
                    else:
                        overlap_samples_compared += 1
                        mismatch = {
                            "sample": [destination_x, destination_y],
                            "kept_tile": atlas_owner[index],
                            "kept_raw": previous,
                            "other_tile": tile_name,
                            "other_raw": value,
                            "raw_delta": value - previous,
                            "abs_raw_delta": abs(value - previous),
                        }
                        seam_mismatches.append(mismatch)
                        if seam_policy == "reject":
                            raise ConversionError(
                                "Height seam mismatch at "
                                f"source sample ({destination_x}, {destination_y}): "
                                f"{previous} != {value} from tile {tile_name}"
                            )

    if any(value is None for value in atlas):
        raise ConversionError("Height atlas contains unfilled samples")
    resolved = tuple(int(value) for value in atlas)
    return (
        resolved,
        {
            "width": width,
            "height": height,
            "overlap_samples_compared": overlap_samples_compared,
            "overlap_samples_equal": overlap_samples_equal,
            "seam_policy": seam_policy,
            "seam_mismatch_samples": len(seam_mismatches),
            "seam_max_abs_raw_delta": max(
                (item["abs_raw_delta"] for item in seam_mismatches),
                default=0,
            ),
            "seam_mismatches": seam_mismatches,
        },
        tiles,
    )


def convert_map(
    config: dict[str, Any],
    spec: CityMap,
    output_root: Path,
) -> dict[str, Any]:
    client_root = Path(config["client_root"]).expanduser().resolve()
    pack_root = client_root / "bin" / "pack"
    map_root = locate_client_map(pack_root, spec)
    if map_root is None:
        raise ConversionError(f"Cannot locate client map {spec.map_name}")

    setting_path = find_child_casefold(map_root, "setting.txt")
    if setting_path is None:
        raise ConversionError(f"Cannot locate setting.txt for {spec.map_name}")
    settings = setting_projection(parse_token_file(setting_path))
    map_size = settings.get("map_size")
    if not isinstance(map_size, list):
        raise ConversionError(f"Invalid MapSize for {spec.map_name}: {map_size}")

    samples, dimensions, tiles = stitch_height_tiles(
        map_root,
        map_size,
        seam_policy="prefer_first",
    )
    encoded = struct.pack(f"<{len(samples)}H", *samples)
    height_scale = settings.get("height_scale")
    if not isinstance(height_scale, (int, float)):
        raise ConversionError(f"Invalid HeightScale for {spec.map_name}: {height_scale}")
    sample_to_meters = float(height_scale) / SOURCE_UNITS_PER_METER

    destination = output_root / spec.map_name
    destination.mkdir(parents=True, exist_ok=True)
    height_name = "height_le_u16.r16"
    height_path = destination / height_name
    height_path.write_bytes(encoded)

    tiles_directory = destination / "tiles"
    tiles_directory.mkdir(parents=True, exist_ok=True)
    for tile in tiles:
        tile_name = tile["tile"]
        tile_root = find_child_casefold(map_root, tile_name)
        assert tile_root is not None
        source_height = find_child_casefold(tile_root, "height.raw")
        assert source_height is not None
        tile_samples = read_height_core(source_height)
        tile_bytes = struct.pack(f"<{len(tile_samples)}H", *tile_samples)
        tile_path = tiles_directory / f"{tile_name}.r16"
        tile_path.write_bytes(tile_bytes)
        tile["converted"] = {
            "path": tile_path.relative_to(destination).as_posix(),
            "encoding": "uint16_le",
            "width": CORE_SIDE,
            "height": CORE_SIDE,
            "raw_min": min(tile_samples),
            "raw_max": max(tile_samples),
            "sha256": hashlib.sha256(tile_bytes).hexdigest(),
        }

    minimum = min(samples)
    maximum = max(samples)
    cell_size_meters = (
        float(settings.get("cell_scale", 0)) / SOURCE_UNITS_PER_METER
    )
    map_width_m = (dimensions["width"] - 1) * cell_size_meters
    map_height_m = (dimensions["height"] - 1) * cell_size_meters
    manifest: dict[str, Any] = {
        "schema_version": 1,
        "source": {
            "client_commit": config.get("expected", {}).get("client_commit"),
            "city_map": asdict(spec),
            "tile_height_format": {
                "encoding": "uint16_le",
                "raw_size": [RAW_SIDE, RAW_SIDE],
                "core_offset": [1, 1],
                "core_size": [CORE_SIDE, CORE_SIDE],
            },
        },
        "coordinates": {
            "source_units_per_meter": SOURCE_UNITS_PER_METER,
            "cell_scale_source_units": settings.get("cell_scale"),
            "cell_size_meters": cell_size_meters,
            "height_scale_source_units": float(height_scale),
            "sample_to_meters": sample_to_meters,
            "base_position": settings.get("base_position"),
            "map_size_tiles": map_size,
            "map_size_meters": [map_width_m, map_height_m],
            "note": "Raster order remains in source axes; SourceTransform owns the Godot axis mapping.",
        },
        "heightfield": {
            "path": height_name,
            "encoding": "uint16_le",
            "width": dimensions["width"],
            "height": dimensions["height"],
            "sample_count": len(samples),
            "raw_min": minimum,
            "raw_max": maximum,
            "meters_min": minimum * sample_to_meters,
            "meters_max": maximum * sample_to_meters,
            "sha256": hashlib.sha256(encoded).hexdigest(),
            "overlap_samples_compared": dimensions["overlap_samples_compared"],
            "overlap_samples_equal": dimensions["overlap_samples_equal"],
            "seam_policy": "prefer_earlier_tile_in_xy_order",
            "seams": {
                "mismatch_samples": dimensions["seam_mismatch_samples"],
                "max_abs_raw_delta": dimensions["seam_max_abs_raw_delta"],
                "max_abs_meters_delta": dimensions["seam_max_abs_raw_delta"]
                * sample_to_meters,
                "differences": dimensions["seam_mismatches"],
                "note": "Per-tile R16 files preserve both source edges; only the combined atlas applies this policy.",
            },
        },
        "tiles": tiles,
    }
    manifest_path = destination / "terrain_manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return manifest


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
        "--map",
        dest="maps",
        action="append",
        choices=[spec.key for spec in CITY_MAPS],
        help="Map key to convert; repeat it. The default converts all six maps.",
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
    selected = set(args.maps or [spec.key for spec in CITY_MAPS])
    for spec in CITY_MAPS:
        if spec.key not in selected:
            continue
        manifest = convert_map(config, spec, args.output_root)
        heightfield = manifest["heightfield"]
        print(
            f"{spec.key}: {heightfield['width']}x{heightfield['height']} samples, "
            f"{heightfield['raw_min']}..{heightfield['raw_max']}, "
            f"seam_differences={heightfield['seams']['mismatch_samples']}, "
            f"sha256={heightfield['sha256']}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
