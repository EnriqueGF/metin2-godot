extends RefCounted

## Small, explicit Alpha 0.1 gameplay catalog.
##
## `source_*` values below are transcribed from the audited 0.4.1 server tree.
## Values named `ALPHA_PLACEHOLDER_*` are temporary tuning, not claims about the
## legacy implementation. Keeping both groups separate prevents placeholder
## balance from silently becoming migration truth.

const CATALOG_VERSION := 1

const CLASS_WARRIOR := "warrior"
const JOB_WARRIOR := 0

const EMPIRE_SHINSOO := 1
const EMPIRE_CHUNJO := 2
const EMPIRE_JINNO := 3

const MOB_WILD_DOG := 101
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

const EQUIPMENT_WEAPON := "weapon"
const EQUIPMENT_BODY := "body"
const EQUIPMENT_SLOTS := [EQUIPMENT_WEAPON, EQUIPMENT_BODY]

# constants.cpp JobInitialPoints[JOB_WARRIOR].
const WARRIOR_STRENGTH := 6
const WARRIOR_VITALITY := 4
const WARRIOR_BASE_MAX_HP := 600
const HP_PER_VITALITY := 40

# conf/mob_proto.txt vnum 101.
const WILD_DOG_MAX_HP := 126
const WILD_DOG_DAMAGE_MIN := 20
const WILD_DOG_DAMAGE_MAX := 24
const WILD_DOG_SOURCE_ATTACK_RANGE := 175
const WILD_DOG_SOURCE_AGGRESSIVE_SIGHT := 2000

# Piedras Metin: objetos destructibles estáticos (vnums 8001-8007 de
# mob_proto). No atacan ni se mueven; resisten mucho y sueltan un objeto al
# romperse. HP y drop son adaptaciones Alpha explícitas.
const METIN_STONE_VNUMS := [8001, 8002, 8003, 8004, 8005, 8006, 8007]
const ALPHA_PLACEHOLDER_METIN_STONE_MAX_HP := 3000

# conf/item_proto.txt vnum 27001 VALUE0.
const RED_POTION_HEAL_HP := 300

# conf/item_proto.txt vnum 10 VALUE1/VALUE2.
const SWORD_DAMAGE_MIN := 15
const SWORD_DAMAGE_MAX := 19

# Alpha-only deterministic tuning. These values remain deliberately named and
# documented until the corresponding legacy systems are migrated faithfully.
const ALPHA_PLACEHOLDER_STARTING_GOLD := 500
const ALPHA_PLACEHOLDER_PLAYER_BASE_DAMAGE := 10
const ALPHA_PLACEHOLDER_PLAYER_ATTACK_RANGE := 250
const ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS := 5
const ALPHA_PLACEHOLDER_MOB_AGGRO_RANGE := 800
const ALPHA_PLACEHOLDER_MOB_LEASH_RANGE := 2400
const ALPHA_PLACEHOLDER_MOB_MOVE_PER_TICK := 35
const ALPHA_PLACEHOLDER_MOB_ATTACK_COOLDOWN_TICKS := 20
const ALPHA_PLACEHOLDER_MOB_RESPAWN_TICKS := 40
const ALPHA_PLACEHOLDER_PLAYER_RESPAWN_TICKS := 30
const ALPHA_PLACEHOLDER_INTERACTION_RANGE := 300
const ALPHA_PLACEHOLDER_TARGET_RANGE := 3000
const ALPHA_PLACEHOLDER_DROP_OWNERSHIP_TICKS := 1200
const ALPHA_PLACEHOLDER_SWORD_SHOP_PRICE := 100
const ALPHA_PLACEHOLDER_POTION_SHOP_PRICE := 32
const ALPHA_PLACEHOLDER_INTRO_REWARD_GOLD := 50
const ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS := 1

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
		"provenance": "server/conf/item_proto.txt:vnum=10",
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
}

const MOBS := {
	MOB_WILD_DOG: {
		"vnum": MOB_WILD_DOG,
		"display_name_es": "Perro Salvaje",
		"max_hp": WILD_DOG_MAX_HP,
		"damage_min": WILD_DOG_DAMAGE_MIN,
		"damage_max": WILD_DOG_DAMAGE_MAX,
		"source_attack_range": WILD_DOG_SOURCE_ATTACK_RANGE,
		"source_aggressive_sight": WILD_DOG_SOURCE_AGGRESSIVE_SIGHT,
		"drop_vnum": ITEM_RED_POTION_SMALL,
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
}


static func item(vnum: int) -> Dictionary:
	return ITEMS.get(vnum, {}).duplicate(true)


static func mob(vnum: int) -> Dictionary:
	if MOBS.has(vnum):
		return MOBS[vnum].duplicate(true)
	if METIN_STONE_VNUMS.has(vnum):
		return {
			"vnum": vnum,
			"display_name_es": "Piedra Metin",
			"max_hp": ALPHA_PLACEHOLDER_METIN_STONE_MAX_HP,
			"damage_min": 0,
			"damage_max": 0,
			"source_attack_range": 0,
			"source_aggressive_sight": 0,
			"drop_vnum": ITEM_RED_POTION_SMALL,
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
	return MOBS.has(vnum) or METIN_STONE_VNUMS.has(vnum)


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
