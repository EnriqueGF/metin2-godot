# Gameplay autoritativo Alpha 0.1

Estado: implementado, conectado al runtime real, transporte ENet, sesiones y
repositorio agregado. El servidor de red compone colisión, catálogo de contenido,
coordinador, persistencia y gateway; el cliente real consume selección y
snapshots privados mediante el adaptador online.

Este estado de integración no aprueba por sí solo la release. El recorrido E2E
completo y el soak de 30 minutos siguen pendientes de evidencia aceptada. Para
preparar contenido, arrancar procesos y consultar todos los gates, véase el
[runbook de la Alpha 0.1](06-alpha-0.1-ejecucion.md).

## Composición en ejecución

En modo `--server-network`, `ServerRuntime` construye:

1. `JsonFileAccountRepository` y cuentas Alpha explícitas;
2. `JsonFileCharacterAggregateRepository`;
3. `CollisionRegistry` y `CityContentCatalog` para las seis ciudades;
4. `AuthoritativeGameCoordinator`, que posee movimiento y gameplay;
5. `EnetGameServer.new(coordinator, account_repository)`.

`EnetGameServer.pump(delta)` es el único dueño del tick del coordinador, los
snapshots y el autosave. El runtime no hace un segundo tick. En cliente,
`ClientRuntime` construye `EnetGameClient`, `EnetOnlineTransportAdapter` y
`OnlineClientRoot`; este último bombea el transporte una sola vez por frame.

Superficie principal:

- `godot/shared/gameplay/gameplay_catalog.gd`: vnums originales y placeholders
  Alpha explícitos.
- `godot/shared/gameplay/gameplay_protocol_v1.gd`: comandos, ACK y snapshot
  gameplay JSON estricto.
- `godot/shared/gameplay/gameplay_character_state.gd`: estado persistible de
  Warrior con inventario, equipo, quest, combate y secuencia.
- `godot/server/gameplay/authoritative_gameplay.gd`: IA, combate, drops,
  inventario, tienda, misión, viaje, muerte y respawn.
- `godot/server/gameplay/authoritative_game_coordinator.gd`: agregado vivo que
  sincroniza movimiento/gameplay y genera vistas por personaje.
- `godot/server/persistence/json_file_character_aggregate_repository.gd`:
  persistencia atómica de ambas proyecciones.
- `godot/server/session/session_service.gd`: login, roster, ownership, rebind,
  ledger de creación y chat por mapa.
- `godot/server/network/enet_game_server.gd`: gateway, canales, snapshots
  privados y autosave.
- `godot/client/online/`: correlación, reducer monotónico, presentación, HUD y
  comandos reales.

El movimiento no se duplica en gameplay: continúa en
`shared/protocol/protocol_v1.gd` y `server/world/authoritative_world.gd`. El
coordinador sincroniza mapa/posición entre ambas proyecciones después de
movimiento, viaje, muerte y respawn.

## Límite de autoridad y contrato de red

El cliente solicita una acción. Nunca envía daño, HP, oro, precio, posición de
drop, progreso de misión ni resultado final. El servidor decide:

- objetivo, mapa, distancia, cooldown y daño;
- adquisición, consumo y equipo de objetos;
- precio y contenido de tienda;
- propiedad, existencia y alcance de drops;
- progreso de misión y recompensa;
- pareja City1/City2 permitida por reino;
- aggro, movimiento, ataque, muerte y respawn de mobs;
- muerte y respawn del jugador en el Town de su mapa.

Cada comando discreto contiene exactamente `protocol_version`, `type`,
`request_id`, `character_id`, `sequence` y sus campos específicos. El paquete
crudo conserva un máximo de 1024 bytes. Antes de llegar al dominio, el gateway
comprueba que el peer está autenticado, mantiene una selección autoritativa y
que esa selección coincide con `character_id`. Una revinculación a otro peer
revoca de forma síncrona al anterior: ya no puede mutar, chatear ni recibir
snapshots.

Comandos v1:

| Comando | Campos adicionales |
| --- | --- |
| `select_target` | `target_entity_id` |
| `attack` | ninguno |
| `pickup_drop` | `drop_entity_id` |
| `use_item` | `inventory_slot` |
| `equip_item` | `inventory_slot` |
| `unequip_item` | `equipment_slot` |
| `shop_buy` | `npc_entity_id`, `item_vnum`, `count` |
| `quest_interact` | `npc_entity_id` |
| `travel` | `destination_map_id` |

La secuencia debe ser exactamente la anterior más uno. Un comando
estructuralmente válido y ordenado consume la secuencia aunque falle una
precondición de dominio. Repeticiones se rechazan con `REPLAY_REJECTED`; una
recogida ya aplicada conserva además una lápida acotada que produce
`DROP_ALREADY_CONSUMED`. Si `last_gameplay_sequence` alcanza `MAX_INT`, la
selección/reconexión sigue siendo válida con `next_gameplay_sequence = 0`:
gameplay discreto queda agotado, pero movimiento, chat y snapshots continúan.

`gameplay_command_response` es un ACK fiable y acotado: contiene correlación,
tipo, personaje, secuencia, tick, `ok` y código, pero nunca estado privado. El
estado llega en `gameplay_snapshot`, que contiene únicamente el `local_state`
del destinatario y mobs/NPC/drops visibles en su mapa. Así un ACK fiable tardío
no puede rebobinar un snapshot no fiable más nuevo.

ENet emplea:

- canal 0 fiable para órdenes, respuestas y chat;
- canal 1 no fiable ordenado para snapshots coalescibles.

Las respuestas/snapshots están limitadas a 65 KiB. El cliente conserva hasta
256 paquetes fiables y las dos snapshots más recientes; una snapshot nunca
expulsa un ACK. Movimiento, contenido y chat usan interés por mapa. Chat admite
240 caracteres/960 bytes y se difunde, incluido el emisor, solo entre
selecciones activas del mismo mapa.

## Estado agregado y persistencia

`GameplayCharacterState`, bajo `schema_version = 1`, incluye:

- Warrior, reino y mapa/posición;
- nivel, fuerza, vitalidad, HP máximo/actual y Yang;
- muerte y tick de respawn;
- última secuencia gameplay y próximo tick de ataque;
- inventario de 16 huecos con IDs de instancia únicos;
- equipo `weapon`/`body` sin duplicar instancias;
- flags cerradas de `main_quest_lv1`.

La restauración exige campos exactos, rangos, consistencia muerte/HP y
quest/flags, pertenencia mapa/reino, posición válida e IDs no repetidos. El
repositorio agregado guarda movimiento y gameplay en un único registro JSON,
con temporal, `flush` y rename en el mismo directorio. No existe ya el antiguo
pendiente de “anidar gameplay” en otro esquema.

La creación coordina roster y agregado; si falla persistencia, revierte el
roster. Un ledger por sesión, acotado a 64 entradas, devuelve la misma respuesta
para un `request_id` y payload idénticos, y `REQUEST_ID_CONFLICT` si se reutiliza
el ID con otra carga. Desconexión, reconexión y rebind conservan un solo agregado
vivo sin clon. El gateway guarda cada 30 segundos, reintenta a los 5 segundos
tras un fallo y ejecuta `save_all()` al cierre.

## Contenido autoritativo cargado

`CityContentCatalog` y `CollisionRegistry` cargan las seis ciudades y sus
parejas de viaje:

| Reino | Pareja |
| ---: | --- |
| Shinsoo, 1 | mapas `1 ↔ 3` |
| Chunjo, 2 | mapas `21 ↔ 23` |
| Jinno, 3 | mapas `41 ↔ 43` |

El coordinador materializa 9 NPC de los manifiestos auditados y, como adaptación
Alpha acotada, 117 Perros Salvajes, uno por regla fuente aplicable de City1. Los
IDs estáticos ocupan namespaces separados de jugadores y drops. Tiendas,
guardianes, mobs, Town y posiciones pasan el validador de colisión antes de
entrar en el mundo.

## Datos originales verificados

Las referencias son relativas a
`/var/mnt/games/Metin2/source/server-0.4.1`:

| Dato | Valor usado | Fuente |
| --- | --- | --- |
| Warrior | `JOB_WARRIOR = 0`; ST 6, HT 4, HP base 600, 40 HP/HT | `src/game/src/constants.cpp`, `JobInitialPoints` |
| Perro Salvaje | vnum 101; HP 126; daño 20–24; alcance 175 | `gamefiles/conf/mob_proto.txt`, vnum 101 |
| Espada +0 | vnum 10; `WEAPON_SWORD`; daño 15–19 | `gamefiles/conf/item_proto.txt`, vnum 10 |
| Poción Roja (P) | vnum 27001; cura 300 | `gamefiles/conf/item_proto.txt`, vnum 27001 |
| Tienda General | vnum 9003 | `mob_proto.txt` y `mob_names_es.txt` |
| Guardián de la Ciudad | vnum 20354 | `mob_proto.txt` y `mob_names_es.txt` |
| Ciudades por reino | 1↔3, 21↔23, 41↔43 | settings/Town auditados en `CityMapRules` |

`common_drop_item.txt` incluye la poción 27001 entre drops tempranos. El texto
localizado de `main_quest_lv1` dirige al Guardián de la Ciudad y recomienda
cazar Perros Salvajes. Estas evidencias justifican los elementos elegidos, pero
no prueban la probabilidad exacta ni una misión original de “mata uno”.

## Placeholders explícitos

Las reglas provisionales viven con prefijo `ALPHA_PLACEHOLDER_`:

- Yang inicial 500;
- daño base 10, alcance 250 y cooldown 5 ticks;
- Wild Dog agresivo en radio 800, leash 2400, avance 35 por tick y cooldown 20;
- respawn de mob 40 ticks y de jugador 30;
- interacción 300 y selección 3000;
- ownership de drop 1200 ticks;
- caída determinista de una poción por Wild Dog muerto;
- tienda 9003 con espada a 100 y poción a 32;
- recompensa introductoria de 50 Yang;
- misión adaptada: hablar con 20354, matar un 101 y completar uno requerido.

A 20 Hz, 40 ticks son 2 s, 30 ticks son 1,5 s y 1200 ticks son 60 s. Estos
valores no se presentan como balance original. También son placeholders la
presentación geométrica de avatar/mobs/NPC/drops y parte del click-to-move.

## Evidencia automatizada actual

Los runners aceptados que inciden directamente en este sistema son:

```text
aggregate repository   43 checks
gameplay domain       117 checks
coordinator           620 checks
legacy ENet            74 checks
coordinator gateway   133 checks
online client         322 assertions
runtime composition    26 checks
```

Los comandos completos, junto con Python, controles y foundation, están en el
[runbook](06-alpha-0.1-ejecucion.md#evidencia-automatizada-aceptada). La suite de
dominio cubre combate, IA, muerte/respawn, drops, inventario/equipo, tienda,
quest y viajes. Coordinador/gateway añaden contenido real, agregado, interés por
mapa, aislamiento privado, ataques cross-owner, rebind, secuencias, chat y
autosave. Runtime prueba que la composición no hace doble tick.

## Deuda restante

1. Sustituir cada `ALPHA_PLACEHOLDER_` por reglas importadas y verificadas de
   balance, drops, tienda, progresión y quest.
2. Integrar modelos, materiales y animaciones definitivos para personajes,
   mobs, NPC, drops y objetos de ciudad.
3. Sustituir steering/click-to-move provisional por navegación autoritativa con
   semántica final.
4. Reducir o dividir snapshots poblados: se han observado datagramas gameplay
   de unos 4,8 KiB frente a un MTU ENet de 1392 bytes, con fragmentación y mayor
   riesgo de pérdida en el canal no fiable.
5. Añadir seguridad de producción: transporte cifrado, KDF de contraseñas,
   rate limiting, expiración de sesiones y backend transaccional.
6. Ejecutar y conservar evidencia raíz del E2E completo y del soak de 30
   minutos. Su mera existencia como runners no permite declararlos aprobados.
