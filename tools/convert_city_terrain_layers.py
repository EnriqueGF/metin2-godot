#!/usr/bin/env python3
"""Convierte splat de tiles, shadowmaps y entorno canónicos por ciudad.

Produce por mapa, bajo ``generated/maps/<map>/terrain_layers/``:

- ``tile_indices.png``: índice de textura por texel de splat (1 m/texel,
  256×256 por sector, escala de grises byte = índice crudo de ``tile.raw``).
- ``shadowmap.png``: shadowmap horneado de los sectores, cosido a mapa
  completo.
- ``textures/NNN.png``: las texturas del textureset convertidas.
- ``terrain_layers.json``: manifiesto con escalas UV, entorno (.msenv) y
  hashes de todos los artefactos.

Todo error de tamaño, sector ausente o referencia sin resolver falla cerrado.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import struct
import subprocess
import zlib
from pathlib import Path
from typing import Any, Iterable

from audit_sources import (
    CITY_MAPS,
    build_virtual_resource_index,
    find_child_casefold,
    load_config,
    locate_client_map,
    normalize_resource_reference,
    parse_token_file,
    setting_projection,
)


TILE_RAW_SIDE = 258
TILE_CORE = 256
SHADOW_SIDE = 256


class LayerConversionError(RuntimeError):
    """A terrain layer input is missing or inconsistent."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_png(path: Path, width: int, height: int, data: bytes, channels: int) -> None:
    if len(data) != width * height * channels:
        raise LayerConversionError(f"png payload size mismatch for {path}")
    color_type = {1: 0, 3: 2}[channels]
    raw = bytearray()
    stride = width * channels
    for row in range(height):
        raw.append(0)
        raw.extend(data[row * stride:(row + 1) * stride])
    compressed = zlib.compress(bytes(raw), 9)

    def chunk(tag: bytes, payload: bytes) -> bytes:
        record = tag + payload
        return struct.pack(">I", len(payload)) + record + struct.pack(
            ">I", zlib.crc32(record) & 0xFFFFFFFF
        )

    header = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", compressed)
        + chunk(b"IEND", b"")
    )


def read_tile_core(path: Path) -> bytes:
    payload = path.read_bytes()
    if len(payload) != TILE_RAW_SIDE * TILE_RAW_SIDE:
        raise LayerConversionError(f"unexpected tile.raw size at {path}")
    core = bytearray()
    for row in range(1, 1 + TILE_CORE):
        start = row * TILE_RAW_SIDE + 1
        core.extend(payload[start:start + TILE_CORE])
    return bytes(core)


def decode_dds_rgb(path: Path, magick: str, expected_side: int) -> bytes:
    completed = subprocess.run(
        [magick, str(path), "-strip", "ppm:-"],
        check=True,
        capture_output=True,
    )
    payload = completed.stdout
    if not payload.startswith(b"P6"):
        raise LayerConversionError(f"magick did not produce a P6 PPM for {path}")
    parts = payload.split(maxsplit=4)
    width, height, maxval = int(parts[1]), int(parts[2]), int(parts[3])
    if width != expected_side or height != expected_side or maxval != 255:
        raise LayerConversionError(
            f"unexpected decoded size {width}x{height} maxval={maxval} for {path}"
        )
    pixels = parts[4]
    if len(pixels) < width * height * 3:
        raise LayerConversionError(f"short PPM payload for {path}")
    return pixels[: width * height * 3]


def parse_textureset(path: Path) -> list[dict[str, Any]]:
    lines = [line.strip() for line in path.read_text(encoding="cp1252").splitlines()]
    if not lines or lines[0].split() != ["TextureSet"]:
        raise LayerConversionError(f"unsupported textureset header at {path}")
    count = 0
    for line in lines:
        match = re.fullmatch(r"TextureCount\s+(\d+)", line)
        if match:
            count = int(match.group(1))
            break
    if count <= 0:
        raise LayerConversionError(f"textureset declares no textures: {path}")
    textures: list[dict[str, Any]] = []
    index = 0
    while index < len(lines):
        if lines[index].startswith("Start Texture"):
            block = lines[index + 1:index + 9]
            if len(block) < 8:
                raise LayerConversionError(f"truncated texture block in {path}")
            resource = block[0].strip('"')
            textures.append(
                {
                    "index": len(textures) + 1,
                    "resource": resource,
                    "u_scale": float(block[1]),
                    "v_scale": float(block[2]),
                    "u_offset": float(block[3]),
                    "v_offset": float(block[4]),
                }
            )
            index += 9
            continue
        index += 1
    if len(textures) != count:
        raise LayerConversionError(
            f"textureset block count {len(textures)} != declared {count}: {path}"
        )
    return textures


def parse_msenv(path: Path) -> dict[str, Any]:
    tokens: list[tuple[str, list[str]]] = []
    for raw_line in path.read_text(encoding="cp1252", errors="replace").splitlines():
        line = raw_line.strip()
        if not line:
            continue
        parts = line.replace("{", " { ").replace("}", " } ").split()
        if not parts:
            continue
        tokens.append((parts[0], parts[1:]))

    stack: list[Any] = [{}]
    pending_group = ""
    pending_is_list = False
    for keyword, values in tokens:
        if keyword in ("Group", "List"):
            pending_group = values[0] if values else keyword
            pending_is_list = keyword == "List"
            continue
        if keyword == "{":
            new_scope: Any = [] if pending_is_list else {}
            if isinstance(stack[-1], dict):
                stack[-1][pending_group or "Group"] = new_scope
            stack.append(new_scope)
            pending_group = ""
            pending_is_list = False
            continue
        if keyword == "}":
            if len(stack) > 1:
                stack.pop()
            continue
        if isinstance(stack[-1], list):
            row: list[float] = []
            try:
                row = [float(keyword)] + [float(value) for value in values]
            except ValueError:
                row = []
            if row:
                stack[-1].append(row)
            continue
        numbers: list[float] = []
        for value in values:
            try:
                numbers.append(float(value))
            except ValueError:
                numbers = []
                break
        stack[-1][keyword] = numbers if numbers else values
    return stack[0]


def convert_map(
    pack_root: Path,
    output_root: Path,
    spec: Any,
    resources: set[str],
    spellings: dict[str, list[str]],
    magick: str,
) -> dict[str, Any]:
    map_dir = locate_client_map(pack_root, spec)
    if map_dir is None:
        raise LayerConversionError(f"cannot locate canonical map for {spec.map_name}")
    setting_path = find_child_casefold(map_dir, "setting.txt")
    if setting_path is None:
        raise LayerConversionError(f"map has no setting.txt: {map_dir}")
    setting = setting_projection(parse_token_file(setting_path))
    size_x, size_y = int(setting["map_size"][0]), int(setting["map_size"][1])

    output_dir = output_root / spec.map_name / "terrain_layers"
    if output_dir.exists():
        shutil.rmtree(output_dir)
    (output_dir / "textures").mkdir(parents=True)

    width = size_x * TILE_CORE
    height = size_y * TILE_CORE
    indices = bytearray(width * height)
    shadow = bytearray(width * height * 3)
    for sector_y in range(size_y):
        for sector_x in range(size_x):
            sector_name = f"{sector_x:03d}{sector_y:03d}"
            sector_dir = find_child_casefold(map_dir, sector_name)
            if sector_dir is None:
                raise LayerConversionError(f"missing sector {sector_name} in {map_dir}")
            tile_path = find_child_casefold(sector_dir, "tile.raw")
            shadow_path = find_child_casefold(sector_dir, "shadowmap.dds")
            if tile_path is None or shadow_path is None:
                raise LayerConversionError(
                    f"sector {sector_name} lacks tile.raw or shadowmap.dds"
                )
            core = read_tile_core(tile_path)
            shadow_rgb = decode_dds_rgb(shadow_path, magick, SHADOW_SIDE)
            for row in range(TILE_CORE):
                dst = (sector_y * TILE_CORE + row) * width + sector_x * TILE_CORE
                indices[dst:dst + TILE_CORE] = core[
                    row * TILE_CORE:(row + 1) * TILE_CORE
                ]
                shadow_dst = dst * 3
                shadow_src = row * SHADOW_SIDE * 3
                shadow[shadow_dst:shadow_dst + TILE_CORE * 3] = shadow_rgb[
                    shadow_src:shadow_src + TILE_CORE * 3
                ]

    textureset_reference = str(setting.get("texture_set", ""))
    if not textureset_reference:
        raise LayerConversionError(f"map declares no textureset: {map_dir}")
    normalized_set = normalize_resource_reference(
        textureset_reference if "\\" in textureset_reference or "/" in textureset_reference
        else f"textureset/{textureset_reference}"
    )
    if normalized_set not in resources or not spellings.get(normalized_set):
        raise LayerConversionError(f"textureset is unresolved: {textureset_reference}")
    textureset_path = pack_root / spellings[normalized_set][0]
    textures = parse_textureset(textureset_path)

    texture_records: list[dict[str, Any]] = []
    highest_index = max(indices) if indices else 0
    # El cliente canónico solo genera splats para 1..TextureCount; los datos
    # reales contienen índices sueltos por encima (restos de edición) que se
    # renderizan como vacío. Se conservan tal cual y se contabilizan.
    out_of_range = sum(1 for value in indices if value > len(textures))
    for texture in textures:
        normalized = normalize_resource_reference(texture["resource"])
        if normalized not in resources or not spellings.get(normalized):
            raise LayerConversionError(
                f"terrain texture is unresolved: {texture['resource']}"
            )
        source_path = pack_root / spellings[normalized][0]
        output_name = f"{texture['index']:03d}.png"
        output_path = output_dir / "textures" / output_name
        subprocess.run(
            [magick, str(source_path), "-strip", str(output_path)],
            check=True,
        )
        texture_records.append(
            {
                "index": texture["index"],
                "resource": normalized,
                "selected_physical": spellings[normalized][0],
                "source_sha256": sha256_file(source_path),
                "u_scale": texture["u_scale"],
                "v_scale": texture["v_scale"],
                "output": f"textures/{output_name}",
                "output_sha256": sha256_file(output_path),
            }
        )

    indices_path = output_dir / "tile_indices.png"
    write_png(indices_path, width, height, bytes(indices), 1)
    shadow_out = output_dir / "shadowmap.png"
    write_png(shadow_out, width, height, bytes(shadow), 3)

    environment: dict[str, Any] = {}
    environment_reference = str(setting.get("environment", ""))
    if environment_reference:
        normalized_env = normalize_resource_reference(
            environment_reference
            if "\\" in environment_reference or "/" in environment_reference
            else f"ymir work/environment/{environment_reference}"
        )
        if normalized_env not in resources or not spellings.get(normalized_env):
            raise LayerConversionError(
                f"environment is unresolved: {environment_reference}"
            )
        environment_path = pack_root / spellings[normalized_env][0]
        environment = {
            "resource": normalized_env,
            "source_sha256": sha256_file(environment_path),
            "data": parse_msenv(environment_path),
        }

    manifest = {
        "schema": "metin2.city_terrain_layers",
        "schema_version": 1,
        "map_name": spec.map_name,
        "texels_per_meter": 1.0,
        "size_texels": [width, height],
        "sectors": [size_x, size_y],
        "tile_indices": {
            "path": "tile_indices.png",
            "sha256": sha256_file(indices_path),
            "index_semantics": "0=vacío/eraser, 1..N=textura del textureset, >N=vacío",
            "max_index": highest_index,
            "out_of_range_texels": out_of_range,
        },
        "shadowmap": {
            "path": "shadowmap.png",
            "sha256": sha256_file(shadow_out),
        },
        "textureset": {
            "resource": normalized_set,
            "source_sha256": sha256_file(textureset_path),
            "textures": texture_records,
        },
        "environment": environment,
    }
    manifest_path = output_dir / "terrain_layers.json"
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
        "--output-root",
        type=Path,
        default=project_root / "generated" / "maps",
    )
    parser.add_argument(
        "--maps",
        nargs="*",
        choices=[spec.map_name for spec in CITY_MAPS],
    )
    parser.add_argument("--magick", default=shutil.which("magick") or "magick")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    config = load_config(args.config)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    pack_root = client_root / "bin" / "pack"
    resources, spellings = build_virtual_resource_index(pack_root)
    selected = set(args.maps or [spec.map_name for spec in CITY_MAPS])
    converted = 0
    for spec in CITY_MAPS:
        if spec.map_name not in selected:
            continue
        manifest = convert_map(
            pack_root, args.output_root, spec, resources, spellings, args.magick
        )
        print(
            "TERRAIN_LAYERS_OK map=%s texels=%dx%d textures=%d max_index=%d"
            % (
                spec.map_name,
                manifest["size_texels"][0],
                manifest["size_texels"][1],
                len(manifest["textureset"]["textures"]),
                manifest["tile_indices"]["max_index"],
            )
        )
        converted += 1
    print(f"City terrain layers OK: maps={converted}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
