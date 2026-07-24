# City1/City2 collision contract

## Result

The six `attr.atr` / `server_attr` pairs convert without altering the sources and
have full parity for `block`, `water` and `banpk`: zero discrepancies across
28,311,552 server cells. The comparison also preserves the remaining payload and
matches once `0x80` is excluded, which the legacy server reserves for
`ATTR_OBJECT` at runtime.

| Map | Client | Authoritative server | Raw differences | Differences without `0x80` | Core flag differences |
|---|---:|---:|---:|---:|---:|
| `metin2_map_a1` | 1024×1280 | 2048×2560 | 0 | 0 | 0 |
| `metin2_map_a3` | 1024×1024 | 2048×2048 | 4,194,304 | 0 | 0 |
| `metin2_map_b1` | 1024×1280 | 2048×2560 | 0 | 0 | 0 |
| `metin2_map_b3` | 1024×1024 | 2048×2048 | 0 | 0 | 0 |
| `metin2_map_c1` | 1024×1280 | 2048×2560 | 3,250,160 | 0 | 0 |
| `metin2_map_c3` | 1024×1024 | 2048×2048 | 4,194,304 | 0 | 0 |

The raw differences in A3/C1/C3 are exclusively pairs whose client value is the
server value plus 128, for example `201 → 73`. They are recorded, not hidden.
Interpreting `0x80` as a bit excluded from the comparison comes from the server
contract (`ATTR_OBJECT = 1 << 7`), not from a visual assumption.

The values of those three maps also contain `0x08` and `0x40`. The converter
preserves them and labels them as semantically unclassified bits. They must not
be reused until the original producer is located or their behaviour is
demonstrated.

## Oracle and format

The 0.4.1 implementation pins down the following facts:

- the client reads a packed header of three little-endian `uint16` with magic
  `2634`, width 256 and height 256, followed by 65,536 row-major bytes;
- each client cell measures 100 source units, i.e. 1 m;
- `block=1`, `water=2` and `banpk=4` on both client and server;
- the server splits the map into 6,400-unit sectrees and 50-unit cells: each
  decoded block is a row-major 128×128 matrix of `uint32`;
- `server_attr` starts with `int32` width and height, and for each section in
  Y/X order contains an `int32` length and an LZO1X stream;
- authoritative movement rejects `ATTR_BLOCK | ATTR_OBJECT`, so water or `banpk`
  alone do not imply a non-walkable cell.

Local oracle references:

- client: `src/PRTerrainLib/Terrain.h`, `Terrain.cpp` and
  `src/GameLib/MapOutdoor.cpp`;
- server: `src/game/src/sectree.h`, `sectree.cpp`, `sectree_manager.cpp`,
  `lzo_manager.cpp` and `src/libgame/src/attribute.cc`.

## Generated artifacts

`python3 tools/convert_city_attributes.py` creates, under
`generated/maps/<map>/`:

- `client_attributes_u8.bin`: assembled client raster, row-major uint8;
- `server_attributes_le_u32.bin`: decompressed authoritative raster, row-major
  LE uint32;
- `collision_manifest.json`: `metin2.city_collision` contract, version 1.

The manifest contains the expected commits, hashes of every `attr.atr`, the
`server_attr` hash, hashes of both outputs, dimensions, resolution, global base,
value histograms, flag counts, unclassified bits, the semantics of `walkable`
and every discrepancy pair. A core difference, or one in the normalized static
payload, makes the command exit with code 1. Invalid structures, sizes, headers,
grids or LZO streams exit with code 2.

The original files and their converted rasters stay in `generated/`, which is
Git-ignored. The versioned fixtures are synthetic and CC0; they contain no game
bytes.

## Consumption in Godot

`godot/shared/world/collision_grid.gd` loads only the server raster, checks the
schema, parity, dimensions and SHA-256, and exposes queries by cell, source
metres or Godot `Vector3` for:

- the full flags;
- `block`, `water` and `banpk`;
- `walkable`, defined as the absence of `block|object`;
- out-of-map bounds, which always fail closed.

The centred transform matches the terrain loader:

```text
source_x_m = godot_x + map_width_m / 2
source_y_m = map_height_m / 2 - godot_z
```

`godot/shared/world/collision_registry.gd` loads the six maps atomically and
cross-checks `server_id`, name, global base, dimensions and resolution against
`CityMapRules`. Its `is_walkable_global(map_id, Vector2i)` API takes the global
integer coordinates stored by `PlayerState` directly. Out of map, an unknown ID
or an incomplete registry always return `false`.

The intended wiring into the world needs no extra adapters:

```gdscript
var collision_registry := Metin2CollisionRegistry.new()
if collision_registry.load_all(content_root) == OK:
	world.set_position_validator(collision_registry.position_validator())
```

Reproducible validation of one map:

```bash
godot --headless --path godot \
  --script res://tools/validate_collision_grid.gd -- \
  --collision-content-root="$PWD/generated/maps" \
  --collision-map=metin2_map_a1
```

The registry and its `Callable` are validated over the six maps with:

```bash
godot --headless --path godot \
  --script res://tools/validate_collision_registry.gd -- \
  --collision-content-root="$PWD/generated/maps"
```

The test cross-checks local and global queries for one walkable and one blocked
cell of every map, plus the bounds and an unknown map ID.

## Milestone limit

The raster proves the initial static collision and makes authoritative movement
possible. `ATTR_OBJECT` is also modified at runtime by legacy server buildings;
the new server will need a separate mutable layer before promising parity for
dynamic objects. The `0x08` and `0x40` bits remain explicit semantic debt.
