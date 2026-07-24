# Mechanics debt: parity with the full Metin2 0.4.1

> **This doc is the total scope map, not the living state.** It is an audit
> snapshot and may lag behind reality (e.g. quickslots appear MISSING here and
> are already ported). The current, honest state of each system is kept in
> [09-fidelidad-source.md](09-fidelidad-source.md); on any discrepancy, 09 wins.

Exhaustive audit of the canonical 0.4.1 server/client
(`/var/mnt/games/Metin2/source/{server,client}-0.4.1`) against the Godot port, by
domain. State: `PRESENT` / `PARTIAL` / `MISSING`. Priority for "the full game":
HIGH / MEDIUM / LOW.

## Honest state summary

The port has a **playable end-to-end Alpha core**: authoritative movement, basic
melee combat, simplified inventory/equipment, NPC shop (buying only), an
introductory quest, City1↔City2 travel, map chat, persistence/reconnection and
the cities populated with canonical content (117 dogs, 75 NPCs, 65 Metin stones)
using real models.

The **deep RPG mechanics** are essentially untouched. The full 0.4.1 game is an
order of magnitude larger: ~150 server .cpp files cover progression, skills,
complex items, social systems, the Lua quest engine, bosses, dungeons and PvP.
This is the debt sheet for closing that gap.

## Critical path (highest impact / unblocking)

1. **Levels + EXP + status points** — the heart of RPG progression.
2. **SP as a resource + affect framework** — a prerequisite for skills, buffs and
   temporary potions.
3. **The real combat formula** (4 stats with effects, ATT/DEF grade, armour
   defence, criticals).
4. **Activate the field content already present** in the `.txt` files of the 6
   maps (bosses, waves, varied mobs) — a cheap win.
5. **Active per-class skills** + working quickslots.
6. **Refine +0..+9, sockets/gems, item bonuses**.
7. **Quest engine** (embedded Lua or a GDScript equivalent) — unblocks dungeons,
   scripted bosses and events.
8. **Social systems**: party, P2P exchange, safebox, guild.
9. **The 3 remaining classes** (Ninja/Sura/Shaman) × sexes.
10. **Metin stones summoning waves** of mobs at HP thresholds.

---

## 1. Character progression

| Mechanic | Canonical | Godot | Priority |
| --- | --- | --- | --- |
| 4 classes (Warrior/Ninja/Sura/Shaman) × 2 sexes | 8 races, per-job base stats (`constants.cpp:16`) | Warrior only; no sex | HIGH |
| Levels 1→99 + EXP table (120 entries) + level-up | `exp_table`, `PointChange POINT_EXP` (`char.cpp:2952`) | MISSING (fixed level 1, no EXP) | HIGH |
| Status points ST/HT/DX/IQ (3/level, allocation, reset, cap 90) | `do_stat`/`do_reset` (`cmd_general.cpp:720`) | STR/VIT fixed, not allocatable | HIGH |
| Derived HP/SP/stamina formulas | `MaxHP=base+iRandomHP+HT*40`; `MaxSP=base+IQ*20` | Only HP=600+VIT*40 | HIGH |
| Creation (sex/shape/appearance/scattered spawn) | `NewPlayerTable2` (`input_login.cpp:361`) | Name+realm+Warrior, fixed spawn | MEDIUM |
| Resurrection (in place/town, EXP penalty, item, invuln.) | `do_restart`, `DeathPenalty` (`char_battle.cpp:300`) | Auto respawn to town, full HP | MEDIUM |
| Mount/horse (30 levels, 3 grades, mounted combat) | `char_horse.cpp`, `horse_rider.cpp` | MISSING | LOW |
| Realm/empire change (account level) | `ChangeEmpire` (`char_change_empire.cpp`) | MISSING (intra-realm travel only) | LOW |

## 2. Combat and statistics

| Mechanic | Canonical | Godot | Priority |
| --- | --- | --- | --- |
| All 4 stats with real effects (ST→ATT, HT→HP/DEF, DX→hit/evade, IQ→SP/magic) | `ComputeBattlePoints` (`char.cpp:1977`) | STR/VIT as data; DX/IQ missing | HIGH |
| ATT_GRADE / DEF_GRADE, armour defence | `char.cpp:2009-2096` | MISSING (fixed base damage) | HIGH |
| Damage formula (`Random(min,max)*2`, fAR, defence subtraction) | `CalcMeleeDamage` (`battle.cpp:364`) | MISSING (deterministic damage) | HIGH |
| Critical hits | `char_battle.cpp:1668` | MISSING | HIGH |
| Penetration / block / dodge | `char_battle.cpp:1697-1770` | MISSING | MEDIUM |
| Attack rating from DX (hit chance) | `CalcAttackRating` (`battle.cpp:206`) | MISSING | HIGH |
| Real attack speed (ATT_SPEED, dagger 2x) | `battle.cpp:677` | Fixed cooldown in ticks | MEDIUM |
| Resistances (weapon/elemental/magic/job/race) | `battle.cpp:228-335` | MISSING | MEDIUM |
| Damage types (melee/range/magic/fire/ice/elec/poison) | `char_battle.cpp:1556` | One generic damage | HIGH |
| Affect/buff framework (CAffect, ProcessAffect) | `char_affect.cpp` | MISSING | HIGH |
| DoT (poison/fire) | `char_resist.cpp:44` | MISSING | MEDIUM |
| Natural HP/SP regeneration | `recovery_event` (`char.cpp:2308`) | HP only from potion/respawn | HIGH |
| HP/SP/gold steal, reflect, mana shield/burn | `char_battle.cpp:1800-1947` | MISSING | LOW |

## 3. Abilities / skills

| Mechanic | Canonical | Godot | Priority |
| --- | --- | --- | --- |
| Active skills per job/group (6 per group, 2 groups/class) | `char_skill.cpp:3361` | MISSING | HIGH |
| SP as a skill resource (cost, regen) | `char_skill.cpp:2456` | MISSING (decorative gauge) | HIGH |
| Skill points (SKILL/SUB/HORSE), granted per level | `char.cpp:3056` | MISSING | HIGH |
| Working quickslots (36 slots, ITEM/SKILL/COMMAND, keys 1-4/F1-F4) | `char_quickslot.cpp` | MISSING (decorative cells) | HIGH |
| Skill cooldowns | `TSkillUseInfo` (`char_skill.cpp:95`) | Auto-attack cooldown only | HIGH |
| Passive/toggle skills (ComputePassiveSkill) | `char_skill.cpp:819` | MISSING | MEDIUM |
| M1/G1/P mastery, learning by point/book/quest | `SkillLevelUp` (`char_skill.cpp:381`) | MISSING | MEDIUM |
| Guild skills, anti-skills, combo, chain lightning | `char_skill.cpp` | MISSING | LOW |

## 4. Items, inventory, equipment

| Mechanic | Canonical | Godot | Priority |
| --- | --- | --- | --- |
| 90-slot inventory (45×2) + 16 belt + DS window | `length.h:80` | Flat 16 | HIGH |
| 35 types + subtypes (weapons/armour/consumables) | `item_length.h` | 2 "kinds" | HIGH |
| Equipment slots (24: helmet, bracelet, necklace, shoes, shield, arrows, rings, belt, costume…) | `EWearPositions` | 2 (weapon, body) | HIGH |
| Refine +0..+9 (recipes, materials, probability, failure destroys) | `DoRefine` (`char_item.cpp:784`) | MISSING | HIGH |
| Upgrade scrolls (Chukbok/Yongsin/Musin/Yagong…) | `char_item.cpp:931` | MISSING | MEDIUM |
| Sockets (3) + Metin gems (30% socketing, breakage) | `char_item.cpp:4792` | MISSING | HIGH |
| Bonuses/attributes (7, level 5), add/change bonus | `char_item.cpp:4354` | MISSING | HIGH |
| Dragon Soul (grades/steps/strength/2 decks/extraction) | `char_dragonsoul.cpp` | MISSING | MEDIUM |
| Blend items, magic item (AlterToMagicItem) | `blend_item.cpp` | MISSING | LOW |
| Antiflags (class/realm/sex/drop/sell), usage limits | `item_length.h` | MISSING | MEDIUM |
| Durability / time-based expiry | `TIMER_BASED_ON_WEAR` | MISSING | LOW |

## 5. Social and economic systems

| Mechanic | Canonical | Godot | Priority |
| --- | --- | --- | --- |
| Party (8 members, roles, bonuses, EXP/loot sharing, heal, summon) | `party.cpp` (~1690) | MISSING | HIGH |
| P2P exchange (12 items, double acceptance, atomic) | `exchange.cpp` | MISSING | HIGH |
| Safebox/bank (135 cells, password, expansion) | `safebox.cpp` | MISSING | HIGH |
| Private player shop (set up a stall, 40 items) | `shop_manager.cpp` | MISSING | HIGH |
| NPC shop: **selling** to the NPC, session, shopEx, secondary currency | `shop.cpp`, `shopEx.cpp` | Buying only | HIGH |
| Guild (create, 20 levels, ranks, skills, gold storage) | `guild.cpp` (~2093) | MISSING | HIGH |
| Guild war (field/battle/flag, 30 min, ladder) | `guild_war.cpp` | MISSING | MEDIUM |
| Messenger/friends (list, online status, requests) | `messenger_manager.cpp` | MISSING | MEDIUM |
| Auction/market (4 boards: auction/sale/wish/bids) | `auction_manager.cpp` (~1377) | MISSING | MEDIUM-LOW |
| Mall/item shop | `char.cpp:5470` | MISSING | LOW |
| Marriage | `marriage.cpp` | MISSING | LOW |

## 6. World content

| Mechanic | Canonical | Godot | Priority |
| --- | --- | --- | --- |
| Quest engine (Lua, 23 event types, dialogues, ~25 function tables) | `quest*.cpp`, `questlua_*.cpp` | 1 quest hardcoded in GDScript | HIGH |
| Mob AI (fleeing, patrol, helper, mob party, by rank, PK guards) | `char_state.cpp`, `char_battle.cpp` | Aggro+chase+leash for one type | HIGH |
| Metin stones summon waves at HP thresholds + bind EXP | `__StateIdle_Stone` (`char_state.cpp:388`) | Destructible+drop, no waves | HIGH |
| Bosses (BOSS/KING rank, special drops) | `boss.txt`, `char_battle.cpp` | Ingested, not spawned | HIGH |
| Activate field content already in the `.txt` files (bosses, groups, varied mobs) | `regen.txt/boss.txt/stone.txt` of the 6 maps | Only dog 101 + metins | HIGH |
| Real timed regen + groups/party + ANYWHERE + EXCEPTION | `regen.cpp` | Faithful data, minimal runtime | HIGH |
| Dungeons (instances ≥10000, `d.*` API) | `dungeon.cpp`, `questlua_dungeon.cpp` | MISSING | MEDIUM |
| Arena/PvP/duels/three-realm war + PK flags | `arena.cpp`, `pvp.cpp`, `threeway_war.cpp` | MISSING (player→mob only) | MEDIUM |
| Professions (fishing, mining, cube/craft) | `fishing.cpp`, `mining.cpp`, `cube.cpp` | MISSING | LOW-MEDIUM |
| Castles/sieges/guild building | `castle.cpp`, `building.cpp` | MISSING | LOW |
| Global events (OX, Christmas, wedding, monarch) | `OXEvent.cpp`, `monarch.cpp`… | MISSING | LOW |

---

## Method note

All 6 audits were read-only over the immutable canonical sources, with verified
file/line references. PARTIAL states indicate an extensible base already present
in the port (e.g. the inventory model, the combat loop, the character pipeline)
to build the full mechanic on, not a reimplementation from scratch.
