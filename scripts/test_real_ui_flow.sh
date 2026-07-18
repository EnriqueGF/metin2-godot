#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
REAL_UI_PORT="${REAL_UI_PORT:-25323}"
TEST_DATA_ROOT="$(mktemp -d /tmp/metin2-real-ui.XXXXXX)"

cleanup() {
  case "${TEST_DATA_ROOT}" in
    /tmp/metin2-real-ui.*)
      find "${TEST_DATA_ROOT}" -mindepth 1 -depth -delete
      rmdir "${TEST_DATA_ROOT}"
      ;;
    *)
      printf 'Ruta temporal inesperada; no se limpia: %s\n' \
        "${TEST_DATA_ROOT}" >&2
      ;;
  esac
}
trap cleanup EXIT

if [[ ! "${REAL_UI_PORT}" =~ ^[0-9]+$ ]] \
  || (( REAL_UI_PORT < 1 || REAL_UI_PORT > 65535 )); then
  printf 'REAL_UI_PORT debe estar entre 1 y 65535: %s\n' \
    "${REAL_UI_PORT}" >&2
  exit 64
fi

cd -- "${PROJECT_ROOT}"
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/tests/run_real_ui_flow_tests.gd -- \
  --server-network \
  --server-bind=127.0.0.1 \
  --server-host=127.0.0.1 \
  --server-port="${REAL_UI_PORT}" \
  --server-data-root="${TEST_DATA_ROOT}" \
  --content-root="${CONTENT_ROOT}" \
  "$@"
