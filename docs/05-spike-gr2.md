# GR2 spike

## Conclusion as of 18 July 2026

Technical conversion of City1/City2 rigid GR2 meshes is viable. A CLI extractor
built against the recovered Granny 2.4.0.10 ABI opened two fixtures, produced
OBJ/MTL/JSON with hashes, and Godot 4.7 loaded textured GLB files derived from
both. The second fixture is the real City1 building `a1-009-hotel.gr2`: 17,326
source vertices, 9,512 triangles and 16 material groups.

This does not close the full GR2 gate. It only proves representative rigid
meshes. Still pending: validating the 238 City files batch by batch, writing GLB
directly, comparing transforms/materials against the original client, converting
actors and animations, measuring performance and resolving the permitted use of
the toolchain and its outputs.

## Verified inventory

| Field | Result |
|---|---:|
| Unique files in City1/City2 | 238 |
| Combined size | 5,720,698 bytes |
| Signature | `b867b0caf86db10f84728c7e5e19001e` |
| Endianness / pointer | little-endian / 32-bit |
| File version | 6 across all 238 |
| Sections | 8 across all 238 |
| Section compression | 1,666 type 2 sections and 238 uncompressed |
| Tags | 237 with `2147483664` and 1 with `2147483663` |

The declared sizes and section tables are within range across all 238 inputs.
Inspecting `granny2.dll` and checking at runtime pin its exact version at
2.4.0.10; the client also retains headers/import libs from other revisions, but
they do not match the DLL in use. The extractor requires `__GRANNY_VERSION__=4`
and `granny24.lib` to prevent a silent ABI mix.

The local presence of a DLL, headers or import libs does not by itself determine
the rights over them or over the assets.

## Toolchain evaluation

### Granny SDK

This is the technical interpretation closest to the legacy client. The
[official Granny FAQ](https://www.radgametools.com/granny/faq.html) explains that
an SDK licence included the runtime and its source, and that exporters were
licensed separately. That general information does not settle whether this
project's recovered artifacts may be used to produce or distribute a new build; a
specific review is needed before distributing any output.

### LSLib

[LSLib](https://github.com/Norbyte/lslib) is published under MIT and claims GR2
import/export support. However, its
[GR2 reader](https://github.com/Norbyte/lslib/blob/master/LSLib/Granny/GR2/Reader.cs)
delegates the Granny compressions to a wrapper that loads `granny2.dll`. Since
the City corpus uses type 2 compression, it offers no standalone decompressor
here.

A review of its current glTF exporter also shows a single primitive with a
`Dummy` material per mesh and an identity transform on the rigid path. That may
serve as a code base or diagnostic, but on its own it does not preserve the
groups, materials and placement Metin2 needs. LSLib's MIT licence also grants no
extra rights over the DLL or third-party assets.

### Isolated Windows extractor

`spikes/gr2_windows/gr2_extract.cpp` was implemented against Granny 2.4.0.10. The
executable:

- reads from memory without modifying the GR2;
- rejects deformable meshes and invalid data instead of faking geometry;
- preserves raw positions, normals, UV0, indices and winding order;
- records UV1 in JSON when present, because OBJ cannot represent two channels;
- exports per-material groups, texture paths and the `Blend` case used by
  `EterGrnLib`;
- records `ArtToolInfo`, `InitialPlacement`, layout and index width.

It was compiled and run inside a disposable qcow2 overlay. The `win.qcow2` base
image was not modified, Windows shut down cleanly and the layer passed
`qemu-img check`. The reproducible procedure is in
`spikes/gr2_windows/OVERLAY.md`. Neither the DLL, the SDK, the compiled
executable nor the assets are versioned in this repository.

## Executed results

| Metric | Brazier | City1 hotel |
|---|---:|---:|
| Fixture | `zone/b/obj/general_obj_brazier.gr2` | `zone/a/building/a1-009-hotel.gr2` |
| GR2 SHA-256 | `130c2a0a8011f21e442bf1b17317fa48cc4ca3359aba2760806605a73ab7d7d3` | `2e83024ee6633fb839da0f71b90bdfc6d10d47833a68c2bfbfe63aa2c0ef13fa` |
| Rigid meshes | 1 | 1 |
| Source vertices | 288 | 17,326 |
| Indices / triangles | 504 / 168 | 28,536 / 9,512 |
| Groups used | 1 | 16 |
| Unique textures packed | 1 | 4 |
| Godot: surfaces/materials | 1 / 1 | 16 / 16 |
| Embedded GLB SHA-256 | `58599b7ad7d1b116a0d8585dd6c5c9c5d5020e646337d2a07c192f8a3c5c2802` | `7641cacc2850e13b868cf1468ba50a36ba6b86f7c1b5eeedf9ecd70b93d435d1` |

The brazier was run twice and the OBJ, MTL and JSON were byte-for-byte
identical:

| Output | SHA-256 |
|---|---|
| OBJ | `f0097c109858f95ec6e1814c21895fcb69f6afdfa7cd1a5c37e00daf60fe2c39` |
| MTL | `0ec74286aec3c6ee72223aaa7abd5b9928926bdf0d7c454b71f24449a469327f` |
| JSON | `0b61e323553a875a6662b49e45924bde805d76eaaec6474b304aa7c7a362b5aa` |

For the hotel, the extractor's raw outputs have these hashes:

| Output | SHA-256 |
|---|---|
| OBJ | `5723a869934b25e6fdadc4a78a91d300b853c6d6430fd297a116d8a89841398f` |
| MTL | `945ca5a854fb79cb1e730e31a854e0dde9f00405507332ef8da0da7186ac809b` |
| JSON | `b9399a11683f0028f409fa3bade84132343afed1dc3c2abb0a678547c8ea8b20` |

`tools/prepare_gr2_obj_assets.py` resolved the four textures following the
`pack/Index` order, chose the `patch1` revisions over `Zone`, converted DDS to
PNG and left a deterministic manifest. Godot confirmed 28,536 indices, 9,512
triangles, 16 surfaces with materials and four embedded images.

The OBJ/Assimp importer produced 15,445 vertices in Godot against the 17,326 of
the origin, by reorganizing the referenced geometry. Indices and triangles were
preserved and the image is coherent, but this difference rules OBJ out as the
final boundary: the next converter must write GLB directly and validate the
source counts from its manifest.

## Coordinates and appearance

`ArtToolInfo` declares 100 units per metre and the basis `right=(1,0,0)`,
`up=(0,0,1)`, `back=(0,-1,0)`. The viewer applies, as an explicit hypothesis:

```text
raw (x, y, z) -> Godot (x, z, -y), scale 0.01
```

With it, the hotel occupies an AABB of roughly `35.887 × 15.600 × 19.904 m`. The
transform is based on the metadata, but it still has to be compared against
`EterGrnLib` and golden cameras from the original client. `InitialPlacement` is
recorded and is not yet part of the OBJ bridge.

Visual evidence (versioned copies in [../docs/images/](images/)):

- [`brazier.png`](images/brazier.png)
- [`a1-009-hotel.png`](images/a1-009-hotel.png)

The hotel capture shows real geometry and textures; a dark area on the
roof/back must be reviewed against the original client's lighting and material
flags. The screenshot alone does not approve parity.

## Repeating the diagnostic bridge on the host

After recovering `output.obj`, `output.mtl` and `output.json` from the overlay,
the portable package and its validation are reproduced as follows. The output
directory must be new or empty:

```bash
raw_dir=generated/gr2-spike/fixture/run-1
portable_dir=generated/gr2-spike/fixture/portable

python3 tools/prepare_gr2_obj_assets.py \
  --obj "$raw_dir/output.obj" \
  --mtl "$raw_dir/output.mtl" \
  --metadata "$raw_dir/output.json" \
  --output-dir "$portable_dir"

assimp export "$portable_dir/model.obj" \
  "$portable_dir/model-external.glb" -f glb2

godot --headless --path godot \
  --script res://tools/repack_glb.gd -- \
  "../$portable_dir/model-external.glb" "../$portable_dir/model.glb"

godot --headless --path godot \
  --script res://tools/validate_glb.gd -- "../$portable_dir/model.glb"

godot --path godot -- \
  --role=client --model-glb="../$portable_dir/model.glb"
```

This bridge requires ImageMagick for DDS→PNG and Assimp for OBJ→GLB. It is an
inspection route; ADR 0003 proposes removing Assimp/OBJ from the final contract.

## Status against the criteria

| Criterion | Status |
|---|---|
| CLI, hashes and toolchain version | Met for both fixtures |
| Determinism | Met byte-for-byte across two brazier runs |
| Rigid mesh, 16/32-bit, normals, UV0, groups and textures | Met on the fixtures; UV1 only lives in JSON |
| GLB import by Godot | Met, with materials and embedded images |
| Scale, axes, pivots and flags vs. the original client | Partial; the golden test is missing |
| Direct GLB with no OBJ reorganization | Pending |
| Batch of the 238 City GR2 and the minority tag | Pending |
| Skeleton, weights, clips, events and root motion | Pending |
| Performance/LOD | Pending |
| Rights review for the tool and its outputs | Pending |

## Next fixtures and exit gate

| Fixture | Status / purpose |
|---|---|
| `general_obj_brazier.gr2` | Done: small static mesh |
| `a1-009-hotel.gr2` | Done: multi-group building with four textures |
| City GR2 with UV1 | Locate via batch extraction and validate the second channel |
| GR2 with tag `2147483663` | Locate and run |
| Character + idle/walk/attack | Validate skeleton, weights, clips, events and root motion |

GR2 stops being a blocker only when:

1. the City batch finishes with no silent losses;
2. direct GLB and its manifests pass structural tests;
3. buildings and actors pass geometric/visual/animation comparisons;
4. performance and LOD budgets are pinned;
5. the rights review authorizes the intended use, or replacements are approved.

Until then, failures are not swapped for silent boxes and full parity is not
claimed.
