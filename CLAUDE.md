# metin2-godot — rules for agents

Traceable migration of Metin2 0.4.1 (client + server) to Godot 4.7. Everything
is recreated 1:1 from the canonical source. **Nothing is invented.**

Documentation (`*.md`) and commit messages are written in **English**. Code
comments are still largely in Spanish; new code may use either, but do not mix
languages within a file.

## Canonical source (READ-ONLY)

- `source/client-0.4.1` and `source/server-0.4.1` (symlink to
  `/var/mnt/games/Metin2/source`, pinned by commit — see
  `config/source-layout.example.json`).
- **Modifying anything under `source/` is forbidden.** It is the immutable
  reference everything is audited against; the symlink does not prevent writes,
  this rule does.
- Key paths: server logic in `source/server-0.4.1/src/game/src/`, gamefiles in
  `source/server-0.4.1/gamefiles/`, client engine in
  `source/client-0.4.1/src/`, Python UI in
  `source/client-0.4.1/bin/pack/{root,uiscript}/`, locale in
  `source/client-0.4.1/bin/pack/locale/`. Full index:
  `docs/10-mapa-source.md`.
- **Encodings**: `mob_proto.txt`/`item_proto.txt`/`skilltable.txt` are
  cp949/EUC-KR and `*_names_es.txt` is latin-1. Reading them as UTF-8 corrupts
  names silently; use the converters in `tools/`.

## System state — what to trust

- `docs/09-fidelidad-source.md` is the **living state**: what is FAITHFUL, what
  is PARTIAL and what was INVENTED (written without looking at the source). It
  is updated on every mechanics/UI change.
- `docs/08-deuda-mecanicas.md` is the **total scope map** against the full
  0.4.1 (an audit snapshot; it may lag behind 09).
- State scale: `MISSING / SKELETON / PARTIAL / FAITHFUL / VERIFIED`.
  FAITHFUL = recreated from the source with `file:line` provenance.
  VERIFIED = additionally compared against the original client running.

## Fidelity rules (mandatory)

1. Before touching a system, check its row in `docs/09` (and `docs/08` for the
   full scope). Do not assume something is "already done" just because a window
   or a stub exists: it may be INVENTED or PARTIAL.
2. Nothing is marked FAITHFUL without **`file:line` provenance** from the
   canonical source, recorded in `docs/09-fidelidad-source.md`.
3. Every mechanics or UI change **updates `docs/09` in the same commit** (a new
   row or a corrected state). If you discover that something marked FAITHFUL is
   not, fix it in the doc: the honest record takes priority.
4. **Do not transcribe source tables by hand** (protos, exp, skills...): extend
   `tools/convert_gameplay_protos.py` (or another converter) and consume
   `generated/gameplay/*.json`. If a canonical value lives hardcoded in the
   catalog, it must pass the parity test: `./scripts/test_gameplay_parity.sh`
   (included in `test_alpha_all.sh`) compares the `GameplayCatalog` field by
   field against the source and breaks the suite on any divergence. Deliberate
   approximations are named `ALPHA_PLACEHOLDER_*`, listed in
   `alpha_placeholder_fields` and recorded in the deviations section of
   `docs/09`.
5. Original assets and their conversions live outside git (`generated/`,
   `source-assets/` — Git-ignored). Do not copy proprietary assets into the
   repo.

## GR2 mass extraction

Plan and inventory: `python3 tools/build_gr2_mass_plan.py`; execution:
`scripts/run_gr2_mass_extraction.sh` (see `docs/11-extraccion-masiva-gr2.md`).
Requires the Windows VM to be free: every script refuses to run if a QEMU
instance is up — do not force that check.

## Guided flows

- Porting a new system: skill `/portar-sistema` (spec from the source →
  implement → parity → docs/09).
- Auditing something already ported: skill `/auditar-fidelidad` (compare
  against the source and correct the state in docs/09).

## Quick commands

Source audit, smoke tests and converters: see `README.md`. Alpha tests:
`scripts/test_alpha_all.sh`. Requires `config/source-layout.local.json` (a copy
of the `.example` adjusted to this machine).
