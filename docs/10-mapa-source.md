# Canonical source map (Metin2 0.4.1)

Reverse index: where everything lives inside `source/` (a symlink to
`/var/mnt/games/Metin2/source/{client,server}-0.4.1`). It complements
[08-deuda-mecanicas.md](08-deuda-mecanicas.md) (mechanic→file) so the same greps
do not have to be repeated every session. The source is READ-ONLY (see
`CLAUDE.md`).

## Server — `source/server-0.4.1/`

### Code (`src/game/src/`, ~150 .cpp)

| File(s) | What it contains |
| --- | --- |
| `constants.cpp` | JobInitialPoints (per-class starting stats), `exp_table`, `aiExpLossPercents`, mob rank tables |
| `char.cpp` | The character: ComputePoints, ComputeBattlePoints (stats→combat, per-class `iStatAtk` :2012-2029), PointChange (EXP/HP/SP), regen (`recovery_event` :2308), levels |
| `char_battle.cpp` | Hit by hit: damage, critical (:1668), penetration/block/dodge (:1697-1770), HP/SP steal (:1800-1947), death and `DeathPenalty` (:300), DropMoney/drops |
| `battle.cpp` | Pure formulas: `CalcMeleeDamage` (:364), `CalcAttackRating` (:206), attack speed (:677), resistances (:228-335) |
| `char_skill.cpp` | Skills: usage (:3361), SP cost (:2456), `SkillLevelUp` (:381), passives (:819), `skill_power` k curve (:1597) |
| `char_item.cpp` | Items in use: equipping, `DoRefine` (:784), scrolls (:931), sockets (:4792), bonuses (:4354), `SellItem` |
| `char_affect.cpp` | Affect/buff framework (`CAffect`, ProcessAffect) |
| `char_state.cpp` | Mob AI (states), Metin stone waves (`__StateIdle_Stone` :388), mob attack cadence (:1064) |
| `char_quickslot.cpp` | Quickslots (36 ITEM/SKILL/COMMAND slots) |
| `char_horse.cpp`, `horse_rider.cpp` | Mount/horse |
| `item.cpp`, `item_manager.cpp` | Item instances, protos, drops |
| `shop.cpp`, `shopEx.cpp`, `shop_manager.cpp` | NPC shops (buy/sell/session) |
| `exchange.cpp` | P2P trading |
| `safebox.cpp` | Storage/bank |
| `party.cpp` | Party (roles, bonuses, EXP sharing) |
| `guild.cpp`, `guild_war.cpp` | Guilds and guild wars |
| `messenger_manager.cpp` | Friends/messenger |
| `quest*.cpp`, `questlua_*.cpp` | Lua quest engine (23 event types; `q.*`, `d.*`, `npc.*`… API) |
| `regen.cpp` | `regen.txt` parser/runtime (timed spawns, groups) |
| `dungeon.cpp` | Instanced dungeons |
| `arena.cpp`, `pvp.cpp`, `threeway_war.cpp` | PvP/duels/realm war |
| `fishing.cpp`, `mining.cpp`, `cube.cpp` | Professions |
| `input_login.cpp`, `input_main.cpp` | Network input: login/creation (`NewPlayerTable2` :361) and game commands |
| `cmd_general.cpp` | Chat commands (`do_stat` :720, `do_restart`…) |
| `utils.cpp` | Helpers (e.g. `CalculateDuration` :119, speed→ms) |

Other roots: `src/db/` (database daemon), `src/common/` (shared table structs,
`length.h` with inventory sizes), `src/quest/` (quest compiler), `src/libgame/`.

### Data (`gamefiles/`)

| Path | What it contains |
| --- | --- |
| `conf/mob_proto.txt` | Stats for ALL mobs/NPCs (cp949; LEVEL/ST/DX/HT/DAMAGE/MAX_HP/GOLD/EXP/DEF/ATTACK_SPEED/AGGRESSIVE_SIGHT/ATTACK_RANGE/DROP_ITEM… columns) |
| `conf/item_proto.txt` | ALL items (cp949; TYPE/SUBTYPE/WEAR/price col10/VALUE0-5; supports `A~B` vnum ranges) |
| `conf/mob_names_es.txt`, `conf/item_names_es.txt` | Localized names (latin-1) |
| `conf/CMD` | Command permissions |
| `data/map/metin2_map_*/` | Per map: `regen.txt`, `npc.txt`, `stone.txt`, `boss.txt`, `Town.txt`, attributes |
| `data/quest/` | Original Lua quests |

## Client — `source/client-0.4.1/`

### C++ code (`src/`)

| Directory | What it contains |
| --- | --- |
| `UserInterface/` | The .exe: phases (login/select/game), `PythonPlayer*` (mouse/keyboard input), `InstanceBase*` (movement/turning :17, root motion), networking |
| `GameLib/` | Actors (`ActorInstance*`: animation, root motion :460-472, visual combat), map/terrain, items |
| `EterLib`, `EterGrnLib` | Base engine and the Granny3D (GR2) wrapper |
| `EffectLib/`, `SpeedTreeLib/`, `MilesLib/` | Effects, SPT trees, sound (hit trigger `SoundManager.cpp:157-168`) |
| `ScriptLib/`, `EterPythonLib` | Embedded Python and base UI widgets |

### Data and scripts (`bin/pack/`)

| Path | What it contains |
| --- | --- |
| `root/*.py` | UI and game LOGIC in Python: `game.py`, `ui.py` (widgets/Board), `uiInventory.py`, `uiTaskBar.py`, `introLogin/Create/Select/Loading.py`, `mousemodule.py`, `playersettingmodule.py` (model/sound/motion mapping) |
| `uiscript/*.py` | LAYOUTS of each window (x/y/w/h bounds, textures, children) — the 1:1 reference for the port's windows |
| `locale_es/locale/es/` | ES texts + `skilltable.txt` (skill protos; cp949), `skilldesc.txt`, `itemdesc.txt` |
| `icon/`, `Effect/`, `season1/` | Item icons (`icon/item/<vnum>.tga`), effects |
| `pc/`, `pc2/`, `monster/`, `npc/`, `zone*/`, `guild/` | GR2 + `.msa`/`.mss` (per-actor animations and sounds); `pc/<class>/general/run.msa` = the real run speed |
| `metin2_map_*/` | Client maps (terrain, areadata, properties) |
| `sound/`, `BGM/` | SFX and music |

## Encodings (careful!)

- `mob_proto.txt`, `item_proto.txt`, `skilltable.txt`: **cp949/EUC-KR** (Korean
  names; reading them as UTF-8 produces silent mojibake).
- `*_names_es.txt` and European locales: **latin-1**.
- Some paths contain Korean (`ymir work/zone/공용/…`); the converters in `tools/`
  already normalize them — use those instead of reading raw.
