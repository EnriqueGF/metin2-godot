# Playable Alpha 0.1: running it and evidence

## Status and scope of this runbook

The real composition of server, ENet, online client, content and aggregate
persistence already exists. This document explains how to prepare the content and
open a manual session. That is not yet the same as approving the Alpha: the full
E2E and the 30-minute soak remain pending an accepted run and evidence at the
project root.

The target for this cut is Linux, first on localhost and then, explicitly, on a
private and trusted LAN. ENet encrypts neither credentials nor sessions; this
server must not be exposed to the Internet.

## Prerequisites

- Linux with Bash, Python 3 and Godot `4.7.stable` available as `godot`. Another
  compatible executable can be specified with `GODOT_BIN`.
- The repository in a writable path, with room for the local artifacts under
  `generated/`.
- Local 0.4.1 sources, not included in Git:
  - client/assets in `/var/mnt/games/Metin2/source/client-0.4.1`, commit
    `bb19e9abda71c4545d35a3f9bf8cfedf3ce3c7b7`;
  - server/gamefiles in `/var/mnt/games/Metin2/source/server-0.4.1`, commit
    `7ee9c84bd348b94326aeaa7d6bbb2c8c6ca34318`.
- `config/source-layout.example.json` must describe those paths. The current
  preparation helper explicitly uses that file; it downloads no sources and
  copies no proprietary assets into the repository.

Initial check:

```bash
godot --version
python3 --version
test -d /var/mnt/games/Metin2/source/client-0.4.1
test -d /var/mnt/games/Metin2/source/server-0.4.1
```

## 1. Prepare the local content

From the repository root:

```bash
./scripts/prepare_alpha_content.sh
```

The script audits the sources and dependencies, converts terrain, objects,
attributes and server content, validates collision/catalog and checks the six
maps with Godot. The expected result ends with:

```text
METIN2_ALPHA_CONTENT_READY root=.../generated/maps maps=6
```

`generated/` is Git-ignored. The server and client scripts fail closed if they do
not find the required manifests there. To use a different local output, the same
`CONTENT_ROOT` must be passed to preparation, server and clients:

```bash
CONTENT_ROOT=/absolute/path/maps ./scripts/prepare_alpha_content.sh
```

## 2. Start the server and clients

In a first terminal:

```bash
./scripts/run_alpha_server.sh
```

The server listens on `127.0.0.1:13000` by default, loads the six maps,
idempotently creates the Alpha accounts and prints
`METIN2_NETWORK_SERVER_READY` when it is ready.

In a second terminal:

```bash
./scripts/run_alpha_client.sh
```

To open two windows against the same server:

```bash
./scripts/run_alpha_two_clients.sh
```

The initial window positions can be changed with `FIRST_CLIENT_POSITION=X,Y` and
`SECOND_CLIENT_POSITION=X,Y`. For a windowless, diagnostics-only run you can use
`GODOT_CLIENT_HEADLESS=1`.

Credentials, visible and seeded by the runtime:

| Account | Password |
| --- | --- |
| `alpha_test` | `alpha-pass-01` |
| `beta_test` | `beta-pass-02` |

The UI prefills the `alpha_test` account. In the second window you must type the
`beta_test` credentials manually to test two independent accounts.

Useful variables:

```bash
SERVER_PORT=13001 ./scripts/run_alpha_server.sh
SERVER_PORT=13001 ./scripts/run_alpha_client.sh
CONTENT_ROOT=/absolute/path/maps ./scripts/run_alpha_server.sh
```

Server and clients must share the port and the content root.

## 3. Login, creation and selection

1. Log in with one of the test accounts.
2. If the roster is empty, type a name of 2 to 24 ASCII bytes, alphanumeric or
   `_`.
3. Pick realm 1, 2 or 3 and press **Crear Warrior en reino seleccionado**.
4. Select the character from the roster and press
   **Entrar con personaje seleccionado**.

(The client UI is in Spanish, matching the canonical `locale_es`.)

Warrior is the only class in this Alpha. An account holds at most four
characters. Position, HP, Yang, inventory, equipment, quest, map and sequences
are all restored from a single persistent aggregate.

## 4. Controls and UI actions

- `WASD`: camera-relative movement; the client only sends intent and the server
  validates speed and collision.
- Click on the ground: provisional directed movement.
- Middle button dragged: orbit the camera. Wheel: zoom.
- Click on a mob: select a target. `Space` or **Atacar**: request an attack.
- Click on a drop: request pickup; there is also **Recoger seleccionado**.
- Inventory: **Usar** potions and **Equipar** compatible items. The equipment
  panel allows **Desequipar** on `weapon` or `body`.
- Click on NPC 9003: opens the General Shop window (potion 27001 or sword 10);
  it closes when the selection is lost. Distance, price, Yang and inventory are
  validated on the server.
- Click on Guard 20354: enables the quest interaction from the Character window.
  The guide shows the nearest Guard, Shop and Wild Dog.
- Canonical HUD: the original taskbar with HP/SP/ST gauges, quickslots, a minimap
  with radar (red mobs, yellow NPCs, cyan drops) and transparent chat. The
  right-hand buttons open the Character (equipment, quest, attack and pickup),
  Inventory and System (City1 ↔ City2 travel) windows.
- Chat: type in the transparent bottom line and press Enter or the send button.
  Only characters selected on the same map see it, sender included.

For testing and screenshots there is an optional automatic client flow:

```bash
./scripts/run_alpha_client.sh -- --auto-flow=HeroName
./scripts/run_alpha_client.sh -- --auto-flow=OtherHero:beta_test:beta-pass-02
```

It logs in with the given account (or the prefilled one), creates the Warrior if
the roster is empty and enters the world with no manual interaction.

Action ACKs contain no private state. HP, inventory, equipment, quest, map and
entities change only on receiving an authoritative selection or snapshot.

## Six cities and travel pairs

| Realm | City1 | City2 | Manifests |
| ---: | ---: | ---: | --- |
| 1, Shinsoo | map `1` | map `3` | `metin2_map_a1` ↔ `metin2_map_a3` |
| 2, Chunjo | map `21` | map `23` | `metin2_map_b1` ↔ `metin2_map_b3` |
| 3, Jinno | map `41` | map `43` | `metin2_map_c1` ↔ `metin2_map_c3` |

Movement, mobs, NPCs, drops and chat use per-map interest. Travel does not allow
crossing into another realm's pair.

## Persistent data and a clean restart

The server defaults to `SERVER_DATA_ROOT=user://metin2-server` and prints the
resolved Linux path in the `METIN2_NETWORK_SERVER_READY data=...` line. Inside it
creates:

- `accounts.json`, with salt/hash and roster;
- `character-aggregates/`, one atomic JSON per character.

For reproducible manual tests it is better to pick a new, explicit root instead
of deleting the usual profile:

```bash
SERVER_DATA_ROOT=/tmp/metin2-alpha-manual-01 \
  ./scripts/run_alpha_server.sh
```

Stopping the server in an orderly way saves the aggregates. For a clean restart,
stop it and start with another empty path, for example
`/tmp/metin2-alpha-manual-02`. Reusing the same path verifies persistence and
reconnection; using a different one starts with an empty roster, although the two
test accounts are seeded again.

## Private LAN: mandatory opt-in

A non-loopback bind is rejected without explicit authorization:

```bash
ALLOW_NON_LOOPBACK=1 \
SERVER_BIND=0.0.0.0 \
SERVER_PORT=13000 \
  ./scripts/run_alpha_server.sh
```

On each LAN client machine:

```bash
SERVER_HOST=192.168.1.50 \
SERVER_PORT=13000 \
  ./scripts/run_alpha_client.sh
```

Replace the IP with the server's real private address and allow only the chosen
UDP port in the firewall. `ALLOW_NON_LOOPBACK=1` adds no encryption, TLS,
password protection or Internet-grade security.

## Accepted automated evidence

The current counts this cut can quote are:

| Area | Command | Evidence |
| --- | --- | ---: |
| Python converters | `python3 -m unittest discover -s tools/tests -v` | 32 |
| Client controls | `godot --headless --path godot --script res://client/tests/client_controls_test_runner.gd` | 54 |
| Server foundation | `godot --headless --path godot --script res://server/tests/run_server_foundation_tests.gd` | 62 |
| Aggregate repository | `godot --headless --path godot --script res://server/tests/aggregate_repository_test_runner.gd` | 43 |
| Gameplay domain | `godot --headless --path godot --script res://server/tests/run_gameplay_domain_tests.gd` | 117 |
| Coordinator | `godot --headless --path godot --script res://server/tests/run_authoritative_game_coordinator_tests.gd` | 620 |
| Legacy ENet | `godot --headless --path godot --script res://server/tests/run_enet_session_tests.gd` | 74 |
| Coordinator gateway | `godot --headless --path godot --script res://server/tests/run_enet_gameplay_gateway_tests.gd` | 133 |
| Online client | `godot --headless --path godot --script res://client/online/tests/run_online_client_tests.gd` | 322 |
| Runtime composition | `./scripts/test_alpha_runtime_boot.sh` | 26 |

The numbers are each runner's own checks/assertions; they must not be added up as
if they were homogeneous cases. As an additional gate:

```bash
godot --headless --editor --path godot --quit
git diff --check
```

## E2E and soak gates: accepted evidence

Both gates were run against the current worktree (2026-07-18) and passed:

```bash
./scripts/test_alpha_all.sh
# ... METIN2_ALPHA_ONLINE_E2E_OK checks=308 maps=6 mobs=117 npcs=9
# METIN2_ALPHA_ALL_TESTS_OK

SOAK_SECONDS=1800 ./scripts/run_alpha_soak.sh
# METIN2_ALPHA_SOAK_OK seconds=1800.000 moves=18000 chats=2400
#   chat_events=4756 movement_snapshots=35956 gameplay_snapshots=35965
#   reconnects=29 autosaves=62 max_inbox=3 max_movement_gap_ms=994
#   max_gameplay_gap_ms=897
```

The E2E covers two clients, combat, drop/inventory/equipment, NPC/shop/quest, the
six maps, persistence and reconnection/rebind without a clone; the soak sustains
30 real minutes of load with autosave and bounded queues, now with the `M2GZ`
envelope compressing snapshots below the MTU. Also run the same day: the
reproducible manual test of two real concurrent clients with screenshots
(`generated/screenshots/two-clients-a.png` / `two-clients-b.png`).

## Verification against the original client

The original 0.4.1 game is run locally for comparison (docker server + Proton
client). `scripts/capture_client_goldens.sh {start|shot NAME|stop}` brings up the
stack and captures the window; menu navigation is manual because synthetic input
does not reach Proton under Wayland (see
`source-assets/visual-goldens/reference/`, Git-ignored).

Recorded evidence (2026-07-18): the Godot client's intro screen background
matches the original client with an MAE of 2.4/255 over the upper art region
(`compare_visual_golden.py compare`), and the side-by-side comparison
(`generated/reports/screenshots/intro-parity-side-by-side.png`) confirms
identical title, art, frames and logos; the login board and the golden virtual
keyboard reproduce the canonical layout of `loginwindow.py`. References for the
six cities are still pending manual capture (the original client needs physical
mouse navigation that this session cannot synthesize).

## Current visual state

- The local player, the remote one and the select/create screens use the
  canonical skinned Warrior (75 bones) with animations sampled from the original
  GR2 files: intro wait/selected/not_selected, wait, walk, run, attack, damage,
  dead and pick_up.
- The cities are populated with canonical authoritative content: 117 wild dogs,
  75 NPCs (weapon/armour/general shops, innkeepers, blacksmith, elders,
  alchemist, villagers and the 24 spear-carrying guard patrols, one batch per
  realm) and the 65 destructible Metin stones (vnums 8001-8007). Each uses its
  canonical animated model extracted from the client.
- Terrain with canonical splat (tile.raw + textureset + baked shadowmap), real
  per-sector water, fog/light from the `.msenv` and the zenith from the canonical
  per-map SkyBox gradient.
- 5,635 of 5,707 placements (98.7%) use converted canonical geometry: 237 GR2
  assets in three batches and the 31 real SpeedTree species (2,092 trees with
  bark, fronds and leaves from the zone composite).
- The 49 MSE effects are represented with per-class particle substitutes (fires,
  blue travel gates, leaves in the wind), recorded as placeholders alongside
  their .mse resource.
- Canonical audio: the field theme in all six cities (musicinfo.py),
  login/selection music registered, UI clicks, footsteps, sword and dog sounds,
  all validated by hash.
- Spanish login with the canonical virtual keyboard (51 keys shuffled per
  session, shift and symbols).

## Placeholders and known debt

- Drops use labelled geometric presentation.
- Exact MSE particle parity is pending (the substitutes preserve the meaning, not
  the exact look).
- Static SpeedTree leaves: no wind and no billboards; one tree
  (b1_pagodatree_rt2) comes from a single extraction because SpeedTree randomizes
  it between runs.
- The 23 placements of the one GR2 that Granny itself rejects as corrupt
  (`sign.gr2`) remain placeholders.
- The visual goldens (`config/visual-goldens.v1.json`) are ready but the
  references have to be captured from the original client locally
  (`source-assets/visual-goldens/reference/`); the gate fails closed without
  them.
- `ALPHA_PLACEHOLDER_` rules remain for balance, AI, drops, prices and the
  introductory quest adaptation. They do not represent exact 0.4.1 parity.
- Only the Warrior exists; the other classes and their systems are missing.
- Click-to-move and the collision presentation are provisional; authority stays
  on the server.
- ENet lacks encryption and per-IP/per-account rate limiting for production.
- Server packets above 1,200 bytes travel compressed in an `M2GZ` envelope (gzip
  with the size validated before inflating), so snapshots fit within the
  1,392-byte MTU; per-view pagination/delta is still desirable for production.
