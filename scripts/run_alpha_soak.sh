#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
SOAK_SECONDS="${SOAK_SECONDS:-1800}"

for argument in "$@"; do
  case "${argument}" in
    --soak-seconds=*)
      SOAK_SECONDS="${argument#--soak-seconds=}"
      ;;
    --content-root=*)
      CONTENT_ROOT="${argument#--content-root=}"
      ;;
    *)
      printf 'Uso: %s [--soak-seconds=N] [--content-root=RUTA]\n' "$0" >&2
      exit 2
      ;;
  esac
done

cd -- "${PROJECT_ROOT}"

"${GODOT_BIN}" --headless --path godot \
  --script res://integration/tests/run_alpha_soak.gd -- \
  --soak-seconds="${SOAK_SECONDS}" \
  --content-root="${CONTENT_ROOT}"
