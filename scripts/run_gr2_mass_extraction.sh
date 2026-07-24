#!/usr/bin/env bash
# Extracción masiva de GR2: procesa unidades pendientes de generated/gr2-mass/plan.json
# (generado por tools/build_gr2_mass_plan.py) reutilizando el pipeline probado de
# spikes/gr2_windows: overlay qcow2 desechable -> inyección -> boot (la VM se
# autoapaga al terminar) -> recuperación validada.
#
# SEGURIDAD: los scripts subyacentes ya se niegan a tocar nada si hay un QEMU
# corriendo (p. ej. otro agente usando la VM); este orquestador comprueba lo
# mismo antes de cada unidad y se detiene limpiamente.
#
# Uso:
#   scripts/run_gr2_mass_extraction.sh [--limit N] [--type rigid|character|all]
# Reanudable: el estado por unidad queda en plan.json (pending/running/done/failed).
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SPIKE_DIR="${PROJECT_ROOT}/spikes/gr2_windows"
MASS_DIR="${PROJECT_ROOT}/generated/gr2-mass"
PLAN="${MASS_DIR}/plan.json"
RAW_DIR="${MASS_DIR}/raw"
LOG="${MASS_DIR}/run.log"
BASE_IMAGE="${METIN2_VM_BASE:-/var/mnt/games/metin2-buildvm/win.qcow2}"
UPLOAD_SERVER="${METIN2_UPLOAD_SERVER:-/var/mnt/games/metin2-buildvm/upload_server.py}"
UNIT_TIMEOUT="${METIN2_GR2_UNIT_TIMEOUT:-2700}"  # 45 min por unidad

limit=0
type_filter="all"
while (( $# > 0 )); do
    case "$1" in
        --limit) limit="$2"; shift 2 ;;
        --type) type_filter="$2"; shift 2 ;;
        *) echo "Argumento desconocido: $1" >&2; exit 64 ;;
    esac
done

log() {
    printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG"
}

require_no_qemu() {
    local qemu_pattern='(^|/)(qemu-system-[^[:space:]]+|qemu-kvm)([[:space:]]|$)'
    if pgrep -f "$qemu_pattern" >/dev/null 2>&1; then
        log "VM ocupada (QEMU en ejecución, ¿otro agente?). Parada limpia; relanza cuando quede libre."
        exit 75
    fi
}

plan_update() {
    python3 - "$PLAN" "$1" "$2" <<'PY'
import json, sys
path, unit_id, status = sys.argv[1:4]
with open(path, encoding="utf-8") as handle:
    plan = json.load(handle)
for unit in plan["units"]:
    if unit["unit_id"] == unit_id:
        unit["status"] = status
with open(path, "w", encoding="utf-8") as handle:
    json.dump(plan, handle, ensure_ascii=False, indent=2, sort_keys=True)
    handle.write("\n")
PY
}

next_unit() {
    python3 - "$PLAN" "$type_filter" <<'PY'
import json, sys
path, type_filter = sys.argv[1:3]
with open(path, encoding="utf-8") as handle:
    plan = json.load(handle)
for unit in plan["units"]:
    if unit["status"] != "pending":
        continue
    if type_filter != "all" and unit["type"] != type_filter:
        continue
    print(unit["unit_id"] + "\t" + unit["type"] + "\t" + unit["spec"])
    break
PY
}

ensure_receiver() {
    if ss -ltn 2>/dev/null | grep -q ':8018 '; then
        return
    fi
    if [[ ! -f "$UPLOAD_SERVER" ]]; then
        log "Receptor de uploads ausente: $UPLOAD_SERVER"
        exit 69
    fi
    log "Arrancando receptor de artefactos en 127.0.0.1:8018"
    nohup python3 "$UPLOAD_SERVER" >>"${MASS_DIR}/upload-server.log" 2>&1 &
    echo $! > "${MASS_DIR}/upload-server.pid"
    sleep 1
    if ! ss -ltn 2>/dev/null | grep -q ':8018 '; then
        log "El receptor no llegó a escuchar en :8018"
        exit 69
    fi
}

# El NTFS de la imagen base está marcado unclean (ver OVERLAY.md): una overlay
# recién creada se monta solo-lectura y la inyección falla. Remedio documentado:
# arrancar una vez y apagar limpio. Se hace UNA vez sobre una "base templada"
# inmutable de la que cuelgan todas las overlays por unidad.
# Ruta REAL (sin symlinks): los prepare_*/recover_* comparan el backing file de
# qemu-img contra la ruta resuelta con realpath, así que el backing debe
# escribirse ya resuelto al crear cada overlay.
WARM_BASE="$(realpath -m -- "${MASS_DIR}/warm-base.qcow2")"

ensure_warm_base() {
    if [[ -f "${WARM_BASE}.ready" && -f "$WARM_BASE" ]]; then
        return
    fi
    require_no_qemu
    ensure_receiver
    log "Templando base: arranque único + apagado ACPI para limpiar el flag NTFS (~5 min)"
    local warm_dir warm_overlay socket qemu_pid waited
    warm_dir="$(mktemp -d /tmp/metin2-gr2-warm.XXXXXX)"
    warm_overlay="${warm_dir}/win-overlay.qcow2"
    socket="${warm_dir}/qemu-monitor.sock"
    qemu-img create -f qcow2 -F qcow2 -b "$BASE_IMAGE" "$warm_overlay" >/dev/null
    "${SPIKE_DIR}/boot_overlay.sh" "$warm_overlay" >>"$LOG" 2>&1 &
    qemu_pid=$!
    sleep 120
    waited=120
    while kill -0 "$qemu_pid" 2>/dev/null; do
        printf 'system_powerdown\n' | socat - "UNIX-CONNECT:${socket}" >/dev/null 2>&1 || true
        sleep 30
        waited=$((waited + 30))
        if (( waited > 900 )); then
            log "La base templada no se apagó en 15 min; abortando (proceso $qemu_pid)"
            kill "$qemu_pid" 2>/dev/null || true
            exit 1
        fi
    done
    if ! wait "$qemu_pid"; then
        log "El arranque de templado terminó con error; revisa $LOG"
        rm -rf -- "$warm_dir"
        exit 1
    fi
    mv -- "$warm_overlay" "$WARM_BASE"
    rm -rf -- "$warm_dir"
    touch "${WARM_BASE}.ready"
    log "Base templada lista e inmutable: $WARM_BASE"
}

if [[ ! -f "$PLAN" ]]; then
    echo "No existe $PLAN; ejecuta antes: python3 tools/build_gr2_mass_plan.py" >&2
    exit 66
fi
if [[ ! -f "$BASE_IMAGE" ]]; then
    echo "Imagen base de la VM ausente: $BASE_IMAGE" >&2
    exit 66
fi
for command_name in qemu-img socat timeout ss python3 pgrep; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Falta el comando requerido: $command_name" >&2
        exit 69
    fi
done
mkdir -p "$RAW_DIR"
ensure_warm_base

processed=0
while :; do
    if (( limit > 0 && processed >= limit )); then
        log "Límite --limit=$limit alcanzado."
        break
    fi
    unit_line="$(next_unit)"
    if [[ -z "$unit_line" ]]; then
        log "Sin unidades pendientes (tipo=$type_filter)."
        break
    fi
    IFS=$'\t' read -r unit_id unit_type unit_spec <<< "$unit_line"
    require_no_qemu
    ensure_receiver

    out_dir="${RAW_DIR}/${unit_id}"
    if [[ -e "$out_dir" ]]; then
        mv -- "$out_dir" "${out_dir}.old-$(date -u +%Y%m%dT%H%M%SZ)"
    fi
    work_dir="$(mktemp -d /tmp/metin2-gr2-mass.XXXXXX)"
    overlay="${work_dir}/win-overlay.qcow2"
    log "[$unit_id] overlay nuevo en $overlay (base templada)"
    qemu-img create -f qcow2 -F qcow2 -b "$WARM_BASE" "$overlay" >/dev/null

    plan_update "$unit_id" "running"
    status="failed"
    boot_reached=0
    if [[ "$unit_type" == "rigid" ]]; then
        prepare="${SPIKE_DIR}/prepare_batch_overlay.sh"
        recover="${SPIKE_DIR}/recover_batch_overlay.sh"
        spec_env="METIN2_GR2_BATCH_SPEC"
    else
        prepare="${SPIKE_DIR}/prepare_character_overlay.sh"
        recover="${SPIKE_DIR}/recover_character_overlay.sh"
        spec_env="METIN2_GR2_CHARACTER_SPEC"
    fi
    if env "$spec_env=$unit_spec" "METIN2_VM_BASE=$WARM_BASE" "$prepare" "$overlay" >>"$LOG" 2>&1; then
        log "[$unit_id] inyección OK; arrancando VM (timeout ${UNIT_TIMEOUT}s)"
        boot_reached=1
        if timeout --foreground "$UNIT_TIMEOUT" env "METIN2_VM_BASE=$WARM_BASE" "${SPIKE_DIR}/boot_overlay.sh" "$overlay" >>"$LOG" 2>&1; then
            log "[$unit_id] VM apagada; recuperando resultados"
            if env "METIN2_VM_BASE=$WARM_BASE" "$recover" "$overlay" "$out_dir" >>"$LOG" 2>&1; then
                status="done"
                # Assets rechazados por el extractor (p. ej. mallas deformables
                # mal clasificadas como rígidas) -> cuarentena explícita.
                python3 - "$out_dir/batch-summary.json" "${MASS_DIR}/quarantine.json" "$unit_id" <<'PY' | while read -r line; do log "[$unit_id] $line"; done
import json, sys
from pathlib import Path
summary_path, quarantine_path, unit_id = sys.argv[1:4]
try:
    summary = json.loads(Path(summary_path).read_text(encoding="utf-8-sig"))
except Exception as error:  # summary de personaje u otro esquema: no aplica
    raise SystemExit(0)
failed = [asset for asset in summary.get("assets", [])
          if isinstance(asset, dict) and asset.get("status") == "failed"]
if not failed:
    raise SystemExit(0)
quarantine = []
path = Path(quarantine_path)
if path.exists():
    quarantine = json.loads(path.read_text(encoding="utf-8"))
for asset in failed:
    quarantine.append({
        "unit": unit_id,
        "id": asset.get("id"),
        "source_physical": asset.get("source_physical"),
        "error": asset.get("error"),
    })
    print(f"CUARENTENA {asset.get('id')}: {asset.get('error')}")
path.write_text(json.dumps(quarantine, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
print(f"total en cuarentena: {len(quarantine)}")
PY
            else
                log "[$unit_id] recuperación falló"
            fi
        else
            log "[$unit_id] boot/extracción falló o superó el timeout"
        fi
    else
        log "[$unit_id] inyección falló"
    fi
    plan_update "$unit_id" "$status"
    if [[ "$status" == "done" ]]; then
        rm -rf -- "$work_dir"
        log "[$unit_id] DONE -> $out_dir"
        processed=$((processed + 1))
        continue
    fi
    # Cirugía para actores: si el extractor rechazó UN fichero concreto (p. ej.
    # una malla que no es animación), se extirpa del spec, va a cuarentena y la
    # unidad se reintenta, con presupuesto limitado por unidad.
    if [[ "$unit_type" == "character" && "$boot_reached" == 1 ]] && python3 - "$unit_spec" "${MASS_DIR}/quarantine.json" "$unit_id" "${MASS_DIR}/retries" <<'PY' | while read -r line; do log "[$unit_id] $line"; done
import glob, json, os, re, sys
from pathlib import Path
spec_path, quarantine_path, unit_id, retries_dir = sys.argv[1:5]
Path(retries_dir).mkdir(parents=True, exist_ok=True)
counter = Path(retries_dir) / f"{unit_id}.count"
tries = int(counter.read_text()) if counter.exists() else 0
if tries >= 8:
    print("presupuesto de reintentos agotado")
    raise SystemExit(1)
logs = sorted(glob.glob("/var/mnt/games/metin2-buildvm/out/gr2-character-*-error.log"), key=os.path.getmtime)
if not logs:
    print("sin evidencia de error de personaje")
    raise SystemExit(1)
import time
if time.time() - os.path.getmtime(logs[-1]) > 1800:
    print("la evidencia más reciente es vieja (>30 min); no se opera a ciegas")
    raise SystemExit(1)
error_text = Path(logs[-1]).read_text(encoding="utf-8-sig", errors="replace")
spec = json.loads(Path(spec_path).read_text(encoding="utf-8"))
# PowerShell trunca los paths largos por el medio ("gr2_extract_cha...nbiga.gr2"),
# así que se casan los fragmentos *.gr2 de la evidencia contra los ids del spec
# por igualdad o sufijo, y solo se opera con un candidato ÚNICO.
fragments = set(re.findall(r"([A-Za-z0-9_\-]{3,})\.gr2", error_text))
def matches(candidate_id):
    return any(
        fragment == candidate_id
        or candidate_id.endswith(fragment)
        or fragment.endswith(candidate_id)
        for fragment in fragments
    )
if matches(spec["model"]["id"]):
    print(f"el MODELO {spec['model']['id']} aparece en el error; requiere revisión manual")
    raise SystemExit(1)
candidates = [a["id"] for a in spec["animations"] if matches(a["id"])]
if len(candidates) != 1:
    print(f"candidatos no unívocos {candidates}; no se opera a ciegas")
    raise SystemExit(1)
bad_id = candidates[0]
keep = [a for a in spec["animations"] if a["id"] != bad_id]
if len(keep) == len(spec["animations"]) or not keep:
    print(f"no se puede extirpar {bad_id} (no está o dejaría el spec vacío)")
    raise SystemExit(1)
removed = [a for a in spec["animations"] if a["id"] == bad_id][0]
spec["animations"] = keep
Path(spec_path).write_text(json.dumps(spec, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
quarantine = json.loads(Path(quarantine_path).read_text(encoding="utf-8")) if Path(quarantine_path).exists() else []
first_line = error_text.strip().splitlines()[0] if error_text.strip() else ""
quarantine.append({"unit": unit_id, "id": bad_id,
                   "source_physical": removed.get("source_physical"), "error": first_line})
Path(quarantine_path).write_text(json.dumps(quarantine, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
counter.write_text(str(tries + 1))
print(f"CUARENTENA {bad_id}; reintento {tries + 1}/8")
PY
    then
        plan_update "$unit_id" "pending"
        rm -rf -- "$work_dir"
        log "[$unit_id] animación problemática extirpada; reintentando la unidad"
        continue
    fi
    log "[$unit_id] FAILED; overlay conservado en $work_dir para diagnóstico. Parando."
    exit 1
done

python3 - "$PLAN" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    plan = json.load(handle)
from collections import Counter
counts = Counter(unit["status"] for unit in plan["units"])
print("GR2_MASS_STATUS " + " ".join(f"{key}={value}" for key, value in sorted(counts.items())))
PY
log "Fin de la pasada."
