#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
project_root="$(cd -- "${script_dir}/../.." && pwd -P)"
base_image="${METIN2_VM_BASE:-/var/mnt/games/metin2-buildvm/win.qcow2}"
client_root="${METIN2_CLIENT_ROOT:-/var/mnt/games/Metin2/source/client-0.4.1}"
batch_spec="${METIN2_GR2_BATCH2_SPEC:-${project_root}/config/city-gr2-rigid-batch2.v1.json}"

if (( $# != 1 )); then
    echo "Usage: $0 /absolute/path/to/clean-disposable-overlay.qcow2" >&2
    echo "Injects the second City rigid batch; it never boots or removes the overlay." >&2
    exit 64
fi

for command_name in python3 qemu-img guestmount guestunmount fuser realpath cp rm sync pgrep grep cmp mktemp sha256sum sleep; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 69
    fi
done

qemu_pattern='(^|/)(qemu-system-[^[:space:]]+|qemu-kvm)([[:space:]]|$)'
if pgrep -f "$qemu_pattern" >/dev/null 2>&1; then
    echo "Refusing to inject while a QEMU VM is running." >&2
    pgrep -a -f "$qemu_pattern" >&2 || true
    exit 75
fi

base_image="$(realpath -e -- "$base_image")"
client_root="$(realpath -e -- "$client_root")"
batch_spec="$(realpath -e -- "$batch_spec")"
overlay="$(realpath -e -- "$1")"
pack_root="$(realpath -e -- "${client_root}/bin/pack")"
if fuser -s "$overlay" || fuser -s "$base_image"; then
    echo "Refusing to inject because the overlay or base is in use." >&2
    exit 75
fi

overlay_info="$(qemu-img info -- "$overlay")"
if ! grep -q '^file format: qcow2$' <<< "$overlay_info" ||
   ! grep -Fq "backing file: $base_image" <<< "$overlay_info"; then
    echo "Overlay is not a qcow2 child of the expected immutable base: $overlay" >&2
    exit 65
fi

required_payload=(
    "$script_dir/gr2_extract.cpp"
    "$script_dir/build_batch2.cmd"
    "$script_dir/run_batch2.ps1"
    "$script_dir/startup_batch.cmd"
    "$client_root/extern/include/granny/granny.h"
    "$client_root/extern/include/granny/granny24.h"
    "$client_root/extern/lib/granny24.lib"
    "$client_root/bin/granny2.dll"
)
for payload_path in "${required_payload[@]}"; do
    if [[ ! -f "$payload_path" ]]; then
        echo "Missing payload: $payload_path" >&2
        exit 66
    fi
done

asset_table="$(mktemp)"
mount_dir=''
mounted=0
cleanup() {
    if (( mounted == 1 )); then
        sync
        guestunmount "$mount_dir" || true
    fi
    rm -f -- "$asset_table"
    if [[ -n "$mount_dir" && -d "$mount_dir" ]]; then
        rmdir -- "$mount_dir" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

python3 - "$batch_spec" > "$asset_table" <<'PY'
import json
import re
import sys
from pathlib import PurePosixPath

path = sys.argv[1]
with open(path, encoding="utf-8") as source:
    data = json.load(source)
if data.get("schema") != "metin2.city_gr2_rigid_batch" or data.get("schema_version") != 1:
    raise SystemExit("unsupported batch manifest schema")
assets = data.get("assets")
if not isinstance(assets, list) or not (1 <= len(assets) <= 192):
    raise SystemExit("batch manifest must contain between 1 and 192 assets")
if sum(int(asset.get("expected_placements", -1)) for asset in assets) != int(data.get("expected_additional_placements", -2)):
    raise SystemExit("batch placement summary mismatch")
seen = set()
for asset in assets:
    asset_id = asset.get("id")
    physical = asset.get("source_physical")
    digest = asset.get("source_sha256")
    if not isinstance(asset_id, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", asset_id) or asset_id in seen:
        raise SystemExit(f"unsafe or duplicate asset id: {asset_id!r}")
    if not isinstance(physical, str) or PurePosixPath(physical).is_absolute() or ".." in PurePosixPath(physical).parts:
        raise SystemExit(f"unsafe source path for {asset_id}")
    if not isinstance(digest, str) or not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise SystemExit(f"invalid source hash for {asset_id}")
    if "\t" in physical or "\n" in physical:
        raise SystemExit(f"unsupported source path characters for {asset_id}")
    seen.add(asset_id)
    print(f"{asset_id}\t{physical}\t{digest}")
PY

while IFS=$'\t' read -r asset_id physical expected_hash; do
    source_path="$(realpath -e -- "${pack_root}/${physical}")"
    case "$source_path" in
        "$pack_root"/*) ;;
        *) echo "Canonical source escaped pack root: $source_path" >&2; exit 65 ;;
    esac
    actual_hash="$(sha256sum -- "$source_path")"
    actual_hash="${actual_hash%% *}"
    if [[ "$actual_hash" != "$expected_hash" ]]; then
        echo "Canonical source hash mismatch for $asset_id: $actual_hash" >&2
        exit 65
    fi
done < "$asset_table"

mount_dir="$(mktemp -d --tmpdir="$(dirname -- "$overlay")" gr2-batch-mnt.XXXXXX)"
guestmount -a "$overlay" -i --rw "$mount_dir"
mounted=1

guest_dir="$mount_dir/gr2-batch2"
startup_dir="$mount_dir/ProgramData/Microsoft/Windows/Start Menu/Programs/Startup"
startup_target="$startup_dir/metin2-gr2-spike.cmd"
if [[ ! -d "$startup_dir" ]]; then
    echo "Expected Windows Startup directory is absent." >&2
    exit 72
fi
if [[ -e "$guest_dir" ]]; then
    echo "Refusing to overwrite an existing C:\\gr2-batch2; recover or use a fresh overlay." >&2
    exit 73
fi
same_startup_text() {
    python3 - "$1" "$2" <<'PY'
import sys

def normalized(path):
    with open(path, "rb") as source:
        return source.read().replace(b"\r\n", b"\n").rstrip(b"\n")

raise SystemExit(0 if normalized(sys.argv[1]) == normalized(sys.argv[2]) else 1)
PY
}
if [[ -e "$startup_target" ]] &&
   ! same_startup_text "$script_dir/startup.cmd" "$startup_target" &&
   ! same_startup_text "$script_dir/startup_batch.cmd" "$startup_target" &&
   ! same_startup_text "$script_dir/startup_character.cmd" "$startup_target" &&
   ! same_startup_text "$script_dir/startup_batch2.cmd" "$startup_target"; then
    echo "Refusing to overwrite a different inherited startup entry." >&2
    exit 73
fi

mkdir -p -- "$guest_dir/include" "$guest_dir/lib" "$guest_dir/inputs" "$guest_dir/outputs"
cp -- "$script_dir/gr2_extract.cpp" "$guest_dir/gr2_extract.cpp"
cp -- "$script_dir/build_batch2.cmd" "$guest_dir/build_batch2.cmd"
cp -- "$script_dir/run_batch2.ps1" "$guest_dir/run_batch2.ps1"
cp -- "$batch_spec" "$guest_dir/batch.json"
cp -- "$client_root/bin/granny2.dll" "$guest_dir/granny2.dll"
cp -- "$client_root/extern/lib/granny24.lib" "$guest_dir/lib/granny24.lib"
cp -- "$client_root/extern/include/granny/granny.h" "$guest_dir/include/granny.h"
cp -- "$client_root/extern/include/granny/granny24.h" "$guest_dir/include/granny24.h"
while IFS=$'\t' read -r asset_id physical expected_hash; do
    cp -- "$pack_root/$physical" "$guest_dir/inputs/$asset_id.gr2"
done < "$asset_table"
printf '%s\n' 'metin2-city-gr2-rigid-batch2-v1' > "$guest_dir/managed.marker"
cp -- "$script_dir/startup_batch2.cmd" "$startup_target"

sync
guestunmount "$mount_dir"
mounted=0
for check_attempt in {1..10}; do
    if qemu-img check "$overlay"; then
        trap - EXIT INT TERM
        rm -f -- "$asset_table"
        rmdir -- "$mount_dir" 2>/dev/null || true
        echo "Prepared disposable City GR2 batch2 overlay."
        echo "Overlay: $overlay"
        echo "Assets: variable (see spec)"
        echo "Next step: $script_dir/boot_overlay.sh $overlay"
        exit 0
    fi
    sleep 1
done
echo "Overlay remained locked or failed qemu-img check: $overlay" >&2
exit 75
