# Alpha 0.1 online client

This layer connects the UI and playable presentation to `EnetGameClient`
without duplicating server authority. Command responses only carry ACKs and
feedback; HP, death, yang, the 16-slot inventory, equipment, quest, map and
entities change exclusively through `character_select_response` or a strict
`gameplay_snapshot`.

## Real integration

```gdscript
var adapter := EnetOnlineTransportAdapter.new()
var error := adapter.connect_to_server(host, port)
var client := OnlineClientRoot.new()
client.configure(adapter, content_root, true, true, true)
add_child(client)
```

`OnlineClientRoot._process()` pumps the adapter exactly once per frame; the
runtime must not call `pump()` again. The adapter correlates request IDs,
merges login+roster, converts `archetype` into `class_id`, preserves the realm
and keeps the movement and discrete-gameplay sequences separate.

Visible Alpha credentials: `alpha_test` / `alpha-pass-01`.

## Contracts and presentation

- `transport/enet_online_transport_adapter.gd`: real injectable wrapper around
  `EnetGameClient`, with 256-pending backpressure, per-sequence ACKs, chat and
  snapshot watermarks.
- `gameplay_snapshot_contract.gd`: reuses the shared wire contract first, then
  translates only known vnums through `GameplayCatalog`.
- `online_client_state.gd`: private monotonic reducer. A movement
  `world_snapshot` can never change its map or inventory.
- `presentation/world_entity_registry.gd`: reconciles mobs 101, NPCs 9003 and
  20354, and drops 10/27001 as labelled, selectable placeholders.
- `world/presentation_terrain_collider.gd`: builds a single `HeightMapShape3D`
  from the R16 atlas, marked as non-authoritative presentation, for
  raycast/click-to-move across the six cities.
- `ui/online_hud.gd`: realm 1/2/3, chat, target, attack (button or Space),
  pickup, use/equip, shop (potion at 32 yang), quest, travel and death/respawn
  feedback. The guides show distance, source delta and coordinates of the
  nearest guard, shop and dog.

The `online_client_sandbox.tscn` sandbox deliberately uses
`MockOnlineClientTransport`; there is no silent ENet-to-mock fallback.

## Verification

```bash
godot --headless --path godot \
  --script res://client/online/tests/run_online_client_tests.gd
```

The suite covers 292+ assertions: login/roster/create/select against a fake
ENet, realms, chat, translation of every command, overflow and backpressure,
multi-channel watermarks, private snapshots, entity reconciliation/selection,
guides, controls and physical raycasting over the R16 files of all six maps.
