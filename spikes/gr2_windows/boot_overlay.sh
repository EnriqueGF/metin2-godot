#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
expected_base="${METIN2_VM_BASE:-/var/mnt/games/metin2-buildvm/win.qcow2}"

usage() {
    echo "Usage: $0 /absolute/path/to/win-overlay.qcow2 [vnc-display]" >&2
    echo "The host artifact receiver on 127.0.0.1:8018 must already be running." >&2
}

if (( $# < 1 || $# > 2 )); then
    usage
    exit 64
fi

for command_name in qemu-img qemu-system-x86_64 fuser realpath ss pgrep grep sed; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 69
    fi
done

overlay="$(realpath -e -- "$1")"
expected_base="$(realpath -e -- "$expected_base")"
vnc_display="${2:-8}"
if [[ ! "$vnc_display" =~ ^[0-9]{1,2}$ ]]; then
    echo "VNC display must be an integer from 0 through 99." >&2
    exit 64
fi

qemu_pattern='(^|/)(qemu-system-[^[:space:]]+|qemu-kvm)([[:space:]]|$)'
if pgrep -f "$qemu_pattern" >/dev/null 2>&1; then
    echo "Refusing to boot while another QEMU VM is running." >&2
    pgrep -a -f "$qemu_pattern" >&2 || true
    exit 75
fi
if fuser -s "$overlay" || fuser -s "$expected_base"; then
    echo "Refusing to boot because the overlay or its expected base is in use." >&2
    exit 75
fi

overlay_info="$(qemu-img info -- "$overlay")"
if ! grep -q '^file format: qcow2$' <<< "$overlay_info"; then
    echo "Overlay is not qcow2: $overlay" >&2
    exit 65
fi
backing_descriptor="$(sed -n 's/^backing file: //p' <<< "$overlay_info")"
if [[ -z "$backing_descriptor" ]]; then
    echo "Refusing to boot a qcow2 without a backing file: $overlay" >&2
    exit 65
fi
backing_path="$(sed 's/ (actual path:.*$//' <<< "$backing_descriptor")"
if [[ "$backing_path" = /* ]]; then
    backing_path="$(realpath -e -- "$backing_path")"
else
    backing_path="$(realpath -e -- "$(dirname -- "$overlay")/$backing_path")"
fi
if [[ "$backing_path" != "$expected_base" ]]; then
    echo "Overlay has an unexpected backing file: $backing_path" >&2
    echo "Expected: $expected_base" >&2
    exit 65
fi

vnc_port=$((5900 + vnc_display))
if ss -H -ltn "sport = :$vnc_port" | grep -q .; then
    echo "VNC port is already in use: 127.0.0.1:$vnc_port" >&2
    exit 75
fi
if ! ss -H -ltn 'sport = :8018' | grep -q .; then
    echo "Artifact receiver is not listening on host port 8018." >&2
    echo "Start it first: python3 /var/mnt/games/metin2-buildvm/upload_server.py" >&2
    exit 69
fi

work_dir="$(dirname -- "$overlay")"
monitor_socket="$work_dir/qemu-monitor.sock"
if [[ -e "$monitor_socket" ]]; then
    echo "Monitor socket already exists; use a fresh work directory: $monitor_socket" >&2
    exit 73
fi
if (( ${#monitor_socket} > 100 )); then
    echo "Monitor socket path is too long; prepare the overlay below /tmp." >&2
    exit 73
fi

echo "Booting disposable overlay: $overlay"
echo "Diagnostic VNC endpoint: 127.0.0.1:$vnc_port"
echo "No installer or config ISO is attached. QEMU remains in the foreground."

exec qemu-system-x86_64 \
    -enable-kvm \
    -machine q35 \
    -cpu host \
    -smp 8 \
    -m 10240 \
    -drive "file=$overlay,format=qcow2,if=ide,cache=none" \
    -nic user,model=e1000 \
    -display none \
    -vnc "127.0.0.1:$vnc_display" \
    -monitor "unix:$monitor_socket,server=on,wait=off" \
    -boot order=c,menu=off \
    -no-reboot \
    -rtc base=localtime
