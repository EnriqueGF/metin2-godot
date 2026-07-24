# Runtime parity harness — original combat vs. port

A reusable tool to **capture the REAL behaviour of the original Metin2 0.4.1
server** and compare it 1:1 against our Godot port. It exists so the code is
*checked against the source while it runs*, not only by reading it.

The bot speaks the 0.4.1 protocol (which is **in the clear**) over Python
sockets: it logs in, enters the world, walks up to a mob and attacks it,
capturing the damage breakdown the server emits per hit when `TEST_SERVER=1`
(`char_battle.cpp:2169`, `CHAT_TYPE_INFO`: `-> mob, DAM x HP y(z%)`).

Full methodology and protocol provenance: `docs/13-paridad-runtime-original.md`.

## Requirements (original server in Docker)

Stack in `/var/mnt/games/Metin2/Metin2 test/metin2-deploy` (`docker compose`).

1. **`TEST_SERVER=1`** in `.env` (recreate the game processes). Without it the
   server does not emit the damage breakdown.
2. **Account** `botcombat` / `botpass1` (argon2id hash; auth uses
   `argon2id_verify`).
3. **Character + link + weapon**: `setup_bot_character.sql` creates the warrior
   `Botwarrior` (level 1, Sword+0 equipped in `WEAR_WEAPON=4`), links it in
   `player_index` and places it next to a pack of Wild Dogs.

```bash
# Prepare the character (idempotent) and invalidate the dbcache:
docker exec -i metin2-deploy-mysql-1 mysql -uroot -pmetin2 < tools/original_parity/setup_bot_character.sql
docker restart metin2-deploy-db-1 && sleep 9
```

## Usage

```bash
python3 tools/original_parity/original_combat_bot.py --stage attack --attacks 16
```

`--stage`: `charlist` (login + character list), `enter` (enter and list the
entities in view) or `attack` (approach + hit + capture; the default).

Typical output (ORIGINAL server, L1 warrior + Sword+0 → Wild Dog vnum 101):

```
HIT  1: -> Wild Dog, DAM 20 HP 126(100%)
HIT  2: -> Wild Dog, DAM 17 HP 106(84%)
...
```

## Validated result

The per-hit damage captured from the original is **17-20**, identical to:

- the **canonical reference** computed by hand from the formula
  (`CalcMeleeDamage`), and
- what **our port** produces after fixing the sword's physical damage to
  VALUE3/VALUE4 = 13/15 (it previously used the magic columns 15/19 → 20-25,
  which was wrong).

In other words: this harness **detected and confirmed** the sword bug and
validated its fix against the running original. See the corresponding row in
`docs/09-fidelidad-source.md`.

## Notes

- The protocol requires a **sequence byte** (`gc_abSequence`, `sequence.cpp`) at
  the end of every CG packet; the bot parses it from the source at runtime.
- The server calls `DelayedDisconnect(10)` if it does not receive
  `CG_CLIENT_VERSION`: the bot sends a high version.
- `GC_QUEST_INFO` writes a fixed `size` (6) that it never re-patches; the bot
  computes the real size from the `flag` byte (event titles/clocks/counters).
- When the audit is done, set `TEST_SERVER=0` again.
