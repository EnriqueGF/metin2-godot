# Cliente online Alpha 0.1

Esta capa conecta la UI y presentación jugable con `EnetGameClient` sin
duplicar autoridad del servidor. Las respuestas de comandos solo aportan ACK y
feedback; HP, muerte, yang, inventario de 16 slots, equipo, misión, mapa y
entidades cambian únicamente mediante `character_select_response` o un
`gameplay_snapshot` estricto.

## Integración real

```gdscript
var adapter := EnetOnlineTransportAdapter.new()
var error := adapter.connect_to_server(host, port)
var client := OnlineClientRoot.new()
client.configure(adapter, content_root, true, true, true)
add_child(client)
```

`OnlineClientRoot._process()` bombea el adaptador una sola vez por frame; el
runtime no debe volver a llamar `pump()`. El adaptador correlaciona request IDs,
combina login+roster, convierte `archetype` a `class_id`, conserva reino y
mantiene por separado las secuencias de movimiento y gameplay discreto.

Credenciales Alpha visibles: `alpha_test` / `alpha-pass-01`.

## Contratos y presentación

- `transport/enet_online_transport_adapter.gd`: wrapper real inyectable de
  `EnetGameClient`, con backpressure de 256 pendientes, ACK por secuencia,
  chat y watermarks de snapshots.
- `gameplay_snapshot_contract.gd`: reutiliza primero el contrato wire shared y
  después traduce exclusivamente vnums conocidos con `GameplayCatalog`.
- `online_client_state.gd`: reducer privado monotónico. Un `world_snapshot` de
  movimiento nunca puede cambiar su mapa o inventario.
- `presentation/world_entity_registry.gd`: reconcilia mobs 101, NPCs 9003 y
  20354, y drops 10/27001 como placeholders etiquetados y seleccionables.
- `world/presentation_terrain_collider.gd`: crea un único
  `HeightMapShape3D` desde el atlas R16, marcado como presentación no
  autoritativa, para raycast/click-to-move en las seis ciudades.
- `ui/online_hud.gd`: reino 1/2/3, chat, objetivo, ataque (botón o Espacio),
  pickup, uso/equipo, tienda (poción a 32 yang), misión, viaje y feedback de
  muerte/respawn. Las guías muestran distancia, delta source y coordenadas del
  guardián, tienda y perro más cercanos.

El sandbox `online_client_sandbox.tscn` usa deliberadamente
`MockOnlineClientTransport`; no existe fallback silencioso de ENet a mock.

## Verificación

```bash
godot --headless --path godot \
  --script res://client/online/tests/run_online_client_tests.gd
```

La suite cubre 292+ aserciones: login/roster/create/select con ENet falso,
reinos, chat, traducción de todos los comandos, overflow y backpressure,
watermarks multicanal, snapshots privados, reconciliación/selección de
entidades, guías, controles y raycast físico sobre los R16 de los seis mapas.
