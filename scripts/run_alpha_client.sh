#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
SERVER_HOST="${SERVER_HOST:-127.0.0.1}"
SERVER_PORT="${SERVER_PORT:-13000}"
CLIENT_WINDOW_POSITION="${CLIENT_WINDOW_POSITION:-}"
GODOT_ENGINE_ARGS=()

if [[ "${GODOT_CLIENT_HEADLESS:-0}" == "1" ]]; then
  GODOT_ENGINE_ARGS+=(--headless)
fi

if [[ -n "${CLIENT_WINDOW_POSITION}" ]]; then
  if [[ ! "${CLIENT_WINDOW_POSITION}" =~ ^-?[0-9]+,-?[0-9]+$ ]]; then
    printf 'CLIENT_WINDOW_POSITION debe tener formato X,Y: %s\n' \
      "${CLIENT_WINDOW_POSITION}" >&2
    exit 64
  fi
  GODOT_ENGINE_ARGS+=(--position "${CLIENT_WINDOW_POSITION}")
fi

if ! command -v -- "${GODOT_BIN}" >/dev/null 2>&1; then
  printf 'No se encuentra Godot: %s\n' "${GODOT_BIN}" >&2
  exit 127
fi
if [[ ! "${SERVER_PORT}" =~ ^[0-9]+$ ]] || (( SERVER_PORT < 1 || SERVER_PORT > 65535 )); then
  printf 'SERVER_PORT debe estar entre 1 y 65535: %s\n' "${SERVER_PORT}" >&2
  exit 64
fi
if [[ -z "${SERVER_HOST}" ]]; then
  printf 'SERVER_HOST no puede estar vacío.\n' >&2
  exit 64
fi
if [[ ! -f "${CONTENT_ROOT}/metin2_map_a1/terrain_manifest.json" ]]; then
  printf 'Falta contenido Alpha preparado en: %s\n' "${CONTENT_ROOT}" >&2
  printf 'Ejecuta primero scripts/prepare_alpha_content.sh.\n' >&2
  exit 66
fi

cd -- "${PROJECT_ROOT}"
exec "${GODOT_BIN}" "${GODOT_ENGINE_ARGS[@]}" --path godot -- \
  --role=client \
  --online-client \
  --server-host="${SERVER_HOST}" \
  --server-port="${SERVER_PORT}" \
  --content-root="${CONTENT_ROOT}" \
  "$@"
