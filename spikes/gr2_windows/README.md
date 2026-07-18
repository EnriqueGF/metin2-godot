# GR2 static mesh extraction spike

This Windows-only spike uses the recovered Granny 2.4.0.10 SDK artifacts to inspect one
static Metin2 asset. It writes raw mesh coordinates to OBJ, per-binding materials to
MTL, and structural metadata to JSON.

## Build (x86)

The recovered `granny2.dll` is 32-bit, so open an **x86 Visual Studio Developer
Command Prompt** and run:

```bat
cd C:\path\to\metin2-godot\spikes\gr2_windows
set GRANNY_ROOT=C:\work\client\extern
set GRANNY_DLL=C:\work\client\bin\granny2.dll
build_x86.cmd
```

`GRANNY_ROOT` must contain `include\granny\granny.h`, `granny24.h`, and
`lib\granny24.lib`. The build script copies the matching 32-bit `granny2.dll` next to
the executable. The source deliberately rejects any compile-time Granny version
other than `__GRANNY_VERSION__=4` so a stale 2.9 build command cannot silently link
the wrong ABI.

## Run

```bat
build\gr2_extract.exe input.gr2 output.obj output.json
```

An optional fourth output argument overrides the default `output.mtl` path:

```bat
build\gr2_extract.exe input.gr2 output.obj output.json custom.mtl
```

The OBJ intentionally preserves Granny positions, normals, UV0, triangle winding,
and mesh-local geometry. It does **not** apply model `InitialPlacement`, art-tool basis
conversion, unit conversion, UV V flipping, skinning, or texture copying. The JSON
records this as `coordinate_policy: raw_granny` and includes art-tool basis data and
model placements for later comparison. A `PNT3322` conversion layout also captures
`TextureCoordinates1`; OBJ cannot represent two UV sets, so UV1 is serialized per
vertex in JSON and the JSON explicitly declares that OBJ uses `TextureCoordinates0`.
Meshes whose names begin with the legacy `2x` marker are recorded as double-sided.

The extractor rejects deformable meshes, malformed triangle groups, non-finite
vertices, and invalid indices rather than silently emitting misleading geometry.
Texture paths in `map_Kd`/`map_d` are the paths stored by Granny and may need mapping
to the unpacked client tree before an OBJ viewer can resolve them.
