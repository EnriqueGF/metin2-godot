# Alpha 0.1 jugable: ejecución y evidencia

## Objetivo terminal

Esta Alpha no se considera terminada al renderizar un mapa. El recorrido de
aceptación exige servidor headless y persistencia, login/creación, una clase
jugable, las seis City1/City2, controles y colisión, dos jugadores, combate,
drop/inventario/equipo, NPC/tienda/quest, viaje y reconexión sin duplicaciones.

Target inicial: Linux y LAN local/privada. No se publica contenido o middleware
con derechos sin resolver.

## Estado verificable

| Área | Evidencia actual | Estado |
|---|---|---|
| Línea base | Commit local `cea1ee4`; fuentes 0.4.1 inmutables | Cumplido |
| Auditoría | 81/81 checks, 0 fallos, 4 avisos documentados | Cumplido |
| Terreno | R16/manifiesto determinista para los seis mapas | Cumplido para geometría de altura |
| Placements | 5.707 instancias, CRC/property y transform crudo convertidos | Cumplido estructuralmente |
| Visual temporal | MultiMesh marcado `migration_placeholder` por Building/Tree/Effect | Cumplido como sustituto explícito |
| Colisión/atributos | 6 grids, 28.311.552 celdas, paridad core y registro global | Cumplido para colisión estática |
| Controles/cámara | 52 checks: WASD/click, cámara, selección, predicción y adaptador wire | Cumplido localmente; falta transporte real |
| Servidor | 53 checks: protocolo v1, tick 20 Hz, autoridad, persistencia y reconnect | Núcleo cumplido; falta auth/transporte/gameplay |
| Contenido servidor | 4.879 reglas cargadas en catálogo estricto, Town y parejas de viaje | Cumplido como datos runtime; falta simulación |
| Login/personaje | Cuenta de prueba, creación y selección | Pendiente |
| Bucle jugable | Mob → combate → drop → inventario/equipo | Pendiente |
| NPC/tienda/quest | Compra, recompensa y flags persistidos | Pendiente |
| Online | Dos clientes, chat, interés y snapshots | Pendiente |
| Viajes | City1 ↔ City2 en los tres reinos | Pendiente |
| Reconexión | Persistencia y carrera de sesiones sin clon en test de dominio | Parcial; falta proceso/red real |
| Soak | 30 minutos con evidencia | Pendiente |

La tabla se actualiza solo con una prueba o recorrido ejecutado. “En
implementación” no cuenta como aceptación.

## Reproducir la base de contenido

Desde la raíz del proyecto:

```bash
python3 -m unittest discover -s tools/tests -v
python3 tools/audit_sources.py \
  --config config/source-layout.example.json \
  --output reports/source-audit.json
python3 tools/convert_city_terrain.py
python3 tools/convert_city_objects.py
python3 tools/convert_city_attributes.py
python3 tools/convert_city_server_content.py
```

Validar en Godot un manifiesto de objetos, sin construir visuales:

```bash
godot --headless --path godot \
  --script res://tools/validate_object_manifest.gd -- \
  ../generated/maps metin2_map_a1
```

Añadir `--build-visuals` crea los placeholders explícitos. El mismo comando debe
pasar para `metin2_map_a1`, `a3`, `b1`, `b3`, `c1` y `c3`.

Validar los seis grids y el puente de coordenadas globales usado por el servidor:

```bash
godot --headless --path godot \
  --script res://tools/validate_collision_registry.gd -- \
  --collision-content-root="$PWD/generated/maps"
godot --headless --path godot \
  --script res://tools/validate_city_content_catalog.gd -- \
  --content-root="$PWD/generated/maps"
```

Ejecutar los contratos cliente/servidor actuales:

```bash
godot --headless --path godot \
  --script res://client/tests/client_controls_test_runner.gd
godot --headless --path godot \
  --script res://server/tests/run_server_foundation_tests.gd
godot --headless --path godot \
  --script res://integration/tests/run_movement_contract_test.gd -- \
  --collision-content-root="$PWD/generated/maps"
```

## Contratos que no se pueden degradar

- Posición persistida y transmitida en unidades enteras Metin2; Godot usa una
  vista local centrada.
- El cliente emite intención. El servidor valida secuencia, velocidad,
  colisión, propiedad, cooldown y resultado.
- Los comandos y snapshots llevan versión y límites; no se deserializan objetos
  Godot arbitrarios desde red.
- Persistencia detrás de una interfaz, con escritura atómica/idempotencia.
- Cada placeholder lleva marcador visible y entrada de deuda; nunca sustituye
  lógica jugable.
- Los outputs propietarios siguen bajo `generated/` y fuera de Git.

## Gates de integración

1. **World gate:** seis terrenos, placements y atributos consultables con
   coordenadas coherentes.
2. **Movement gate:** un cliente genera intención y el servidor devuelve una
   posición validada/reconciliable.
3. **Session gate:** login, creación, selección, desconexión y reconexión
   persistentes.
4. **Gameplay gate:** combate, muerte/respawn, drop, pickup y equipo
   autoritativos.
5. **Content gate:** NPC, tienda, quest y viaje en cada pareja City1/City2.
6. **Multiplayer gate:** dos clientes ven estado, movimiento, chat y combate.
7. **Release gate:** script de arranque limpio, matriz completa y soak de 30
   minutos sin corrupción ni duplicación.
