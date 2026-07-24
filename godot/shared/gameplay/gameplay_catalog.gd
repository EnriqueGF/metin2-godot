extends RefCounted

## Small, explicit Alpha 0.1 gameplay catalog.
##
## `source_*` values below are transcribed from the audited 0.4.1 server tree.
## Values named `ALPHA_PLACEHOLDER_*` are temporary tuning, not claims about the
## legacy implementation. Keeping both groups separate prevents placeholder
## balance from silently becoming migration truth.

const CATALOG_VERSION := 1

const CLASS_WARRIOR := "warrior"
const CLASS_ASSASSIN := "assassin"
const CLASS_SURA := "sura"
const CLASS_SHAMAN := "shaman"
# constants.cpp job order (JOB_WARRIOR=0, JOB_ASSASSIN=1, JOB_SURA=2, JOB_SHAMAN=3).
const JOB_WARRIOR := 0
const JOB_ASSASSIN := 1
const JOB_SURA := 2
const JOB_SHAMAN := 3
# Las 4 clases canónicas jugables. El guerrero permanece en la posición 0 para no
# alterar ningún orden dependiente del índice.
const SUPPORTED_CLASSES := [CLASS_WARRIOR, CLASS_ASSASSIN, CLASS_SURA, CLASS_SHAMAN]

const EMPIRE_SHINSOO := 1
const EMPIRE_CHUNJO := 2
const EMPIRE_JINNO := 3

const MOB_WILD_DOG := 101
# Mobs de campo canónicos de nivel bajo próximos al Perro Salvaje (mob_proto.txt).
const MOB_WOLF := 102
const MOB_WILD_BOAR := 108
const MOB_BEAR := 110
const MOB_TIGER := 114
# Poblado adicional determinista del coordinador además del Perro Salvaje. El
# orden es estable (índice → offset de dispersión y entity_id en el coordinador).
const ALPHA_FIELD_MOB_VNUMS := [MOB_WOLF, MOB_WILD_BOAR, MOB_BEAR, MOB_TIGER]
const NPC_GENERAL_STORE := 9003
const NPC_CITY_GUARD := 20354
const NPC_WEAPON_SHOP := 9001
const NPC_ARMOR_SHOP := 9002
const NPC_HOTEL_GRANDFA := 9005
const NPC_HOTEL_GRANDMA := 9006
const NPC_BLACKSMITH := 20016
const NPC_OLDSTER := 20009
const NPC_ALCHEMIST := 20001
const NPC_AUNTIE := 20002

# NPCs de servicio de ciudad: presencia canónica visible; sin tienda/quest
# funcional en Alpha, pero spawneados por sus reglas de contenido reales.
const CITY_SERVICE_NPC_VNUMS := [
	NPC_WEAPON_SHOP,
	NPC_ARMOR_SHOP,
	NPC_HOTEL_GRANDFA,
	NPC_HOTEL_GRANDMA,
	NPC_BLACKSMITH,
	NPC_OLDSTER,
	NPC_ALCHEMIST,
	NPC_AUNTIE,
]

# Patrullas de guardia con lanza por reino (una tanda por City1). Rangos
# canónicos de mob_proto: Shinsoo 20300-20307, Chunjo 20320-20327,
# Jinno 20340-20347.
const CITY_PATROL_NPC_VNUMS := [
	20300, 20301, 20302, 20303, 20304, 20305, 20306, 20307,
	20320, 20321, 20322, 20323, 20324, 20325, 20326, 20327,
	20340, 20341, 20342, 20343, 20344, 20345, 20346, 20347,
]


static func patrol_model_for(vnum: int) -> String:
	if vnum >= 20300 and vnum <= 20307:
		return "sinsu_patrol_spear"
	if vnum >= 20320 and vnum <= 20327:
		return "gangyo_patrol_spear"
	if vnum >= 20340 and vnum <= 20347:
		return "jinno_patrol_spear"
	return ""

const ITEM_SWORD_PLUS_0 := 10
const ITEM_RED_POTION_SMALL := 27001
# Variedad canónica de pociones (item_proto.txt, ITEM_USE/USE_POTION). Las rojas
# curan HP (VALUE0); las azules restauran SP (VALUE1). Tamaños (P)/(M)/(G).
const ITEM_RED_POTION_MEDIUM := 27002
const ITEM_RED_POTION_LARGE := 27003
const ITEM_BLUE_POTION_MEDIUM := 27005
const ITEM_BLUE_POTION_LARGE := 27006
# Materiales de loot de los mobs de campo (item_proto.txt, ITEM_MATERIAL). Son el
# DROP_ITEM real de cada mob (mob_proto.txt columna DROP_ITEM).
const ITEM_WOLF_CLAW := 30028
const ITEM_BOAR_TOOTH := 30004
const ITEM_BEAR_GALL := 30010
const ITEM_TIGER_SKIN := 30038

const EQUIPMENT_WEAPON := "weapon"
const EQUIPMENT_BODY := "body"
const EQUIPMENT_SLOTS := [EQUIPMENT_WEAPON, EQUIPMENT_BODY]

# Armaduras de cuerpo del guerrero (item_proto.txt, ITEM_ARMOR/ARMOR_BODY sin
# ANTI_MUSA). En Metin2 la armadura de cuerpo ES el modelo visible del personaje:
# equiparla intercambia el cuerpo del guerrero por el del set. Se eligen tres sets
# canónicos de nivel bajo-medio cuyo modelo GLB ya está extraído
# (generated/gr2-spike/<set>-character); el nombre del modelo coincide con el set
# coreano del proto, así que el mapeo vnum->modelo es exacto.
const ITEM_ARMOR_MONK := 11200        # 나한갑+0  (Armadura de Monje)   -> warrior_nahan
const ITEM_ARMOR_LION := 11230        # 사자갑+0  (Arm. Placas de León) -> warrior_saja
const ITEM_ARMOR_BLUE_SCALE := 11260  # 청린갑+0  (Armadura Escama Azul) -> warrior_cheongrin

# Cuerpo base del guerrero sin armadura de cuerpo (novato). "warrior" y "warrior_m"
# resuelven al mismo GLB (warrior-character), así que fail-closed vuelve aquí.
const WARRIOR_BASE_BODY_MODEL := "warrior"

# vnum de armadura de cuerpo -> nombre del modelo GLB extraído. "" si el vnum no es
# una armadura de cuerpo con modelo (el llamador cae al cuerpo base del guerrero).
const ARMOR_BODY_MODELS := {
	ITEM_ARMOR_MONK: "warrior_nahan",
	ITEM_ARMOR_LION: "warrior_saja",
	ITEM_ARMOR_BLUE_SCALE: "warrior_cheongrin",
}

# constants.cpp JobInitialPoints[JOB_WARRIOR].
const WARRIOR_STRENGTH := 6
const WARRIOR_VITALITY := 4
const WARRIOR_BASE_MAX_HP := 600
const HP_PER_VITALITY := 40

# conf/mob_proto.txt vnum 101.
const WILD_DOG_LEVEL := 1
const WILD_DOG_ST := 3
const WILD_DOG_DX := 6
const WILD_DOG_HT := 5
const WILD_DOG_DEF := 4
const WILD_DOG_MAX_HP := 126
const WILD_DOG_DAMAGE_MIN := 20
const WILD_DOG_DAMAGE_MAX := 24
const WILD_DOG_SOURCE_ATTACK_RANGE := 175
const WILD_DOG_SOURCE_AGGRESSIVE_SIGHT := 2000
# Rango de yang que suelta al morir (mob_proto.txt vnum=101, columnas
# gold_min/gold_max). Los mobs sueltan una pila de oro además del ítem.
const WILD_DOG_GOLD_MIN := 18
const WILD_DOG_GOLD_MAX := 27

# --- Mobs de campo canónicos añadidos en Alpha -------------------------------
# Todos los valores son columnas REALES de server/conf/mob_proto.txt (auditado).
# Nombres localizados de server/gamefiles/conf/mob_names_es.txt. Cada bloque
# documenta el vnum y la columna del proto (VNUM/LEVEL/ST/DX/HT/DAMAGE_MIN/
# DAMAGE_MAX/MAX_HP/GOLD_MIN/GOLD_MAX/EXP/DEF/AGGRESSIVE_SIGHT/ATTACK_RANGE).
# El DROP_ITEM canónico de cada mob (30028/30004/30010/30038) ya existe en el
# catálogo (ITEMS): cada mob de campo suelta su material real. El resto son
# valores de source verbatim.

# mob_proto.txt vnum=102 (folder=wolf). DROP_ITEM canónico=30028.
const WOLF_LEVEL := 3
const WOLF_ST := 4
const WOLF_DX := 9
const WOLF_HT := 7
const WOLF_DEF := 6
const WOLF_MAX_HP := 162
const WOLF_DAMAGE_MIN := 23
const WOLF_DAMAGE_MAX := 28
const WOLF_SOURCE_ATTACK_RANGE := 175
const WOLF_SOURCE_AGGRESSIVE_SIGHT := 2000
const WOLF_GOLD_MIN := 23
const WOLF_GOLD_MAX := 34
const WOLF_EXP := 39

# mob_proto.txt vnum=108 (folder=wild_boar). DROP_ITEM canónico=30004.
const WILD_BOAR_LEVEL := 7
const WILD_BOAR_ST := 14
const WILD_BOAR_DX := 7
const WILD_BOAR_HT := 10
const WILD_BOAR_DEF := 11
const WILD_BOAR_MAX_HP := 248
const WILD_BOAR_DAMAGE_MIN := 30
const WILD_BOAR_DAMAGE_MAX := 37
const WILD_BOAR_SOURCE_ATTACK_RANGE := 175
const WILD_BOAR_SOURCE_AGGRESSIVE_SIGHT := 2000
const WILD_BOAR_GOLD_MIN := 32
const WILD_BOAR_GOLD_MAX := 49
const WILD_BOAR_EXP := 87

# mob_proto.txt vnum=110 (folder=bear). DROP_ITEM canónico=30010.
const BEAR_LEVEL := 12
const BEAR_ST := 20
const BEAR_DX := 10
const BEAR_HT := 20
const BEAR_DEF := 16
const BEAR_MAX_HP := 381
const BEAR_DAMAGE_MIN := 39
const BEAR_DAMAGE_MAX := 47
const BEAR_SOURCE_ATTACK_RANGE := 175
const BEAR_SOURCE_AGGRESSIVE_SIGHT := 2000
const BEAR_GOLD_MIN := 44
const BEAR_GOLD_MAX := 67
const BEAR_EXP := 147

# mob_proto.txt vnum=114 (folder=tiger). DROP_ITEM canónico=30038. Es el mob más
# fuerte del conjunto (nivel 18): actúa como mini-jefe de campo en Alpha.
const TIGER_LEVEL := 18
const TIGER_ST := 18
const TIGER_DX := 20
const TIGER_HT := 27
const TIGER_DEF := 22
const TIGER_MAX_HP := 585
const TIGER_DAMAGE_MIN := 49
const TIGER_DAMAGE_MAX := 60
const TIGER_SOURCE_ATTACK_RANGE := 175
const TIGER_SOURCE_AGGRESSIVE_SIGHT := 2000
const TIGER_GOLD_MIN := 59
const TIGER_GOLD_MAX := 88
const TIGER_EXP := 365

# Progresión canónica (constants.cpp). EXP_TABLE[n] = EXP para pasar de nivel n
# a n+1; EXP_LOSS_PERCENTS[n] = % de la barra que se pierde al morir fuera de
# ciudad. Fórmulas de puntos: MaxHP = base + HT*40, MaxSP = base + IQ*20.
const MAX_PLAYER_LEVEL := 99
const STAT_POINTS_PER_LEVEL := 3
const STAT_POINT_LEVEL_CAP := 91
const MAX_STAT := 90
const HP_PER_HT := 40
const SP_PER_IQ := 20
# HP/SP por nivel: el original tira Random(36..44)/Random(18..22); el Alpha usa
# el promedio determinista para reproducibilidad.
# HP/SP ganados POR NIVEL: rango aleatorio por clase (JobInitialPoints
# hp_per_lv_begin..end / sp_per_lv_begin..end, constants.cpp; se aplican en el
# LEVEL_STEP 4, char.cpp:3049-3054 Random::get). Guerrero 36-44/18-22,
# asesino/sura/chamán según su fila. Paridad contra progression.json.
const HP_PER_LEVEL_RANGE_BY_CLASS := {
	"warrior": [36, 44], "assassin": [36, 44], "sura": [36, 44], "shaman": [36, 44],
}
const SP_PER_LEVEL_RANGE_BY_CLASS := {
	"warrior": [18, 22], "assassin": [18, 22], "sura": [18, 22], "shaman": [18, 22],
}


# Tirada determinista del rango por nivel: mismo personaje y nivel => mismo HP
# (reproducible y persistible; espeja Random::get(begin, end) del original).
static func hp_gain_for_level(class_id: String, character_id: int, reached_level: int) -> int:
	var bounds: Array = HP_PER_LEVEL_RANGE_BY_CLASS.get(class_id, [36, 44])
	var span := int(bounds[1]) - int(bounds[0]) + 1
	return int(bounds[0]) + (hash("%d:hp:%d" % [character_id, reached_level]) % span + span) % span


static func sp_gain_for_level(class_id: String, character_id: int, reached_level: int) -> int:
	var bounds: Array = SP_PER_LEVEL_RANGE_BY_CLASS.get(class_id, [18, 22])
	var span := int(bounds[1]) - int(bounds[0]) + 1
	return int(bounds[0]) + (hash("%d:sp:%d" % [character_id, reached_level]) % span + span) % span
const WARRIOR_DEXTERITY := 3
const WARRIOR_INTELLIGENCE := 3
const WARRIOR_BASE_MAX_SP := 200

# constants.cpp JobInitialPoints[JOB_ASSASSIN/SURA/SHAMAN]. Verbatim de la source:
# {st, ht(=vitalidad/CON), dx, iq, max_hp_base, max_sp_base}. st=fuerza, ht=vitalidad,
# dx=destreza, iq=inteligencia. El sp_base es 200 para las cuatro clases.
const ASSASSIN_STRENGTH := 4
const ASSASSIN_VITALITY := 3
const ASSASSIN_DEXTERITY := 6
const ASSASSIN_INTELLIGENCE := 3
const ASSASSIN_BASE_MAX_HP := 650
const ASSASSIN_BASE_MAX_SP := 200

const SURA_STRENGTH := 5
const SURA_VITALITY := 3
const SURA_DEXTERITY := 3
const SURA_INTELLIGENCE := 5
const SURA_BASE_MAX_HP := 650
const SURA_BASE_MAX_SP := 200

const SHAMAN_STRENGTH := 3
const SHAMAN_VITALITY := 4
const SHAMAN_DEXTERITY := 3
const SHAMAN_INTELLIGENCE := 6
const SHAMAN_BASE_MAX_HP := 700
const SHAMAN_BASE_MAX_SP := 200

# Puntos iniciales por clase (constants.cpp JobInitialPoints). Los valores del
# guerrero se referencian desde sus consts históricas para garantizar que su
# creación queda byte-idéntica. hp_per_ht=40 y sp_per_iq=20 son comunes.
const CLASS_BASE_STATS := {
	CLASS_WARRIOR: {
		"strength": WARRIOR_STRENGTH,
		"vitality": WARRIOR_VITALITY,
		"dexterity": WARRIOR_DEXTERITY,
		"intelligence": WARRIOR_INTELLIGENCE,
		"base_max_hp": WARRIOR_BASE_MAX_HP,
		"base_max_sp": WARRIOR_BASE_MAX_SP,
	},
	CLASS_ASSASSIN: {
		"strength": ASSASSIN_STRENGTH,
		"vitality": ASSASSIN_VITALITY,
		"dexterity": ASSASSIN_DEXTERITY,
		"intelligence": ASSASSIN_INTELLIGENCE,
		"base_max_hp": ASSASSIN_BASE_MAX_HP,
		"base_max_sp": ASSASSIN_BASE_MAX_SP,
	},
	CLASS_SURA: {
		"strength": SURA_STRENGTH,
		"vitality": SURA_VITALITY,
		"dexterity": SURA_DEXTERITY,
		"intelligence": SURA_INTELLIGENCE,
		"base_max_hp": SURA_BASE_MAX_HP,
		"base_max_sp": SURA_BASE_MAX_SP,
	},
	CLASS_SHAMAN: {
		"strength": SHAMAN_STRENGTH,
		"vitality": SHAMAN_VITALITY,
		"dexterity": SHAMAN_DEXTERITY,
		"intelligence": SHAMAN_INTELLIGENCE,
		"base_max_hp": SHAMAN_BASE_MAX_HP,
		"base_max_sp": SHAMAN_BASE_MAX_SP,
	},
}
# EXP otorgada por entidad. Perro salvaje (vnum 101): valor canónico de
# server/gamefiles/conf/mob_proto.txt columna EXP = 15.
const ALPHA_PLACEHOLDER_WILD_DOG_EXP := 15
const ALPHA_PLACEHOLDER_METIN_STONE_EXP := 600

static var EXP_TABLE := PackedInt64Array([
	0, 300, 800, 1500, 2500, 4300, 7200, 11000, 17000, 24000,
	33000, 43000, 58000, 76000, 100000, 130000, 169000, 219000, 283000, 365000,
	472000, 610000, 705000, 813000, 937000, 1077000, 1237000, 1418000, 1624000, 1857000,
	2122000, 2421000, 2761000, 3145000, 3580000, 4073000, 4632000, 5194000, 5717000, 6264000,
	6837000, 7600000, 8274000, 8990000, 9753000, 10560000, 11410000, 12320000, 13270000, 14280000,
	15340000, 16870000, 18960000, 19980000, 21420000, 22930000, 24530000, 26200000, 27960000, 29800000,
	32780000, 36060000, 39670000, 43640000, 48000000, 52800000, 58080000, 63890000, 70280000, 77310000,
	85040000, 93540000, 102900000, 113200000, 124500000, 137000000, 150700000, 165700000, 236990000, 260650000,
	286780000, 315380000, 346970000, 381680000, 419770000, 461760000, 508040000, 558740000, 614640000, 676130000,
	743730000, 1041222000, 1145344200, 1259878620, 1385866482, 1524453130, 1676898443, 1844588288, 2029047116, 2050000000,
	2150000000, 2210000000, 2250000000, 2280000000, 2310000000, 2330000000, 2350000000, 2370000000, 2390000000, 2400000000,
	# constants.cpp repite 2490000000 en [118] y [119]; verificado por paridad.
	2410000000, 2420000000, 2430000000, 2440000000, 2450000000, 2460000000, 2470000000, 2480000000, 2490000000, 2490000000,
	2500000000,
])
# aiExpLossPercents verbatim (constants.cpp:656): los cortes 4->3, 3->2 y 2->1
# caen en los niveles 28, 45 y 63 (verificado por paridad contra la source).
static var EXP_LOSS_PERCENTS := PackedInt32Array([
	0, 5, 5, 5, 5, 5, 5, 5, 5, 5,
	4, 4, 4, 4, 4, 4, 4, 4, 4, 4,
	4, 4, 4, 4, 4, 4, 4, 4, 3, 3,
	3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
	3, 3, 3, 3, 3, 2, 2, 2, 2, 2,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	2, 2, 2, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1,
])


# % de EXP (y drop) por delta de nivel mob-jugador — aiPercentByDeltaLev verbatim
# (constants.cpp:223-256); índice = clamp((nivel_mob + 15) - nivel_jugador, 0, 30)
# (PERCENT_LVDELTA, constants.h:104-107). Verificado por el test de paridad contra
# generated/gameplay/progression.json.
const PERCENT_BY_DELTA_LEVEL := [
	1, 5, 10, 20, 30, 50, 70, 80, 85, 90,
	92, 94, 96, 98, 100, 100, 105, 110, 115, 120,
	125, 130, 135, 140, 145, 150, 155, 160, 165, 170,
	180,
]


static func percent_by_delta_level(player_level: int, mob_level: int) -> int:
	var index := clampi((mob_level + 15) - player_level, 0, PERCENT_BY_DELTA_LEVEL.size() - 1)
	return int(PERCENT_BY_DELTA_LEVEL[index])


# Probabilidad base de que el mob suelte ORO, por rango (MobRankStats iGoldPercent,
# constants.cpp:24-37): se modula por percent_by_delta_level y se tira 1..100
# (RewardGold, char_battle.cpp:520-548).
const GOLD_PERCENT_BY_RANK := {
	"PAWN": 20, "S_PAWN": 20, "KNIGHT": 25, "S_KNIGHT": 30, "BOSS": 50, "KING": 100,
}


static func gold_drop_percent(rank: String, player_level: int, mob_level: int) -> int:
	var base := int(GOLD_PERCENT_BY_RANK.get(rank, 20))
	return base * percent_by_delta_level(player_level, mob_level) / 100


static func exp_for_level(character_level: int) -> int:
	if character_level < 1 or character_level >= EXP_TABLE.size():
		return 0
	return int(EXP_TABLE[character_level])


static func exp_loss_percent(character_level: int) -> int:
	if character_level < 1 or character_level >= EXP_LOSS_PERCENTS.size():
		return 0
	return int(EXP_LOSS_PERCENTS[character_level])


# Puntos base de una clase soportada (constants.cpp JobInitialPoints). Devuelve un
# diccionario vacío para clases no soportadas: los llamadores validan antes.
static func class_base_stats(class_id: String) -> Dictionary:
	return CLASS_BASE_STATS.get(class_id, {}).duplicate(true)


# MaxHp inicial por clase (600/650/650/700 para guerrero/asesino/sura/chamán).
# Fail-closed: 0 si la clase no existe (los llamadores validan la clase antes).
static func class_base_max_hp(class_id: String) -> int:
	if not CLASS_BASE_STATS.has(class_id):
		return 0
	return int(CLASS_BASE_STATS[class_id]["base_max_hp"])


# MaxHP = base de clase + VIT*hp_per_ht + Σ tirada 36..44 por nivel alcanzado
# (SetRandomHP, char.cpp:5691 / LEVEL_STEP 4 char.cpp:3049-3054). La tirada es
# determinista por (personaje, nivel): reproducible y persistible.
static func max_hp_for(class_id: String, character_level: int, vit: int, character_id: int = 0) -> int:
	var random_hp := 0
	for reached_level in range(2, maxi(1, character_level) + 1):
		random_hp += hp_gain_for_level(class_id, character_id, reached_level)
	return class_base_max_hp(class_id) + vit * HP_PER_HT + random_hp


static func max_sp_for(character_level: int, intelligence: int, character_id: int = 0, class_id: String = "warrior") -> int:
	var random_sp := 0
	for reached_level in range(2, maxi(1, character_level) + 1):
		random_sp += sp_gain_for_level(class_id, character_id, reached_level)
	return WARRIOR_BASE_MAX_SP + intelligence * SP_PER_IQ + random_sp

# Piedras Metin: objetos destructibles estáticos (vnums 8001-8007 de
# mob_proto). No atacan ni se mueven; resisten mucho y sueltan un objeto al
# romperse. HP y drop son adaptaciones Alpha explícitas.
const METIN_STONE_VNUMS := [8001, 8002, 8003, 8004, 8005, 8006, 8007]
const ALPHA_PLACEHOLDER_METIN_STONE_MAX_HP := 3000
# Oleadas de la piedra Metin (char_state.cpp __StateIdle_Stone): al cruzar
# umbrales de HP hacia abajo, invoca un grupo de mobs alrededor. Alpha: en cada
# umbral spawnea METIN_WAVE_MOB_COUNT perros en un radio; el original usa el
# grupo definido en el proto de la piedra.
static var METIN_WAVE_HP_THRESHOLDS := PackedInt32Array([50, 30, 10])
const METIN_WAVE_MOB_COUNT := 3
const METIN_WAVE_SPAWN_RADIUS := 500

# conf/item_proto.txt VALUE0 = curación HP absoluta de USE_POTION (char_item.cpp).
# Rojas: 27001=300 (P), 27002=800 (M), 27003=1200 (G).
const RED_POTION_HEAL_HP := 300
const RED_POTION_MEDIUM_HEAL_HP := 800
const RED_POTION_LARGE_HEAL_HP := 1200
# conf/item_proto.txt VALUE1 = restauración SP absoluta de USE_POTION.
# Azules: 27005=250 (M), 27006=400 (G).
const BLUE_POTION_MEDIUM_HEAL_SP := 250
const BLUE_POTION_LARGE_HEAL_SP := 400

# conf/item_proto.txt vnum 10 (도+0). Daño FÍSICO melee = VALUE3/VALUE4 (13/15).
# OJO: VALUE1/VALUE2 (15/19) es el ataque MÁGICO del arma, NO el melee. El daño
# de un golpe básico usa VALUE3/VALUE4: server battle.cpp:360-361 (Item_GetDamage
# -> GetValue(3)/GetValue(4)) y cliente PythonNetworkStreamPhaseGameActor.cpp:54-58
# (minPower=GetValue(3), maxPower=GetValue(4)). Corregido tras auditar el original.
const SWORD_DAMAGE_MIN := 13
const SWORD_DAMAGE_MAX := 15

# conf/item_proto.txt VALUE1 = defensa física del armadura (방어력). Los +0 no
# llevan refino (VALUE5=0). Nivel requerido (LIMIT_VALUE0/LEVEL): 0 / 26 / 48.
const ARMOR_MONK_DEF := 12        # item_proto.txt vnum=11200 VALUE1
const ARMOR_LION_DEF := 38        # item_proto.txt vnum=11230 VALUE1
const ARMOR_BLUE_SCALE_DEF := 64  # item_proto.txt vnum=11260 VALUE1

# Alpha-only deterministic tuning. These values remain deliberately named and
# documented until the corresponding legacy systems are migrated faithfully.
const ALPHA_PLACEHOLDER_STARTING_GOLD := 500
const ALPHA_PLACEHOLDER_PLAYER_BASE_DAMAGE := 10
# Golpe a puño (sin arma equipada): el original no expone un rango de "arma" para
# la mano desnuda, así que el Alpha usa una tirada pequeña 1..2 como daño de arma
# dentro de la fórmula canónica. Es una elección deliberada, no un valor legacy.
const ALPHA_PLACEHOLDER_FIST_DAMAGE_MIN := 1
const ALPHA_PLACEHOLDER_FIST_DAMAGE_MAX := 2
# Rango melé del jugador: 300 unidades source, el valor canónico (battle.cpp:127,
# battle_melee_attack usa max=300 por defecto para PC).
const ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS := 5
# Distancia máxima del golpe melé (battle_melee_attack, battle.cpp:123-147):
# base 300 (PC vs PC); contra un mob MELEE se amplía a max(300, wAttackRange*1.15).
const PLAYER_MELEE_BASE_DISTANCE := 300
const MOB_ATTACK_RANGE_FACTOR := 1.15
# El mob abandona la persecución cuando la víctima queda a >= 4000 unidades
# (char_state.cpp:1032-1045 "Give up because the target is far away").
const MOB_GIVE_UP_DISTANCE := 4000
# Velocidad base de locomoción del servidor: la motion RUN aporta la velocidad
# real y el fallback canónico es 300 unidades/s (char.cpp:2669-2692
# GetMoveMotionSpeed); sMovingSpeed la modula vía CalculateDuration
# (char.cpp:2694-2697). ALPHA: usamos el fallback 300 para todos los mobs (las
# accum de las motions RUN por mob aún no están extraídas).
const MOB_BASE_MOVE_UNITS_PER_SECOND := 300


# Distancia máxima del golpe melé del jugador contra un mob (battle.cpp:125-147).
static func melee_attack_max_distance(victim_attack_range: int) -> int:
	return maxi(
		PLAYER_MELEE_BASE_DISTANCE,
		int(float(victim_attack_range) * MOB_ATTACK_RANGE_FACTOR)
	)


# Unidades por tick de un mob según su sMovingSpeed (porcentaje, 100 = normal).
static func mob_move_units_per_tick(move_speed: int) -> int:
	var units_per_second := (
		MOB_BASE_MOVE_UNITS_PER_SECOND * 10000
		/ calculate_duration(move_speed, 10000)
	)
	return maxi(1, units_per_second * MS_PER_TICK / 1000)
const ALPHA_PLACEHOLDER_MOB_ATTACK_COOLDOWN_TICKS := 20
# --- Cadencia de ataque canónica (POINT_ATT_SPEED) ---------------------------
# Velocidad de ataque base = 100 para todas las clases PC y para el mob salvo que
# su tabla diga otra cosa (char.cpp:2189/2199). El servidor corre a 20 Hz.
const DEFAULT_ATTACK_SPEED := 100
const MS_PER_TICK := 50
# El mob solo puede volver a golpear tras CalculateDuration(ATT_SPEED, 2000) ms
# (char_state.cpp:1064); base 2000 ms a velocidad 100.
const MOB_ATTACK_BASE_MS := 2000


# Reproduce utils.cpp:119 CalculateDuration(iSpd, iDur): a velocidad 100 devuelve
# iDur; más lento por debajo de 100, más rápido por encima. Determinista.
static func calculate_duration(speed: int, duration_ms: int) -> int:
	var spd := clampi(speed, 1, 250)
	if spd < 100:
		return duration_ms * (200 - spd) / 100
	if spd > 100:
		return duration_ms * 100 / spd
	return duration_ms


# Ticks entre golpes de un mob según su velocidad de ataque (base 2000 ms a 100).
# A velocidad 100 => 2000 ms => 40 ticks (el original; no 20 como el placeholder).
static func mob_attack_interval_ticks(attack_speed: int) -> int:
	return maxi(1, calculate_duration(attack_speed, MOB_ATTACK_BASE_MS) / MS_PER_TICK)


# Cadencia del jugador. En el original la marca la animación (cliente) y el
# servidor solo veta lo groseramente rápido; el port es autoritativo, así que el
# intervalo escala con la velocidad de ataque desde una base de 250 ms (5 ticks a
# velocidad 100, idéntico al valor previo). Cuando afecciones/items suban
# POINT_ATT_SPEED, la cadencia se acorta sola.
const PLAYER_ATTACK_BASE_MS := 250
static func player_attack_interval_ticks(attack_speed: int) -> int:
	return maxi(1, calculate_duration(attack_speed, PLAYER_ATTACK_BASE_MS) / MS_PER_TICK)

# Combo de espada de una mano (onehand_sword/combo_01..04). Por defecto 4 golpes
# (verificado in-game; el nº crece con la habilidad Combo). El servidor cuenta los
# golpes encadenados: si el siguiente ataque llega dentro de COMBO_RESET_TICKS, el
# combo continúa; si no, se reinicia.
#
# EMPUJE: cada golpe empuja al mob una distancia proporcional al ExternalForce REAL de
# su motion .msa (combo_01=8, _02=5, _03=5, _04=17). En 0.4.1 el empuje lo hacía el
# CLIENTE (TEMP_Push) y lo sincronizaba al servidor; nosotros lo hacemos autoritativo
# con el mismo resultado observable (aprobado). El 4º golpe (HittingType GREAT,
# ExternalForce 17) es el gran empuje + DERRIBO (el mob reproduce DAMAGE_FLYING +
# STAND_UP); los golpes 1-3 (GOOD) empujan poco y no derriban. Provenance: .msa
# AttackingData/MotionEventData ExternalForce; client ActorInstanceBattle.cpp:610-621.
const COMBO_DEFAULT_HITS := 4
const COMBO_KNOCKDOWN_HIT := 4
const COMBO_RESET_TICKS := 20
const COMBO_PUSH_FORCE := [0, 8, 5, 5, 17]  # ExternalForce por golpe (índice 1..4)
# Física del empuje (CPhysicsObject::IncreaseExternalForce, PhysicsObject.cpp:53-108):
# v0 = force/masa (masa=1), cada paso resta fricción 0.3 y acumula la velocidad
# restante — distancia total = Σ(v0 - 0.3·i) para i=1..floor(v0/0.3), aplicada con
# ease-out de 2 s. force 5 => 39 u, 8 => 102 u, 17 => 473 u (NO lineal).
const PUSH_FRICTION_PER_STEP := 0.3
# Derribo del finisher (GREAT): en el original es visual (DAMAGE_FLYING + STAND_UP
# del mob, sin estado de servidor); el candado autoritativo dura lo que esas
# motions: stray_dog 32.msa (1.167 s) + 33.msa (1.0 s) ≈ 2.167 s => 43 ticks.
# ALPHA: mismo valor para toda la fauna (las motions por mob no están extraídas;
# el lobo p. ej. suma 3.2 s).
const KNOCKDOWN_TICKS := 43


# Distancia de empuje del golpe de combo nº combo_index (1..N), en unidades
# source, con la cinemática exacta del cliente original. 0 si el golpe no empuja.
static func combo_push_distance(combo_index: int) -> int:
	if combo_index < 1 or combo_index >= COMBO_PUSH_FORCE.size():
		return 0
	return push_distance_for_force(float(COMBO_PUSH_FORCE[combo_index]))


# Integración cerrada de IncreaseExternalForce: N = floor(v0/0.3) pasos, distancia
# = N·v0 - 0.3·N·(N+1)/2 (PhysicsObject.cpp:18-51 Accumulate).
static func push_distance_for_force(force: float) -> int:
	if force <= 0.0:
		return 0
	var steps := int(force / PUSH_FRICTION_PER_STEP)
	return int(steps * force - PUSH_FRICTION_PER_STEP * steps * (steps + 1) / 2.0)

# Avance hacia delante de cada golpe del combo, en unidades source. Es el valor REAL
# |Accumulation.Y| de cada onehand_sword/combo_0*.msa: el personaje da un paso hacia
# el enemigo con cada golpe (el "se desplaza al atacar" fiel del original, que la
# extracción in-place perdió al poner el root a 0). Se aplica hacia el objetivo y se
# acota para no atravesarlo (COMBO_ADVANCE_MIN_GAP).
const COMBO_FORWARD_ADVANCE := [0, 132, 85, 143, 106]  # índice = nº de golpe (1..4)
const COMBO_ADVANCE_MIN_GAP := 125  # no acercarse más que esto al objetivo (unidades source)


# Avance hacia delante del golpe de combo nº combo_index (1..N), en unidades source.
static func combo_forward_advance(combo_index: int) -> int:
	if combo_index < 1 or combo_index >= COMBO_FORWARD_ADVANCE.size():
		return 0
	return int(COMBO_FORWARD_ADVANCE[combo_index])


# Bloqueo de movimiento tras el golpe: en 0.4.1 los motions de ataque son isLock
# (ActorInstanceMotion.cpp:472-548) y el input de dirección se ignora por completo
# hasta que la motion termina (CanMove, ActorInstanceBattle.cpp:70-79; triple guarda
# en PythonPlayerInputKeyboard.cpp:67-70, PythonPlayerInput.cpp:457-459,
# InstanceBaseMovement.cpp:293-305). El servidor recibe el comando ATTACK en el
# HIT-FRAME de la motion, así que el candado autoritativo cubre lo que RESTA de
# motion tras el impacto: (MotionDuration - hit time) del .msa, en ticks (20 Hz).
#   combo_01: (1.000-0.192)s => 16   combo_02: (0.933-0.215)s => 14
#   combo_03: (1.067-0.181)s => 18   combo_04: (1.267-0.659)s => 12
const COMBO_POST_HIT_LOCK_TICKS := [0, 16, 14, 18, 12]  # índice = nº de golpe (1..4)


# Ticks de bloqueo de movimiento que restan tras el hit-frame del golpe combo_index.
# Fail-closed al del primer golpe si el índice queda fuera de la tabla (motions con
# libros de combo aún no extraídas).
static func combo_post_hit_lock_ticks(combo_index: int) -> int:
	if combo_index < 1 or combo_index >= COMBO_POST_HIT_LOCK_TICKS.size():
		return int(COMBO_POST_HIT_LOCK_TICKS[1])
	return int(COMBO_POST_HIT_LOCK_TICKS[combo_index])
# Afecciones del golpe (NormalAttackAffect, battle.cpp:603-618): probabilidad =
# POINT_*_PCT (ENCHANT del proto). STUN 2 s (4 s si PC→mob); SLOW 20 s con
# POINT_MOV_SPEED −30; POISON 31 s (POISON_LENGTH+1, char.h:51) con daño del
# 5% del MaxHP del PC por tick cada 3 s, 10 ticks (poison_event
# char_resist.cpp:44-79; GetPoisonDamageRate=50/1000 para PC, :15-28).
const STUN_TICKS := 40
const STUN_PC_TO_MOB_TICKS := 80
const SLOW_TICKS := 400
const SLOW_MOV_SPEED_DELTA := -30
const POISON_TICKS := 620
const POISON_TICK_INTERVAL_TICKS := 60
const POISON_DAMAGE_PER_MILLE := 50


# Radio de visión del servidor (unidades source): las entidades entran/salen de
# la vista del jugador a VIEW_RANGE con VIEW_BONUS_RANGE de margen
# (config.cpp:103-104). El snapshot solo transporta lo visible y los mobs lejos
# de todo jugador quedan inactivos (equivalente a la activación por sectree).
const VIEW_RANGE := 5000
const VIEW_BONUS_RANGE := 500


# Cadáver del mob: dead_event de 10 s antes de destruir la entidad
# (char_battle.cpp:1438-1460, PASSES_PER_SEC(10); 3 s con reanimador en party,
# 180 s para PC). Mientras dura, el cuerpo es visible pero no actúa ni es objetivo.
const MOB_CORPSE_TICKS := 200
# SpawnMobRange prueba hasta 16 celdas aleatorias del rect del regen antes de
# rendirse (char_manager.cpp:451 `int i = 16;`).
const SPAWN_RANGE_RETRIES := 16
# Los miembros de un grupo brotan en una caja re-anclada ±Random(300,500) unidades
# alrededor del miembro anterior (SpawnGroup, char_manager.cpp:604-607).
const GROUP_MEMBER_OFFSET_MIN := 300
const GROUP_MEMBER_OFFSET_MAX := 500
# Retardo de reaparición para mobs SIN regla de regen (mobs de campo del alpha,
# fixtures de tests). Los que vienen del regen.txt usan sus regen_seconds reales.
const ALPHA_PLACEHOLDER_MOB_RESPAWN_TICKS := 40
const ALPHA_PLACEHOLDER_PLAYER_RESPAWN_TICKS := 30
const ALPHA_PLACEHOLDER_INTERACTION_RANGE := 300
const ALPHA_PLACEHOLDER_TARGET_RANGE := 3000
# Propiedad del drop: 10 s solo para el dueño (SetOwnership default iSec=10,
# item.h:142); despawn del suelo a los 300 s (StartDestroyEvent default iSec=300,
# item.h:132). A 20 Hz: 200 y 6000 ticks.
const DROP_OWNERSHIP_TICKS := 200
const DROP_DESPAWN_TICKS := 6000
# Regeneración natural de HP/SP fuera de combate (char.cpp recovery_event, cada
# 3 s = 60 ticks a 20 Hz). HP += 15 + 5% del MaxHP; SP += 2 + 1% del MaxSP.
# Alpha: solo se exige estar vivo y por debajo del máximo (el gating fino por
# combate/veneno/movimiento del original queda pendiente).
const NATURAL_REGEN_INTERVAL_TICKS := 60
const NATURAL_HP_REGEN_FLAT := 15
const NATURAL_HP_REGEN_PERCENT := 5
const NATURAL_SP_REGEN_FLAT := 2
const NATURAL_SP_REGEN_PERCENT := 1
const ALPHA_PLACEHOLDER_SWORD_SHOP_PRICE := 100
# conf/item_proto.txt columna precio (gold). El precio real de la poción roja
# pequeña (27001) es 32, que coincide con este valor "placeholder" histórico.
const ALPHA_PLACEHOLDER_POTION_SHOP_PRICE := 32
# Precios de tienda REALES de item_proto.txt (columna gold) de las pociones
# nuevas: 27002=96, 27003=160, 27005=288, 27006=480.
const RED_POTION_MEDIUM_SHOP_PRICE := 96
const RED_POTION_LARGE_SHOP_PRICE := 160
const BLUE_POTION_MEDIUM_SHOP_PRICE := 288
const BLUE_POTION_LARGE_SHOP_PRICE := 480
const ALPHA_PLACEHOLDER_INTRO_REWARD_GOLD := 50
const ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS := 1
# main_quest_lv2 (adaptación Alpha encadenada con la lv1): tras completar la lv1,
# el Guardián de la Ciudad ofrece cazar Lobos (vnum 102). Recompensa mixta de oro
# y EXP. Mismo carácter placeholder que la lv1: no reproduce una misión original.
const ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES := 3
const ALPHA_PLACEHOLDER_QUEST2_REWARD_GOLD := 120
const ALPHA_PLACEHOLDER_QUEST2_REWARD_EXP := 150

const MAP_PAIR_BY_EMPIRE := {
	EMPIRE_SHINSOO: [1, 3],
	EMPIRE_CHUNJO: [21, 23],
	EMPIRE_JINNO: [41, 43],
}

const ITEMS := {
	ITEM_SWORD_PLUS_0: {
		"vnum": ITEM_SWORD_PLUS_0,
		"display_name_es": "Espada +0",
		"kind": "equipment",
		"equipment_slot": EQUIPMENT_WEAPON,
		"stackable": false,
		"max_stack": 1,
		"damage_min": SWORD_DAMAGE_MIN,
		"damage_max": SWORD_DAMAGE_MAX,
		"provenance": "server/conf/item_proto.txt:vnum=10 VALUE3/VALUE4 (físico melee)",
		"alpha_placeholder_fields": [],
	},
	# --- Armaduras de cuerpo del guerrero (ITEM_ARMOR/ARMOR_BODY) --------------
	# En Metin2 la armadura de cuerpo ES el modelo visible del personaje. Su
	# `defense` es la VALUE1 real del proto; `equipment_slot="body"` (ya soportado).
	ITEM_ARMOR_MONK: {
		"vnum": ITEM_ARMOR_MONK,
		"display_name_es": "Armadura de Monje",
		"kind": "equipment",
		"equipment_slot": EQUIPMENT_BODY,
		"stackable": false,
		"max_stack": 1,
		"defense": ARMOR_MONK_DEF,
		"provenance": "server/conf/item_proto.txt:vnum=11200",
		"alpha_placeholder_fields": [],
	},
	ITEM_ARMOR_LION: {
		"vnum": ITEM_ARMOR_LION,
		"display_name_es": "Arm. Placas de León",
		"kind": "equipment",
		"equipment_slot": EQUIPMENT_BODY,
		"stackable": false,
		"max_stack": 1,
		"defense": ARMOR_LION_DEF,
		"provenance": "server/conf/item_proto.txt:vnum=11230",
		"alpha_placeholder_fields": [],
	},
	ITEM_ARMOR_BLUE_SCALE: {
		"vnum": ITEM_ARMOR_BLUE_SCALE,
		"display_name_es": "Armadura Escama Azul",
		"kind": "equipment",
		"equipment_slot": EQUIPMENT_BODY,
		"stackable": false,
		"max_stack": 1,
		"defense": ARMOR_BLUE_SCALE_DEF,
		"provenance": "server/conf/item_proto.txt:vnum=11260",
		"alpha_placeholder_fields": [],
	},
	ITEM_RED_POTION_SMALL: {
		"vnum": ITEM_RED_POTION_SMALL,
		"display_name_es": "Poción Roja (P)",
		"kind": "consumable",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"heal_hp": RED_POTION_HEAL_HP,
		"provenance": "server/conf/item_proto.txt:vnum=27001",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_RED_POTION_MEDIUM: {
		"vnum": ITEM_RED_POTION_MEDIUM,
		"display_name_es": "Poción Roja (M)",
		"kind": "consumable",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"heal_hp": RED_POTION_MEDIUM_HEAL_HP,
		"provenance": "server/conf/item_proto.txt:vnum=27002",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_RED_POTION_LARGE: {
		"vnum": ITEM_RED_POTION_LARGE,
		"display_name_es": "Poción Roja (G)",
		"kind": "consumable",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"heal_hp": RED_POTION_LARGE_HEAL_HP,
		"provenance": "server/conf/item_proto.txt:vnum=27003",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_BLUE_POTION_MEDIUM: {
		"vnum": ITEM_BLUE_POTION_MEDIUM,
		"display_name_es": "Poción Azul (M)",
		"kind": "consumable",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"heal_sp": BLUE_POTION_MEDIUM_HEAL_SP,
		"provenance": "server/conf/item_proto.txt:vnum=27005",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_BLUE_POTION_LARGE: {
		"vnum": ITEM_BLUE_POTION_LARGE,
		"display_name_es": "Poción Azul (G)",
		"kind": "consumable",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"heal_sp": BLUE_POTION_LARGE_HEAL_SP,
		"provenance": "server/conf/item_proto.txt:vnum=27006",
		"alpha_placeholder_fields": ["max_stack"],
	},
	# --- Materiales de loot de mobs de campo (ITEM_MATERIAL) ------------------
	# Sin efecto de uso ni equipo: sólo se apilan y venden. Son el DROP_ITEM real
	# de cada mob de campo (mob_proto.txt columna DROP_ITEM).
	ITEM_WOLF_CLAW: {
		"vnum": ITEM_WOLF_CLAW,
		"display_name_es": "Garra de Lobo",
		"kind": "material",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"provenance": "server/conf/item_proto.txt:vnum=30028",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_BOAR_TOOTH: {
		"vnum": ITEM_BOAR_TOOTH,
		"display_name_es": "Diente de Jabalí",
		"kind": "material",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"provenance": "server/conf/item_proto.txt:vnum=30004",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_BEAR_GALL: {
		"vnum": ITEM_BEAR_GALL,
		"display_name_es": "Vesícula de Oso",
		"kind": "material",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"provenance": "server/conf/item_proto.txt:vnum=30010",
		"alpha_placeholder_fields": ["max_stack"],
	},
	ITEM_TIGER_SKIN: {
		"vnum": ITEM_TIGER_SKIN,
		"display_name_es": "Piel de Tigre",
		"kind": "material",
		"equipment_slot": "",
		"stackable": true,
		"max_stack": 200,
		"provenance": "server/conf/item_proto.txt:vnum=30038",
		"alpha_placeholder_fields": ["max_stack"],
	},
}

const MOBS := {
	MOB_WILD_DOG: {
		"vnum": MOB_WILD_DOG,
		"display_name_es": "Perro Salvaje",
		"level": WILD_DOG_LEVEL,
		"st": WILD_DOG_ST,
		"dx": WILD_DOG_DX,
		"ht": WILD_DOG_HT,
		"base_def": WILD_DOG_DEF,
		"max_hp": WILD_DOG_MAX_HP,
		"damage_min": WILD_DOG_DAMAGE_MIN,
		"damage_max": WILD_DOG_DAMAGE_MAX,
		"source_attack_range": WILD_DOG_SOURCE_ATTACK_RANGE,
		"source_aggressive_sight": WILD_DOG_SOURCE_AGGRESSIVE_SIGHT,
		"drop_vnum": ITEM_RED_POTION_SMALL,
		"gold_min": WILD_DOG_GOLD_MIN,
		"gold_max": WILD_DOG_GOLD_MAX,
		"exp_reward": ALPHA_PLACEHOLDER_WILD_DOG_EXP,
		"aggressive": false,
		"no_move": false,
		"aggressive_hp_pct": 0,
		"move_speed": 100,
		"rank": "PAWN",
		"regen_cycle": 6,
		"regen_percent": 7,
		"provenance": "server/conf/mob_proto.txt:vnum=101",
		"alpha_placeholder_fields": [
			"deterministic_drop",
			"aggro_range",
			"leash_range",
			"move_per_tick",
			"attack_cooldown_ticks",
			"respawn_ticks",
		],
	},
	MOB_WOLF: {
		"vnum": MOB_WOLF,
		"display_name_es": "Lobo",
		"level": WOLF_LEVEL,
		"st": WOLF_ST,
		"dx": WOLF_DX,
		"ht": WOLF_HT,
		"base_def": WOLF_DEF,
		"max_hp": WOLF_MAX_HP,
		"damage_min": WOLF_DAMAGE_MIN,
		"damage_max": WOLF_DAMAGE_MAX,
		"source_attack_range": WOLF_SOURCE_ATTACK_RANGE,
		"source_aggressive_sight": WOLF_SOURCE_AGGRESSIVE_SIGHT,
		# DROP_ITEM canónico de mob_proto.txt vnum=102.
		"drop_vnum": ITEM_WOLF_CLAW,
		"gold_min": WOLF_GOLD_MIN,
		"gold_max": WOLF_GOLD_MAX,
		"exp_reward": WOLF_EXP,
		"aggressive": false,
		"no_move": false,
		"aggressive_hp_pct": 25,
		"move_speed": 100,
		"rank": "PAWN",
		"regen_cycle": 6,
		"regen_percent": 7,
		"provenance": "server/conf/mob_proto.txt:vnum=102",
		"alpha_placeholder_fields": [
			"deterministic_drop",
			"aggro_range",
			"leash_range",
			"move_per_tick",
			"attack_cooldown_ticks",
			"respawn_ticks",
		],
	},
	MOB_WILD_BOAR: {
		"vnum": MOB_WILD_BOAR,
		"display_name_es": "Jabalí",
		"level": WILD_BOAR_LEVEL,
		"st": WILD_BOAR_ST,
		"dx": WILD_BOAR_DX,
		"ht": WILD_BOAR_HT,
		"base_def": WILD_BOAR_DEF,
		"max_hp": WILD_BOAR_MAX_HP,
		"damage_min": WILD_BOAR_DAMAGE_MIN,
		"damage_max": WILD_BOAR_DAMAGE_MAX,
		# ENCHANT_CRITICAL de mob_proto.txt (col 39, vnum=108): 5% crudo => 2% real
		# tras el ajuste canónico. Único mob de campo del alpha con crítico.
		"critical_pct": 5,
		"source_attack_range": WILD_BOAR_SOURCE_ATTACK_RANGE,
		"source_aggressive_sight": WILD_BOAR_SOURCE_AGGRESSIVE_SIGHT,
		# DROP_ITEM canónico de mob_proto.txt vnum=108.
		"drop_vnum": ITEM_BOAR_TOOTH,
		"gold_min": WILD_BOAR_GOLD_MIN,
		"gold_max": WILD_BOAR_GOLD_MAX,
		"exp_reward": WILD_BOAR_EXP,
		"aggressive": false,
		"no_move": false,
		"aggressive_hp_pct": 30,
		"move_speed": 100,
		"rank": "PAWN",
		"regen_cycle": 6,
		"regen_percent": 7,
		"provenance": "server/conf/mob_proto.txt:vnum=108",
		"alpha_placeholder_fields": [
			"deterministic_drop",
			"aggro_range",
			"leash_range",
			"move_per_tick",
			"attack_cooldown_ticks",
			"respawn_ticks",
		],
	},
	MOB_BEAR: {
		"vnum": MOB_BEAR,
		"display_name_es": "Oso",
		"level": BEAR_LEVEL,
		"st": BEAR_ST,
		"dx": BEAR_DX,
		"ht": BEAR_HT,
		"base_def": BEAR_DEF,
		"max_hp": BEAR_MAX_HP,
		"damage_min": BEAR_DAMAGE_MIN,
		"damage_max": BEAR_DAMAGE_MAX,
		"source_attack_range": BEAR_SOURCE_ATTACK_RANGE,
		"source_aggressive_sight": BEAR_SOURCE_AGGRESSIVE_SIGHT,
		# DROP_ITEM canónico de mob_proto.txt vnum=110.
		"drop_vnum": ITEM_BEAR_GALL,
		"gold_min": BEAR_GOLD_MIN,
		"gold_max": BEAR_GOLD_MAX,
		"exp_reward": BEAR_EXP,
		"aggressive": false,
		"no_move": false,
		"aggressive_hp_pct": 40,
		"move_speed": 70,
		"rank": "PAWN",
		"regen_cycle": 6,
		"regen_percent": 7,
		"provenance": "server/conf/mob_proto.txt:vnum=110",
		"alpha_placeholder_fields": [
			"deterministic_drop",
			"aggro_range",
			"leash_range",
			"move_per_tick",
			"attack_cooldown_ticks",
			"respawn_ticks",
		],
	},
	MOB_TIGER: {
		"vnum": MOB_TIGER,
		"display_name_es": "Tigre",
		"level": TIGER_LEVEL,
		"st": TIGER_ST,
		"dx": TIGER_DX,
		"ht": TIGER_HT,
		"base_def": TIGER_DEF,
		"max_hp": TIGER_MAX_HP,
		"damage_min": TIGER_DAMAGE_MIN,
		"damage_max": TIGER_DAMAGE_MAX,
		"source_attack_range": TIGER_SOURCE_ATTACK_RANGE,
		"source_aggressive_sight": TIGER_SOURCE_AGGRESSIVE_SIGHT,
		# DROP_ITEM canónico de mob_proto.txt vnum=114.
		"drop_vnum": ITEM_TIGER_SKIN,
		"gold_min": TIGER_GOLD_MIN,
		"gold_max": TIGER_GOLD_MAX,
		"exp_reward": TIGER_EXP,
		"aggressive": false,
		"no_move": false,
		"aggressive_hp_pct": 50,
		"move_speed": 100,
		"rank": "PAWN",
		"regen_cycle": 6,
		"regen_percent": 12,
		"provenance": "server/conf/mob_proto.txt:vnum=114",
		"alpha_placeholder_fields": [
			"deterministic_drop",
			"aggro_range",
			"leash_range",
			"move_per_tick",
			"attack_cooldown_ticks",
			"respawn_ticks",
		],
	},
}

const NPCS := {
	NPC_GENERAL_STORE: {
		"vnum": NPC_GENERAL_STORE,
		"display_name_es": "Tienda General",
		"role": "shop",
		"provenance": "server/conf/mob_proto.txt:vnum=9003",
	},
	NPC_CITY_GUARD: {
		"vnum": NPC_CITY_GUARD,
		"display_name_es": "Guardián de la Ciudad",
		"role": "intro_quest",
		"provenance": "server/conf/mob_proto.txt:vnum=20354",
	},
	NPC_WEAPON_SHOP: {
		"vnum": NPC_WEAPON_SHOP,
		"display_name_es": "Vendedor de Armas",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=9001",
	},
	NPC_ARMOR_SHOP: {
		"vnum": NPC_ARMOR_SHOP,
		"display_name_es": "Vendedor de Armaduras",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=9002",
	},
	NPC_HOTEL_GRANDFA: {
		"vnum": NPC_HOTEL_GRANDFA,
		"display_name_es": "Abuelo del Hotel",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=9005",
	},
	NPC_HOTEL_GRANDMA: {
		"vnum": NPC_HOTEL_GRANDMA,
		"display_name_es": "Abuela del Hotel",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=9006",
	},
	NPC_BLACKSMITH: {
		"vnum": NPC_BLACKSMITH,
		"display_name_es": "Herrero",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=20016",
	},
	NPC_OLDSTER: {
		"vnum": NPC_OLDSTER,
		"display_name_es": "Anciano",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=20009",
	},
	NPC_ALCHEMIST: {
		"vnum": NPC_ALCHEMIST,
		"display_name_es": "Alquimista",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=20001",
	},
	NPC_AUNTIE: {
		"vnum": NPC_AUNTIE,
		"display_name_es": "Tendera",
		"role": "service",
		"provenance": "server/conf/mob_proto.txt:vnum=20002",
	},
}

const GENERAL_STORE_OFFERS := {
	ITEM_SWORD_PLUS_0: ALPHA_PLACEHOLDER_SWORD_SHOP_PRICE,
	ITEM_RED_POTION_SMALL: ALPHA_PLACEHOLDER_POTION_SHOP_PRICE,
	ITEM_RED_POTION_MEDIUM: RED_POTION_MEDIUM_SHOP_PRICE,
	ITEM_RED_POTION_LARGE: RED_POTION_LARGE_SHOP_PRICE,
	ITEM_BLUE_POTION_MEDIUM: BLUE_POTION_MEDIUM_SHOP_PRICE,
	ITEM_BLUE_POTION_LARGE: BLUE_POTION_LARGE_SHOP_PRICE,
}


static func item(vnum: int) -> Dictionary:
	return ITEMS.get(vnum, {}).duplicate(true)


# Nombre del modelo GLB de cuerpo que corresponde a una armadura de cuerpo. Vacío
# ("") si el vnum no es una armadura de cuerpo con modelo; el llamador (el actor)
# cae fail-closed al cuerpo base del guerrero (WARRIOR_BASE_BODY_MODEL).
static func armor_model_for(vnum: int) -> String:
	return String(ARMOR_BODY_MODELS.get(vnum, ""))


# ---- Fauna completa desde la source (generated/gameplay, SIN transcribir) ----
# Overlay runtime cargado de los JSON del conversor (mob-proto.json /
# mob-groups.json). Los mobs de más allá del quinteto hardcodeado (los 1334 del
# mob_proto.txt) y los grupos/group_groups del regen vienen de aquí: datos
# convertidos de la source canónica, nunca valores escritos a mano.
static var _generated_mobs: Dictionary = {}
static var _mob_groups: Dictionary = {}
static var _mob_group_groups: Dictionary = {}


## Carga el mob-proto.json generado como overlay de mob(). Idempotente;
## fail-visible: devuelve {ok, code, mobs}.
static func load_generated_mob_data(path: String) -> Dictionary:
	var parsed := _load_generated_json(path, "mob_proto")
	if not parsed.ok:
		return parsed
	var raw_mobs: Variant = parsed.value.get("mobs")
	if typeof(raw_mobs) != TYPE_DICTIONARY:
		return {"ok": false, "code": "GENERATED_MOBS_MISSING", "mobs": 0}
	var loaded: Dictionary = {}
	for key: Variant in raw_mobs:
		var entry: Variant = raw_mobs[key]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var vnum := int(str(key))
		if vnum <= 0 or typeof(entry.get("level")) == TYPE_NIL:
			continue
		# Mapeo campo a campo del proto convertido a la forma que consumen las
		# fórmulas de combate (mismas claves que las entradas hardcodeadas).
		loaded[vnum] = {
			"vnum": vnum,
			"display_name_es": str(entry.get("name_es", "")),
			"level": int(entry.get("level", 0)),
			"st": int(entry.get("st", 0)),
			"dx": int(entry.get("dx", 0)),
			"ht": int(entry.get("ht", 0)),
			"base_def": int(entry.get("def", 0)),
			"max_hp": maxi(1, int(entry.get("max_hp", 1))),
			"damage_min": int(entry.get("damage_min", 0)),
			"damage_max": int(entry.get("damage_max", 0)),
			"source_attack_range": int(entry.get("attack_range", 0)),
			"source_aggressive_sight": int(entry.get("aggressive_sight", 0)),
			# DROP_ITEM del proto; 0 = sin ítem. El registro del drop es fail-closed
			# a los ítems soportados por el catálogo (el resto: solo yang).
			"drop_vnum": int(entry.get("drop_item", 0)),
			"gold_min": int(entry.get("gold_min", 0)),
			"gold_max": int(entry.get("gold_max", 0)),
			"exp_reward": int(entry.get("exp", 0)),
			"rank": str(entry.get("rank", "PAWN")),
			# Carpeta de modelo del proto (FOLDER): el cliente la usa para resolver
			# el GLB extraído (p.ej. los lobos 103-107 comparten "wolf").
			"model_folder": str(entry.get("folder", "")),
			"regen_cycle": int(entry.get("regen_cycle", 0)),
			"regen_percent": int(entry.get("regen_percent", 0)),
			"attack_speed": int(entry.get("attack_speed", DEFAULT_ATTACK_SPEED)),
			"move_speed": int(entry.get("move_speed", 100)),
			# AI_FLAG AGGR: agrede a la vista; sin él, solo responde al ser atacado
			# (o por AGGRESSIVE_HP_PCT). NOMOVE: no se desplaza (piedras).
			"aggressive": "AGGR" in str(entry.get("ai_flag", "")),
			"no_move": "NOMOVE" in str(entry.get("ai_flag", "")),
			"aggressive_hp_pct": int(entry.get("aggressive_hp_pct", 0)),
			# ENCHANT_* = probabilidad % de aplicar el efecto al golpear
			# (ApplyMobAttribute char_resist.cpp:234-240 → POINT_*_PCT).
			"critical_pct": int(entry.get("enchant_critical", 0)),
			"penetrate_pct": int(entry.get("enchant_penetrate", 0)),
			"stun_pct": int(entry.get("enchant_stun", 0)),
			"slow_pct": int(entry.get("enchant_slow", 0)),
			"poison_pct": int(entry.get("enchant_poison", 0)),
			"provenance": "generated/gameplay/mob-proto.json:vnum=%d" % vnum,
		}
	_generated_mobs = loaded
	return {"ok": true, "code": "OK", "mobs": loaded.size()}


## Carga el mob-groups.json generado (group.txt + group_group.txt convertidos).
static func load_generated_mob_groups(path: String) -> Dictionary:
	var parsed := _load_generated_json(path, "mob_groups")
	if not parsed.ok:
		return parsed
	var raw_groups: Variant = parsed.value.get("groups")
	var raw_group_groups: Variant = parsed.value.get("group_groups")
	if typeof(raw_groups) != TYPE_DICTIONARY or typeof(raw_group_groups) != TYPE_DICTIONARY:
		return {"ok": false, "code": "GENERATED_GROUPS_MISSING", "mobs": 0}
	var groups: Dictionary = {}
	for key: Variant in raw_groups:
		var entry: Dictionary = raw_groups[key]
		var members: Array[int] = []
		for member: Variant in entry.get("members", []):
			members.append(int(member))
		groups[int(str(key))] = {
			"leader": int(entry.get("leader", 0)),
			"members": members,
		}
	var group_groups: Dictionary = {}
	for key: Variant in raw_group_groups:
		var entry: Dictionary = raw_group_groups[key]
		var choices: Array[Dictionary] = []
		for choice: Variant in entry.get("entries", []):
			choices.append({
				"group": int(choice.get("group", 0)),
				"prob": maxi(1, int(choice.get("prob", 1))),
			})
		group_groups[int(str(key))] = choices
	_mob_groups = groups
	_mob_group_groups = group_groups
	return {"ok": true, "code": "OK", "groups": groups.size(), "group_groups": group_groups.size()}


## Carga (una vez) los datos generados desde la ruta convencional del repo
## (generated/gameplay). Fail-visible: sin ellos el mundo no puede materializar
## la fauna canónica y la carga de contenido falla explícitamente.
static func ensure_generated_data_loaded() -> Dictionary:
	if not _generated_mobs.is_empty() and not _mob_groups.is_empty():
		return {"ok": true, "code": "OK"}
	var base := ProjectSettings.globalize_path("res://../generated/gameplay").simplify_path()
	var mobs_result := load_generated_mob_data(base.path_join("mob-proto.json"))
	if not mobs_result.ok:
		return mobs_result
	var groups_result := load_generated_mob_groups(base.path_join("mob-groups.json"))
	if not groups_result.ok:
		return groups_result
	return {"ok": true, "code": "OK"}


static func _load_generated_json(path: String, expected_kind: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "code": "GENERATED_DATA_MISSING", "value": {}}
	var text := FileAccess.get_file_as_string(path)
	var value: Variant = JSON.parse_string(text)
	if typeof(value) != TYPE_DICTIONARY or str(value.get("kind", "")) != expected_kind:
		return {"ok": false, "code": "GENERATED_DATA_INVALID", "value": {}}
	return {"ok": true, "code": "OK", "value": value}


## Composición de un grupo del group.txt: {leader, members: Array[int]}. Vacío si
## el vnum no existe (o los datos generados no están cargados).
static func mob_group(group_vnum: int) -> Dictionary:
	return _mob_groups.get(group_vnum, {}).duplicate(true)


## Candidatos {group, prob} de un group_group. Vacío si no existe.
static func mob_group_group(group_group_vnum: int) -> Array:
	return _mob_group_groups.get(group_group_vnum, []).duplicate(true)


## Elección canónica de CMobGroupGroup::GetMember: al azar ponderado por prob
## acumulativa. `roll` es la tirada externa (determinista en el port). 0 si vacío.
static func mob_group_group_choice(group_group_vnum: int, roll: int) -> int:
	var choices: Array = _mob_group_groups.get(group_group_vnum, [])
	if choices.is_empty():
		return 0
	var total := 0
	for choice: Dictionary in choices:
		total += int(choice.prob)
	var target := roll % maxi(1, total)
	var cumulative := 0
	for choice: Dictionary in choices:
		cumulative += int(choice.prob)
		if target < cumulative:
			return int(choice.group)
	return int(choices[choices.size() - 1].group)


static func mob(vnum: int) -> Dictionary:
	if MOBS.has(vnum):
		return MOBS[vnum].duplicate(true)
	if _generated_mobs.has(vnum):
		return _generated_mobs[vnum].duplicate(true)
	if METIN_STONE_VNUMS.has(vnum):
		return {
			"vnum": vnum,
			"display_name_es": "Piedra Metin",
			# Destructible estático: no ataca (att_grade irrelevante) y no tiene
			# defensa de combate, así que recibe el daño íntegro de la fórmula.
			"level": 0,
			"st": 0,
			"dx": 0,
			"ht": 0,
			"base_def": 0,
			"max_hp": ALPHA_PLACEHOLDER_METIN_STONE_MAX_HP,
			"damage_min": 0,
			"damage_max": 0,
			"source_attack_range": 0,
			"source_aggressive_sight": 0,
			"drop_vnum": ITEM_RED_POTION_SMALL,
			"exp_reward": ALPHA_PLACEHOLDER_METIN_STONE_EXP,
			"provenance": "server/conf/mob_proto.txt:vnum=%d" % vnum,
			"is_metin_stone": true,
			"alpha_placeholder_fields": ["max_hp", "deterministic_drop"],
		}
	return {}


static func npc(vnum: int) -> Dictionary:
	if NPCS.has(vnum):
		return NPCS[vnum].duplicate(true)
	if CITY_PATROL_NPC_VNUMS.has(vnum):
		return {
			"vnum": vnum,
			"display_name_es": "Patrulla de la Ciudad",
			"role": "service",
			"provenance": "server/conf/mob_proto.txt:vnum=%d" % vnum,
		}
	return {}


static func is_supported_item(vnum: int) -> bool:
	return ITEMS.has(vnum)


static func is_supported_mob(vnum: int) -> bool:
	return MOBS.has(vnum) or METIN_STONE_VNUMS.has(vnum) or _generated_mobs.has(vnum)


static func is_metin_stone(vnum: int) -> bool:
	return METIN_STONE_VNUMS.has(vnum)


static func shop_price(npc_vnum: int, item_vnum: int) -> int:
	if npc_vnum != NPC_GENERAL_STORE:
		return -1
	return int(GENERAL_STORE_OFFERS.get(item_vnum, -1))


static func city1_for_empire(empire_id: int) -> int:
	if not MAP_PAIR_BY_EMPIRE.has(empire_id):
		return 0
	return int(MAP_PAIR_BY_EMPIRE[empire_id][0])


static func can_travel(empire_id: int, current_map_id: int, destination_map_id: int) -> bool:
	if not MAP_PAIR_BY_EMPIRE.has(empire_id):
		return false
	var pair: Array = MAP_PAIR_BY_EMPIRE[empire_id]
	return (
		current_map_id in pair
		and destination_map_id in pair
		and current_map_id != destination_map_id
	)


static func warrior_max_hp(vitality: int = WARRIOR_VITALITY) -> int:
	return WARRIOR_BASE_MAX_HP + vitality * HP_PER_VITALITY


# --- Fórmula de combate melee canónica (Metin2 0.4.1) --------------------------
# Reproduce char.cpp (ComputeBattlePoints), battle.cpp (CalcAttackRating,
# CalcMeleeDamage). En Alpha crítico/penetración/bloqueo/esquiva = 0 (no hay
# items que los concedan) y bonos de item/resistencias = 0 (identidad), por lo
# que esas ramas se omiten. Las funciones son puras y deterministas: las tiradas
# de dado (weapon_roll, low_roll) las hace el llamador con su propio RNG sembrado.


# ATT_GRADE por clase (char.cpp:2012-2029, iStatAtk) más 2*nivel. El término
# iStatAtk depende de la clase; el resto de la fórmula de combate no cambia:
#   guerrero y sura: 2*ST
#   asesino:         (4*ST + 2*DX) / 3   (división ENTERA)
#   chamán:          (4*ST + 2*IQ) / 3   (división ENTERA)
static func att_grade(class_id: String, level: int, st: int, dx: int, iq: int) -> int:
	return level * 2 + class_stat_atk(class_id, st, dx, iq)


# iStatAtk (char.cpp). El guerrero/sura y cualquier melee por defecto usan 2*ST;
# el asesino y el chamán tienen su propia rama. Divisiones enteras verbatim.
static func class_stat_atk(class_id: String, st: int, dx: int, iq: int) -> int:
	match class_id:
		CLASS_ASSASSIN:
			return (st * 4 + dx * 2) / 3
		CLASS_SHAMAN:
			return (st * 4 + iq * 2) / 3
		_:
			return st * 2


# Compatibilidad: ATT_GRADE del guerrero. Reimplementado sobre att_grade para que
# devuelva exactamente lo mismo (nivel*2 + 2*ST) y no romper UI/tests existentes.
static func warrior_att_grade(level: int, strength: int) -> int:
	return att_grade(CLASS_WARRIOR, level, strength, 0, 0)


# ATT_GRADE de un mob melee: nivel*2 + ST*2 (misma rama que el guerrero).
static func mob_att_grade(level: int, st: int) -> int:
	return level * 2 + st * 2


# DEF_GRADE del jugador: nivel + int(VIT/1.25) (armadura = 0 en Alpha).
static func player_def_grade(level: int, vitality: int) -> int:
	return level + int(vitality / 1.25)


# DEF_GRADE de un mob: nivel + HT + defensa base (char.cpp mob).
static func mob_def_grade(level: int, ht: int, base_def: int) -> int:
	return level + ht + base_def


# Attack rating (battle.cpp CalcAttackRating): factor float ~0.7..1.0. Usa
# divisiones ENTERAS en ar_src/er_src y, fiel al original, atk_level en ambos
# términos (el "bug" canónico donde la víctima hereda el nivel del atacante).
static func attack_rating(atk_dx: int, atk_level: int, vic_dx: int) -> float:
	var ar_src := mini(90, (atk_dx * 4 + atk_level * 2) / 6)
	var er_src := mini(90, (vic_dx * 4 + atk_level * 2) / 6)
	var far := (float(ar_src) + 210.0) / 300.0
	var fer := (float(er_src * 2 + 5) / float(er_src + 95)) * 3.0 / 10.0
	return far - fer


# Daño melee (battle.cpp CalcMeleeDamage). weapon_roll y low_roll son tiradas ya
# resueltas por el llamador: weapon_roll = Random(min,max) del arma; low_roll =
# Random(1,5) para el clamp mínimo. weapon_refine = value5 (0 para +0 y mobs).
static func compute_melee_damage(
	att_grade: int,
	level: int,
	weapon_roll: int,
	weapon_refine: int,
	attack_rating_value: float,
	def_grade: int,
	low_roll: int
) -> int:
	var atk := att_grade + weapon_roll * 2 - level * 2
	atk = int(atk * attack_rating_value)
	atk += level * 2
	atk += weapon_refine * 2
	var dam := maxi(0, atk - def_grade)
	if dam < 3:
		# Golpe mínimo garantizado: el original tira Random(1,5).
		dam = low_roll
	return dam


# Probabilidad de crítico del ataque melé NORMAL. Provenance: char_battle.cpp:1814-1830
# (rama DAMAGE_TYPE_NORMAL): usa el valor DIRECTO de POINT_CRITICAL_PCT menos
# RESIST_CRITICAL, SIN el ajuste ">=10 ? 5+(x-10)/4 : x/2" — ese ajuste es SOLO para el
# daño de SKILLS (rama :1663-1746). Por eso el jabalí (ENCHANT_CRITICAL=5) tiene 5%
# real en su auto-ataque, no 2%. En un golpe crítico el daño se DOBLA. El PC del alpha
# no tiene crítico (POINT_CRITICAL_PCT=0 sin items/skills). Devuelve 0 si no hay.
static func melee_critical_chance(critical_pct: int, resist_critical: int = 0) -> int:
	return maxi(0, critical_pct - resist_critical)


# --- Fundación de habilidades activas (Alpha 0.1) -----------------------------
# UNA habilidad ACTIVA de ataque por clase: la PRIMERA de cada rama ofensiva
# (menor vnum) del árbol de skills del cliente 0.4.1.
#
# PROVENANCE (importante): a diferencia de lo que asumía el diseño, el
# `skill_proto` SÍ es legible en el árbol: `client/.../locale/es/skilltable.txt`
# (mismo formato que la tabla SQL skill_proto del servidor; parser confirmado en
# client `PythonSkill.cpp`, enum `TABLE_TOKEN_TYPE_*`). De ahí salen valores
# REALES:
#   * POINT_POLY  (col 8)  = fórmula de daño (SPELL).
#   * SP_COST_POLY(col 9)  = coste de SP; se evalúa con k = SkillPower/100.
#   * COOLDOWN    (col 12) = cooldown en segundos (constante a este nivel).
# El `skill_power.txt` del servidor resultó ser una curva GLOBAL nivel->k (idéntica
# para todas las skills; nivel 1 = 5 -> k = 0.05), NO un multiplicador por skill.
# Por eso `sp_cost` y `cooldown_ticks` se toman REALES de skilltable.txt, mientras
# `power_percent` (multiplicador sobre la tirada de daño melee del Alpha) es un
# ALPHA_PLACEHOLDER: el daño real vive en fórmulas SPELL heterogéneas (melee usa
# `atk`, magia usa `iq/mwep`) que el modelo de daño simplificado del Alpha no
# reproduce; se elige >100 (skill = golpe reforzado) informado por cada POINT_POLY.
#
# Nombres display en español de `client/.../locale/es/skilldesc.txt`.
# Vnums/coreano de skilltable.txt. k(nivel 1) = 5/100 = 0.05 (char_skill.cpp:1597).
const SKILL_WARRIOR_TRES_CORTES := 1     # 삼연참 (bType 1, MELEE)
const SKILL_ASSASSIN_EMBOSCADA := 31     # 암습   (bType 2, MELEE)
const SKILL_SURA_GOLPE_DEDO := 61        # 쇄령지 (bType 3, MELEE, PENETRATE)
const SKILL_SHAMAN_TALISMAN := 91        # 비파부 (bType 4, MAGIC, SPLASH)

# SEGUNDA habilidad activa de ataque por clase: la siguiente por vnum en la MISMA
# rama ofensiva de cada clase en skilltable.txt (guerrero espada a una mano 1->2,
# asesino daga 31->32, sura arma 61->62, chamán dragón 91->92). Misma procedencia
# que las primeras: SP y cooldown REALES de skilltable.txt (evaluando el polinomio
# a nivel 1, k=0.05, con el truncamiento (int) del servidor char_skill.cpp:2416/2435
# /2456), `power_percent` como ALPHA_PLACEHOLDER informado por su POINT_POLY.
const SKILL_WARRIOR_GIRO_ESPADA := 2     # 팔방풍우 (bType 1, MELEE)
const SKILL_ASSASSIN_ATAQUE_RAPIDO := 32 # 궁신탄영 (bType 2, MELEE)
const SKILL_SURA_REMOLINO_DRAGON := 62   # 용권파   (bType 3, MELEE, SPLASH)
const SKILL_SHAMAN_DISPARO_DRAGON := 92  # 용파산   (bType 4, MAGIC, ATTACK_FIRE_CONT)

# Tasa de ticks del servidor (20 Hz), igual que la regen natural (60 ticks = 3 s).
# Convierte el cooldown REAL en segundos de skilltable.txt a ticks del dominio.
const SKILL_TICKS_PER_SECOND := 20

const SKILLS := {
	SKILL_WARRIOR_TRES_CORTES: {
		"vnum": SKILL_WARRIOR_TRES_CORTES,
		"display_name_es": "Corte de tres maneras",
		"class_id": CLASS_WARRIOR,
		# REAL: SP_COST_POLY "40+100*k" @ nivel 1 (k=0.05) = 45.
		"sp_cost": 45,
		# REAL: COOLDOWN_POLY = 12 s -> 12 * 20 = 240 ticks.
		"cooldown_ticks": 12 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder: multiplicador sobre la tirada melee. Real POINT_POLY:
		# -(1.1*atk+(0.5*atk+1.5*str)*k) (~1.1*atk, golpe de 3 cortes).
		"power_percent": 150,
		"skill_type": "melee",
		"provenance": "skilltable.txt/skilldesc.txt vnum=1 (삼연참); SP=40+100*k@L1=45; cd=12s; POINT_POLY=-(1.1*atk+(0.5*atk+1.5*str)*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	SKILL_ASSASSIN_EMBOSCADA: {
		"vnum": SKILL_ASSASSIN_EMBOSCADA,
		"display_name_es": "Emboscada",
		"class_id": CLASS_ASSASSIN,
		# REAL: SP_COST_POLY "40+160*k" @ nivel 1 (k=0.05) = 48.
		"sp_cost": 48,
		# REAL: COOLDOWN_POLY = 15 s -> 300 ticks.
		"cooldown_ticks": 15 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY:
		# -(atk+(1.2*atk+number(500,700)+dex*4+str*4)*k) (burst con término plano).
		"power_percent": 140,
		"skill_type": "melee",
		"provenance": "skilltable.txt/skilldesc.txt vnum=31 (암습); SP=40+160*k@L1=48; cd=15s; POINT_POLY=-(atk+(1.2*atk+number(500,700)+dex*4+str*4)*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	SKILL_SURA_GOLPE_DEDO: {
		"vnum": SKILL_SURA_GOLPE_DEDO,
		"display_name_es": "Golpe de dedo",
		"class_id": CLASS_SURA,
		# REAL: SP_COST_POLY "30+140*k" @ nivel 1 (k=0.05) = 37.
		"sp_cost": 37,
		# REAL: COOLDOWN_POLY = 10 s -> 200 ticks.
		"cooldown_ticks": 10 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY:
		# -(atk+2*lv+iq*2+(2*atk+str*4+iq*14)*k) (flag PENETRATE en el original).
		"power_percent": 135,
		"skill_type": "melee",
		"provenance": "skilltable.txt/skilldesc.txt vnum=61 (쇄령지); SP=30+140*k@L1=37; cd=10s; POINT_POLY=-(atk+2*lv+iq*2+(2*atk+str*4+iq*14)*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	SKILL_SHAMAN_TALISMAN: {
		"vnum": SKILL_SHAMAN_TALISMAN,
		"display_name_es": "Talismán Volador",
		"class_id": CLASS_SHAMAN,
		# REAL: SP_COST_POLY "30+160*k" @ nivel 1 (k=0.05) = 38.
		"sp_cost": 38,
		# REAL: COOLDOWN_POLY = 7 s -> 140 ticks.
		"cooldown_ticks": 7 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY (mágica, sin `atk`; aproximada sobre la
		# tirada melee del Alpha): -(70+4*lv+(20*iq+5*mwep+50)*ar*k).
		"power_percent": 160,
		"skill_type": "magic",
		"provenance": "skilltable.txt/skilldesc.txt vnum=91 (비파부); SP=30+160*k@L1=38; cd=7s; POINT_POLY=-(70+4*lv+(20*iq+5*mwep+50)*ar*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	# --- SEGUNDAS habilidades activas de ataque por clase ---------------------
	SKILL_WARRIOR_GIRO_ESPADA: {
		"vnum": SKILL_WARRIOR_GIRO_ESPADA,
		"display_name_es": "Giro de espada",
		"class_id": CLASS_WARRIOR,
		# REAL: SP_COST_POLY "50+130*k" @ L1 (k=0.05) = 56.5 -> (int) 56.
		"sp_cost": 56,
		# REAL: COOLDOWN_POLY = 15 s -> 15 * 20 = 300 ticks.
		"cooldown_ticks": 15 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY: -(3*atk+(0.8*atk+str*5+dex*3+con)*k)
		# (base 3*atk, golpe pesado giratorio; pega más que el 1.1*atk de la 1ª).
		"power_percent": 180,
		"skill_type": "melee",
		"provenance": "skilltable.txt/skilldesc.txt vnum=2 (팔방풍우); SP=50+130*k@L1=56.5->56; cd=15s; POINT_POLY=-(3*atk+(0.8*atk+str*5+dex*3+con)*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	SKILL_ASSASSIN_ATAQUE_RAPIDO: {
		"vnum": SKILL_ASSASSIN_ATAQUE_RAPIDO,
		"display_name_es": "Ataque rápido",
		"class_id": CLASS_ASSASSIN,
		# REAL: SP_COST_POLY "40+160*k" @ L1 (k=0.05) = 48.
		"sp_cost": 48,
		# REAL: COOLDOWN_POLY = 20 s -> 20 * 20 = 400 ticks.
		"cooldown_ticks": 20 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY:
		# -(atk+(1.6*atk+number(200,300)+dex*7+str*7)*k) (embestida de mayor escalado).
		"power_percent": 155,
		"skill_type": "melee",
		"provenance": "skilltable.txt/skilldesc.txt vnum=32 (궁신탄영); SP=40+160*k@L1=48; cd=20s; POINT_POLY=-(atk+(1.6*atk+number(200,300)+dex*7+str*7)*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	SKILL_SURA_REMOLINO_DRAGON: {
		"vnum": SKILL_SURA_REMOLINO_DRAGON,
		"display_name_es": "Remolino de Dragón",
		"class_id": CLASS_SURA,
		# REAL: SP_COST_POLY "50+150*k" @ L1 (k=0.05) = 57.5 -> (int) 57.
		"sp_cost": 57,
		# REAL: COOLDOWN_POLY = 15 s -> 15 * 20 = 300 ticks.
		"cooldown_ticks": 15 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY:
		# -(1.1*atk+2*lv+iq*2+(1.5*atk+str+iq*12)*k) (flags SPLASH/IGNORE_TARGET_RATING).
		"power_percent": 145,
		"skill_type": "melee",
		"provenance": "skilltable.txt/skilldesc.txt vnum=62 (용권파); SP=50+150*k@L1=57.5->57; cd=15s; POINT_POLY=-(1.1*atk+2*lv+iq*2+(1.5*atk+str+iq*12)*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
	SKILL_SHAMAN_DISPARO_DRAGON: {
		"vnum": SKILL_SHAMAN_DISPARO_DRAGON,
		"display_name_es": "Disparo del Dragón",
		"class_id": CLASS_SHAMAN,
		# REAL: SP_COST_POLY "50+160*k" @ L1 (k=0.05) = 58.
		"sp_cost": 58,
		# REAL: COOLDOWN_POLY = 8 s -> 8 * 20 = 160 ticks.
		"cooldown_ticks": 8 * SKILL_TICKS_PER_SECOND,
		# alpha_placeholder. Real POINT_POLY (mágica, sin `atk`; aproximada sobre la
		# tirada melee del Alpha): -(60+5*lv+(18*iq+6*mwep+120)*ar*k) (fuego continuo).
		"power_percent": 165,
		"skill_type": "magic",
		"provenance": "skilltable.txt/skilldesc.txt vnum=92 (용파산); SP=50+160*k@L1=58; cd=8s; POINT_POLY=-(60+5*lv+(18*iq+6*mwep+120)*ar*k)",
		"alpha_placeholder_fields": ["power_percent"],
	},
}


static func skill(vnum: int) -> Dictionary:
	return SKILLS.get(vnum, {}).duplicate(true)


# TODAS las habilidades activas de ataque de una clase soportada, ordenadas por
# vnum ascendente (la primera de la rama ofensiva primero). Devuelve [] para clases
# sin skills registradas (fail-closed). El orden por vnum es estable y determinista.
static func class_active_skills(class_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for vnum in SKILLS:
		if String(SKILLS[vnum].class_id) == class_id:
			result.append(SKILLS[vnum].duplicate(true))
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.vnum) < int(b.vnum)
	)
	return result


# PRIMERA habilidad activa de ataque de una clase soportada (la de menor vnum de su
# rama ofensiva). Devuelve {} para clases sin skill registrada (fail-closed). Se
# mantiene por compatibilidad con lo ya cableado (atajo R, request_use_active_skill).
static func class_active_skill(class_id: String) -> Dictionary:
	var skills := class_active_skills(class_id)
	if skills.is_empty():
		return {}
	return skills[0]


static func is_supported_skill(vnum: int) -> bool:
	return SKILLS.has(vnum)
