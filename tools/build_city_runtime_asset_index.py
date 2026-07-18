#!/usr/bin/env python3
"""Construye el índice local que enlaza placements City con GLB convertidos."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import struct
from pathlib import Path
from typing import Any, Iterable


INDEX_SCHEMA = "metin2.city_runtime_asset_index"
INDEX_SCHEMA_VERSION = 1
SPEC_SCHEMA_VERSION = 1
RESOURCE_SEPARATOR = re.compile(r"/+")


class AssetIndexError(RuntimeError):
    """An integrity error prevents publishing a trustworthy runtime index."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_json(path: Path, context: str) -> dict[str, Any]:
    try:
        parsed = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise AssetIndexError(f"{context}: cannot read valid JSON from {path}") from error
    if not isinstance(parsed, dict):
        raise AssetIndexError(f"{context}: root must be an object")
    return parsed


def normalize_resource(value: str) -> str:
    normalized = RESOURCE_SEPARATOR.sub("/", value.strip().replace("\\", "/")).casefold()
    parts: list[str] = []
    for part in normalized.split("/"):
        if not part or part == ".":
            continue
        if part == "..":
            raise AssetIndexError(f"resource contains parent traversal: {value!r}")
        parts.append(part)
    return "/".join(parts)


def finite_number(value: Any, context: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise AssetIndexError(f"{context}: expected a finite number")
    result = float(value)
    if not math.isfinite(result):
        raise AssetIndexError(f"{context}: expected a finite number")
    return result


def numeric_vector(value: Any, length: int, context: str) -> list[float]:
    if not isinstance(value, list) or len(value) != length:
        raise AssetIndexError(f"{context}: expected {length} components")
    return [finite_number(component, context) for component in value]


def validate_identity_scale_shear(value: Any, context: str) -> list[list[float]]:
    if not isinstance(value, list) or len(value) != 3:
        raise AssetIndexError(f"{context}: expected a 3x3 matrix")
    result: list[list[float]] = []
    for row_index, row in enumerate(value):
        parsed_row = numeric_vector(row, 3, f"{context} row {row_index}")
        for column_index, component in enumerate(parsed_row):
            expected = 1.0 if row_index == column_index else 0.0
            if not math.isclose(component, expected, abs_tol=1e-7):
                raise AssetIndexError(
                    f"{context}: v1 only supports identity scale/shear"
                )
        result.append(parsed_row)
    return result


def path_within(path: Path, root: Path, context: str) -> Path:
    try:
        return path.relative_to(root)
    except ValueError as error:
        raise AssetIndexError(f"{context}: {path} is outside {root}") from error


def resolve_generated_path(project_root: Path, raw_path: Any, context: str) -> Path:
    if not isinstance(raw_path, str) or not raw_path.strip():
        raise AssetIndexError(f"{context}: path must be a non-empty string")
    candidate = Path(raw_path)
    if candidate.is_absolute():
        raise AssetIndexError(f"{context}: absolute paths are forbidden")
    try:
        resolved = (project_root / candidate).resolve(strict=True)
    except OSError as error:
        raise AssetIndexError(f"{context}: missing path {candidate}") from error
    path_within(resolved, (project_root / "generated").resolve(), context)
    return resolved


def runtime_relative_path(path: Path, index_parent: Path) -> str:
    return Path(os.path.relpath(path, index_parent)).as_posix()


def validate_glb(path: Path, context: str) -> None:
    size = path.stat().st_size
    if size < 20:
        raise AssetIndexError(f"{context}: GLB is shorter than its header")
    data = path.read_bytes()
    magic, version, declared_size = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2 or declared_size != size:
        raise AssetIndexError(f"{context}: invalid GLB v2 header or declared size")
    offset = 12
    chunk_types: list[bytes] = []
    json_document: dict[str, Any] | None = None
    while offset < size:
        if size - offset < 8:
            raise AssetIndexError(f"{context}: truncated GLB chunk header")
        chunk_length, chunk_type = struct.unpack_from("<I4s", data, offset)
        offset += 8
        if chunk_length == 0 or chunk_length % 4 != 0 or chunk_length > size - offset:
            raise AssetIndexError(f"{context}: invalid or truncated GLB chunk")
        chunk = data[offset : offset + chunk_length]
        offset += chunk_length
        chunk_types.append(chunk_type)
        if len(chunk_types) == 1 and chunk_type != b"JSON":
            raise AssetIndexError(f"{context}: first GLB chunk is not JSON")
        if chunk_type == b"JSON":
            if json_document is not None:
                raise AssetIndexError(f"{context}: duplicate GLB JSON chunk")
            try:
                parsed = json.loads(chunk.rstrip(b" \t\r\n\x00").decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError) as error:
                raise AssetIndexError(f"{context}: invalid GLB JSON chunk") from error
            if not isinstance(parsed, dict):
                raise AssetIndexError(f"{context}: GLB JSON root is not an object")
            json_document = parsed
    if offset != size or json_document is None:
        raise AssetIndexError(f"{context}: incomplete GLB chunk table")
    asset = json_document.get("asset")
    if not isinstance(asset, dict) or str(asset.get("version", "")) != "2.0":
        raise AssetIndexError(f"{context}: GLB JSON does not declare glTF 2.0")


def validated_speedtree_triangles(metadata: dict[str, Any], context: str) -> int:
    if metadata.get("coordinate_policy") != "raw_speedtree":
        raise AssetIndexError(f"{context}: speedtree metadata must be raw_speedtree")
    branches: dict[str, Any] = metadata.get("branches", {})
    fronds: dict[str, Any] = metadata.get("fronds", {})
    leaves: dict[str, Any] = metadata.get("leaves", {})
    triangles = (
        len(branches.get("indices", [])) // 3
        + len(fronds.get("indices", [])) // 3
        + 2 * int(leaves.get("leaf_count", 0))
    )
    if triangles <= 0:
        raise AssetIndexError(f"{context}: speedtree payload has no geometry")
    return triangles


def identity_initial_placement() -> dict[str, Any]:
    return {
        "flags": 0,
        "orientation": [0.0, 0.0, 0.0, 1.0],
        "position": [0.0, 0.0, 0.0],
        "scale_shear": [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]],
    }


def validated_initial_placement(metadata: dict[str, Any], context: str) -> dict[str, Any]:
    if metadata.get("coordinate_policy") != "raw_granny":
        raise AssetIndexError(f"{context}: extractor coordinate_policy must be raw_granny")
    if metadata.get("model_initial_placement_applied") is not False:
        raise AssetIndexError(
            f"{context}: model initial placement must remain unapplied in the GLB"
        )
    art_tool = metadata.get("art_tool_info")
    units_per_meter = art_tool.get("units_per_meter") if isinstance(art_tool, dict) else None
    if (
        isinstance(units_per_meter, bool)
        or not isinstance(units_per_meter, (int, float))
        or not math.isclose(float(units_per_meter), 100.0)
    ):
        raise AssetIndexError(f"{context}: expected 100 Granny units per metre")
    models = metadata.get("models")
    if not isinstance(models, list) or len(models) != 1 or not isinstance(models[0], dict):
        raise AssetIndexError(f"{context}: v1 requires exactly one model")
    meshes = metadata.get("meshes")
    if not isinstance(meshes, list) or not meshes:
        raise AssetIndexError(f"{context}: metadata contains no meshes")
    if any(not isinstance(mesh, dict) or mesh.get("rigid") is not True for mesh in meshes):
        raise AssetIndexError(f"{context}: v1 only supports rigid meshes")

    model: dict[str, Any] = models[0]
    placement = model.get("initial_placement")
    if not isinstance(placement, dict):
        raise AssetIndexError(f"{context}: model has no initial placement")
    flags = placement.get("flags")
    if isinstance(flags, bool) or not isinstance(flags, int) or flags < 0 or flags & ~7:
        raise AssetIndexError(f"{context}: unsupported Granny transform flags")
    position = numeric_vector(placement.get("position"), 3, f"{context} position")
    orientation = numeric_vector(
        placement.get("orientation"), 4, f"{context} orientation"
    )
    if flags & 2 and math.isclose(sum(component * component for component in orientation), 0.0):
        raise AssetIndexError(f"{context}: declared orientation has zero length")
    scale_shear = validate_identity_scale_shear(
        placement.get("scale_shear"), f"{context} scale_shear"
    )
    mesh_indices = model.get("mesh_indices")
    if (
        not isinstance(mesh_indices, list)
        or not mesh_indices
        or any(isinstance(index, bool) or not isinstance(index, int) for index in mesh_indices)
        or sorted(mesh_indices) != list(range(len(meshes)))
    ):
        raise AssetIndexError(f"{context}: model mesh indices are invalid")

    totals = metadata.get("totals")
    if not isinstance(totals, dict):
        raise AssetIndexError(f"{context}: metadata totals are missing")
    triangles = totals.get("triangles")
    if isinstance(triangles, bool) or not isinstance(triangles, int) or triangles <= 0:
        raise AssetIndexError(f"{context}: metadata contains no triangles")
    return {
        "flags": flags,
        "orientation": orientation,
        "position": position,
        "scale_shear": scale_shear,
    }


def read_object_manifests(
    objects_root: Path,
) -> tuple[
    list[dict[str, Any]],
    dict[str, set[int]],
    dict[str, dict[str, int]],
    list[str],
]:
    manifest_paths = sorted(objects_root.glob("*/objects_manifest.json"))
    if not manifest_paths:
        raise AssetIndexError(f"no object manifests found below {objects_root}")

    sources: list[dict[str, Any]] = []
    resource_crcs: dict[str, set[int]] = {}
    placement_counts: dict[str, dict[str, int]] = {}
    map_names: list[str] = []
    crc_resources: dict[int, str] = {}
    for path in manifest_paths:
        manifest = load_json(path, "object manifest")
        if manifest.get("schema_version") != 1:
            raise AssetIndexError(f"{path}: unsupported object manifest schema")
        source = manifest.get("source")
        city_map = source.get("city_map") if isinstance(source, dict) else None
        map_name = city_map.get("map_name") if isinstance(city_map, dict) else None
        if not isinstance(map_name, str) or not map_name:
            raise AssetIndexError(f"{path}: object manifest has no map name")
        if map_name in map_names:
            raise AssetIndexError(f"duplicate object manifest for {map_name}")
        map_names.append(map_name)

        catalog = manifest.get("catalog")
        instances = manifest.get("instances")
        summary = manifest.get("summary")
        if not isinstance(catalog, list) or not isinstance(instances, list):
            raise AssetIndexError(f"{path}: catalog and instances must be arrays")
        if not isinstance(summary, dict) or summary.get("instances") != len(instances):
            raise AssetIndexError(f"{path}: instance summary mismatch")

        catalog_by_crc: dict[int, str] = {}
        for entry in catalog:
            if not isinstance(entry, dict):
                raise AssetIndexError(f"{path}: invalid catalog entry")
            crc = entry.get("crc")
            selected = entry.get("selected_resource")
            if (
                isinstance(crc, bool)
                or not isinstance(crc, int)
                or not 0 <= crc <= 0xFFFFFFFF
                or crc in catalog_by_crc
            ):
                raise AssetIndexError(f"{path}: invalid or duplicate catalog CRC")
            resource = normalize_resource(selected) if isinstance(selected, str) else ""
            catalog_by_crc[crc] = resource
            if resource:
                previous = crc_resources.get(crc)
                if previous is not None and previous != resource:
                    raise AssetIndexError(
                        f"CRC {crc} selects both {previous!r} and {resource!r}"
                    )
                crc_resources[crc] = resource
                resource_crcs.setdefault(resource, set()).add(crc)

        for instance in instances:
            if not isinstance(instance, dict):
                raise AssetIndexError(f"{path}: invalid object instance")
            crc = instance.get("crc")
            if isinstance(crc, bool) or not isinstance(crc, int) or crc not in catalog_by_crc:
                raise AssetIndexError(f"{path}: object instance references absent CRC")
            resource = catalog_by_crc[crc]
            if resource:
                by_map = placement_counts.setdefault(resource, {})
                by_map[map_name] = by_map.get(map_name, 0) + 1

        sources.append(
            {
                "instances": len(instances),
                "map_name": map_name,
                "path": path.as_posix(),
                "sha256": sha256_file(path),
            }
        )
    return sources, resource_crcs, placement_counts, sorted(map_names)


def build_index(
    project_root: Path,
    spec_path: Path,
    objects_root: Path,
    output_path: Path,
) -> dict[str, Any]:
    project_root = project_root.resolve(strict=True)
    generated_root = (project_root / "generated").resolve()
    output_path = output_path.resolve()
    path_within(output_path, generated_root, "output")
    spec = load_json(spec_path.resolve(strict=True), "runtime asset spec")
    if spec.get("schema_version") != SPEC_SCHEMA_VERSION:
        raise AssetIndexError("unsupported runtime asset spec schema")
    spec_assets = spec.get("assets")
    if not isinstance(spec_assets, list) or not spec_assets:
        raise AssetIndexError("runtime asset spec must contain assets")

    sources, resource_crcs, placement_counts, map_names = read_object_manifests(
        objects_root.resolve(strict=True)
    )
    index_parent = output_path.parent
    assets: list[dict[str, Any]] = []
    seen_ids: set[str] = set()
    seen_resources: set[str] = set()
    mapped_crcs: set[int] = set()
    total_placements = 0
    for item in spec_assets:
        if not isinstance(item, dict):
            raise AssetIndexError("runtime asset spec contains a non-object entry")
        asset_id = item.get("id")
        if (
            not isinstance(asset_id, str)
            or not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", asset_id)
            or asset_id in seen_ids
        ):
            raise AssetIndexError(f"invalid or duplicate asset id: {asset_id!r}")
        resource_raw = item.get("resource")
        if not isinstance(resource_raw, str):
            raise AssetIndexError(f"asset {asset_id}: resource must be a string")
        resource = normalize_resource(resource_raw)
        if not resource or resource != resource_raw or resource in seen_resources:
            raise AssetIndexError(
                f"asset {asset_id}: resource must be canonical and unique"
            )
        crcs = sorted(resource_crcs.get(resource, set()))
        if not crcs:
            raise AssetIndexError(
                f"asset {asset_id}: resource is not selected by any object manifest"
            )

        glb_path = resolve_generated_path(
            project_root, item.get("glb_path"), f"asset {asset_id} GLB"
        )
        metadata_path = resolve_generated_path(
            project_root,
            item.get("extractor_metadata_path"),
            f"asset {asset_id} extractor metadata",
        )
        validate_glb(glb_path, f"asset {asset_id}")
        metadata = load_json(metadata_path, f"asset {asset_id} extractor metadata")
        if metadata.get("kind") == "speedtree":
            # Los árboles SpeedTree no llevan InitialPlacement: solo la
            # transformación de área más el cambio de base crudo→Godot.
            triangles_total = validated_speedtree_triangles(
                metadata, f"asset {asset_id}"
            )
            initial_placement = identity_initial_placement()
            model = {"name": asset_id}
        else:
            initial_placement = validated_initial_placement(
                metadata, f"asset {asset_id}"
            )
            model = metadata["models"][0]
            triangles_total = int(metadata["totals"]["triangles"])
        counts = {
            map_name: placement_counts.get(resource, {}).get(map_name, 0)
            for map_name in map_names
        }
        placement_total = sum(counts.values())
        total_placements += placement_total
        mapped_crcs.update(crcs)
        assets.append(
            {
                "crcs": crcs,
                "glb_path": runtime_relative_path(glb_path, index_parent),
                "glb_sha256": sha256_file(glb_path),
                "id": asset_id,
                "metadata_path": runtime_relative_path(metadata_path, index_parent),
                "metadata_sha256": sha256_file(metadata_path),
                "model": {
                    "initial_placement": initial_placement,
                    "name": str(model.get("name", "")),
                },
                "placements": {"by_map": counts, "total": placement_total},
                "resource": resource,
                "triangles": triangles_total,
            }
        )
        seen_ids.add(asset_id)
        seen_resources.add(resource)

    mapped_by_map = {
        map_name: sum(
            int(asset["placements"]["by_map"][map_name]) for asset in assets
        )
        for map_name in map_names
    }
    object_instances = sum(int(source["instances"]) for source in sources)
    for source in sources:
        source["path"] = runtime_relative_path(Path(source["path"]), index_parent)
    return {
        "$schema": "../../config/city-runtime-asset-index.schema.json",
        "assets": sorted(assets, key=lambda asset: str(asset["resource"])),
        "coordinate_policy": {
            "area_rotation": "source_roll_as_godot_yaw_provisional",
            "composition": "area * raw_to_godot * model_initial_placement * glb_local",
            "granny_transform_flags": {
                "orientation": 2,
                "position": 1,
                "scale_shear": 4,
            },
            "id": "raw_granny_rigid_v1",
            "raw_to_godot": "(x,y,z) -> (x,z,-y)",
            "scale_shear": "identity_only",
            "source_units_per_meter": 100,
        },
        "schema": INDEX_SCHEMA,
        "schema_version": INDEX_SCHEMA_VERSION,
        "source_manifests": sorted(sources, key=lambda source: source["map_name"]),
        "summary": {
            "assets": len(assets),
            "mapped_crcs": len(mapped_crcs),
            "mapped_placements": total_placements,
            "mapped_placements_by_map": mapped_by_map,
            "maps": len(map_names),
            "object_instances": object_instances,
            "placeholder_placements": object_instances - total_placements,
        },
        "tool": "build_city_runtime_asset_index.py",
    }


def write_index(index: dict[str, Any], output_path: Path) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    serialized = json.dumps(index, ensure_ascii=False, indent=2, sort_keys=True) + "\n"
    temporary = output_path.with_name(output_path.name + ".tmp")
    temporary.write_text(serialized, encoding="utf-8", newline="\n")
    temporary.replace(output_path)


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    default_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=default_root)
    parser.add_argument("--spec", type=Path)
    parser.add_argument("--objects-root", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args(argv)
    root = args.project_root.resolve()
    args.spec = args.spec or root / "config" / "city-runtime-assets.v1.json"
    args.objects_root = args.objects_root or root / "generated" / "maps"
    args.output = args.output or root / "generated" / "city-assets" / "index.json"
    return args


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    index = build_index(args.project_root, args.spec, args.objects_root, args.output)
    write_index(index, args.output)
    summary = index["summary"]
    print(
        "City runtime asset index OK: "
        f"assets={summary['assets']} crcs={summary['mapped_crcs']} "
        f"placements={summary['mapped_placements']} output={args.output}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
