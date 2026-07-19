# Fidelidad a la source original (Metin2 0.4.1)

Principio rector: **todo se recrea 1:1 desde la source canónica inmutable**
`/var/mnt/games/Metin2/source/{client,server}-0.4.1`. Nada se inventa. Cada
elemento recreado documenta aquí de qué fichero (y línea) del original proviene.

Este documento es el índice de provenance y el registro honesto de qué partes
del port son fieles y cuáles hay que rehacer desde la source.

## UI — estado de fidelidad

La UI del cliente original está definida por datos + lógica:
- **Layouts**: `client-0.4.1/bin/pack/uiscript/*.py` (diccionarios con
  `window_type`, `x/y/width/height`, hijos, `image`/texturas, `text`).
- **Lógica**: `client-0.4.1/bin/pack/root/*.py` (`ui.py` = widgets base;
  `uiInventory.py`, `uiCharacter.py`, `uiEquipmentDialog.py`, `uiTaskBar.py`,
  `game.py`, `uiChat.py`, `introLoading.py`, `uiPhaseCurtain.py`, …).
- **Locale**: `client-0.4.1/bin/pack/locale/*/ui/`.

| Elemento UI | Estado | Provenance / acción |
| --- | --- | --- |
| Pantalla de login | Fiel (fondo, board, teclado virtual) | `root/intrologin.py`, assets vía `tools/prepare_legacy_ui_assets.py` |
| Creación/selección | Parcial | `root/introcreate.py` / `introselect.py` — faltan sexo/forma/slots/borrado |
| Taskbar (HP/SP/EXP, botones) | Parcial | `uiscript/taskbar*.py` + `root/uiTaskBar.py` — recrear layout exacto |
| **Inventario** | **FIEL** (recreado) | `inventory_window.gd` recreado 1:1 desde `uiscript/uiscript/inventorywindow.py`: 176×565, 90 slots (5×9×2), paperdoll de 11 slots, pestañas, oro. Extiende `LegacyBoard`. |
| **Ventana de personaje** | **FIEL** (recreado) | `character_window.gd` recreado desde `uiscript/uiscript/characterwindow.py`: 253×361, cara, cabecera nivel/EXP, 4 stats con +/−, HP/SP/ATT/DEF, 4 pestañas. |
| **Ventana de tienda** | INVENTADO (rehacer) | `shop_window.gd` inventado. Original: `uiscript/shopdialog.py` + `root/uiShop.py`. REEMPLAZAR. |
| **Ventana de sistema** | INVENTADO (rehacer) | `system_window.gd` inventado. Original: `uiscript/systemdialog.py` + `root/uiSystem.py`. REEMPLAZAR. |
| **Base de ventanas** | **FIEL** (recreado) | `legacy_board.gd` recrea el Board 9-slice de `root/ui.py`. `legacy_window.gd` (inventado) queda solo para shop/system hasta rehacerlas. |
| Pantalla de carga | **FIEL** (gauge) | `_build_loading_overlay` usa el gauge canónico de `root/introLoading.py` (marco de 24 frames + empty/full). Falta el fondo por clase (`uiloading/*`). |

> Nota honesta: las ventanas modulares (`godot/client/online/ui/windows/*`) y
> `legacy_window.gd` se hicieron sin mirar la source. Se mantienen como puente
> temporal hasta recrear las originales, y luego se retiran.

## Bugs corregidos mirando la source

| Bug | Causa | Fix | Provenance |
| --- | --- | --- | --- |
| Clic derecho no gira cámara | Los `Control` a pantalla completa del HUD tenían `mouse_filter=STOP` y comían el ratón antes de `_unhandled_input` | `full` y `_world_panel` a `MOUSE_FILTER_IGNORE` (commit 8d54308) | Convención Godot; cámara estilo Metin2 (RMB orbita) |
| Puñetazo suena a espada | `play_attack` reproducía siempre el swing de espada | Mitigado: sin arma no suena (8d54308). Fiel: puño=`hand_*.wav`, espada=`w_1h_c_*.wav`, azar, 1×/golpe (en curso) | Puño: `Sound/sound/common/swing/hand_1..4.wav` (via `sound_m/.../warrior/general/attack*.mss`). Espada 1h: `w_1h_c_1..4.wav`. Trigger 1×: `MilesLib/SoundManager.cpp:157-168` (frame exacto). El ítem `.msm` HitSound NO se usa en el cliente. |
| Movimiento lateral trabado / anim mal | Foot-sliding (run a 4.5 m/s vs server 3 m/s) + giro exponencial blando (no gira a mirar la dirección críspamente) | Velocidad server+cliente a 440 u/s ≈4.4 m/s (5df75db); giro a velocidad angular constante 1200°/500°/s (f59c003) | Velocidad: `pc/<clase>/general/run.msa` Accumulation 300u/0.6667s=450 u/s (todas las clases). Giro: `InstanceBase.cpp:17` 1200°/s, fino 500°/s; `InstanceBaseMovement.cpp:135-147`, `PythonPlayerInputKeyboard.cpp:91-130`. Root motion: `ActorInstance.cpp:460-472`. NUNCA strafe. |

## Mecánicas — provenance (ya portadas)

| Mecánica | Provenance |
| --- | --- |
| Stats base por job, MaxHP/MaxSP | `server/src/game/src/constants.cpp` (JobInitialPoints), `char.cpp` ComputePoints |
| Fórmula de combate melee | `battle.cpp` CalcMeleeDamage/CalcAttackRating, `char.cpp` ComputeBattlePoints |
| Niveles/EXP | `char.cpp` PointChange POINT_EXP; tabla exp |
| Contenido de ciudad (regen/boss/stone) | `server/gamefiles/data/map/metin2_map_*`, parser `regen.cpp` |
| Regeneración natural HP/SP fuera de combate | `char.cpp` regen pasivo (POINT_HP/SP), gated por último tick de combate |
| Penalización de EXP al morir | `char.cpp CHARACTER::Dead` (pérdida de EXP por %, acotada al nivel) |
| Piedras Metin invocan oleadas por umbral de HP (50/30/10%) | `char.cpp __StateIdle_Stone` / spawn de mobs al recibir daño |
| Mobs sueltan pila de yang (18-27 perro) | `char_battle.cpp` DropMoney; `mob_proto.txt` gold_min/gold_max (vnum=101) |
| Clic izquierdo sobre mob = seleccionar + atacar | `root/mousemodule.py`, `PythonPlayerInputMouse` (target + attack) |
| Sonidos de acción (subir nivel, daño/muerte PC, comer poción, yang) | `root/game.py:1393` money.wav; `playersettingmodule.py:326` eat_potion; `sound/pc/warrior/voice/damage_*.wav`, `dead_1.wav`; `level_up.mss` |
| Mobs de campo con stats reales (lobo 102/jabalí 108/oso 110/tigre 114) | `server/gamefiles/conf/mob_proto.txt` (columnas LEVEL/ST/DX/HT/DEF/HP/DAMAGE/GOLD/EXP/SIGHT/RANGE); nombres `mob_names_es.txt` |
| Preview de selección reposa en INTRO_WAIT (no en la pose de elegido) | `root/introselect.py` MakeCharacter (SetLoopMotion MOTION_INTRO_WAIT) / StartGame (PushOnceMotion MOTION_INTRO_SELECTED) |
| Enter abre y enfoca el chat | `root/game.py` (Enter escribe / Enter envía) |
| Vender ítems a la tienda (mitad del precio de compra) | `char_item.cpp CHARACTER::SellItem` (valor del ítem; recompra con descuento) |
| Variedad de ítems: pociones roja/azul M/G + materiales de loot | `item_proto.txt` (VALUE0=cura HP, VALUE1=cura SP, columna gold=precio); iconos `icon/icon/item/<vnum>.tga` |
| Cada mob de campo suelta su DROP_ITEM real | `mob_proto.txt` columna DROP_ITEM (lobo→30028, jabalí→30004, oso→30010, tigre→30038) |
| Diario de misiones (Q) — 0.4.1 no tiene diario persistente | `root/uiquest.py` QuestDialog sobre `uiscript/questdialog.py` (board 350x300); reconstrucción fiel anotada |
| Armadura de cuerpo cambia el modelo visible (Monje/León/Escama) | `item_proto.txt` (ARMOR_BODY, VALUE1=defensa); modelos `warrior_nahan/saja/cheongrin` (nombre del set = nombre del modelo) |
| Ventana de habilidades (K) — Skill_Page del characterwindow | `uiscript/characterwindow.py` (24 slots activos + 12 de apoyo, cotas exactas); slots vacíos hasta el sistema de skills |
| 4 clases (Guerrero/Asesino/Sura/Chamán): stats base y HP/SP por clase | `constants.cpp` JobInitialPoints (st/ht/dx/iq + hp_base 600/650/650/700, sp_base 200) |
| Habilidad activa por clase con SP y cooldown reales | `client/.../locale/es/skilltable.txt` (col 8 daño, col 9 coste SP, col 12 cooldown); vnums 1/31/61/91; daño = golpe melee × power_percent (placeholder Alpha) |
| Att grade por clase | `char.cpp:2012-2029` iStatAtk: guerrero/sura `2·ST`, asesino `(4·ST+2·DX)/3`, chamán `(4·ST+2·IQ)/3` (guerrero byte-idéntico) |

## Assets extraídos de la source (GR2 → GLB, bajo generated/, gitignored)

Recetas en `config/character-gr2-*.json` y `config/*-rigid-batch.v1.json`.
Guerrero+pelo (`pc/warrior/warrior_novice.gr2`, `hair/hair_1_1.gr2`), espada
inicial (`item/.../weapon/00010.gr2`), 6 cuerpos-armadura, guerrera femenina
(`pc2/`), 3 clases, mobs de campo (wolf/wild_boar/bear/tiger).

## Hecho (recreación fiel verificada)

- Ventanas del mundo 1:1 sobre `LegacyBoard` (9-slice de `root/ui.py`): inventario
  (176×565, 90 slots + paperdoll 11), personaje (253×361, 4 pestañas), tienda
  (184×328) y sistema (200×258). Base inventada `LegacyWindow` eliminada.
- Pantalla de carga con el gauge canónico de `introloading.py`.
- Iconos de item reales en el inventario (`icon/icon/item/<vnum>.tga`).
- Medidores HP/SP/EXP de la taskbar cableados.
- Guerrero nuevo empieza con la espada inicial (vnum 10).
- Bugs de cámara (RMB), movimiento (velocidad `run.msa` 4.4 m/s + giro 1200°/s sin
  strafe) y sonido de ataque (puño vs espada, 1×/golpe) corregidos desde la source.
- Regeneración natural HP/SP fuera de combate y penalización de EXP al morir.
- Piedras Metin invocan oleadas de mobs al bajar de 50/30/10% de HP.
- Mobs sueltan pila de yang recogible (además del ítem), rango del `mob_proto`.
- Clic izquierdo sobre un mob lo selecciona y ataca (NPCs solo se seleccionan).
- Diez sonidos de acción canónicos cableados a eventos (nivel, daño/muerte,
  comer poción, ganar yang) además de la música y el sonido de ataque.
- Cuatro mobs de campo (lobo/jabalí/oso/tigre) con stats reales del `mob_proto`
  y su malla GLB canónica animada (mismo set `general_*` que el perro).
- Pantalla de selección: el preview reposa en INTRO_WAIT y sólo hace la pose de
  elegido una vez al pulsar Empezar; flechas de slot en cotas canónicas.
- Enter abre y enfoca el chat.
- Vender ítems a la tienda General (mitad del precio de compra), UI extremo a extremo.
- Variedad de ítems (pociones roja/azul M/G con curación real + 4 materiales de loot),
  con iconos reales y cada mob de campo soltando su DROP_ITEM canónico.
- Números de daño flotantes sobre los mobs al golpearlos.
- Sonidos específicos por mob al recibir daño y al morir (lobo/jabalí/oso/tigre
  usan su `monster/<mob>/damage_1.wav` y `dead_1.wav`).
- SP como recurso con consumidor real: una habilidad activa de ataque por clase
  (coste de SP y cooldown reales del skilltable), lanzable con la tecla R o
  pulsándola en la ventana de habilidades (con swing/sonido de feedback).
- TODAS las ventanas del cliente 0.4.1 recreadas 1:1 desde `uiscript`: inventario,
  personaje, tienda, sistema, misiones, habilidades, intercambio, almacén,
  mensajero, grupo, gremio (6 páginas), minimapa y cinturón de quickslots.
- Diario de misiones fiel abrible con Q (muestra la misión inicial y su progreso X/N).
- Armadura de cuerpo equipable que cambia el modelo visible del guerrero (3 sets
  canónicos con defensa real), re-adjuntando pelo y arma.
- Ventana de habilidades fiel abrible con K (rejilla de slots del Skill_Page).
- Cinturón de quickslots funcional (8 huecos, `taskbar.py`): arrastrar un
  consumible del inventario a un hueco y usarlo con clic o teclas 1-9/F1-F4.
- Los jugadores remotos se renderizan con el modelo de su clase (el `world_snapshot`
  ya transporta `class_id`).
- Segunda misión encadenada (adaptación Alpha): tras la de perros, el Guardia
  ofrece cazar lobos; el contrato de quest_flags es genérico para N misiones.
- Las 4 clases canónicas jugables end-to-end: selector de clase en la creación,
  stats/HP/att grade reales por clase (Guerrero byte-idéntico), y el avatar se
  construye con el modelo de su clase (warrior_m/assassin_m/sura_m/shaman_m); el
  guerrero conserva cuerpo y pelo. `class_id` fluye de creación → sesión → estado.

## Pendiente (recreación fiel)

- Ampliar habilidades: árbol completo por clase, subida de nivel de skill, framework
  de affects/buffs (pasivas/apoyo), daño mágico real de sura/chamán, y disparador
  canónico (clic en la ventana de skills / quickslot) además del atajo R.
- Sistemas de backend de las ventanas inertes (comercio entre jugadores, almacén,
  grupo/gremio) y refino de ítems (+0→+9) en el herrero.
- Loop inicial ampliado: más misiones desde los ficheros de quest del source.
