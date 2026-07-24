# Fidelity to the original source (Metin2 0.4.1)

> **This doc is the port's living state** (see the rules in `CLAUDE.md`): it is
> updated in the same commit as every mechanics/UI change. The total scope map
> is in [08-deuda-mecanicas.md](08-deuda-mecanicas.md).

Guiding principle: **everything is recreated 1:1 from the immutable canonical
source** `/var/mnt/games/Metin2/source/{client,server}-0.4.1` (reachable from the
repo through the `source/` symlink). Nothing is invented. Every recreated element
documents here which file (and line) of the original it comes from.

This document is the provenance index and the honest record of which parts of the
port are faithful and which have to be redone from the source.

Note on names: in-game names quoted from the localized data files (items, NPCs)
are kept verbatim in Spanish, because they are asserted against the canonical
`*_names_es.txt`.

## UI — fidelity state

The original client's UI is defined by data + logic:

- **Layouts**: `client-0.4.1/bin/pack/uiscript/*.py` (dictionaries with
  `window_type`, `x/y/width/height`, children, `image`/textures, `text`).
- **Logic**: `client-0.4.1/bin/pack/root/*.py` (`ui.py` = base widgets;
  `uiInventory.py`, `uiCharacter.py`, `uiEquipmentDialog.py`, `uiTaskBar.py`,
  `game.py`, `uiChat.py`, `introLoading.py`, `uiPhaseCurtain.py`, …).
- **Locale**: `client-0.4.1/bin/pack/locale/*/ui/`.

| UI element | State | Provenance / action |
| --- | --- | --- |
| Login screen | Faithful (background, board, virtual keyboard) | `root/intrologin.py`, assets via `tools/prepare_legacy_ui_assets.py` |
| Creation/selection | Partial | `root/introcreate.py` / `introselect.py` — sex/shape/slots/deletion missing |
| Taskbar (HP/SP/EXP, buttons) | Partial | `uiscript/taskbar*.py` + `root/uiTaskBar.py` — exact layout to be recreated |
| **Inventory** | **FAITHFUL** (recreated) | `inventory_window.gd` recreated 1:1 from `uiscript/uiscript/inventorywindow.py`: 176×565, 90 slots (5×9×2), 11-slot paperdoll, tabs, gold. Extends `LegacyBoard`. |
| **Character window** | **FAITHFUL** (recreated) | `character_window.gd` recreated from `uiscript/uiscript/characterwindow.py`: 253×361, face, level/EXP header, 4 stats with +/−, HP/SP/ATT/DEF, 4 tabs. |
| **Shop window** | INVENTED (redo) | `shop_window.gd` is invented. Original: `uiscript/shopdialog.py` + `root/uiShop.py`. REPLACE. |
| **System window** | INVENTED (redo) | `system_window.gd` is invented. Original: `uiscript/systemdialog.py` + `root/uiSystem.py`. REPLACE. |
| **Window base** | **FAITHFUL** (recreated) | `legacy_board.gd` recreates the 9-slice Board from `root/ui.py`. `legacy_window.gd` (invented) remains only for shop/system until those are redone. |
| Loading screen | **FAITHFUL** (gauge) | `_build_loading_overlay` uses the canonical gauge from `root/introLoading.py` (24-frame frame + empty/full). The per-class background (`uiloading/*`) is missing. |

> Honest note: the modular windows (`godot/client/online/ui/windows/*`) and
> `legacy_window.gd` were written without looking at the source. They are kept as
> a temporary bridge until the originals are recreated, then removed.

## Bugs fixed by consulting the source

| Bug | Cause | Fix | Provenance |
| --- | --- | --- | --- |
| Right-click did not rotate the camera | The HUD's fullscreen `Control` nodes had `mouse_filter=STOP` and ate the mouse before `_unhandled_input` | `full` and `_world_panel` set to `MOUSE_FILTER_IGNORE` (commit 8d54308) | Godot convention; Metin2-style camera (RMB orbits) |
| A punch sounded like a sword | `play_attack` always played the sword swing | Mitigated: no sound without a weapon (8d54308). Faithful: fist=`hand_*.wav`, sword=`w_1h_c_*.wav`, random, 1×/hit (in progress) | Fist: `Sound/sound/common/swing/hand_1..4.wav` (via `sound_m/.../warrior/general/attack*.mss`). 1h sword: `w_1h_c_1..4.wav`. 1× trigger: `MilesLib/SoundManager.cpp:157-168` (exact frame). The item's `.msm` HitSound is NOT used by the client. |
| Sideways movement felt stuck / bad animation | Foot-sliding (run at 4.5 m/s vs. server 3 m/s) + soft exponential turning (it did not turn crisply to face the direction) | Server+client speed set to 440 u/s ≈4.4 m/s (5df75db); turning at a constant angular speed of 1200°/500°/s (f59c003) | Speed: `pc/<class>/general/run.msa` Accumulation 300u/0.6667s=450 u/s (all classes). Turning: `InstanceBase.cpp:17` 1200°/s, fine 500°/s; `InstanceBaseMovement.cpp:135-147`, `PythonPlayerInputKeyboard.cpp:91-130`. Root motion: `ActorInstance.cpp:460-472`. NEVER strafe. |
| The attack looked like a punch / the combo was invisible | The extraction only brought the `general_*` set (fist) + the `onehand_sword/attack{,_1,_2}` attacks, NOT the real combos; and the `event.echo` filter prevented HOLDING space from chaining | Re-extracted `onehand_sword/combo_01..04` (the default 4-hit combo) + `onehand_sword/{wait,walk,run}` (sword stance) into the warrior and hair GLB; the actor uses `sword_combo_*` (falling back to `sword_attack_*`) and remaps locomotion to the sword stance when armed; HOLDING space auto-chains (polling) | Combo: `ActorInstanceBattle.cpp:156` `InputComboAttackCommand` / `:255` `__RunNextCombo` (`ComboIndexVector`, `SetComboType(level)` raises the count with books); motions `PC/ymir work/pc/warrior/onehand_sword/combo_0*.gr2`. Stance per weapon: `isLock`/`__GetMotionMode`. Base count of 4 verified in-game. |
| The hair "flew off" during the attack | The hair GLB was extracted with `general_*` only; during `sword_combo_*` the `_hair_player` lacked that clip and stayed on the last pose | Added ALL the sword motions to the hair config and re-extracted; the hair now animates in sync with the body | The hair is a separate skinned GLB anchored to the same skeleton; it shares the body's motion names. |
| The character froze while attacking / did not advance | Client-side move-lock (`velocity=ZERO`) during the attack, DESYNCED from the server (which did not block movement on attack) | ~~Move-lock removed (attack+walk at once)~~ **SUPERSEDED**: after auditing the source, the original DOES block movement during the attack; the lock was reintroduced FAITHFULLY and synced client+server (see the row "You could run freely...") with the combo's forward step as the only displacement | The server's `set_character_position_from_movement` only validates map/collision. The faithful attack displacement in the original comes from the motion's root motion (`__AccumulationMovement`, `ActorInstance.cpp:460`), which our in-place extraction had lost. |
| The sword hit ~20-25% harder than the original | `gameplay_catalog.gd` took the weapon damage from VALUE1/VALUE2 (15/19) of `item_proto`, which is the **magic** attack, not melee | `SWORD_DAMAGE_MIN/MAX` corrected to VALUE3/VALUE4 = **13/15** (physical damage). An L1 warrior with a Sword+0 now deals **17/18/20** to the Wild Dog, just like the original. `tools/check_gameplay_parity.py` aligned: it checks weapon damage against VALUE3/VALUE4 | The weapon's melee damage = `Item_GetDamage` → `GetValue(3)/GetValue(4)` (`server battle.cpp:360-361`); client `PythonNetworkStreamPhaseGameActor.cpp:54-58` (`minPower=GetValue(3)`, `maxPower=GetValue(4)`; `minMagicPower=GetValue(1)`). **VERIFIED against the running original server**: the bot in `tools/original_parity/` captured DAM 17-20 per hit (`docs/13`), identical to our port after the fix. |
| The mob faced backwards when attacking + `look_at` error in the console | The mob's locomotion used `look_at` (Godot's -Z convention → model facing backwards; and it failed with a near-zero target); when attacking, nothing oriented it towards the player | Locomotion with `rotation.y = atan2(-x,-z)` (the same convention as avatars, no error); when attacking, the mob faces the player (`play_attack_animation(player_pos)`) | Facing convention verified in `local_avatar_presenter.gd:265`; in the original the attacker faces its target. |
| The combo's big push landed on the wrong visual hit (the 2nd, not the finisher) | The push was authoritative but the combo index was owned by the SERVER, which could drift from the client's VISUAL combo (latency/cadence) | The client reports its visual combo index (1..N) in the ATTACK command; the server uses it (clamped to [1, `COMBO_DEFAULT_HITS`]) for the push/knockdown, so they land exactly on the hit you see | In 0.4.1 the push (TEMP_Push) is driven by the CLIENT in sync with its motion; `warrior_actor.current_combo_index()` → command → `authoritative_gameplay._attack`. Real motions: combo_01..04 = 1.0/0.933/1.067/1.267 s. |
| The original's yellow impact "glow" was missing | The hit spark was a dim orange with no flash | Additive golden-yellow sparks + a central flash that expands and fades in ~0.14 s (`_spawn_hit_flash`) | The original's EFFECT_HIT is an additive yellow/gold burst of light on the target. |
| The last combo hit did not knock down | The server did not model the combo's knockback | The 3rd→4th hit (`COMBO_KNOCKDOWN_HIT`) pushes the mob `KNOCKBACK_DISTANCE` away from the player and stuns it for `KNOCKDOWN_TICKS` (it neither moves nor attacks); the server counts the chained hits (`_advance_combo`) | Knockdown on the warrior combo's last hit; `char_battle.cpp` knockdown/flying affects. |
| The mob recoiled BEFORE the final hit visually landed | The ATTACK command was sent when the swing STARTED; on the finisher the real impact arrives at ~52% of the motion (~0.66 s later), so the authoritative push/knockdown landed before the sword got there | The ATTACK command is sent on the motion's real **hit-frame** (`attack_hit_frame` → `_on_attack_hit_frame`), together with the sound and the auto-target: damage, push and knockdown land when the weapon visually connects | In 0.4.1 EVERYTHING resolves on the hit-frame: collision is only evaluated inside the `.msa` hit-window (`__NormalAttackProcess`, `ActorInstanceCollisionDetection.cpp:333-477`, `mapHitPosition` keyed by time `:380-381`) and the `CG_ATTACK` leaves from `OnHit` at that same instant (`PythonPlayerEventHandler.cpp:168 SendAttackPacket`), NOT when the animation starts (`ComboAttack`/`__OnAttack` only send state, `:102-108`). |
| The character did not move at all when attacking from standstill | The combo's step was authoritative in gameplay, but the next tick's movement→gameplay sync REVERTED it before publishing (the world_snapshot never carried it); and swings with no target did not advance | After an accepted ATTACK, the coordinator immediately publishes the advanced position into the movement projection (`sync_character_location`); a swing AT THE AIR also advances (`_advance_player_air_swing`) towards the reported facing (`set_character_facing`). The client PREDICTS the smooth lunge (`attack_root_motion_speed`: the step spread out until the hit-frame, towards the faced mob via `face_attack_target`), so by impact it has already covered the same step the server applies and reconciliation corrects nothing (no jumps); reconciliation is softened during the hit (`attack_reconciliation_rate`) for the residue of the minimum gap | The attack's root motion ALWAYS displaces towards `m_fAdvancingRotation`, enemy or not (`__AccumulationMovement` does not check the target, `ActorInstance.cpp:460-486`; applied every frame from `InstanceBase.cpp:1874`). The original server accepts the client's position in `FUNC_COMBO` (`input_main.cpp:1246-1335` → `Move`→`Sync`). |
| You could run freely (reduced to 28%) while attacking | An invented concession: `ATTACK_MOVE_SPEED_FACTOR := 0.28` in the prediction, and the server blocked nothing | Faithful TOTAL lock: directional input is nulled during the motion (client: `_presentation_attacking` in `local_player_input`, prediction halted in `local_avatar_presenter`; click-to-move is cancelled on hitting) and the server arms an authoritative `move_lock_ticks` latch with whatever REMAINS of the motion after the hit-frame (`COMBO_POST_HIT_LOCK_TICKS` 16/14/18/12, from the `.msa`), immune to modified clients. A held key resumes on its own when it ends (per-frame sampling) | The attack motions are `isLock=TRUE` (`ActorInstanceMotion.cpp:472-548`) and `CanMove()` is false while they last (`ActorInstanceBattle.cpp:70-79`); a triple guard ignores the direction WITHOUT attenuating it (`PythonPlayerInputKeyboard.cpp:67-70`, `PythonPlayerInput.cpp:457-459`, `InstanceBaseMovement.cpp:293-305`); attacking cancels click-to-move (`NEW_Attack`: `EndWalking`, `InstanceBaseBattle.cpp:355-372`); a held key is re-emitted every frame (`PythonPlayerInputMouse.cpp:382-386`). |
| You could "attack" a dead mob's corpse | The ATTACK went out at swing start: the killing blow resolved damage/death ~0.5 s before the visual impact, and the next swing appeared to hit the body | With ATTACK on the hit-frame, the killing blow coincides with the visual impact; the server treats a hit on a dead/invalid target as a **swing at the air** (silent miss, `hit=false`, zero damage), like the original, and `_kill_mob` already cleared the selection. Auto-target (`nearest_alive_mob`) and mouse picking (corpses have no collision) already filtered the dead | The original server silently IGNORES a `CG_ATTACK` on a dead target: `battle_is_attackable` → `if (victim->IsDead()) return false` (`battle.cpp:60-64`) → `BATTLE_NONE` with no response (`battle.cpp:116-117`, `char_battle.cpp:272`); a second net in `Damage()` (`char_battle.cpp:2109-2110`). The client cannot pick corpses (`CanPickInstance` → false if `IsDead`, `InstanceBase.cpp:2286-2287`; `IsTargetableInstance:2250`) and auto-attack is cancelled when the target dies (`PythonPlayer.cpp:227-235`). Mob corpse: 10 s (`dead_event`, `char_battle.cpp:1438-1460`). |
| The same mob "revived" on the spot when killed (by the bridge) | Respawn revived the SAME entity at its exact `spawn_position` after 2 s (40 placeholder ticks), with no corpse and no random reappearance | Canonical cycle: corpse visible for 10 s (`MOB_CORPSE_TICKS=200`) → the entity leaves the snapshot (destroyed; the client releases the presenter) → it reappears after its rule's REAL regen period (`regen_seconds` from regen.txt) in a RANDOM cell of its rect (16 retries against collision). Stone-wave summons never reappear (`no_respawn`). The death sound moved to the alive→dead transition (it used to play when the presenter was removed) | Corpse: `dead_event` `char_battle.cpp:1438-1460` (`PASSES_PER_SEC(10)`) → `M2_DESTROY_CHARACTER`. Counter decrement: `CHARACTER::Destroy` `char.cpp:385-396` (`--m_pkRegen->count`). Replacement: `regen_event` every `regen->time` (`regen.cpp:588-601`) → `regen_spawn` (`:325-383`) → `SpawnMobRange` cell `Random::get(sx..ex, sy..ey)` with 16 attempts (`char_manager.cpp:440-474`). The new mob is ANOTHER entity (the port reuses the entity_id within a bounded world, but replicates what is observable). |
| Only an invented FRACTION of the world was materialized (a loose dog per rule + "field mobs" hand-placed next to the town) | The alpha materialized only the `r 101` rules as a single dog and invented a wolf/boar/bear/tiger population anchored to the Town (`ALPHA_PLACEHOLDER_DETERMINISTIC_FIELD_MOB_POPULATION`, removed) | **1:1 fauna from the real data**: ALL the rules in `regen.txt` + `boss.txt` of the 6 maps (4,453 rules → 14,072 mobs) are materialized by resolving the converted `group.txt`/`group_group.txt` (`generated/gameplay/mob-groups.json`, 802 groups + 211 group_groups) against the full `mob-proto.json` (1,334 mobs as a runtime overlay of the catalog, `load_generated_mob_data`). The population was removed from the code: nothing is hand-placed. Groups: leader in a random cell of the rect (16 retries), members in a box re-anchored ±Random(300,500); `r` picks the group by weighted random (GetMember). Drops for mobs whose item is not yet ported stay fail-closed to yang only | `regen_load`/`regen_spawn` (`regen.cpp:325-383,588-601`); `SpawnMobRange` 16 attempts (`char_manager.cpp:440-474`); `SpawnGroup` (`:561-632`, members `:604-607`, leader-fails→group-fails `:594-599`); `SpawnGroupGroup`→`GetGroupFromGroupGroup` (`:546-559`, `mob_manager.cpp:228-236` cumulative-probability choice); parsers `LoadGroup`/`LoadGroupGroup` (`mob_manager.cpp:248-380`) mirrored in `tools/convert_gameplay_protos.py`. Labelled deviation: the original's randomness is seeded per rule (`ALPHA_PLACEHOLDER_SEEDED_REGEN_RANDOMNESS`, reproducible world); type `s` (anywhere) is pending (2 rules skipped). |
| The snapshot carried the WHOLE map and every mob "thought" each tick | No view radius: the snapshot grew with the entire map and the tick walked every mob in the world | The snapshot only carries what is visible within `VIEW_RANGE`+`VIEW_BONUS_RANGE` (5000+500) of the player (mobs/NPCs/drops) and mobs far from every player stay inactive (per-map index + activity gate, equivalent to sectree-based activation) | `config.cpp:103-104` (`VIEW_RANGE=5000`, `VIEW_BONUS_RANGE=500`); the original only processes/publishes entities in the sectree view area. |
| The selected target DIRECTED the attack | The ATTACK command hit the previously selected target (SELECT_TARGET), when in the original the selection is UI only | The VICTIM travels IN the ATTACK command (`target_entity_id`, optional; 0 = swing at the air), resolved by the client on the HIT-FRAME by frontal proximity — like the `dwVID` of `TPacketCGAttack`. `SELECT_TARGET` remains UI state (health bar) and directs no hit | `packet.h:576` `TPacketCGAttack{bType,dwVID}`; `input_main.cpp:1402-1428` `Find(packMelee->dwVID)` → `ch->Attack(victim,…)`; click-target goes through a separate `CG_TARGET` (HP UI). The original client resolves the victim on the hit-frame collision (`__NormalAttackProcess` → `OnHit` → `SendAttackPacket(uSkill, dwVIDVictim)`, `PythonPlayerEventHandler.cpp:168`). |
| Every mob attacked on sight (the original's passive ones do not) | A global aggro placeholder (800 u) + leash from spawn (2400 u) for ALL fauna | Only mobs with `AI_FLAG AGGR` look for a victim on sight, within THEIR `wAggressiveSight`; passive ones (all field fauna: dog/wolf/boar/bear/tiger/soldiers come WITHOUT `AGGR`) only respond when damaged (the hit sets the attacker as the victim). The mob gives up when the victim is ≥4000 u away. `bAggresiveHPPct` is a DEAD field in 0.4.1 (loaded and never read) | `IsAggressive()`/`FindVictim(wAggressiveSight)` `char_state.cpp:236-238,658-664,944-947`; aggro from damage `char_battle.cpp:2227-2231` (Damage→UpdateAggrPoint→SetVictim); give-up `char_state.cpp:1032-1045` (4000); `AI_FLAG` from `mob_proto` via the generated overlay. Pending: random wander on losing the victim (the port returns to the regen point, `ALPHA_PLACEHOLDER_RETURN_TO_SPAWN`) and a 3 s re-target cooldown. |
| Mobs ran twice as fast and hit with invented range/distance | A global `MOVE_PER_TICK=35` (700 u/s); hit range = the dog's for everyone; the player's melee distance a placeholder | Canonical speed: base 300 u/s (`GetMoveMotionSpeed` fallback) modulated by the proto's `sMovingSpeed` via `CalculateDuration` (bear 70→~231 u/s); the mob hits at ITS OWN `wAttackRange*1.15`; the player's melee accepts `max(300, victim_wAttackRange*1.15)` — exactly `battle_melee_attack`. `NOMOVE` stones no longer move or hit | Speed `char.cpp:2669-2717` + `utils.cpp:119`; mob range `char_state.cpp:1047` + `char.cpp:1957`; melee distance `battle.cpp:123-147`. The original's minimum anti-speedhack cadence = `GET_ATTACK_SPEED` over the motion (`battle.cpp:677-802`, only counts >50/min); our 250 ms floor is the authoritative equivalent (documented). |
| Mobs did not recover HP | No recovery_event | A damaged mob recovers `max(1, MaxHP*bRegenPercent/100)` every `bRegenCycle` s until full (dog/wolf/boar/bear 7%/6s, tiger 12%/6s, from the proto; it runs even with no players nearby) | `recovery_event` `char.cpp:2306-2440` (formula `:2352-2356`, period `:2379,2438`); started on taking damage `char_battle.cpp:2227`. |
| EXP ignored the level delta and had no cap | Flat EXP from the proto | EXP = proto × `aiPercentByDeltaLev[clamp((mob_level+15)−player_level, 0, 30)]` / 100 (1% at −15 levels … 180% at +15), capped at 1/10 of the level's EXP per kill. Table extracted by the converter into `progression.json` and verified by parity | `GiveExp` `char_battle.cpp:2256-2363` (delta `:2259`, cap `:2353`); table `constants.cpp:223-256` + macros `constants.h:104-107`. Sharing by damage % (`DistributeExp:2503`) is trivial solo (100% to the only attacker); pending for multiplayer. |
| Gold dropped ALWAYS and in a single pile | A guaranteed single pile | Gold drops with the RANK's `iGoldPercent` probability (PAWN 20% … KING 100%) modulated by the level delta; the amount `Random(gold_min,gold_max)` is split into `Random(1,3)` piles (if ≥3) scattered ±140 u around the corpse | `RewardGold` `char_battle.cpp:501-682` (probability `:520-548`, split `:651-663`, scatter `:677-678`); `MobRankStats` `constants.cpp:24-37`. Pending: the rare 1/10000 and 1/50000 multipliers and the 1% "gold bomb". |
| Drops lived forever and ownership lasted 60 s | No despawn; a 1200-tick ownership placeholder | Ground despawn after 300 s (`item_destroy_event`) and owner ownership for 10 s (`SetOwnership`), exactly | `item.h:132` (`StartDestroyEvent iSec=300`), `item.h:142` (`SetOwnership iSec=10`), `char_battle.cpp:795-916`. |
| The combo push was linear (force×15) | An invented multiplier | Distance with the client's EXACT kinematics: v0=force (mass 1), friction 0.3/step, distance = `N·v0 − 0.3·N(N+1)/2` with `N=floor(v0/0.3)` → force 8 = 102 u, force 17 (finisher) = 473 u — quadratic, not linear | `CPhysicsObject::IncreaseExternalForce`/`Accumulate` `PhysicsObject.cpp:18-108` (mass/friction `:159-160`), applied with a 2 s ease-out (`SetLastPosition:110-117`). |
| The finisher's knockdown lasted an invented 0.8 s | `KNOCKDOWN_TICKS=16`, eyeballed | It lasts as long as the mob's real motions: `stray_dog` FRONT_KNOCKDOWN (32.msa, 1.167 s) + FRONT_STANDUP (33.msa, 1.0 s) ≈ 2.167 s → 43 ticks. In the original it is PURELY client-side visual (no server state); our authoritative latch is a deliberate, already-approved hardening. ALPHA: the same value for all fauna (the wolf, for instance, adds up to 3.2 s; per-mob motions not yet extracted) | `__HitGreate` `ActorInstanceBattle.cpp:822-886` (DAMAGE_FLYING+STAND_UP); motion mapping `RaceMotionData.h:65-69`; durations from the `stray_dog`/`wolf` `.msa` files. |
| Damage taken was not shown over the player | Numbers over mobs only | A reddish floating number over the local avatar when taking damage (the original sends `GC_DAMAGE_INFO` to the victim too and draws `AddDamageEffect(bSelf)`) | `SendDamagePacket` `char_battle.cpp:1514-1516`; `RecvDamageInfoPacket` `PythonNetworkStreamPhaseGame.cpp:2344-2363`. |
| Mob hits applied no status effects | No stun/slow/poison | Canonical hit affects (`NormalAttackAffect`): each `ENCHANT_*` in the proto is a % probability — STUN 2 s (freezes: no movement, no attack; an attack while stunned is silently ignored, like `battle_is_attackable`), SLOW 20 s (speed at 70%, `POINT_MOV_SPEED −30`, projected into the movement world), POISON 31 s dealing 5% of MaxHP every 3 s (10 ticks). The converter was extended with the 6 `ENCHANT_*` columns (critical/penetration included in the overlay for all fauna: Orc Chief stun 10%, soldier 501 penetration 2%) | `battle.cpp:603-618` (`AttackAffect` stun 2 s/4 s, slow 20 s −30), `char_resist.cpp:44-79` (`poison_event` 3 s), `:15-28` (rate 50/1000 PC), `:179-212` (`AttackedByPoison`, 31 s), `:234-240` (`ApplyMobAttribute` ENCHANT→POINT_*_PCT), stunned attacker `battle.cpp:80-82`. |
| HP/SP per level were invented constants (40/20) | Fixed `ALPHA_PLACEHOLDER_HP/SP_PER_LEVEL` | Canonical per-level gain: a roll within the class range (`hp_per_lv_begin..end` = 36-44 HP, 18-22 SP, `JobInitialPoints` — verified identical for all 4 classes), deterministic per (character, level) so it is reproducible and persistable | `char.cpp:3049-3054` (LEVEL_STEP 4: `Random::get(hp_per_lv_begin, hp_per_lv_end)`), `char.cpp:5691-5692` (`SetRandomHP/SP`), `constants.cpp` JobInitialPoints table via `progression.json`. The +3 stat points/level (up to 90) were already faithful. |
| Mobs as cylinders / death looping / stutter / instant push / shapeless yang | Presentation: only 5 vnums mapped to a model; `play_motion` restarted `general_dead` on completion; 60 Hz physics with no interpolation; the lerp applied the push in ~0.3 s with no sound; gold was a generic sphere | (1) The client resolves the GLB from the mob_proto's `FOLDER` (55 vnums: wolves 103-107→wolf, boars, bears, tigers…; with no GLB it falls back to the explicit placeholder). (2) Finished non-looping motions FREEZE on their last frame (a still corpse). (3) Physics interpolation enabled in the project (no micro-jumps when running). (4) The push slides with a 2.0 s ease-out — the canonical `TEMP_Push` blend — and the mob's yelp plays on landing. (5) The yang pile is a small heap of golden coins (explicit placeholder; the pack's money model is not extracted) | 2 s ease-out: `SetLastPosition`/`CEaseOutInterpolation` (`PhysicsObject.cpp:110-117`, `MapUtil.cpp:259-276`); FOLDER: `mob_proto` column via the overlay. Lighting: sun + procedural sky + fog + filmic tonemap unified in `world_lighting.gd` (a presentation improvement, not a fidelity one). |
| `EXP_TABLE[119]` transcribed wrong | Manual transcription: 2500000000 where the source repeats 2490000000 in [118] and [119] | Value corrected verbatim in `gameplay_catalog.gd`; caught by the parity test | `constants.cpp:59` exp_table (tail verified by `scripts/test_gameplay_parity.sh`) |
| `EXP_LOSS_PERCENTS` shifted by one | Manual transcription: the 4→3, 3→2 and 2→1 cut-offs landed on levels 27/44/62 | Array rebuilt verbatim: cut-offs at 28/45/63; caught by the parity test | `constants.cpp:656` aiExpLossPercents |

## Mechanics — provenance (already ported)

| Mechanic | Provenance |
| --- | --- |
| Per-job base stats, MaxHP/MaxSP | `server/src/game/src/constants.cpp` (JobInitialPoints), `char.cpp` ComputePoints |
| Melee combat formula | `battle.cpp` CalcMeleeDamage/CalcAttackRating, `char.cpp` ComputeBattlePoints |
| Stats → combat (1:1 audit) | Verified line by line against `battle.cpp:364` CalcMeleeDamage + `:178` CalcBattleDamage (the LVDELTA scaling is COMMENTED OUT in the source). ST→ATT_GRADE (`char.cpp:2012` per-class iStatAtk), DX→CalcAttackRating, VIT/HT→DEF_GRADE, level→±level*2, weapon→range+refine(value5). The `CalcAttBonus` bonuses (POINT_ATT_BONUS, per race/job ATTBONUS_*, PARTY, marriage, resist) are 0 in the alpha (they come from items/affects). Critical/penetration (`char_battle.cpp:1668`) = 0 for the PC (no items/skills). |
| Mob critical (ENCHANT_CRITICAL) | `mob_proto.txt` col 39; the boar (108) carries 5 => a real 2% after the canonical adjustment (`char_battle.cpp:1668`: `>=10 ? 5+(x-10)/4 : x/2`, minus RESIST_CRITICAL). On a critical, damage is DOUBLED. `melee_critical_chance` + `_roll_mob_melee_damage`. DAM_MULTIPLY (col 52) = 1.0 for every alpha field mob (no effect). |
| Combo rhythm/window/displacement (REAL .msa values) | `onehand_sword/combo_0*.msa`: the **combo window** = `DirectInputTime/MotionDuration` per motion (0.533/0.582/0.392/0.835), not a global 0.53; **speed** = `SetAttackSpeed(uAtkSpd/100)` (`InstanceBaseMovement.cpp:11`), base 100 => 1.0× (NOT sped up); **displacement** = `\|Accumulation.Y\|` per hit (132/85/143/106 u), the character takes a step towards the target with each hit (`_advance_player_with_combo`, clamped so it does not pass through). These replace the calibrations that had been guessed. |
| Levels/EXP | `char.cpp` PointChange POINT_EXP; exp table |
| City content (regen/boss/stone) | `server/gamefiles/data/map/metin2_map_*`, parser `regen.cpp` |
| Natural HP/SP regeneration out of combat | `char.cpp` passive regen (POINT_HP/SP), gated by the last combat tick |
| EXP penalty on death | `char.cpp CHARACTER::Dead` (EXP loss by %, bounded by level) |
| Metin stones summon waves at HP thresholds (50/30/10%) | `char.cpp __StateIdle_Stone` / mob spawn on taking damage |
| Mobs drop a yang pile (18-27 for the dog) | `char_battle.cpp` DropMoney; `mob_proto.txt` gold_min/gold_max (vnum=101) |
| Left-click on a mob = select + attack | `root/mousemodule.py`, `PythonPlayerInputMouse` (target + attack) |
| Action sounds (level up, PC damage/death, drinking a potion, yang) | `root/game.py:1393` money.wav; `playersettingmodule.py:326` eat_potion; `sound/pc/warrior/voice/damage_*.wav`, `dead_1.wav`; `level_up.mss` |
| Field mobs with real stats (wolf 102/boar 108/bear 110/tiger 114) | `server/gamefiles/conf/mob_proto.txt` (LEVEL/ST/DX/HT/DEF/HP/DAMAGE/GOLD/EXP/SIGHT/RANGE columns); names from `mob_names_es.txt` |
| The selection preview rests in INTRO_WAIT (not in the chosen pose) | `root/introselect.py` MakeCharacter (SetLoopMotion MOTION_INTRO_WAIT) / StartGame (PushOnceMotion MOTION_INTRO_SELECTED) |
| Enter opens and focuses chat | `root/game.py` (Enter types / Enter sends) |
| Selling items to the shop (half the purchase price) | `char_item.cpp CHARACTER::SellItem` (item value; buyback at a discount) |
| Item variety: red/blue M/L potions + loot materials | `item_proto.txt` (VALUE0=heals HP, VALUE1=heals SP, gold column=price); icons `icon/icon/item/<vnum>.tga` |
| Every field mob drops its real DROP_ITEM | `mob_proto.txt` DROP_ITEM column (wolf→30028, boar→30004, bear→30010, tiger→30038) |
| Quest journal (Q) — 0.4.1 has no persistent journal | `root/uiquest.py` QuestDialog over `uiscript/questdialog.py` (350x300 board); faithful reconstruction annotated |
| Body armour changes the visible model (Monk/Lion/Scale) | `item_proto.txt` (ARMOR_BODY, VALUE1=defence); models `warrior_nahan/saja/cheongrin` (set name = model name) |
| Skill window (K) — the characterwindow's Skill_Page | `uiscript/characterwindow.py` (24 active + 12 support slots, exact bounds); slots empty until the skill system lands |
| 4 classes (Warrior/Assassin/Sura/Shaman): per-class base stats and HP/SP | `constants.cpp` JobInitialPoints (st/ht/dx/iq + hp_base 600/650/650/700, sp_base 200) |
| One active skill per class with real SP and cooldown | `client/.../locale/es/skilltable.txt` (col 8 damage, col 9 SP cost, col 12 cooldown); vnums 1/31/61/91; damage = melee hit × power_percent (Alpha placeholder) |
| Per-class attack grade | `char.cpp:2012-2029` iStatAtk: warrior/sura `2·ST`, assassin `(4·ST+2·DX)/3`, shaman `(4·ST+2·IQ)/3` (warrior byte-identical) |

## Assets extracted from the source (GR2 → GLB, under generated/, Git-ignored)

Recipes in `config/character-gr2-*.json` and `config/*-rigid-batch.v1.json`.
Warrior+hair (`pc/warrior/warrior_novice.gr2`, `hair/hair_1_1.gr2`), the starting
sword (`item/.../weapon/00010.gr2`), 6 armour bodies, the female warrior
(`pc2/`), 3 classes, field mobs (wolf/wild_boar/bear/tiger).

## Done (verified faithful recreation)

- World windows 1:1 on `LegacyBoard` (the 9-slice from `root/ui.py`): inventory
  (176×565, 90 slots + 11-slot paperdoll), character (253×361, 4 tabs), shop
  (184×328) and system (200×258). The invented `LegacyWindow` base was removed.
- Loading screen with the canonical gauge from `introloading.py`.
- Real item icons in the inventory (`icon/icon/item/<vnum>.tga`).
- Taskbar HP/SP/EXP meters wired up.
- A new warrior starts with the initial sword (vnum 10).
- Camera (RMB), movement (`run.msa` speed 4.4 m/s + 1200°/s turning, no strafe)
  and attack sound (fist vs. sword, 1×/hit) bugs fixed from the source.
- Natural HP/SP regeneration out of combat and the EXP penalty on death.
- Metin stones summon mob waves when dropping below 50/30/10% HP.
- Mobs drop a collectable yang pile (in addition to the item), range from
  `mob_proto`.
- Left-clicking a mob selects and attacks it (NPCs are only selected).
- Ten canonical action sounds wired to events (level, damage/death, drinking a
  potion, gaining yang) alongside the music and the attack sound.
- Four field mobs (wolf/boar/bear/tiger) with real `mob_proto` stats and their
  canonical animated GLB mesh (the same `general_*` set as the dog).
- Selection screen: the preview rests in INTRO_WAIT and only strikes the chosen
  pose once, when Start is pressed; slot arrows at canonical bounds.
- Enter opens and focuses chat.
- Selling items to the General shop (half the purchase price), UI end to end.
- Item variety (red/blue M/L potions with real healing + 4 loot materials), with
  real icons and every field mob dropping its canonical DROP_ITEM.
- Floating damage numbers over mobs when hit.
- Per-mob sounds on taking damage and on death (wolf/boar/bear/tiger use their
  `monster/<mob>/damage_1.wav` and `dead_1.wav`).
- SP as a resource with a real consumer: one active attack skill per class (real
  SP cost and cooldown from the skilltable), castable with R or by clicking it in
  the skill window (with swing/sound feedback).
- ALL the 0.4.1 client windows recreated 1:1 from `uiscript`: inventory,
  character, shop, system, quests, skills, exchange, safebox, messenger, party,
  guild (6 pages), minimap and the quickslot belt.
- A faithful quest journal opened with Q (shows the initial quest and its X/N
  progress).
- Equippable body armour that changes the warrior's visible model (3 canonical
  sets with real defence), re-attaching hair and weapon.
- A faithful skill window opened with K (the Skill_Page slot grid).
- A working quickslot belt (8 cells, `taskbar.py`): drag a consumable from the
  inventory into a cell and use it by click or with keys 1-9/F1-F4.
- Remote players render with their class model (the `world_snapshot` already
  carries `class_id`).
- A second chained quest (Alpha adaptation): after the dogs one, the Guard offers
  hunting wolves; the quest_flags contract is generic for N quests.
- All 4 canonical classes playable end to end: class selector at creation, real
  per-class stats/HP/attack grade (Warrior byte-identical), and the avatar is
  built with its class model (warrior_m/assassin_m/sura_m/shaman_m); the warrior
  keeps body and hair. `class_id` flows from creation → session → state.

## Mechanical parity verification

`./scripts/test_gameplay_parity.sh` (included in `test_alpha_all.sh`) converts
the canonical protos (`tools/convert_gameplay_protos.py` →
`generated/gameplay/*.json`), dumps the `GameplayCatalog`
(`godot/tools/dump_gameplay_catalog.gd`) and compares them field by field
(`tools/check_gameplay_parity.py`). Every catalog value claimed as canonical is
verified against `mob_proto`/`item_proto`/`skilltable`/`constants.cpp`; the
`alpha_placeholder_fields` are skipped and known deviations come out as INFO. A
MISMATCH breaks the suite: FAITHFUL is no longer a claim, it is a checked
property.

## Intentional deviations (Alpha) — with a removal plan

Deliberate approximations, named `ALPHA_PLACEHOLDER_*` in the code. They are NOT
fidelity bugs and must not be "fixed" without migrating the whole system:

| Deviation | Alpha value | Canonical | Removal |
| --- | --- | --- | --- |
| Deterministic HP/SP per level (40/20) | fixed average | `Random(36..44)/Random(18..22)` (JobInitialPoints) | when full level-up is migrated |
| Skill damage = melee × `power_percent` | 135-180% | heterogeneous per-skill POINT_POLY formulas | when the skill system is migrated |
| Deterministic drop 1×/mob + the dog drops a potion | fixed drop | the dog's DROP_ITEM=0; probabilistic drop tables | when `item_manager` drops are migrated |
| Metin stone: 3000 HP and waves of 3 dogs | fixed | the stone proto's group, real HP | when regen groups are migrated |
| Sword price in the shop = 100 | fixed | proto price=0 (not sold in shops) | when the real per-NPC shops are recreated |
| Mob aggro/leash/move/respawn on fixed ticks | various | `char_state.cpp` AI + timed regen | when the full AI is migrated |
| Invented intro quests (dogs/wolves) | 2 quests | Lua files in `gamefiles/data/quest/` | when the quest engine is migrated |
| Bare-fist hit = a 1..2 roll | fixed | no direct equivalent (bare hand) | documented permanent decision |

## Pending (faithful recreation)

- Status effects — loose ends after implementing them: CURSE (ENCHANT_CURSE,
  currently no effect), immunities (`IMMUNE_STUN/SLOW`), the
  `POINT_POISON_REDUCE` resistance, PLAYER poison on the mob
  (`poison_damage_rate` by rank, a mob only once via `m_bHasPoisoned`), the 4 s
  PC→mob STUN (the player has no item ENCHANTs yet), and client UI for the
  affects (icon/tint; today they are only observable through HP/speed).
- Real item DROP probabilities (spec ALREADY audited): `etc_drop_item.txt` (% per
  `DROP_ITEM` vnum, keyed by the Korean name → needs a name_kr→vnum mapping in
  the converter), `common_drop_item.txt` (by level range, `dwPct/4e6`),
  `mob_drop_item.txt` (drop/kill groups) — `CreateDropItem`
  `item_manager.cpp:766-984`, parsers `item_manager_read_tables.cpp`. Today the
  item drop is a deterministic 100% (labelled `deterministic_drop`).
- Gold: the rare 1/10000 (×5) and 1/50000 (×10) multipliers and the 1% "gold
  bomb" (`char_battle.cpp:552-640`); EXP sharing by damage % across SEVERAL
  attackers (`DistributeExp` `char_battle.cpp:2503-2649`, 20% to the top + 80%
  proportional) — trivial solo, pending for multiplayer.
- AI: random wander on losing the victim (the port returns to the regen point,
  `ALPHA_PLACEHOLDER_RETURN_TO_SPAWN`), a 3 s aggro re-target cooldown
  (`char_battle.cpp:3447`), and per-mob knockdown with their real motions (wolf
  3.2 s; today the dog's 43 ticks for everyone).
- Expanding skills (concrete plan after the audit): the full per-class tree from
  the converted `skill_proto` (77 skills already in `skill-proto.json`);
  canonical skill points (+1 per level from level 5 with a chosen skill group, +1
  sub-skill from 9 — `char.cpp:3056-3062` LEVEL_STEP 4); skill levels 1..17
  M1..G10..P with books; runtime evaluation of the skilltable polynomials
  (`atk`, `str`, `k=level` — requires an expression evaluator on the server, the
  polys are verbatim in the JSON); real magic damage for sura/shaman
  (`CalcMagicDamage`); a buff/passive framework; and the canonical trigger
  (skill window/quickslot) in addition to the R shortcut. It also requires a
  `skill_points` field in the persisted state (schema + protocol migration).
- Backend systems for the inert windows (player-to-player trading, safebox,
  party/guild) and item refine (+0→+9) at the blacksmith.
- An expanded early loop: more quests from the source's quest files.
- Name drifts caught by parity (13 NAME warnings): potions with no space before
  the parenthesis (`Poción Roja(P)`), armour with a `+0` suffix, and NPCs whose
  canonical name differs from the assigned one — 9001 `Vendedor Tienda de Armas`,
  9002 `Vendedor Tienda Armadura`, 9005 `Encargado del almacén` (a warehouse
  role, not a hotel!), 9006 `Anciana`, 20002 `Aranyo`. Fix the names (and review
  the role of 9005/9006) together with the UI tests that assert them.
