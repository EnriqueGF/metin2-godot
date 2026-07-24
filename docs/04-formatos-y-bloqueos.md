# Formats, conversion and blockers

## Pipeline rule

The original assets are read-only inputs. Conversion runs outside Godot and
produces deterministic artifacts, with a manifest, converter version, input
checksum and diagnostics. Godot consumes documented, open formats; the game will
not depend on proprietary SDKs at runtime.

Path normalization is part of the contract:

- backslashes and Windows drives are converted into virtual paths;
- lookup is case-insensitive because the origin was;
- texts are read as UTF-8 and, if that fails, CP949;
- every substitution requires an explicit versioned alias;
- an unresolved dependency fails the content build.

## Initial inventory

| Input | Verified structure | Proposed target | Risk |
|---|---|---|---|
| setting.txt / Setting.txt | Scale, grid, base, texture set and environment | JSON/Resource map manifest | Low |
| height.raw | 131×131 little-endian uint16; the core is 129×129; A3/B3 have 20 original edge differences | Exact per-sector R16 and an atlas with policy/manifest | Low/medium |
| attr.atr | 2634 header, 256×256 bytes | Collision/attribute mask and server data | Low |
| tile.raw | 258×258 texture indices | Splat masks or GPU indices | Medium |
| water.wtr | 5426 header, 128×128 map and layer heights | Water mesh/mask and Resource | Medium |
| shadowmap.raw / DDS | RGB565 and 256×256 DDS | Godot-importable texture | Low |
| minimap.dds | 256×256 DDS | Generated atlas/minimap | Low |
| areadata / areaproperty | Instances, transforms and CRC | Instance scene with stable IDs | Low |
| property | CRC to building, tree or effect | Normalized intermediate catalog | Low |
| textureset and MSENV | Terrain and environment textures | Materials, WorldEnvironment and manifest | Medium |
| DDS, TGA, PNG, JPG | Images | PNG/KTX2 or native import, depending on tests | Low/medium |
| GR2 | Granny: meshes, skeletons and animations | glTF/GLB and AnimationLibrary | High |
| SPT | SpeedTree: trees and billboards | Converted GLB/billboards or an authorized replacement | High |
| MSE and effect scripts | Particles, materials and nested references | Godot VFX scenes | High |
| WAV and MP3 | Audio | WAV/OGG and Godot buses | Low |
| MSM/MSA/MOTLIST and actor data | Models, motions and bindings | Actor manifests and state machines | High |
| server_attr | Compact map attributes for the server | Authoritative navigation/collision grid | Medium |
| npc/regen/stone/boss/Town | Spawns and town points | Shared content resources | Low |
| mob_proto/item_proto | Gameplay tables | Validated intermediate schema | Medium |
| Lua quests | Quest logic and state | Semantic migration to a versioned quest API | Very high |

## Blockers that must be resolved first

### Granny GR2

This is the critical path for geometry and animation. The mere presence of the
inherited headers and libraries grants no redistribution right on its own, nor
does it guarantee a modern conversion. The spike must:

1. inventory the versions and internal dependencies of every GR2 in use;
2. demonstrate a repeatable conversion of a building, a skinned character and an
   animation;
3. compare axes, scale, bind pose, materials, UVs and clips against the
   original;
4. document the tool and its usage rights;
5. pick an authorized replacement if the legal or technical gate fails.

The 238 unique GR2 files in the slice are 32-bit little-endian version 6 and use
type 2 section compression. The procedure and candidate toolchains are in
docs/05-spike-gr2.md.

Technical state as of 18 July 2026: the recovered runtime is Granny 2.4.0.10. An
isolated CLI extractor has deterministically converted a prop and
`a1-009-hotel.gr2` (17,326 source vertices, 9,512 triangles and 16 groups), and
Godot has loaded both GLB files with their textures. This proves the viability
of representative rigid meshes; it does not close the GR2 gate: the full batch,
golden comparisons of transforms/materials, direct GLB, skinning, animations,
performance and a rights review are all still missing.

### SpeedTree SPT

The 32 Tree references in City1/City2 (31 unique SPT files) require verifying the
format version and the licences. The spike must choose between conversion,
geometry baking with billboards, or visual substitution. Wind and levels of
detail will be rebuilt with Godot materials and MultiMesh, not with the old
runtime.

### MSE effects

Eight direct properties point at MSE, but a single effect can chain textures,
meshes, sounds and further scripts. A parser that produces a dependency graph is
needed before the VFX work can be estimated.

### Quests and server rules

The old C++ and Lua code is a behavioural specification, not a library to be
loaded inside the new server. Before porting quests, we must settle on a reduced
API, flag persistence, deterministic timers, cancellation, versioning and
compatibility tests.

## Content pipeline gates

1. Integrity: zero undeclared or ambiguous references.
2. Legal: tool and output redistributable within the project's rights.
3. Geometry: scale, axes, pivots and transforms compared.
4. Appearance: materials, transparency, lighting and VFX within an agreed visual
   tolerance.
5. Animation: skeleton, root motion, events and duration compared.
6. Performance: LOD, batching, memory and import times measured.
7. Reproducibility: two runs with the same input produce the same checksums, or
   justified differences.

Full game parity must not be promised until these gates are passed.
