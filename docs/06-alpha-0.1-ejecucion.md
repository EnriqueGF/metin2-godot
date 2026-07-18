# Alpha 0.1 jugable: ejecución y evidencia

## Estado y alcance de este runbook

La composición real de servidor, ENet, cliente online, contenido y persistencia
agregada ya existe. Este documento explica cómo preparar el contenido y abrir
una partida manual. Eso no equivale todavía a aprobar la Alpha: el E2E completo
y el soak de 30 minutos permanecen pendientes de una ejecución y evidencia
aceptadas en la raíz del proyecto.

El target de este corte es Linux, primero en localhost y después, de forma
explícita, en una LAN privada y de confianza. ENet no cifra credenciales ni
sesiones; no se debe exponer este servidor a Internet.

## Prerrequisitos

- Linux con Bash, Python 3 y Godot `4.7.stable` disponible como `godot`. Puede
  indicarse otro ejecutable compatible mediante `GODOT_BIN`.
- Repositorio situado en una ruta escribible y espacio para los artefactos
  locales bajo `generated/`.
- Fuentes 0.4.1 locales, no incluidas en Git:
  - cliente/assets en `/var/mnt/games/Metin2/source/client-0.4.1`, commit
    `bb19e9abda71c4545d35a3f9bf8cfedf3ce3c7b7`;
  - servidor/gamefiles en `/var/mnt/games/Metin2/source/server-0.4.1`, commit
    `7ee9c84bd348b94326aeaa7d6bbb2c8c6ca34318`.
- `config/source-layout.example.json` debe describir esas rutas. El helper
  actual de preparación usa expresamente ese fichero; no descarga fuentes ni
  copia assets propietarios al repositorio.

Comprobación inicial:

```bash
godot --version
python3 --version
test -d /var/mnt/games/Metin2/source/client-0.4.1
test -d /var/mnt/games/Metin2/source/server-0.4.1
```

## 1. Preparar el contenido local

Desde la raíz del repositorio:

```bash
./scripts/prepare_alpha_content.sh
```

El script audita las fuentes y dependencias, convierte terreno, objetos,
atributos y contenido servidor, valida colisión/catálogo y comprueba los seis
mapas con Godot. El resultado esperado termina en:

```text
METIN2_ALPHA_CONTENT_READY root=.../generated/maps maps=6
```

`generated/` está ignorado por Git. Los scripts de servidor y cliente fallan
cerrado si no encuentran allí los manifiestos requeridos. Para usar otro output
local hay que pasar el mismo `CONTENT_ROOT` a preparación, servidor y clientes:

```bash
CONTENT_ROOT=/ruta/absoluta/maps ./scripts/prepare_alpha_content.sh
```

## 2. Arrancar servidor y clientes

En una primera terminal:

```bash
./scripts/run_alpha_server.sh
```

El servidor escucha por defecto en `127.0.0.1:13000`, carga los seis mapas,
crea de forma idempotente las cuentas Alpha y muestra
`METIN2_NETWORK_SERVER_READY` cuando está preparado.

En una segunda terminal:

```bash
./scripts/run_alpha_client.sh
```

Para abrir dos ventanas contra el mismo servidor:

```bash
./scripts/run_alpha_two_clients.sh
```

Las posiciones iniciales de las ventanas pueden cambiarse con
`FIRST_CLIENT_POSITION=X,Y` y `SECOND_CLIENT_POSITION=X,Y`. Para una ejecución
sin ventana destinada solo a diagnóstico puede usarse
`GODOT_CLIENT_HEADLESS=1`.

Credenciales visibles y sembradas por el runtime:

| Cuenta | Contraseña |
| --- | --- |
| `alpha_test` | `alpha-pass-01` |
| `beta_test` | `beta-pass-02` |

La UI rellena inicialmente la cuenta `alpha_test`. En la segunda ventana se
deben escribir manualmente las credenciales de `beta_test` para probar dos
cuentas independientes.

Variables útiles:

```bash
SERVER_PORT=13001 ./scripts/run_alpha_server.sh
SERVER_PORT=13001 ./scripts/run_alpha_client.sh
CONTENT_ROOT=/ruta/absoluta/maps ./scripts/run_alpha_server.sh
```

Servidor y clientes deben compartir puerto y raíz de contenido.

## 3. Login, creación y selección

1. Entrar con una de las cuentas de prueba.
2. Si el roster está vacío, escribir un nombre de 2 a 24 bytes ASCII
   alfanuméricos o `_`.
3. Elegir reino 1, 2 o 3 y pulsar **Crear Warrior en reino seleccionado**.
4. Seleccionar el personaje del roster y pulsar
   **Entrar con personaje seleccionado**.

Warrior/Guerrero es la única clase de esta Alpha. Una cuenta admite como máximo
cuatro personajes. La posición, HP, Yang, inventario, equipo, quest, mapa y
secuencias se restauran desde un único agregado persistente.

## 4. Controles y acciones de la UI

- `WASD`: movimiento relativo a la cámara; el cliente solo envía intención y
  el servidor valida velocidad y colisión.
- Clic en suelo: movimiento dirigido provisional.
- Botón central arrastrado: orbitar cámara. Rueda: zoom.
- Clic en mob: seleccionar objetivo. `Espacio` o **Atacar**: solicitar ataque.
- Clic en drop: solicitar recogida; también existe **Recoger seleccionado**.
- Inventario: **Usar** pociones y **Equipar** objetos compatibles. El panel de
  equipo permite **Desequipar** `weapon` o `body`.
- Clic en NPC 9003: abre la ventana de la Tienda General (poción 27001 o
  espada 10); se cierra al perder la selección. Distancia, precio, Yang e
  inventario se validan en servidor.
- Clic en Guardián 20354: habilita la interacción de misión desde la ventana
  Personaje. La guía muestra el Guardián, la Tienda y el Perro Salvaje más
  cercanos.
- HUD canónico: taskbar original con gauges HP/SP/ST, quickslots, minimapa con
  radar (mobs rojos, NPC amarillos, drops cian) y chat transparente. Los
  botones de la derecha abren las ventanas Personaje (equipo, misión, atacar y
  recoger), Inventario y Sistema (viaje City1 ↔ City2).
- Chat: escribir en la línea inferior transparente y pulsar Intro o el botón
  de enviar. Solo lo ven personajes seleccionados del mismo mapa, incluido el
  emisor.

Para pruebas y capturas existe un flujo automático opcional del cliente:

```bash
./scripts/run_alpha_client.sh -- --auto-flow=NombreHeroe
./scripts/run_alpha_client.sh -- --auto-flow=OtroHeroe:beta_test:beta-pass-02
```

Hace login con la cuenta indicada (o la precargada), crea el Guerrero si el
roster está vacío y entra al mundo sin interacción manual.

Los ACK de acciones no contienen estado privado. HP, inventario, equipo, quest,
mapa y entidades cambian únicamente al recibir selección o snapshot
autoritativo.

## Seis ciudades y parejas de viaje

| Reino | City1 | City2 | Manifiestos |
| ---: | ---: | ---: | --- |
| 1, Shinsoo | mapa `1` | mapa `3` | `metin2_map_a1` ↔ `metin2_map_a3` |
| 2, Chunjo | mapa `21` | mapa `23` | `metin2_map_b1` ↔ `metin2_map_b3` |
| 3, Jinno | mapa `41` | mapa `43` | `metin2_map_c1` ↔ `metin2_map_c3` |

Movimiento, mobs, NPC, drops y chat usan interés por mapa. El viaje no permite
cruzar a la pareja de otro reino.

## Datos persistentes y reinicio limpio

El servidor usa por defecto `SERVER_DATA_ROOT=user://metin2-server` y muestra la
ruta Linux resuelta en la línea `METIN2_NETWORK_SERVER_READY data=...`. Dentro
crea:

- `accounts.json`, con salt/hash y roster;
- `character-aggregates/`, un JSON atómico por personaje.

Para pruebas manuales reproducibles es preferible elegir una raíz nueva y
explícita en vez de borrar el perfil habitual:

```bash
SERVER_DATA_ROOT=/tmp/metin2-alpha-manual-01 \
  ./scripts/run_alpha_server.sh
```

Detener el servidor ordenadamente guarda los agregados. Para un reinicio limpio,
detenerlo y arrancar con otra ruta vacía, por ejemplo
`/tmp/metin2-alpha-manual-02`. Reutilizar la misma ruta verifica persistencia y
reconexión; usar una ruta distinta empieza con roster vacío, aunque las dos
cuentas de prueba vuelven a sembrarse.

## LAN privada: opt-in obligatorio

Un bind no loopback se rechaza salvo autorización explícita:

```bash
ALLOW_NON_LOOPBACK=1 \
SERVER_BIND=0.0.0.0 \
SERVER_PORT=13000 \
  ./scripts/run_alpha_server.sh
```

En cada equipo cliente de la LAN:

```bash
SERVER_HOST=192.168.1.50 \
SERVER_PORT=13000 \
  ./scripts/run_alpha_client.sh
```

Sustituir la IP por la dirección privada real del servidor y permitir solo el
UDP elegido en el firewall. `ALLOW_NON_LOOPBACK=1` no añade cifrado, TLS,
protección de contraseñas ni seguridad para Internet.

## Evidencia automatizada aceptada

Los recuentos actuales que puede citar este corte son:

| Área | Comando | Evidencia |
| --- | --- | ---: |
| Conversores Python | `python3 -m unittest discover -s tools/tests -v` | 32 |
| Controles cliente | `godot --headless --path godot --script res://client/tests/client_controls_test_runner.gd` | 54 |
| Foundation servidor | `godot --headless --path godot --script res://server/tests/run_server_foundation_tests.gd` | 62 |
| Repositorio agregado | `godot --headless --path godot --script res://server/tests/aggregate_repository_test_runner.gd` | 43 |
| Dominio gameplay | `godot --headless --path godot --script res://server/tests/run_gameplay_domain_tests.gd` | 117 |
| Coordinador | `godot --headless --path godot --script res://server/tests/run_authoritative_game_coordinator_tests.gd` | 620 |
| ENet legacy | `godot --headless --path godot --script res://server/tests/run_enet_session_tests.gd` | 74 |
| Gateway coordinador | `godot --headless --path godot --script res://server/tests/run_enet_gameplay_gateway_tests.gd` | 133 |
| Cliente online | `godot --headless --path godot --script res://client/online/tests/run_online_client_tests.gd` | 322 |
| Composición runtime | `./scripts/test_alpha_runtime_boot.sh` | 26 |

Los números son comprobaciones/aserciones propias de cada runner, no deben
sumarse como si fueran casos homogéneos. Como gate adicional:

```bash
godot --headless --editor --path godot --quit
git diff --check
```

## Gates E2E y soak: evidencia aceptada

Ambos gates se ejecutaron con el worktree actual (2026-07-18) y pasaron:

```bash
./scripts/test_alpha_all.sh
# ... METIN2_ALPHA_ONLINE_E2E_OK checks=308 maps=6 mobs=117 npcs=9
# METIN2_ALPHA_ALL_TESTS_OK

SOAK_SECONDS=1800 ./scripts/run_alpha_soak.sh
# METIN2_ALPHA_SOAK_OK seconds=1800.000 moves=18000 chats=2400
#   chat_events=4756 movement_snapshots=35956 gameplay_snapshots=35965
#   reconnects=29 autosaves=62 max_inbox=3 max_movement_gap_ms=994
#   max_gameplay_gap_ms=897
```

El E2E cubre dos clientes, combate, drop/inventario/equipo, NPC/tienda/quest,
los seis mapas, persistencia y reconexión/rebind sin clon; el soak mantiene 30
minutos reales de carga con autosave y colas acotadas, ya con el sobre `M2GZ`
comprimiendo los snapshots bajo el MTU. Ejecutados también, el mismo día, la
prueba manual reproducible de dos clientes reales concurrentes con capturas
(`generated/screenshots/two-clients-a.png` / `two-clients-b.png`).

## Verificación contra el cliente original

El juego 0.4.1 original se ejecuta localmente para comparar (servidor docker +
cliente Proton). `scripts/capture_client_goldens.sh {start|shot NOMBRE|stop}`
arranca el stack y captura la ventana; la navegación de menús es manual porque
el input sintético no llega a Proton bajo Wayland (ver
`source-assets/visual-goldens/reference/`, ignorado por Git).

Evidencia registrada (2026-07-18): el fondo de la pantalla de intro del cliente
Godot coincide con el cliente original con MAE 2,4/255 sobre la región de arte
superior (`compare_visual_golden.py compare`), y la comparación lado a lado
(`generated/reports/screenshots/intro-parity-side-by-side.png`) confirma título,
arte, marcos y logos idénticos; el board de login y el teclado virtual dorado
reproducen el layout canónico de `loginwindow.py`. Las referencias de las seis
ciudades quedan pendientes de captura manual (el cliente original necesita
navegación con ratón físico que esta sesión no puede sintetizar).

## Estado visual actual

- El jugador local, el remoto y las pantallas select/create usan el Guerrero
  canónico skinned (75 huesos) con animaciones muestreadas de los GR2
  originales: intro wait/selected/not_selected, wait, walk, run, attack,
  damage, dead y pick_up.
- Las ciudades están pobladas con contenido autoritativo canónico: 117 perros
  salvajes, 75 NPCs (tiendas de armas/armaduras/general, hoteleros, herrero,
  ancianos, alquimista, aldeanos y las 24 patrullas de guardia con lanza, una
  tanda por reino) y las 65 piedras Metin destructibles (vnums 8001-8007). Cada
  uno usa su modelo canónico animado extraído del cliente.
- Terreno con splat canónico (tile.raw + textureset + shadowmap horneado),
  agua real por sector, niebla/luz del `.msenv` y cénit del gradiente
  canónico del SkyBox por mapa.
- 5.635 de 5.707 placements (98,7%) usan geometría canónica convertida: 237
  assets GR2 en tres lotes y las 31 especies SpeedTree reales (2.092
  árboles con corteza, frondas y hojas del composite de zona).
- Los 49 efectos MSE se representan con sustitutos de partículas por clase
  (fuegos, puertas de viaje azules, hojas al viento), registrados como
  placeholders con su recurso .mse.
- Audio canónico: tema de campo en las seis ciudades (musicinfo.py), música
  de login/selección registrada, clicks de UI, pasos, espada y sonidos del
  perro, validados por hash.
- Login español con teclado virtual canónico (51 teclas barajadas por sesión,
  shift y símbolos).

## Placeholders y deuda conocida

- Drops usan presentación geométrica etiquetada.
- Paridad exacta de partículas MSE pendiente (los sustitutos conservan el
  significado, no el aspecto exacto).
- Hojas SpeedTree estáticas: sin viento ni billboard; un árbol
  (b1_pagodatree_rt2) procede de una única extracción porque SpeedTree lo
  aleatoriza entre ejecuciones.
- 23 placements del único GR2 que el propio Granny rechaza como corrupto
  (`sign.gr2`) siguen como placeholder.
- Los goldens visuales (`config/visual-goldens.v1.json`) están listos pero las
  referencias deben capturarse del cliente original en local
  (`source-assets/visual-goldens/reference/`); el gate falla cerrado sin ellas.
- Permanecen reglas `ALPHA_PLACEHOLDER_` para balance, IA, drops, precios y
  adaptación introductoria de quest. No representan paridad exacta con 0.4.1.
- Solo existe Warrior; faltan las demás clases y sus sistemas.
- El click-to-move y la presentación de colisión son provisionales; la
  autoridad sigue en el servidor.
- ENet carece de cifrado y de rate limiting por IP/cuenta para producción.
- Los paquetes de servidor por encima de 1.200 bytes viajan comprimidos en un
  sobre `M2GZ` (gzip con tamaño validado antes de inflar), de modo que los
  snapshots caben en el MTU de 1.392 bytes; la paginación/delta por vista
  sigue siendo deseable para producción.
