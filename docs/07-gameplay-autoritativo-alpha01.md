# Dominio de gameplay autoritativo Alpha 0.1

Estado: implementado y probado como módulo independiente. Todavía no está conectado a `server_runtime.gd`, `client_runtime.gd`, transporte ENet ni al repositorio JSON de personajes. Por tanto, este hito no afirma que el recorrido sea ya jugable desde dos clientes.

## Superficie implementada

- `godot/shared/gameplay/gameplay_catalog.gd`: IDs originales y ajustes temporales explícitos.
- `godot/shared/gameplay/gameplay_protocol_v1.gd`: comandos discretos JSON-safe con campos exactos y límites.
- `godot/shared/gameplay/gameplay_character_state.gd`: estado de Guerrero serializable con esquema 1.
- `godot/server/gameplay/authoritative_gameplay.gd`: reglas, IA, combate, drops, inventario, tienda, misión, viaje, muerte y respawn.
- `godot/server/tests/run_gameplay_domain_tests.gd`: recorrido headless determinista de extremo a extremo dentro del dominio.

El movimiento no se duplica aquí: sigue perteneciendo a `shared/protocol/protocol_v1.gd` y `server/world/authoritative_world.gd`. `set_character_position_from_movement()` es una costura confiable para integrar ambos mundos; no es un comando de cliente.

## Contrato autoritativo

El cliente solo puede solicitar una acción. Nunca envía daño, HP, oro, precio, posición de drop, resultado de misión ni destino arbitrario. El servidor decide:

- objetivo válido, mapa, distancia, cooldown y daño;
- adquisición y consumo de objetos;
- precio y contenido de la tienda;
- propiedad y existencia del drop;
- progreso de misión;
- pareja de mapas permitida por reino;
- aggro, movimiento, ataque, muerte y respawn de mobs;
- muerte y respawn del jugador en el `Town.txt` de su mapa actual.

Cada comando contiene `protocol_version`, `type`, `character_id` y `sequence`. La secuencia debe ser exactamente la anterior más uno. Un comando estructuralmente válido y ordenado consume la secuencia aunque falle una precondición de dominio. Repeticiones se rechazan con `REPLAY_REJECTED`, y una recogida ya aplicada conserva además una lápida acotada que produce `DROP_ALREADY_CONSUMED`.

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

El paquete tiene máximo 1.024 bytes, el inventario 16 huecos, la compra 200 unidades, los drops activos 2.048, las lápidas de recogida 4.096 y el log diagnóstico 512 eventos.

Antes de llamar a `process_command()`, el futuro adaptador de red debe autenticar que el peer controla `character_id`. Este módulo no sustituye autenticación ni sesiones.

## Estado persistible

`GameplayCharacterState` serializa bajo `schema_version = 1`:

- clase Guerrero, reino y mapa/posición;
- nivel, fuerza, vitalidad, HP máximo/actual y oro;
- muerte y tick de respawn;
- marca de secuencia y próximo tick de ataque;
- inventario acotado con IDs de instancia únicos;
- equipo `weapon`/`body` sin duplicar instancias;
- flags cerradas de `main_quest_lv1`.

La restauración exige campos exactos, tipos y rangos, consistencia entre muerte/HP y misión/flags, pertenencia del mapa al reino, posición dentro del mapa e IDs de objeto no repetidos. El diccionario resultante está preparado para anidarse en el registro de personaje existente; ese cambio de esquema del repositorio queda pendiente de integración.

## Datos originales verificados

Las referencias son relativas a `/var/mnt/games/Metin2/source/server-0.4.1`:

| Dato | Valor usado | Fuente |
| --- | --- | --- |
| Guerrero | `JOB_WARRIOR = 0`; ST 6, HT 4, HP base 600, 40 HP/HT | `src/game/src/constants.cpp`, `JobInitialPoints` |
| Perro Salvaje | vnum 101; HP 126; daño 20–24; alcance 175 | `gamefiles/conf/mob_proto.txt`, vnum 101 |
| Espada +0 | vnum 10; `WEAPON_SWORD`; daño 15–19 | `gamefiles/conf/item_proto.txt`, vnum 10 |
| Poción Roja (P) | vnum 27001; cura 300 | `gamefiles/conf/item_proto.txt`, vnum 27001 |
| Tienda General | vnum 9003 | `mob_proto.txt` y `mob_names_es.txt` |
| Guardián de la Ciudad | vnum 20354 | `mob_proto.txt` y `mob_names_es.txt` |
| Ciudades por reino | 1↔3, 21↔23, 41↔43 | settings/Town auditados en `CityMapRules` |

`common_drop_item.txt` incluye la poción 27001 entre drops tempranos. El texto localizado de `main_quest_lv1` dirige al Guardia de la Ciudad y recomienda cazar Perros Salvajes. Esas evidencias justifican los elementos elegidos, pero no prueban la tabla exacta de probabilidad ni una misión de “mata uno”.

## Placeholders explícitos

Todos viven con prefijo `ALPHA_PLACEHOLDER_` en el catálogo:

- oro inicial 500;
- daño base de jugador 10, alcance 250 y cooldown 5 ticks;
- Wild Dog agresivo en radio 800, leash 2.400, avance 35 por tick y cooldown 20 ticks;
- respawn de mob 40 ticks y de jugador 30 ticks;
- interacción 300 y selección 3.000;
- ownership de drop 1.200 ticks;
- caída determinista de una poción por Wild Dog muerto;
- tienda 9003 ofrece espada por 100 y poción por 32;
- recompensa introductoria de 50 Yang;
- adaptación Alpha de la misión: hablar con 20354, matar un 101, completar (`ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS`).

Con el tick servidor previsto de 20 Hz, estos tiempos equivalen respectivamente a 2 s, 1,5 s y 60 s donde aplica. No se presentan como balance original. La disponibilidad/precio de tienda, probabilidad real de drop, fórmula de daño completa, tablas de nivel y semántica exacta de quest se deben importar desde datos autoritativos antes de retirar las etiquetas.

## Recorrido probado

```bash
godot --headless --path godot \
  --script res://server/tests/run_gameplay_domain_tests.gd
```

Resultado esperado en Godot 4.7:

```text
METIN2_GAMEPLAY_DOMAIN_TESTS_OK checks=117
```

La suite cubre límites del protocolo, inventario lleno, serialización inválida, selección y ataque fuera de alcance, cooldown, replay, IA/aggro, daño, muerte/respawn de mob, drop único, ownership, recogida fuera de alcance, doble recogida, uso, compra, equipar/desequipar, flags de misión, viaje ida/vuelta de los tres reinos, muerte de jugador y respawn Town.

## Deuda de integración

1. Registrar mobs y NPC desde `city_content_catalog.gd`, conservando entity IDs estables y posiciones de manifiesto.
2. Conectar el tick a `AuthoritativeWorld` y compartir la posición validada por colisión.
3. Anidar el esquema de gameplay en la persistencia atómica y migrar registros existentes.
4. Añadir mensajes/snapshots de salida acotados para HP, mobs, drops, inventario, equipo, quest y viaje.
5. Adaptar UI y controles cliente a comandos discretos con confirmación/reconciliación.
6. Sustituir cada `ALPHA_PLACEHOLDER_` por importadores y reglas originales verificadas.
7. Probar dos procesos cliente, reconexión real y soak; esta suite de dominio no reemplaza esas puertas.
