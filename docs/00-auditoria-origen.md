# Audit of the original sources

Cut-off date: 18 July 2026.

## Conclusion

The old installation ended up split across several paths, so its shortcuts and
deployment are not a reliable base to migrate from. The recovered Git content,
however, does allow an intact baseline of the 0.4.1 client and server to be
pinned. No original has been deleted or moved.

The reproducible audit passes 81 of 81 mandatory checks. The six City1/City2
variants are present, their client and server metadata agree, and all 281 direct
object references can be resolved. There are four known warnings: two provisional
aliases and edge discrepancies in A3 and B3. MSE, MDE and the SPT runtime loads
have already been walked; validating the internal contents of GR2 batch by batch
is still pending. Two static GR2 fixtures have already been decompressed and
rendered in Godot, but actors and animations remain outside that proof.

## What was found installed

| Path | Observed state |
|---|---|
| /var/mnt/games/Metin2 test | About 4.2 GB. Contains the unpacked client packs and the Git objects, but not a complete working Git root. |
| /var/mnt/games/Metin2/Metin2 test | About 22 MB. Contains the Git root and index, executables and part of the deployment, but not the heavy tree. |
| /var/home/enrique/.local/share/Trash/files/Metin2 test/metin2-deploy | Leftovers from the deployment and MariaDB; not considered an intact copy nor a canonical source. |
| /var/mnt/games/metin2-buildvm | A ~31 GB Windows build VM used to compile the old client. |
| /var/home/enrique/.local/share/metin2-prefix | Wine prefix of the old client. |

The desktop launchers point at /var/home/enrique/Escritorio/Metin2 test, a path
that no longer exists. That does not prove code is missing: it proves the
operational setup was left broken.

Docker still holds the server, web and database images, but no Metin2 containers
were running during this audit. The server image includes gamefiles and maps; it
does not replace the server's C++ repository.

## Reconstructed canonical sources

| Component | Path | Pinned commit | Result |
|---|---|---|---|
| Client, code and assets | /var/mnt/games/Metin2/source/client-0.4.1 | bb19e9abda71c4545d35a3f9bf8cfedf3ce3c7b7 | 56,037 versioned files, none missing or modified, clean fsck |
| Server and gamefiles | /var/mnt/games/Metin2/source/server-0.4.1 | 7ee9c84bd348b94326aeaa7d6bbb2c8c6ca34318 | Clean repository at tag 0.4.1, with the code and the six in-scope maps |

The canonical client was reconstructed by non-destructively combining the
existing Git root and objects. The 25 versioned files missing from the split copy
— inherited documentation and SDKs for Granny, Miles, SpeedTree and DirectX —
were restored from the Git objects themselves. The copy uses Btrfs reflinks: its
logical size is about 4.2 GB, but the exclusive space it added was about 7 MiB at
the time it was created.

## City1 and City2

A terrain sector is 128 by 128 cells. CELLSCALE is 200 Metin2 units, i.e. 2
metres, so each sector spans 256 by 256 metres.

| Realm | City | ID | Map | Grid | Dimension | Metin2 base | Sectors | Objects |
|---|---:|---:|---|---:|---:|---:|---:|---:|
| Shinsoo | 1 | 1 | metin2_map_a1 | 4×5 | 1,024×1,280 m | 409600, 896000 | 20 | 975 |
| Shinsoo | 2 | 3 | metin2_map_a3 | 4×4 | 1,024×1,024 m | 307200, 819200 | 16 | 1,082 |
| Chunjo | 1 | 21 | metin2_map_b1 | 4×5 | 1,024×1,280 m | 0, 102400 | 20 | 1,213 |
| Chunjo | 2 | 23 | metin2_map_b3 | 4×4 | 1,024×1,024 m | 102400, 204800 | 16 | 988 |
| Jinno | 1 | 41 | metin2_map_c1 | 4×5 | 1,024×1,280 m | 921600, 204800 | 20 | 871 |
| Jinno | 2 | 43 | metin2_map_c3 | 4×4 | 1,024×1,024 m | 819200, 204800 | 16 | 578 |

Combined result:

- 108 sectors present (20+16 per realm), with no gaps in the grids;
- the ten core files of every sector are present;
- headers and sizes of height.raw, attr.atr, tile.raw, water.wtr, shadowmap.raw
  and the DDS files validated;
- A1, B1, C1 and C3 have identical heights on all their edges; A3 keeps 7
  differing samples on one edge and B3 keeps 13 across two edges;
- the server's Setting.txt and the client's setting.txt agree on scale, size,
  base, textures and environment;
- the server map IDs are 1, 3, 21, 23, 41 and 43;
- every map contains Town, server_attr and the boss, npc, regen and stone
  tables;
- 5,707 instances use 281 unique CRCs, all unambiguously resolved in a catalog
  of 1,328 CRC-bearing properties.

The resolved direct references are 241 GR2, 32 SPT and 8 MSE. After dedup they
are 238 GR2, 31 SPT and 8 MSE. All 238 GR2 belong to the same 32-bit
little-endian family, version 6 with eight sections; their 5,720,698 bytes pass
structural inspection. The local spike with Granny 2.4.0.10 already opens a
representative prop and building; the other 236 have not yet been validated
internally batch by batch. Two properties reference the old Korean paths:

| Declared path | Existing provisional alias |
|---|---|
| ymir work/zone/공용/hay_01.gr2 | ymir work/zone/b/obj/hay_01.gr2 |
| ymir work/zone/공용/hay_02.gr2 | ymir work/zone/b/obj/hay_02.gr2 |

The alias avoids losing the object, but it will not be considered final until
geometry, materials and placement are compared against the reference client.

### Original height discrepancies

The converter compares the 129 shared samples of each pair of sectors. It found
20 differences at the origin:

| Map | Samples | Affected edges | RAW maximum | Physical maximum |
|---|---:|---:|---:|---:|
| metin2_map_a3 | 7 | 1 | 51 | 0.255 m |
| metin2_map_b3 | 13 | 2 | 49 | 0.245 m |

The per-sector R16 files keep both values. The combined atlas provisionally uses
the preceding sector in X/Y order and records every choice in the manifest. That
policy will not be approved as the definitive fix until the three edges are
compared in the original client.

## What this audit does and does not guarantee

It guarantees that the pinned inputs and the first set of maps are reproducible,
and that their direct references are present. The known transitive graph contains
303 assets and 403 links. The dependencies of the eight MSE, four MDE and 31 SPT
resolve with no mandatory absences. The eight implicit MSS files do not exist,
but the legacy client treats them as optional audio. It does not yet guarantee:

- that every GR2, SPT or MSE can be converted legally and technically;
- that all their nested textures, animations, particles and sounds exist;
- that the old database in the trash is intact;
- that the legacy client or server is safe to expose to the Internet;
- that the content carries sufficient rights to redistribute a build.

The server README warns that some public exploits remain unpatched. The legacy
system must only be used as a local behavioural oracle, isolated from untrusted
networks.

## Repeating the check

From the root of this repository:

~~~bash
python3 -m unittest discover -s tools/tests -v
python3 tools/audit_sources.py \
  --config config/source-layout.example.json \
  --output reports/source-audit.json
~~~

A zero exit code means every mandatory check passed. The warnings, including the
provisional aliases, stay visible in the report.
