#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"

cd -- "${PROJECT_ROOT}"

"${GODOT_BIN}" --headless --path godot \
  --script res://integration/tests/run_alpha_online_e2e.gd -- \
  --content-root="${CONTENT_ROOT}"
