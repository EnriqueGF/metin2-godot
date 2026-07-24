# Target architecture

## Core decision

Client and server live in a single Godot 4.7 project with three domains:
`client`, `server` and `shared`. They are distinct executables/exports per role,
not the same process in production. The server boots headless and instantiates no
rendering, audio or UI.

Godot documents headless mode and dedicated server exports, including the option
to strip visual resources from the PCK:
https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_dedicated_servers.html

## Topology

~~~mermaid
flowchart LR
  C[Godot client] -->|secure login| A[Session/auth service]
  C -->|commands + snapshots| Z[Headless Godot zone server]
  A --> P[Persistence adapter]
  Z --> P
  P --> DB[(Transitional MariaDB)]
  Z --> D[Versioned shared content]
  C --> D
  RAW[Immutable 0.4.1 source] --> CONV[Deterministic converters]
  CONV --> D
  OBS[Metrics, logs and traces] --- A
  OBS --- Z
~~~

Auth can start as a role of the same project and be split into a service when
load or operations justify it. The zone server is authoritative. The client never
accesses the database directly.

## Planned structure

~~~text
godot/
  client/       camera, input, rendering, UI and presentation
  server/       session, zones, validation and adapters
  shared/       contracts, IDs, pure rules and content
  tests/        headless tests for both roles
tools/          audit and offline converters
config/         local paths and explicit policies
docs/           architecture, ADRs, scope and runbooks
generated/      local, unversioned asset output
~~~

`shared` must not depend on `client`. The shared rules have to work headless and
accept the clock/RNG as dependencies so they can be tested. `server` may use
`shared`; `client` uses the contracts and a presentation replica, not authority.

## Runtime roles

- client: window, input, rendering, audio, UI, prediction and interpolation;
- zone_server: fixed simulation, spatial interest, validation, combat and spawns;
- auth: authentication, session ticket and character selection;
- tooling: validators/importers that are not included in a public build.

The current scaffold detects the role from an argument. In production each preset
will pin a role and the corresponding feature tags; we will not rely solely on
the operator typing an argument correctly.

## Coordinates

The interoperable truth keeps Metin2 integers to avoid drift when persisting,
comparing or running rules:

- 100 Metin2 units equal 1 metre;
- CELLSCALE 200 equals a 2-metre cell;
- a 128-cell sector measures 25,600 units, or 256 metres;
- BasePosition is preserved as an integer global origin;
- inside Godot each map is centred on its own local origin.

Conceptual conversion for one map:

~~~text
source_global = base_position + source_local
godot_x = (source_local_x - map_width / 2) / 100
godot_z = -(source_local_y - map_height / 2) / 100
godot_y = source_height / 100
~~~

The axis inversion needed to match the original client is encapsulated in
`SourceTransform` and pinned with fixtures, never scattered across scripts.

Godot recommends keeping separate maps close to their origin when the world is
split into levels, instead of enabling double-precision coordinates
unnecessarily:
https://docs.godotengine.org/en/4.7/tutorials/physics/large_world_coordinates.html

This decision is recorded in
docs/decisions/0002-coordenadas-locales-por-mapa.md.

## Simulation and networking

- Fixed server tick, at a rate decided after measuring combat and load.
- The client sends intent/commands, not final positions or results.
- Every command carries a session, sequence, version and size limits.
- Snapshots carry tick/sequence and deltas over known state.
- Transport selection stays behind an interface until the spike measures
  ENet/UDP against the real requirements.
- Login and account recovery use a secure channel independent of the gameplay
  protocol.
- No arbitrary `Variant` or `Object` is deserialized from untrusted traffic.
- Economic operations have an idempotent ID and a server-side transaction.

The first milestone uses two real clients plus loss/jitter simulation. Bot and
soak tests will pin the definitive rate and budgets before scaling.

## Content

The chain is:

~~~text
pinned raw → strict parser → intermediate model → validation →
open artifact → Godot import → manifest with hashes
~~~

The converters run offline. For open formats an `EditorImportPlugin` may be
added; Godot provides that import extension point:
https://docs.godotengine.org/en/stable/tutorials/plugins/editor/import_plugins.html

The runtime loads manifests by stable ID and content hash; it does not look up
assets through old Windows paths. Client and server receive the same catalog
version, even though the server export excludes geometry/textures.

## Persistence

The first version uses a MariaDB-compatible adapter to reduce migration risk:

- separate repositories for Account, Character, Inventory, Quest and Guild;
- parameterized queries and fixed-width types;
- versioned schema migrations;
- transactions and idempotency for currency/items;
- snapshots/backups before every rehearsal;
- no SQL inside gameplay nodes.

Once compatibility tests exist, we decide whether to keep or replace the schema.
The architecture does not tie the rules to the legacy layout.

## Languages and extensions

GDScript is the initial choice for scenes, orchestration and rules that need
fast iteration. C++ via GDExtension is used only after profiling a bottleneck, or
when an authorized converter/library demands it. The old C++ is not linked
wholesale: mixing its memory, SQL, networking and macros into Godot would
preserve exactly the risks we want to retire.

## Security and operations

- Separate client and server builds, with a resource allowlist.
- Secrets outside the repository and the PCK.
- Rate/size limits and semantic validation per command.
- Structured logs with request/session/character ID, without credentials.
- Metrics for tick, latency, queues, DB failures and economic operations.
- Backup/restore, orderly shutdown and health checks.
- Fuzzing of asset and packet parsers before processing untrusted data.

## Pending decisions that require a spike

1. Rights, direct GLB and GR2 actors/animation; rigid-mesh viability is already
   demonstrated.
2. SPT conversion or substitution.
3. MSE intermediate model and renderer.
4. Transport and tick rate under representative load.
5. Final navigation strategy on sector-based terrain.
6. Definitive MariaDB schema versus gradual migration.
7. Launcher/patcher technology.

None of these decisions will be frozen on intuition: every spike ends with a
fixture, measurements, risks and an ADR.
