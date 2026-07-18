#!/usr/bin/env bash
# Lanzador combinado de la Alpha: arranca el servidor autoritativo local y,
# cuando está listo, abre el cliente. Al cerrar el cliente, para el servidor.
# Fail-closed: si el servidor no llega a estar listo, aborta con un mensaje claro.
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_SCRIPT="${PROJECT_ROOT}/scripts/run_alpha_server.sh"
CLIENT_SCRIPT="${PROJECT_ROOT}/scripts/run_alpha_client.sh"

# Resuelve el binario de Godot: variable de entorno > PATH > ~/.local/bin.
if [[ -z "${GODOT_BIN:-}" ]]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT_BIN="godot"
  elif [[ -x "${HOME}/.local/bin/godot" ]]; then
    GODOT_BIN="${HOME}/.local/bin/godot"
  else
    printf 'No se encuentra Godot. Instálalo o exporta GODOT_BIN.\n' >&2
    exit 127
  fi
fi
export GODOT_BIN

SERVER_HOST="${SERVER_HOST:-127.0.0.1}"
SERVER_PORT="${SERVER_PORT:-13000}"
READY_TOKEN="METIN2_NETWORK_SERVER_READY"
READY_TIMEOUT_SECONDS="${READY_TIMEOUT_SECONDS:-60}"

SERVER_LOG="$(mktemp -t metin2-alpha-server.XXXXXX.log)"
SERVER_PID=""

cleanup() {
  if [[ -n "${SERVER_PID}" ]] && kill -0 "${SERVER_PID}" 2>/dev/null; then
    kill -TERM "${SERVER_PID}" 2>/dev/null || true
    # Espera breve a que el servidor persista y cierre limpiamente.
    for _ in $(seq 1 20); do
      kill -0 "${SERVER_PID}" 2>/dev/null || break
      sleep 0.2
    done
    kill -KILL "${SERVER_PID}" 2>/dev/null || true
  fi
  rm -f "${SERVER_LOG}" 2>/dev/null || true
}
trap cleanup INT TERM EXIT

printf 'Arrancando servidor Alpha en %s:%s...\n' "${SERVER_HOST}" "${SERVER_PORT}"
SERVER_HOST="${SERVER_HOST}" SERVER_PORT="${SERVER_PORT}" \
  "${SERVER_SCRIPT}" >"${SERVER_LOG}" 2>&1 &
SERVER_PID="$!"

# Espera activa a que el servidor imprima su línea de "listo".
ready=0
for _ in $(seq 1 $(( READY_TIMEOUT_SECONDS * 5 )) ); do
  if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
    break
  fi
  if grep -q "${READY_TOKEN}" "${SERVER_LOG}" 2>/dev/null; then
    ready=1
    break
  fi
  sleep 0.2
done

if [[ "${ready}" -ne 1 ]]; then
  printf 'El servidor no llegó a estar listo. Últimas líneas del log:\n' >&2
  tail -n 20 "${SERVER_LOG}" >&2 || true
  exit 70
fi

printf 'Servidor listo. Abriendo cliente...\n'
status=0
SERVER_HOST="${SERVER_HOST}" SERVER_PORT="${SERVER_PORT}" \
  "${CLIENT_SCRIPT}" "$@" || status="$?"

printf 'Cliente cerrado (estado %s). Parando servidor.\n' "${status}"
exit "${status}"
