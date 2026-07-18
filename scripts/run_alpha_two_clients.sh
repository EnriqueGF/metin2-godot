#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT_SCRIPT="${PROJECT_ROOT}/scripts/run_alpha_client.sh"
FIRST_PID=""
SECOND_PID=""

cleanup() {
  for child_pid in "${FIRST_PID}" "${SECOND_PID}"; do
    if [[ -n "${child_pid}" ]] && kill -0 "${child_pid}" 2>/dev/null; then
      kill -TERM "${child_pid}" 2>/dev/null || true
    fi
  done
}
trap cleanup INT TERM EXIT

printf 'Iniciando dos clientes Alpha contra %s:%s.\n' \
  "${SERVER_HOST:-127.0.0.1}" "${SERVER_PORT:-13000}"
CLIENT_WINDOW_POSITION="${FIRST_CLIENT_POSITION:-20,40}" \
  "${CLIENT_SCRIPT}" "$@" &
FIRST_PID="$!"
CLIENT_WINDOW_POSITION="${SECOND_CLIENT_POSITION:-680,80}" \
  "${CLIENT_SCRIPT}" "$@" &
SECOND_PID="$!"

status=0
wait "${FIRST_PID}" || status="$?"
FIRST_PID=""
wait "${SECOND_PID}" || status="$?"
SECOND_PID=""
exit "${status}"
