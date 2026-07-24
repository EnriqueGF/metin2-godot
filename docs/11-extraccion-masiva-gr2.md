# Mass GR2 extraction (the whole pack)

Automation to extract EVERY `.gr2` in the 0.4.1 client, reusing the spike's
proven pipeline ([05-spike-gr2.md](05-spike-gr2.md)): a disposable qcow2 overlay
on top of the Windows VM, the Granny 2.4.0.10 extractor inside, artifacts sent to
the host over HTTP (:8018) and validated recovery from the overlay.

## Inventory (2026-07-19)

| Metric | Value |
| ---: | --- |
| `.gr2` files in `bin/pack` | 8,902 |
| Unique by sha256 (dedup across packs/patches) | 8,032 |
| Already extracted by earlier recipes (`config/*.v1.json`) | 401 |
| Pending rigid batches (10 assets/batch, the prepare limit) | 138 |
| Grouped skeletal actors (model+animations) | 517 |
| — ready to run | 311 |
| — `needs_review` (ambiguous model or no animations) | 206 |

The plan includes post-vanilla patch packs (season*, `metin2_patch_*`) that this
0.4.1 tree loads through `bin/pack/Index`; dedup guarantees each unique GR2 is
extracted exactly once, and the alias paths are recorded.

## Tools

- `tools/build_gr2_mass_plan.py` — inventories the pack (sha256, dedup,
  rigid/skeletal classification, cross-check against what is already extracted)
  and generates `generated/gr2-mass/`: `inventory.json`,
  `specs/rigid-NNN.v1.json` (schema `metin2.city_gr2_rigid_batch` v1, validated
  against the exact rules of `prepare_batch_overlay.sh`),
  `specs/character-*.v1.json` (`metin2.character_gr2_batch` v1 drafts) and
  `plan.json` (per-unit state, resumable). Read-only; regenerable and idempotent
  (it preserves done/failed states).
- `scripts/run_gr2_mass_extraction.sh [--limit N] [--type rigid|character]` —
  processes pending units from the plan: new overlay → injection
  (`METIN2_GR2_BATCH_SPEC`/`METIN2_GR2_CHARACTER_SPEC`) → boot (the VM shuts
  itself down when the batch finishes) → `recover_*` into
  `generated/gr2-mass/raw/<unit>/` → state written to `plan.json`. It starts the
  upload receiver if it is not already listening.

## Safety with the shared VM

Both the orchestrator and the spike scripts **refuse to act if any QEMU is
running** (exit 75). If another agent is using the VM, the pass stops cleanly
without touching anything; just relaunch once it is free. The `win.qcow2` base
image is never modified: everything happens on temporary overlays.

## How to launch it

```bash
python3 tools/build_gr2_mass_plan.py          # (re)generate the plan
scripts/run_gr2_mass_extraction.sh --limit 1  # FIRST TIME: one unit, supervised
scripts/run_gr2_mass_extraction.sh            # the rest, unattended and resumable
```

On failure the pass stops, keeps the overlay in `/tmp` for diagnosis and leaves
the unit as `failed` (re-mark it `pending` in `plan.json` to retry).

## Warm base (NTFS unclean flag)

The NTFS in `win.qcow2` is flagged *unclean* (documented in `OVERLAY.md`): a
freshly created overlay mounts read-only and injection fails — verified
empirically on the first pass. The orchestrator solves this itself: on the first
run it boots an empty overlay, shuts it down cleanly over ACPI (~5 min) and
freezes it as a **warm base** (`generated/gr2-mass/warm-base.qcow2`, immutable);
every per-unit overlay hangs off it and injects read-write from the start.

## Issues resolved during the first real pass

- **Symlink from the move to `/var/mnt/games`**: the `prepare_*` scripts compare
  the backing file against paths resolved with `realpath`; the orchestrator now
  creates overlays using the real path of `warm-base.qcow2`.
- **Legacy tag `0x8000000f`** (the "minority tag" from the spike inventory):
  Granny converts it automatically but warns on stderr, and PowerShell with
  `$ErrorActionPreference='Stop'` aborted even when stderr was redirected.
  `run_batch.ps1` and `run_character.ps1` now tolerate stderr ONLY around the
  extractor invocation; the exit code, the presence of outputs and a
  deterministic double run remain the arbiters. Batches containing legacy-tag
  files (e.g. `rigid-014`) deserve an extra look when validating their GLB:
  Granny's "automatic conversion" is recorded in each run's `extractor.log`.

## State and honest caveats

- The orchestrator's full VM cycle **has not yet been run end-to-end** (the VM
  was busy with another agent while it was built); the specs pass the exact
  validations in the `prepare_*` scripts and injection was tested up to the NTFS
  failure documented above, but the warm-up plus the first unit must be run
  supervised with `--limit 1`.
- ~890 rigid files in batches of 10 ≈ 138 VM boots; if that turns out to be
  slow, the limit of 10 lives in `prepare_batch_overlay.sh` (relaxing it is a
  small change but must be tested with one supervised unit).
- The animation IDs in the actor drafts are mechanical (`00→general_wait`,
  `02→general_walk`, `03→general_run`, `20→general_attack`, the rest
  `motion_NN`): valid for EXTRACTING, but the fine per-actor semantic mapping
  (`.msa`/`playersettingmodule.py`) is reviewed when they are consumed.
- Extraction produces raw output (OBJ/JSON/textures); the later GLB packaging
  reuses `tools/build_city_gr2_batch_assets.py` (rigid, accepts `--spec` and
  `--raw-root`) and `tools/build_character_glb.py` (actors) and must be validated
  with the first recovered batch before being industrialized.
- The spike's gates still stand: visual/geometric parity against the original
  client and a rights review before distributing anything.
