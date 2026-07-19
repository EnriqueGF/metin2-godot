#!/usr/bin/env python3
"""Prepara el audio canónico del alpha (BGM por mapa + efectos) como copias verificadas.

Los originales siguen fuera del repositorio. La herramienta copia bit a bit los
``.mp3``/``.wav`` elegidos (Godot los carga nativamente, sin recomprimir) y
publica únicamente en ``generated/audio``, que está ignorado por Git, junto a un
``manifest.json`` con hashes sha256 de origen y salida.

Evidencia del mapeo BGM→mapa (stack 0.4.1, cliente + servidor):
- La música de campo por mapa la ENVÍA el servidor: ``server/gamefiles/data/settings.lua``
  llama ``add_bgm_info(mapIndex, archivo, vol)`` y el cliente la reproduce en
  ``root/game.py:206-208`` con ``net.GetFieldMusicFileName()`` (paquete del servidor
  ``HEADER_GC_MAIN_CHARACTER3_BGM`` -> ``PythonNetworkStreamPhaseLoading.cpp:249``).
  Sólo si el servidor no envía nada cae al tema por defecto
  ``fieldMusic = METIN2THEMA = "M2BG.mp3"`` (game.py:210) — que NO es el caso de las
  ciudades.
- CITY1 (metin2_map_a1/b1/c1 = índices 1/21/41) => ``enter_the_east.mp3``
  (settings.lua:121-123). CITY2 (metin2_map_a3/b3/c3 = índices 3/23/43) =>
  ``back_to_back.mp3`` (settings.lua:124-126).
- Pantalla de LOGIN => ``login_window.mp3`` (``root/musicinfo.py:3`` loginMusic +
  ``root/intrologin.py:238`` snd.FadeInMusic). SELECT/CREATE => ``characterselect.mp3``
  (``musicinfo.py:4-5`` createMusic=selectMusic; introselect.py:163, introcreate.py:264).
- El BGM canónico se copia desde ``bin/BGM`` (directorio suelto y COMPLETO, superset
  de bgm.zip); el overlay ``bin/pack/BGM/bgm`` sólo trae un subconjunto extraído y no
  contiene las pistas de ciudad.

Evidencia del swing de ataque del guerrero (cliente 0.4.1):
- El sonido audible al atacar sale del ``.mss`` de la motion de ataque del MODO de
  arma activo (no del ítem). Desarmado (modo ``general``) hay 2 motions de ataque
  (``PC/ymir work/pc/warrior/general/attack{,_1}.msa``) que suenan ``hand_1``/``hand_2``;
  con espada a una mano (modo ``onehand_sword``) hay 3 motions
  (``attack{,_1,_2}.msa``) que suenan ``w_1h_c_1``/``w_1h_c_2``/``w_1h_c_3``. El cliente
  elige una motion al azar por golpe (GetRandomMotionKey) y suena una sola vez.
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
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import Any, Iterable, Sequence

from audit_sources import (
    build_virtual_resource_index,
    find_child_casefold,
    load_config,
    normalize_resource_reference,
)


TOOL_NAME = "prepare_alpha_audio.py"
SCHEMA_VERSION = 1
CATEGORIES = ("bgm", "ui", "sfx")
AUDIO_EXTENSIONS = frozenset({".mp3", ".wav"})
MAX_AUDIO_BYTES = 32 * 1024 * 1024
MAX_ASSETS = 48
CLIENT_COMMIT_RE = re.compile(r"[0-9a-f]{40}")

# Ids de mapa del alpha (godot/shared/domain/city_map_rules.gd).
CITY_MAP_NAMES: dict[int, str] = {
    1: "metin2_map_a1",
    3: "metin2_map_a3",
    21: "metin2_map_b1",
    23: "metin2_map_b3",
    41: "metin2_map_c1",
    43: "metin2_map_c3",
}


class AudioPreparationError(RuntimeError):
    """Error validado que debe detener la preparación sin publicar parciales."""


@dataclass(frozen=True)
class AudioAssetSpec:
    """Un audio canónico referenciado por su ruta virtual dentro de bin/pack."""

    asset_id: str
    category: str
    resource: str
    map_ids: tuple[int, ...] = ()
    role: str = ""
    evidence: str = ""


# BGM de ciudad por índice de mapa del servidor (server/gamefiles/data/settings.lua).
# Las tres ciudades de inicio (v1) comparten un tema; las tres del segundo nivel (v3),
# otro. El servidor las envía por mapa; M2BG.mp3 es sólo el fallback cuando no manda
# nada, así que aquí NO se usa para ninguna ciudad.
CITY1_MAP_IDS = (1, 21, 41)  # metin2_map_a1/b1/c1
CITY2_MAP_IDS = (3, 23, 43)  # metin2_map_a3/b3/c3

CANONICAL_AUDIO_ASSETS: tuple[AudioAssetSpec, ...] = (
    AudioAssetSpec(
        "bgm_city1",
        "bgm",
        "bgm/enter_the_east.mp3",
        map_ids=CITY1_MAP_IDS,
        role="field",
        evidence='server/gamefiles/data/settings.lua:121-123 add_bgm_info(1/21/41 = metin2_map_a1/b1/c1, "enter_the_east.mp3")',
    ),
    AudioAssetSpec(
        "bgm_city2",
        "bgm",
        "bgm/back_to_back.mp3",
        map_ids=CITY2_MAP_IDS,
        role="field",
        evidence='server/gamefiles/data/settings.lua:124-126 add_bgm_info(3/23/43 = metin2_map_a3/b3/c3, "back_to_back.mp3")',
    ),
    AudioAssetSpec(
        "bgm_intro_login",
        "bgm",
        "bgm/login_window.mp3",
        role="intro_login",
        evidence='root/musicinfo.py:3 loginMusic="login_window.mp3"; root/intrologin.py:238 snd.FadeInMusic("BGM/"+loginMusic)',
    ),
    AudioAssetSpec(
        "bgm_intro_select",
        "bgm",
        "bgm/characterselect.mp3",
        role="intro_select",
        evidence='root/musicinfo.py:4-5 createMusic=selectMusic="characterselect.mp3"; introselect.py:163, introcreate.py:264',
    ),
    AudioAssetSpec(
        "ui_click",
        "ui",
        "sound/ui/click.wav",
        evidence="sound/ui/click.wav es el clic estándar de botones del cliente",
    ),
    AudioAssetSpec(
        "ui_window_open",
        "ui",
        "sound/ui/window_open.wav",
        evidence="sound/ui/window_open.wav suena al abrir ventanas de la UI",
    ),
    AudioAssetSpec(
        "ui_window_close",
        "ui",
        "sound/ui/window_close.wav",
        evidence="sound/ui/window_close.wav suena al cerrar ventanas de la UI",
    ),
    # Comer poción / usar consumible por defecto. El cliente registra el sonido de
    # "usar" por tipo de ítem; la poción usa eat_potion.wav.
    AudioAssetSpec(
        "ui_eat_potion",
        "ui",
        "sound/ui/eat_potion.wav",
        evidence='root/playersettingmodule.py:326 item.SetUseSoundFileName(item.USESOUND_POTION, "sound/ui/eat_potion.wav")',
    ),
    # Recoger / soltar YANG (dinero). money.wav suena al arrastrar o soltar dinero.
    AudioAssetSpec(
        "ui_money",
        "ui",
        "sound/ui/money.wav",
        evidence='root/game.py:1393 snd.PlaySound("sound/ui/money.wav"); también root/uiinventory.py:498/619/670 al mover/recoger yang',
    ),
    # Recoger / mover un ítem al inventario. pick.wav es el "coger ítem" estándar.
    AudioAssetSpec(
        "ui_pick",
        "ui",
        "sound/ui/pick.wav",
        evidence='root/uiinventory.py:739 snd.PlaySound("sound/ui/pick.wav") al coger/mover un ítem',
    ),
    # Soltar un ítem al suelo. drop.wav es el sonido por defecto de "usar" y "soltar".
    AudioAssetSpec(
        "ui_drop",
        "ui",
        "sound/ui/drop.wav",
        evidence='root/playersettingmodule.py:321/329 item.Set{Use,Drop}SoundFileName(...DEFAULT, "sound/ui/drop.wav")',
    ),
    # Subir de nivel. El cliente registra el EFECTO EFFECT_LEVELUP (level_up.mse); su
    # banda sonora (level_up.mss) reproduce un único wav: levelup1_1.wav.
    AudioAssetSpec(
        "sfx_levelup",
        "sfx",
        "sound/effect/etc/levelup_1/levelup1_1.wav",
        evidence='root/playersettingmodule.py:345 RegisterEffect(EFFECT_LEVELUP, "ymir work/effect/etc/levelup_1/level_up.mse"); sound_m/sound/effect/etc/levelup_1/level_up.mss SoundData00 "sound/effect/etc/levelup_1/levelup1_1.wav"',
    ),
    # Voces de DAÑO del JUGADOR (guerrero, modo "general" = desarmado). El guerrero
    # registra 4 motions de recibir daño desarmado (general/damage{,_1,_2,_3}.msa) y
    # cada una reproduce en su .mss una voz distinta (damage_1..4). Como el ataque,
    # la motion se elige al azar por golpe (GetRandomMotionKey) y suena una vez.
    AudioAssetSpec(
        "sfx_player_damage_1",
        "sfx",
        "sound/pc/warrior/voice/damage_1.wav",
        evidence='sound_m/sound/pc/warrior/general/damage.mss SoundData00 "sound/pc/warrior/voice/damage_1.wav" (guerrero, modo general)',
    ),
    AudioAssetSpec(
        "sfx_player_damage_2",
        "sfx",
        "sound/pc/warrior/voice/damage_2.wav",
        evidence='sound_m/sound/pc/warrior/general/damage_1.mss SoundData00 "sound/pc/warrior/voice/damage_2.wav" (guerrero, modo general)',
    ),
    AudioAssetSpec(
        "sfx_player_damage_3",
        "sfx",
        "sound/pc/warrior/voice/damage_3.wav",
        evidence='sound_m/sound/pc/warrior/general/damage_2.mss SoundData00 "sound/pc/warrior/voice/damage_3.wav" (guerrero, modo general)',
    ),
    AudioAssetSpec(
        "sfx_player_damage_4",
        "sfx",
        "sound/pc/warrior/voice/damage_4.wav",
        evidence='sound_m/sound/pc/warrior/general/damage_3.mss SoundData00 "sound/pc/warrior/voice/damage_4.wav" (guerrero, modo general)',
    ),
    # Grito de MUERTE del JUGADOR (guerrero). La motion de muerte (general/dead.mss)
    # reproduce dead_1.wav en t=0 (grito principal) y dead_2.wav diferido; el evento
    # de muerte usa el grito principal dead_1.wav.
    AudioAssetSpec(
        "sfx_player_dead",
        "sfx",
        "sound/pc/warrior/voice/dead_1.wav",
        evidence='sound_m/sound/pc/warrior/general/dead.mss SoundData01 0.000000 "sound/pc/warrior/voice/dead_1.wav" (guerrero)',
    ),
    AudioAssetSpec(
        "sfx_footstep_dirt",
        "sfx",
        "sound/common/walk_dirt_n.wav",
        evidence='sound_m/sound/pc/warrior/general/run.mss y walk.mss: SoundData "sound/common/walk_dirt_n.wav"',
    ),
    # Swing de PUÑO (guerrero desarmado, modo "general"). El guerrero registra
    # exactamente 2 motions de ataque normal desarmado
    # (PC/ymir work/pc/warrior/general/attack.msa y attack_1.msa) y GetRandomMotionKey
    # elige una al azar por golpe; cada motion suena en un frame concreto vía su .mss.
    AudioAssetSpec(
        "sfx_attack_fist_1",
        "sfx",
        "sound/common/swing/hand_1.wav",
        evidence='sound_m/sound/pc/warrior/general/attack.mss: "sound/common/swing/hand_1.wav" (puño, modo general)',
    ),
    AudioAssetSpec(
        "sfx_attack_fist_2",
        "sfx",
        "sound/common/swing/hand_2.wav",
        evidence='sound_m/sound/pc/warrior/general/attack_1.mss: "sound/common/swing/hand_2.wav" (puño, modo general)',
    ),
    # Swing de ESPADA a 1 mano (modo "onehand_sword"). El guerrero registra
    # exactamente 3 motions de ataque normal con espada
    # (PC/ymir work/pc/warrior/onehand_sword/attack.msa, attack_1.msa, attack_2.msa).
    AudioAssetSpec(
        "sfx_attack_sword1h_1",
        "sfx",
        "sound/common/swing/w_1h_c_1.wav",
        evidence='sound_m/sound/pc/warrior/onehand_sword/attack_2.mss: "sound/common/swing/w_1h_c_1.wav" (espada 1 mano)',
    ),
    AudioAssetSpec(
        "sfx_attack_sword1h_2",
        "sfx",
        "sound/common/swing/w_1h_c_2.wav",
        evidence='sound_m/sound/pc/warrior/onehand_sword/attack_1.mss: "sound/common/swing/w_1h_c_2.wav" (espada 1 mano)',
    ),
    AudioAssetSpec(
        "sfx_attack_sword1h_3",
        "sfx",
        "sound/common/swing/w_1h_c_3.wav",
        evidence='sound_m/sound/pc/warrior/onehand_sword/attack.mss: "sound/common/swing/w_1h_c_3.wav" (espada 1 mano)',
    ),
    AudioAssetSpec(
        "sfx_dog_attack",
        "sfx",
        "sound/monster/stray_dog/attack_1.wav",
        evidence='sound_m/sound/monster/stray_dog/20.mss: "sound/monster/stray_dog/attack_1.wav"',
    ),
    AudioAssetSpec(
        "sfx_dog_damage_1",
        "sfx",
        "sound/monster/stray_dog/damage_1.wav",
        evidence='sound_m/sound/monster/stray_dog/30.mss: "sound/monster/stray_dog/damage_1.wav"',
    ),
    AudioAssetSpec(
        "sfx_dog_damage_2",
        "sfx",
        "sound/monster/stray_dog/damage_2.wav",
        evidence='sound_m/sound/monster/stray_dog/31.mss y 32.mss: "sound/monster/stray_dog/damage_2.wav"',
    ),
    AudioAssetSpec(
        "sfx_dog_dead",
        "sfx",
        "sound/monster/stray_dog/dead_1.wav",
        evidence='sound_m/sound/monster/stray_dog/34.mss: "sound/monster/stray_dog/dead_1.wav"',
    ),
    # Gritos de muerte específicos por mob de campo (monster/<mob>/dead_1.wav),
    # para que cada bestia suene distinta al morir en vez del genérico del perro.
    AudioAssetSpec(
        "sfx_wolf_dead",
        "sfx",
        "sound/monster/wolf/dead_1.wav",
        evidence='sound/monster/wolf/dead_1.wav (Lobo, vnum 102)',
    ),
    AudioAssetSpec(
        "sfx_boar_dead",
        "sfx",
        "sound/monster/wild_boar/dead_1.wav",
        evidence='sound/monster/wild_boar/dead_1.wav (Jabalí, vnum 108)',
    ),
    AudioAssetSpec(
        "sfx_bear_dead",
        "sfx",
        "sound/monster/bear/dead_1.wav",
        evidence='sound/monster/bear/dead_1.wav (Oso, vnum 110)',
    ),
    AudioAssetSpec(
        "sfx_tiger_dead",
        "sfx",
        "sound/monster/yellow_tigerman/dead_1.wav",
        evidence='sound/monster/yellow_tigerman/dead_1.wav (Tigre, vnum 114)',
    ),
    # Gruñidos de daño por mob de campo (monster/<mob>/damage_1.wav; el tigre usa
    # "demage_1.wav", con la errata de nombre del propio source).
    AudioAssetSpec(
        "sfx_wolf_damage",
        "sfx",
        "sound/monster/wolf/damage_1.wav",
        evidence='sound/monster/wolf/damage_1.wav (Lobo, vnum 102)',
    ),
    AudioAssetSpec(
        "sfx_boar_damage",
        "sfx",
        "sound/monster/wild_boar/damage_1.wav",
        evidence='sound/monster/wild_boar/damage_1.wav (Jabalí, vnum 108)',
    ),
    AudioAssetSpec(
        "sfx_bear_damage",
        "sfx",
        "sound/monster/bear/damage_1.wav",
        evidence='sound/monster/bear/damage_1.wav (Oso, vnum 110)',
    ),
    AudioAssetSpec(
        "sfx_tiger_damage",
        "sfx",
        "sound/monster/yellow_tigerman/demage_1.wav",
        evidence='sound/monster/yellow_tigerman/demage_1.wav (Tigre, vnum 114; errata "demage" del source)',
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
        raise AudioPreparationError(f"{label} vacío o inválido")
    normalized = value.strip().replace("\\", "/")
    if normalized.startswith("/") or re.match(r"^[A-Za-z]:", normalized):
        raise AudioPreparationError(f"{label} debe ser relativo: {value!r}")
    path = PurePosixPath(normalized)
    if any(part in {"", ".", ".."} for part in path.parts):
        raise AudioPreparationError(f"{label} contiene traversal: {value!r}")
    return path


def _output_name(spec: AudioAssetSpec) -> str:
    extension = PurePosixPath(spec.resource).suffix.casefold()
    return f"{spec.category}/{spec.asset_id}{extension}"


def validate_catalog(catalog: Sequence[AudioAssetSpec]) -> None:
    if not catalog:
        raise AudioPreparationError("El catálogo de audio está vacío")
    if len(catalog) > MAX_ASSETS:
        raise AudioPreparationError(
            f"El catálogo excede el máximo de {MAX_ASSETS} audios: {len(catalog)}"
        )
    ids: set[str] = set()
    outputs: set[str] = set()
    for spec in catalog:
        if not re.fullmatch(r"[a-z0-9_]+", spec.asset_id) or spec.asset_id in ids:
            raise AudioPreparationError(
                f"ID de audio inválido o duplicado: {spec.asset_id!r}"
            )
        ids.add(spec.asset_id)
        if spec.category not in CATEGORIES:
            raise AudioPreparationError(
                f"Categoría no soportada {spec.category!r} en {spec.asset_id}"
            )
        resource = _safe_relative_path(spec.resource, "Recurso del catálogo")
        if resource.suffix.casefold() not in AUDIO_EXTENSIONS:
            raise AudioPreparationError(
                f"Extensión de audio no soportada: {spec.resource}"
            )
        if spec.category == "bgm":
            if not spec.role:
                raise AudioPreparationError(
                    f"BGM sin rol declarado: {spec.asset_id}"
                )
            for map_id in spec.map_ids:
                if map_id not in CITY_MAP_NAMES:
                    raise AudioPreparationError(
                        f"map_id desconocido {map_id!r} en {spec.asset_id}"
                    )
            if len(set(spec.map_ids)) != len(spec.map_ids):
                raise AudioPreparationError(
                    f"map_ids duplicados en {spec.asset_id}"
                )
        elif spec.map_ids or spec.role:
            raise AudioPreparationError(
                f"map_ids/rol solo se permiten en BGM: {spec.asset_id}"
            )
        output = _output_name(spec)
        if output in outputs:
            raise AudioPreparationError(f"Salida duplicada: {output}")
        outputs.add(output)


def _validate_audio_header(path: Path, extension: str) -> None:
    try:
        with path.open("rb") as source:
            header = source.read(12)
    except OSError as exc:
        raise AudioPreparationError(f"No se pudo leer audio fuente: {path}") from exc
    if extension == ".wav":
        if len(header) < 12 or header[0:4] != b"RIFF" or header[8:12] != b"WAVE":
            raise AudioPreparationError(f"El archivo no es un WAV RIFF válido: {path}")
        return
    # MP3: o bien etiqueta ID3, o bien sync de frame MPEG (0xFFE-).
    if header[:3] == b"ID3":
        return
    if len(header) >= 2 and header[0] == 0xFF and (header[1] & 0xE0) == 0xE0:
        return
    raise AudioPreparationError(f"El archivo no es un MP3 reconocible: {path}")


def _resolve_bgm_root(pack_root: Path) -> Path:
    """Devuelve ``bin/BGM``: la biblioteca de música suelta y COMPLETA (superset de
    bgm.zip). El overlay ``bin/pack/BGM/bgm`` sólo trae un subconjunto extraído sin
    las pistas de ciudad, por eso el BGM canónico se resuelve aquí."""

    bin_root = pack_root.parent
    bgm_root = find_child_casefold(bin_root, "BGM")
    if bgm_root is None:
        raise AudioPreparationError(f"Directorio de música ausente: {bin_root}/BGM")
    if bgm_root.is_symlink() or not bgm_root.is_dir():
        raise AudioPreparationError(f"bin/BGM no es un directorio seguro: {bgm_root}")
    return bgm_root


def _resolve_bgm_source(bgm_root: Path, spec: AudioAssetSpec) -> tuple[Path, str]:
    filename = PurePosixPath(spec.resource).name
    source_path = find_child_casefold(bgm_root, filename)
    if source_path is None:
        raise AudioPreparationError(
            f"Pista de música irresoluble en bin/BGM: {spec.resource!r}"
        )
    return source_path, f"BGM/{source_path.name}"


def _resolve_pack_source(
    resources: set[str],
    spellings: dict[str, list[str]],
    pack_root: Path,
    spec: AudioAssetSpec,
) -> tuple[Path, str]:
    normalized = normalize_resource_reference(spec.resource)
    if normalized not in resources:
        raise AudioPreparationError(
            f"Recurso de audio irresoluble en bin/pack: {spec.resource!r}"
        )
    candidates = spellings.get(normalized, [])
    if len(candidates) != 1:
        raise AudioPreparationError(
            f"Recurso de audio ambiguo entre overlays: {spec.resource!r} -> {candidates}"
        )
    return pack_root / candidates[0], candidates[0]


def resolve_catalog_sources(
    pack_root: Path,
    catalog: Sequence[AudioAssetSpec],
) -> list[dict[str, Any]]:
    """Resuelve cada recurso del catálogo (fail-closed).

    El BGM sale de ``bin/BGM`` (la música completa del cliente); la UI y los SFX salen
    del índice virtual de ``bin/pack`` como el resto de recursos."""

    resources, spellings = build_virtual_resource_index(pack_root)
    bgm_root: Path | None = None
    prepared: list[dict[str, Any]] = []
    for spec in catalog:
        if spec.category == "bgm":
            if bgm_root is None:
                bgm_root = _resolve_bgm_root(pack_root)
            source_path, resource_spelling = _resolve_bgm_source(bgm_root, spec)
        else:
            source_path, resource_spelling = _resolve_pack_source(
                resources, spellings, pack_root, spec
            )
        if source_path.is_symlink() or not source_path.is_file():
            raise AudioPreparationError(
                f"Recurso de audio no es un archivo regular: {source_path}"
            )
        size = source_path.stat().st_size
        if size <= 0 or size > MAX_AUDIO_BYTES:
            raise AudioPreparationError(
                f"Tamaño de audio fuera de rango ({size} bytes): {source_path}"
            )
        extension = PurePosixPath(spec.resource).suffix.casefold()
        _validate_audio_header(source_path, extension)
        prepared.append(
            {
                "spec": spec,
                "source_path": source_path,
                "resource_spelling": resource_spelling,
                "source_bytes": size,
            }
        )
    return prepared


def _validate_existing_output(output_root: Path) -> None:
    if output_root.is_symlink() or not output_root.is_dir():
        raise AudioPreparationError(
            f"Salida existente no es un directorio seguro: {output_root}"
        )
    manifest_path = output_root / "manifest.json"
    if not manifest_path.is_file() or manifest_path.is_symlink():
        raise AudioPreparationError(
            f"Se rechaza sobrescribir una salida no gestionada: {output_root}"
        )
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise AudioPreparationError(f"Manifest existente inválido: {manifest_path}") from exc
    if manifest.get("schema_version") != SCHEMA_VERSION or manifest.get("tool") != TOOL_NAME:
        raise AudioPreparationError(
            f"Manifest existente pertenece a otra herramienta: {manifest_path}"
        )
    assets = manifest.get("assets")
    if not isinstance(assets, list):
        raise AudioPreparationError(f"Manifest existente carece de assets: {manifest_path}")
    declared: dict[str, str] = {}
    for item in assets:
        if not isinstance(item, dict):
            raise AudioPreparationError(
                f"Entrada de manifest existente inválida: {manifest_path}"
            )
        output = item.get("output")
        digest = item.get("output_sha256")
        if not isinstance(output, str) or not isinstance(digest, str):
            raise AudioPreparationError(f"Hash de salida ausente en {manifest_path}")
        safe_output = _safe_relative_path(output, "Salida del manifest").as_posix()
        if (
            safe_output == "manifest.json"
            or safe_output in declared
            or re.fullmatch(r"[0-9a-f]{64}", digest) is None
        ):
            raise AudioPreparationError(
                f"Salida duplicada o hash inválido en {manifest_path}"
            )
        declared[safe_output] = digest
    actual_files: set[str] = set()
    for path in output_root.rglob("*"):
        if path.is_symlink():
            raise AudioPreparationError(f"Symlink inesperado en salida gestionada: {path}")
        if path.is_file():
            actual_files.add(path.relative_to(output_root).as_posix())
    if actual_files != set(declared).union({"manifest.json"}):
        raise AudioPreparationError(
            f"Contenido no declarado en salida gestionada: {output_root}"
        )
    for relative, expected_hash in declared.items():
        if sha256_file(output_root / relative) != expected_hash:
            raise AudioPreparationError(
                f"Salida gestionada modificada: {output_root / relative}"
            )


def _publish_staging(staging: Path, output_root: Path) -> None:
    if output_root.exists():
        _validate_existing_output(output_root)
        backup = output_root.parent / f".{output_root.name}.previous-{os.getpid()}"
        if backup.exists():
            raise AudioPreparationError(f"Backup de publicación ya existe: {backup}")
        os.replace(output_root, backup)
        try:
            os.replace(staging, output_root)
        except BaseException:
            os.replace(backup, output_root)
            raise
        shutil.rmtree(backup)
    else:
        os.replace(staging, output_root)


def prepare_audio_assets(
    pack_root: Path,
    output_root: Path,
    *,
    catalog: Sequence[AudioAssetSpec] = CANONICAL_AUDIO_ASSETS,
    client_commit: str,
    config_sha256: str,
) -> dict[str, Any]:
    """Prevalida todo, copia en staging y publica el conjunto completo."""

    validate_catalog(catalog)
    try:
        pack_root = pack_root.resolve(strict=True)
    except OSError as exc:
        raise AudioPreparationError(f"bin/pack inexistente: {pack_root}") from exc
    if not pack_root.is_dir() or pack_root.is_symlink():
        raise AudioPreparationError(f"bin/pack no es un directorio seguro: {pack_root}")
    if output_root.is_symlink():
        raise AudioPreparationError(f"La salida de audio no puede ser un symlink: {output_root}")
    output_root = output_root.resolve()
    try:
        output_root.relative_to(pack_root)
    except ValueError:
        pass
    else:
        raise AudioPreparationError("La salida de audio no puede estar dentro de las fuentes")

    prepared = resolve_catalog_sources(pack_root, catalog)
    output_root.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(
        tempfile.mkdtemp(prefix=f".{output_root.name}.staging-", dir=output_root.parent)
    )
    try:
        manifest_assets: list[dict[str, Any]] = []
        for item in prepared:
            spec: AudioAssetSpec = item["spec"]
            output = _output_name(spec)
            destination = staging / output
            destination.parent.mkdir(parents=True, exist_ok=True)
            source_path: Path = item["source_path"]
            source_sha256 = sha256_file(source_path)
            shutil.copyfile(source_path, destination)
            output_sha256 = sha256_file(destination)
            if output_sha256 != source_sha256:
                raise AudioPreparationError(
                    f"La copia no es bit a bit idéntica: {source_path}"
                )
            record: dict[str, Any] = {
                "id": spec.asset_id,
                "category": spec.category,
                "resource": item["resource_spelling"],
                "virtual_reference": spec.resource,
                "evidence": spec.evidence,
                "source_bytes": item["source_bytes"],
                "source_sha256": source_sha256,
                "output": output,
                "output_sha256": output_sha256,
            }
            if spec.category == "bgm":
                record["role"] = spec.role
                record["map_ids"] = list(spec.map_ids)
                record["map_names"] = [
                    CITY_MAP_NAMES[map_id] for map_id in spec.map_ids
                ]
            manifest_assets.append(record)
        manifest: dict[str, Any] = {
            "schema_version": SCHEMA_VERSION,
            "tool": TOOL_NAME,
            "client_commit": client_commit,
            "source_layout_sha256": config_sha256,
            "assets": manifest_assets,
        }
        (staging / "manifest.json").write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
            newline="\n",
        )
        _publish_staging(staging, output_root)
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
    except OSError as exc:
        raise AudioPreparationError(f"Config source-layout ilegible: {path}") from exc
    try:
        config = load_config(path)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise AudioPreparationError(f"Config source-layout inválida: {path}") from exc
    if not isinstance(config, dict) or not isinstance(config.get("client_root"), str):
        raise AudioPreparationError(f"Config sin client_root: {path}")
    expected = config.get("expected")
    commit = expected.get("client_commit") if isinstance(expected, dict) else None
    if not isinstance(commit, str) or CLIENT_COMMIT_RE.fullmatch(commit) is None:
        raise AudioPreparationError(f"Config sin expected.client_commit canónico: {path}")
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
        raise AudioPreparationError(
            f"client_root no es un repositorio Git legible: {repository}"
        ) from exc
    head = result.stdout.strip().casefold()
    if CLIENT_COMMIT_RE.fullmatch(head) is None:
        raise AudioPreparationError(f"HEAD Git inválido en client_root: {repository}")
    return head


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    project_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=default_config_path(project_root))
    parser.add_argument("--output-root", type=Path, default=project_root / "generated" / "audio")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    project_root = Path(__file__).resolve().parents[1]
    generated_root = project_root / "generated"
    canonical_output = generated_root / "audio"
    output_root = Path(os.path.abspath(args.output_root.expanduser()))
    if output_root != canonical_output:
        raise AudioPreparationError(
            f"La salida está cerrada a generated/audio para no versionar propietarios: {output_root}"
        )
    if generated_root.is_symlink() or output_root.is_symlink():
        raise AudioPreparationError("generated/audio no puede contener symlinks de directorio")

    config_path = args.config.expanduser().resolve(strict=True)
    config, config_hash = load_source_layout(config_path)
    client_root = Path(config["client_root"]).expanduser().resolve(strict=True)
    expected_commit = str(config["expected"]["client_commit"]).casefold()
    actual_commit = git_head(client_root)
    if actual_commit != expected_commit:
        raise AudioPreparationError(
            f"client_root no está en el commit esperado: {actual_commit} != {expected_commit}"
        )
    pack_root = client_root / "bin" / "pack"
    manifest = prepare_audio_assets(
        pack_root,
        output_root,
        client_commit=actual_commit,
        config_sha256=config_hash,
    )
    print(
        "METIN2_ALPHA_AUDIO_READY "
        f"assets={len(manifest['assets'])} root={output_root}"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AudioPreparationError as exc:
        raise SystemExit(f"METIN2_ALPHA_AUDIO_ERROR: {exc}") from exc
