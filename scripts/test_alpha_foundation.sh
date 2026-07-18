#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
SERVER_TEST_DATA="$(mktemp -d /tmp/metin2-godot-foundation.XXXXXX)"

cleanup() {
  case "${SERVER_TEST_DATA}" in
    /tmp/metin2-godot-foundation.*)
      rm -rf -- "${SERVER_TEST_DATA}"
      ;;
  esac
}
trap cleanup EXIT

cd -- "${PROJECT_ROOT}"

python3 -m unittest discover -s tools/tests -v
"${GODOT_BIN}" --headless --path godot \
  --script res://client/tests/client_controls_test_runner.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://server/tests/run_server_foundation_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://integration/tests/run_movement_contract_test.gd -- \
  --collision-content-root="${CONTENT_ROOT}"
"${GODOT_BIN}" --headless --path godot \
  --script res://tools/test_world_object_loader.gd
"${GODOT_BIN}" --headless --path godot -- \
  --role=client --expect-role=client --smoke-test
"${GODOT_BIN}" --headless --path godot -- \
  --role=server \
  --expect-role=server \
  --smoke-test \
  --server-data-dir="${SERVER_TEST_DATA}" \
  --collision-content-root="${CONTENT_ROOT}"
"${GODOT_BIN}" --headless --editor --path godot --quit
git diff --check

printf 'METIN2_ALPHA_FOUNDATION_TESTS_OK\n'
