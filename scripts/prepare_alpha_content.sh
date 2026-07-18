#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
CONTENT_ROOT="${CONTENT_ROOT:-${PROJECT_ROOT}/generated/maps}"
MAP_NAMES=(
  metin2_map_a1
  metin2_map_a3
  metin2_map_b1
  metin2_map_b3
  metin2_map_c1
  metin2_map_c3
)

cd -- "${PROJECT_ROOT}"

python3 tools/audit_sources.py \
  --config config/source-layout.example.json \
  --output reports/source-audit.json
python3 tools/audit_city_asset_dependencies.py \
  --config config/source-layout.example.json \
  --output reports/city-asset-dependencies.json
python3 tools/prepare_legacy_ui_assets.py
python3 tools/prepare_alpha_audio.py
python3 tools/convert_city_terrain.py --output-root "${CONTENT_ROOT}"
python3 tools/convert_city_terrain_layers.py --output-root "${CONTENT_ROOT}"
python3 tools/convert_city_water.py --output-root "${CONTENT_ROOT}"
python3 tools/convert_city_objects.py --output-root "${CONTENT_ROOT}"
python3 tools/build_city_runtime_asset_index.py --objects-root "${CONTENT_ROOT}"
python3 tools/convert_city_attributes.py --output-root "${CONTENT_ROOT}"
python3 tools/convert_city_server_content.py --output-root "${CONTENT_ROOT}"

"${GODOT_BIN}" --headless --path godot \
  --script res://tools/validate_collision_registry.gd -- \
  --collision-content-root="${CONTENT_ROOT}"
"${GODOT_BIN}" --headless --path godot \
  --script res://tools/validate_city_content_catalog.gd -- \
  --content-root="${CONTENT_ROOT}"
"${GODOT_BIN}" --headless --path godot \
  --script res://tools/validate_city_runtime_assets.gd -- \
  "${CONTENT_ROOT}" --build-visuals

for map_name in "${MAP_NAMES[@]}"; do
  "${GODOT_BIN}" --headless --path godot \
    --script res://tools/validate_object_manifest.gd -- \
    "${CONTENT_ROOT}" "${map_name}"
  "${GODOT_BIN}" --headless --path godot -- \
    --role=client \
    --expect-role=client \
    --smoke-test \
    --terrain-map="${map_name}" \
    --terrain-validate-only \
    --content-root="${CONTENT_ROOT}"
done

printf 'METIN2_ALPHA_CONTENT_READY root=%s maps=6\n' "${CONTENT_ROOT}"
