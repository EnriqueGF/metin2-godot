#!/usr/bin/env python3
"""Construye y verifica dos veces los GLB portátiles del lote rígido City."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Iterable


SPEC_SCHEMA = "metin2.city_gr2_rigid_batch"
INSPECT_MARKER = "METIN2_GLB_INSPECT_OK "
OUTPUT_NAMES = ("output.obj", "output.mtl", "output.json")


class BatchAssetError(RuntimeError):
    """A batch input or conversion failed closed."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_json(path: Path, context: str) -> dict[str, Any]:
    try:
        parsed = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise BatchAssetError(f"{context}: invalid JSON at {path}") from error
    if not isinstance(parsed, dict):
        raise BatchAssetError(f"{context}: JSON root must be an object")
    return parsed


def load_spec(path: Path) -> dict[str, Any]:
    spec = load_json(path, "batch spec")
    if spec.get("schema") != SPEC_SCHEMA or spec.get("schema_version") != 1:
        raise BatchAssetError("unsupported batch spec schema")
    assets = spec.get("assets")
    if not isinstance(assets, list) or not assets:
        raise BatchAssetError("batch spec contains no assets")
    seen: set[str] = set()
    placement_total = 0
    for asset in assets:
        if not isinstance(asset, dict):
            raise BatchAssetError("batch spec contains a non-object asset")
        asset_id = asset.get("id")
        if (
            not isinstance(asset_id, str)
            or re.fullmatch(r"[a-z0-9][a-z0-9_-]*", asset_id) is None
            or asset_id in seen
        ):
            raise BatchAssetError(f"unsafe or duplicate asset id: {asset_id!r}")
        resource = asset.get("resource")
        digest = asset.get("source_sha256")
        placements = asset.get("expected_placements")
        if not isinstance(resource, str) or not resource.endswith(".gr2"):
            raise BatchAssetError(f"asset {asset_id}: invalid resource")
        if not isinstance(digest, str) or re.fullmatch(r"[0-9a-f]{64}", digest) is None:
            raise BatchAssetError(f"asset {asset_id}: invalid source hash")
        if isinstance(placements, bool) or not isinstance(placements, int) or placements <= 0:
            raise BatchAssetError(f"asset {asset_id}: invalid placement count")
        seen.add(asset_id)
        placement_total += placements
    if placement_total != spec.get("expected_additional_placements"):
        raise BatchAssetError("batch spec placement total mismatch")
    return spec


def validate_metadata(metadata: dict[str, Any], asset_id: str) -> dict[str, int]:
    if metadata.get("coordinate_policy") != "raw_granny":
        raise BatchAssetError(f"asset {asset_id}: metadata is not raw Granny")
    if metadata.get("model_initial_placement_applied") is not False:
        raise BatchAssetError(f"asset {asset_id}: initial placement was already applied")
    models = metadata.get("models")
    meshes = metadata.get("meshes")
    totals = metadata.get("totals")
    if not isinstance(models, list) or len(models) != 1:
        raise BatchAssetError(f"asset {asset_id}: runtime v1 requires exactly one model")
    if not isinstance(meshes, list) or not meshes:
        raise BatchAssetError(f"asset {asset_id}: metadata contains no meshes")
    if any(not isinstance(mesh, dict) or mesh.get("rigid") is not True for mesh in meshes):
        raise BatchAssetError(f"asset {asset_id}: non-rigid mesh rejected")
    if not isinstance(totals, dict):
        raise BatchAssetError(f"asset {asset_id}: metadata totals are missing")
    parsed: dict[str, int] = {}
    for key in ("meshes", "vertices", "indices", "triangles"):
        value = totals.get(key)
        if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
            raise BatchAssetError(f"asset {asset_id}: invalid total {key}")
        parsed[key] = value
    if parsed["meshes"] != len(meshes):
        raise BatchAssetError(f"asset {asset_id}: mesh total mismatch")
    parsed["material_bindings"] = sum(len(mesh.get("materials", [])) for mesh in meshes)
    parsed["material_groups"] = sum(len(mesh.get("triangle_groups", [])) for mesh in meshes)
    return parsed


def verify_raw_asset(raw_root: Path, asset: dict[str, Any]) -> dict[str, Any]:
    asset_id = str(asset["id"])
    run_hashes: list[dict[str, str]] = []
    for run in (1, 2):
        run_dir = raw_root / asset_id / f"run-{run}"
        hashes: dict[str, str] = {}
        for name in OUTPUT_NAMES:
            path = run_dir / name
            if not path.is_file():
                raise BatchAssetError(f"asset {asset_id}: missing {name} in run-{run}")
            hashes[name] = sha256_file(path)
        run_hashes.append(hashes)
    if run_hashes[0] != run_hashes[1]:
        raise BatchAssetError(f"asset {asset_id}: raw extraction is not deterministic")
    metadata = load_json(raw_root / asset_id / "run-1" / "output.json", f"asset {asset_id}")
    totals = validate_metadata(metadata, asset_id)
    return {
        "hashes": {
            "metadata": run_hashes[0]["output.json"],
            "mtl": run_hashes[0]["output.mtl"],
            "obj": run_hashes[0]["output.obj"],
        },
        "metadata": metadata,
        "totals": totals,
    }


def run_command(command: list[str], cwd: Path, context: str) -> str:
    completed = subprocess.run(
        command,
        cwd=cwd,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    if completed.returncode != 0:
        raise BatchAssetError(
            f"{context}: command failed with {completed.returncode}:\n{completed.stdout}"
        )
    return completed.stdout


def assimp_version_line(output: str) -> str:
    for line in output.splitlines():
        stripped = line.strip()
        if stripped.startswith("Version"):
            return stripped
    raise BatchAssetError("cannot determine the Assimp version from its output")


def parse_inspection(output: str, asset_id: str) -> dict[str, Any]:
    for line in output.splitlines():
        if line.startswith(INSPECT_MARKER):
            parsed = json.loads(line.removeprefix(INSPECT_MARKER))
            if not isinstance(parsed, dict):
                break
            aabb = parsed.get("aabb")
            if not isinstance(aabb, dict):
                break
            for key in ("position", "size"):
                value = aabb.get(key)
                if (
                    not isinstance(value, list)
                    or len(value) != 3
                    or any(
                        isinstance(component, bool)
                        or not isinstance(component, (int, float))
                        or not math.isfinite(float(component))
                        for component in value
                    )
                ):
                    raise BatchAssetError(f"asset {asset_id}: invalid GLB AABB")
            return parsed
    raise BatchAssetError(f"asset {asset_id}: Godot inspection marker is absent")


def file_hashes(root: Path) -> dict[str, str]:
    return {
        path.relative_to(root).as_posix(): sha256_file(path)
        for path in sorted(root.rglob("*"))
        if path.is_file()
    }


def build_pass(
    project_root: Path,
    raw_root: Path,
    pass_root: Path,
    assets: list[dict[str, Any]],
    godot: str,
    assimp: str,
    config_path: Path,
) -> dict[str, dict[str, Any]]:
    inspections: dict[str, dict[str, Any]] = {}
    for asset in assets:
        asset_id = str(asset["id"])
        raw_dir = raw_root / asset_id / "run-1"
        output_dir = pass_root / asset_id
        run_command(
            [
                sys.executable,
                str(project_root / "tools" / "prepare_gr2_obj_assets.py"),
                "--obj",
                str(raw_dir / "output.obj"),
                "--mtl",
                str(raw_dir / "output.mtl"),
                "--metadata",
                str(raw_dir / "output.json"),
                "--output-dir",
                str(output_dir),
                "--config",
                str(config_path),
            ],
            project_root,
            f"asset {asset_id} texture preparation",
        )
        external_glb = output_dir / "model-external.glb"
        embedded_glb = output_dir / "model.glb"
        run_command(
            [assimp, "export", str(output_dir / "model.obj"), str(external_glb), "-f", "glb2"],
            project_root,
            f"asset {asset_id} Assimp export",
        )
        run_command(
            [
                godot,
                "--headless",
                "--path",
                str(project_root / "godot"),
                "--script",
                "res://tools/repack_glb.gd",
                "--",
                str(external_glb),
                str(embedded_glb),
            ],
            project_root,
            f"asset {asset_id} Godot repack",
        )
        inspection_output = run_command(
            [
                godot,
                "--headless",
                "--path",
                str(project_root / "godot"),
                "--script",
                "res://tools/inspect_glb.gd",
                "--",
                str(embedded_glb),
            ],
            project_root,
            f"asset {asset_id} Godot inspection",
        )
        inspection = parse_inspection(inspection_output, asset_id)
        (output_dir / "godot-validation.json").write_text(
            json.dumps(inspection, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        inspections[asset_id] = inspection
    return inspections


def build_batch(
    project_root: Path,
    spec_path: Path,
    raw_root: Path,
    output_root: Path,
    report_path: Path,
    config_path: Path,
    godot: str,
    assimp: str,
) -> dict[str, Any]:
    project_root = project_root.resolve(strict=True)
    spec = load_spec(spec_path.resolve(strict=True))
    raw_root = raw_root.resolve(strict=True)
    if output_root.exists() or report_path.exists():
        raise BatchAssetError("portable output and report paths must not exist")
    assets: list[dict[str, Any]] = spec["assets"]
    raw_results = {str(asset["id"]): verify_raw_asset(raw_root, asset) for asset in assets}

    output_root.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".city-gr2-build-", dir=output_root.parent) as temporary:
        temporary_root = Path(temporary)
        pass_one = temporary_root / "pass-1"
        pass_two = temporary_root / "pass-2"
        inspections_one = build_pass(
            project_root, raw_root, pass_one, assets, godot, assimp, config_path
        )
        inspections_two = build_pass(
            project_root, raw_root, pass_two, assets, godot, assimp, config_path
        )
        hashes_one = file_hashes(pass_one)
        hashes_two = file_hashes(pass_two)
        if hashes_one != hashes_two or inspections_one != inspections_two:
            differing = sorted(set(hashes_one) ^ set(hashes_two))
            differing.extend(
                path
                for path in sorted(set(hashes_one) & set(hashes_two))
                if hashes_one[path] != hashes_two[path]
            )
            raise BatchAssetError(f"host conversion is not deterministic: {differing[:20]}")
        pass_one.replace(output_root)

    report_assets: list[dict[str, Any]] = []
    for asset in assets:
        asset_id = str(asset["id"])
        output_dir = output_root / asset_id
        inspection = inspections_one[asset_id]
        report_assets.append(
            {
                "aabb": inspection["aabb"],
                "expected_placements": int(asset["expected_placements"]),
                "files": file_hashes(output_dir),
                "glb": {
                    key: inspection[key]
                    for key in (
                        "indices",
                        "material_surfaces",
                        "mesh_instances",
                        "scene_nodes",
                        "surfaces",
                        "triangles",
                        "vertices",
                    )
                },
                "id": asset_id,
                "raw": raw_results[asset_id]["hashes"],
                "resource": asset["resource"],
                "source_sha256": asset["source_sha256"],
                "source_totals": raw_results[asset_id]["totals"],
            }
        )
    report = {
        "assets": report_assets,
        "schema": "metin2.city_gr2_rigid_batch_portable",
        "schema_version": 1,
        "summary": {
            "assets": len(report_assets),
            "deterministic_host_builds": 2,
            "placements": sum(int(asset["expected_placements"]) for asset in assets),
            "source_triangles": sum(
                int(result["totals"]["triangles"]) for result in raw_results.values()
            ),
        },
        "tool": "build_city_gr2_batch_assets.py",
        "toolchain": {
            "assimp": assimp_version_line(
                run_command([assimp, "version"], project_root, "Assimp version")
            ),
            "godot": run_command([godot, "--version"], project_root, "Godot version").strip(),
        },
    }
    report_path.write_text(
        json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return report


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    batch_root = project_root / "generated" / "gr2-spike" / "rigid-city-batch"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=project_root)
    parser.add_argument(
        "--spec", type=Path, default=project_root / "config" / "city-gr2-rigid-batch.v1.json"
    )
    parser.add_argument("--raw-root", type=Path, default=batch_root / "raw")
    parser.add_argument("--output-root", type=Path, default=batch_root / "portable")
    parser.add_argument("--report", type=Path, default=batch_root / "portable-report.json")
    parser.add_argument(
        "--config", type=Path, default=project_root / "config" / "source-layout.example.json"
    )
    parser.add_argument("--godot", default=shutil.which("godot") or "godot")
    parser.add_argument("--assimp", default=shutil.which("assimp") or "assimp")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    report = build_batch(
        args.project_root,
        args.spec,
        args.raw_root,
        args.output_root,
        args.report,
        args.config,
        args.godot,
        args.assimp,
    )
    summary = report["summary"]
    print(
        "City rigid GR2 portable batch OK: "
        f"assets={summary['assets']} placements={summary['placements']} "
        f"triangles={summary['source_triangles']} builds=2"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
