# Deuda de mecánicas: paridad con Metin2 0.4.1 completo

Auditoría exhaustiva del servidor/cliente canónico 0.4.1
(`/var/mnt/games/Metin2/source/{server,client}-0.4.1`) frente al port Godot,
por dominios. Estado: `PRESENTE` / `PARCIAL` / `AUSENTE`. Prioridad para
"juego completo": ALTA / MEDIA / BAJA.

## Resumen honesto del estado

El port tiene un **núcleo Alpha jugable de extremo a extremo**: movimiento
autoritativo, combate melee básico, inventario/equipo simplificados, tienda NPC
(solo compra), una quest introductoria, viaje City1↔City2, chat de mapa,
persistencia/reconexión y las ciudades pobladas con contenido canónico (117
perros, 75 NPCs, 65 piedras Metin) usando modelos reales.

Las **mecánicas profundas de RPG** están esencialmente sin empezar. El juego
0.4.1 completo es un orden de magnitud mayor: ~150 archivos .cpp de servidor
cubren progresión, skills, items complejos, sistemas sociales, motor de quests
Lua, jefes, mazmorras y PvP. Esta es la hoja de deuda para cerrarlo.

## Ruta crítica (mayor impacto / desbloqueo)

1. **Niveles + EXP + puntos de estado** — corazón de la progresión RPG.
2. **SP como recurso + framework de affects** — prerrequisito de skills, buffs
   y pociones temporales.
3. **Fórmula de combate real** (4 stats con efectos, ATT/DEF grade, defensa por
   armadura, crítico).
4. **Activar el contenido de campo ya presente** en los `.txt` de los 6 mapas
   (jefes, oleadas, mobs variados) — victoria de bajo coste.
5. **Skills activas por clase** + quickslots funcionales.
6. **Refino +0..+9, sockets/gemas, bonos de item**.
7. **Motor de quests** (Lua embebido o equivalente GDScript) — desbloquea
   mazmorras, jefes scriptados y eventos.
8. **Sistemas sociales**: party, exchange P2P, safebox, guild.
9. **3 clases restantes** (Ninja/Sura/Shaman) × sexos.
10. **Piedras Metin invocan oleadas** de mobs por umbral de HP.

---

## 1. Progresión de personaje

| Mecánica | Canónico | Godot | Prioridad |
| --- | --- | --- | --- |
| 4 clases (Warrior/Ninja/Sura/Shaman) × 2 sexos | 8 razas, stats base por job (`constants.cpp:16`) | Solo Warrior; sin sexo | ALTA |
| Niveles 1→99 + tabla EXP (120 entradas) + level-up | `exp_table`, `PointChange POINT_EXP` (`char.cpp:2952`) | AUSENTE (nivel fijo 1, sin EXP) | ALTA |
| Puntos de estado ST/HT/DX/IQ (3/nivel, reparto, reset, cap 90) | `do_stat`/`do_reset` (`cmd_general.cpp:720`) | STR/VIT fijos, no repartibles | ALTA |
| Fórmulas HP/SP/stamina derivadas | `MaxHP=base+iRandomHP+HT*40`; `MaxSP=base+IQ*20` | Solo HP=600+VIT*40 | ALTA |
| Creación (sexo/forma/apariencia/spawn disperso) | `NewPlayerTable2` (`input_login.cpp:361`) | Nombre+reino+Warrior, spawn fijo | MEDIA |
| Resurrección (en sitio/town, penalización EXP, item, invuln.) | `do_restart`, `DeathPenalty` (`char_battle.cpp:300`) | Respawn auto a town, HP lleno | MEDIA |
| Montura/caballo (30 niveles, 3 grados, combate montado) | `char_horse.cpp`, `horse_rider.cpp` | AUSENTE | BAJA |
| Cambio de reino/imperio (nivel de cuenta) | `ChangeEmpire` (`char_change_empire.cpp`) | AUSENTE (solo viaje intra-reino) | BAJA |

## 2. Combate y estadísticas

| Mecánica | Canónico | Godot | Prioridad |
| --- | --- | --- | --- |
| Los 4 stats con efectos reales (ST→ATT, HT→HP/DEF, DX→hit/evade, IQ→SP/magia) | `ComputeBattlePoints` (`char.cpp:1977`) | STR/VIT como datos; DX/IQ ausentes | ALTA |
| ATT_GRADE / DEF_GRADE, defensa por armadura | `char.cpp:2009-2096` | AUSENTE (daño base fijo) | ALTA |
| Fórmula de daño (`Random(min,max)*2`, fAR, resta def) | `CalcMeleeDamage` (`battle.cpp:364`) | AUSENTE (daño determinista) | ALTA |
| Crítico | `char_battle.cpp:1668` | AUSENTE | ALTA |
| Penetración / bloqueo / esquiva | `char_battle.cpp:1697-1770` | AUSENTE | MEDIA |
| Attack rating por DX (probabilidad de acierto) | `CalcAttackRating` (`battle.cpp:206`) | AUSENTE | ALTA |
| Velocidad de ataque real (ATT_SPEED, daga 2x) | `battle.cpp:677` | Cooldown fijo por ticks | MEDIA |
| Resistencias (arma/elemental/mágica/job/raza) | `battle.cpp:228-335` | AUSENTE | MEDIA |
| Tipos de daño (melee/range/magic/fire/ice/elec/poison) | `char_battle.cpp:1556` | Un daño genérico | ALTA |
| Framework de affects/buffs (CAffect, ProcessAffect) | `char_affect.cpp` | AUSENTE | ALTA |
| DoT (veneno/fuego) | `char_resist.cpp:44` | AUSENTE | MEDIA |
| Regeneración natural HP/SP | `recovery_event` (`char.cpp:2308`) | HP solo por poción/respawn | ALTA |
| Robos HP/SP/oro, reflejo, mana shield/burn | `char_battle.cpp:1800-1947` | AUSENTE | BAJA |

## 3. Habilidades / skills

| Mecánica | Canónico | Godot | Prioridad |
| --- | --- | --- | --- |
| Skills activas por job/grupo (6 por grupo, 2 grupos/clase) | `char_skill.cpp:3361` | AUSENTE | ALTA |
| SP como recurso de skill (coste, regen) | `char_skill.cpp:2456` | AUSENTE (gauge decorativo) | ALTA |
| Puntos de habilidad (SKILL/SUB/HORSE), concesión por nivel | `char.cpp:3056` | AUSENTE | ALTA |
| Quickslots funcionales (36 slots, ITEM/SKILL/COMMAND, teclas 1-4/F1-F4) | `char_quickslot.cpp` | AUSENTE (celdas decorativas) | ALTA |
| Cooldowns de skill | `TSkillUseInfo` (`char_skill.cpp:95`) | Solo cooldown de auto-ataque | ALTA |
| Skills pasivas/toggle (ComputePassiveSkill) | `char_skill.cpp:819` | AUSENTE | MEDIA |
| Maestría M1/G1/P, aprendizaje por punto/libro/quest | `SkillLevelUp` (`char_skill.cpp:381`) | AUSENTE | MEDIA |
| Guild skills, anti-skills, combo, chain lightning | `char_skill.cpp` | AUSENTE | BAJA |

## 4. Items, inventario, equipo

| Mecánica | Canónico | Godot | Prioridad |
| --- | --- | --- | --- |
| Inventario 90 (45×2) + cinturón 16 + ventana DS | `length.h:80` | 16 plano | ALTA |
| 35 tipos + subtipos (armas/armaduras/consumibles) | `item_length.h` | 2 "kinds" | ALTA |
| Ranuras de equipo (24: casco, pulsera, collar, zapatos, escudo, flechas, anillos, cinturón, costume…) | `EWearPositions` | 2 (weapon, body) | ALTA |
| Refino +0..+9 (recetas, materiales, prob, fallo destruye) | `DoRefine` (`char_item.cpp:784`) | AUSENTE | ALTA |
| Pergaminos de mejora (Chukbok/Yongsin/Musin/Yagong…) | `char_item.cpp:931` | AUSENTE | MEDIA |
| Sockets (3) + gemas Metin (30% incrustar, rotura) | `char_item.cpp:4792` | AUSENTE | ALTA |
| Bonos/atributos (7, nivel 5), añadir/cambiar bono | `char_item.cpp:4354` | AUSENTE | ALTA |
| Dragon Soul (grados/pasos/fuerza/2 decks/extracción) | `char_dragonsoul.cpp` | AUSENTE | MEDIA |
| Blend items, ítem mágico (AlterToMagicItem) | `blend_item.cpp` | AUSENTE | BAJA |
| Antiflags (clase/reino/sexo/drop/sell), límites de uso | `item_length.h` | AUSENTE | MEDIA |
| Durabilidad / expiración temporal | `TIMER_BASED_ON_WEAR` | AUSENTE | BAJA |

## 5. Sistemas sociales y económicos

| Mecánica | Canónico | Godot | Prioridad |
| --- | --- | --- | --- |
| Party/grupo (8 miembros, roles, bonos, reparto EXP/loot, heal, summon) | `party.cpp` (~1690) | AUSENTE | ALTA |
| Exchange P2P (12 items, doble aceptación, atómico) | `exchange.cpp` | AUSENTE | ALTA |
| Safebox/banco (135 celdas, contraseña, expansión) | `safebox.cpp` | AUSENTE | ALTA |
| Tienda privada de jugador (montar puesto, 40 items) | `shop_manager.cpp` | AUSENTE | ALTA |
| Tienda NPC: **venta** al NPC, sesión, shopEx, moneda secundaria | `shop.cpp`, `shopEx.cpp` | Solo compra | ALTA |
| Guild (crear, 20 niveles, grados, skills, storage de oro) | `guild.cpp` (~2093) | AUSENTE | ALTA |
| Guild war (field/battle/flag, 30 min, ladder) | `guild_war.cpp` | AUSENTE | MEDIA |
| Messenger/amigos (lista, estado online, solicitudes) | `messenger_manager.cpp` | AUSENTE | MEDIA |
| Auction/mercado (4 tableros: subasta/venta/deseo/pujas) | `auction_manager.cpp` (~1377) | AUSENTE | MEDIA-BAJA |
| Mall/tienda de objetos | `char.cpp:5470` | AUSENTE | BAJA |
| Marriage/matrimonio | `marriage.cpp` | AUSENTE | BAJA |

## 6. Contenido del mundo

| Mecánica | Canónico | Godot | Prioridad |
| --- | --- | --- | --- |
| Motor de quests (Lua, 23 tipos de evento, diálogos, ~25 tablas de funciones) | `quest*.cpp`, `questlua_*.cpp` | 1 quest hardcodeada en GDScript | ALTA |
| IA de mobs (huida, patrulla, helper, party de mobs, por rango, guardias PK) | `char_state.cpp`, `char_battle.cpp` | Aggro+chase+leash de 1 tipo | ALTA |
| Piedras Metin invocan oleadas por umbral de HP + vinculan EXP | `__StateIdle_Stone` (`char_state.cpp:388`) | Destructible+drop, sin oleadas | ALTA |
| Jefes/bosses (rango BOSS/KING, drops especiales) | `boss.txt`, `char_battle.cpp` | Ingerido, no spawneado | ALTA |
| Activar contenido de campo ya en los `.txt` (jefes, grupos, mobs variados) | `regen.txt/boss.txt/stone.txt` de los 6 mapas | Solo perro 101 + metins | ALTA |
| Regen temporizado real + grupos/party + ANYWHERE + EXCEPTION | `regen.cpp` | Datos fieles, runtime mínimo | ALTA |
| Mazmorras/dungeons (instancias ≥10000, API `d.*`) | `dungeon.cpp`, `questlua_dungeon.cpp` | AUSENTE | MEDIA |
| Arena/PvP/duelos/guerra de 3 reinos + flags PK | `arena.cpp`, `pvp.cpp`, `threeway_war.cpp` | AUSENTE (solo jugador→mob) | MEDIA |
| Profesiones (pesca, minería, cubo/craft) | `fishing.cpp`, `mining.cpp`, `cube.cpp` | AUSENTE | BAJA-MEDIA |
| Castillos/asedios/construcción de gremio | `castle.cpp`, `building.cpp` | AUSENTE | BAJA |
| Eventos globales (OX, Navidad, boda, monarca) | `OXEvent.cpp`, `monarch.cpp`… | AUSENTE | BAJA |

---

## Nota de método

Las 6 auditorías fueron de solo lectura sobre las fuentes canónicas inmutables,
con referencias a archivo/línea verificadas. Los estados PARCIAL indican una
base extensible ya presente en el port (p.ej. el modelo de inventario, el bucle
de combate, el pipeline de personajes) sobre la que construir la mecánica
completa, no una reimplementación desde cero.
