#!/usr/bin/env python3
"""Prepara un conjunto canónico de UI española de Metin2 como PNG locales.

Los originales siguen fuera del repositorio. La herramienta interpreta el
formato ``subImage`` del cliente 0.4.1, recorta con Pillow y publica únicamente
en ``generated/ui``, que está ignorado por Git.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import warnings
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import Any, Iterable, Sequence

try:
    from PIL import Image, UnidentifiedImageError, __version__ as PILLOW_VERSION
except ImportError as exc:  # pragma: no cover - depende del entorno local.
    raise SystemExit(
        "Pillow es obligatorio para preparar la UI: python3 -m pip install Pillow"
    ) from exc


TOOL_NAME = "prepare_legacy_ui_assets.py"
SCHEMA_VERSION = 1
LOCALE = "es"
MAX_SUB_BYTES = 64 * 1024
MAX_COORDINATE = 65_535
MAX_IMAGE_SIDE = 16_384
SUPPORTED_IMAGE_FORMATS = frozenset({"BMP", "DDS", "JPEG", "PNG", "TGA"})
SUB_FIELDS = frozenset({"title", "version", "image", "left", "top", "right", "bottom"})
CLIENT_COMMIT_RE = re.compile(r"[0-9a-f]{40}")


class AssetPreparationError(RuntimeError):
    """Error validado que debe detener la preparación sin publicar parciales."""


@dataclass(frozen=True)
class SubImage:
    version: str
    image_reference: str
    left: int
    top: int
    right: int
    bottom: int

    @property
    def crop_box(self) -> tuple[int, int, int, int]:
        return self.left, self.top, self.right, self.bottom

    @property
    def size(self) -> tuple[int, int]:
        return self.right - self.left, self.bottom - self.top


@dataclass(frozen=True)
class AssetSpec:
    asset_id: str
    sub_resource: str
    output: str


@dataclass(frozen=True)
class DirectAssetSpec:
    """Imagen canónica completa que no está descrita por un ``.sub``."""

    asset_id: str
    image_resource: str
    output: str


CatalogSpec = AssetSpec | DirectAssetSpec


CANONICAL_ASSETS: tuple[CatalogSpec, ...] = (
    AssetSpec("login_background", "locale_es/locale/es/ui/login.sub", "background/login.png"),
    AssetSpec("select_background", "locale_es/locale/es/ui/select.sub", "background/select.png"),
    AssetSpec(
        "login_board",
        "locale_es/locale/es/ui/login/loginwindow.sub",
        "login/board.png",
    ),
    AssetSpec(
        "warrior_label",
        "locale_es/locale/es/ui/select/name_warrior.sub",
        "select/warrior_label.png",
    ),
    AssetSpec(
        "empire_flag_a",
        "etc/ymir work/ui/intro/empire/empireflag_a.sub",
        "select/empire_flag_a.png",
    ),
    AssetSpec(
        "empire_flag_b",
        "etc/ymir work/ui/intro/empire/empireflag_b.sub",
        "select/empire_flag_b.png",
    ),
    AssetSpec(
        "empire_flag_c",
        "etc/ymir work/ui/intro/empire/empireflag_c.sub",
        "select/empire_flag_c.png",
    ),
    *tuple(
        AssetSpec(
            f"button_{size}_{state}",
            f"etc/ymir work/ui/public/{size}_button_{state}.sub",
            f"buttons/{size}_{state}.png",
        )
        for size in ("large", "xlarge", "middle", "small", "xsmall")
        for state in ("01", "02", "03")
    ),
    # public/close_button_0X.sub → Public.dds. Botón "X" de cierre de ventana
    # (15×15) reutilizado por todos los board del HUD.
    *tuple(
        AssetSpec(
            f"close_button_{state}",
            f"etc/ymir work/ui/public/close_button_{state}.sub",
            f"buttons/close_{state}.png",
        )
        for state in ("01", "02", "03")
    ),
    *tuple(
        AssetSpec(
            f"parameter_slot_{slot}",
            f"etc/ymir work/ui/public/parameter_slot_{slot}.sub",
            f"select/parameter_slot_{slot}.png",
        )
        for slot in ("00", "01", "03", "05")
    ),
    DirectAssetSpec(
        "taskbar_base",
        "etc/ymir work/ui/pattern/taskbar_base.tga",
        "world/taskbar/base.png",
    ),
    AssetSpec(
        "taskbar_gauge",
        "etc/ymir work/ui/game/taskbar/gauge.sub",
        "world/taskbar/gauge.png",
    ),
    AssetSpec(
        "taskbar_exp_gauge",
        "etc/ymir work/ui/game/taskbar/exp_gauge.sub",
        "world/taskbar/exp_gauge.png",
    ),
    AssetSpec(
        "taskbar_exp_point",
        "etc/ymir work/ui/game/taskbar/exp_gauge_point.sub",
        "world/taskbar/exp_point.png",
    ),
    AssetSpec(
        "taskbar_slot_base",
        "etc/ymir work/ui/public/slot_base.sub",
        "world/taskbar/slot_base.png",
    ),
    *tuple(
        AssetSpec(
            f"taskbar_key_{key}",
            f"etc/ymir work/ui/game/taskbar/{key}.sub",
            f"world/taskbar/key_{key}.png",
        )
        for key in ("1", "2", "3", "4", "f1", "f2", "f3", "f4")
    ),
    *tuple(
        AssetSpec(
            f"taskbar_{asset_id}_{state}",
            f"etc/ymir work/ui/game/taskbar/{resource}_{state}.sub",
            f"world/taskbar/{asset_id}_{state}.png",
        )
        for asset_id, resource in (
            ("mouse", "mouse_button_move"),
            ("character", "character_button"),
            ("inventory", "inventory_button"),
            ("community", "community_button"),
            ("system", "system_button"),
            ("chat", "chat_button"),
            ("quick_up", "quickslot_upbutton"),
            ("quick_down", "quickslot_downbutton"),
            ("send_chat", "send_chat_button"),
        )
        for state in ("01", "02", "03")
    ),
    AssetSpec(
        "taskbar_quick_board",
        "etc/ymir work/ui/game/taskbar/quickslot_button_board.sub",
        "world/taskbar/quick_board.png",
    ),
    DirectAssetSpec(
        "taskbar_hp_fill",
        "etc/ymir work/ui/pattern/hpgauge/01.tga",
        "world/taskbar/hp_fill.png",
    ),
    DirectAssetSpec(
        "taskbar_sp_fill",
        "etc/ymir work/ui/pattern/spgauge/01.tga",
        "world/taskbar/sp_fill.png",
    ),
    DirectAssetSpec(
        "taskbar_st_fill",
        "etc/ymir work/ui/pattern/stgauge/01.tga",
        "world/taskbar/st_fill.png",
    ),
    AssetSpec(
        "minimap_frame",
        "etc/ymir work/ui/minimap/minimap.sub",
        "world/minimap/frame.png",
    ),
    AssetSpec(
        "minimap_open",
        "etc/ymir work/ui/minimap/minimap_open_default.sub",
        "world/minimap/open.png",
    ),
    *tuple(
        AssetSpec(
            f"minimap_{asset_id}_{state}",
            f"etc/ymir work/ui/minimap/{resource}_{state}.sub",
            f"world/minimap/{asset_id}_{state}.png",
        )
        for asset_id, resource in (
            ("scale_up", "minimap_scaleup"),
            ("scale_down", "minimap_scaledown"),
            ("close", "minimap_close"),
            ("atlas", "atlas_open"),
        )
        for state in ("default", "over", "down")
    ),
    *tuple(
        DirectAssetSpec(
            f"vkey_{key_id}_{state_id}",
            f"locale_es/locale/es/ui/vkey/key_{key_id}{suffix}.tga",
            f"intro/vkey/{key_id}_{state_id}.png",
        )
        for key_id in ("at", "backspace", "enter", "shift", "space", "normal")
        for state_id, suffix in (("01", ""), ("02", "_over"), ("03", "_dn"))
    ),
    # ------------------------------------------------------------------
    # Ventana de inventario. Todos los recortes salen de game/windows/*.sub
    # (version 1.0 → etc/ymir work/ui/Windows.dds).
    # ------------------------------------------------------------------
    AssetSpec(
        # equipment_base.sub → Windows.dds (0,152,156,340) = 156×188.
        "inventory_equipment_base",
        "etc/ymir work/ui/game/windows/equipment_base.sub",
        "game/inventory/equipment_base.png",
    ),
    AssetSpec(
        # money_icon.sub → Windows.dds (313,135,329,151) = 16×16.
        "inventory_money_icon",
        "etc/ymir work/ui/game/windows/money_icon.sub",
        "game/inventory/money_icon.png",
    ),
    *tuple(
        AssetSpec(
            # tab_button_large_0X.sub → Windows.dds (78×19). Pestañas superiores
            # del inventario (equipo / bolsa / dragón, etc.).
            f"inventory_tab_large_{state}",
            f"etc/ymir work/ui/game/windows/tab_button_large_{state}.sub",
            f"game/inventory/tab_large_{state}.png",
        )
        for state in ("01", "02", "03")
    ),
    *tuple(
        AssetSpec(
            # tab_button_small_0X.sub → Windows.dds (32×19). Pestañas pequeñas de
            # sub-paginas de la bolsa.
            f"inventory_tab_small_{state}",
            f"etc/ymir work/ui/game/windows/tab_button_small_{state}.sub",
            f"game/inventory/tab_small_{state}.png",
        )
        for state in ("01", "02", "03")
    ),
    # ------------------------------------------------------------------
    # Fondo "board" de ventana (176×565 para el inventario) que el cliente
    # compone en runtime como un 9-slice desde ui/pattern/board_*.tga. No hay
    # un .sub con el rect final: se publican las 9 piezas canónicas (base +
    # 4 esquinas + 4 bordes) para reconstruirlo 1:1 en Godot.
    # ------------------------------------------------------------------
    DirectAssetSpec(
        "board_base",
        "etc/ymir work/ui/pattern/board_base.tga",
        "game/board/base.png",
    ),
    *tuple(
        DirectAssetSpec(
            f"board_corner_{corner}",
            f"etc/ymir work/ui/pattern/board_corner_{corner}.tga",
            f"game/board/corner_{corner}.png",
        )
        for corner in ("lefttop", "righttop", "leftbottom", "rightbottom")
    ),
    *tuple(
        DirectAssetSpec(
            f"board_line_{side}",
            f"etc/ymir work/ui/pattern/board_line_{side}.tga",
            f"game/board/line_{side}.png",
        )
        for side in ("top", "bottom", "left", "right")
    ),
    # ------------------------------------------------------------------
    # Ventana de personaje. Recortes de game/windows/*.sub (v1.0 → Windows.dds)
    # salvo las etiquetas/pestañas localizadas, que son v2.0 y salen del
    # windows.dds de locale_es (junto al propio .sub).
    # ------------------------------------------------------------------
    AssetSpec(
        # box_face.sub → Windows.dds (227,0,280,53) = 53×53. Marco del retrato.
        "character_box_face",
        "etc/ymir work/ui/game/windows/box_face.sub",
        "game/character/box_face.png",
    ),
    *tuple(
        AssetSpec(
            # face_<clase>.sub → Windows.dds (43×43). Retrato por clase.
            f"character_face_{clazz}",
            f"etc/ymir work/ui/game/windows/face_{clazz}.sub",
            f"game/character/face_{clazz}.png",
        )
        for clazz in ("warrior", "assassin", "sura", "shaman")
    ),
    AssetSpec(
        # skill_board.sub → Windows.dds (0,0,227,152) = 227×152. Panel de skills.
        "character_skill_board",
        "etc/ymir work/ui/game/windows/skill_board.sub",
        "game/character/skill_board.png",
    ),
    *tuple(
        AssetSpec(
            # skill_tab_button_0X.sub → Windows.dds (43×16). Pestañas de skills.
            f"character_skill_tab_{state}",
            f"etc/ymir work/ui/game/windows/skill_tab_button_{state}.sub",
            f"game/character/skill_tab_{state}.png",
        )
        for state in ("01", "02", "03")
    ),
    *tuple(
        AssetSpec(
            # btn_plus_<estado>.sub → Windows.dds (13×13). Subir un punto de stat.
            f"character_btn_plus_{state}",
            f"etc/ymir work/ui/game/windows/btn_plus_{state}.sub",
            f"game/character/btn_plus_{state}.png",
        )
        for state in ("up", "over", "down")
    ),
    *tuple(
        AssetSpec(
            # btn_minus_<estado>.sub → Windows.dds (13×13). Bajar un punto de stat.
            f"character_btn_minus_{state}",
            f"etc/ymir work/ui/game/windows/btn_minus_{state}.sub",
            f"game/character/btn_minus_{state}.png",
        )
        for state in ("up", "over", "down")
    ),
    *tuple(
        AssetSpec(
            # locale_es .../windows/label_<x>.sub (v2.0) → windows.dds localizado.
            # Etiquetas de texto pre-renderizadas de la ventana de personaje.
            f"character_label_{label}",
            f"locale_es/locale/es/ui/windows/label_{label}.sub",
            f"game/character/label_{label}.png",
        )
        for label in ("level", "cur_exp", "last_exp", "std", "ext", "uppt")
    ),
    *tuple(
        AssetSpec(
            # locale_es .../windows/tab_N.sub (v2.0) → windows.dds localizado.
            # Pestañas del TabControl de personaje (253×37 cada estado).
            f"character_tab_{index}",
            f"locale_es/locale/es/ui/windows/tab_{index}.sub",
            f"game/character/tab_{index}.png",
        )
        for index in ("1", "2", "3", "4")
    ),
    # ------------------------------------------------------------------
    # Pantalla de carga. intro/loading/*.sub (v1.0 → IntroLoading.dds).
    # ------------------------------------------------------------------
    *tuple(
        AssetSpec(
            # NN.sub → IntroLoading.dds (70×74). 24 fotogramas del gauge animado.
            f"loading_frame_{frame:02d}",
            f"etc/ymir work/ui/intro/loading/{frame:02d}.sub",
            f"intro/loading/frame_{frame:02d}.png",
        )
        for frame in range(24)
    ),
    AssetSpec(
        # gauge_empty.sub → IntroLoading.dds (0,0,336,30) = 336×30.
        "loading_gauge_empty",
        "etc/ymir work/ui/intro/loading/gauge_empty.sub",
        "intro/loading/gauge_empty.png",
    ),
    AssetSpec(
        # gauge_full.sub → IntroLoading.dds (0,30,336,60) = 336×30.
        "loading_gauge_full",
        "etc/ymir work/ui/intro/loading/gauge_full.sub",
        "intro/loading/gauge_full.png",
    ),
    # ------------------------------------------------------------------
    # Cinturón de acceso rápido. Texturas completas .tga del overlay del parche
    # w21 (metin2_patch_w21_etc); no hay .sub, se publican como directas.
    # ------------------------------------------------------------------
    DirectAssetSpec(
        "belt_bg",
        "metin2_patch_w21_etc/ymir work/ui/game/belt_inventory/bg.tga",
        "game/belt/bg.png",
    ),
    *tuple(
        DirectAssetSpec(
            f"belt_expand_{state}",
            f"metin2_patch_w21_etc/ymir work/ui/game/belt_inventory/btn_expand_{state}.tga",
            f"game/belt/expand_{state}.png",
        )
        for state in ("normal", "over", "down", "disabled")
    ),
    *tuple(
        DirectAssetSpec(
            f"belt_minimize_{state}",
            f"metin2_patch_w21_etc/ymir work/ui/game/belt_inventory/btn_minimize_{state}.tga",
            f"game/belt/minimize_{state}.png",
        )
        for state in ("normal", "over", "down", "disabled")
    ),
    *tuple(
        DirectAssetSpec(
            f"belt_slot_{state}",
            f"metin2_patch_w21_etc/ymir work/ui/game/belt_inventory/slot_{state}.tga",
            f"game/belt/slot_{state}.png",
        )
        for state in ("normal", "disabled")
    ),
    # ------------------------------------------------------------------
    # Iconos de item. Un .tga completo por vnum bajo icon/icon/item/<vnum>.tga
    # (no son recortes de un sheet), así que se publican como directos igual que
    # el cinturón. El fichero usa el vnum con relleno a 5 dígitos salvo cuando ya
    # tiene 5 o más cifras. El inventario los busca por id `item_icon_<vnum>`.
    #   item_icon_10    ← icon/icon/item/00010.tga (ITEM_SWORD_PLUS_0, 32×64).
    #   item_icon_27001 ← icon/icon/item/27001.tga (ITEM_RED_POTION_SMALL, 32×32).
    # Además de la espada y la poción roja pequeña, se publican las pociones roja
    # (M/G) y azul (M/G) y los materiales de loot de los mobs de campo. Todos sus
    # .tga ya son de 5 dígitos, así que no llevan relleno. Cada icono es 32×32.
    # ------------------------------------------------------------------
    DirectAssetSpec(
        "item_icon_10",
        "icon/icon/item/00010.tga",
        "game/item/icon_10.png",
    ),
    *(
        DirectAssetSpec(
            f"item_icon_{vnum}",
            f"icon/icon/item/{vnum}.tga",
            f"game/item/icon_{vnum}.png",
        )
        # 27001 poción roja (P), 27002 (M), 27003 (G); 27005 azul (M), 27006 (G);
        # 30028 garra de lobo, 30004 diente de jabalí, 30010 vesícula de oso,
        # 30038 piel de tigre.
        for vnum in (
            27001, 27002, 27003, 27005, 27006,
            30028, 30004, 30010, 30038,
        )
    ),
    # ------------------------------------------------------------------
    # Cursores del juego. cursor/*.sub (v1.0 → etc/ymir work/ui/Cursor.dds, un
    # atlas 256×64 con alpha). El cliente 0.4.1 los registra en
    # CPythonApplication::CreateCursors() y los conmuta con app.SetCursorNum:
    # CURSOR_SHAPE_NORMAL (puntero, cursor.sub) y CURSOR_SHAPE_CAMERA_ROTATE
    # (icono de giro, cursor_camera_rotate.sub). El giro se activa al orbitar la
    # cámara con el botón derecho (PythonPlayerInputMouse.cpp
    # NEW_SetMouseCameraState: SetCursorNum(CAMERA_ROTATE) en MBS_PRESS y
    # SetCursorNum(NORMAL) al soltar). Cada recorte es 32×32 RGBA. Se publican
    # como opcionales: si el asset falta, el cliente no cambia el cursor.
    AssetSpec(
        # cursor.sub → Cursor.dds (0,0,32,32). Puntero por defecto del juego.
        "cursor_normal",
        "etc/ymir work/ui/cursor/cursor.sub",
        "game/cursor/normal.png",
    ),
    AssetSpec(
        # cursor_camera_rotate.sub → Cursor.dds (96,0,128,32). Icono de giro que
        # aparece mientras se orbita la cámara con el botón derecho.
        "cursor_camera",
        "etc/ymir work/ui/cursor/cursor_camera_rotate.sub",
        "game/cursor/camera.png",
    ),
)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _safe_relative_path(value: str, label: str) -> PurePosixPath:
    if not isinstance(value, str) or not value.strip() or "\x00" in value:
        raise AssetPreparationError(f"{label} vacío o inválido")
    normalized = value.strip().replace("\\", "/")
    if normalized.startswith("/") or re.match(r"^[A-Za-z]:", normalized):
        raise AssetPreparationError(f"{label} debe ser relativo: {value!r}")
    path = PurePosixPath(normalized)
    if any(part in {"", ".", ".."} for part in path.parts):
        raise AssetPreparationError(f"{label} contiene traversal: {value!r}")
    return path


def resolve_case_insensitive(root: Path, relative: str) -> Path:
    """Prefiere spelling exacto; si no existe, resuelve case-insensitive único."""

    safe_path = _safe_relative_path(relative, "Ruta de recurso")
    try:
        root_resolved = root.resolve(strict=True)
    except OSError as exc:
        raise AssetPreparationError(f"Raíz de recursos inexistente: {root}") from exc
    if not root_resolved.is_dir() or root_resolved.is_symlink():
        raise AssetPreparationError(f"Raíz de recursos no segura: {root}")

    current = root_resolved
    for component in safe_path.parts:
        exact = current / component
        if exact.exists() or exact.is_symlink():
            matches = [exact]
        else:
            try:
                matches = [
                    candidate
                    for candidate in current.iterdir()
                    if candidate.name.casefold() == component.casefold()
                ]
            except OSError as exc:
                raise AssetPreparationError(f"No se pudo inspeccionar {current}") from exc
        if len(matches) != 1:
            reason = "no encontrado" if not matches else "ambiguo por mayúsculas/minúsculas"
            raise AssetPreparationError(
                f"Recurso {reason}: {relative!r} bajo {root_resolved}"
            )
        selected = matches[0]
        if selected.is_symlink():
            raise AssetPreparationError(f"No se permiten symlinks en recursos: {selected}")
        current = selected

    try:
        current.resolve(strict=True).relative_to(root_resolved)
    except (OSError, ValueError) as exc:
        raise AssetPreparationError(f"Recurso fuera de su raíz: {relative!r}") from exc
    return current


def parse_sub_image_bytes(data: bytes, source: str = "<memoria>") -> SubImage:
    if not data or len(data) > MAX_SUB_BYTES or b"\x00" in data:
        raise AssetPreparationError(f"Descriptor .sub vacío, enorme o binario: {source}")
    try:
        text = data.decode("utf-8-sig", errors="strict")
    except UnicodeDecodeError as exc:
        raise AssetPreparationError(f"Descriptor .sub no es UTF-8/ASCII: {source}") from exc

    fields: dict[str, str] = {}
    for line_number, raw_line in enumerate(text.splitlines(), 1):
        line = raw_line.strip()
        if not line:
            continue
        parts = line.split(maxsplit=1)
        if len(parts) != 2:
            raise AssetPreparationError(f"Línea .sub inválida {source}:{line_number}")
        key, value = parts[0].casefold(), parts[1].strip()
        if key not in SUB_FIELDS:
            raise AssetPreparationError(f"Campo .sub desconocido {key!r} en {source}")
        if key in fields:
            raise AssetPreparationError(f"Campo .sub duplicado {key!r} en {source}")
        fields[key] = value

    missing = SUB_FIELDS.difference(fields)
    if missing:
        raise AssetPreparationError(
            f"Descriptor .sub incompleto {source}: faltan {sorted(missing)}"
        )
    if fields["title"].casefold() != "subimage":
        raise AssetPreparationError(f"Título .sub no soportado en {source}")
    version = fields["version"]
    if version not in {"1.0", "2.0"}:
        raise AssetPreparationError(f"Versión .sub no soportada {version!r} en {source}")
    image_match = re.fullmatch(r'"([^"\r\n]+)"', fields["image"])
    if image_match is None:
        raise AssetPreparationError(f"Referencia image no acotada en {source}")
    image_reference = image_match.group(1)
    _safe_relative_path(image_reference, "Referencia image")

    coordinates: dict[str, int] = {}
    for key in ("left", "top", "right", "bottom"):
        if re.fullmatch(r"[0-9]+", fields[key]) is None:
            raise AssetPreparationError(f"Coordenada {key} inválida en {source}")
        value = int(fields[key])
        if value > MAX_COORDINATE:
            raise AssetPreparationError(f"Coordenada {key} fuera de rango en {source}")
        coordinates[key] = value
    if (
        coordinates["right"] <= coordinates["left"]
        or coordinates["bottom"] <= coordinates["top"]
    ):
        raise AssetPreparationError(f"Rectángulo .sub vacío o invertido en {source}")

    return SubImage(version=version, image_reference=image_reference, **coordinates)


def parse_sub_image(path: Path) -> SubImage:
    try:
        data = path.read_bytes()
    except OSError as exc:
        raise AssetPreparationError(f"No se pudo leer descriptor .sub: {path}") from exc
    return parse_sub_image_bytes(data, path.as_posix())


def resolve_sub_image_source(pack_root: Path, sub_path: Path, descriptor: SubImage) -> Path:
    if descriptor.version == "2.0":
        return resolve_case_insensitive(sub_path.parent, descriptor.image_reference)
    # CGraphicSubImage::m_SearchPath en el cliente 0.4.1:
    # D:/Ymir Work/UI/. Los packs extraídos lo sitúan bajo el overlay etc.
    v1_ui_root = resolve_case_insensitive(pack_root, "etc/ymir work/ui")
    if not v1_ui_root.is_dir():
        raise AssetPreparationError("La raíz virtual v1 ymir work/ui no es un directorio")
    return resolve_case_insensitive(v1_ui_root, descriptor.image_reference)


def _resource_name(pack_root: Path, path: Path) -> str:
    try:
        return path.resolve(strict=True).relative_to(pack_root.resolve(strict=True)).as_posix()
    except (OSError, ValueError) as exc:
        raise AssetPreparationError(f"Recurso fuera de bin/pack: {path}") from exc


def _validate_catalog(catalog: Sequence[CatalogSpec]) -> None:
    if not catalog:
        raise AssetPreparationError("El catálogo UI está vacío")
    ids: set[str] = set()
    outputs: set[str] = set()
    for spec in catalog:
        if not re.fullmatch(r"[a-z0-9_]+", spec.asset_id) or spec.asset_id in ids:
            raise AssetPreparationError(f"ID de asset inválido o duplicado: {spec.asset_id!r}")
        ids.add(spec.asset_id)
        if isinstance(spec, AssetSpec):
            _safe_relative_path(spec.sub_resource, "Descriptor del catálogo")
        elif isinstance(spec, DirectAssetSpec):
            image = _safe_relative_path(spec.image_resource, "Imagen del catálogo")
            if image.suffix.casefold() not in {".bmp", ".dds", ".jpeg", ".jpg", ".png", ".tga"}:
                raise AssetPreparationError(
                    f"Formato directo no permitido: {spec.image_resource}"
                )
        else:  # pragma: no cover - defensa para consumidores externos.
            raise AssetPreparationError(f"Tipo de asset no soportado: {type(spec)!r}")
        output = _safe_relative_path(spec.output, "Salida del catálogo")
        if output.suffix.casefold() != ".png":
            raise AssetPreparationError(f"La salida debe ser PNG: {spec.output}")
        folded = output.as_posix().casefold()
        if folded in outputs:
            raise AssetPreparationError(f"Salida duplicada: {spec.output}")
        outputs.add(folded)


def _inspect_source_image(
    path: Path,
    descriptor: SubImage | None = None,
) -> tuple[str, tuple[int, int]]:
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(path) as image:
                image.load()
                image_format = str(image.format or "").upper()
                size = image.size
    except (OSError, UnidentifiedImageError, Image.DecompressionBombError, Image.DecompressionBombWarning) as exc:
        raise AssetPreparationError(f"Imagen fuente ilegible o insegura: {path}") from exc
    if image_format not in SUPPORTED_IMAGE_FORMATS:
        raise AssetPreparationError(f"Formato de imagen no soportado {image_format!r}: {path}")
    if (
        size[0] <= 0
        or size[1] <= 0
        or size[0] > MAX_IMAGE_SIDE
        or size[1] > MAX_IMAGE_SIDE
    ):
        raise AssetPreparationError(f"Dimensiones de imagen fuera de rango {size}: {path}")
    if descriptor is not None and (
        descriptor.right > size[0] or descriptor.bottom > size[1]
    ):
        raise AssetPreparationError(
            f"Recorte {descriptor.crop_box} excede imagen {size}: {path}"
        )
    return image_format, size


def _write_cropped_png(source: Path, descriptor: SubImage, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(source) as image:
                image.load()
                cropped = image.crop(descriptor.crop_box).convert("RGBA")
                # Nueva imagen sin metadata heredada del DDS/JPEG original.
                clean = Image.frombytes("RGBA", cropped.size, cropped.tobytes())
                clean.save(
                    destination,
                    format="PNG",
                    optimize=False,
                    compress_level=9,
                )
    except (OSError, UnidentifiedImageError, Image.DecompressionBombError, Image.DecompressionBombWarning) as exc:
        raise AssetPreparationError(f"No se pudo convertir imagen fuente: {source}") from exc


def _write_full_png(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(source) as image:
                image.load()
                converted = image.convert("RGBA")
                clean = Image.frombytes("RGBA", converted.size, converted.tobytes())
                clean.save(destination, format="PNG", optimize=False, compress_level=9)
    except (
        OSError,
        UnidentifiedImageError,
        Image.DecompressionBombError,
        Image.DecompressionBombWarning,
    ) as exc:
        raise AssetPreparationError(f"No se pudo convertir imagen fuente: {source}") from exc


def _preflight_assets(
    pack_root: Path,
    catalog: Sequence[CatalogSpec],
) -> list[dict[str, Any]]:
    prepared: list[dict[str, Any]] = []
    for spec in catalog:
        if isinstance(spec, DirectAssetSpec):
            image_path = resolve_case_insensitive(pack_root, spec.image_resource)
            if not image_path.is_file():
                raise AssetPreparationError(f"Imagen fuente no es un archivo: {image_path}")
            image_format, source_size = _inspect_source_image(image_path)
            prepared.append(
                {
                    "spec": spec,
                    "kind": "direct",
                    "image_path": image_path,
                    "image_format": image_format,
                    "source_size": source_size,
                }
            )
            continue
        sub_path = resolve_case_insensitive(pack_root, spec.sub_resource)
        if not sub_path.is_file():
            raise AssetPreparationError(f"Descriptor no es un archivo: {sub_path}")
        descriptor = parse_sub_image(sub_path)
        image_path = resolve_sub_image_source(pack_root, sub_path, descriptor)
        if not image_path.is_file():
            raise AssetPreparationError(f"Imagen fuente no es un archivo: {image_path}")
        image_format, source_size = _inspect_source_image(image_path, descriptor)
        prepared.append(
            {
                "spec": spec,
                "kind": "sub",
                "descriptor": descriptor,
                "sub_path": sub_path,
                "image_path": image_path,
                "image_format": image_format,
                "source_size": source_size,
            }
        )
    return prepared


def _validate_existing_output(output_root: Path, expected_outputs: set[str]) -> None:
    if output_root.is_symlink() or not output_root.is_dir():
        raise AssetPreparationError(f"Salida existente no es un directorio seguro: {output_root}")
    manifest_path = output_root / "manifest.json"
    if not manifest_path.is_file() or manifest_path.is_symlink():
        raise AssetPreparationError(
            f"Se rechaza sobrescribir una salida no gestionada: {output_root}"
        )
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise AssetPreparationError(f"Manifest existente inválido: {manifest_path}") from exc
    if manifest.get("schema_version") != SCHEMA_VERSION or manifest.get("tool") != TOOL_NAME:
        raise AssetPreparationError(f"Manifest existente pertenece a otra herramienta: {manifest_path}")

    assets = manifest.get("assets")
    if not isinstance(assets, list):
        raise AssetPreparationError(f"Manifest existente carece de assets: {manifest_path}")
    declared: dict[str, str] = {}
    folded_outputs: set[str] = set()
    for item in assets:
        if not isinstance(item, dict):
            raise AssetPreparationError(f"Entrada de manifest existente inválida: {manifest_path}")
        output = item.get("output")
        digest = item.get("output_sha256")
        if not isinstance(output, str) or not isinstance(digest, str):
            raise AssetPreparationError(f"Hash de salida ausente en {manifest_path}")
        safe_output = _safe_relative_path(output, "Salida del manifest").as_posix()
        folded_output = safe_output.casefold()
        if (
            safe_output == "manifest.json"
            or safe_output in declared
            or folded_output in folded_outputs
            or re.fullmatch(r"[0-9a-f]{64}", digest) is None
        ):
            raise AssetPreparationError(f"Salida duplicada o hash inválido en {manifest_path}")
        declared[safe_output] = digest
        folded_outputs.add(folded_output)

    actual_files: set[str] = set()
    for path in output_root.rglob("*"):
        if path.is_symlink():
            raise AssetPreparationError(f"Symlink inesperado en salida gestionada: {path}")
        if path.is_file():
            actual_files.add(path.relative_to(output_root).as_posix())
    if actual_files != set(declared).union({"manifest.json"}):
        raise AssetPreparationError(f"Contenido no declarado en salida gestionada: {output_root}")
    for relative, expected_hash in declared.items():
        if sha256_file(output_root / relative) != expected_hash:
            raise AssetPreparationError(f"Salida gestionada modificada: {output_root / relative}")


def _publish_staging(staging: Path, output_root: Path, expected_outputs: set[str]) -> None:
    if output_root.exists():
        _validate_existing_output(output_root, expected_outputs)
        backup = output_root.parent / f".{output_root.name}.previous-{os.getpid()}"
        if backup.exists():
            raise AssetPreparationError(f"Backup de publicación ya existe: {backup}")
        os.replace(output_root, backup)
        try:
            os.replace(staging, output_root)
        except BaseException:
            os.replace(backup, output_root)
            raise
        shutil.rmtree(backup)
    else:
        os.replace(staging, output_root)


def prepare_assets(
    pack_root: Path,
    output_root: Path,
    *,
    catalog: Sequence[CatalogSpec] = CANONICAL_ASSETS,
    client_commit: str,
    config_sha256: str,
) -> dict[str, Any]:
    """Prevalida todo, genera en staging y publica el conjunto completo."""

    _validate_catalog(catalog)
    pack_root = pack_root.resolve(strict=True)
    if not pack_root.is_dir() or pack_root.is_symlink():
        raise AssetPreparationError(f"bin/pack no es un directorio seguro: {pack_root}")
    if output_root.is_symlink():
        raise AssetPreparationError(f"La salida UI no puede ser un symlink: {output_root}")
    output_root = output_root.resolve()
    try:
        output_root.relative_to(pack_root)
    except ValueError:
        pass
    else:
        raise AssetPreparationError("La salida UI no puede estar dentro de las fuentes")

    prepared = _preflight_assets(pack_root, catalog)
    output_root.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output_root.name}.staging-", dir=output_root.parent))
    try:
        manifest_assets: list[dict[str, Any]] = []
        for item in prepared:
            spec: CatalogSpec = item["spec"]
            destination = staging / spec.output
            if item["kind"] == "sub":
                descriptor: SubImage = item["descriptor"]
                _write_cropped_png(item["image_path"], descriptor, destination)
                record = {
                    "id": spec.asset_id,
                    "sub_resource": _resource_name(pack_root, item["sub_path"]),
                    "sub_sha256": sha256_file(item["sub_path"]),
                    "sub_version": descriptor.version,
                    "image_reference": descriptor.image_reference,
                    "image_resource": _resource_name(pack_root, item["image_path"]),
                    "image_format": item["image_format"],
                    "image_sha256": sha256_file(item["image_path"]),
                    "source_size": list(item["source_size"]),
                    "crop": {
                        "left": descriptor.left,
                        "top": descriptor.top,
                        "right": descriptor.right,
                        "bottom": descriptor.bottom,
                        "width": descriptor.size[0],
                        "height": descriptor.size[1],
                    },
                    "output": spec.output,
                    "output_mode": "RGBA",
                    "output_size": list(descriptor.size),
                }
            else:
                _write_full_png(item["image_path"], destination)
                record = {
                    "id": spec.asset_id,
                    "direct_resource": _resource_name(pack_root, item["image_path"]),
                    "image_format": item["image_format"],
                    "image_sha256": sha256_file(item["image_path"]),
                    "source_size": list(item["source_size"]),
                    "output": spec.output,
                    "output_mode": "RGBA",
                    "output_size": list(item["source_size"]),
                }
            record["output_sha256"] = sha256_file(destination)
            manifest_assets.append(record)
        manifest: dict[str, Any] = {
            "schema_version": SCHEMA_VERSION,
            "tool": TOOL_NAME,
            "locale": LOCALE,
            "client_commit": client_commit,
            "source_layout_sha256": config_sha256,
            "pillow_version": PILLOW_VERSION,
            "png_encoding": {"mode": "RGBA", "compress_level": 9, "optimize": False},
            "assets": manifest_assets,
        }
        (staging / "manifest.json").write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
            newline="\n",
        )
        _publish_staging(staging, output_root, {spec.output for spec in catalog})
        return manifest
    except BaseException:
        if staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
        raise


def default_config_path(project_root: Path) -> Path:
    local = project_root / "config" / "source-layout.local.json"
    return local if local.is_file() else project_root / "config" / "source-layout.example.json"


def load_source_layout(path: Path) -> tuple[dict[str, Any], str]:
    try:
        data = path.read_bytes()
        config = json.loads(data.decode("utf-8", errors="strict"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise AssetPreparationError(f"Config source-layout inválida: {path}") from exc
    if not isinstance(config, dict) or not isinstance(config.get("client_root"), str):
        raise AssetPreparationError(f"Config sin client_root: {path}")
    expected = config.get("expected")
    commit = expected.get("client_commit") if isinstance(expected, dict) else None
    if not isinstance(commit, str) or CLIENT_COMMIT_RE.fullmatch(commit) is None:
        raise AssetPreparationError(f"Config sin expected.client_commit canónico: {path}")
    return config, hashlib.sha256(data).hexdigest()


def git_head(repository: Path) -> str:
    try:
        result = subprocess.run(
            ["git", "-C", str(repository), "rev-parse", "HEAD"],
            check=True,
            capture_output=True,
            text=True,
        )
    except (OSError, subprocess.CalledProcessError) as exc:
        raise AssetPreparationError(f"client_root no es un repositorio Git legible: {repository}") from exc
    head = result.stdout.strip().casefold()
    if CLIENT_COMMIT_RE.fullmatch(head) is None:
        raise AssetPreparationError(f"HEAD Git inválido en client_root: {repository}")
    return head


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=default_config_path(project_root))
    parser.add_argument("--output-root", type=Path, default=project_root / "generated" / "ui")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    project_root = Path(__file__).resolve().parents[1]
    generated_root = project_root / "generated"
    canonical_output = generated_root / "ui"
    output_root = Path(os.path.abspath(args.output_root.expanduser()))
    if output_root != canonical_output:
        raise AssetPreparationError(
            f"La salida está cerrada a generated/ui para no versionar propietarios: {output_root}"
        )
    if generated_root.is_symlink() or output_root.is_symlink():
        raise AssetPreparationError("generated/ui no puede contener symlinks de directorio")

    config_path = args.config.expanduser().resolve(strict=True)
    config, config_hash = load_source_layout(config_path)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    expected_commit = str(config["expected"]["client_commit"]).casefold()
    actual_commit = git_head(client_root)
    if actual_commit != expected_commit:
        raise AssetPreparationError(
            f"client_root no está en el commit esperado: {actual_commit} != {expected_commit}"
        )
    pack_root = resolve_case_insensitive(client_root, "bin/pack")
    manifest = prepare_assets(
        pack_root,
        output_root,
        client_commit=actual_commit,
        config_sha256=config_hash,
    )
    print(
        "METIN2_LEGACY_UI_READY "
        f"locale={LOCALE} assets={len(manifest['assets'])} root={output_root}"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AssetPreparationError as exc:
        raise SystemExit(f"METIN2_LEGACY_UI_ERROR: {exc}") from exc
