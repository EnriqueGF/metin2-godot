#!/usr/bin/env bash
# Ayudante para capturar las referencias golden desde el CLIENTE ORIGINAL 0.4.1.
#
# El input sintético (xdotool/ydotool) no llega a la ventana Proton/XWayland en
# esta sesión Wayland, así que la navegación por menús debe hacerse a mano. Este
# script solo automatiza la parte reproducible: arrancar el stack original,
# lanzar el cliente y capturar la ventana en el momento que se le indique.
#
# Uso:
#   scripts/capture_client_goldens.sh start        # arranca servidor + cliente
#   scripts/capture_client_goldens.sh shot NOMBRE  # captura la ventana -> reference/NOMBRE.png
#   scripts/capture_client_goldens.sh stop         # apaga cliente y servidor
#
# Cuenta de prueba creada en el servidor original: golden / goldenpass1
set -euo pipefail

CLIENT_BIN="${METIN2_CLIENT_BIN:-/var/mnt/games/Metin2/source/client-0.4.1/bin}"
DEPLOY_DIR="${METIN2_DEPLOY_DIR:-/var/mnt/games/Metin2/Metin2 test/metin2-deploy}"
REF_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/source-assets/visual-goldens/reference"
DISPLAY_ID="${DISPLAY:-:0}"

case "${1:-}" in
  start)
    ( cd "$DEPLOY_DIR" && docker compose up -d )
    echo "Esperando puertos 11000 y 13000..."
    for _ in $(seq 1 60); do
      if timeout 2 bash -c '</dev/tcp/127.0.0.1/11000' 2>/dev/null \
        && timeout 2 bash -c '</dev/tcp/127.0.0.1/13000' 2>/dev/null; then
        echo "Servidor original listo."
        break
      fi
      sleep 2
    done
    ( cd "$CLIENT_BIN" \
      && WINEPREFIX="${WINEPREFIX:-$HOME/.local/share/metin2-prefix}" \
         GAMEID="${GAMEID:-umu-metin2}" PROTON_VERB=run \
         umu-run ./metin2.exe >/tmp/metin2-original-client.log 2>&1 & )
    echo "Cliente original lanzado. Navega a mano: servidor CH1 -> golden/goldenpass1"
    echo "-> luego crea/entra y usa 'shot NOMBRE' en cada escena."
    ;;
  shot)
    name="${2:?uso: shot NOMBRE}"
    mkdir -p "$REF_DIR"
    wid="$(DISPLAY="$DISPLAY_ID" xdotool search --name '^Metin2$' | head -1)"
    [ -n "$wid" ] || { echo "Ventana Metin2 no encontrada." >&2; exit 1; }
    DISPLAY="$DISPLAY_ID" import -window "$wid" "$REF_DIR/${name}.png"
    echo "Capturado -> $REF_DIR/${name}.png"
    ;;
  stop)
    pkill -f metin2.exe 2>/dev/null || true
    ( cd "$DEPLOY_DIR" && docker compose down )
    echo "Cliente y servidor originales detenidos."
    ;;
  *)
    echo "Uso: $0 {start|shot NOMBRE|stop}" >&2
    exit 64
    ;;
esac
