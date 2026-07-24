# Provisional client controls (Alpha 0.1)

This module separates three responsibilities:

- `local_player_input.gd` turns WASD and mouse raycasts into sequenced intents.
  It does not move the avatar.
- `local_avatar_presenter.gd` shows local prediction so the controls feel
  responsive. Its position is not authoritative game state.
- `apply_authoritative_snapshot(position, acknowledged_sequence)` is the
  provisional entry point for reconciliation: it discards stale snapshots,
  smoothly corrects small errors and snaps on large divergences.

A click keeps its origin, `requested_target` and `presentation_target`, capped at
40 metres purely so the sandbox prediction cannot run away indefinitely.
`movement_wire_adapter.gd` converts origin→destination into a quantized axis and
discards the positions: no client-proposed coordinate crosses the trust
boundary. This steering is provisional until authoritative navigation exists;
the local cap grants the client **no** validity or authority.

The legacy client served as a behavioural reference: the keyboard combines
directions relative to the camera and smart-click prioritizes actors/objects
over ground (`PythonPlayerInputKeyboard.cpp` and `PythonPlayerInputMouse.cpp`).
Its local movement model has **not** been carried over as a networking design.

Provisional pieces still missing before production:

- transport and a resend buffer for pending inputs with real ACKs;
- navmesh/pathfinding and server-side destination validation;
- collision, speed and states derived from authoritative data;
- animations and the final model; the cyan capsule is explicitly labelled
  `AVATAR PROVISIONAL`;
- final targeting rules, UI and selection filters.

Run the sandbox:

```bash
godot --path godot -- --role=client --client-controls-sandbox
```

Run headless tests:

```bash
godot --headless --path godot \
  --script res://client/tests/client_controls_test_runner.gd
```
