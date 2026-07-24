# Alpha 0.1 ENet session and transport

This module implements the real network path on top of
`AuthoritativeGameCoordinator`. The composition root builds the gateway as
`EnetGameServer.new(coordinator, account_repository)`; `pump(delta)` is the sole
owner of the coordinator tick and `stop()` performs the final save.

## Contract and trust boundary

- `session_protocol_v1.gd` routes login, roster, selection, chat, movement and
  discrete gameplay with version 1, exact fields and byte/value limits. Gameplay
  keeps its original 1024-byte limit; responses and snapshots are validated and
  encoded with a 64 KiB maximum.
- `enet_game_server.gd` receives the original ENet `PackedByteArray` and runs it
  through the strict decoder before invoking the session or the world. It
  exposes no RPCs, no `Callable`, no serialized `Variant` and no
  network-instantiable objects.
- Login binds a random opaque token to the peer's real ID. Selection checks
  account ownership. For every order the gateway re-checks that the peer still
  holds the authoritative selection; a rebind synchronously revokes the previous
  peer.
- ENet uses reliable channel 0 for orders, responses and chat. Coalescible
  snapshots travel over unreliable-ordered channel 1. The server integrates at
  20 Hz and publishes at 10 Hz one movement view per map and one private
  gameplay view per character, never a global snapshot.
- `gameplay_command_response` only confirms `request_id`, order, sequence and
  tick. State arrives through `gameplay_snapshot`, preventing a late reliable
  ACK from rewinding a newer snapshot. The client queue keeps up to 256 reliable
  packets and the two most recent snapshots; lossy traffic never evicts reliable
  responses.
- Chat is capped at 240 characters/960 bytes and is only broadcast — sender
  included — between active selections on the same map.
- Creation keeps a bounded per-session ledger of 64 `request_id`s: an identical
  retry returns the stored response, and a different payload with the same ID
  fails with `REQUEST_ID_CONFLICT`.
- The coordinator saves every 30 seconds. A failure is counted and retried after
  5 seconds; `autosave_metrics()` exposes attempts, successes, failures and the
  last code.

## Persistence and test accounts

`json_file_account_repository.gd` is a local/LAN adapter. It stores a salt and a
SHA-256 hash, never the plaintext password. It writes a temporary file, flushes
it and renames it over the destination in the same directory. That replacement
is atomic on Linux; no durability is promised against a power loss because
GDScript exposes no directory `fsync`.

No account is created implicitly. A development launcher must visibly call
`seed_test_accounts()` with its chosen credentials. The suite only uses
`alpha_test / alpha-pass-01` and `beta_test / beta-pass-02`, inside an ephemeral
`/tmp` directory.

For local-only use, bind `127.0.0.1`. For a trusted LAN you may bind `0.0.0.0`
and open the chosen UDP port in the firewall. The client connects to the host's
specific LAN IP, not to `0.0.0.0`.

## Reproducible verification

From the repository root:

```bash
godot --headless --path godot --script res://server/tests/run_enet_session_tests.gd
godot --headless --path godot --script res://server/tests/run_enet_gameplay_gateway_tests.gd
```

The first test preserves the legacy path of 74 checks. The second brings up the
coordinator constructor with three real clients and covers private selection
fields, per-map/per-character snapshots, isolated chat, strict ACKs, cross-owner
attacks, creation replay, rebinding without a clone, exhausted sequence,
autosave/retry and the bounded queue (133 checks).

## Explicit debt before Internet/production

- Reliable ENet does not encrypt traffic: passwords and tokens travel without
  TLS. This version is for localhost or an isolated/trusted LAN only.
- Salted SHA-256 avoids plaintext and precomputed tables, but it is not a
  password-resistant KDF. Production needs Argon2id/scrypt plus a schema
  migration, as well as TLS or an authenticated exchange.
- Rate limiting, login backoff, token expiry, external metric export and the
  MariaDB adapter are all missing.
- Creation coordinates the roster and the character file with a logical
  rollback, not a durable multi-file transaction. MariaDB will have to make it
  atomic.
- A failure on logout is retained as a pending aggregate in the coordinator and
  retried on autosave/reconnect/shutdown; the gateway counts and returns
  persistence failures instead of hiding them.
- The gateway limits packets per `pump`, population, sizes and catch-up, but
  per-IP/per-account limits and long soak/packet-loss tests are missing.
