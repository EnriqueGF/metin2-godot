# ADR 0003: offline GR2 conversion with GLB as the boundary

- Status: proposed, pending the rights and animation gate
- Date: 2026-07-18

## Context

City1/City2 depends on 238 unique GR2 files. The recovered DLL is 32-bit Granny
2.4.0.10 and does open the compressed files, but it must not become a dependency
of the Godot client or server. The OBJ/MTL spike allows inspection and has
proven rigid meshes, although Assimp may reorder their vertices.

## Proposed decision

Run the conversion as an offline tool, isolated from the game runtimes. The
boundary consumed by Godot will be GLB plus a versioned manifest with hashes,
toolchain, coordinates, source counts, materials and diagnostics. OBJ remains a
debugging artifact; the production converter will emit GLB directly and will not
ship the DLL, SDK or import libs with the game.

The proposal only becomes accepted once it is confirmed that the tool and its
outputs may be used and distributed within the project's scope, and once a rigid
mesh, an actor and its animations pass the golden comparisons.

## Consequences

- The Godot runtime consumes open formats and never loads Granny.
- The conversion can be pinned and repeated on an authorized workstation.
- A manifest makes losses detectable even if an importer reorders the internal
  geometry.
- A GLB writer has to be built with UV1, skinning, clips, pivots and
  Metin2-compatible materials.
- If the legal or technical gate fails, the affected assets need an authorized
  replacement; the runtime format does not change.
