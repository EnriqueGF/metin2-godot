#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
SERVER_TEST_DATA="$(mktemp -d /tmp/metin2-godot-runtime.XXXXXX)"
SERVER_PORT="${SERVER_PORT:-$((23000 + BASHPID % 10000))}"

cleanup() {
  case "${SERVER_TEST_DATA}" in
    /tmp/metin2-godot-runtime.*)
      rm -rf -- "${SERVER_TEST_DATA}"
      ;;
  esac
}
trap cleanup EXIT

cd -- "${PROJECT_ROOT}"
"${GODOT_BIN}" --headless --path godot \
  --script res://integration/tests/run_runtime_composition_test.gd -- \
  --server-network \
  --online-client \
  --server-bind=127.0.0.1 \
  --server-host=127.0.0.1 \
  --server-port="${SERVER_PORT}" \
  --server-data-root="${SERVER_TEST_DATA}" \
  --content-root="${CONTENT_ROOT}"

printf 'METIN2_ALPHA_RUNTIME_BOOT_TEST_OK port=%s\n' "${SERVER_PORT}"
