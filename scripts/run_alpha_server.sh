#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
SERVER_BIND="${SERVER_BIND:-127.0.0.1}"
SERVER_PORT="${SERVER_PORT:-13000}"
SERVER_DATA_ROOT="${SERVER_DATA_ROOT:-user://metin2-server}"

if ! command -v -- "${GODOT_BIN}" >/dev/null 2>&1; then
  printf 'No se encuentra Godot: %s\n' "${GODOT_BIN}" >&2
  exit 127
fi
if [[ ! "${SERVER_PORT}" =~ ^[0-9]+$ ]] || (( SERVER_PORT < 1 || SERVER_PORT > 65535 )); then
  printf 'SERVER_PORT debe estar entre 1 y 65535: %s\n' "${SERVER_PORT}" >&2
  exit 64
fi
if [[ ! -f "${CONTENT_ROOT}/metin2_map_a1/server_content_manifest.json" ]]; then
  printf 'Falta contenido Alpha preparado en: %s\n' "${CONTENT_ROOT}" >&2
  printf 'Ejecuta primero scripts/prepare_alpha_content.sh.\n' >&2
  exit 66
fi
if [[ "${SERVER_BIND}" != "127.0.0.1" && "${SERVER_BIND}" != "::1" ]]; then
  if [[ "${ALLOW_NON_LOOPBACK:-0}" != "1" ]]; then
    printf 'Bind no local rechazado: %s\n' "${SERVER_BIND}" >&2
    printf 'Para LAN, vuelve a ejecutar con ALLOW_NON_LOOPBACK=1 de forma explícita.\n' >&2
    exit 77
  fi
  printf 'AVISO: servidor Alpha expuesto explícitamente en %s:%s\n' \
    "${SERVER_BIND}" "${SERVER_PORT}" >&2
fi

cd -- "${PROJECT_ROOT}"
exec "${GODOT_BIN}" --headless --path godot -- \
  --role=server \
  --server-network \
  --server-bind="${SERVER_BIND}" \
  --server-port="${SERVER_PORT}" \
  --server-data-root="${SERVER_DATA_ROOT}" \
  --content-root="${CONTENT_ROOT}" \
  "$@"
