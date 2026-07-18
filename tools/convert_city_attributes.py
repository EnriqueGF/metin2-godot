#!/usr/bin/env python3
"""Convierte y cruza ``attr.atr`` y ``server_attr`` de City1/City2.

Los inputs se tratan como solo lectura. Por mapa se producen dos rasters sin
compresión y un manifiesto determinista:

* la cuadrícula cliente original, uint8 a 1 m por celda;
* la cuadrícula autoritativa del servidor, uint32 LE a 0,5 m por celda;
* hashes, histogramas, flags y diagnósticos de paridad cliente-servidor.

El ``server_attr`` usa bloques LZO1X. El conversor carga liblzo2 mediante
``ctypes``; Godot no necesita LZO ni consulta los archivos propietarios.
"""

from __future__ import annotations

import argparse
import array
import collections
import ctypes
import ctypes.util
import hashlib
import json
import struct
import sys
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Iterable, Protocol, Sequence

from audit_sources import (
    CITY_MAPS,
    CityMap,
    find_child_casefold,
    load_config,
    locate_client_map,
    parse_token_file,
    setting_projection,
)


SCHEMA_NAME = "metin2.city_collision"
SCHEMA_VERSION = 1
CONVERTER_VERSION = "1.0.0"

SOURCE_UNITS_PER_METER = 100
TERRAIN_CELLS_PER_TILE = 128
EXPECTED_CELL_SCALE = 200
CLIENT_ATTR_MAGIC = 2634
CLIENT_ATTR_SIDE = 256
CLIENT_ATTR_HEADER_SIZE = 6
SERVER_SECTREE_SOURCE_UNITS = 6400
SERVER_CELL_SOURCE_UNITS = 50
SERVER_SECTION_SIDE = SERVER_SECTREE_SOURCE_UNITS // SERVER_CELL_SOURCE_UNITS
SERVER_SECTION_CELLS = SERVER_SECTION_SIDE * SERVER_SECTION_SIDE
SERVER_SECTION_BYTES = SERVER_SECTION_CELLS * 4
SERVER_MAX_COMPRESSED_SECTION_BYTES = (
    SERVER_SECTION_BYTES + (SERVER_SECTION_BYTES >> 4) + 64 + 3
)

FLAG_BLOCK = 1 << 0
FLAG_WATER = 1 << 1
FLAG_BANPK = 1 << 2
FLAG_OBJECT = 1 << 7
CORE_FLAG_MASK = FLAG_BLOCK | FLAG_WATER | FLAG_BANPK
STATIC_COMPARISON_MASK = 0xFFFFFFFF ^ FLAG_OBJECT
MAX_DIAGNOSTIC_SAMPLES = 100


class ConversionError(RuntimeError):
    """El input no satisface el contrato binario o espacial esperado."""


class Decompressor(Protocol):
    def decompress(self, compressed: bytes, expected_size: int) -> bytes:
        """Devuelve exactamente ``expected_size`` bytes o lanza un error."""


class Lzo1xDecompressor:
    """Binding mínimo y de solo lectura a ``lzo1x_decompress_safe``."""

    def __init__(self, library: str | None = None) -> None:
        resolved = library or ctypes.util.find_library("lzo2") or "liblzo2.so.2"
        try:
            self._library = ctypes.CDLL(resolved)
        except OSError as error:
            raise ConversionError(
                "Cannot load liblzo2; install the LZO2 runtime or pass "
                f"--lzo-library: {error}"
            ) from error
        try:
            function = self._library.lzo1x_decompress_safe
        except AttributeError as error:
            raise ConversionError(
                f"{resolved} does not export lzo1x_decompress_safe"
            ) from error
        function.argtypes = (
            ctypes.c_void_p,
            ctypes.c_size_t,
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_size_t),
            ctypes.c_void_p,
        )
        function.restype = ctypes.c_int
        self._decompress = function

    def decompress(self, compressed: bytes, expected_size: int) -> bytes:
        if not compressed:
            raise ConversionError("LZO section is empty")
        source = ctypes.create_string_buffer(compressed, len(compressed))
        destination = ctypes.create_string_buffer(expected_size)
        destination_size = ctypes.c_size_t(expected_size)
        result = self._decompress(
            source,
            len(compressed),
            destination,
            ctypes.byref(destination_size),
            None,
        )
        if result != 0:
            raise ConversionError(f"LZO decompression failed with code {result}")
        if destination_size.value != expected_size:
            raise ConversionError(
                "LZO decompressed size mismatch: "
                f"{destination_size.value}, expected {expected_size}"
            )
        return destination.raw


@dataclass(frozen=True)
class ClientGrid:
    data: bytes
    width: int
    height: int
    tiles: tuple[dict[str, Any], ...]


@dataclass(frozen=True)
class ServerGrid:
    data: bytes
    width: int
    height: int
    section_grid: tuple[int, int]
    compressed_sizes: tuple[int, ...]
    source_sha256: str
    source_bytes: int


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _positive_pair(value: Any, label: str) -> tuple[int, int]:
    if (
        not isinstance(value, list)
        or len(value) != 2
        or any(not isinstance(item, int) or item <= 0 for item in value)
    ):
        raise ConversionError(f"Invalid {label}: {value!r}")
    return int(value[0]), int(value[1])


def read_client_attr(path: Path) -> bytes:
    encoded = path.read_bytes()
    expected_size = CLIENT_ATTR_HEADER_SIZE + CLIENT_ATTR_SIDE**2
    if len(encoded) != expected_size:
        raise ConversionError(
            f"{path}: expected {expected_size} bytes, found {len(encoded)}"
        )
    magic, width, height = struct.unpack_from("<HHH", encoded)
    if (magic, width, height) != (
        CLIENT_ATTR_MAGIC,
        CLIENT_ATTR_SIDE,
        CLIENT_ATTR_SIDE,
    ):
        raise ConversionError(
            f"{path}: invalid attr.atr header {(magic, width, height)!r}"
        )
    return encoded[CLIENT_ATTR_HEADER_SIZE:]


def read_client_grid(map_root: Path, map_size: Sequence[int]) -> ClientGrid:
    tile_count_x, tile_count_y = _positive_pair(list(map_size), "MapSize")
    expected_tiles = {
        f"{tile_x:03d}{tile_y:03d}"
        for tile_y in range(tile_count_y)
        for tile_x in range(tile_count_x)
    }
    actual_tiles = {
        entry.name
        for entry in map_root.iterdir()
        if entry.is_dir() and len(entry.name) == 6 and entry.name.isdigit()
    }
    if actual_tiles != expected_tiles:
        raise ConversionError(
            f"{map_root}: terrain grid mismatch; "
            f"missing={sorted(expected_tiles - actual_tiles)}, "
            f"extra={sorted(actual_tiles - expected_tiles)}"
        )

    width = tile_count_x * CLIENT_ATTR_SIDE
    height = tile_count_y * CLIENT_ATTR_SIDE
    atlas = bytearray(width * height)
    tiles: list[dict[str, Any]] = []
    for tile_y in range(tile_count_y):
        for tile_x in range(tile_count_x):
            tile_name = f"{tile_x:03d}{tile_y:03d}"
            tile_root = find_child_casefold(map_root, tile_name)
            if tile_root is None:
                raise ConversionError(f"Missing or ambiguous terrain tile {tile_name}")
            attr_path = find_child_casefold(tile_root, "attr.atr")
            if attr_path is None:
                raise ConversionError(f"Missing or ambiguous {tile_name}/attr.atr")
            source = attr_path.read_bytes()
            tile_data = read_client_attr(attr_path)
            for local_y in range(CLIENT_ATTR_SIDE):
                source_start = local_y * CLIENT_ATTR_SIDE
                destination_start = (
                    (tile_y * CLIENT_ATTR_SIDE + local_y) * width
                    + tile_x * CLIENT_ATTR_SIDE
                )
                atlas[
                    destination_start : destination_start + CLIENT_ATTR_SIDE
                ] = tile_data[source_start : source_start + CLIENT_ATTR_SIDE]
            tiles.append(
                {
                    "tile": tile_name,
                    "source_path": f"{tile_name}/attr.atr",
                    "source_bytes": len(source),
                    "source_sha256": sha256(source),
                    "payload_sha256": sha256(tile_data),
                }
            )
    return ClientGrid(bytes(atlas), width, height, tuple(tiles))


def read_server_attr(
    path: Path,
    expected_section_grid: Sequence[int],
    decompressor: Decompressor,
) -> ServerGrid:
    encoded = path.read_bytes()
    if len(encoded) < 8:
        raise ConversionError(f"{path}: truncated server_attr header")
    section_width, section_height = struct.unpack_from("<ii", encoded)
    expected_width, expected_height = _positive_pair(
        list(expected_section_grid), "expected server section grid"
    )
    if (section_width, section_height) != (expected_width, expected_height):
        raise ConversionError(
            f"{path}: section grid {(section_width, section_height)!r}, "
            f"expected {(expected_width, expected_height)!r}"
        )

    width = section_width * SERVER_SECTION_SIDE
    height = section_height * SERVER_SECTION_SIDE
    atlas = bytearray(width * height * 4)
    offset = 8
    compressed_sizes: list[int] = []
    for section_y in range(section_height):
        for section_x in range(section_width):
            if offset + 4 > len(encoded):
                raise ConversionError(
                    f"{path}: truncated size for section ({section_x}, {section_y})"
                )
            compressed_size = struct.unpack_from("<i", encoded, offset)[0]
            offset += 4
            if not 0 < compressed_size <= SERVER_MAX_COMPRESSED_SECTION_BYTES:
                raise ConversionError(
                    f"{path}: invalid compressed size {compressed_size} "
                    f"for section ({section_x}, {section_y})"
                )
            end = offset + compressed_size
            if end > len(encoded):
                raise ConversionError(
                    f"{path}: truncated payload for section ({section_x}, {section_y})"
                )
            decoded = decompressor.decompress(
                encoded[offset:end], SERVER_SECTION_BYTES
            )
            offset = end
            compressed_sizes.append(compressed_size)
            for local_y in range(SERVER_SECTION_SIDE):
                source_start = local_y * SERVER_SECTION_SIDE * 4
                destination_start = (
                    (
                        (section_y * SERVER_SECTION_SIDE + local_y) * width
                        + section_x * SERVER_SECTION_SIDE
                    )
                    * 4
                )
                atlas[
                    destination_start : destination_start + SERVER_SECTION_SIDE * 4
                ] = decoded[
                    source_start : source_start + SERVER_SECTION_SIDE * 4
                ]
    if offset != len(encoded):
        raise ConversionError(
            f"{path}: {len(encoded) - offset} trailing bytes after final section"
        )
    return ServerGrid(
        data=bytes(atlas),
        width=width,
        height=height,
        section_grid=(section_width, section_height),
        compressed_sizes=tuple(compressed_sizes),
        source_sha256=sha256(encoded),
        source_bytes=len(encoded),
    )


def _u32_values(encoded: bytes) -> array.array[int]:
    if len(encoded) % 4:
        raise ConversionError("uint32 raster byte length is not divisible by four")
    values = array.array("I")
    if values.itemsize != 4:
        raise ConversionError("Host unsigned-int size is not 32 bits")
    values.frombytes(encoded)
    if sys.byteorder != "little":
        values.byteswap()
    return values


def _histogram_manifest(counter: collections.Counter[int]) -> list[dict[str, int]]:
    return [
        {"value": value, "count": counter[value]}
        for value in sorted(counter)
    ]


def summarize_values(
    values: Iterable[int],
    walkable_clear_mask: int,
) -> dict[str, Any]:
    histogram = collections.Counter(int(value) for value in values)
    bits_union = 0
    for value in histogram:
        bits_union |= value
    return {
        "value_histogram": _histogram_manifest(histogram),
        "bits_union": bits_union,
        "unclassified_bits_union": bits_union
        & ~(CORE_FLAG_MASK | FLAG_OBJECT),
        "flag_counts": {
            "block": sum(count for value, count in histogram.items() if value & FLAG_BLOCK),
            "water": sum(count for value, count in histogram.items() if value & FLAG_WATER),
            "banpk": sum(count for value, count in histogram.items() if value & FLAG_BANPK),
            "object": sum(count for value, count in histogram.items() if value & FLAG_OBJECT),
        },
        "walkable_clear_mask": walkable_clear_mask,
        "walkable_cells": sum(
            count
            for value, count in histogram.items()
            if not value & walkable_clear_mask
        ),
    }


def _pair_counts_manifest(
    counter: collections.Counter[tuple[int, int]],
) -> list[dict[str, int]]:
    return [
        {"client": client, "server": server, "count": count}
        for (client, server), count in sorted(
            counter.items(),
            key=lambda item: (-item[1], item[0][0], item[0][1]),
        )
    ]


def compare_grids(
    client_data: bytes,
    client_width: int,
    client_height: int,
    server_data: bytes,
    server_width: int,
    server_height: int,
    scale_factor: int,
) -> dict[str, Any]:
    if len(client_data) != client_width * client_height:
        raise ConversionError("Client raster dimensions do not match its byte length")
    if len(server_data) != server_width * server_height * 4:
        raise ConversionError("Server raster dimensions do not match its byte length")
    if scale_factor <= 0 or (
        server_width != client_width * scale_factor
        or server_height != client_height * scale_factor
    ):
        raise ConversionError(
            "Client/server dimensions do not match the declared scale factor"
        )

    server_values = _u32_values(server_data)
    raw_pairs: collections.Counter[tuple[int, int]] = collections.Counter()
    normalized_pairs: collections.Counter[tuple[int, int]] = collections.Counter()
    core_pairs: collections.Counter[tuple[int, int]] = collections.Counter()
    samples: list[dict[str, Any]] = []
    raw_mismatches = 0
    normalized_mismatches = 0
    core_mismatches = 0
    strict_mismatches = 0
    for client_y in range(client_height):
        for client_x in range(client_width):
            client_value = client_data[client_y * client_width + client_x]
            client_static = client_value & STATIC_COMPARISON_MASK
            client_core = client_value & CORE_FLAG_MASK
            server_y_start = client_y * scale_factor
            server_x_start = client_x * scale_factor
            for sub_y in range(scale_factor):
                server_y = server_y_start + sub_y
                server_index = server_y * server_width + server_x_start
                for sub_x in range(scale_factor):
                    server_x = server_x_start + sub_x
                    server_value = int(server_values[server_index + sub_x])
                    if client_value != server_value:
                        raw_mismatches += 1
                        raw_pairs[(client_value, server_value)] += 1
                    server_static = server_value & STATIC_COMPARISON_MASK
                    normalized_different = client_static != server_static
                    if normalized_different:
                        normalized_mismatches += 1
                        normalized_pairs[(client_static, server_static)] += 1
                    server_core = server_value & CORE_FLAG_MASK
                    core_different = client_core != server_core
                    if core_different:
                        core_mismatches += 1
                        core_pairs[(client_core, server_core)] += 1
                    if normalized_different or core_different:
                        strict_mismatches += 1
                        if len(samples) < MAX_DIAGNOSTIC_SAMPLES:
                            samples.append(
                                {
                                    "client_cell": [client_x, client_y],
                                    "server_cell": [server_x, server_y],
                                    "client_value": client_value,
                                    "server_value": server_value,
                                    "client_core_flags": client_core,
                                    "server_core_flags": server_core,
                                }
                            )

    strict_pass = normalized_mismatches == 0 and core_mismatches == 0
    return {
        "scale_factor_server_cells_per_client_cell": [
            scale_factor,
            scale_factor,
        ],
        "compared_server_cells": server_width * server_height,
        "normalization": {
            "excluded_mask": FLAG_OBJECT,
            "reason": (
                "ATTR_OBJECT is reserved by the legacy server for runtime object "
                "collision; raw differences remain reported separately."
            ),
        },
        "raw_mismatch_cells": raw_mismatches,
        "raw_mismatch_pairs": _pair_counts_manifest(raw_pairs),
        "static_payload_mismatch_cells": normalized_mismatches,
        "static_payload_mismatch_pairs": _pair_counts_manifest(normalized_pairs),
        "core_flag_mismatch_cells": core_mismatches,
        "core_flag_mismatch_pairs": _pair_counts_manifest(core_pairs),
        "strict_mismatch_cells": strict_mismatches,
        "diagnostic_samples": samples,
        "diagnostic_samples_truncated": strict_mismatches > len(samples),
        "strict_pass": strict_pass,
        "status": "match" if strict_pass else "mismatch",
    }


def _source_settings(map_root: Path, spelling: str) -> tuple[Path, dict[str, Any]]:
    path = find_child_casefold(map_root, spelling)
    if path is None:
        raise ConversionError(f"Missing or ambiguous {spelling} under {map_root}")
    return path, setting_projection(parse_token_file(path))


def convert_map(
    config: dict[str, Any],
    spec: CityMap,
    output_root: Path,
    decompressor: Decompressor,
) -> dict[str, Any]:
    client_root = Path(config["client_root"]).expanduser().resolve()
    server_root = Path(config["server_root"]).expanduser().resolve()
    client_map_root = locate_client_map(client_root / "bin" / "pack", spec)
    if client_map_root is None:
        raise ConversionError(f"Cannot locate client map {spec.map_name}")
    server_map_root = find_child_casefold(
        server_root / "gamefiles" / "data" / "map", spec.map_name
    )
    if server_map_root is None:
        raise ConversionError(f"Cannot locate server map {spec.map_name}")

    client_setting_path, client_settings = _source_settings(
        client_map_root, "setting.txt"
    )
    server_setting_path, server_settings = _source_settings(
        server_map_root, "Setting.txt"
    )
    if client_settings != server_settings:
        raise ConversionError(
            f"{spec.map_name}: client/server Setting mismatch: "
            f"client={client_settings!r}, server={server_settings!r}"
        )
    map_size = client_settings.get("map_size")
    tile_count_x, tile_count_y = _positive_pair(map_size, "MapSize")
    cell_scale = client_settings.get("cell_scale")
    if cell_scale != EXPECTED_CELL_SCALE:
        raise ConversionError(
            f"{spec.map_name}: CellScale {cell_scale!r}, "
            f"expected {EXPECTED_CELL_SCALE}"
        )
    base_position = client_settings.get("base_position")
    if (
        not isinstance(base_position, list)
        or len(base_position) != 2
        or any(not isinstance(value, int) for value in base_position)
    ):
        raise ConversionError(f"{spec.map_name}: invalid BasePosition")
    if any(value % SERVER_SECTREE_SOURCE_UNITS for value in base_position):
        raise ConversionError(
            f"{spec.map_name}: BasePosition is not sectree-aligned: {base_position}"
        )

    tile_source_units = TERRAIN_CELLS_PER_TILE * cell_scale
    if tile_source_units % CLIENT_ATTR_SIDE:
        raise ConversionError("Terrain size is not divisible by client attr width")
    client_cell_source_units = tile_source_units // CLIENT_ATTR_SIDE
    if client_cell_source_units % SERVER_CELL_SOURCE_UNITS:
        raise ConversionError("Client/server attribute resolutions are not integral")
    scale_factor = client_cell_source_units // SERVER_CELL_SOURCE_UNITS
    if tile_source_units % SERVER_SECTREE_SOURCE_UNITS:
        raise ConversionError("Terrain tile size is not sectree-aligned")
    sections_per_tile = tile_source_units // SERVER_SECTREE_SOURCE_UNITS

    client_grid = read_client_grid(client_map_root, (tile_count_x, tile_count_y))
    server_attr_path = find_child_casefold(server_map_root, "server_attr")
    if server_attr_path is None:
        raise ConversionError(f"Missing or ambiguous {spec.map_name}/server_attr")
    server_grid = read_server_attr(
        server_attr_path,
        (
            tile_count_x * sections_per_tile,
            tile_count_y * sections_per_tile,
        ),
        decompressor,
    )
    comparison = compare_grids(
        client_grid.data,
        client_grid.width,
        client_grid.height,
        server_grid.data,
        server_grid.width,
        server_grid.height,
        scale_factor,
    )

    destination = output_root / spec.map_name
    destination.mkdir(parents=True, exist_ok=True)
    client_name = "client_attributes_u8.bin"
    server_name = "server_attributes_le_u32.bin"
    client_output = destination / client_name
    server_output = destination / server_name
    client_output.write_bytes(client_grid.data)
    server_output.write_bytes(server_grid.data)

    map_width_source_units = tile_count_x * tile_source_units
    map_height_source_units = tile_count_y * tile_source_units
    expected = config.get("expected", {})
    client_setting_bytes = client_setting_path.read_bytes()
    server_setting_bytes = server_setting_path.read_bytes()
    client_summary = summarize_values(client_grid.data, FLAG_BLOCK)
    server_summary = summarize_values(
        _u32_values(server_grid.data),
        FLAG_BLOCK | FLAG_OBJECT,
    )
    manifest: dict[str, Any] = {
        "schema": SCHEMA_NAME,
        "schema_version": SCHEMA_VERSION,
        "converter": {
            "name": Path(__file__).name,
            "version": CONVERTER_VERSION,
        },
        "source": {
            "client_commit": expected.get("client_commit"),
            "server_commit": expected.get("server_commit"),
            "city_map": asdict(spec),
            "settings": client_settings,
            "client": {
                "map_virtual_root": f"{spec.client_pack}/{spec.map_name}",
                "setting_sha256": sha256(client_setting_bytes),
                "attr_format": {
                    "endianness": "little",
                    "header": [
                        {"name": "magic", "encoding": "uint16", "value": CLIENT_ATTR_MAGIC},
                        {"name": "width", "encoding": "uint16", "value": CLIENT_ATTR_SIDE},
                        {"name": "height", "encoding": "uint16", "value": CLIENT_ATTR_SIDE},
                    ],
                    "payload_encoding": "uint8_row_major",
                },
                "tiles": list(client_grid.tiles),
            },
            "server": {
                "map_relative_root": f"gamefiles/data/map/{spec.map_name}",
                "setting_sha256": sha256(server_setting_bytes),
                "server_attr_sha256": server_grid.source_sha256,
                "server_attr_bytes": server_grid.source_bytes,
                "format": {
                    "endianness": "little",
                    "section_grid": list(server_grid.section_grid),
                    "section_cells": [SERVER_SECTION_SIDE, SERVER_SECTION_SIDE],
                    "cell_encoding": "uint32_le_row_major",
                    "compression": "lzo1x_per_section",
                    "section_count": len(server_grid.compressed_sizes),
                    "decoded_bytes_per_section": SERVER_SECTION_BYTES,
                    "compressed_size_min": min(server_grid.compressed_sizes),
                    "compressed_size_max": max(server_grid.compressed_sizes),
                    "compressed_size_total": sum(server_grid.compressed_sizes),
                },
            },
        },
        "coordinates": {
            "source_units_per_meter": SOURCE_UNITS_PER_METER,
            "storage_order": "row_major_x_fastest",
            "raster_axes": "source_x_right_source_y_down",
            "map_size_tiles": [tile_count_x, tile_count_y],
            "map_size_source_units": [
                map_width_source_units,
                map_height_source_units,
            ],
            "map_size_meters": [
                map_width_source_units / SOURCE_UNITS_PER_METER,
                map_height_source_units / SOURCE_UNITS_PER_METER,
            ],
            "base_position_source_units": base_position,
            "client_grid": {
                "cell_size_source_units": client_cell_source_units,
                "cell_size_meters": client_cell_source_units
                / SOURCE_UNITS_PER_METER,
            },
            "server_grid": {
                "cell_size_source_units": SERVER_CELL_SOURCE_UNITS,
                "cell_size_meters": SERVER_CELL_SOURCE_UNITS
                / SOURCE_UNITS_PER_METER,
            },
            "godot_centered_mapping": {
                "source_x_meters": "godot_x + map_width_meters / 2",
                "source_y_meters": "map_height_meters / 2 - godot_z",
            },
        },
        "query_semantics": {
            "flags": {
                "block": FLAG_BLOCK,
                "water": FLAG_WATER,
                "banpk": FLAG_BANPK,
                "object": FLAG_OBJECT,
            },
            "walkable_clear_mask": FLAG_BLOCK | FLAG_OBJECT,
            "authoritative_grid": "server_authoritative",
            "notes": [
                "Legacy movement rejects ATTR_BLOCK or ATTR_OBJECT.",
                "ATTR_OBJECT is mutable runtime state; this raster is only its initial state.",
                (
                    "Bits outside block/water/banpk/object are preserved but "
                    "remain semantically unclassified."
                ),
            ],
        },
        "grid_outputs": {
            "client": {
                "path": client_name,
                "encoding": "uint8_row_major",
                "width": client_grid.width,
                "height": client_grid.height,
                "cell_count": client_grid.width * client_grid.height,
                "bytes": len(client_grid.data),
                "sha256": sha256(client_grid.data),
                **client_summary,
            },
            "server_authoritative": {
                "path": server_name,
                "encoding": "uint32_le_row_major",
                "width": server_grid.width,
                "height": server_grid.height,
                "cell_count": server_grid.width * server_grid.height,
                "bytes": len(server_grid.data),
                "sha256": sha256(server_grid.data),
                **server_summary,
            },
        },
        "comparison": comparison,
    }
    manifest_path = destination / "collision_manifest.json"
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
    parser.add_argument(
        "--lzo-library",
        help="Optional path or loader name for liblzo2.",
    )
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        config = load_config(args.config)
        decompressor = Lzo1xDecompressor(args.lzo_library)
        selected = set(args.maps or [spec.key for spec in CITY_MAPS])
        parity_failures: list[str] = []
        for spec in CITY_MAPS:
            if spec.key not in selected:
                continue
            manifest = convert_map(config, spec, args.output_root, decompressor)
            client = manifest["grid_outputs"]["client"]
            server = manifest["grid_outputs"]["server_authoritative"]
            comparison = manifest["comparison"]
            print(
                f"{spec.key}: client={client['width']}x{client['height']}@1m "
                f"server={server['width']}x{server['height']}@0.5m "
                f"raw_mismatches={comparison['raw_mismatch_cells']} "
                f"static_mismatches={comparison['static_payload_mismatch_cells']} "
                f"core_mismatches={comparison['core_flag_mismatch_cells']} "
                f"status={comparison['status']}"
            )
            if not comparison["strict_pass"]:
                parity_failures.append(spec.key)
        if parity_failures:
            print(
                "Client/server attribute parity failed for: "
                + ", ".join(parity_failures),
                file=sys.stderr,
            )
            return 1
        return 0
    except (ConversionError, OSError, KeyError, TypeError, ValueError) as error:
        print(f"attribute conversion failed: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
