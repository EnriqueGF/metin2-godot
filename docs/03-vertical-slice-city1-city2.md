# Vertical slice: City1 and City2

## Scope

The vertical slice is a closed portion of the game, not a rendering demo. A user
can create/select a character, enter any of the six cities, move and interact
with server authority, fight, obtain and use items, talk/buy, complete a simple
quest, travel, log out and recover their state.

| Realm | City1 | City2 |
|---|---|---|
| Shinsoo | metin2_map_a1, ID 1 | metin2_map_a3, ID 3 |
| Chunjo | metin2_map_b1, ID 21 | metin2_map_b3, ID 23 |
| Jinno | metin2_map_c1, ID 41 | metin2_map_c3, ID 43 |

A1 and A3 are the initial technical probe. They do not reduce the scope: the
milestone is only approved once the same matrix passes on A/B/C.

## Acceptance walkthrough

1. Start auth, persistence and a headless zone server from a clean environment.
2. Start two clients, authenticate two test accounts and create/select
   characters.
3. Enter City1 of the chosen realm at a valid position.
4. See the other player and nearby NPCs/mobs; walk with mouse or WASD without
   passing through blocked areas.
5. Open map/minimap, chat and inventory; select a target.
6. Fight a mob, take damage, defeat it, see a drop and pick it up.
7. Equip or use the item and verify the server updates stats/state.
8. Talk to an NPC, buy an item and complete an introductory quest.
9. Travel City1 ↔ City2, die/respawn at least once and carry on.
10. Force a disconnection, reconnect, log out and log back in.
11. Verify the allowed position, inventory, equipment, currency, quest and stats
    persisted without duplication.

The walkthrough is automated as far as possible and keeps a manual run for
presentation, camera and feel of control.

## Criteria per domain

### World and presentation

- The 108 sector folders convert with no silent fallback.
- The per-sector R16 files preserve exact heights; the 20 original A3/B3
  discrepancies have a visually approved seam policy.
- Terrain/splat textures, water, shadows, environment and fog are rebuilt.
- The 5,707 instances keep their CRC/ID, position, orientation and scale.
- The 241 Building references (238 unique GR2), 32 Tree (31 unique SPT) and 8
  Effect references are converted or have an approved, traced replacement.
- The two hay_01/hay_02 aliases are validated visually.
- Streaming produces no gaps, destructive pop or dangling references.
- Minimap/atlas and markers match the canonical position.
- Golden cameras exist in City1/City2 of each realm for image comparison.

### Control and actor

- Classic mouse and WASD are rebindable; both paths produce equivalent commands.
- The camera orbits, zooms and avoids severe clipping.
- Click-to-move, direct movement, selection and target switching all work.
- Idle, walk, run, attack, hit, death and respawn have valid transitions.
- Collision and block/water/banpk zones respect the agreed original data.
- The client interpolates remote players; local reconciliation does not teleport
  under the test's network conditions, except for a justified correction.

### Account and session

- Correct/incorrect login leaks no credential details.
- Creation and selection enforce name/class/realm limits on the server.
- Tickets expire, are not reused and are invalidated on logout.
- A duplicate session follows an explicit, tested policy.
- Reconnection recovers the character without cloning it across two zones.

### Online world

- Two clients see spawn, movement, chat, combat, drops and despawn coherently.
- The zone server decides position, speed, collision and spatial interest.
- Entering/leaving the interest radius creates and removes entities without
  prematurely recycled IDs.
- Loss, jitter, duplicates and reordering neither duplicate commands nor corrupt
  state.
- Switching City1/City2 is atomic: the character ends up neither in two zones nor
  in none.

### Basic combat

- An attack requires a valid target, range, state and cooldown.
- The server computes hit, damage, death, experience and reward.
- At least one class has a complete normal attack; the others may use the same
  temporary skeleton only if that stays visible as slice debt.
- A basic mob has aggro, pursuit, attack, return and death.
- Player death and respawn clear states and pick a valid Town.
- The test RNG is seedable; results can be reproduced.

### Items and inventory

- Drop and pickup validate owner, distance, capacity and existence.
- The inventory rejects overlaps, out-of-range indices and invalid quantities.
- Use/equip validates class, level, slot and ownership.
- Currency and purchases update in a single transaction.
- Replaying a packet or reconnecting duplicates no item, currency or reward.

### NPCs, shop and quest

- NPCs are spawned from the map data and open dialogue within range.
- A shop allows listing and buying with an authoritative result.
- An introductory quest has a start, condition, reward and persisted flag.
- Quest timers/flags are tested without running arbitrary client scripts.
- Dialogue is localized and does not depend on the system's regional encoding.

### Basic UI and audio

- Login, selection, HUD, target, chat, inventory, equipment, NPC shop, quest and
  options are usable at the agreed minimum resolutions.
- UI scale and font do not clip the test texts.
- Click, hit, item, UI and ambient feedback have controllable volume and bus.
- Network and server errors offer a recoverable way out.

### Persistence

- Account, Character, Position, Inventory, Equipment, Currency and QuestState
  have separate repositories/adapters.
- Normal logout, disconnection and orderly shutdown lose no confirmed operation.
- Backup and restore of the test dataset recreate the same walkthrough.
- A repeated migration is idempotent or is safely rejected.

### Minimum security

- Sizes, enums, IDs, indices, strings and rates are validated before use.
- Truncated, unknown or malformed packets do not bring the server down.
- SQL uses parameters and the client never supplies a query.
- Passwords/tokens never appear in logs.
- The legacy server is not part of the public path.

## Mandatory matrix

Every cell runs at least on Linux; additional client platforms are added once
the release target is decided.

| Test | A1 | A3 | B1 | B3 | C1 | C3 |
|---|---:|---:|---:|---:|---:|---:|
| Terrain load and seams | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Objects, trees and VFX | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Collision/attributes | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Basic NPCs and spawns | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Entry and Town/respawn | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Minimap and coordinates | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Two clients and interest | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| City1/City2 travel | ↔ | ↔ | ↔ | ↔ | ↔ | ↔ |

The mark represents the requirement, not the current state.

## Budgets and measurement

We do not invent a target machine halfway through the port. During the A1/A3
probe we record:

- reference machine and resolution;
- CPU/GPU frame time percentiles, memory and streaming stutter;
- tick time, memory, bandwidth and entities per zone;
- latency, loss and jitter of the network profiles;
- startup, map change and reconnection times.

After profiling, numeric limits are frozen for 60 FPS on the client where the
target hardware allows it, a stable server rate and a representative bot load.
The slice is not approved on averages alone: percentiles and spikes are
reviewed.

## Internal gates

1. Terrain gate: A1 seamless and coordinates verified.
2. Asset gate: building, tree, VFX and animated actor converted legally.
3. Six-map gate: all six maps load with clean manifests.
4. Offline gameplay gate: control, actor, collision and base UI.
5. Online movement gate: two clients, authority and reconnection.
6. Economy gate: combat → drop → pickup → equip/use → purchase without
   duplicates.
7. Quest/travel gate: quest, City1/City2 and persistence.
8. Release gate: matrix, security, load, soak, backup and documentation.

A failed gate produces an issue with a reproducible fixture; it is not papered
over with content fallbacks.

## Outside the vertical slice

Guild wars, player-to-player trading, full refine, all skills, all
maps/dungeons, events, mount/pet systems and the full quest catalog belong to the
expansion phase. Their contracts may be designed, but they do not block this
slice unless a data dependency demands it.
