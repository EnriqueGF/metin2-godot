# City1/City2 server content contract

## Result

`convert_city_server_content.py` reconstructs the `Town.txt` positions and every
rule in `npc.txt`, `regen.txt`, `stone.txt` and `boss.txt` for the six maps. The
result preserves the original vnums and global coordinates; it does not invent
NPCs, mobs or spawns to fill gaps.

| Map | Rules | Unique vnums |
|---|---:|---:|
| `metin2_map_a1` | 1,052 | 70 |
| `metin2_map_a3` | 597 | 61 |
| `metin2_map_b1` | 1,037 | 71 |
| `metin2_map_b3` | 550 | 61 |
| `metin2_map_c1` | 1,048 | 71 |
| `metin2_map_c3` | 595 | 61 |
| **Total** | **4,879** | — |

Each `server_content_manifest.json` declares the `metin2.city_server_content`
schema version 1, the server commit, hashes of the six sources, the
local/global/Godot position, area, direction, respawn time, maximum count,
aggressiveness and a file/line reference.

## Preserved semantics

The parser follows `src/game/src/regen.cpp`:

- `m`: individual mob/NPC;
- `g`: group;
- `ga`: aggressive group;
- `e`: exclusion area with no vnum;
- `r`: group of groups;
- `s`: free map spawn.

Duration accumulates `h/m/s` suffixes like the legacy code; a digit string with
no suffix is worth zero. The percentage field is preserved as
`percent_legacy_ignored`, because the 0.4.1 reader consumes it but never applies
it. Resolving `group`/`group_group` against their tables and running respawns
belongs to the authoritative simulation, not to the converter.

## Consumption and validation

`godot/server/content/city_content_catalog.gd` loads the six manifests as a unit
and fails closed. It verifies the schema and exact fields, map identity, hash
presence/format, counts, vnums, unique IDs, Town, global bases, the centred
transform and the bounds of every spawn centre. It exposes per-map/per-vnum
queries and the Alpha pairs `1↔3`, `21↔23`, `41↔43`.

The pairs are an Alpha routing decision, not a claim that the 0.4.1 server
contained a single canonical portal. The destination uses the original general
Town and must be subject to the gameplay travel rules.

Reproduction:

```bash
python3 tools/convert_city_server_content.py
godot --headless --path godot \
  --script res://tools/validate_city_content_catalog.gd -- \
  --content-root="$PWD/generated/maps"
```

Validation additionally cross-checks every Town against `server_attr`; all six
are walkable. The derived artifacts stay in `generated/`, outside Git.

## Current limit

The catalog makes the data consumable, but it does not claim that living
entities already exist. Instantiation, interest management, AI, combat, drops
and respawn only count once the authoritative gameplay suite exercises them and
the client receives them over the network.
