# Full migration plan

## Intended outcome

Replace the DirectX/Python 2 client and the legacy auth/db/game processes with a
maintainable game on Godot 4.7, preserving the identity, data and rules that can
be used legally. The first playable delivery covers all the foundations and the
six City1/City2 variants; after that it expands system by system and content by
content until the old runtime can be retired.

There will be no file-by-file translation. The old code serves as a
specification and a parity oracle. The new model is server-authoritative, with
converted data and versioned contracts.

## Execution principles

1. Original inputs immutable and pinned by commit.
2. Repeatable converters before manual imports.
3. One single definition of rules and content for client and server.
4. The server decides movement, combat, inventory and rewards.
5. MariaDB schema compatibility only behind adapters.
6. Every phase ends with automatic evidence and a continue/stop gate.
7. The legacy server stays isolated and is never exposed to untrusted traffic as
   a stopgap.
8. Functional parity first; deliberate visual modernization only once reliable
   comparisons exist.

## Phases and gates

| Phase | Work | Verifiable deliverable | Exit gate |
|---|---|---|---|
| 0. Baseline | Recover sources, pin commits, inventory maps, DB and runtime, capture references | Auditor and source dossier | Zero mandatory files missing; rights and risks known |
| 1. Content pipeline | Normalization, dependency graph, terrain, textures, GR2, SPT, MSE, audio and actors | CLI converters, manifests and fixtures | City1/City2 converts with no hidden references; GR2/SPT spikes approved |
| 2. Offline world | Sector streaming, terrain splat, water, environment, objects, LOD, collision, navigation and minimap | Offline viewer for A1/A3 and then the six maps | Visual/geometric comparison approved and performance budgets pinned |
| 3. Shared core | IDs, coordinates, clock, snapshots, attributes, input, camera, actor, UI and resource system | Deterministic local sandbox | Repeatable replays and unit rules with no client dependency |
| 4. Online foundation | Auth, session, selection/creation, headless zone server, spatial interest, snapshots, prediction/interpolation and persistence | Two clients connected to a new server | Authoritative reconnection, movement and saving; invalid packets rejected |
| 5. City1/City2 vertical slice | Spawns, NPCs, basic combat, death, respawn, drops, inventory, equipment, chat, shop, first quest and travel | Playable build on the six maps | The functional matrix in docs/03 approved and a soak test with no corruption |
| 6. Full game | Port systems and content in prioritized packages | Incremental internal releases | Agreed parity per system, data migration rehearsed |
| 7. Production and retirement | Security, observability, deployment, patching, recovery, load and cutover | Release candidate and runbooks | Rollback proven, SLOs met and the old runtime unnecessary |

Phases 1, 3 and the design of 4 can proceed in parallel once the data contracts
stabilize. The online implementation must not block the offline viewer, but
client-only gameplay logic will not be accepted either.

## Phase detail

### Phase 0 — baseline

Status: the initial technical integrity is complete. The formal rights gate is
still pending before distributing assets or builds.

- Preserve hashes, tags and the tools used.
- Capture video, screenshots, positions, timings and results from the original
  client on an isolated local network.
- Export a sanitized set of test accounts/characters; do not depend on the
  database leftovers in the trash.
- Build a rules matrix from the C++, Lua, proto tables and configuration.
- Pin down what parity means and which modern changes are acceptable.

### Phase 1 — content

- Build the transitive dependency graph with normalized paths.
- Convert, first, one tile, one static building, one tree, one effect, one
  skinned actor and one animation.
- Fail with an actionable diagnostic on unknown CRCs, paths, versions or
  materials.
- Generate catalogs with a checksum and the converter version.
- Keep generated artifacts separate from the code repository and the original
  input.
- Run a clean content build in CI over a redistributable fixture.

The phase does not end with "a map is visible"; it ends when the same input
produces the same output and every link is traceable.

### Phase 2 — offline world

The risk order is Shinsoo A1 and A3 as the probe, followed by B1/B3 and C1/C3.
The City1/City2 milestone is only considered done with all six.

- Represent each map in centred local coordinates.
- Load and unload sectors around the camera/player.
- Rebuild terrain splat, water, shadows, environment and minimap.
- Instantiate buildings, trees and VFX with exact transforms.
- Derive collision and navigation from attr/server_attr and approved geometry.
- Create golden camera points and compare captures against the original.

### Phase 3 — core

- Rebindable input: classic mouse plus a WASD option.
- Camera, selection, targeting, locomotion and the actor state machine.
- Fixed ID types, explicit arithmetic and coordinate conversion in a single
  module.
- Validated prototype catalog for mobs, items, skills and NPCs.
- Scalable UI: login, selection, HUD, chat, inventory, equipment and dialogs.
- Fixed simulation clock, injectable RNG and command replay.
- Localization and fonts with Unicode from the start.

### Phase 4 — online and persistence

- Flow login → short ticket → entry into the zone server; no secret travels to
  the client beyond what is necessary.
- Explicit, bounded and versioned protocol; no serializing arbitrary Godot
  objects from the network.
- Spatial interest, sequenced snapshots and an interpolated client.
- Prediction only where reconciliation exists; the server validates speed,
  collision, cooldowns, ownership and range.
- Adapter to the transitional MariaDB schema with parameterized queries, tested
  migrations and backups.
- Idempotency for economic operations and reconnection.

### Phase 5 — vertical slice

The exhaustive definition and its tests are in
docs/03-vertical-slice-city1-city2.md. This phase creates the first closed
system: log in, play, interact, fight, obtain/use items, complete a quest,
travel and find the saved state again.

### Phase 6 — expansion to the full game

Every package follows the cycle specify → fixture → implement → compare →
load/security → approve:

| Package | Included systems |
|---|---|
| Character | full stats, classes, levels, experience, alignment, death and respawn |
| Combat | skills, states, resistances, criticals, projectiles, PvE, PvP and duels |
| Items | refine, sockets, bonuses, consumables, storage, safebox and economy |
| Social | party, whisper, friends, blocking, guild, war and rankings |
| Trade | secure exchange, player shops, NPC shops, currency and auditing |
| World | portals, remaining maps, dungeons, instances, bosses and regen |
| Content | quests, events, drops, fishing, mining and crafting where applicable |
| Extensions | horse/mounts, pets, costumes and systems present in this version |
| Presentation | animations, VFX, audio, full UI, options and accessibility |
| Operations | GM, commands, moderation, metrics, logs, backups and content tools |

Before implementing each system, we confirm it really belongs to the pinned
40250 line; forks or wikis without provenance will not be mixed in.

### Phase 7 — production

- Reproducible, signed builds for client and server.
- Secret separation, rate limits, endpoint protection and rotation.
- Metrics for tick, queues, latency, DB errors, economy and sessions.
- Load, soak, controlled chaos, backup/restore and rollback testing.
- Migration rehearsed on a copy, account/item reconciliation and a cutover
  window with abort/continue criteria.
- Remove dependencies on the old server and launcher only after the new rollback
  is proven.

## Testing strategy

| Level | Examples |
|---|---|
| Format | golden files, parser fuzzing, checksums and case/CP949 paths |
| Rule | damage, drops, requirements, timers, transactions and invariants |
| Simulation | deterministic replays and comparison against reference traces |
| Network | loss, jitter, duplicates, reconnection, limits and malformed packets |
| Integration | login to persistence, travel, death, purchase, quest and logout |
| Visual | golden cameras per sector and diffs with agreed tolerances |
| Performance | frame/tick profiles, memory, streaming, bots and soak |
| Migration | idempotent import, reconciliation and rollback of a DB copy |

## Capacity estimate, not a date promise

After the GR2/SPT and networking spikes this must be re-estimated. As an order of
magnitude, an experienced team of 5 to 8 people could need 12 to 24 months or
more for a full migration with content and operations; a single person should
expect several years. The vertical slice may take roughly 6 to 10 months if the
proprietary converters turn out to be viable. The largest sources of variance are
licensing, animations, VFX, quests, combat parity and content tooling.

Planning is managed by gates and evidence, not by the percentage of files
ported.

## Next executable packages

The heightfield converter/viewer, the graph of the 281 properties and the first
GR2 building test are already done. The following order reduces the uncertainty
that can still invalidate the slice first:

1. Run the structural extraction of the 238 City GR2 files batch by batch in the
   disposable converter and locate UV1, the minority tag and any layout the
   static extractor rejects.
2. Replace the diagnostic OBJ/Assimp bridge with direct GLB, preserving source
   counts, UV0/UV1, groups, materials, pivots and flags in a verifiable
   manifest.
3. Instantiate the A1/A3 properties with `SourceTransform` and capture golden
   cameras from the original client to approve axes, scale, pivots and
   materials.
4. Bring in `attr.atr`/`server_attr` and an offline controller on the terrain;
   freeze the `MapManifest`, `Transform` and `SourceCoordinate` contracts there.
5. Run the SPT and MSE spikes, each with explicit dependencies, appearance, LOD
   and rights.
6. Convert one skinned actor plus idle/walk/attack before closing the GR2 gate
   or committing to a vertical slice date.
