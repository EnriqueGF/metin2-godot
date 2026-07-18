#!/usr/bin/env python3
"""Convierte el volcado crudo del extractor de personajes GR2 en un GLB skinned.

El JSON de entrada conserva las convenciones Granny (raw_granny, UV DirectX,
pesos uint8). Este constructor escribe glTF 2.0 directamente:

- La jerarquía de huesos se convierte en nodos; la escena referencia la raíz.
- Las matrices inverse-bind D3D (fila-mayor, vector-fila) se vuelcan en el
  orden de memoria original, que coincide con la matriz columna-mayor glTF
  equivalente (la transposición implícita convierte la convención).
- Las UV pasan tal cual: glTF usa origen superior-izquierdo como DirectX.
- Cada animación muestreada se convierte en canales TRS por hueso.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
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


class CharacterGlbError(RuntimeError):
    """A character conversion failed closed."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def finite(value: Any, context: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise CharacterGlbError(f"{context}: expected a number")
    result = float(value)
    if not math.isfinite(result):
        raise CharacterGlbError(f"{context}: expected a finite number")
    return result


def vector(value: Any, length: int, context: str) -> list[float]:
    if not isinstance(value, list) or len(value) != length:
        raise CharacterGlbError(f"{context}: expected {length} components")
    return [finite(component, context) for component in value]


def transform_trs(value: Any, context: str) -> tuple[list[float], list[float], list[float]]:
    if not isinstance(value, dict):
        raise CharacterGlbError(f"{context}: expected a transform object")
    position = vector(value.get("position"), 3, f"{context} position")
    orientation = vector(value.get("orientation"), 4, f"{context} orientation")
    scale_shear = value.get("scale_shear")
    if not isinstance(scale_shear, list) or len(scale_shear) != 3:
        raise CharacterGlbError(f"{context}: expected a 3x3 scale/shear")
    # glTF TRS no representa cizalla; Granny ya separa la rotación en el
    # quaternion, así que solo la diagonal de scale_shear es escala. La cizalla
    # residual de huesos auxiliares se descarta (impacto visual despreciable).
    scale = []
    for row_index in range(3):
        row = vector(scale_shear[row_index], 3, f"{context} scale row")
        scale.append(row[row_index])
    norm = math.sqrt(sum(component * component for component in orientation))
    if norm <= 0.0:
        raise CharacterGlbError(f"{context}: zero-length orientation")
    orientation = [component / norm for component in orientation]
    return position, orientation, scale


def _matrix_from_d3d_rows(rows: list[list[float]]) -> list[list[float]]:
    """Convierte la matriz D3D fila-mayor/vector-fila en columna-mayor glTF."""
    return [[rows[column][row] for column in range(4)] for row in range(4)]


def _matrix_multiply(a: list[list[float]], b: list[list[float]]) -> list[list[float]]:
    return [
        [sum(a[row][k] * b[k][column] for k in range(4)) for column in range(4)]
        for row in range(4)
    ]


def _matrix_inverse_affine(matrix: list[list[float]], context: str) -> list[list[float]]:
    a = [[matrix[row][column] for column in range(3)] for row in range(3)]
    t = [matrix[row][3] for row in range(3)]
    det = (
        a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
        - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
        + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
    )
    if abs(det) < 1e-12:
        raise CharacterGlbError(f"{context}: singular bind matrix")
    cof = [
        [
            (a[1][1] * a[2][2] - a[1][2] * a[2][1]) / det,
            -(a[0][1] * a[2][2] - a[0][2] * a[2][1]) / det,
            (a[0][1] * a[1][2] - a[0][2] * a[1][1]) / det,
        ],
        [
            -(a[1][0] * a[2][2] - a[1][2] * a[2][0]) / det,
            (a[0][0] * a[2][2] - a[0][2] * a[2][0]) / det,
            -(a[0][0] * a[1][2] - a[0][2] * a[1][0]) / det,
        ],
        [
            (a[1][0] * a[2][1] - a[1][1] * a[2][0]) / det,
            -(a[0][0] * a[2][1] - a[0][1] * a[2][0]) / det,
            (a[0][0] * a[1][1] - a[0][1] * a[1][0]) / det,
        ],
    ]
    inv_t = [
        -(cof[row][0] * t[0] + cof[row][1] * t[1] + cof[row][2] * t[2])
        for row in range(3)
    ]
    result = [
        [cof[0][0], cof[0][1], cof[0][2], inv_t[0]],
        [cof[1][0], cof[1][1], cof[1][2], inv_t[1]],
        [cof[2][0], cof[2][1], cof[2][2], inv_t[2]],
        [0.0, 0.0, 0.0, 1.0],
    ]
    for row in matrix[3][:3]:
        if abs(row) > 1e-5:
            raise CharacterGlbError(f"{context}: bind matrix is not affine")
    return result


def _decompose_trs(
    matrix: list[list[float]], context: str
) -> tuple[list[float], list[float], list[float]]:
    translation = [matrix[row][3] for row in range(3)]
    columns = [[matrix[row][column] for row in range(3)] for column in range(3)]
    scale = [math.sqrt(sum(component * component for component in col)) for col in columns]
    for axis, value in enumerate(scale):
        if value < 1e-9:
            raise CharacterGlbError(f"{context}: degenerate scale on axis {axis}")
    rotation_columns = [
        [component / scale[index] for component in columns[index]] for index in range(3)
    ]
    det = (
        rotation_columns[0][0]
        * (rotation_columns[1][1] * rotation_columns[2][2]
           - rotation_columns[1][2] * rotation_columns[2][1])
        - rotation_columns[1][0]
        * (rotation_columns[0][1] * rotation_columns[2][2]
           - rotation_columns[0][2] * rotation_columns[2][1])
        + rotation_columns[2][0]
        * (rotation_columns[0][1] * rotation_columns[1][2]
           - rotation_columns[0][2] * rotation_columns[1][1])
    )
    if det < 0.0:
        # Los huesos "Nub" de 3ds Max llegan especulares; se representa el
        # espejo como escala negativa en X, válido en glTF.
        scale[0] = -scale[0]
        rotation_columns[0] = [-component for component in rotation_columns[0]]
    # Algunos huesos auxiliares (líneas/ayudas de 3ds Max) llegan con cizalla
    # en su matriz bind. Como el reposo se sobreescribe con las animaciones,
    # se ortonormaliza por Gram-Schmidt en vez de fallar; la cizalla residual
    # de esos huesos no afecta al skinning visible.
    def _normalize(vector: list[float]) -> list[float]:
        length = math.sqrt(sum(component * component for component in vector))
        if length < 1e-9:
            raise CharacterGlbError(f"{context}: degenerate bind axis")
        return [component / length for component in vector]

    axis0 = _normalize(rotation_columns[0])
    dot01 = sum(axis0[axis] * rotation_columns[1][axis] for axis in range(3))
    axis1 = _normalize(
        [rotation_columns[1][axis] - dot01 * axis0[axis] for axis in range(3)]
    )
    axis2 = [
        axis0[1] * axis1[2] - axis0[2] * axis1[1],
        axis0[2] * axis1[0] - axis0[0] * axis1[2],
        axis0[0] * axis1[1] - axis0[1] * axis1[0],
    ]
    rotation_columns = [axis0, axis1, axis2]
    r = [
        [rotation_columns[column][row] for column in range(3)] for row in range(3)
    ]
    trace = r[0][0] + r[1][1] + r[2][2]
    if trace > 0.0:
        s = math.sqrt(trace + 1.0) * 2.0
        quaternion = [
            (r[2][1] - r[1][2]) / s,
            (r[0][2] - r[2][0]) / s,
            (r[1][0] - r[0][1]) / s,
            0.25 * s,
        ]
    elif r[0][0] > r[1][1] and r[0][0] > r[2][2]:
        s = math.sqrt(1.0 + r[0][0] - r[1][1] - r[2][2]) * 2.0
        quaternion = [
            0.25 * s,
            (r[0][1] + r[1][0]) / s,
            (r[0][2] + r[2][0]) / s,
            (r[2][1] - r[1][2]) / s,
        ]
    elif r[1][1] > r[2][2]:
        s = math.sqrt(1.0 + r[1][1] - r[0][0] - r[2][2]) * 2.0
        quaternion = [
            (r[0][1] + r[1][0]) / s,
            0.25 * s,
            (r[1][2] + r[2][1]) / s,
            (r[0][2] - r[2][0]) / s,
        ]
    else:
        s = math.sqrt(1.0 + r[2][2] - r[0][0] - r[1][1]) * 2.0
        quaternion = [
            (r[0][2] + r[2][0]) / s,
            (r[1][2] + r[2][1]) / s,
            0.25 * s,
            (r[1][0] - r[0][1]) / s,
        ]
    norm = math.sqrt(sum(component * component for component in quaternion))
    quaternion = [component / norm for component in quaternion]
    return translation, quaternion, scale


class BinaryBuilder:
    def __init__(self) -> None:
        self.blob = bytearray()
        self.views: list[dict[str, Any]] = []
        self.accessors: list[dict[str, Any]] = []

    def _add_view(self, payload: bytes, target: int | None) -> int:
        while len(self.blob) % 4 != 0:
            self.blob.append(0)
        view: dict[str, Any] = {
            "buffer": 0,
            "byteOffset": len(self.blob),
            "byteLength": len(payload),
        }
        if target is not None:
            view["target"] = target
        self.blob.extend(payload)
        self.views.append(view)
        return len(self.views) - 1

    def add_accessor(
        self,
        values: list[list[float]] | list[float],
        component_type: int,
        accessor_type: str,
        target: int | None,
        normalized: bool = False,
        minmax: bool = False,
    ) -> int:
        component_counts = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
        component_count = component_counts[accessor_type]
        formats = {5121: "B", 5123: "H", 5125: "I", 5126: "f"}
        pack_format = formats[component_type]
        integral = component_type != 5126
        flat: list[float] = []
        if component_count == 1:
            flat = [value for value in values]  # type: ignore[list-item]
            count = len(values)
        else:
            count = len(values)
            for element in values:  # type: ignore[assignment]
                if len(element) != component_count:  # type: ignore[arg-type]
                    raise CharacterGlbError("accessor element arity mismatch")
                flat.extend(element)  # type: ignore[arg-type]
        if integral:
            flat = [int(value) for value in flat]
        payload = struct.pack(f"<{len(flat)}{pack_format}", *flat)
        view_index = self._add_view(payload, target)
        accessor: dict[str, Any] = {
            "bufferView": view_index,
            "componentType": component_type,
            "count": count,
            "type": accessor_type,
        }
        if normalized:
            accessor["normalized"] = True
        if minmax and count > 0:
            if component_count == 1:
                accessor["min"] = [min(flat)]
                accessor["max"] = [max(flat)]
            else:
                accessor["min"] = [
                    min(flat[index::component_count]) for index in range(component_count)
                ]
                accessor["max"] = [
                    max(flat[index::component_count]) for index in range(component_count)
                ]
        self.accessors.append(accessor)
        return len(self.accessors) - 1

    def add_image(self, payload: bytes) -> int:
        return self._add_view(payload, None)


def prepare_textures(
    metadata: dict[str, Any],
    config_path: Path,
    magick: str,
    output_dir: Path,
) -> dict[str, dict[str, Any]]:
    config = load_config(config_path)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    pack_root = client_root / "bin" / "pack"
    resources, spellings = build_virtual_resource_index(pack_root)

    references: list[str] = []
    for mesh in metadata.get("meshes", []):
        for material in mesh.get("materials", []):
            reference = str(
                material.get("diffuse_texture_from_file")
                or material.get("texture_from_file")
                or ""
            )
            if reference:
                references.append(reference)

    prepared: dict[str, dict[str, Any]] = {}
    for original in dict.fromkeys(references):
        normalized = normalize_resource_reference(original)
        if normalized not in resources or not spellings.get(normalized):
            raise CharacterGlbError(f"texture reference is unresolved: {original}")
        physical = spellings[normalized][0]
        source_path = pack_root / physical
        png_path = output_dir / (Path(normalized).stem + ".png")
        subprocess.run(
            [magick, str(source_path), "-strip", str(png_path)],
            check=True,
        )
        prepared[normalized] = {
            "source": physical,
            "source_sha256": sha256_file(source_path),
            "png": png_path,
        }
    return prepared


def build_character_glb(
    metadata_path: Path,
    output_dir: Path,
    config_path: Path,
    magick: str,
) -> dict[str, Any]:
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    if metadata.get("kind") != "character":
        raise CharacterGlbError("metadata is not a character payload")
    if metadata.get("coordinate_policy") != "raw_granny":
        raise CharacterGlbError("metadata is not raw Granny")
    skeleton = metadata.get("skeleton")
    if not isinstance(skeleton, dict):
        raise CharacterGlbError("metadata has no skeleton")
    bones = skeleton.get("bones")
    if not isinstance(bones, list) or not bones:
        raise CharacterGlbError("skeleton has no bones")
    meshes = metadata.get("meshes")
    if not isinstance(meshes, list) or not meshes:
        raise CharacterGlbError("metadata has no meshes")
    animations = metadata.get("animations")
    if not isinstance(animations, list):
        raise CharacterGlbError("metadata has no animation array")

    if output_dir.exists() and any(output_dir.iterdir()):
        raise CharacterGlbError(f"output directory must be empty: {output_dir}")
    output_dir.mkdir(parents=True, exist_ok=True)

    textures = prepare_textures(metadata, config_path, magick, output_dir)

    builder = BinaryBuilder()
    gltf: dict[str, Any] = {
        "asset": {
            "version": "2.0",
            "generator": "metin2 build_character_glb.py",
        },
        "scene": 0,
        "scenes": [{"name": "character", "nodes": []}],
        "nodes": [],
        "meshes": [],
        "skins": [],
        "materials": [],
        "textures": [],
        "images": [],
        "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}],
        "animations": [],
    }

    # La cadena de LocalTransforms del GR2 no siempre reproduce la bind pose
    # (Bip01 llega con raíz identidad); la pose de reposo de cada nodo se
    # deriva de las matrices inverse-bind, que sí son autoritativas. Las
    # animaciones sobreescriben TRS por hueso y frame, así que solo el reposo
    # depende de esta derivación.
    bone_index_by_name: dict[str, int] = {}
    world_bind: list[list[list[float]]] = []
    for expected_index, bone in enumerate(bones):
        if int(bone.get("index", -1)) != expected_index:
            raise CharacterGlbError("skeleton bones are out of order")
        name = str(bone.get("name", ""))
        if not name or name in bone_index_by_name:
            raise CharacterGlbError(f"invalid or duplicate bone name: {name!r}")
        bone_index_by_name[name] = expected_index
        rows = bone.get("inverse_world_4x4_rows")
        if not isinstance(rows, list) or len(rows) != 4:
            raise CharacterGlbError(f"bone {name} lacks an inverse world matrix")
        ibm_col = _matrix_from_d3d_rows(
            [vector(row, 4, f"bone {name} inverse world row") for row in rows]
        )
        world_bind.append(_matrix_inverse_affine(ibm_col, f"bone {name}"))
        parent = int(bone.get("parent_index", -1))
        if parent < -1 or parent >= expected_index:
            raise CharacterGlbError(f"bone {name} has an invalid parent")
        local_bind = (
            world_bind[expected_index]
            if parent < 0
            else _matrix_multiply(
                _matrix_inverse_affine(world_bind[parent], f"bone {name} parent"),
                world_bind[expected_index],
            )
        )
        position, orientation, scale = _decompose_trs(local_bind, f"bone {name}")
        node: dict[str, Any] = {
            "name": name,
            "translation": position,
            "rotation": orientation,
            "scale": scale,
        }
        gltf["nodes"].append(node)
    for bone in bones:
        parent = int(bone.get("parent_index", -1))
        index = int(bone["index"])
        if parent < -1 or parent >= len(bones):
            raise CharacterGlbError("bone parent out of range")
        if parent >= 0:
            gltf["nodes"][parent].setdefault("children", []).append(index)
        else:
            gltf["scenes"][0]["nodes"].append(index)

    inverse_bind: list[list[float]] = []
    for bone in bones:
        rows = bone.get("inverse_world_4x4_rows")
        if not isinstance(rows, list) or len(rows) != 4:
            raise CharacterGlbError("bone lacks an inverse world matrix")
        flat: list[float] = []
        for row in rows:
            flat.extend(vector(row, 4, "inverse world row"))
        inverse_bind.append(flat)
    ibm_accessor = builder.add_accessor(inverse_bind, 5126, "MAT4", None)
    skin_index = 0
    gltf["skins"].append(
        {
            "name": str(skeleton.get("name", "skeleton")) or "skeleton",
            "inverseBindMatrices": ibm_accessor,
            "joints": list(range(len(bones))),
        }
    )

    material_index_by_texture: dict[str, int] = {}

    def material_for(reference: str) -> int:
        normalized = normalize_resource_reference(reference) if reference else ""
        if normalized in material_index_by_texture:
            return material_index_by_texture[normalized]
        material: dict[str, Any] = {
            "name": Path(normalized).stem if normalized else "character_default",
            "pbrMetallicRoughness": {
                "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                "metallicFactor": 0.0,
                "roughnessFactor": 1.0,
            },
        }
        if normalized:
            if normalized not in textures:
                raise CharacterGlbError(f"texture was not prepared: {normalized}")
            png_payload = textures[normalized]["png"].read_bytes()
            image_view = builder.add_image(png_payload)
            gltf["images"].append(
                {"bufferView": image_view, "mimeType": "image/png", "name": Path(normalized).stem}
            )
            gltf["textures"].append({"sampler": 0, "source": len(gltf["images"]) - 1})
            material["pbrMetallicRoughness"]["baseColorTexture"] = {
                "index": len(gltf["textures"]) - 1
            }
        gltf["materials"].append(material)
        material_index_by_texture[normalized] = len(gltf["materials"]) - 1
        return material_index_by_texture[normalized]

    total_vertices = 0
    total_triangles = 0
    for mesh in meshes:
        mesh_name = str(mesh.get("name", "mesh"))
        positions = mesh.get("positions")
        normals = mesh.get("normals")
        uvs = mesh.get("uvs")
        weights_raw = mesh.get("bone_weights")
        joints_raw = mesh.get("bone_indices")
        indices = mesh.get("indices")
        bindings = mesh.get("bone_bindings")
        groups = mesh.get("triangle_groups")
        materials = mesh.get("materials")
        for required, label in (
            (positions, "positions"),
            (normals, "normals"),
            (uvs, "uvs"),
            (weights_raw, "bone_weights"),
            (joints_raw, "bone_indices"),
            (indices, "indices"),
            (bindings, "bone_bindings"),
            (groups, "triangle_groups"),
            (materials, "materials"),
        ):
            if not isinstance(required, list):
                raise CharacterGlbError(f"mesh {mesh_name} lacks {label}")
        vertex_count = len(positions)
        if not (
            len(normals) == len(uvs) == len(weights_raw) == len(joints_raw) == vertex_count
        ):
            raise CharacterGlbError(f"mesh {mesh_name} has inconsistent vertex arrays")
        if len(indices) % 3 != 0:
            raise CharacterGlbError(f"mesh {mesh_name} has a broken index array")

        joint_map: list[int] = []
        for binding_name in bindings:
            joint = bone_index_by_name.get(str(binding_name))
            if joint is None:
                raise CharacterGlbError(
                    f"mesh {mesh_name} binds unknown bone {binding_name!r}"
                )
            joint_map.append(joint)
        if not joint_map:
            raise CharacterGlbError(f"mesh {mesh_name} has no bone bindings")

        joints_data: list[list[float]] = []
        weights_data: list[list[float]] = []
        for vertex_index in range(vertex_count):
            raw_weights = vector(
                weights_raw[vertex_index], 4, f"mesh {mesh_name} weights"
            )
            raw_joints = vector(joints_raw[vertex_index], 4, f"mesh {mesh_name} joints")
            weight_sum = sum(raw_weights)
            if weight_sum <= 0:
                raise CharacterGlbError(
                    f"mesh {mesh_name} vertex {vertex_index} has zero weights"
                )
            mapped_joints: list[float] = []
            normalized_weights: list[float] = []
            for slot in range(4):
                weight = raw_weights[slot] / weight_sum
                local_joint = int(raw_joints[slot])
                if weight > 0.0:
                    if local_joint < 0 or local_joint >= len(joint_map):
                        raise CharacterGlbError(
                            f"mesh {mesh_name} vertex {vertex_index} joint out of range"
                        )
                    mapped_joints.append(float(joint_map[local_joint]))
                else:
                    mapped_joints.append(0.0)
                normalized_weights.append(weight)
            joints_data.append(mapped_joints)
            weights_data.append(normalized_weights)

        position_accessor = builder.add_accessor(
            [vector(entry, 3, "position") for entry in positions],
            5126,
            "VEC3",
            34962,
            minmax=True,
        )
        normal_accessor = builder.add_accessor(
            [vector(entry, 3, "normal") for entry in normals], 5126, "VEC3", 34962
        )
        uv_accessor = builder.add_accessor(
            [vector(entry, 2, "uv") for entry in uvs], 5126, "VEC2", 34962
        )
        joints_accessor = builder.add_accessor(joints_data, 5123, "VEC4", 34962)
        weights_accessor = builder.add_accessor(weights_data, 5126, "VEC4", 34962)

        primitives: list[dict[str, Any]] = []
        triangle_materials: dict[int, int] = {}
        for group in groups:
            material_index = int(group.get("material_index", -1))
            first = int(group.get("first_triangle", -1))
            count = int(group.get("triangle_count", -1))
            if first < 0 or count < 0 or (first + count) * 3 > len(indices):
                raise CharacterGlbError(f"mesh {mesh_name} has an invalid triangle group")
            for triangle in range(first, first + count):
                triangle_materials[triangle] = material_index
        triangle_count = len(indices) // 3
        runs: list[tuple[int, list[int]]] = []
        for triangle in range(triangle_count):
            material_index = triangle_materials.get(triangle, -1)
            triangle_indices = [
                int(indices[triangle * 3 + corner]) for corner in range(3)
            ]
            if runs and runs[-1][0] == material_index:
                runs[-1][1].extend(triangle_indices)
            else:
                runs.append((material_index, triangle_indices))
        for material_index, run_indices in runs:
            reference = ""
            if 0 <= material_index < len(materials):
                material_record = materials[material_index]
                reference = str(
                    material_record.get("diffuse_texture_from_file")
                    or material_record.get("texture_from_file")
                    or ""
                )
            index_accessor = builder.add_accessor(
                run_indices, 5125, "SCALAR", 34963
            )
            primitives.append(
                {
                    "attributes": {
                        "POSITION": position_accessor,
                        "NORMAL": normal_accessor,
                        "TEXCOORD_0": uv_accessor,
                        "JOINTS_0": joints_accessor,
                        "WEIGHTS_0": weights_accessor,
                    },
                    "indices": index_accessor,
                    "material": material_for(reference),
                    "mode": 4,
                }
            )

        gltf["meshes"].append({"name": mesh_name, "primitives": primitives})
        mesh_node = {
            "name": f"mesh_{mesh_name}",
            "mesh": len(gltf["meshes"]) - 1,
            "skin": skin_index,
        }
        gltf["nodes"].append(mesh_node)
        gltf["scenes"][0]["nodes"].append(len(gltf["nodes"]) - 1)
        total_vertices += vertex_count
        total_triangles += triangle_count

    sample_rate = finite(
        metadata.get("animation_sample_rate_hz", 30.0), "sample rate"
    )
    for animation in animations:
        name = str(animation.get("name", ""))
        frames = animation.get("frames")
        frame_count = int(animation.get("frame_count", -1))
        if not name or not isinstance(frames, list) or frame_count != len(frames):
            raise CharacterGlbError(f"animation {name!r} is malformed")
        if frame_count < 1:
            raise CharacterGlbError(f"animation {name!r} has no frames")
        times = [frame / sample_rate for frame in range(frame_count)]
        duration = finite(animation.get("duration"), f"animation {name} duration")
        if times[-1] > duration:
            times[-1] = duration
        time_accessor = builder.add_accessor(times, 5126, "SCALAR", None, minmax=True)

        channels: list[dict[str, Any]] = []
        samplers: list[dict[str, Any]] = []
        bone_count = len(bones)
        for frame in frames:
            if not isinstance(frame, list) or len(frame) != bone_count:
                raise CharacterGlbError(f"animation {name!r} frame arity mismatch")
        for bone_index in range(bone_count):
            translations: list[list[float]] = []
            rotations: list[list[float]] = []
            scales: list[list[float]] = []
            for frame in frames:
                position, orientation, scale = transform_trs(
                    frame[bone_index], f"animation {name} bone {bone_index}"
                )
                translations.append(position)
                rotations.append(orientation)
                scales.append(scale)
            for path, values in (
                ("translation", translations),
                ("rotation", rotations),
                ("scale", scales),
            ):
                accessor = builder.add_accessor(
                    values, 5126, "VEC4" if path == "rotation" else "VEC3", None
                )
                samplers.append(
                    {
                        "input": time_accessor,
                        "interpolation": "LINEAR",
                        "output": accessor,
                    }
                )
                channels.append(
                    {
                        "sampler": len(samplers) - 1,
                        "target": {"node": bone_index, "path": path},
                    }
                )
        gltf["animations"].append(
            {"name": name, "channels": channels, "samplers": samplers}
        )

    builder_blob = bytes(builder.blob)
    gltf["buffers"] = [{"byteLength": len(builder_blob)}]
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
    bin_payload = builder_blob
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
        "tool": "build_character_glb.py",
        "inputs": {
            "metadata_sha256": sha256_file(metadata_path),
            "animation_sample_rate_hz": sample_rate,
        },
        "outputs": {
            "glb": "model.glb",
            "glb_sha256": sha256_file(glb_path),
        },
        "skeleton": {
            "bones": len(bones),
        },
        "totals": {
            "meshes": len(meshes),
            "vertices": total_vertices,
            "triangles": total_triangles,
            "animations": [str(animation.get("name", "")) for animation in animations],
        },
        "textures": [
            {
                "resource": key,
                "selected_physical": record["source"],
                "source_sha256": record["source_sha256"],
                "output": record["png"].name,
                "output_sha256": sha256_file(record["png"]),
            }
            for key, record in sorted(textures.items())
        ],
    }
    manifest_path = output_dir / "manifest.json"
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
    manifest = build_character_glb(
        args.metadata.resolve(strict=True),
        args.output_dir.resolve(),
        args.config,
        args.magick,
    )
    totals = manifest["totals"]
    print(
        "Character GLB OK: bones=%d meshes=%d vertices=%d triangles=%d animations=%s"
        % (
            manifest["skeleton"]["bones"],
            totals["meshes"],
            totals["vertices"],
            totals["triangles"],
            ",".join(totals["animations"]),
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
