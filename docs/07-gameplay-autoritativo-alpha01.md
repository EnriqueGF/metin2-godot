# Alpha 0.1 authoritative gameplay

Status: implemented, wired into the real runtime, ENet transport, sessions and
aggregate repository. The network server composes collision, content catalog,
coordinator, persistence and gateway; the real client consumes selection and
private snapshots through the online adapter.

This integration state does not, by itself, approve the release. The full E2E
walkthrough and the 30-minute soak are still pending accepted evidence. To
prepare content, start processes and review every gate, see the
[Alpha 0.1 runbook](06-alpha-0.1-ejecucion.md).

## Runtime composition

In `--server-network` mode, `ServerRuntime` builds:

1. `JsonFileAccountRepository` and explicit Alpha accounts;
2. `JsonFileCharacterAggregateRepository`;
3. `CollisionRegistry` and `CityContentCatalog` for the six cities;
4. `AuthoritativeGameCoordinator`, which owns movement and gameplay;
5. `EnetGameServer.new(coordinator, account_repository)`.

`EnetGameServer.pump(delta)` is the sole owner of the coordinator tick, the
snapshots and the autosave. The runtime does not tick a second time. On the
client, `ClientRuntime` builds `EnetGameClient`, `EnetOnlineTransportAdapter` and
`OnlineClientRoot`; the last of these pumps the transport exactly once per frame.

Main surface:

- `godot/shared/gameplay/gameplay_catalog.gd`: original vnums and explicit Alpha
  placeholders.
- `godot/shared/gameplay/gameplay_protocol_v1.gd`: commands, ACKs and the strict
  JSON gameplay snapshot.
- `godot/shared/gameplay/gameplay_character_state.gd`: persistable Warrior state
  with inventory, equipment, quest, combat and sequence.
- `godot/server/gameplay/authoritative_gameplay.gd`: AI, combat, drops,
  inventory, shop, quest, travel, death and respawn.
- `godot/server/gameplay/authoritative_game_coordinator.gd`: the live aggregate
  that syncs movement/gameplay and produces per-character views.
- `godot/server/persistence/json_file_character_aggregate_repository.gd`: atomic
  persistence of both projections.
- `godot/server/session/session_service.gd`: login, roster, ownership, rebind,
  creation ledger and per-map chat.
- `godot/server/network/enet_game_server.gd`: gateway, channels, private
  snapshots and autosave.
- `godot/client/online/`: correlation, monotonic reducer, presentation, HUD and
  real commands.

Movement is not duplicated in gameplay: it stays in
`shared/protocol/protocol_v1.gd` and `server/world/authoritative_world.gd`. The
coordinator syncs map/position between both projections after movement, travel,
death and respawn.

## Authority boundary and network contract

The client requests an action. It never sends damage, HP, gold, price, drop
position, quest progress or a final result. The server decides:

- target, map, distance, cooldown and damage;
- item acquisition, consumption and equipping;
- shop price and contents;
- drop ownership, existence and range;
- quest progress and reward;
- the City1/City2 pair allowed per realm;
- mob aggro, movement, attack, death and respawn;
- player death and respawn at their map's Town.

Every discrete command contains exactly `protocol_version`, `type`,
`request_id`, `character_id`, `sequence` and its specific fields. The raw packet
is capped at 1024 bytes. Before reaching the domain, the gateway verifies that
the peer is authenticated, holds an authoritative selection, and that the
selection matches `character_id`. A rebind to another peer synchronously revokes
the previous one: it can no longer mutate, chat or receive snapshots.

v1 commands:

| Command | Additional fields |
| --- | --- |
| `select_target` | `target_entity_id` |
| `attack` | none |
| `pickup_drop` | `drop_entity_id` |
| `use_item` | `inventory_slot` |
| `equip_item` | `inventory_slot` |
| `unequip_item` | `equipment_slot` |
| `shop_buy` | `npc_entity_id`, `item_vnum`, `count` |
| `quest_interact` | `npc_entity_id` |
| `travel` | `destination_map_id` |

The sequence must be exactly the previous one plus one. A structurally valid,
in-order command consumes the sequence even if a domain precondition fails.
Repeats are rejected with `REPLAY_REJECTED`; an already-applied pickup
additionally keeps a bounded tombstone that yields `DROP_ALREADY_CONSUMED`. If
`last_gameplay_sequence` reaches `MAX_INT`, selection/reconnection remains valid
with `next_gameplay_sequence = 0`: discrete gameplay is exhausted, but movement,
chat and snapshots carry on.

`gameplay_command_response` is a reliable, bounded ACK: it contains correlation,
type, character, sequence, tick, `ok` and a code, but never private state. State
arrives in `gameplay_snapshot`, which contains only the recipient's `local_state`
plus the mobs/NPCs/drops visible on their map. That way a late reliable ACK
cannot rewind a newer unreliable snapshot.

ENet uses:

- reliable channel 0 for orders, responses and chat;
- unreliable-ordered channel 1 for coalescible snapshots.

Responses/snapshots are capped at 65 KiB. The client keeps up to 256 reliable
packets and the two most recent snapshots; a snapshot never evicts an ACK.
Movement, content and chat use per-map interest. Chat allows 240
characters/960 bytes and is broadcast — sender included — only among active
selections on the same map.

## Aggregate state and persistence

`GameplayCharacterState`, under `schema_version = 1`, includes:

- Warrior, realm and map/position;
- level, strength, vitality, max/current HP and Yang;
- death and respawn tick;
- last gameplay sequence and next attack tick;
- a 16-slot inventory with unique instance IDs;
- `weapon`/`body` equipment without duplicating instances;
- the closed flags of `main_quest_lv1`.

Restoration requires exact fields, ranges, death/HP and quest/flag consistency,
map/realm membership, a valid position and non-repeated IDs. The aggregate
repository saves movement and gameplay in a single JSON record, with a temporary
file, `flush` and a rename in the same directory. The old "nest gameplay in
another schema" pending item no longer exists.

Creation coordinates the roster and the aggregate; if persistence fails, it
rolls the roster back. A per-session ledger, bounded to 64 entries, returns the
same response for an identical `request_id` and payload, and
`REQUEST_ID_CONFLICT` if the ID is reused with a different payload.
Disconnection, reconnection and rebind keep a single live aggregate with no
clone. The gateway saves every 30 seconds, retries 5 seconds after a failure and
runs `save_all()` at shutdown.

## Authoritative content loaded

`CityContentCatalog` and `CollisionRegistry` load the six cities and their travel
pairs:

| Realm | Pair |
| ---: | --- |
| Shinsoo, 1 | maps `1 ↔ 3` |
| Chunjo, 2 | maps `21 ↔ 23` |
| Jinno, 3 | maps `41 ↔ 43` |

The coordinator materializes 9 NPCs from the audited manifests and, as a bounded
Alpha adaptation, 117 Wild Dogs, one per applicable City1 source rule. The static
IDs occupy namespaces separate from players and drops. Shops, guards, mobs, Town
and positions all pass the collision validator before entering the world.

## Verified original data

The references are relative to `/var/mnt/games/Metin2/source/server-0.4.1`:

| Datum | Value used | Source |
| --- | --- | --- |
| Warrior | `JOB_WARRIOR = 0`; ST 6, HT 4, base HP 600, 40 HP/HT | `src/game/src/constants.cpp`, `JobInitialPoints` |
| Wild Dog | vnum 101; HP 126; damage 20–24; range 175 | `gamefiles/conf/mob_proto.txt`, vnum 101 |
| Wolf | vnum 102; HP 162; damage 23–28; EXP 39 | `gamefiles/conf/mob_proto.txt`, vnum 102 |
| Sword +0 | vnum 10; `WEAPON_SWORD`; damage 15–19 | `gamefiles/conf/item_proto.txt`, vnum 10 |
| Red Potion (S) | vnum 27001; heals 300 | `gamefiles/conf/item_proto.txt`, vnum 27001 |
| General Shop | vnum 9003 | `mob_proto.txt` and `mob_names_es.txt` |
| City Guard | vnum 20354 | `mob_proto.txt` and `mob_names_es.txt` |
| Cities per realm | 1↔3, 21↔23, 41↔43 | settings/Town audited in `CityMapRules` |

`common_drop_item.txt` lists potion 27001 among the early drops. The localized
text of `main_quest_lv1` points to the City Guard and recommends hunting Wild
Dogs. This evidence justifies the chosen elements, but it does not prove the
exact probability nor an original "kill one" quest.

## Explicit placeholders

The provisional rules live under the `ALPHA_PLACEHOLDER_` prefix:

- starting Yang 500;
- base damage 10, range 250 and a 5-tick cooldown;
- Wild Dog aggressive within radius 800, leash 2400, advance 35 per tick and
  cooldown 20;
- mob respawn 40 ticks and player respawn 30;
- interaction 300 and selection 3000;
- drop ownership 1200 ticks;
- a deterministic drop of one potion per dead Wild Dog;
- shop 9003 with the sword at 100 and the potion at 32;
- an introductory reward of 50 Yang;
- adapted quest `main_quest_lv1`: talk to 20354, kill one 101 and complete the
  one required;
- adapted quest `main_quest_lv2` (chained after lv1): on talking to 20354 again
  after completing lv1, the Guard offers hunting 3 Wolves (vnum 102); on killing
  the third, a reward of 120 Yang and 150 EXP. Same placeholder character as
  lv1: it does not reproduce an original "kill three" quest.

Both quests share a single generalized `quest_flags` contract. Each quest stores
three fields (`stage` 0–2, a kill counter `0..N` and `completed`) and is
validated by a per-quest helper enforcing the same coherence: `stage 0` ⇒ kills
0; `stage 1` ⇒ kills in `[0, N-1]`; `stage 2` ⇒ kills `== N` and `completed`.
With `N == 1` (lv1) it reproduces the previous contract byte for byte. Old saves
carrying only lv1 receive the lv2 fields with `0/0/false` defaults during the
`from_persisted_dict` migration.

At 20 Hz, 40 ticks are 2 s, 30 ticks are 1.5 s and 1200 ticks are 60 s. These
values are not presented as original balance. The geometric presentation of
avatar/mobs/NPCs/drops and part of click-to-move are placeholders too.

## Current automated evidence

The accepted runners that bear directly on this system are:

```text
aggregate repository   43 checks
gameplay domain       117 checks
coordinator           620 checks
legacy ENet            74 checks
coordinator gateway   133 checks
online client         322 assertions
runtime composition    26 checks
```

The full commands, along with Python, controls and foundation, are in the
[runbook](06-alpha-0.1-ejecucion.md#accepted-automated-evidence). The domain
suite covers combat, AI, death/respawn, drops, inventory/equipment, shop, quest
and travel. Coordinator/gateway add real content, the aggregate, per-map
interest, private isolation, cross-owner attacks, rebind, sequences, chat and
autosave. Runtime proves the composition does not double-tick.

## Remaining debt

1. Replace every `ALPHA_PLACEHOLDER_` with imported, verified rules for balance,
   drops, shop, progression and quests.
2. Integrate final models, materials and animations for characters, mobs, NPCs,
   drops and city objects.
3. Replace the provisional steering/click-to-move with authoritative navigation
   with final semantics.
4. Shrink or split populated snapshots: gameplay datagrams of about 4.8 KiB have
   been observed against an ENet MTU of 1392 bytes, causing fragmentation and a
   higher loss risk on the unreliable channel.
5. Add production security: encrypted transport, a password KDF, rate limiting,
   session expiry and a transactional backend.
6. Run and retain root evidence of the full E2E and the 30-minute soak. Their
   mere existence as runners does not allow them to be declared approved.
