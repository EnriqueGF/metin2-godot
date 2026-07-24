# Metin2 0.4.1 combat — exhaustive spec from the source (to replicate 1:1)

> A synthesis of the complete reverse engineering of 0.4.1 client and server
> combat, with `file:line` provenance. This is the **authoritative reference**
> the port's combat is implemented against. Paths are relative to
> `source/{client,server}-0.4.1/`. Implementation state at the end (checklist).

## 0. General model (who decides what)

- **The hit is resolved by COLLISION on the client**, not by a preselected
  target. Clicking a mob only **orients** the character towards it; the impact is
  decided by the weapon sphere's collision during the swing. Multi-victim (up to
  16). (`client GameLib/ActorInstanceCollisionDetection.cpp:333`,
  `ActorInstanceBattle.cpp:413`)
- The PC's melee attack is **ALWAYS the combo machine** (`InputComboAttack`),
  unless polymorphed. (`client UserInterface/InstanceBaseBattle.cpp:376-387`)
- The **server** is single-target: the `TPacketCGAttack{bType, dwVID}` packet
  carries the VID of the victim the client picked by collision; the server
  validates and applies the damage. (`server input_main.cpp:1349-1439`)
- **The server does NOT push the victim** (there is no authoritative positional
  knockback). The recoil is 100% client-side (`TEMP_Push`, magnitude =
  `ExternalForce` of the motion), which then syncs the new position to the
  server. (`server battle.cpp`/`char_battle.cpp` with no per-hit SetPosition;
  `client PythonPlayerEventHandler.cpp:171-191`)
  → **Port decision (approved): we make it server-authoritative, with the same
    observable result** (push ∝ `ExternalForce`, direction from the attacker).

## 1. Client — input, collision, combo

### 1.1 Input

- Holding the attack key re-triggers `NEW_Attack()` **every frame**
  (`m_isAtkKey`). (`client PythonPlayerInputKeyboard.cpp:6`,
  `PythonPlayerInputMouse.cpp:385`)
- Hit direction = facing (keys + camera) or towards the clicked mob (which only
  orients). (`InstanceBaseBattle.cpp:355-404`, `PythonPlayerInput.cpp:551`)

### 1.2 Collision detection (per frame, during `[AttackStartTime, AttackEndTime]`)

- `AttackProcess` iterates over ALL attackable instances; for each it tests the
  weapon sphere (radius 20, `HitPosition` samples from the `.msa` scaled by
  `ReachScale`, rotated and translated into world space) against the victim's
  defending spheres (swept Z-cylinder).
  (`ActorInstanceCollisionDetection.cpp:333-470`)
- Multi-victim: NORMAL/COMBO up to 16; anti-double-hit via `THitData` (in COMBO
  each new motion re-allows hitting). (`:366-377, 421-470`)

### 1.3 Impact frame → `__ProcessDataAttackSuccess` (`ActorInstanceBattle.cpp:605`)

On the collision frame: hit spark on the victim, `Shake(100)` on the victim, the
victim's damage motion according to `HittingType`, a push if `ExternalForce>0`,
and `OnHit` → `SendAttackPacket(bType=0, dwVID)`.
(`PythonPlayerEventHandler.cpp:135-168`)

### 1.4 Combo machine (`ActorInstanceBattle.cpp:156-314`)

With `e = GetAttackingElapsedTime()` (scaled by attack speed):

- 1st hit: `__RunNextCombo()` immediately.
- `e > InputLimitTime` → discard (too late). `e > DirectInputTime` → chain now.
  `e > PreInputTime` → buffer (`m_isPreInput`), fires once DirectInputTime is
  passed.
- Combo = `ComboIndexVector[MAKE_COMBO_KEY(mode, comboType)]`; `comboType∈{0,1,2}`
  is set by the "Combo" skill (vnum 122). Reset on returning to WAIT.
- **Movement during the swing**: `isLock()`=true (NORMAL/COMBO_ATTACK). In the
  original the PC **moves SLOWLY** while attacking (confirmed by the user), not a
  full lock.

### 1.5 Attack speed

`SetAttackSpeed(uAtkSpd/100)`; base 100 ⇒ **ratio 1.0** (motion at natural
speed). Every `.msa` time scales by `1/ratio`. (`InstanceBaseMovement.cpp:6-13`,
`ActorInstance.cpp:159`, `ActorInstanceMotion.cpp:385-392`)

## 2. Combo motion data (onehand_sword, base = speed 100)

`bin/pack/PC/ymir work/pc/warrior/onehand_sword/*.msa`. Forward = **−Y**.

| Motion | Dur (s) | Pre / Direct / Limit | Impact (AtkStart) | Hitting | ExternalForce | Accum |Y| |
|---|---|---|---|---|---|---|
| combo_01 | 1.000 | 0.167 / 0.533 / 0.603 | 0.192 | GOOD | 8 | 132 |
| combo_02 | 0.933 | 0.100 / 0.543 / 0.637 | 0.215 | GOOD | 5 | 85 |
| combo_03 | 1.067 | 0.085 / 0.418 / 0.665 | 0.181 | GOOD | 5 | 143 |
| combo_04 | 1.267 | (finisher, does not chain) | **0.659** (Event) | **GREAT** (knockdown) | **17** | 106 |

- combo_04 hits via `MotionEventData Event01 SPECIAL_ATTACKING` (StartingTime
  0.659, radius-100 sphere at −120, Hitting GREAT, ExternalForce 17) +
  `Event00 SCREEN_WAVING` (Power 300, Range 200) at 0.630. It is the **finisher
  that knocks down**.
- The swing's displacement is the **root motion of the `.gr2`**
  (`__AccumulationMovement`, `ActorInstance.cpp:460`, exempt in WAIT). The `.msa
  Accumulation` field is the clip's total (metadata) and equals that
  displacement → it is used as the advance distance.

## 3. Server — processing and affects

- `CInputMain::Attack` → `CHARACTER::Attack(victim, type)` → `battle_melee_attack`
  → `battle_hit` → `CalcMeleeDamage` → `victim->Damage(atk, dam,
  DAMAGE_TYPE_NORMAL)`. (`input_main.cpp:1349`, `char_battle.cpp:179`,
  `battle.cpp:105,620`)
- PC melee range = **300** units (or `max(300, mob_range*1.15)`).
  (`battle.cpp:127-138`)
- Anti-speedhack: minimum interval `GET_ATTACK_SPEED = ani_speed*100/(240 +
  POINT_ATT_SPEED + riding)`, dagger `/2`. (`battle.cpp:677-701`)
- **No server-side positional knockback.** `AFF_STUN` (freezes 2 s PvP / 4 s
  PC→mob) only if `POINT_STUN_PCT>0` (items → 0 in alpha). Death knockdown =
  `INSTANT_FLAG_STUN` (falling animation, 3 s → death). (`battle.cpp:603-618`,
  `char_battle.cpp:363-400`)
- Damage flags (`TPacketGCDamageInfo.flag`): NORMAL=1, POISON=2, DODGE=4,
  BLOCK=8, PENETRATE=16, CRITICAL=32. (`char_battle.cpp:1644-1649`)

## 4. Melee damage formula (1:1)

`CalcMeleeDamage` (`battle.cpp:364-535`), without items or party, PC→mob:

```
weaponRoll = Random(Wmin, Wmax) * 2                 # battle.cpp:430
iAtk = ((ATT_GRADE + weaponRoll - 2·LV) * fAR) + 2·LV + weapon.value5·2
iDam = max(0, iAtk - DEF_GRADE)
iDam = (iDam < 3) ? Random(1,5) : iDam              # CalcBattleDamage; LVDELTA COMMENTED OUT
```

- `ATT_GRADE = 2·LV + iStatAtk (+ items)`; iStatAtk: warrior/sura `2·ST`,
  assassin `(4·ST+2·DX)/3`, shaman `(4·ST+2·IQ)/3` `[÷int]`.
  (`char.cpp:2009-2058`)
- `DEF_GRADE(PC) = LEV + (int)(HT/1.25) + armour`. (`char.cpp:2062`)
- `fAR = CalcAttackRating` (`battle.cpp:206`): `iARSrc=min(90,(4·atkDX+2·atkLV)/6)`;
  `fAR=(iARSrc+210)/300`; `fER=((iERSrc*2+5)/(iERSrc+95))*0.3` with `iERSrc` using
  **the ATTACKER's level** (canonical bug, line 212). `return fAR-fER`.
- `CalcAttBonus` = identity without items (PC→mob). (`battle.cpp:228`)
- Mob: `ATT_GRADE=2·LV+2·ST`, `DEF_GRADE=LEV+HT+wDef`. (`char.cpp:2105-2107`)

### Critical / penetration / block (NORMAL melee attack, `char_battle.cpp:1750-1864`)

- **NORMAL critical = the DIRECT value** `POINT_CRITICAL_PCT − RESIST_CRITICAL`
  (WITHOUT the `>=10 ? 5+(x-10)/4 : x/2` adjustment; that adjustment is for
  skills ONLY). On a critical, `dam *= 2`. → the boar (ENCHANT_CRITICAL=5) has a
  **real 5%**, not 2%.
- **NORMAL penetration** = `POINT_PENETRATE_PCT − resist`, directly; it adds the
  defence back (ignores defence). Base 0 without items.
- **BLOCK** nullifies melee (`POINT_BLOCK`); **DODGE** evades ranged
  (`POINT_DODGE`). Both come from items only → 0 in alpha. **DX gives no
  dodge/block in 0.4.1.**

## 5. Feedback / juice (client)

- **Hit spark** `blow_1_low.mse`: **additive orange `RGB(1.0, 0.517, 0.286)`**, 8
  particles, 0.18 s lifetime, ~60 ms flash, on the **victim** at chest height
  (z≈111), oriented attacker→victim.
- **Weapon trail** `CWeaponTrace`: **cyan `RGB(0.3, 0.8, 1.0)`**, 0.18 s
  lifetime, 0.003 s sampling, outer alpha `clamp((1−t)²/2.5 − 0.1, 0, 1)`, inner
  0; active for the whole attack motion (weapons other than bell/fan/bow).
- **Damage numbers**: 1 per frame; they rise in an arc (v 43→13), scale
  0.1→0.45, 0.5 s lifetime; colour by DDS (target=light/yellow, own=red,
  poison=green). **A critical has NO visual of its own** (just the number).
- **Sound — TWO per hit**: (a) the **swing whoosh** = the motion's sound event
  (`w_1h_c_*.wav` at ~0.36 s base for attack; the combos reference their own
  wav); (b) the **impact clash** = `hit_sword_2.wav` attached to the hit spark
  (it plays when the spark appears on the victim). Timing model: `frame = t·60`.
- **Victim shake** `Shake(100)`: 100 ms, random ±10 u, on **every** hit.
- **Victim reaction**: `HittingType GOOD` → `NAME_DAMAGE` (flinch); `GREAT` →
  `NAME_DAMAGE_FLYING` + `STAND_UP` (knockdown).
- **No blood**; **no camera screen-shake** in basic melee (only skills / the
  combo_04 finisher, which does carry SCREEN_WAVING).

## 6. Port implementation checklist (against this spec)

| # | Mechanic | Target state |
|---|---|---|
| C1 | Hit by collision / whatever is in front (not by target) — auto-target the mob in front on the impact frame | pending |
| C2 | SLOW movement during the attack (not a hard lock, not free) + combo advance (Accumulation) | pending |
| C3 | Sound/damage on the real per-motion impact frame (0.19/0.21/0.18/0.52) — whoosh + clash | pending |
| C4 | Server-authoritative push ∝ ExternalForce (8/5/5/17), direction from the attacker; combo_04 = knockdown (GREAT) | pending (revert the invented stun) |
| C5 | DIRECT melee critical (boar 5%) — fix `melee_critical_chance` | pending |
| C6 | Attack range = 300 | pending |
| C7 | ORANGE hit spark on the victim | pending |
| C8 | CYAN trail `(0.3,0.8,1.0)` | pending |
| C9 | 100 ms victim shake on every hit | pending |
| C10 | Victim reaction: `general_damage` (flinch) / flying on the finisher | pending |
| ✓ | Base speed 1.0×; per-motion combo windows; 4-hit combo | done |
| ✓ | Core `CalcMeleeDamage` formula + attack rating + DEF_GRADE + CalcBattleDamage | done |
| — | Number of combos per Combo skill level | PARTIAL (the PC's registration Python is absent from the tree; 4 by default verified in-game) |
