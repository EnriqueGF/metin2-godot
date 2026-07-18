#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"

export GODOT_BIN CONTENT_ROOT
cd -- "${PROJECT_ROOT}"

./scripts/test_alpha_foundation.sh
"${GODOT_BIN}" --headless --path godot \
  --script res://server/tests/aggregate_repository_test_runner.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://server/tests/run_gameplay_domain_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://server/tests/run_authoritative_game_coordinator_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://server/tests/run_enet_session_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://server/tests/run_enet_gameplay_gateway_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/tests/run_online_client_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/tests/run_audio_manager_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/tests/run_ui_windows_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/ui/windows/tests/run_legacy_board_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/ui/windows/tests/run_inventory_window_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/ui/windows/tests/run_character_window_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/ui/windows/tests/run_shop_window_tests.gd
"${GODOT_BIN}" --headless --path godot \
  --script res://client/online/ui/windows/tests/run_system_window_tests.gd
./scripts/test_real_ui_flow.sh
./scripts/test_alpha_runtime_boot.sh
./scripts/test_alpha_online_e2e.sh

git diff --check
printf 'METIN2_ALPHA_ALL_TESTS_OK\n'
