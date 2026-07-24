# Metin2 Godot Migration

Traceable migration of the Metin2 40250 (`0.4.1`) client and server to Godot
4.7. The goal is not to wrap the old executable: it is to replace the renderer,
the simulation and the game server while keeping functional parity and
convertible data.

Current state:

- canonical sources recovered and pinned by commit;
- Shinsoo, Chunjo and Jinno City1/City2 audited: 108 sectors, 5,707 instances
  and zero known mandatory dependencies missing;
- deterministic heightfield converter run over all six maps;
- transitive graph of the 281 direct properties built;
- static GR2 spike run with a small prop and a real City1 building, both
  imported and rendered by Godot with materials;
- minimal shared client/server project running on Godot 4.7;
- reproducible verifier for the migration inputs;
- full plan, target architecture and criteria for the first vertical slice.

This is a baseline and a feasibility proof, not the migrated game. The gates for
GR2 actors/animations, SPT, MSE, collision, gameplay, networking, persistence
and distribution rights are all still open.

Original binaries and assets are not copied into this repository. Local paths
are configured by copying `config/source-layout.example.json` to
`config/source-layout.local.json`.

## Quick check

```bash
cp config/source-layout.example.json config/source-layout.local.json
python3 tools/audit_sources.py \
  --config config/source-layout.local.json \
  --output reports/source-audit.json
godot --headless --path godot -- \
  --smoke-test --expect-role=server
godot --headless --path godot -- \
  --role=client --smoke-test --expect-role=client
```

The audit exits with code `0` only when every mandatory check passes.

The first terrain converter stitches the samples of each sector, checks every
seam and emits R16 plus a deterministic manifest for the six maps:

```bash
python3 tools/convert_city_terrain.py
```

The known transitive object graph is checked with:

```bash
python3 tools/audit_city_asset_dependencies.py
```

The A1 heightfield viewer is opened with:

```bash
godot --path godot -- --role=client --terrain-map=metin2_map_a1
```

The GR2 Windows spike, texture packing and GLB validations are documented in
[docs/05-spike-gr2.md](docs/05-spike-gr2.md). Local outputs are generated under
`generated/`, which is Git-ignored; the repository ships no DLLs, headers,
libraries or proprietary assets.

See [the audit](docs/00-auditoria-origen.md),
[the plan](docs/01-plan-migracion.md) and
[the City1/City2 scope](docs/03-vertical-slice-city1-city2.md).

## Visual evidence

Shinsoo City1, live against the authoritative server: converted terrain and
canonical GR2 buildings, a City Guard NPC spawned from `npc.txt`, the skinned
Warrior, and the taskbar, minimap and inventory window recreated 1:1 from
`uiscript`.

![Shinsoo City1 running in Godot](docs/images/ingame-shinsoo.png)

The migration pipeline, from the raw heightfield to textured GR2 geometry:

| Full Shinsoo City1 heightfield | GR2 prop `general_obj_brazier` | GR2 City1 building `a1-009-hotel` |
|---|---|---|
| ![A1 heightfield](docs/images/a1-terrain.png) | ![Brazier prop](docs/images/brazier.png) | ![City1 hotel](docs/images/a1-009-hotel.png) |

The screenshots prove that Godot consumes the artifacts; they are not yet a
golden comparison against the original client. They are rendered from a local
copy of the original assets, which this repository does not distribute.

## Pinned reference sources

| Component | Version | Commit | Local path |
|---|---:|---|---|
| Client and assets | `0.4.1` | `bb19e9abda71c4545d35a3f9bf8cfedf3ce3c7b7` | `/var/mnt/games/Metin2/source/client-0.4.1` |
| Server and gamefiles | `0.4.1` | `7ee9c84bd348b94326aeaa7d6bbb2c8c6ca34318` | `/var/mnt/games/Metin2/source/server-0.4.1` |
| Engine | `4.7.stable` | `5b4e0cb0f` | `godot` |

The local `source/` symlink (Git-ignored) points at those sources so they can be
consulted with relative paths from the repo; they are **read-only** (see
`CLAUDE.md`).

These sources come from The Old Metin2 Project, which explicitly warns about
legal restrictions and security risks. The licensing gate described in the plan
must be completed before distributing any build.

## License

The code, tools and documentation **written in this repository** are released
under the [MIT](LICENSE) license.

That license covers only this project's original work. It does **not** cover —
and could not cover — anything belonging to Metin2.

## Legal notice

Metin2 is a registered trademark and a copyrighted work of Webzen / Ymir
Entertainment. This project is **not affiliated with, sponsored by or endorsed
by** them.

This repository is an engineering and preservation effort for educational
purposes. It deliberately contains **no**:

- game assets (models, textures, sounds, maps, `.eix`/`.epk` packs);
- proprietary binaries, DLLs, headers or libraries;
- copies of the original client or server source.

The only exception is the handful of screenshots in `docs/images/`, kept as
evidence that the pipeline works. They are renders, not redistributable assets:
no model, texture or map file can be recovered from them.

All of those are **local** inputs that each person must obtain on their own; the
paths are configured in `config/source-layout.local.json` and the derived
artifacts live in `generated/` and `source-assets/`, both Git-ignored.

Running this project requires your own copy of those materials. Using it to
operate a public server or to distribute builds containing original content may
infringe the rights of their holders: that is the responsibility of whoever does
it, not of this repository.

## Contributing

The project's working rules live in [CLAUDE.md](CLAUDE.md): 1:1 fidelity against
the canonical source, `file:line` provenance for anything marked FAITHFUL, and
an update to `docs/09-fidelidad-source.md` in the same commit as the change.
Contributions that add proprietary assets to the repo will not be accepted.

Documentation and commit messages are written in English.
