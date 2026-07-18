#!/usr/bin/env bash
# Ejecuta ciclos de extracción de personaje (inyectar → arrancar → recuperar)
# para varios specs en una overlay ya validada. Cada ciclo limpia el payload
# de personaje anterior de la overlay; nunca toca la base.
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
project_root="$(cd -- "${script_dir}/../.." && pwd -P)"
overlay="${1:?uso: $0 overlay.qcow2 spec1.json [spec2.json ...]}"
shift

for spec in "$@"; do
    spec_path="$(realpath -e -- "$spec")"
    character_id="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['character_id'])" "$spec_path")"
    output_dir="${project_root}/generated/gr2-spike/${character_id}-character"
    if [[ -e "$output_dir" ]]; then
        echo "SKIP ${character_id}: ya recuperado en ${output_dir}"
        continue
    fi
    echo "=== ciclo ${character_id} ==="
    mount_dir="$(mktemp -d --tmpdir="$(dirname -- "$overlay")" cycle-mnt.XXXXXX)"
    guestmount -a "$overlay" -i --rw "$mount_dir"
    rm -rf -- "$mount_dir/gr2-character"
    sync
    guestunmount "$mount_dir"
    rmdir -- "$mount_dir"
    METIN2_GR2_CHARACTER_SPEC="$spec_path" \
        bash "$script_dir/prepare_character_overlay.sh" "$overlay"
    bash "$script_dir/boot_overlay.sh" "$overlay" 8
    bash "$script_dir/recover_character_overlay.sh" "$overlay" "$output_dir"
    echo "=== ${character_id} recuperado ==="
done
echo "CYCLES_DONE"
