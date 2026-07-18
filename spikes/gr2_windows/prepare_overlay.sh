#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
base_image="${METIN2_VM_BASE:-/var/mnt/games/metin2-buildvm/win.qcow2}"
client_root="${METIN2_CLIENT_ROOT:-/var/mnt/games/Metin2/source/client-0.4.1}"
default_sample="${client_root}/bin/pack/Zone/ymir work/zone/b/obj/general_obj_brazier.gr2"
sample_source="${METIN2_GR2_SAMPLE:-$default_sample}"
default_sample_sha256='130c2a0a8011f21e442bf1b17317fa48cc4ca3359aba2760806605a73ab7d7d3'

usage() {
    echo "Usage: $0 [new-work-directory]" >&2
    echo "   or: $0 --inject-existing /path/to/win-overlay.qcow2" >&2
    echo "Creates and injects a disposable qcow2 overlay; it never boots or removes it." >&2
}

mode='create'
if (( $# == 2 )) && [[ "$1" == '--inject-existing' ]]; then
    mode='inject'
    existing_overlay="$2"
elif (( $# > 1 )); then
    usage
    exit 64
fi

for command_name in qemu-img guestmount guestunmount fuser realpath cp rm sync pgrep grep cmp mktemp sha256sum sleep; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 69
    fi
done

qemu_pattern='(^|/)(qemu-system-[^[:space:]]+|qemu-kvm)([[:space:]]|$)'
if pgrep -f "$qemu_pattern" >/dev/null 2>&1; then
    echo "Refusing to prepare an overlay while a QEMU VM is running." >&2
    pgrep -a -f "$qemu_pattern" >&2 || true
    exit 75
fi

base_image="$(realpath -e -- "$base_image")"
client_root="$(realpath -e -- "$client_root")"
sample_source="$(realpath -e -- "$sample_source")"

if [[ -z "${METIN2_GR2_SAMPLE+x}" ]]; then
    actual_sample_sha256="$(sha256sum -- "$sample_source")"
    actual_sample_sha256="${actual_sample_sha256%% *}"
    if [[ "$actual_sample_sha256" != "$default_sample_sha256" ]]; then
        echo "Default City1/City2 fixture has an unexpected SHA-256: $actual_sample_sha256" >&2
        exit 65
    fi
fi

if fuser -s "$base_image"; then
    echo "Refusing to continue: the base image is in use: $base_image" >&2
    exit 75
fi

if ! qemu-img info -- "$base_image" | grep -q '^file format: qcow2$'; then
    echo "The base image is not qcow2: $base_image" >&2
    exit 65
fi

required_payload=(
    "$script_dir/gr2_extract.cpp"
    "$script_dir/build_and_run.cmd"
    "$script_dir/run_spike.ps1"
    "$script_dir/startup.cmd"
    "$client_root/extern/include/granny/granny.h"
    "$client_root/extern/include/granny/granny24.h"
    "$client_root/extern/lib/granny24.lib"
    "$client_root/bin/granny2.dll"
    "$sample_source"
)
for payload_path in "${required_payload[@]}"; do
    if [[ ! -f "$payload_path" ]]; then
        echo "Missing payload: $payload_path" >&2
        exit 66
    fi
done

if [[ "$mode" == 'inject' ]]; then
    overlay="$(realpath -e -- "$existing_overlay")"
    work_dir="$(dirname -- "$overlay")"
    overlay_info="$(qemu-img info -- "$overlay")"
    if ! grep -q '^file format: qcow2$' <<< "$overlay_info" ||
       ! grep -Fq "backing file: $base_image" <<< "$overlay_info"; then
        echo "Existing overlay does not reference the expected qcow2 base: $overlay" >&2
        exit 65
    fi
    if fuser -s "$overlay"; then
        echo "Existing overlay is still in use: $overlay" >&2
        exit 75
    fi
elif (( $# == 1 )); then
    if ! mkdir -- "$1"; then
        echo "Work directory must be new and creatable: $1" >&2
        exit 73
    fi
    work_dir="$(realpath -e -- "$1")"
else
    work_dir="$(mktemp -d --tmpdir metin2-gr2-spike.XXXXXX)"
fi

if [[ "$mode" == 'create' ]]; then
    overlay="$work_dir/win-overlay.qcow2"
    qemu-img create -f qcow2 -F qcow2 -b "$base_image" "$overlay"
fi
mount_dir="$(mktemp -d --tmpdir="$work_dir" inject-mnt.XXXXXX)"

mounted=0
unmount_overlay() {
    if (( mounted == 1 )); then
        sync
        guestunmount "$mount_dir" || true
        mounted=0
    fi
}
trap unmount_overlay EXIT INT TERM

guestmount -a "$overlay" -i --rw "$mount_dir"
mounted=1

guest_dir="$mount_dir/gr2-spike"
startup_dir="$mount_dir/ProgramData/Microsoft/Windows/Start Menu/Programs/Startup"
startup_target="$startup_dir/metin2-gr2-spike.cmd"

if [[ ! -d "$startup_dir" ]]; then
    echo "Expected Windows Startup directory is absent: $startup_dir" >&2
    exit 72
fi
if [[ -e "$startup_target" ]] && ! cmp -s -- "$script_dir/startup.cmd" "$startup_target"; then
    echo "Refusing to overwrite a different inherited startup entry: $startup_target" >&2
    exit 73
fi

if ! mkdir -p -- "$guest_dir/include" "$guest_dir/lib"; then
    echo "The Windows NTFS volume could not be mounted read-write." >&2
    echo "Overlay preserved: $overlay" >&2
    echo "Boot this overlay once, request a clean Windows shutdown, then run:" >&2
    echo "$0 --inject-existing $overlay" >&2
    exit 74
fi
# Starting a new injected run intentionally resets only disposable outputs in
# C:\gr2-spike. Successful artifacts are uploaded to the host before reuse.
for transient_name in \
    complete.marker build.log extractor.log error.log run.log \
    workflow.stdout.txt workflow.stderr.txt output.obj output.mtl output.json; do
    rm -f -- "$guest_dir/$transient_name"
done
cp -- "$script_dir/gr2_extract.cpp" "$guest_dir/gr2_extract.cpp"
cp -- "$script_dir/build_and_run.cmd" "$guest_dir/build_and_run.cmd"
cp -- "$script_dir/run_spike.ps1" "$guest_dir/run_spike.ps1"
cp -- "$client_root/bin/granny2.dll" "$guest_dir/granny2.dll"
cp -- "$client_root/extern/lib/granny24.lib" "$guest_dir/lib/granny24.lib"
cp -- "$client_root/extern/include/granny/granny.h" "$guest_dir/include/granny.h"
cp -- "$client_root/extern/include/granny/granny24.h" "$guest_dir/include/granny24.h"
cp -- "$sample_source" "$guest_dir/input.gr2"
cp -- "$script_dir/startup.cmd" "$startup_target"

sync
guestunmount "$mount_dir"
mounted=0
trap - EXIT INT TERM

check_ok=0
for check_attempt in {1..10}; do
    if qemu-img check "$overlay"; then
        check_ok=1
        break
    fi
    sleep 1
done
if (( check_ok == 0 )); then
    echo "The overlay remained locked or failed qemu-img check: $overlay" >&2
    exit 75
fi

echo "Prepared disposable GR2 spike overlay."
echo "Work directory: $work_dir"
echo "Overlay: $overlay"
echo "Base (read-only backing dependency): $base_image"
echo "Fixture: $sample_source"
echo "Next step (not run): $script_dir/boot_overlay.sh $overlay"
