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
| **Inventario** | **INVENTADO (rehacer)** | El port usa `inventory_window.gd` (rejilla 4×4 inventada). El original es `uiscript/inventorywindow.py` + `root/uiInventory.py` (45×2=90 + cinturón). REEMPLAZAR. |
| **Ventana de personaje** | **INVENTADO (rehacer)** | `character_window.gd` inventado. Original: `root/uiCharacter.py`. REEMPLAZAR. |
| **Ventana de tienda** | **INVENTADO (rehacer)** | `shop_window.gd` inventado. Original: `root/uiShop.py`. REEMPLAZAR. |
| **Ventana de sistema** | **INVENTADO (rehacer)** | `system_window.gd` inventado. Original: menú ESC `root/game.py`/`uiSystem`. REEMPLAZAR. |
| **Base de ventanas** | **INVENTADO (rehacer)** | `legacy_window.gd` es una base propia. El original usa las clases de `root/ui.py` (Window/Board/Bar/Button/…). REEMPLAZAR por recreación de esas clases. |
| Pantalla de carga | Parcial (funcional, no fiel al arte) | Original: `root/introLoading.py` + `uiscript/loadingwindow.py` (fondo por clase + gauge). Recrear. |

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

## Assets extraídos de la source (GR2 → GLB, bajo generated/, gitignored)

Recetas en `config/character-gr2-*.json` y `config/*-rigid-batch.v1.json`.
Guerrero+pelo (`pc/warrior/warrior_novice.gr2`, `hair/hair_1_1.gr2`), espada
inicial (`item/.../weapon/00010.gr2`), 6 cuerpos-armadura, guerrera femenina
(`pc2/`), 3 clases, mobs de campo (wolf/wild_boar/bear/tiger).

## Pendiente (recreación fiel)

- Reemplazar TODAS las ventanas inventadas por la recreación de `uiscript`+`root`.
- Movimiento/animación por root motion `.msa` (velocidad real, sin foot-sliding).
- Sonido de ataque por arma (puño vs espada) una vez por golpe.
- Loop inicial: equipo/ítems de inicio, misiones iniciales, matar mobs — desde
  la source (input_login/quest cuando estén disponibles).
