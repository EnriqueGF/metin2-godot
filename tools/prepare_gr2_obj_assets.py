#!/usr/bin/env python3
"""Convierte las texturas referenciadas por un OBJ/MTL GR2 a un paquete portátil."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import shutil
import subprocess
from pathlib import Path
from typing import Iterable

from audit_sources import (
    build_virtual_resource_index,
    load_config,
    normalize_resource_reference,
)


MAP_LINE = re.compile(r"^(?P<prefix>\s*map_(?:Kd|d)\s+)(?P<path>.+?)\s*$", re.IGNORECASE)
VT_LINE = re.compile(
    r"^(?P<prefix>\s*vt\s+)(?P<u>[-+0-9.eE]+)\s+(?P<v>[-+0-9.eE]+)(?P<rest>(?:\s+[-+0-9.eE]+)*)\s*$"
)


def flip_vt_vertical(obj_text: str) -> tuple[str, int]:
    """Convierte las coordenadas V del OBJ de origen-superior (GR2/DirectX) a origen-inferior.

    El extractor GR2 vuelca las UV crudas del cliente (v=0 arriba), pero la
    convención OBJ es v=0 abajo. Sin esta inversión, cada consumidor estándar
    (Assimp incluido) reinvierte V al exportar a glTF y el resultado muestrea
    la zona equivocada del atlas.
    """
    lines = obj_text.splitlines()
    flipped = 0
    for index, line in enumerate(lines):
        match = VT_LINE.match(line)
        if match is None:
            if line.lstrip().startswith("vt "):
                raise RuntimeError(f"OBJ vt line is not parseable: {line!r}")
            continue
        v_value = float(match.group("v"))
        if not math.isfinite(v_value):
            raise RuntimeError(f"OBJ vt line has a non-finite V: {line!r}")
        lines[index] = (
            f"{match.group('prefix')}{match.group('u')} {repr(1.0 - v_value)}"
            f"{match.group('rest')}"
        )
        flipped += 1
    if flipped == 0:
        raise RuntimeError("OBJ contains no vt lines; refusing to publish untextured output")
    return "\n".join(lines) + "\n", flipped


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def safe_texture_name(resource: str, occupied: dict[str, str]) -> str:
    stem = re.sub(r"[^A-Za-z0-9_.-]+", "_", Path(resource).stem).strip("._")
    if not stem:
        stem = "texture"
    candidate = f"{stem}.png"
    key = candidate.casefold()
    if key in occupied and occupied[key] != resource:
        suffix = hashlib.sha256(resource.encode("utf-8")).hexdigest()[:10]
        candidate = f"{stem}-{suffix}.png"
        key = candidate.casefold()
    occupied[key] = resource
    return candidate


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    local_config = project_root / "config" / "source-layout.local.json"
    example_config = project_root / "config" / "source-layout.example.json"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--obj", type=Path, required=True)
    parser.add_argument("--mtl", type=Path, required=True)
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
    obj_path = args.obj.resolve(strict=True)
    mtl_path = args.mtl.resolve(strict=True)
    metadata_path = args.metadata.resolve(strict=True)
    output_dir = args.output_dir.resolve()
    if output_dir.exists() and any(output_dir.iterdir()):
        raise RuntimeError(f"Output directory must be empty: {output_dir}")
    output_dir.mkdir(parents=True, exist_ok=True)

    config = load_config(args.config)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    pack_root = client_root / "bin" / "pack"
    resources, spellings = build_virtual_resource_index(pack_root)
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))

    obj_text = obj_path.read_text(encoding="utf-8")
    mtl_lines = mtl_path.read_text(encoding="utf-8").splitlines()
    references: list[str] = []
    for line in mtl_lines:
        match = MAP_LINE.match(line)
        if match:
            references.append(match.group("path"))

    normalized_to_output: dict[str, str] = {}
    occupied_names: dict[str, str] = {}
    texture_manifest: list[dict[str, object]] = []
    magick_version = subprocess.run(
        [args.magick, "-version"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.splitlines()[0]

    for original in dict.fromkeys(references):
        normalized = normalize_resource_reference(original)
        if normalized not in resources or not spellings.get(normalized):
            raise RuntimeError(f"Texture reference is unresolved: {original}")
        if normalized in normalized_to_output:
            continue
        physical_candidates = spellings[normalized]
        source_path = pack_root / physical_candidates[0]
        output_name = safe_texture_name(normalized, occupied_names)
        output_path = output_dir / output_name
        subprocess.run(
            [args.magick, str(source_path), "-strip", str(output_path)],
            check=True,
        )
        normalized_to_output[normalized] = output_name
        texture_manifest.append(
            {
                "resource": normalized,
                "selected_physical": physical_candidates[0],
                "overridden_physical": physical_candidates[1:],
                "source_sha256": sha256_file(source_path),
                "output": output_name,
                "output_sha256": sha256_file(output_path),
            }
        )

    portable_mtl: list[str] = []
    for line in mtl_lines:
        match = MAP_LINE.match(line)
        if not match:
            portable_mtl.append(line)
            continue
        normalized = normalize_resource_reference(match.group("path"))
        portable_mtl.append(match.group("prefix") + normalized_to_output[normalized])

    portable_obj, replacements = re.subn(
        r"(?m)^\s*mtllib\s+.+$",
        "mtllib model.mtl",
        obj_text,
        count=1,
    )
    if replacements != 1:
        raise RuntimeError("OBJ must contain exactly one usable mtllib declaration")
    portable_obj, flipped_vt_count = flip_vt_vertical(portable_obj)

    output_obj = output_dir / "model.obj"
    output_mtl = output_dir / "model.mtl"
    output_obj.write_text(portable_obj, encoding="utf-8", newline="\n")
    output_mtl.write_text("\n".join(portable_mtl) + "\n", encoding="utf-8", newline="\n")

    manifest = {
        "schema_version": 1,
        "tool": "prepare_gr2_obj_assets.py",
        "magick_version": magick_version,
        "client_commit": config.get("expected", {}).get("client_commit"),
        "inputs": {
            "obj_sha256": sha256_file(obj_path),
            "mtl_sha256": sha256_file(mtl_path),
            "metadata_sha256": sha256_file(metadata_path),
            "granny_sdk_version": metadata.get("granny_sdk_version"),
            "totals": metadata.get("totals"),
        },
        "outputs": {
            "obj": "model.obj",
            "obj_sha256": sha256_file(output_obj),
            "mtl": "model.mtl",
            "mtl_sha256": sha256_file(output_mtl),
            "uv_convention": "obj_bottom_left_origin",
            "uv_v_flipped_count": flipped_vt_count,
        },
        "textures": texture_manifest,
    }
    manifest_path = output_dir / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    print(
        f"GR2 OBJ portable OK: {len(texture_manifest)} texturas, "
        f"{output_obj}, {output_mtl}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
