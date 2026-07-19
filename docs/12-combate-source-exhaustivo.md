# Combate Metin2 0.4.1 — spec exhaustivo desde la source (para replicar 1:1)

> Síntesis de la ingeniería inversa completa del combate del cliente y el servidor
> 0.4.1, con provenance `archivo:línea`. Es la **referencia autoritativa** contra la
> que se implementa el combate del port. Rutas relativas a `source/{client,server}-0.4.1/`.
> Estado de la implementación al final (checklist).

## 0. Modelo general (quién decide qué)

- **El golpe se resuelve por COLISIÓN en el cliente**, no por objetivo preseleccionado.
  Clickar un mob solo **orienta** al personaje hacia él; el impacto lo decide la
  colisión de la esfera del arma durante el swing. Multi-víctima (hasta 16).
  (`client GameLib/ActorInstanceCollisionDetection.cpp:333`, `ActorInstanceBattle.cpp:413`)
- El ataque melee del PC es **SIEMPRE la máquina de combos** (`InputComboAttack`), salvo
  polimorfizado. (`client UserInterface/InstanceBaseBattle.cpp:376-387`)
- El **servidor** es single-target: el paquete `TPacketCGAttack{bType, dwVID}` lleva el VID
  de la víctima que el cliente eligió por colisión; el servidor valida y aplica el daño.
  (`server input_main.cpp:1349-1439`)
- **El servidor NO empuja a la víctima** (no hay knockback posicional autoritativo). El
  retroceso es 100% cliente (`TEMP_Push`, magnitud = `ExternalForce` de la motion), que
  sincroniza la nueva posición al servidor. (`server battle.cpp`/`char_battle.cpp` sin
  SetPosition por golpe; `client PythonPlayerEventHandler.cpp:171-191`)
  → **Decisión del port (aprobada): lo hacemos server-autoritativo, con el mismo resultado
    observable** (empuje ∝ `ExternalForce`, dirección desde el atacante).

## 1. Cliente — input, colisión, combo

### 1.1 Input
- Tecla de ataque sostenida re-dispara `NEW_Attack()` **cada frame** (`m_isAtkKey`).
  (`client PythonPlayerInputKeyboard.cpp:6`, `PythonPlayerInputMouse.cpp:385`)
- Dirección del golpe = encaramiento (teclas + cámara) o hacia el mob clickeado (solo
  orienta). (`InstanceBaseBattle.cpp:355-404`, `PythonPlayerInput.cpp:551`)

### 1.2 Detección por colisión (por frame, durante `[AttackStartTime, AttackEndTime]`)
- `AttackProcess` itera TODAS las instancias atacables; para cada una prueba la esfera del
  arma (radio 20, muestras `HitPosition` del `.msa` escaladas por `ReachScale`, rotadas y
  trasladadas al mundo) contra las esferas defensoras de la víctima (cilindro-Z barrido).
  (`ActorInstanceCollisionDetection.cpp:333-470`)
- Multi-víctima: NORMAL/COMBO hasta 16; anti-doble-golpe por `THitData` (en COMBO cada
  motion nuevo re-permite golpear). (`:366-377, 421-470`)

### 1.3 Frame de impacto → `__ProcessDataAttackSuccess` (`ActorInstanceBattle.cpp:605`)
En el frame de la colisión: hit spark en la víctima, `Shake(100)` a la víctima, motion de
daño de la víctima según `HittingType`, empuje si `ExternalForce>0`, y `OnHit` →
`SendAttackPacket(bType=0, dwVID)`. (`PythonPlayerEventHandler.cpp:135-168`)

### 1.4 Máquina de combo (`ActorInstanceBattle.cpp:156-314`)
Con `e = GetAttackingElapsedTime()` (escalado por velocidad de ataque):
- 1er golpe: `__RunNextCombo()` inmediato.
- `e > InputLimitTime` → descarta (tarde). `e > DirectInputTime` → encadena ya.
  `e > PreInputTime` → buffer (`m_isPreInput`), dispara al pasar DirectInputTime.
- Combo = `ComboIndexVector[MAKE_COMBO_KEY(mode, comboType)]`; `comboType∈{0,1,2}` lo fija
  la habilidad "Combo" (vnum 122). Reset al volver a WAIT.
- **Movimiento durante el swing**: `isLock()`=true (NORMAL/COMBO_ATTACK). En el original el
  PC **se mueve LENTO** durante el ataque (confirmado por el usuario), no bloqueo total.

### 1.5 Velocidad de ataque
`SetAttackSpeed(uAtkSpd/100)`; base 100 ⇒ **ratio 1.0** (motion a velocidad natural). Todos
los tiempos del `.msa` escalan por `1/ratio`. (`InstanceBaseMovement.cpp:6-13`,
`ActorInstance.cpp:159`, `ActorInstanceMotion.cpp:385-392`)

## 2. Datos de las motions de combo (onehand_sword, base=velocidad 100)

`bin/pack/PC/ymir work/pc/warrior/onehand_sword/*.msa`. Forward = **−Y**.

| Motion | Dur (s) | Pre / Direct / Limit | Impacto (AtkStart) | Hitting | ExternalForce | Accum |Y| |
|---|---|---|---|---|---|---|
| combo_01 | 1.000 | 0.167 / 0.533 / 0.603 | 0.192 | GOOD | 8 | 132 |
| combo_02 | 0.933 | 0.100 / 0.543 / 0.637 | 0.215 | GOOD | 5 | 85 |
| combo_03 | 1.067 | 0.085 / 0.418 / 0.665 | 0.181 | GOOD | 5 | 143 |
| combo_04 | 1.267 | (finisher, no encadena) | **0.659** (Event) | **GREAT** (derribo) | **17** | 106 |

- combo_04 golpea vía `MotionEventData Event01 SPECIAL_ATTACKING` (StartingTime 0.659,
  esfera radio 100 a −120, Hitting GREAT, ExternalForce 17) + `Event00 SCREEN_WAVING`
  (Power 300, Range 200) a 0.630. Es el **finisher que derriba**.
- El desplazamiento del swing = **root motion del `.gr2`** (`__AccumulationMovement`,
  `ActorInstance.cpp:460`, exento en WAIT). El campo `.msa Accumulation` es el total del
  clip (metadato) y equivale a ese desplazamiento → se usa como distancia de avance.

## 3. Servidor — procesamiento y afecciones

- `CInputMain::Attack` → `CHARACTER::Attack(victim, type)` → `battle_melee_attack` →
  `battle_hit` → `CalcMeleeDamage` → `victim->Damage(atk, dam, DAMAGE_TYPE_NORMAL)`.
  (`input_main.cpp:1349`, `char_battle.cpp:179`, `battle.cpp:105,620`)
- Rango melé PC = **300** unidades (o `max(300, mob_range*1.15)`). (`battle.cpp:127-138`)
- Anti-speedhack: intervalo mínimo `GET_ATTACK_SPEED = ani_speed*100/(240 + POINT_ATT_SPEED
  + riding)`, daga `/2`. (`battle.cpp:677-701`)
- **Sin knockback posicional server-side.** `AFF_STUN` (congela 2 s PvP / 4 s PC→mob) solo
  si `POINT_STUN_PCT>0` (items → 0 en alpha). Derribo de muerte = `INSTANT_FLAG_STUN`
  (anim de caer, 3 s → muerte). (`battle.cpp:603-618`, `char_battle.cpp:363-400`)
- Flags de daño (`TPacketGCDamageInfo.flag`): NORMAL=1, POISON=2, DODGE=4, BLOCK=8,
  PENETRATE=16, CRITICAL=32. (`char_battle.cpp:1644-1649`)

## 4. Fórmula de daño melé (1:1)

`CalcMeleeDamage` (`battle.cpp:364-535`), sin items ni party, PC→mob:
```
weaponRoll = Random(Wmin, Wmax) * 2                 # battle.cpp:430
iAtk = ((ATT_GRADE + weaponRoll - 2·LV) * fAR) + 2·LV + weapon.value5·2
iDam = max(0, iAtk - DEF_GRADE)
iDam = (iDam < 3) ? Random(1,5) : iDam              # CalcBattleDamage; LVDELTA COMENTADO
```
- `ATT_GRADE = 2·LV + iStatAtk (+ items)`; iStatAtk: guerrero/sura `2·ST`, asesino
  `(4·ST+2·DX)/3`, chamán `(4·ST+2·IQ)/3` `[÷int]`. (`char.cpp:2009-2058`)
- `DEF_GRADE(PC) = LEV + (int)(HT/1.25) + armadura`. (`char.cpp:2062`)
- `fAR = CalcAttackRating` (`battle.cpp:206`): `iARSrc=min(90,(4·atkDX+2·atkLV)/6)`;
  `fAR=(iARSrc+210)/300`; `fER=((iERSrc*2+5)/(iERSrc+95))*0.3` con `iERSrc` usando
  **el nivel del ATACANTE** (bug canónico línea 212). `return fAR-fER`.
- `CalcAttBonus` = identidad sin items (PC→mob). (`battle.cpp:228`)
- Mob: `ATT_GRADE=2·LV+2·ST`, `DEF_GRADE=LEV+HT+wDef`. (`char.cpp:2105-2107`)

### Crítico / penetración / bloqueo (ataque melé NORMAL, `char_battle.cpp:1750-1864`)
- **Crítico NORMAL = valor DIRECTO** `POINT_CRITICAL_PCT − RESIST_CRITICAL` (SIN el ajuste
  `>=10 ? 5+(x-10)/4 : x/2`; ese ajuste es SOLO para skills). En crítico `dam *= 2`.
  → el jabalí (ENCHANT_CRITICAL=5) tiene **5% real**, no 2%.
- **Penetración NORMAL** = `POINT_PENETRATE_PCT − resist` directo; suma la defensa de vuelta
  (ignora defensa). Base 0 sin items.
- **BLOCK** anula el melé (`POINT_BLOCK`); **DODGE** esquiva ranged (`POINT_DODGE`). Ambos
  solo de items → 0 en alpha. **DX no da dodge/block en 0.4.1.**

## 5. Feedback / juice (cliente)

- **Hit spark** `blow_1_low.mse`: **naranja aditivo `RGB(1.0, 0.517, 0.286)`**, 8 partículas,
  vida 0.18 s, flash ~60 ms, sobre la **víctima** al pecho (z≈111), orientado atacante→víctima.
- **Estela del arma** `CWeaponTrace`: **cian `RGB(0.3, 0.8, 1.0)`**, vida 0.18 s, muestreo
  0.003 s, alpha exterior `clamp((1−t)²/2.5 − 0.1, 0, 1)`, interior 0; activa toda la motion
  de ataque (armas ≠ campana/abanico/arco).
- **Números de daño**: 1 por frame; suben en arco (v 43→13), escala 0.1→0.45, vida 0.5 s;
  color por DDS (objetivo=claro/amarillo, propio=rojo, veneno=verde). **El crítico NO tiene
  visual propio** (solo el número).
- **Sonido — DOS por golpe**: (a) **whoosh del swing** = evento de sonido de la motion
  (`w_1h_c_*.wav` a ~0.36 s base para attack; los combos referencian su wav); (b) **clash de
  impacto** = `hit_sword_2.wav` adjunto al hit spark (suena al aparecer el spark en la
  víctima). Modelo de tiempo: `frame = t·60`.
- **Temblor de la víctima** `Shake(100)`: 100 ms, ±10 u aleatorio, en **cada** golpe.
- **Reacción de la víctima**: `HittingType GOOD` → `NAME_DAMAGE` (flinch); `GREAT` →
  `NAME_DAMAGE_FLYING` + `STAND_UP` (derribo).
- **Sin sangre**; **sin screen-shake de cámara** en el melé básico (solo skills / finisher
  combo_04 que sí trae SCREEN_WAVING).

## 6. Checklist de implementación del port (contra este spec)

| # | Mecánica | Estado objetivo |
|---|---|---|
| C1 | Golpe por colisión / a lo que hay delante (no target) — auto-target del mob de delante en el frame de impacto | pendiente |
| C2 | Movimiento LENTO durante el ataque (no lock duro, no libre) + avance del combo (Accumulation) | pendiente |
| C3 | Sonido/daño en el frame de impacto real por motion (0.19/0.21/0.18/0.52) — whoosh + clash | pendiente |
| C4 | Empuje server-autoritativo ∝ ExternalForce (8/5/5/17), dir desde atacante; combo_04 = derribo (GREAT) | pendiente (revertir stun inventado) |
| C5 | Crítico melé DIRECTO (jabalí 5%) — corregir `melee_critical_chance` | pendiente |
| C6 | Rango de ataque = 300 | pendiente |
| C7 | Hit spark NARANJA sobre la víctima | pendiente |
| C8 | Estela CIAN `(0.3,0.8,1.0)` | pendiente |
| C9 | Temblor de la víctima 100 ms en cada golpe | pendiente |
| C10 | Reacción de la víctima: `general_damage` (flinch) / flying en el finisher | pendiente |
| ✓ | Velocidad base 1.0×; ventanas de combo por-motion; combo 4 golpes | hecho |
| ✓ | Fórmula core `CalcMeleeDamage` + attack rating + DEF_GRADE + CalcBattleDamage | hecho |
| — | Nº de combos por nivel de la skill Combo | PARCIAL (Python de registro del PC ausente del árbol; 4 por defecto verificado in-game) |
