# Authoritative server foundation

This milestone introduces the simulation and persistence core that auth and
transport will later plug into. It opens no ports and does not simulate a
network session.

## Current contracts

- `protocol_v1.gd` accepts only primitive JSON with exact fields. A
  `move_intent` is at most 512 bytes, uses an explicit version, an ASCII session
  of up to 64 bytes, a bounded sequence and integer axes between -1000 and 1000.
- The client submits intent, never a final position. The world integrates that
  intent at 20 Hz and publishes validated snapshots at 10 Hz.
- A `world_snapshot` carries the tick, sequence, canonical integer positions and
  each entity's last accepted input. It is capped at 256 players and 64 KiB; the
  current zone caps its population at 128.
- Replaying a sequence does not re-apply the command. Jumps larger than 120 are
  also rejected, preventing a single packet from forcing the rest of the
  sequence space to be discarded.
- `join_player` assumes auth already authorized the session and character. If a
  newly authorized session claims a character that is still connected, it
  replaces the session binding and reuses the same entity. The previous session
  loses authority and no clone ever appears in the zone. The result declares
  `next_input_sequence`, which the client must install when binding the session.

Future transport must hand `decode_client_packet()` the original bytes before
invoking the world. It must not deserialize `Variant` or `Object`, nor call
arbitrary RPC methods from untrusted data.

## Persistence

`character_repository.gd` is the persistence port. The development adapter
`json_file_character_repository.gd` stores one versioned document per character.
It writes and flushes to a temporary file in the same directory and then renames
it over the destination. That replacement is atomic on Linux, the Alpha 0.1
target; there is no `delete → rename` fallback that would leave a window with no
record.

The MariaDB adapter is still pending. The world contains no paths, JSON or SQL,
so it can be added without changing the simulation rules.

The runtime saves every connected character every 30 seconds, plus on logout and
orderly shutdown. Rename-based replacement is atomic with respect to other
processes on Linux, but the GDScript API cannot sync the directory: this Alpha
adapter promises no durability against a power loss.

## Provisional decisions and visible debt

- The legacy server received an `lX/lY` destination, rejected displacements
  larger than 25 m on foot and then interpolated the movement. See
  `src/game/src/input_main.cpp`, function `CInputMain::Move`, and
  `src/game/src/char.cpp`, functions `GetMoveMotionSpeed` and `Move`, in the
  canonical 0.4.1 source. The new protocol does not keep that trust in the
  destination: it uses axes and authoritative integration.
- The initial speed is 300 Metin2 units/s (3 m/s), the fallback
  `GetMoveMotionSpeed` uses when a motion is missing. It must be replaced by
  class/state rules verified against a real actor; it claims no definitive
  parity.
- The rectangular bounds of the six maps come from their `setting.txt`. The
  runtime mandatorily loads the six authoritative rasters converted from
  `server_attr` and wires their `position_validator()` into the world; a missing,
  altered or out-of-bounds map fails closed.
- The initial spawn uses the `General` position from `Town.txt` for each of the
  six maps and is validated against `server_attr`. A persisted position that is
  no longer walkable is recovered there and flagged in the join result.
- The catch-up policy is capped at five ticks per frame. The counter/metric for
  discarded time will be added along with observability and load testing.

## Reproduction

From the repository root:

```bash
godot --headless --path godot --script res://server/tests/run_server_foundation_tests.gd

godot --headless --path godot -- \
  --role=server \
  --expect-role=server \
  --smoke-test \
  --server-data-dir=/tmp/metin2-godot-server-smoke \
  --collision-content-root="$PWD/generated/maps"
```

The suite covers the byte and field limits, valid and invalid movement, blocked
position policy, fixed tick, stop without drift, duplicates, stale packets,
sequence jumps, shared snapshot, real write/read, disconnection, reconnection
and the two-session race without duplicating the entity.
