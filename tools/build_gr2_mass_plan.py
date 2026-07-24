#!/usr/bin/env python3
"""Inventaría TODOS los .gr2 del pack del cliente y genera el plan de extracción.

Produce bajo generated/gr2-mass/ (gitignored):
- inventory.json: cada GR2 único (sha256, tamaño, clase rígida/esquelética,
  si su pack está en bin/pack/Index, si ya está extraído por recetas previas).
- specs/rigid-NNN.v1.json: lotes de EXACTAMENTE 10 assets con el esquema
  metin2.city_gr2_rigid_batch v1 que ya acepta
  spikes/gr2_windows/prepare_batch_overlay.sh (el último lote se rellena con
  assets ya extraídos, inofensivo y determinista).
- specs/character-<id>.v1.json: borradores metin2.character_gr2_batch v1 por
  carpeta de actor (modelo + animaciones). Los ambiguos quedan needs_review.
- plan.json: lista ordenada de unidades pendientes que consume
  scripts/run_gr2_mass_extraction.sh.

Solo lee la source; no arranca la VM. Determinista: mismo input, mismo output.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path, PurePosixPath
from typing import Any

from audit_sources import load_config

PLAN_SCHEMA = "metin2.gr2_mass_plan"
PLAN_VERSION = 1
RIGID_SCHEMA = "metin2.city_gr2_rigid_batch"
CHARACTER_SCHEMA = "metin2.character_gr2_batch"
RIGID_BATCH_SIZE = 10  # prepare_batch_overlay.sh exige exactamente diez.

SKELETAL_SEGMENTS = {"monster", "monster2", "npc", "npc2", "npc3", "pc", "pc2"}
# Animaciones numéricas conocidas de monstruos (recetas character-gr2-*.v1.json).
KNOWN_MONSTER_MOTIONS = {
    "00": "general_wait",
    "02": "general_walk",
    "03": "general_run",
    "20": "general_attack",
}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def sanitize_id(text: str) -> str:
    clean = re.sub(r"[^a-z0-9_-]", "-", text.lower()).strip("-")
    if not clean or not re.match(r"^[a-z0-9]", clean):
        clean = "x" + clean
    return clean


def read_index_packs(pack_root: Path) -> list[str]:
    index_path = pack_root / "Index"
    if not index_path.is_file():
        return []
    packs = []
    for line in index_path.read_bytes().decode("latin-1").splitlines():
        name = line.split("\t")[0].strip()
        if name:
            packs.append(name)
    return packs


def collect_done_hashes(config_dir: Path) -> set[str]:
    done: set[str] = set()
    for recipe in sorted(config_dir.glob("*.v1.json")):
        try:
            text = recipe.read_text(encoding="utf-8")
        except OSError:
            continue
        done.update(re.findall(r'"source_sha256"\s*:\s*"([0-9a-f]{64})"', text))
    return done


def collect_padding_pool(config_dir: Path, done: set[str]) -> list[dict[str, Any]]:
    pool: list[dict[str, Any]] = []
    seen: set[str] = set()
    for recipe in sorted(config_dir.glob("*rigid-batch*.v1.json")):
        try:
            data = json.loads(recipe.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        for asset in data.get("assets", []):
            digest = asset.get("source_sha256", "")
            if digest in done and digest not in seen and asset.get("source_physical"):
                seen.add(digest)
                pool.append(
                    {
                        "id": sanitize_id(str(asset["id"])) + "-pad",
                        "resource": asset["resource"],
                        "source_physical": asset["source_physical"],
                        "source_sha256": digest,
                        "expected_placements": 0,
                        "padding": True,
                    }
                )
    return pool


def scan_pack(pack_root: Path) -> list[dict[str, Any]]:
    entries = []
    for path in sorted(pack_root.rglob("*")):
        if not path.is_file() or path.suffix.lower() != ".gr2":
            continue
        relative = PurePosixPath(path.relative_to(pack_root).as_posix())
        entries.append(
            {
                "source_physical": str(relative),
                "pack": relative.parts[0],
                "size": path.stat().st_size,
                "sha256": sha256_file(path),
            }
        )
    return entries


def resource_path(source_physical: str) -> str:
    parts = PurePosixPath(source_physical).parts
    return str(PurePosixPath(*parts[1:])) if len(parts) > 1 else source_physical


def is_skeletal(source_physical: str) -> bool:
    return any(part.lower() in SKELETAL_SEGMENTS for part in PurePosixPath(source_physical).parts)


def character_group(source_physical: str) -> str | None:
    """Carpeta de actor: '<pack>/.../ymir work/<categoria>/<nombre>'.

    Los packs season/patch no siempre llevan 'ymir work'
    (season1/season1/npc/naoki/...): en ese caso agrupa por el último segmento
    esquelético seguido de carpeta de nombre.
    """
    parts = PurePosixPath(source_physical).parts
    for position, part in enumerate(parts):
        if part.lower() == "ymir work" and position + 2 < len(parts):
            if parts[position + 1].lower() in SKELETAL_SEGMENTS:
                return str(PurePosixPath(*parts[: position + 3]))
    for position in range(len(parts) - 3, -1, -1):
        if parts[position].lower() in SKELETAL_SEGMENTS:
            return str(PurePosixPath(*parts[: position + 2]))
    return None


def motion_id(stem: str) -> str:
    lowered = stem.lower()
    if lowered in KNOWN_MONSTER_MOTIONS:
        return KNOWN_MONSTER_MOTIONS[lowered]
    if lowered.isdigit():
        return f"motion_{lowered}"
    return sanitize_id(lowered)


def build_rigid_specs(
    pending: list[dict[str, Any]], padding_pool: list[dict[str, Any]], specs_dir: Path
) -> list[dict[str, Any]]:
    units = []
    for start in range(0, len(pending), RIGID_BATCH_SIZE):
        chunk = pending[start : start + RIGID_BATCH_SIZE]
        number = start // RIGID_BATCH_SIZE + 1
        assets = []
        used_ids: set[str] = set()
        for entry in chunk:
            asset_id = sanitize_id(PurePosixPath(entry["source_physical"]).stem)
            while asset_id in used_ids:
                asset_id += "-2"
            used_ids.add(asset_id)
            assets.append(
                {
                    "id": asset_id,
                    "resource": resource_path(entry["source_physical"]),
                    "source_physical": entry["source_physical"],
                    "source_sha256": entry["sha256"],
                    "expected_placements": 0,
                }
            )
        missing = RIGID_BATCH_SIZE - len(assets)
        usable_padding = [pad for pad in padding_pool if pad["id"] not in used_ids]
        incomplete = missing > len(usable_padding)
        if not incomplete:
            for pad in usable_padding[:missing]:
                used_ids.add(pad["id"])
                assets.append(pad)
        spec = {
            "schema": RIGID_SCHEMA,
            "schema_version": 1,
            "batch": f"mass-rigid-{number:03d}",
            "expected_additional_placements": 0,
            "assets": assets,
        }
        spec_path = specs_dir / f"rigid-{number:03d}.v1.json"
        spec_path.write_text(
            json.dumps(spec, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        units.append(
            {
                "unit_id": f"rigid-{number:03d}",
                "type": "rigid",
                "spec": str(spec_path),
                "files": len(chunk),
                "status": "incomplete" if incomplete else "pending",
            }
        )
    return units


def build_character_specs(
    groups: dict[str, list[dict[str, Any]]], specs_dir: Path
) -> list[dict[str, Any]]:
    units = []
    used_character_ids: set[str] = set()
    for group_path, members in sorted(groups.items()):
        group_name = PurePosixPath(group_path).name
        character_id = sanitize_id(group_name)
        # El mismo nombre de actor existe en varios packs (pc/warrior aparece en
        # ~28): sin desambiguar, los specs se sobreescriben entre sí.
        if character_id in used_character_ids:
            pack = sanitize_id(PurePosixPath(group_path).parts[0])
            character_id = f"{character_id}--{pack}"
            suffix = 2
            while character_id in used_character_ids:
                character_id = f"{sanitize_id(group_name)}--{pack}-{suffix}"
                suffix += 1
        used_character_ids.add(character_id)
        model_entry = None
        for entry in members:
            if PurePosixPath(entry["source_physical"]).stem.lower() == group_name.lower():
                model_entry = entry
                break
        needs_review = model_entry is None
        if model_entry is None:
            non_numeric = [
                entry
                for entry in members
                if not PurePosixPath(entry["source_physical"]).stem.isdigit()
            ]
            model_entry = (non_numeric or members)[0]
        animations = []
        skipped_lod: list[str] = []
        used_ids: set[str] = set()
        for entry in members:
            if entry is model_entry:
                continue
            stem = PurePosixPath(entry["source_physical"]).stem
            # Las variantes LOD son mallas, no animaciones: el extractor de
            # personajes las rechaza ("animation file has no animations").
            if "_lod" in stem.lower():
                skipped_lod.append(entry["source_physical"])
                continue
            animation_id = motion_id(stem)
            while animation_id in used_ids:
                animation_id += "-2"
            used_ids.add(animation_id)
            animations.append(
                {
                    "id": animation_id,
                    "resource": resource_path(entry["source_physical"]),
                    "source_physical": entry["source_physical"],
                    "source_sha256": entry["sha256"],
                }
            )
        # prepare_character_overlay.sh exige al menos una animación: un grupo
        # solo-modelo no es ejecutable tal cual y queda para revisión manual.
        needs_review = needs_review or not animations
        spec = {
            "schema": CHARACTER_SCHEMA,
            "schema_version": 1,
            "character_id": character_id,
            "needs_review": needs_review,
            "skipped_lod_meshes": sorted(skipped_lod),
            "model": {
                "id": character_id,
                "resource": resource_path(model_entry["source_physical"]),
                "source_physical": model_entry["source_physical"],
                "source_sha256": model_entry["sha256"],
            },
            "animations": animations,
        }
        spec_path = specs_dir / f"character-{character_id}.v1.json"
        spec_path.write_text(
            json.dumps(spec, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        units.append(
            {
                "unit_id": f"character-{character_id}",
                "type": "character",
                "spec": str(spec_path),
                "files": len(members),
                "status": "needs_review" if needs_review else "pending",
            }
        )
    return units


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--config", type=Path, default=repo_root / "config" / "source-layout.local.json"
    )
    parser.add_argument(
        "--output-dir", type=Path, default=repo_root / "generated" / "gr2-mass"
    )
    arguments = parser.parse_args()

    config = load_config(arguments.config)
    client_root = Path(config["client_root"]).expanduser().resolve()
    pack_root = client_root / "bin" / "pack"
    if not pack_root.is_dir():
        raise SystemExit(f"pack root ausente: {pack_root}")

    index_packs = read_index_packs(pack_root)
    index_set = {name.lower() for name in index_packs}
    done_hashes = collect_done_hashes(repo_root / "config")
    padding_pool = collect_padding_pool(repo_root / "config", done_hashes)

    entries = scan_pack(pack_root)

    # Dedup por sha256: gana el pack cargado por Index y la ruta más corta.
    unique: dict[str, dict[str, Any]] = {}
    for entry in entries:
        entry["in_index"] = entry["pack"].lower() in index_set
        entry["skeletal"] = is_skeletal(entry["source_physical"])
        entry["already_extracted"] = entry["sha256"] in done_hashes
        current = unique.get(entry["sha256"])
        rank = (not entry["in_index"], len(entry["source_physical"]), entry["source_physical"])
        if current is None or rank < current["_rank"]:
            aliases = (current["aliases"] + [current["source_physical"]]) if current else []
            entry["aliases"] = aliases
            entry["_rank"] = rank
            unique[entry["sha256"]] = entry
        else:
            current["aliases"].append(entry["source_physical"])

    catalog = sorted(unique.values(), key=lambda item: item["_rank"])
    for entry in catalog:
        entry.pop("_rank")
        entry["aliases"] = sorted(entry["aliases"])

    rigid_pending = [
        entry for entry in catalog if not entry["skeletal"] and not entry["already_extracted"]
    ]
    skeletal_pending = [
        entry for entry in catalog if entry["skeletal"] and not entry["already_extracted"]
    ]
    groups: dict[str, list[dict[str, Any]]] = {}
    ungrouped: list[dict[str, Any]] = []
    for entry in skeletal_pending:
        group = character_group(entry["source_physical"])
        if group is None:
            ungrouped.append(entry)
        else:
            groups.setdefault(group, []).append(entry)

    specs_dir = arguments.output_dir / "specs"
    specs_dir.mkdir(parents=True, exist_ok=True)
    rigid_units = build_rigid_specs(rigid_pending, padding_pool, specs_dir)
    character_units = build_character_specs(groups, specs_dir)

    stats = {
        "gr2_files_total": len(entries),
        "gr2_unique": len(catalog),
        "already_extracted": sum(1 for entry in catalog if entry["already_extracted"]),
        "rigid_pending_files": len(rigid_pending),
        "rigid_units": len(rigid_units),
        "character_groups": len(character_units),
        "character_pending_files": len(skeletal_pending),
        "skeletal_ungrouped": len(ungrouped),
        "index_packs": len(index_packs),
    }
    inventory = {
        "schema": PLAN_SCHEMA + ".inventory",
        "schema_version": PLAN_VERSION,
        "stats": stats,
        "index_packs": index_packs,
        "files": catalog,
        "skeletal_ungrouped": [entry["source_physical"] for entry in ungrouped],
    }
    plan = {
        "schema": PLAN_SCHEMA,
        "schema_version": PLAN_VERSION,
        "stats": stats,
        "units": rigid_units + character_units,
    }
    arguments.output_dir.mkdir(parents=True, exist_ok=True)
    (arguments.output_dir / "inventory.json").write_text(
        json.dumps(inventory, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    plan_path = arguments.output_dir / "plan.json"
    if plan_path.exists():
        # Conserva estados de ejecuciones previas para que el plan sea reanudable.
        previous = {
            unit["unit_id"]: unit.get("status")
            for unit in json.loads(plan_path.read_text(encoding="utf-8")).get("units", [])
        }
        for unit in plan["units"]:
            if previous.get(unit["unit_id"]) in {"done", "failed", "running"}:
                unit["status"] = previous[unit["unit_id"]]
    plan_path.write_text(
        json.dumps(plan, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    print(
        "GR2_MASS_PLAN_OK total=%(gr2_files_total)d unicos=%(gr2_unique)d "
        "ya_extraidos=%(already_extracted)d lotes_rigidos=%(rigid_units)d "
        "actores=%(character_groups)d sin_agrupar=%(skeletal_ungrouped)d" % stats
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
