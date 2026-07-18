#!/usr/bin/env python3
"""Audita las fuentes 0.4.1 y el vertical slice City1/City2.

El script no modifica los inputs. Comprueba repositorios, formatos de terreno,
resolución CRC de objetos, assets referenciados y paridad de mapas entre el
cliente y el servidor. Solo usa la biblioteca estándar de Python.
"""

from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
import os
import re
import struct
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable


@dataclass(frozen=True)
class CityMap:
    key: str
    empire: str
    city: int
    map_name: str
    client_pack: str
    server_id: int


CITY_MAPS = (
    CityMap("shinsoo_city1", "Shinsoo", 1, "metin2_map_a1", "OutdoorA1", 1),
    CityMap("shinsoo_city2", "Shinsoo", 2, "metin2_map_a3", "OutdoorA3", 3),
    CityMap("chunjo_city1", "Chunjo", 1, "metin2_map_b1", "OutdoorB1", 21),
    CityMap("chunjo_city2", "Chunjo", 2, "metin2_map_b3", "OutdoorB3", 23),
    CityMap("jinno_city1", "Jinno", 1, "metin2_map_c1", "OutdoorC1", 41),
    CityMap("jinno_city2", "Jinno", 2, "metin2_map_c3", "OutdoorC3", 43),
)

CORE_TILE_FILES = (
    "areaambiencedata.txt",
    "areadata.txt",
    "areaproperty.txt",
    "attr.atr",
    "height.raw",
    "minimap.dds",
    "shadowmap.dds",
    "shadowmap.raw",
    "tile.raw",
    "water.wtr",
)

PROPERTY_EXTENSIONS = {".pra", ".prb", ".prd", ".pre", ".prt"}
FILE_REFERENCE_KEYS = {"buildingfile", "dungeonblockfile", "effectfile", "treefile"}


class Audit:
    def __init__(self) -> None:
        self.checks: list[dict[str, Any]] = []
        self.warnings: list[str] = []

    def check(self, name: str, passed: bool, detail: Any = None) -> bool:
        item: dict[str, Any] = {"name": name, "status": "pass" if passed else "fail"}
        if detail is not None:
            item["detail"] = detail
        self.checks.append(item)
        return passed

    def warn(self, message: str) -> None:
        self.warnings.append(message)

    @property
    def failed(self) -> list[dict[str, Any]]:
        return [item for item in self.checks if item["status"] == "fail"]


def run_git(root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(root), *args],
        check=False,
        capture_output=True,
        text=True,
        env={**os.environ, "GIT_NO_LAZY_FETCH": "1"},
    )


def find_child_casefold(root: Path, wanted: str) -> Path | None:
    if not root.is_dir():
        return None
    matches = [entry for entry in root.iterdir() if entry.name.casefold() == wanted.casefold()]
    if len(matches) != 1:
        return None
    return matches[0]


def parse_token_file(path: Path) -> dict[str, list[str]]:
    result: dict[str, list[str]] = {}
    text = path.read_bytes().decode("utf-8", errors="replace")
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or line.startswith("//"):
            continue
        parts = line.split()
        if len(parts) >= 2:
            result[parts[0].casefold()] = [part.strip('"') for part in parts[1:]]
    return result


def setting_projection(tokens: dict[str, list[str]]) -> dict[str, Any]:
    def numbers(key: str, cast: type[int] | type[float]) -> list[int] | list[float] | None:
        values = tokens.get(key)
        if not values:
            return None
        try:
            return [cast(value) for value in values]
        except ValueError:
            return None

    texture_values = tokens.get("textureset") or []
    environment_values = tokens.get("environment") or []
    return {
        "cell_scale": (numbers("cellscale", int) or [None])[0],
        "height_scale": (numbers("heightscale", float) or [None])[0],
        "view_radius": (numbers("viewradius", int) or [None])[0],
        "map_size": numbers("mapsize", int),
        "base_position": numbers("baseposition", int),
        "texture_set": Path(texture_values[0].replace("\\", "/")).name.casefold()
        if texture_values
        else None,
        "environment": Path(environment_values[0].replace("\\", "/")).name.casefold()
        if environment_values
        else None,
    }


def parse_area_crcs(path: Path) -> list[int]:
    result: list[int] = []
    text = path.read_bytes().decode("ascii", errors="ignore")
    for line in text.splitlines():
        match = re.fullmatch(r"\s+(\d+)\s*", line)
        if match:
            result.append(int(match.group(1)))
    return result


def decode_legacy_text(data: bytes) -> str:
    """Prioriza UTF-8 y usa CP949 para los metadatos originales coreanos."""
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return data.decode("cp949", errors="replace")


def parse_property(path: Path) -> tuple[int | None, dict[str, str]]:
    lines = decode_legacy_text(path.read_bytes()).splitlines()
    crc: int | None = None
    if len(lines) >= 2:
        try:
            crc = int(lines[1].strip())
        except ValueError:
            pass
    fields: dict[str, str] = {}
    for line in lines[2:]:
        match = re.match(r"^\s*([A-Za-z][A-Za-z0-9_]*)\s+(.+?)\s*$", line)
        if match:
            fields[match.group(1).casefold()] = match.group(2).strip().strip('"')
    return crc, fields


def normalize_resource_reference(value: str) -> str:
    normalized = value.strip().strip('"').replace("\\", "/")
    normalized = re.sub(r"^[A-Za-z]:/+", "", normalized)
    normalized = re.sub(r"/+", "/", normalized).lstrip("/")
    return normalized.casefold()


def build_property_index(property_root: Path) -> tuple[dict[int, list[Path]], dict[Path, dict[str, str]]]:
    by_crc: dict[int, list[Path]] = collections.defaultdict(list)
    fields_by_path: dict[Path, dict[str, str]] = {}
    for path in property_root.rglob("*"):
        if not path.is_file() or path.suffix.casefold() not in PROPERTY_EXTENSIONS:
            continue
        crc, fields = parse_property(path)
        if crc is not None:
            by_crc[crc].append(path)
            fields_by_path[path] = fields
    return dict(by_crc), fields_by_path


def build_virtual_resource_index(pack_root: Path) -> tuple[set[str], dict[str, list[str]]]:
    resources: set[str] = set()
    spellings: dict[str, list[str]] = collections.defaultdict(list)
    overlays_by_name = {
        entry.name.casefold(): entry
        for entry in pack_root.iterdir()
        if entry.is_dir()
    }
    ordered_overlays: list[Path] = []
    index_path = find_child_casefold(pack_root, "Index")
    if index_path is not None and index_path.is_file():
        for raw_line in index_path.read_bytes().decode("ascii", errors="ignore").splitlines():
            parts = raw_line.split()
            if not parts:
                continue
            overlay = overlays_by_name.pop(parts[0].casefold(), None)
            if overlay is not None:
                ordered_overlays.append(overlay)
    ordered_overlays.extend(overlays_by_name[name] for name in sorted(overlays_by_name))

    for overlay in ordered_overlays:
        for path in overlay.rglob("*"):
            if not path.is_file():
                continue
            virtual = path.relative_to(overlay).as_posix()
            normalized = normalize_resource_reference(virtual)
            resources.add(normalized)
            spellings[normalized].append(path.relative_to(pack_root).as_posix())
    return resources, dict(spellings)


def inspect_gr2_header(path: Path) -> dict[str, Any]:
    data = path.read_bytes()
    signature_little_endian_32 = bytes.fromhex("b867b0caf86db10f84728c7e5e19001e")
    if len(data) < 88 or data[:16] != signature_little_endian_32:
        raise ValueError("unrecognized GR2 signature or truncated file")

    headers_size, header_format, reserved1, reserved2 = struct.unpack_from("<4I", data, 16)
    if header_format != 0 or reserved1 != 0 or reserved2 != 0:
        raise ValueError(
            f"unsupported GR2 magic fields: format={header_format}, "
            f"reserved={reserved1},{reserved2}"
        )
    header = struct.unpack_from("<14I", data, 32)
    version, declared_size, _, sections_offset, section_count = header[:5]
    tag = header[9]
    if version not in {6, 7}:
        raise ValueError(f"unsupported GR2 version {version}")
    if declared_size != len(data):
        raise ValueError(f"GR2 declared size {declared_size}, actual {len(data)}")

    section_header_start = 32 + sections_offset
    section_headers_end = section_header_start + section_count * 44
    if section_headers_end != headers_size or section_headers_end > len(data):
        raise ValueError("invalid GR2 section header layout")
    compressions: list[int] = []
    for section in range(section_count):
        values = struct.unpack_from("<11I", data, section_header_start + section * 44)
        compression, offset, compressed_size, uncompressed_size = values[:4]
        if offset + compressed_size > len(data):
            raise ValueError(f"GR2 section {section} exceeds file size")
        if compression == 0 and compressed_size != uncompressed_size:
            raise ValueError(f"GR2 section {section} has inconsistent raw sizes")
        compressions.append(compression)
    return {
        "signature": data[:16].hex(),
        "endianness": "little",
        "pointer_bits": 32,
        "version": version,
        "tag": tag,
        "section_count": section_count,
        "section_compressions": compressions,
        "bytes": len(data),
    }


def validate_tile_binary_files(tile: Path) -> list[str]:
    errors: list[str] = []

    def file(name: str) -> Path | None:
        return find_child_casefold(tile, name)

    height = file("height.raw")
    if height and height.stat().st_size != 131 * 131 * 2:
        errors.append(f"{tile.name}/height.raw: tamaño {height.stat().st_size}")

    attr = file("attr.atr")
    if attr:
        data = attr.read_bytes()
        if len(data) != 6 + 256 * 256:
            errors.append(f"{tile.name}/attr.atr: tamaño {len(data)}")
        elif struct.unpack_from("<HHH", data) != (2634, 256, 256):
            errors.append(f"{tile.name}/attr.atr: cabecera inválida")

    tile_map = file("tile.raw")
    if tile_map and tile_map.stat().st_size != 258 * 258:
        errors.append(f"{tile.name}/tile.raw: tamaño {tile_map.stat().st_size}")

    water = file("water.wtr")
    if water:
        data = water.read_bytes()
        if len(data) < 7:
            errors.append(f"{tile.name}/water.wtr: truncado")
        else:
            magic, width, height_value, layers = struct.unpack_from("<HHHB", data)
            valid_sizes = {7 + 128 * 128 + layers * 2, 7 + 128 * 128 + layers * 4}
            if (magic, width, height_value) != (5426, 128, 128) or len(data) not in valid_sizes:
                errors.append(f"{tile.name}/water.wtr: cabecera o tamaño inválido")

    shadow_raw = file("shadowmap.raw")
    if shadow_raw and shadow_raw.stat().st_size != 256 * 256 * 2:
        errors.append(f"{tile.name}/shadowmap.raw: tamaño {shadow_raw.stat().st_size}")

    for name in ("minimap.dds", "shadowmap.dds"):
        image = file(name)
        if image:
            data = image.read_bytes()[:20]
            if len(data) < 20 or data[:4] != b"DDS ":
                errors.append(f"{tile.name}/{name}: no es DDS")
            else:
                height_value, width = struct.unpack_from("<II", data, 12)
                if (width, height_value) != (256, 256):
                    errors.append(f"{tile.name}/{name}: {width}x{height_value}")
    return errors


def read_height_core(path: Path) -> tuple[int, ...]:
    raw_side = 131
    core_side = 129
    data = path.read_bytes()
    if len(data) != raw_side * raw_side * 2:
        raise ValueError(f"invalid height.raw size: {len(data)}")
    values = struct.unpack(f"<{raw_side * raw_side}H", data)
    return tuple(
        values[(y + 1) * raw_side + x + 1]
        for y in range(core_side)
        for x in range(core_side)
    )


def summarize_height_seams(
    root: Path,
    map_size: list[int],
    height_scale: float,
) -> dict[str, Any]:
    core_side = 129
    tile_count_x, tile_count_y = map_size
    cores: dict[tuple[int, int], tuple[int, ...]] = {}
    for tile_y in range(tile_count_y):
        for tile_x in range(tile_count_x):
            tile = find_child_casefold(root, f"{tile_x:03d}{tile_y:03d}")
            if tile is None:
                raise ValueError(f"missing terrain tile {tile_x:03d}{tile_y:03d}")
            height = find_child_casefold(tile, "height.raw")
            if height is None:
                raise ValueError(f"missing {tile.name}/height.raw")
            cores[(tile_x, tile_y)] = read_height_core(height)

    shared_edges = 0
    affected_edges: set[str] = set()
    differences: list[dict[str, Any]] = []

    def compare(
        axis: str,
        first_xy: tuple[int, int],
        second_xy: tuple[int, int],
    ) -> None:
        nonlocal shared_edges
        shared_edges += 1
        first = cores[first_xy]
        second = cores[second_xy]
        edge = (
            f"{first_xy[0]:03d}{first_xy[1]:03d}"
            f"->{second_xy[0]:03d}{second_xy[1]:03d}"
        )
        for offset in range(core_side):
            if axis == "x":
                first_value = first[offset * core_side + core_side - 1]
                second_value = second[offset * core_side]
            else:
                first_value = first[(core_side - 1) * core_side + offset]
                second_value = second[offset]
            if first_value == second_value:
                continue
            affected_edges.add(edge)
            differences.append(
                {
                    "axis": axis,
                    "edge": edge,
                    "offset": offset,
                    "first_raw": first_value,
                    "second_raw": second_value,
                    "raw_delta": second_value - first_value,
                    "abs_raw_delta": abs(second_value - first_value),
                }
            )

    for tile_y in range(tile_count_y):
        for tile_x in range(tile_count_x - 1):
            compare("x", (tile_x, tile_y), (tile_x + 1, tile_y))
    for tile_y in range(tile_count_y - 1):
        for tile_x in range(tile_count_x):
            compare("y", (tile_x, tile_y), (tile_x, tile_y + 1))

    max_raw_delta = max(
        (item["abs_raw_delta"] for item in differences),
        default=0,
    )
    return {
        "shared_edges": shared_edges,
        "shared_samples_compared": shared_edges * core_side,
        "mismatch_samples": len(differences),
        "affected_edges": len(affected_edges),
        "max_abs_raw_delta": max_raw_delta,
        "max_abs_meters_delta": max_raw_delta * height_scale / 100.0,
        "differences": differences[:100],
        "differences_truncated": len(differences) > 100,
    }


def audit_git_repo(
    audit: Audit,
    label: str,
    root: Path,
    expected_commit: str,
    expected_tracked: int | None = None,
) -> dict[str, Any]:
    info: dict[str, Any] = {"root": str(root)}
    audit.check(f"{label}.root", root.is_dir(), str(root))
    if not root.is_dir():
        return info

    head = run_git(root, "rev-parse", "HEAD")
    commit = head.stdout.strip() if head.returncode == 0 else None
    info["commit"] = commit
    audit.check(f"{label}.commit", commit == expected_commit, {"actual": commit, "expected": expected_commit})

    tracked = run_git(root, "ls-files")
    tracked_count = len(tracked.stdout.splitlines()) if tracked.returncode == 0 else None
    info["tracked_files"] = tracked_count
    if expected_tracked is not None:
        audit.check(
            f"{label}.tracked_files",
            tracked_count == expected_tracked,
            {"actual": tracked_count, "expected": expected_tracked},
        )

    deleted = run_git(root, "ls-files", "--deleted")
    deleted_paths = deleted.stdout.splitlines() if deleted.returncode == 0 else ["git-error"]
    info["missing_tracked_files"] = len(deleted_paths)
    audit.check(f"{label}.missing_tracked_files", not deleted_paths, deleted_paths[:50])

    modified = run_git(root, "status", "--porcelain", "--untracked-files=no")
    modified_paths = modified.stdout.splitlines() if modified.returncode == 0 else ["git-error"]
    info["modified_tracked_files"] = modified_paths
    audit.check(f"{label}.modified_tracked_files", not modified_paths, modified_paths[:50])

    fsck = run_git(root, "fsck", "--full", "--no-reflogs")
    audit.check(f"{label}.git_fsck", fsck.returncode == 0, fsck.stdout.strip() or fsck.stderr.strip())
    return info


def locate_client_map(pack_root: Path, spec: CityMap) -> Path | None:
    overlay = find_child_casefold(pack_root, spec.client_pack)
    return find_child_casefold(overlay, spec.map_name) if overlay else None


def audit_client_map(audit: Audit, pack_root: Path, spec: CityMap) -> dict[str, Any]:
    result: dict[str, Any] = {
        "empire": spec.empire,
        "city": spec.city,
        "map_name": spec.map_name,
        "server_id": spec.server_id,
    }
    root = locate_client_map(pack_root, spec)
    result["root"] = str(root) if root else None
    if not audit.check(f"maps.{spec.key}.client_root", root is not None, result["root"]):
        return result
    assert root is not None

    setting_path = find_child_casefold(root, "setting.txt")
    if not audit.check(f"maps.{spec.key}.client_setting", setting_path is not None):
        return result
    assert setting_path is not None
    settings = setting_projection(parse_token_file(setting_path))
    result["client_settings"] = settings

    map_size = settings.get("map_size")
    expected_tiles: set[str] = set()
    if isinstance(map_size, list) and len(map_size) == 2 and all(isinstance(v, int) for v in map_size):
        expected_tiles = {
            f"{x:03d}{y:03d}" for x in range(int(map_size[0])) for y in range(int(map_size[1]))
        }
    actual_tiles = {
        entry.name for entry in root.iterdir() if entry.is_dir() and re.fullmatch(r"\d{6}", entry.name)
    }
    result["tile_count"] = len(actual_tiles)
    audit.check(
        f"maps.{spec.key}.tile_grid",
        actual_tiles == expected_tiles,
        {"missing": sorted(expected_tiles - actual_tiles), "extra": sorted(actual_tiles - expected_tiles)},
    )

    missing_core: list[str] = []
    binary_errors: list[str] = []
    object_crcs: list[int] = []
    for tile_name in sorted(actual_tiles):
        tile = root / tile_name
        for name in CORE_TILE_FILES:
            if find_child_casefold(tile, name) is None:
                missing_core.append(f"{tile_name}/{name}")
        binary_errors.extend(validate_tile_binary_files(tile))
        area_data = find_child_casefold(tile, "areadata.txt")
        if area_data:
            object_crcs.extend(parse_area_crcs(area_data))

    result["object_instances"] = len(object_crcs)
    result["object_crcs"] = sorted(set(object_crcs))
    audit.check(f"maps.{spec.key}.core_tile_files", not missing_core, missing_core[:100])
    audit.check(f"maps.{spec.key}.binary_formats", not binary_errors, binary_errors[:100])
    if (
        not missing_core
        and not binary_errors
        and isinstance(map_size, list)
        and len(map_size) == 2
    ):
        height_scale = settings.get("height_scale")
        seams = summarize_height_seams(
            root,
            [int(map_size[0]), int(map_size[1])],
            float(height_scale) if isinstance(height_scale, (int, float)) else 1.0,
        )
        result["height_seams"] = seams
        if seams["mismatch_samples"]:
            audit.warn(
                f"{spec.map_name}: {seams['mismatch_samples']} diferencias de altura "
                f"en {seams['affected_edges']} bordes; máximo "
                f"{seams['max_abs_meters_delta']:.3f} m"
            )
    return result


def parse_server_map_index(path: Path) -> dict[str, int]:
    result: dict[str, int] = {}
    for raw_line in path.read_bytes().decode("utf-8", errors="replace").splitlines():
        parts = raw_line.split()
        if len(parts) >= 2:
            try:
                result[parts[1].casefold()] = int(parts[0])
            except ValueError:
                continue
    return result


def count_spawn_rows(path: Path) -> int:
    count = 0
    for raw_line in path.read_bytes().decode("utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if line and not line.startswith("//") and not line.startswith("#"):
            count += 1
    return count


def audit_server_map(
    audit: Audit,
    map_root: Path,
    map_index: dict[str, int],
    spec: CityMap,
    client_result: dict[str, Any],
) -> dict[str, Any]:
    result: dict[str, Any] = {}
    root = find_child_casefold(map_root, spec.map_name)
    result["root"] = str(root) if root else None
    if not audit.check(f"maps.{spec.key}.server_root", root is not None, result["root"]):
        return result
    assert root is not None

    required = ("Setting.txt", "Town.txt", "boss.txt", "npc.txt", "regen.txt", "server_attr", "stone.txt")
    missing = [name for name in required if find_child_casefold(root, name) is None]
    audit.check(f"maps.{spec.key}.server_files", not missing, missing)

    actual_id = map_index.get(spec.map_name.casefold())
    result["map_id"] = actual_id
    audit.check(
        f"maps.{spec.key}.server_map_id",
        actual_id == spec.server_id,
        {"actual": actual_id, "expected": spec.server_id},
    )

    setting_path = find_child_casefold(root, "Setting.txt")
    if setting_path:
        settings = setting_projection(parse_token_file(setting_path))
        result["settings"] = settings
        client_settings = client_result.get("client_settings")
        audit.check(
            f"maps.{spec.key}.client_server_settings",
            settings == client_settings,
            {"client": client_settings, "server": settings},
        )

    spawn_counts: dict[str, int] = {}
    for name in ("boss.txt", "npc.txt", "regen.txt", "stone.txt"):
        path = find_child_casefold(root, name)
        if path:
            spawn_counts[name] = count_spawn_rows(path)
    result["spawn_rows"] = spawn_counts

    server_attr = find_child_casefold(root, "server_attr")
    attr_size = server_attr.stat().st_size if server_attr else 0
    result["server_attr_bytes"] = attr_size
    audit.check(f"maps.{spec.key}.server_attr_nonempty", attr_size > 0, attr_size)
    return result


def audit_city_object_assets(
    audit: Audit,
    pack_root: Path,
    map_results: dict[str, dict[str, Any]],
    configured_aliases: dict[str, str],
) -> dict[str, Any]:
    property_overlay = find_child_casefold(pack_root, "Property")
    property_root = find_child_casefold(property_overlay, "property") if property_overlay else None
    if not audit.check("assets.property_root", property_root is not None, str(property_root)):
        return {}
    assert property_root is not None

    properties, fields_by_path = build_property_index(property_root)
    audit.check("assets.property_entries", len(properties) > 0, len(properties))

    used_crcs: set[int] = set()
    instance_count = 0
    for result in map_results.values():
        used_crcs.update(result.get("object_crcs", []))
        instance_count += int(result.get("object_instances", 0))

    unresolved = sorted(crc for crc in used_crcs if crc not in properties)
    ambiguous = {str(crc): [str(path) for path in properties[crc]] for crc in used_crcs if len(properties.get(crc, [])) > 1}
    audit.check("assets.city_object_crcs_resolved", not unresolved, unresolved[:100])
    audit.check("assets.city_object_crcs_unique", not ambiguous, ambiguous)

    virtual_resources, resource_spellings = build_virtual_resource_index(pack_root)
    aliases = {
        normalize_resource_reference(source): normalize_resource_reference(target)
        for source, target in configured_aliases.items()
    }
    invalid_aliases = {source: target for source, target in aliases.items() if target not in virtual_resources}
    audit.check("assets.alias_targets_exist", not invalid_aliases, invalid_aliases)
    missing_references: list[dict[str, Any]] = []
    resolved_aliases: list[dict[str, Any]] = []
    resolved_files: set[str] = set()
    referenced_extensions: collections.Counter[str] = collections.Counter()
    property_types: collections.Counter[str] = collections.Counter()
    resolved_reference_count = 0
    for crc in sorted(used_crcs):
        paths = properties.get(crc, [])
        if len(paths) != 1:
            continue
        path = paths[0]
        fields = fields_by_path[path]
        property_types[fields.get("propertytype", "unknown")] += 1
        for key in FILE_REFERENCE_KEYS:
            value = fields.get(key)
            if not value:
                continue
            normalized = normalize_resource_reference(value)
            referenced_extensions[Path(normalized).suffix.casefold()] += 1
            if normalized in virtual_resources:
                resolved_reference_count += 1
                resolved_files.add(normalized)
            elif normalized in aliases and aliases[normalized] in virtual_resources:
                resolved_reference_count += 1
                resolved_files.add(aliases[normalized])
                resolved_aliases.append(
                    {
                        "crc": crc,
                        "source": normalized,
                        "target": aliases[normalized],
                    }
                )
            else:
                missing_references.append(
                    {"crc": crc, "property": str(path.relative_to(property_root)), "field": key, "value": value}
                )
    audit.check("assets.city_property_files_resolved", not missing_references, missing_references[:100])
    for alias in resolved_aliases:
        audit.warn(f"Alias provisional de asset: {alias['source']} -> {alias['target']}")

    unique_extensions = collections.Counter(
        Path(resource).suffix.casefold()
        for resource in resolved_files
    )
    gr2_files = sorted(
        resource for resource in resolved_files if Path(resource).suffix.casefold() == ".gr2"
    )
    gr2_errors: list[dict[str, str]] = []
    gr2_headers: list[dict[str, Any]] = []
    for resource in gr2_files:
        spellings = resource_spellings.get(resource, [])
        if not spellings:
            gr2_errors.append({"resource": resource, "error": "no physical spelling"})
            continue
        try:
            header = inspect_gr2_header(pack_root / spellings[0])
            header["resource"] = resource
            gr2_headers.append(header)
        except (OSError, ValueError, struct.error) as error:
            gr2_errors.append({"resource": resource, "error": str(error)})
    audit.check("assets.city_gr2_headers_recognized", not gr2_errors, gr2_errors[:100])

    gr2_variants: collections.Counter[tuple[Any, ...]] = collections.Counter()
    gr2_compressions: collections.Counter[int] = collections.Counter()
    gr2_tags: collections.Counter[int] = collections.Counter()
    for header in gr2_headers:
        gr2_variants[
            (
                header["signature"],
                header["endianness"],
                header["pointer_bits"],
                header["version"],
                header["section_count"],
            )
        ] += 1
        gr2_compressions.update(header["section_compressions"])
        gr2_tags[header["tag"]] += 1

    return {
        "object_instances": instance_count,
        "unique_object_crcs": len(used_crcs),
        "property_catalog_entries": len(properties),
        "resolved_file_references": resolved_reference_count,
        "unique_resolved_files": len(resolved_files),
        "unique_files_by_extension": dict(sorted(unique_extensions.items())),
        "missing_file_references": missing_references,
        "resolved_via_alias": resolved_aliases,
        "property_types": dict(sorted(property_types.items())),
        "referenced_extensions": dict(sorted(referenced_extensions.items())),
        "gr2_inventory": {
            "unique_files": len(gr2_files),
            "total_bytes": sum(header["bytes"] for header in gr2_headers),
            "format_variants": [
                {
                    "signature": key[0],
                    "endianness": key[1],
                    "pointer_bits": key[2],
                    "version": key[3],
                    "section_count": key[4],
                    "files": count,
                }
                for key, count in sorted(gr2_variants.items())
            ],
            "section_compressions": {
                str(key): value for key, value in sorted(gr2_compressions.items())
            },
            "tags": {str(key): value for key, value in sorted(gr2_tags.items())},
            "errors": gr2_errors,
            "note": "Solo inspección estructural; no descomprime mallas, materiales ni animaciones.",
        },
        "note": "No incluye todavía todas las dependencias internas de GR2, SPT o MSE.",
    }


def load_config(path: Path) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def perform_audit(config: dict[str, Any]) -> dict[str, Any]:
    audit = Audit()
    client_root = Path(config["client_root"]).expanduser().resolve()
    server_root = Path(config["server_root"]).expanduser().resolve()
    expected = config.get("expected", {})

    inputs = {
        "client": audit_git_repo(
            audit,
            "client",
            client_root,
            expected.get("client_commit", ""),
            expected.get("client_tracked_files"),
        ),
        "server": audit_git_repo(
            audit,
            "server",
            server_root,
            expected.get("server_commit", ""),
        ),
    }

    pack_root = client_root / "bin" / "pack"
    server_map_root = server_root / "gamefiles" / "data" / "map"
    audit.check("client.pack_root", pack_root.is_dir(), str(pack_root))
    audit.check("server.map_root", server_map_root.is_dir(), str(server_map_root))

    map_results: dict[str, dict[str, Any]] = {}
    server_index: dict[str, int] = {}
    index_path = find_child_casefold(server_map_root, "index") if server_map_root.is_dir() else None
    if audit.check("server.map_index", index_path is not None, str(index_path)):
        assert index_path is not None
        server_index = parse_server_map_index(index_path)

    if pack_root.is_dir() and server_map_root.is_dir():
        for spec in CITY_MAPS:
            client_result = audit_client_map(audit, pack_root, spec)
            server_result = audit_server_map(audit, server_map_root, server_index, spec, client_result)
            map_results[spec.key] = {**client_result, "server": server_result}

    asset_result = (
        audit_city_object_assets(audit, pack_root, map_results, config.get("asset_aliases", {}))
        if pack_root.is_dir()
        else {}
    )
    passed = len(audit.checks) - len(audit.failed)
    return {
        "schema_version": 1,
        "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "ok": not audit.failed,
        "summary": {
            "checks": len(audit.checks),
            "passed": passed,
            "failed": len(audit.failed),
            "warnings": len(audit.warnings),
        },
        "inputs": inputs,
        "maps": map_results,
        "assets": asset_result,
        "warnings": audit.warnings,
        "checks": audit.checks,
    }


def print_summary(report: dict[str, Any]) -> None:
    summary = report["summary"]
    status = "OK" if report["ok"] else "FALLO"
    print(
        f"Auditoría {status}: {summary['passed']}/{summary['checks']} checks, "
        f"{summary['failed']} fallos, {summary['warnings']} avisos"
    )
    for item in report["checks"]:
        if item["status"] == "fail":
            print(f"  FAIL {item['name']}: {item.get('detail')}")
    assets = report.get("assets", {})
    if assets:
        print(
            "  City1/City2: "
            f"{assets.get('object_instances', 0)} instancias, "
            f"{assets.get('unique_object_crcs', 0)} CRC únicos, "
            f"{assets.get('resolved_file_references', 0)} referencias de asset resueltas"
        )


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    local_config = project_root / "config" / "source-layout.local.json"
    example_config = project_root / "config" / "source-layout.example.json"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--config",
        type=Path,
        default=local_config if local_config.exists() else example_config,
        help="JSON con las rutas canónicas del cliente y el servidor",
    )
    parser.add_argument("--output", type=Path, help="Escribe el informe JSON en esta ruta")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    report = perform_audit(load_config(args.config))
    print_summary(report)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
