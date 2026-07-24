# Runtime parity: ORIGINAL server vs. port

This harness runs the **original Metin2 0.4.1 server** and captures its REAL
behaviour to compare it 1:1 against our port. It complements
`scripts/test_gameplay_parity.sh` (which compares the `GameplayCatalog` field by
field against the *static* source): here the source of truth is the **running
source**, captured off the wire.

Tool: `tools/original_parity/` (bot + setup + README). Server setup state:
memory `metin2-original-combat-audit`.

## Why

With `TEST_SERVER=1`, the original's combat emits a per-hit breakdown:
`CalcMeleeDamage` → `ChatPacket(CHAT_TYPE_INFO, "-> %s, DAM %d HP %d(%d%%) ...")`
(`server-0.4.1/src/game/src/char_battle.cpp:2169`). That text goes **to the
client's chat**, not to any file log. Since synthetic input does not reach the
Proton client (memory `metin2-original-stack`), the only autonomous way to
capture it is a **bot that speaks the protocol** and reads the `GC_CHAT` packets.

## The bot (0.4.1 protocol, in the clear)

`tools/original_parity/original_combat_bot.py`. The stream is **unencrypted**
(nothing calls `SetSecurityMode`; the TEA buffers in `NetStream.h` go unused;
`__SendInternalBuffer` sends raw). Flow:

```
AUTH(11000):  handshake -> CG_LOGIN3(login,passwd) -> GC_AUTH_SUCCESS(loginKey)
GAME(13000):  handshake -> CG_LOGIN2(login,loginKey) -> character list
              -> CG_CHARACTER_SELECT -> GC_MAIN_CHARACTER(myVID,pos)
              -> CG_CLIENT_VERSION -> CG_ENTERGAME -> GC_CHARACTER_ADD (mobs)
              -> CG_MOVE (approach) -> CG_ATTACK(bType=0,VID)
              -> GC_CHAT(INFO) "-> mob, DAM x HP y%"   (capture)
```

Protocol details discovered (all verified in the source; provenance in
`packet.h`, `input_*.cpp`, `desc.cpp`, `sequence.cpp`, `questpc.cpp`):

- **Sequence byte (mandatory).** Every CG packet the bot sends carries
  `gc_abSequence[idx]` at the end (`sequence.cpp`, 32768 bytes) with `idx`
  incrementing per socket. The server disconnects on any mismatch. The bot
  parses the table from `sequence.cpp` at runtime.
- **Login through auth.** The direct test_server route (`CG_LOGIN`→`GD_LOGIN`)
  is not wired in this `db` build ("Unknown header 1"); the official auth→game
  route is used instead, with the `loginKey` propagated over P2P (`GG_LOGIN`).
- **argon2id password.** Auth verifies with `argon2id_verify` (`db.cpp`); the
  bot's account carries an argon2id hash (generated with `argon2-cffi`).
- **`WEAR_WEAPON = 4`** (not 0; `length.h` EWearPositions: 0=BODY). Equipping
  the sword at `pos 0` puts it in the body slot → the character punches
  bare-handed.
- **`CG_CLIENT_VERSION` is mandatory**, otherwise `DelayedDisconnect(10)`
  (`input_login.cpp:616`).
- **`player_index`** maps account→characters; without that row the list comes
  back empty even if the `player` exists.
- **GC packet sizes:** full table (header→bytes, dynamic ones with a `size`
  field). Special case: `GC_QUEST_INFO(81)` writes a fixed `size=6` and never
  re-patches it (`questpc.cpp:236`); the real size is derived from the `flag`
  byte.
- **Header 0** = encryption padding: skip 1 byte (`input.cpp:75`).

## Result (combat baseline)

Scenario: **level 1** Shinsoo warrior with a **Sword +0** (vnum 10) hitting a
**Wild Dog** (vnum 101, the starting mob).

| Source | Damage per hit |
|---|---|
| **Live original** (bot, `TEST_SERVER=1`) | **17-20** (measured: 17/18/20) |
| **Canonical reference** (`CalcMeleeDamage` formula by hand) | **17/18/20** |
| **Our port** (after the sword fix) | **17-20** |

The original kills the Dog in ~7 hits (126 HP), just like the real game.

This harness **detected** that our port was hitting too hard (~20-25) because it
took the weapon damage from the magic columns (VALUE1/VALUE2 = 15/19) instead of
the physical ones (VALUE3/VALUE4 = 13/15 → `Item_GetDamage` in
`battle.cpp:360`), and **validated** the fix against the running server. See
`docs/09-fidelidad-source.md`.

## How to reuse it for new audits

1. `TEST_SERVER=1` + `setup_bot_character.sql` + restart the `db` (see README).
2. `python3 tools/original_parity/original_combat_bot.py --stage attack`.
3. Compare the captured DAM range against what the port produces for the same
   scenario (same mob/weapon/level). Any divergence is a fidelity bug to fix.

Extensible to: critical/block/dodge (the original dumps those under test_server
too), mob attacks (log in as a second decoy character), skill damage, real
attack speed (the rhythm between `GC_CHAT` messages), and so on. When you are
done, set `TEST_SERVER=0`.
