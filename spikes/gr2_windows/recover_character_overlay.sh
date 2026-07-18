#!/usr/bin/env bash
set -euo pipefail

base_image="${METIN2_VM_BASE:-/var/mnt/games/metin2-buildvm/win.qcow2}"

if (( $# != 2 )); then
    echo "Usage: $0 /absolute/path/to/stopped-overlay.qcow2 /new/output/directory" >&2
    echo "Recovers the completed character batch read-only; it never removes the overlay." >&2
    exit 64
fi

for command_name in qemu-img guestmount guestunmount fuser realpath cp sync pgrep grep mktemp; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 69
    fi
done
qemu_pattern='(^|/)(qemu-system-[^[:space:]]+|qemu-kvm)([[:space:]]|$)'
if pgrep -f "$qemu_pattern" >/dev/null 2>&1; then
    echo "Refusing recovery while QEMU is running." >&2
    exit 75
fi

base_image="$(realpath -e -- "$base_image")"
overlay="$(realpath -e -- "$1")"
output_parent="$(realpath -e -- "$(dirname -- "$2")")"
output_dir="${output_parent}/$(basename -- "$2")"
if [[ -e "$output_dir" ]]; then
    echo "Output directory must not exist: $output_dir" >&2
    exit 73
fi
if fuser -s "$overlay" || fuser -s "$base_image"; then
    echo "Overlay or base is still in use." >&2
    exit 75
fi
overlay_info="$(qemu-img info -- "$overlay")"
if ! grep -q '^file format: qcow2$' <<< "$overlay_info" ||
   ! grep -Fq "backing file: $base_image" <<< "$overlay_info"; then
    echo "Overlay has an unexpected backing dependency." >&2
    exit 65
fi
qemu-img check "$overlay"

mount_dir="$(mktemp -d --tmpdir="$(dirname -- "$overlay")" gr2-recover-mnt.XXXXXX)"
mounted=0
cleanup() {
    if (( mounted == 1 )); then
        guestunmount "$mount_dir" || true
    fi
    rmdir -- "$mount_dir" 2>/dev/null || true
}
trap cleanup EXIT INT TERM
guestmount -a "$overlay" -i --ro "$mount_dir"
mounted=1
guest_dir="$mount_dir/gr2-character"
if [[ "$(tr -d '\r\n' < "$guest_dir/managed.marker")" != 'metin2-character-gr2-batch-v1' ]]; then
    echo "Overlay does not contain the managed character batch payload." >&2
    exit 65
fi
if [[ ! -f "$guest_dir/complete.marker" || ! -f "$guest_dir/batch-summary.json" ]]; then
    echo "Character batch did not complete; inspect $guest_dir/error.log manually." >&2
    exit 65
fi

mkdir -- "$output_dir"
cp -a -- "$guest_dir/outputs" "$output_dir/raw"
cp -- "$guest_dir/batch.json" "$output_dir/batch.json"
cp -- "$guest_dir/batch-summary.json" "$output_dir/batch-summary.json"
cp -- "$guest_dir/build.log" "$output_dir/build.log"
cp -- "$guest_dir/batch-run.log" "$output_dir/batch-run.log"
if [[ -f "$guest_dir/error.log" ]]; then
    cp -- "$guest_dir/error.log" "$output_dir/error.log"
fi

guestunmount "$mount_dir"
mounted=0
trap - EXIT INT TERM
rmdir -- "$mount_dir" 2>/dev/null || true
qemu-img check "$overlay"
echo "Recovered Warrior character batch: $output_dir"
echo "Overlay preserved: $overlay"
