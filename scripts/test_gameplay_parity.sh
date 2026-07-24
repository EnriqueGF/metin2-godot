#!/usr/bin/env bash
# Paridad del GameplayCatalog contra los protos canónicos de la source:
# convierte los protos, vuelca el catálogo del port y los contrasta campo a
# campo. Falla (exit 1) ante cualquier valor canónico divergente.
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"

cd -- "${PROJECT_ROOT}"

python3 tools/convert_gameplay_protos.py \
  --config config/source-layout.local.json \
  --output-dir generated/gameplay
"${GODOT_BIN}" --headless --path godot \
  --script res://tools/dump_gameplay_catalog.gd -- \
  --output="${PROJECT_ROOT}/generated/reports/gameplay-catalog-dump.json"
python3 tools/check_gameplay_parity.py \
  --dump generated/reports/gameplay-catalog-dump.json \
  --generated-dir generated/gameplay

printf 'METIN2_GAMEPLAY_PARITY_TESTS_OK\n'
