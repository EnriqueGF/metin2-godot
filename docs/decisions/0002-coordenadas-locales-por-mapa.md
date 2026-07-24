# ADR 0002: persisted Metin2 integers and per-map local coordinates

- Status: accepted
- Date: 2026-07-18

## Context

The origin uses integer global positions with `BasePosition`, while Godot uses
floats for `Node3D`. The six cities are globally separated, but each one is
roughly a kilometre across and is loaded as an independent level.

## Decision

Persist and transmit the canonical position as Metin2 integers, at 100 units per
metre. Convert it through a single `SourceTransform` into per-map centred Godot
coordinates. Origin X becomes Godot X; origin Y becomes negative Z, the same way
the legacy renderer built its ground axis. Keep `BasePosition` in the manifest
and do not enable double-precision builds by default.

## Consequences

- No cumulative loss on save/load nor when comparing against the legacy client.
- Physics and rendering work close to the origin.
- Portals and travel convert by map ID plus canonical position.
- Every axis inversion and rounding must have golden tests.
- If a much larger continuous map appears, this ADR is reopened with
  measurements.
