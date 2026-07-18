#!/usr/bin/env python3
"""Convierte el volcado crudo de spt_extract (SpeedTreeRT) en un GLB.

El JSON conserva coordenadas SpeedTree crudas (Z-up, 100 unidades/m como el
resto del contenido Metin2). Ramas y frondas llegan trianguladas; cada hoja es
una carta de 4 esquinas alrededor de su centro que se hornea estática (sin
billboard ni viento: simplificación registrada de la Alpha). Las texturas DDS
canónicas se convierten a PNG y se embeben; frondas y hojas usan alpha MASK a
doble cara.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import struct
import subprocess
from pathlib import Path
from typing import Any, Iterable

from audit_sources import (
    build_virtual_resource_index,
    load_config,
    normalize_resource_reference,
)
from build_character_glb import BinaryBuilder, CharacterGlbError


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _triples(values: list[float], context: str) -> list[list[float]]:
    if len(values) % 3 != 0:
        raise CharacterGlbError(f"{context}: length is not a multiple of 3")
    return [values[index:index + 3] for index in range(0, len(values), 3)]


def _pairs(values: list[float], context: str) -> list[list[float]]:
    if len(values) % 2 != 0:
        raise CharacterGlbError(f"{context}: length is not a multiple of 2")
    return [values[index:index + 2] for index in range(0, len(values), 2)]


def _resolve_texture(
    reference: str,
    pack_root: Path,
    resources: set[str],
    spellings: dict[str, list[str]],
    output_dir: Path,
    magick: str,
    prepared: dict[str, dict[str, Any]],
) -> str:
    # SpeedTree entrega nombres pelados (BeechBark.tga); el cliente los busca
    # en ymir work/tree/ preferentemente como .dds.
    stem = Path(reference.replace("\\", "/")).stem.lower()
    normalized = ""
    for candidate in (
        f"ymir work/tree/{stem}.dds",
        f"ymir work/tree/{stem}.tga",
        normalize_resource_reference(reference),
    ):
        key = normalize_resource_reference(candidate)
        if key in resources and spellings.get(key):
            normalized = key
            break
    if not normalized:
        for key in resources:
            if key.endswith(f"/{stem}.dds") or key.endswith(f"/{stem}.tga"):
                normalized = key
                break
    if normalized in prepared:
        return normalized
    if not normalized or not spellings.get(normalized):
        raise CharacterGlbError(f"tree texture is unresolved: {reference}")
    physical = spellings[normalized][0]
    source_path = pack_root / physical
    png_path = output_dir / (Path(normalized).stem + ".png")
    subprocess.run([magick, str(source_path), "-strip", str(png_path)], check=True)
    prepared[normalized] = {
        "source": physical,
        "source_sha256": sha256_file(source_path),
        "png": png_path,
    }
    return normalized


def build_tree_glb(
    metadata_path: Path,
    output_dir: Path,
    config_path: Path,
    magick: str,
) -> dict[str, Any]:
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    if metadata.get("kind") != "speedtree":
        raise CharacterGlbError("metadata is not a speedtree payload")
    if output_dir.exists() and any(output_dir.iterdir()):
        raise CharacterGlbError(f"output directory must be empty: {output_dir}")
    output_dir.mkdir(parents=True, exist_ok=True)

    config = load_config(config_path)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    pack_root = client_root / "bin" / "pack"
    resources, spellings = build_virtual_resource_index(pack_root)
    prepared: dict[str, dict[str, Any]] = {}

    textures = metadata.get("textures", {})
    branch_reference = str(textures.get("branch", ""))
    # El cliente canónico dibuja frondas y hojas con el composite del árbol;
    # las UVs del SDK ya vienen remapeadas a ese atlas.
    composite_reference = str(textures.get("composite", ""))
    leaf_references = (
        [composite_reference] if composite_reference
        else [str(name) for name in textures.get("leaves", [])]
    )
    frond_references = (
        [composite_reference] if composite_reference
        else [str(name) for name in textures.get("fronds", [])]
    )

    builder = BinaryBuilder()
    gltf: dict[str, Any] = {
        "asset": {"version": "2.0", "generator": "metin2 build_tree_glb.py"},
        "scene": 0,
        "scenes": [{"name": "tree", "nodes": [0]}],
        "nodes": [{"name": "tree", "mesh": 0}],
        "meshes": [{"name": "tree", "primitives": []}],
        "materials": [],
        "textures": [],
        "images": [],
        "samplers": [
            {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}
        ],
    }
    material_by_key: dict[str, int] = {}

    def material_for(reference: str, masked: bool) -> int:
        key = f"{reference}|{masked}"
        if key in material_by_key:
            return material_by_key[key]
        material: dict[str, Any] = {
            "name": Path(reference).stem if reference else "tree_default",
            "pbrMetallicRoughness": {
                "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                "metallicFactor": 0.0,
                "roughnessFactor": 1.0,
            },
            "doubleSided": True,
        }
        if masked:
            material["alphaMode"] = "MASK"
            material["alphaCutoff"] = 0.3
        if reference:
            normalized = _resolve_texture(
                reference, pack_root, resources, spellings, output_dir, magick, prepared
            )
            payload = prepared[normalized]["png"].read_bytes()
            view = builder.add_image(payload)
            gltf["images"].append(
                {
                    "bufferView": view,
                    "mimeType": "image/png",
                    "name": Path(normalized).stem,
                }
            )
            gltf["textures"].append(
                {"sampler": 0, "source": len(gltf["images"]) - 1}
            )
            material["pbrMetallicRoughness"]["baseColorTexture"] = {
                "index": len(gltf["textures"]) - 1
            }
        gltf["materials"].append(material)
        material_by_key[key] = len(gltf["materials"]) - 1
        return material_by_key[key]

    total_triangles = 0

    def add_indexed(section: str, reference: str, masked: bool) -> None:
        nonlocal total_triangles
        record: dict[str, Any] = metadata.get(section, {})
        positions = _triples([float(v) for v in record.get("positions", [])], section)
        if not positions:
            return
        normals = _triples([float(v) for v in record.get("normals", [])], section)
        texcoords = _pairs([float(v) for v in record.get("texcoords0", [])], section)
        indices = [int(v) for v in record.get("indices", [])]
        if not indices:
            return
        if len(normals) != len(positions) or len(texcoords) != len(positions):
            raise CharacterGlbError(f"{section}: inconsistent vertex arrays")
        attributes = {
            "POSITION": builder.add_accessor(positions, 5126, "VEC3", 34962, minmax=True),
            "NORMAL": builder.add_accessor(normals, 5126, "VEC3", 34962),
            "TEXCOORD_0": builder.add_accessor(texcoords, 5126, "VEC2", 34962),
        }
        gltf["meshes"][0]["primitives"].append(
            {
                "attributes": attributes,
                "indices": builder.add_accessor(indices, 5125, "SCALAR", 34963),
                "material": material_for(reference, masked),
                "mode": 4,
            }
        )
        total_triangles += len(indices) // 3

    add_indexed("branches", branch_reference, False)
    add_indexed(
        "fronds",
        frond_references[0] if frond_references else branch_reference,
        True,
    )

    leaves: dict[str, Any] = metadata.get("leaves", {})
    centers = _triples([float(v) for v in leaves.get("centers", [])], "leaf centers")
    cards: list[dict[str, Any]] = leaves.get("cards", [])
    map_indices = [int(v) for v in leaves.get("map_indices", [])]
    if centers and cards:
        if len(cards) != len(centers) or len(map_indices) != len(centers):
            raise CharacterGlbError("leaf arrays are inconsistent")
        grouped: dict[int, dict[str, list[Any]]] = {}
        for leaf_index, card in enumerate(cards):
            coords = [float(v) for v in card.get("coords", [])]
            texcoords = [float(v) for v in card.get("texcoords", [])]
            if len(coords) != 16 or len(texcoords) != 8:
                continue
            group = grouped.setdefault(
                map_indices[leaf_index], {"positions": [], "uvs": [], "indices": []}
            )
            base = len(group["positions"])
            center = centers[leaf_index]
            for corner in range(4):
                offset = coords[corner * 4:corner * 4 + 3]
                group["positions"].append(
                    [center[0] + offset[0], center[1] + offset[1], center[2] + offset[2]]
                )
                group["uvs"].append(texcoords[corner * 2:corner * 2 + 2])
            group["indices"].extend(
                [base, base + 1, base + 2, base, base + 2, base + 3]
            )
        for map_index, group in sorted(grouped.items()):
            if not group["indices"]:
                continue
            reference = (
                leaf_references[0]
                if composite_reference
                else (
                    leaf_references[map_index]
                    if 0 <= map_index < len(leaf_references)
                    else (leaf_references[0] if leaf_references else "")
                )
            )
            normals = [[0.0, 0.0, 1.0] for _ in group["positions"]]
            attributes = {
                "POSITION": builder.add_accessor(
                    group["positions"], 5126, "VEC3", 34962, minmax=True
                ),
                "NORMAL": builder.add_accessor(normals, 5126, "VEC3", 34962),
                "TEXCOORD_0": builder.add_accessor(group["uvs"], 5126, "VEC2", 34962),
            }
            gltf["meshes"][0]["primitives"].append(
                {
                    "attributes": attributes,
                    "indices": builder.add_accessor(
                        group["indices"], 5125, "SCALAR", 34963
                    ),
                    "material": material_for(reference, True),
                    "mode": 4,
                }
            )
            total_triangles += len(group["indices"]) // 3

    if not gltf["meshes"][0]["primitives"]:
        raise CharacterGlbError("tree produced no primitives")

    blob = bytes(builder.blob)
    gltf["buffers"] = [{"byteLength": len(blob)}]
    gltf["bufferViews"] = builder.views
    gltf["accessors"] = builder.accessors
    if not gltf["images"]:
        for key in ("images", "textures", "samplers"):
            gltf.pop(key)

    json_payload = json.dumps(
        gltf, ensure_ascii=False, separators=(",", ":"), sort_keys=True
    ).encode("utf-8")
    while len(json_payload) % 4 != 0:
        json_payload += b" "
    bin_payload = blob
    while len(bin_payload) % 4 != 0:
        bin_payload += b"\x00"
    glb_path = output_dir / "model.glb"
    with glb_path.open("wb") as out:
        total = 12 + 8 + len(json_payload) + 8 + len(bin_payload)
        out.write(struct.pack("<III", 0x46546C67, 2, total))
        out.write(struct.pack("<II", len(json_payload), 0x4E4F534A))
        out.write(json_payload)
        out.write(struct.pack("<II", len(bin_payload), 0x004E4942))
        out.write(bin_payload)

    manifest = {
        "schema_version": 1,
        "tool": "build_tree_glb.py",
        "inputs": {"metadata_sha256": sha256_file(metadata_path)},
        "outputs": {"glb": "model.glb", "glb_sha256": sha256_file(glb_path)},
        "totals": {
            "triangles": total_triangles,
            "leaves": len(cards),
            "primitives": len(gltf["meshes"][0]["primitives"]),
        },
        "textures": [
            {
                "resource": key,
                "selected_physical": record["source"],
                "source_sha256": record["source_sha256"],
                "output": record["png"].name,
                "output_sha256": sha256_file(record["png"]),
            }
            for key, record in sorted(prepared.items())
        ],
    }
    (output_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return manifest


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    local_config = project_root / "config" / "source-layout.local.json"
    example_config = project_root / "config" / "source-layout.example.json"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--metadata", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument(
        "--config",
        type=Path,
        default=local_config if local_config.exists() else example_config,
    )
    parser.add_argument("--magick", default=shutil.which("magick") or "magick")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    manifest = build_tree_glb(
        args.metadata.resolve(strict=True),
        args.output_dir.resolve(),
        args.config,
        args.magick,
    )
    totals = manifest["totals"]
    print(
        "Tree GLB OK: triangles=%d leaves=%d primitives=%d"
        % (totals["triangles"], totals["leaves"], totals["primitives"])
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
