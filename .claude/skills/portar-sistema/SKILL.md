---
name: portar-sistema
description: Mandatory flow for porting a Metin2 0.4.1 system/mechanic/window to Godot with 1:1 fidelity. Use ALWAYS when implementing or extending a game system (combat, skills, items, UI, quests, social...).
---

# Porting a system from the canonical source

Run these steps IN ORDER. Do not jump straight to the code.

## 1. Get your bearings

- Read the system's row in `docs/09-fidelidad-source.md` (living state) and in
  `docs/08-deuda-mecanicas.md` (full scope). Part of it may exist as PARTIAL or
  INVENTED: that gets replaced, not extended.
- Locate the original implementation with `docs/10-mapa-source.md`. The source
  lives in `source/` (READ-ONLY).

## 2. Mini-spec from the source (before touching Godot)

- Read the whole original implementation (C++ server in
  `source/server-0.4.1/src/game/src/`, C++/Python client in
  `source/client-0.4.1/src/` and `bin/pack/{root,uiscript}/`).
- Write down: exact files and LINES, verbatim formulas (respect integer
  divisions and operation order), constants and which table they come from, and
  side effects (messages, sounds, persistence).
- Tabular data (protos, tables): NEVER transcribe it by hand. Extend
  `tools/convert_gameplay_protos.py` (or the relevant converter) and consume the
  JSON in `generated/gameplay/`. Mind the encodings: protos are cp949,
  `names_es` is latin-1.

## 3. Implement

- Canonical values get a normal name plus provenance in a comment; every
  deliberate approximation is named `ALPHA_PLACEHOLDER_*` and listed in
  `alpha_placeholder_fields` (the `gameplay_catalog.gd` pattern).
- Domain tests for the new logic (suites in `godot/server/tests/`,
  `godot/client/online/tests/`).

## 4. Verify

- `./scripts/test_gameplay_parity.sh` if you touched catalog data.
- `./scripts/test_alpha_all.sh` (or whichever partial suite applies).

## 5. Record it (same commit)

- Update `docs/09-fidelidad-source.md`: new row/state with `file:line`
  provenance. If anything stays a placeholder, move it to the intentional
  deviations section with a removal plan.
- Nothing is marked FAITHFUL without verifiable provenance. When in doubt, mark
  it PARTIAL.
