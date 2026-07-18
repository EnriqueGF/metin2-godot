#!/usr/bin/env python3
"""Construye el grafo de dependencias de objetos de City1/City2.

Resuelve dependencias declaradas de MSE, texturas embebidas en MDE y las tres
texturas que el runtime heredado selecciona de cada SPT. Los GR2 se inventarían,
pero este auditor no interpreta su contenido interno; el spike se valida por
separado.
"""

from __future__ import annotations

import argparse
import collections
import hashlib
import json
import re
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
    parse_area_crcs,
)


REFERENCE_PATTERN = re.compile(
    r"""["']([^"']+?\.(?:dds|tga|png|jpg|jpeg|mde|gr2|mse|wav|mp3|mss|ifl))["']""",
    re.IGNORECASE,
)
IMAGE_EXTENSIONS = {".dds", ".tga", ".png", ".jpg", ".jpeg"}


def extract_quoted_references(data: bytes) -> list[str]:
    return REFERENCE_PATTERN.findall(decode_legacy_text(data))


def extract_null_terminated_ascii(data: bytes) -> list[str]:
    return [
        match.group(0)[:-1].decode("ascii")
        for match in re.finditer(rb"[\x20-\x7e]{3,}\x00", data)
    ]


def extract_mde_texture_references(data: bytes) -> list[str]:
    result: list[str] = []
    for value in extract_null_terminated_ascii(data):
        normalized = value.replace("\\", "/")
        if Path(normalized).suffix.casefold() in IMAGE_EXTENSIONS:
            result.append(value)
    return list(dict.fromkeys(result))


def extract_spt_runtime_textures(data: bytes) -> tuple[list[str], list[str]]:
    """Devuelve nombres usados por el wrapper antiguo y strings de autoría ignorados.

    SpeedTreeWrapper carga la primera textura de rama y los nombres composite y
    self-shadow, cambiando su extensión a DDS. Las texturas de hojas/fronds que
    permanecen en el SPT son inputs del generador, no cargas separadas del wrapper.
    """

    images = [
        Path(match.group(1).decode("ascii").strip().replace("\\", "/")).name
        for match in re.finditer(
            rb"([A-Za-z0-9_ -]{2,}\.(?:tga|dds))",
            data,
            re.IGNORECASE,
        )
    ]
    selected: list[str] = []
    if images:
        selected.append(images[0])
    for name in images:
        stem = Path(name).stem
        if re.fullmatch(r"CompositeShadowMap[A-Za-z0-9_-]+", stem):
            selected.append(name)
    for match in re.finditer(rb"CompositeMap[A-Za-z0-9_-]+", data):
        selected.append(match.group(0).decode("ascii"))
    selected = list(dict.fromkeys(selected))
    ignored = [name for name in dict.fromkeys(images) if name not in selected]
    return selected, ignored


def normalize_dependency(source: str, reference: str) -> str:
    normalized = normalize_resource_reference(reference)
    is_drive_path = bool(re.match(r"^[A-Za-z]:[\\/]", reference.strip()))
    if (
        is_drive_path
        or normalized.startswith("ymir work/")
        or normalized.startswith("sound/")
    ):
        return normalized
    return normalize_resource_reference(
        (Path(source).parent / Path(normalized)).as_posix()
    )


def collect_city_properties(
    pack_root: Path,
    property_index: dict[int, list[Path]],
) -> tuple[set[int], dict[int, list[str]]]:
    used: set[int] = set()
    used_by_maps: dict[int, list[str]] = collections.defaultdict(list)
    for spec in CITY_MAPS:
        map_root = locate_client_map(pack_root, spec)
        if map_root is None:
            continue
        for tile in sorted(map_root.iterdir()):
            if not tile.is_dir() or not re.fullmatch(r"\d{6}", tile.name):
                continue
            area_data = find_child_casefold(tile, "areadata.txt")
            if area_data is None:
                continue
            for crc in parse_area_crcs(area_data):
                used.add(crc)
                if spec.key not in used_by_maps[crc]:
                    used_by_maps[crc].append(spec.key)
    unresolved = [crc for crc in used if len(property_index.get(crc, [])) != 1]
    if unresolved:
        raise RuntimeError(f"Unresolved or ambiguous property CRCs: {unresolved[:20]}")
    return used, dict(used_by_maps)


def perform_dependency_audit(config: dict[str, Any]) -> dict[str, Any]:
    client_root = Path(config["client_root"]).expanduser().resolve()
    pack_root = client_root / "bin" / "pack"
    resources, spellings = build_virtual_resource_index(pack_root)
    aliases = {
        normalize_resource_reference(source): normalize_resource_reference(target)
        for source, target in config.get("asset_aliases", {}).items()
    }

    property_overlay = find_child_casefold(pack_root, "Property")
    property_root = (
        find_child_casefold(property_overlay, "property")
        if property_overlay is not None
        else None
    )
    if property_root is None:
        raise RuntimeError("Cannot locate Property/property")
    properties, fields_by_path = build_property_index(property_root)
    used_crcs, used_by_maps = collect_city_properties(pack_root, properties)

    nodes: dict[str, dict[str, Any]] = {}
    edges: list[dict[str, Any]] = []
    edge_keys: set[tuple[str, str, str]] = set()
    parse_queue: collections.deque[str] = collections.deque()
    parsed: set[str] = set()
    ignored_spt_authoring: dict[str, list[str]] = {}
    optional_effect_sounds_absent: list[str] = []

    def resource_node(resource: str) -> dict[str, Any]:
        resource = aliases.get(resource, resource)
        node_id = f"asset:{resource}"
        if node_id in nodes:
            return nodes[node_id]
        physical = spellings.get(resource, [])
        node: dict[str, Any] = {
            "id": node_id,
            "kind": "asset",
            "resource": resource,
            "extension": Path(resource).suffix.casefold(),
            "status": "resolved" if physical else "missing",
            "selected_physical": physical[0] if physical else None,
            "overridden_physical": physical[1:],
        }
        if physical:
            selected_path = pack_root / physical[0]
            node["bytes"] = selected_path.stat().st_size
            node["sha256"] = hashlib.sha256(selected_path.read_bytes()).hexdigest()
        nodes[node_id] = node
        if physical and node["extension"] in {".mse", ".mde", ".spt", ".ifl", ".mss"}:
            parse_queue.append(resource)
        if physical and node["extension"] == ".gr2":
            node["dependency_scan"] = "blocked_compressed_gr2"
        return node

    def add_edge(
        source: str,
        target_resource: str,
        relation: str,
        required: bool = True,
        confidence: str = "exact",
    ) -> None:
        normalized_target = aliases.get(target_resource, target_resource)
        target = resource_node(normalized_target)["id"]
        key = (source, target, relation)
        if key in edge_keys:
            return
        edge_keys.add(key)
        edges.append(
            {
                "from": source,
                "to": target,
                "relation": relation,
                "required": required,
                "confidence": confidence,
            }
        )

    direct_occurrences = 0
    for crc in sorted(used_crcs):
        property_path = properties[crc][0]
        fields = fields_by_path[property_path]
        property_node_id = f"property:{crc}"
        nodes[property_node_id] = {
            "id": property_node_id,
            "kind": "property",
            "crc": crc,
            "property_type": fields.get("propertytype", "unknown"),
            "property_file": property_path.relative_to(property_root).as_posix(),
            "used_by_maps": used_by_maps.get(crc, []),
        }
        for field in sorted(FILE_REFERENCE_KEYS):
            value = fields.get(field)
            if not value:
                continue
            direct_occurrences += 1
            normalized = normalize_resource_reference(value)
            add_edge(property_node_id, normalized, field, confidence="property_crc")

    while parse_queue:
        resource = parse_queue.popleft()
        if resource in parsed:
            continue
        parsed.add(resource)
        node = resource_node(resource)
        physical = node.get("selected_physical")
        if not physical:
            continue
        data = (pack_root / physical).read_bytes()
        extension = Path(resource).suffix.casefold()

        if extension == ".mse":
            for reference in extract_quoted_references(data):
                add_edge(
                    node["id"],
                    normalize_dependency(resource, reference),
                    "effect_declared_resource",
                )
            if resource.startswith("ymir work/"):
                sound = "sound/" + str(Path(resource.removeprefix("ymir work/")).with_suffix(".mss"))
                sound = normalize_resource_reference(sound)
                if sound in resources:
                    add_edge(node["id"], sound, "effect_implicit_sound", required=False)
                else:
                    optional_effect_sounds_absent.append(sound)
        elif extension == ".mde":
            for reference in extract_mde_texture_references(data):
                add_edge(
                    node["id"],
                    normalize_dependency(resource, reference),
                    "effect_mesh_texture",
                )
        elif extension == ".spt":
            selected, ignored = extract_spt_runtime_textures(data)
            ignored_spt_authoring[resource] = ignored
            for reference in selected:
                target = (
                    Path(resource).parent / (Path(reference).stem + ".dds")
                ).as_posix()
                add_edge(
                    node["id"],
                    normalize_resource_reference(target),
                    "speedtree_runtime_texture",
                    confidence="legacy_wrapper_plus_binary_layout",
                )
        elif extension in {".ifl", ".mss"}:
            text = decode_legacy_text(data)
            for raw_line in text.splitlines():
                line = raw_line.strip().strip('"')
                if not line or line.startswith(("#", "//")):
                    continue
                if Path(line.replace("\\", "/")).suffix.casefold() in {
                    ".dds",
                    ".tga",
                    ".png",
                    ".jpg",
                    ".jpeg",
                    ".wav",
                    ".mp3",
                }:
                    add_edge(
                        node["id"],
                        normalize_dependency(resource, line),
                        f"{extension[1:]}_declared_resource",
                    )

    asset_nodes = [node for node in nodes.values() if node["kind"] == "asset"]
    direct_asset_ids = {
        edge["to"] for edge in edges if edge["from"].startswith("property:")
    }
    required_missing = sorted(
        {
            edge["to"]
            for edge in edges
            if edge["required"]
            and nodes[edge["to"]]["status"] == "missing"
        }
    )
    direct_missing = sorted(
        node_id for node_id in direct_asset_ids if nodes[node_id]["status"] == "missing"
    )
    extensions = collections.Counter(node["extension"] for node in asset_nodes)
    opaque_gr2 = [
        node["resource"]
        for node in asset_nodes
        if node.get("dependency_scan") == "blocked_compressed_gr2"
    ]
    warnings: list[str] = []
    if opaque_gr2:
        warnings.append(
            f"{len(opaque_gr2)} GR2 únicos no se inspeccionan internamente en este auditor."
        )
    if optional_effect_sounds_absent:
        warnings.append(
            f"{len(set(optional_effect_sounds_absent))} MSS implícitos no existen; "
            "el runtime heredado los trata como audio opcional."
        )

    return {
        "schema_version": 1,
        "ok": not direct_missing and not required_missing,
        "inputs": {
            "client_commit": config.get("expected", {}).get("client_commit"),
            "pack_index": "bin/pack/Index",
        },
        "summary": {
            "properties": len(used_crcs),
            "direct_reference_occurrences": direct_occurrences,
            "unique_direct_assets": len(direct_asset_ids),
            "asset_nodes_including_transitive": len(asset_nodes),
            "dependency_edges": len(edges),
            "asset_nodes_by_extension": dict(sorted(extensions.items())),
            "direct_missing": len(direct_missing),
            "required_transitive_missing": len(required_missing),
            "opaque_gr2": len(opaque_gr2),
        },
        "direct_missing": direct_missing,
        "required_transitive_missing": required_missing,
        "optional_effect_sounds_absent": sorted(set(optional_effect_sounds_absent)),
        "ignored_spt_authoring_strings": ignored_spt_authoring,
        "warnings": warnings,
        "nodes": sorted(nodes.values(), key=lambda item: item["id"]),
        "edges": sorted(
            edges,
            key=lambda item: (item["from"], item["to"], item["relation"]),
        ),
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
        "--output",
        type=Path,
        default=project_root / "reports" / "city-asset-dependencies.json",
    )
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    report = perform_dependency_audit(load_config(args.config))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    summary = report["summary"]
    status = "OK" if report["ok"] else "FALLO"
    print(
        f"Dependencias City1/City2 {status}: {summary['properties']} propiedades, "
        f"{summary['unique_direct_assets']} assets directos, "
        f"{summary['asset_nodes_including_transitive']} nodos totales, "
        f"{summary['required_transitive_missing']} dependencias obligatorias ausentes, "
        f"{summary['opaque_gr2']} GR2 pendientes de inspección interna por lote"
    )
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
