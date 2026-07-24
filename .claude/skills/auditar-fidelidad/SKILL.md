---
name: auditar-fidelidad
description: Audit an already-ported system against the canonical Metin2 0.4.1 source and correct its state in docs/09. Use when something "finished" is suspected of being unfaithful, or on user request (/auditar-fidelidad <system>).
---

# Auditing the fidelity of a ported system

Goal: compare a system's Godot implementation against the original and leave
`docs/09-fidelidad-source.md` telling the truth. Read-only over `source/`; do
not "fix" anything without recording the finding first.

## Steps

1. **Scope the system**: which Godot files implement it (search `godot/server/`,
   `godot/shared/`, `godot/client/`) and what `docs/09` says about it (declared
   state and provenance).
2. **Re-read the whole original** using `docs/10-mapa-source.md` as the index:
   the REAL C++/Python implementation, not what the port claims it does.
3. **Compare point by point**:
   - Formulas: operation order, integer divisions, rounding, clamps.
   - Constants/tables: check against `generated/gameplay/*.json` (regenerate
     with `python3 tools/convert_gameplay_protos.py`) or the raw proto.
   - Flow: branches, error conditions, side effects (sound, chat, persistence),
     cadences/timers (the original server and the port both run at 20 Hz).
   - UI: bounds and textures against `uiscript/*.py`; logic against `root/*.py`.
4. **Classify every divergence**:
   - Fidelity bug → fix it (or note it as pending, in detail).
   - Intentional deviation (Alpha placeholder) → it must be named
     `ALPHA_PLACEHOLDER_*` and appear in the deviations section of `docs/09`;
     if it does not, that is the finding.
   - Undocumented simplification → downgrade the state in `docs/09`
     (FAITHFUL→PARTIAL or INVENTED) with an honest explanation.
5. **Record it**: update the row in `docs/09` (state, provenance, findings) and
   run `./scripts/test_gameplay_parity.sh` if you touched data.

## Golden rule

The honest record beats looking good: downgrading a state with evidence is a
successful outcome for this audit.
