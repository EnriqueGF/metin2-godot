extends SceneTree

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const AuthoritativeGameplay = preload("res://server/gameplay/authoritative_gameplay.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run_all()
	if _failures.is_empty():
		print("METIN2_GAMEPLAY_DOMAIN_TESTS_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("GAMEPLAY_TEST_FAILURE: %s" % failure)
	print("METIN2_GAMEPLAY_DOMAIN_TESTS_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(1)


func _run_all() -> void:
	_test_protocol_trust_boundary()
	_test_character_state_bounds()
	_test_attack_range_and_all_kingdom_travel()
	_test_metin_stone_is_destructible()
	_test_experience_and_level_progression()
	_test_v1_schema_migration()
	_test_all_classes_creation_and_att_grade()
	_test_real_combat_formula()
	_test_natural_regen()
	_test_death_exp_penalty()
	_test_metin_stone_waves()
	_test_mob_drops_gold()
	_test_shop_sell()
	_test_item_variety_and_field_drops()
	_test_body_armor_equipment()
	_test_main_quest_lv2_chain()
	_test_class_active_skills()
	_test_attack_speed_cadence()
	_test_combo_knockback()
	_test_combo_advance()
	_test_air_swing_and_move_lock()
	_test_mob_regen_cycle()
	_test_attack_affects_and_level_gains()
	_test_safe_zone_no_damage()
	_test_melee_critical()
	_test_full_authoritative_traversal()


func _test_attack_speed_cadence() -> void:
	# Fórmula canónica utils.cpp:119 CalculateDuration(spd, dur): 100 = normal,
	# <100 más lento, >100 más rápido.
	_check_equal(GameplayCatalog.calculate_duration(100, 2000), 2000, "cadencia a velocidad 100 = base")
	_check_equal(GameplayCatalog.calculate_duration(50, 2000), 3000, "velocidad 50 alarga a 3000 ms")
	_check_equal(GameplayCatalog.calculate_duration(150, 2000), 1333, "velocidad 150 acorta a 1333 ms")
	# El intervalo de golpe del mob a velocidad 100 = 2000 ms = 40 ticks (canónico),
	# no los 20 ticks del placeholder anterior.
	_check_equal(GameplayCatalog.mob_attack_interval_ticks(100), 40, "cadencia de mob a vel. 100 = 40 ticks (2 s)")
	# El mob espacia sus golpes según ese intervalo.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(1801, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "cadence-test hero joins")
	var dog_position: Vector2i = hero.position + Vector2i(60, 0)
	_check(world.spawn_mob(180_101, GameplayCatalog.MOB_WILD_DOG, 1, dog_position).ok, "cadence-test dog spawns")
	_check_equal(int(world.mobs[180_101].attack_speed), 100, "el mob arranca con velocidad de ataque base 100")
	# El perro es PASIVO (AI_FLAG sin AGGR): solo pelea al ser dañado. El fixture
	# fija la víctima directamente (equivale al aggro por daño de char_battle.cpp:2227).
	world.mobs[180_101].target_character_id = hero.character_id
	# Tras el primer golpe, el siguiente next_attack_tick queda ~40 ticks por delante.
	var hp_before: int = hero.hp
	var safety := 0
	while hero.hp == hp_before and safety < 200:
		world.advance_ticks(1)
		safety += 1
	_check(hero.hp < hp_before, "el perro golpea al héroe (agro)")
	_check(int(world.mobs[180_101].next_attack_tick) - world.tick >= 30, "el siguiente golpe del mob se espacia ~40 ticks")


func _test_body_armor_equipment() -> void:
	# Las armaduras de cuerpo del guerrero (ARMOR_BODY) son ítems de equipo del slot
	# "body" con defensa real. Además cambian el modelo visible (la armadura ES el
	# cuerpo), así que cada vnum mapea a un modelo de cuerpo extraído.
	var armors := {
		GameplayCatalog.ITEM_ARMOR_MONK: {
			"def": GameplayCatalog.ARMOR_MONK_DEF, "model": "warrior_nahan"
		},
		GameplayCatalog.ITEM_ARMOR_LION: {
			"def": GameplayCatalog.ARMOR_LION_DEF, "model": "warrior_saja"
		},
		GameplayCatalog.ITEM_ARMOR_BLUE_SCALE: {
			"def": GameplayCatalog.ARMOR_BLUE_SCALE_DEF, "model": "warrior_cheongrin"
		},
	}
	for vnum in armors:
		var definition: Dictionary = GameplayCatalog.item(int(vnum))
		_check(not definition.is_empty(), "la armadura %d resuelve en el catálogo" % int(vnum))
		_check_equal(String(definition.get("kind", "")), "equipment", "la armadura %d es equipo" % int(vnum))
		_check_equal(
			String(definition.get("equipment_slot", "")),
			GameplayCatalog.EQUIPMENT_BODY,
			"la armadura %d ocupa el slot body" % int(vnum)
		)
		_check(int(definition.get("defense", 0)) > 0, "la armadura %d tiene defensa > 0" % int(vnum))
		_check_equal(
			int(definition.get("defense", 0)),
			int(armors[vnum].def),
			"la armadura %d lleva su defensa de source" % int(vnum)
		)
		_check_equal(
			GameplayCatalog.armor_model_for(int(vnum)),
			String(armors[vnum].model),
			"la armadura %d mapea a su modelo de cuerpo" % int(vnum)
		)
	# Fail-closed: un vnum que no es armadura de cuerpo no mapea a modelo.
	_check_equal(GameplayCatalog.armor_model_for(0), "", "sin armadura no hay modelo de cuerpo")
	_check_equal(
		GameplayCatalog.armor_model_for(GameplayCatalog.ITEM_SWORD_PLUS_0),
		"",
		"un arma no mapea a modelo de cuerpo"
	)

	# Cableado real: la armadura se equipa del inventario al slot body y sobrevive
	# el round-trip de persistencia como cualquier equipo.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(1701, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "armor-test warrior joins")
	var armor: Dictionary = hero.add_item(GameplayCatalog.ITEM_ARMOR_MONK, 1)
	_check(armor.ok, "hero receives a body armor")
	_check(
		hero.move_inventory_item_to_equipment(
			armor.slot, GameplayCatalog.EQUIPMENT_BODY
		).ok,
		"hero equips the body armor"
	)
	_check_equal(
		int(hero.equipment.body.vnum),
		GameplayCatalog.ITEM_ARMOR_MONK,
		"body slot holds the equipped armor"
	)
	var record: Dictionary = hero.to_persisted_dict()
	var restored := GameplayCharacterState.from_persisted_dict(record)
	_check(restored.ok, "body armor state serializes under schema v1")
	_check_equal(
		int(restored.value.equipment.body.vnum),
		GameplayCatalog.ITEM_ARMOR_MONK,
		"equipped body armor survives persistence round-trip"
	)


func _test_item_variety_and_field_drops() -> void:
	# Variedad de ítems canónicos: pociones roja (M/G) y azul (M/G) más los
	# materiales de loot de los mobs de campo. Se comprueba que cada vnum resuelve
	# en el catálogo con valores reales (>0), que la tienda ofrece las pociones
	# nuevas a su precio real y que cada mob de campo suelta su DROP_ITEM real.

	# 1) Las pociones de HP nuevas resuelven y curan (item_proto VALUE0).
	for potion in [
		{"vnum": GameplayCatalog.ITEM_RED_POTION_MEDIUM, "heal": GameplayCatalog.RED_POTION_MEDIUM_HEAL_HP},
		{"vnum": GameplayCatalog.ITEM_RED_POTION_LARGE, "heal": GameplayCatalog.RED_POTION_LARGE_HEAL_HP},
	]:
		var definition: Dictionary = GameplayCatalog.item(int(potion.vnum))
		_check(not definition.is_empty(), "poción de HP %d resuelve en el catálogo" % int(potion.vnum))
		_check_equal(String(definition.get("kind", "")), "consumable", "poción de HP %d es consumible" % int(potion.vnum))
		_check(int(definition.get("heal_hp", 0)) > 0, "poción de HP %d cura HP > 0" % int(potion.vnum))
		_check_equal(int(definition.get("heal_hp", 0)), int(potion.heal), "poción de HP %d cura su valor de source" % int(potion.vnum))
		_check(int(definition.get("max_stack", 0)) > 0, "poción de HP %d tiene max_stack positivo" % int(potion.vnum))

	# 2) Las pociones de SP nuevas resuelven y restauran SP (item_proto VALUE1).
	for potion in [
		{"vnum": GameplayCatalog.ITEM_BLUE_POTION_MEDIUM, "heal": GameplayCatalog.BLUE_POTION_MEDIUM_HEAL_SP},
		{"vnum": GameplayCatalog.ITEM_BLUE_POTION_LARGE, "heal": GameplayCatalog.BLUE_POTION_LARGE_HEAL_SP},
	]:
		var definition: Dictionary = GameplayCatalog.item(int(potion.vnum))
		_check(not definition.is_empty(), "poción de SP %d resuelve en el catálogo" % int(potion.vnum))
		_check_equal(String(definition.get("kind", "")), "consumable", "poción de SP %d es consumible" % int(potion.vnum))
		_check(int(definition.get("heal_sp", 0)) > 0, "poción de SP %d restaura SP > 0" % int(potion.vnum))
		_check_equal(int(definition.get("heal_sp", 0)), int(potion.heal), "poción de SP %d restaura su valor de source" % int(potion.vnum))

	# 3) La tienda general ofrece cada poción nueva a su precio real (>0).
	for offer in [
		GameplayCatalog.ITEM_RED_POTION_MEDIUM,
		GameplayCatalog.ITEM_RED_POTION_LARGE,
		GameplayCatalog.ITEM_BLUE_POTION_MEDIUM,
		GameplayCatalog.ITEM_BLUE_POTION_LARGE,
	]:
		var price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, int(offer))
		_check(price > 0, "la tienda ofrece la poción %d a un precio positivo" % int(offer))

	# 4) Cada mob de campo suelta su DROP_ITEM real y ese material existe.
	var field_drops := {
		GameplayCatalog.MOB_WOLF: GameplayCatalog.ITEM_WOLF_CLAW,
		GameplayCatalog.MOB_WILD_BOAR: GameplayCatalog.ITEM_BOAR_TOOTH,
		GameplayCatalog.MOB_BEAR: GameplayCatalog.ITEM_BEAR_GALL,
		GameplayCatalog.MOB_TIGER: GameplayCatalog.ITEM_TIGER_SKIN,
	}
	for mob_vnum in field_drops:
		var expected_drop: int = int(field_drops[mob_vnum])
		var mob_definition: Dictionary = GameplayCatalog.mob(int(mob_vnum))
		_check_equal(int(mob_definition.get("drop_vnum", 0)), expected_drop, "el mob %d suelta su DROP_ITEM real" % int(mob_vnum))
		var material: Dictionary = GameplayCatalog.item(expected_drop)
		_check(not material.is_empty(), "el material de drop %d existe en el catálogo" % expected_drop)
		_check_equal(String(material.get("kind", "")), "material", "el drop %d es un material" % expected_drop)
		_check(int(material.get("max_stack", 0)) > 0, "el material %d tiene max_stack positivo" % expected_drop)
	# El Perro Salvaje conserva su drop Alpha (mob_proto DROP_ITEM=0).
	_check_equal(
		int(GameplayCatalog.mob(GameplayCatalog.MOB_WILD_DOG).get("drop_vnum", 0)),
		GameplayCatalog.ITEM_RED_POTION_SMALL,
		"el Perro Salvaje conserva su drop Alpha"
	)

	# 5) Cableado real: usar una poción de SP restaura SP y consume una unidad.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(1601, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "item-variety warrior joins")
	var blue: Dictionary = hero.add_item(GameplayCatalog.ITEM_BLUE_POTION_MEDIUM, 2)
	_check(blue.ok, "hero receives blue potions")
	hero.sp = 0
	var sp_before: int = hero.sp
	var use_blue := world.process_command(_command(
		GameplayProtocolV1.USE_ITEM, hero.character_id, 1, {"inventory_slot": blue.slot}
	))
	_check(use_blue.ok, "using a blue potion succeeds")
	_check(hero.sp > sp_before, "blue potion restores real SP")
	_check_equal(hero.sp, mini(hero.max_sp, sp_before + GameplayCatalog.BLUE_POTION_MEDIUM_HEAL_SP), "blue potion restores its SP value")
	_check_equal(hero.count_item(GameplayCatalog.ITEM_BLUE_POTION_MEDIUM), 1, "using a blue potion consumes exactly one")

	# 6) Cableado real: una poción roja mediana cura HP con su valor de source.
	var red: Dictionary = hero.add_item(GameplayCatalog.ITEM_RED_POTION_MEDIUM, 1)
	_check(red.ok, "hero receives a medium red potion")
	hero.hp = 1
	var hp_before: int = hero.hp
	var use_red := world.process_command(_command(
		GameplayProtocolV1.USE_ITEM, hero.character_id, 2, {"inventory_slot": red.slot}
	))
	_check(use_red.ok, "using a medium red potion succeeds")
	_check_equal(hero.hp, mini(hero.max_hp, hp_before + GameplayCatalog.RED_POTION_MEDIUM_HEAL_HP), "medium red potion heals its HP value")
	_check_equal(hero.count_item(GameplayCatalog.ITEM_RED_POTION_MEDIUM), 0, "using the red potion consumes it")

	# 7) Un material no es usable (fail-closed): no cura ni se consume.
	var claw: Dictionary = hero.add_item(GameplayCatalog.ITEM_WOLF_CLAW, 1)
	_check(claw.ok, "hero receives a loot material")
	var use_material := world.process_command(_command(
		GameplayProtocolV1.USE_ITEM, hero.character_id, 3, {"inventory_slot": claw.slot}
	))
	_check_equal(use_material.code, "ITEM_NOT_USABLE", "a loot material cannot be used as a consumable")
	_check_equal(hero.count_item(GameplayCatalog.ITEM_WOLF_CLAW), 1, "a rejected use never consumes the material")


func _test_metin_stone_waves() -> void:
	# Al cruzar un umbral de HP hacia abajo, la piedra Metin invoca una oleada de
	# mobs (char_state.cpp __StateIdle_Stone).
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(970, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "wave-test warrior joins")
	var stone_vnum: int = GameplayCatalog.METIN_STONE_VNUMS[0]
	var stone_position: Vector2i = hero.position + Vector2i(100, 0)
	_check(world.spawn_mob(100_009_100, stone_vnum, 1, stone_position).ok, "wave-test stone spawns")
	var mobs_before: int = world.mobs.size()
	# Deja la piedra justo por debajo del primer umbral (50%).
	world.mobs[100_009_100].hp = world.mobs[100_009_100].max_hp / 2 - 1
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, 1, {"target_entity_id": 100_009_100}
	)).ok, "wave-test stone is selectable")
	world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, 2, {"target_entity_id": 100_009_100}))
	_check(world.mobs.size() > mobs_before, "crossing 50% HP invokes a mob wave")
	_check_equal(
		int(world.mobs[100_009_100].wave_count_triggered), 1,
		"exactly one wave threshold triggers"
	)


func _test_death_exp_penalty() -> void:
	# Morir resta EXP (char_battle.cpp DeathPenalty): un % (por nivel) de la EXP
	# del siguiente nivel. Nivel 1 no penaliza; nivel 2+ sí.
	var world := AuthoritativeGameplay.new()
	var victim = GameplayCharacterState.create_warrior(960, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(victim).ok, "death-penalty warrior joins")
	victim.grant_experience(GameplayCatalog.exp_for_level(1))
	_check_equal(victim.level, 2, "victim reaches level 2")
	victim.experience = GameplayCatalog.exp_for_level(2) - 1
	var exp_before: int = victim.experience
	var expected_loss: int = (
		GameplayCatalog.exp_for_level(2) * GameplayCatalog.exp_loss_percent(2) / 100
	)
	_check(expected_loss > 0, "level 2 has a non-zero death penalty")
	world._damage_player(victim, victim.hp, 12345)
	_check(victim.is_dead, "victim dies from lethal damage")
	_check_equal(victim.experience, exp_before - expected_loss, "death subtracts the EXP penalty")


func _test_natural_regen() -> void:
	# HP/SP se regeneran fuera de combate cada 3 s (60 ticks), como recovery_event.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(950, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "regen-test warrior joins")
	hero.hp = 100
	hero.sp = 10
	var hp_before: int = hero.hp
	var sp_before: int = hero.sp
	# Antes del intervalo no hay regen.
	world.advance_ticks(GameplayCatalog.NATURAL_REGEN_INTERVAL_TICKS - 1)
	_check_equal(hero.hp, hp_before, "no regen before the interval")
	# Al cruzar el intervalo, HP y SP suben (sin pasarse del máximo).
	world.advance_ticks(1)
	_check(hero.hp > hp_before, "HP regenerates on the interval tick")
	_check(hero.sp > sp_before, "SP regenerates on the interval tick")
	_check(hero.hp <= hero.max_hp and hero.sp <= hero.max_sp, "regen never exceeds the maximum")
	# Un jugador muerto (sin respawn inminente) no regenera.
	hero.hp = 0
	hero.is_dead = true
	hero.respawn_at_tick = world.tick + 1_000_000
	world.advance_ticks(GameplayCatalog.NATURAL_REGEN_INTERVAL_TICKS)
	_check_equal(hero.hp, 0, "a dead player does not regenerate")


func _test_v1_schema_migration() -> void:
	# Un personaje guardado con el esquema v1 (sin EXP/DX/IQ/puntos/SP) debe
	# migrar y cargar bajo el esquema actual sin perder su estado. Reproduce el
	# fallo real de entrar al mundo con un save previo a la progresión.
	var state = GameplayCharacterState.create_warrior(910, GameplayCatalog.EMPIRE_SHINSOO)
	var v1_record: Dictionary = state.to_persisted_dict()
	for new_field in ["experience", "dexterity", "intelligence", "stat_points", "max_sp", "sp"]:
		v1_record.erase(new_field)
	# El save v1 sólo conoce la lv1: se eliminan los flags de la lv2 encadenada para
	# comprobar que la migración los rellena con defaults (0/0/false).
	for lv2_field in ["main_quest_lv2.stage", "main_quest_lv2.wolves", "main_quest_lv2.completed"]:
		v1_record["quest_flags"].erase(lv2_field)
	v1_record["schema_version"] = 1
	var migrated := GameplayCharacterState.from_persisted_dict(v1_record)
	_check(migrated.ok, "legacy v1 character migrates and loads")
	var restored: Variant = migrated.value
	_check_equal(
		restored.quest_flags["main_quest_lv2.stage"], 0, "migrated save backfills lv2 stage default"
	)
	_check_equal(
		restored.quest_flags["main_quest_lv2.wolves"], 0, "migrated save backfills lv2 counter default"
	)
	_check_equal(
		restored.quest_flags["main_quest_lv2.completed"],
		false,
		"migrated save backfills lv2 completed default"
	)
	_check_equal(restored.experience, 0, "migrated v1 character starts with no experience")
	_check_equal(
		restored.dexterity,
		GameplayCatalog.WARRIOR_DEXTERITY,
		"migrated v1 character gets base dexterity"
	)
	_check_equal(
		restored.intelligence,
		GameplayCatalog.WARRIOR_INTELLIGENCE,
		"migrated v1 character gets base intelligence"
	)
	_check_equal(restored.stat_points, 0, "migrated v1 character has no unspent stat points")
	_check_equal(
		restored.max_sp,
		GameplayCatalog.max_sp_for(1, GameplayCatalog.WARRIOR_INTELLIGENCE),
		"migrated v1 character gets derived max SP"
	)
	_check_equal(restored.sp, restored.max_sp, "migrated v1 character starts with full SP")
	_check_equal(restored.max_hp, state.max_hp, "migration preserves persisted HP")
	_check_equal(
		int(restored.to_persisted_dict().schema_version),
		GameplayCharacterState.SCHEMA_VERSION,
		"migrated character re-persists under current schema"
	)


func _test_experience_and_level_progression() -> void:
	var hero = GameplayCharacterState.create_warrior(801, GameplayCatalog.EMPIRE_SHINSOO)
	_check_equal(hero.level, 1, "new warrior starts at level 1")
	_check_equal(hero.experience, 0, "new warrior starts with no experience")
	_check_equal(hero.stat_points, 0, "new warrior starts with no unspent stat points")
	var base_max_hp: int = hero.max_hp

	# Un pelín menos de lo necesario para nivel 2 no sube de nivel.
	var need_l1: int = GameplayCatalog.exp_for_level(1)
	var partial: Dictionary = hero.grant_experience(need_l1 - 1)
	_check_equal(int(partial.levels_gained), 0, "sub-threshold experience does not level up")
	_check_equal(hero.experience, need_l1 - 1, "sub-threshold experience accumulates")

	# El resto cruza a nivel 2: +3 puntos, HP máximo recalculado, HP relleno.
	var ding: Dictionary = hero.grant_experience(1)
	_check_equal(int(ding.levels_gained), 1, "crossing the threshold gains exactly one level")
	_check_equal(hero.level, 2, "level advances to 2")
	_check_equal(
		hero.stat_points,
		GameplayCatalog.STAT_POINTS_PER_LEVEL,
		"a level grants three distributable stat points"
	)
	_check(hero.max_hp > base_max_hp, "level up raises max HP")
	_check_equal(hero.hp, hero.max_hp, "level up refills HP")

	# Repartir un punto en vitalidad sube el stat y el HP máximo.
	var hp_before: int = hero.max_hp
	var vit_before: int = hero.vitality
	var spend: Dictionary = hero.distribute_stat("vitality")
	_check(spend.ok, "spending a stat point on vitality succeeds")
	_check_equal(hero.vitality, vit_before + 1, "vitality increases by one")
	_check_equal(
		hero.stat_points,
		GameplayCatalog.STAT_POINTS_PER_LEVEL - 1,
		"spending consumes one stat point"
	)
	_check_equal(hero.max_hp, hp_before + GameplayCatalog.HP_PER_HT, "vitality raises max HP by 40")

	# Sin puntos disponibles, gastar de más se rechaza.
	hero.stat_points = 0
	var denied: Dictionary = hero.distribute_stat("strength")
	_check(not denied.ok, "spending with no points is rejected")
	_check_equal(denied.code, "NO_STAT_POINTS", "the rejection is explicit")

	# Un golpe letal a un mob concede su EXP al asesino.
	var world := AuthoritativeGameplay.new()
	var slayer = GameplayCharacterState.create_warrior(802, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(slayer).ok, "exp-test warrior joins")
	# Con la fórmula real un puño nivel 1 apenas hace daño al perro; el guerrero
	# arranca YA con la espada equipada (create_warrior) para matarlo en un número
	# acotado de golpes.
	_check(
		slayer.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"exp-test warrior starts with the sword equipped"
	)
	var dog_position: Vector2i = slayer.position + Vector2i(100, 0)
	_check(world.spawn_mob(100_000_701, GameplayCatalog.MOB_WILD_DOG, 1, dog_position).ok, "exp-test dog spawns")
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, slayer.character_id, 1, {"target_entity_id": 100_000_701}
	)).ok, "exp-test dog is selectable")
	var sequence := 2
	var safety := 0
	while world.mobs[100_000_701].alive and safety < 40:
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		world.process_command(_command(GameplayProtocolV1.ATTACK, slayer.character_id, sequence, {"target_entity_id": 100_000_701}))
		sequence += 1
		safety += 1
	_check(not world.mobs[100_000_701].alive, "exp-test dog dies")
	_check_equal(
		slayer.experience,
		GameplayCatalog.ALPHA_PLACEHOLDER_WILD_DOG_EXP,
		"killing the dog awards its experience"
	)


func _test_metin_stone_is_destructible() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(701, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "metin-test Warrior joins")
	var metin_vnum: int = GameplayCatalog.METIN_STONE_VNUMS[0]
	var stone_position: Vector2i = hero.position + Vector2i(100, 0)
	_check(
		world.spawn_mob(100_008_001, metin_vnum, 1, stone_position).ok,
		"a canonical Metin stone spawns as a destructible mob"
	)
	_check_equal(
		world.mobs[100_008_001].max_hp,
		GameplayCatalog.ALPHA_PLACEHOLDER_METIN_STONE_MAX_HP,
		"the Metin stone carries its high Alpha HP"
	)
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET,
		hero.character_id,
		1,
		{"target_entity_id": 100_008_001}
	)).ok, "the Metin stone is a selectable target")
	var hp_before: int = world.mobs[100_008_001].hp
	var damage_result := world.process_command(
		_command(GameplayProtocolV1.ATTACK, hero.character_id, 2, {"target_entity_id": 100_008_001})
	)
	_check(damage_result.ok, "attacking the Metin stone lands authoritative damage")
	_check(
		world.mobs[100_008_001].hp < hp_before,
		"the Metin stone loses HP like any mob"
	)

	var sequence := 3
	var safety := 0
	var drop_id := 0
	while world.mobs[100_008_001].alive and safety < 400:
		# La piedra ahora invoca oleadas de mobs que atacan al héroe; lo mantenemos
		# vivo para verificar que la piedra se rompe y suelta su drop.
		hero.hp = hero.max_hp
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		var strike := world.process_command(
			_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": 100_008_001})
		)
		sequence += 1
		safety += 1
		if strike.ok and strike.data.killed:
			drop_id = strike.data.drop_entity_id
	_check(not world.mobs[100_008_001].alive, "the Metin stone can be broken")
	_check(safety < 400, "breaking the stone terminates within a deterministic bound")
	_check(drop_id > 0, "breaking the Metin stone yields a drop")
	if drop_id > 0:
		_check_equal(
			world.drops[drop_id].vnum,
			GameplayCatalog.ITEM_RED_POTION_SMALL,
			"the Metin stone drops its Alpha item"
		)


func _test_protocol_trust_boundary() -> void:
	var attack := GameplayProtocolV1.make_command(
		GameplayProtocolV1.ATTACK,
		1001,
		1
	)
	var encoded := GameplayProtocolV1.encode_command(attack)
	_check(encoded.ok, "valid attack command encodes")
	var decoded := GameplayProtocolV1.decode_client_packet(encoded.value)
	_check(decoded.ok, "encoded command crosses strict JSON boundary")
	_check_equal(decoded.value.sequence, 1, "integral JSON sequence normalizes")

	var with_unknown := attack.duplicate(true)
	with_unknown["damage"] = 999999
	_check_equal(
		GameplayProtocolV1.validate_command(with_unknown).code,
		GameplayProtocolV1.CODE_INVALID_FIELDS,
		"client cannot smuggle damage into attack command"
	)
	# combo_index es el ÚNICO campo opcional del ATTACK: presente se valida acotado
	# (0..MAX_COMBO_INDEX); fuera de rango o negativo se rechaza.
	var with_combo := attack.duplicate(true)
	with_combo["combo_index"] = 3
	var combo_validated := GameplayProtocolV1.validate_command(with_combo)
	_check(combo_validated.ok, "attack with visual combo index validates")
	_check_equal(int(combo_validated.value.combo_index), 3, "combo index normalizes")
	_check_equal(
		int(GameplayProtocolV1.validate_command(attack).value.combo_index),
		0,
		"attack without combo index normalizes to 0 (not reported)"
	)
	var combo_overflow := attack.duplicate(true)
	combo_overflow["combo_index"] = GameplayProtocolV1.MAX_COMBO_INDEX + 1
	_check_equal(
		GameplayProtocolV1.validate_command(combo_overflow).code,
		GameplayProtocolV1.CODE_INVALID_FIELDS,
		"combo index beyond the book maximum is rejected"
	)
	var combo_negative := attack.duplicate(true)
	combo_negative["combo_index"] = -1
	_check_equal(
		GameplayProtocolV1.validate_command(combo_negative).code,
		GameplayProtocolV1.CODE_INVALID_FIELDS,
		"negative combo index is rejected"
	)
	var bad_slot := GameplayProtocolV1.make_command(
		GameplayProtocolV1.USE_ITEM,
		1001,
		2,
		{"inventory_slot": 16}
	)
	_check_equal(
		GameplayProtocolV1.validate_command(bad_slot).code,
		GameplayProtocolV1.CODE_INVALID_FIELDS,
		"inventory slot is bounded at protocol boundary"
	)
	var bad_count := GameplayProtocolV1.make_command(
		GameplayProtocolV1.SHOP_BUY,
		1001,
		2,
		{"npc_entity_id": 1, "item_vnum": 10, "count": 201}
	)
	_check_equal(
		GameplayProtocolV1.validate_command(bad_count).code,
		GameplayProtocolV1.CODE_INVALID_FIELDS,
		"shop count is bounded at protocol boundary"
	)
	var oversized := PackedByteArray()
	oversized.resize(GameplayProtocolV1.MAX_PACKET_BYTES + 1)
	oversized.fill(32)
	_check_equal(
		GameplayProtocolV1.decode_client_packet(oversized).code,
		GameplayProtocolV1.CODE_PACKET_TOO_LARGE,
		"oversized gameplay packet is rejected before JSON parsing"
	)


func _test_character_state_bounds() -> void:
	var state = GameplayCharacterState.create_warrior(77, GameplayCatalog.EMPIRE_SHINSOO)
	_check(state != null, "Warrior class can be created")
	_check_equal(state.class_id, GameplayCatalog.CLASS_WARRIOR, "minimum class is Warrior")
	_check_equal(state.strength, 6, "Warrior strength comes from JobInitialPoints")
	_check_equal(state.vitality, 4, "Warrior vitality comes from JobInitialPoints")
	_check_equal(state.max_hp, 760, "Warrior HP derives from source base and vitality")
	_check_equal(state.inventory.size(), GameplayCharacterState.INVENTORY_CAPACITY, "inventory has fixed capacity")
	_check_equal(state.map_id, 1, "Shinsoo Warrior starts in City1")
	_check_equal(state.position, CityMapRules.default_spawn(1), "Warrior starts at Town.txt spawn")
	# El guerrero arranca con la espada inicial (vnum 10) YA EQUIPADA, no en el
	# inventario, así el ataque muestra el combo de espada desde el primer golpe.
	_check(
		state.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"warrior starts with the beginner sword equipped"
	)
	_check_equal(int(state.equipment[GameplayCatalog.EQUIPMENT_WEAPON].vnum), GameplayCatalog.ITEM_SWORD_PLUS_0, "equipped weapon is the beginner sword")
	_check(state.inventory[0] == null, "starter inventory is empty (sword is worn, not stored)")

	# El inventario arranca vacío (16 slots libres); llenarlos completa el
	# inventario y el siguiente no cabe.
	_check(state.add_item(GameplayCatalog.ITEM_SWORD_PLUS_0, 16).ok, "bounded inventory fills all sixteen slots")
	_check(not state.can_add_item(GameplayCatalog.ITEM_SWORD_PLUS_0, 1), "a seventeenth non-stackable item does not fit")
	_check_equal(
		state.add_item(GameplayCatalog.ITEM_SWORD_PLUS_0, 1).code,
		"INVENTORY_FULL",
		"full inventory rejects mutation atomically"
	)

	var record: Dictionary = state.to_persisted_dict()
	var round_trip := GameplayCharacterState.from_persisted_dict(record)
	_check(round_trip.ok, "bounded inventory state round-trips through schema v1")
	var unknown_field: Dictionary = record.duplicate(true)
	unknown_field["admin"] = true
	_check_equal(
		GameplayCharacterState.from_persisted_dict(unknown_field).code,
		"INVALID_GAMEPLAY_RECORD",
		"unknown persisted fields are rejected"
	)
	var duplicate_instance: Dictionary = record.duplicate(true)
	duplicate_instance.inventory[1].instance_id = duplicate_instance.inventory[0].instance_id
	_check_equal(
		GameplayCharacterState.from_persisted_dict(duplicate_instance).code,
		"DUPLICATE_ITEM_INSTANCE",
		"duplicate item identity cannot be restored"
	)
	var alive_with_zero_hp: Dictionary = record.duplicate(true)
	alive_with_zero_hp.hp = 0
	_check_equal(
		GameplayCharacterState.from_persisted_dict(alive_with_zero_hp).code,
		"INVALID_DEATH_STATE",
		"alive persisted character cannot have zero HP"
	)
	var inconsistent_quest: Dictionary = record.duplicate(true)
	inconsistent_quest.quest_flags["main_quest_lv1.wild_dogs"] = 1
	_check_equal(
		GameplayCharacterState.from_persisted_dict(inconsistent_quest).code,
		"INCONSISTENT_QUEST_FLAGS",
		"quest counters cannot advance without quest completion"
	)


func _test_attack_range_and_all_kingdom_travel() -> void:
	var range_world := AuthoritativeGameplay.new()
	var ranger = GameplayCharacterState.create_warrior(501, GameplayCatalog.EMPIRE_SHINSOO)
	_check(range_world.add_character(ranger).ok, "range-test Warrior joins")
	var far_position: Vector2i = ranger.position + Vector2i(1000, 0)
	_check(range_world.spawn_mob(501_101, GameplayCatalog.MOB_WILD_DOG, 1, far_position).ok, "far range-test mob spawns")
	_check(range_world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET,
		ranger.character_id,
		1,
		{"target_entity_id": 501_101}
	)).ok, "far mob remains selectable inside target range")
	var hp_before: int = range_world.mobs[501_101].hp
	var result := range_world.process_command(_command(
		GameplayProtocolV1.ATTACK,
		ranger.character_id,
		2,
		{"target_entity_id": 501_101}
	))
	# Fuera de rango el golpe NO conecta pero el swing es válido (al aire), como el
	# battle_is_attackable del original que ignora el golpe en silencio (BATTLE_NONE
	# sin respuesta de error): éxito con hit=false y ni un punto de daño.
	_check(result.ok, "out-of-range swing is a valid air swing")
	_check(not bool(result.data.hit), "out-of-range swing does not connect")
	_check_equal(str(result.data.miss_code), "ATTACK_OUT_OF_RANGE", "miss reason is recorded")
	_check_equal(range_world.mobs[501_101].hp, hp_before, "out-of-range attack cannot mutate mob HP")

	for empire_id in [
		GameplayCatalog.EMPIRE_SHINSOO,
		GameplayCatalog.EMPIRE_CHUNJO,
		GameplayCatalog.EMPIRE_JINNO,
	]:
		var travel_world := AuthoritativeGameplay.new()
		var traveler = GameplayCharacterState.create_warrior(600 + empire_id, empire_id)
		var pair: Array = GameplayCatalog.MAP_PAIR_BY_EMPIRE[empire_id]
		_check(travel_world.add_character(traveler).ok, "empire %d traveler joins" % empire_id)
		result = travel_world.process_command(_command(
			GameplayProtocolV1.TRAVEL,
			traveler.character_id,
			1,
			{"destination_map_id": pair[1]}
		))
		_check(result.ok, "empire %d travels City1 to City2" % empire_id)
		_check_equal(traveler.position, CityMapRules.default_spawn(pair[1]), "empire %d reaches City2 Town" % empire_id)
		result = travel_world.process_command(_command(
			GameplayProtocolV1.TRAVEL,
			traveler.character_id,
			2,
			{"destination_map_id": pair[0]}
		))
		_check(result.ok, "empire %d travels City2 to City1" % empire_id)
		_check_equal(traveler.position, CityMapRules.default_spawn(pair[0]), "empire %d returns to City1 Town" % empire_id)


func _test_all_classes_creation_and_att_grade() -> void:
	# Las 4 clases canónicas se crean con sus puntos iniciales (constants.cpp
	# JobInitialPoints) y su att grade por clase (char.cpp iStatAtk). El guerrero
	# queda idéntico a hoy: es la regresión byte-idéntica que exige el port.
	var expected := {
		GameplayCatalog.CLASS_WARRIOR: {
			"st": 6, "vit": 4, "dx": 3, "iq": 3, "max_hp": 760, "max_sp": 260, "att": 14,
		},
		GameplayCatalog.CLASS_ASSASSIN: {
			"st": 4, "vit": 3, "dx": 6, "iq": 3, "max_hp": 770, "max_sp": 260, "att": 11,
		},
		GameplayCatalog.CLASS_SURA: {
			"st": 5, "vit": 3, "dx": 3, "iq": 5, "max_hp": 770, "max_sp": 300, "att": 12,
		},
		GameplayCatalog.CLASS_SHAMAN: {
			"st": 3, "vit": 4, "dx": 3, "iq": 6, "max_hp": 860, "max_sp": 320, "att": 10,
		},
	}
	_check_equal(
		GameplayCatalog.SUPPORTED_CLASSES.size(), 4, "hay 4 clases canónicas soportadas"
	)
	var character_id := 1200
	for class_id: String in GameplayCatalog.SUPPORTED_CLASSES:
		var expect: Dictionary = expected[class_id]
		var state = GameplayCharacterState.create_character(
			character_id, GameplayCatalog.EMPIRE_SHINSOO, class_id
		)
		character_id += 1
		_check(state != null, "la clase %s se puede crear" % class_id)
		if state == null:
			continue
		_check_equal(state.class_id, class_id, "%s conserva su class_id" % class_id)
		_check_equal(state.strength, int(expect.st), "%s ST de JobInitialPoints" % class_id)
		_check_equal(state.vitality, int(expect.vit), "%s VIT de JobInitialPoints" % class_id)
		_check_equal(state.dexterity, int(expect.dx), "%s DX de JobInitialPoints" % class_id)
		_check_equal(state.intelligence, int(expect.iq), "%s IQ de JobInitialPoints" % class_id)
		_check_equal(state.max_hp, int(expect.max_hp), "%s MaxHP = base de clase + VIT*40" % class_id)
		_check_equal(state.hp, state.max_hp, "%s arranca con HP al máximo" % class_id)
		_check_equal(state.max_sp, int(expect.max_sp), "%s MaxSP = 200 + IQ*20" % class_id)
		_check_equal(state.sp, state.max_sp, "%s arranca con SP al máximo" % class_id)
		_check_equal(
			int(state.equipment[GameplayCatalog.EQUIPMENT_WEAPON].vnum),
			GameplayCatalog.ITEM_SWORD_PLUS_0,
			"%s arranca con la espada inicial equipada" % class_id
		)
		# att grade de nivel 1 por clase (iStatAtk + 2*nivel, divisiones enteras).
		_check_equal(
			GameplayCatalog.att_grade(class_id, 1, int(expect.st), int(expect.dx), int(expect.iq)),
			int(expect.att),
			"%s tiene el att grade de nivel 1 de su rama iStatAtk" % class_id
		)
		# El estado persistido de cada clase vuelve a cargar: el contrato de
		# persistencia acepta las 4 clases, no solo el guerrero.
		var round_trip := GameplayCharacterState.from_persisted_dict(state.to_persisted_dict())
		_check(round_trip.ok, "%s persiste y recarga bajo el esquema actual" % class_id)
	# Regresión: el att grade generalizado del guerrero coincide EXACTAMENTE con la
	# fórmula histórica (nivel*2 + 2*ST) que usaban UI y tests previos.
	_check_equal(
		GameplayCatalog.att_grade(GameplayCatalog.CLASS_WARRIOR, 1, 6, 3, 3),
		GameplayCatalog.warrior_att_grade(1, 6),
		"el att grade generalizado del guerrero es idéntico a warrior_att_grade"
	)
	# create_character rechaza clases fuera del conjunto canónico (fail-closed).
	_check(
		GameplayCharacterState.create_character(
			1300, GameplayCatalog.EMPIRE_SHINSOO, "wizard"
		) == null,
		"create_character rechaza una clase no soportada"
	)


func _test_real_combat_formula() -> void:
	# Funciones puras de la fórmula canónica (battle.cpp / char.cpp 0.4.1).
	_check_equal(
		GameplayCatalog.warrior_att_grade(1, 6),
		14,
		"att_grade de guerrero nivel 1 ST 6 es 14"
	)
	_check_equal(
		GameplayCatalog.mob_att_grade(GameplayCatalog.WILD_DOG_LEVEL, GameplayCatalog.WILD_DOG_ST),
		8,
		"att_grade del perro (nivel 1 ST 3) es 8"
	)
	_check_equal(
		GameplayCatalog.player_def_grade(1, GameplayCatalog.WARRIOR_VITALITY),
		4,
		"def_grade del guerrero novato es nivel + int(VIT/1.25) = 4"
	)
	_check_equal(
		GameplayCatalog.mob_def_grade(
			GameplayCatalog.WILD_DOG_LEVEL,
			GameplayCatalog.WILD_DOG_HT,
			GameplayCatalog.WILD_DOG_DEF
		),
		10,
		"def_grade del perro es nivel + HT + DEF = 1+5+4 = 10"
	)

	# Attack rating: guerrero DX 3 vs perro DX 6, nivel atacante 1.
	var rating := GameplayCatalog.attack_rating(
		GameplayCatalog.WARRIOR_DEXTERITY,
		1,
		GameplayCatalog.WILD_DOG_DX
	)
	_check(rating > 0.6 and rating < 1.0, "el attack rating cae en el rango canónico 0.6..1.0")

	# Daño melee con tiradas fijas: att_grade 14, nivel 1, espada roll 15, refino 0,
	# rating anterior (~0.6673), def_grade 10 -> 42*rating=28, +2=30, -10 = 20.
	_check_equal(
		GameplayCatalog.compute_melee_damage(14, 1, 15, 0, rating, 10, 3),
		20,
		"compute_melee_damage con tiradas fijas da el daño esperado (20)"
	)
	# Clamp mínimo: cuando atk-def < 3 se usa la tirada baja (Random 1..5).
	_check_equal(
		GameplayCatalog.compute_melee_damage(14, 1, 1, 0, rating, 10, 4),
		4,
		"el daño por debajo de 3 se sustituye por la tirada baja"
	)

	# Ataque real de servidor: guerrero con espada baja HP al perro por golpe y
	# varios golpes lo matan (el daño ahora varía por tirada del RNG sembrado).
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(880, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "combat-formula warrior joins")
	_check(
		hero.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"combat-formula warrior starts with the sword equipped"
	)
	var dog_position: Vector2i = hero.position + Vector2i(100, 0)
	_check(
		world.spawn_mob(880_101, GameplayCatalog.MOB_WILD_DOG, 1, dog_position).ok,
		"combat-formula dog spawns"
	)
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, 1, {"target_entity_id": 880_101}
	)).ok, "combat-formula dog is selectable")
	var hp_before: int = world.mobs[880_101].hp
	var strike := world.process_command(
		_command(GameplayProtocolV1.ATTACK, hero.character_id, 2, {"target_entity_id": 880_101})
	)
	_check(strike.ok, "combat-formula attack lands")
	var dealt: int = hp_before - int(world.mobs[880_101].hp)
	_check(dealt > 0, "un ataque real de espada baja HP al perro")
	_check(dealt >= 10 and dealt <= 40, "el daño de espada cae en el rango canónico plausible")
	_check_equal(int(strike.data.damage), dealt, "el daño registrado coincide con el HP perdido")

	var sequence := 3
	var safety := 0
	while world.mobs[880_101].alive and safety < 40:
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": 880_101}))
		sequence += 1
		safety += 1
	_check(not world.mobs[880_101].alive, "varios ataques reales de espada matan al perro")
	_check(safety < 40, "el combate real termina en un número acotado de golpes")


func _test_combo_knockback() -> void:
	# El combo encadena 1..4; CADA golpe empuja al mob una distancia ∝ ExternalForce
	# (8/5/5/17), y el 4º (GREAT) es el gran empuje + DERRIBO (los GOOD no derriban). Un
	# hueco largo reinicia el combo. Se recoloca el mob adyacente antes de cada golpe
	# para aislar la lógica de combo/empuje del movimiento del mob.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(3001, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "combo-push warrior joins")
	var dog_id := 3_001_101
	var adjacent: Vector2i = hero.position + Vector2i(120, 0)
	_check(world.spawn_mob(dog_id, GameplayCatalog.MOB_WILD_DOG, 1, adjacent).ok, "combo-push dog spawns")
	# HP alto para que el perro sobreviva al combo entero (el empuje solo aplica vivo).
	world.mobs[dog_id].max_hp = 100000
	world.mobs[dog_id].hp = 100000
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, 1, {"target_entity_id": dog_id}
	)).ok, "combo-push dog is selectable")

	var sequence := 2
	for hit in range(4):
		# Recoloca el mob adyacente y de pie antes de cada golpe.
		world.mobs[dog_id].position = adjacent
		world.mobs[dog_id].knockdown_until_tick = 0
		var before: Vector2i = world.mobs[dog_id].position
		var result := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": dog_id}))
		_check(result.ok, "combo hit %d conecta" % (hit + 1))
		_check_equal(int(result.data.combo_index), hit + 1, "el índice de combo sube a %d" % (hit + 1))
		var after: Vector2i = world.mobs[dog_id].position
		_check((after - before).length() > 0.0, "el golpe %d empuja al mob (∝ ExternalForce)" % (hit + 1))
		if hit < 3:
			_check(not bool(result.data.knocked_back), "los golpes 1..3 (GOOD) no derriban")
			_check(int(world.mobs[dog_id].knockdown_until_tick) == 0, "los golpes GOOD no aturden")
		else:
			_check(bool(result.data.knocked_back), "el 4º golpe (finisher GREAT) derriba al mob")
			_check(int(world.mobs[dog_id].knockdown_until_tick) > world.tick, "el finisher deja al mob derribado")
		sequence += 1
		# Avanza justo el cooldown (5 ticks), dentro de la ventana de combo (20 ticks).
		if hit < 3:
			world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)

	# Tras el finisher, el combo arranca de nuevo: hueco largo (> COMBO_RESET_TICKS),
	# se recoloca el perro de pie junto al héroe, y el siguiente golpe es el 1º.
	world.advance_ticks(GameplayCatalog.COMBO_RESET_TICKS + GameplayCatalog.KNOCKDOWN_TICKS + 5)
	world.mobs[dog_id].position = adjacent
	world.mobs[dog_id].knockdown_until_tick = 0
	var reset_hit := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": dog_id}))
	_check(reset_hit.ok, "ataque tras el finisher conecta")
	_check_equal(int(reset_hit.data.combo_index), 1, "el combo arranca de nuevo en 1 tras el finisher")


func _test_combo_advance() -> void:
	# El golpe del combo da un PASO hacia el objetivo (Accumulation del .msa), sin
	# atravesarlo (respeta COMBO_ADVANCE_MIN_GAP). Es el "se desplaza al atacar" fiel.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(3201, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "combo-advance warrior joins")
	var start: Vector2i = hero.position
	var dog_id := 3_201_101
	# Mob dentro del rango de ataque (250) pero más allá del gap de avance (125).
	_check(
		world.spawn_mob(dog_id, GameplayCatalog.MOB_WILD_DOG, 1, start + Vector2i(200, 0)).ok,
		"combo-advance dog spawns within attack range"
	)
	world.mobs[dog_id].max_hp = 100000
	world.mobs[dog_id].hp = 100000
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, 1, {"target_entity_id": dog_id}
	)).ok, "combo-advance dog is selectable")
	var mob_pos: Vector2i = world.mobs[dog_id].position
	var dist_before: float = (mob_pos - start).length()
	_check(world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, 2, {"target_entity_id": dog_id})).ok, "combo-advance attack lands")
	var hero_after: Vector2i = hero.position
	_check(hero_after.x > start.x, "el combo da un paso hacia el objetivo")
	var dist_after: float = (mob_pos - hero_after).length()
	_check(dist_after < dist_before, "el paso del combo acorta la distancia al objetivo")
	_check(
		dist_after >= float(GameplayCatalog.COMBO_ADVANCE_MIN_GAP) - 5.0,
		"el avance no atraviesa al mob (respeta el gap mínimo)"
	)


func _test_air_swing_and_move_lock() -> void:
	# Golpe AL AIRE (sin objetivo): éxito con hit=false, paso hacia delante según el
	# encaramiento (la root-motion del original avanza siempre, ActorInstance.cpp:485)
	# y candado de movimiento con lo que resta de motion tras el hit-frame.
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(3401, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "air-swing warrior joins")
	var start: Vector2i = hero.position
	# Encaramiento al ESTE (0 décimas de grado, convención source).
	world.set_character_facing(hero.character_id, 0)
	var result := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, 1, {"combo_index": 1}))
	_check(result.ok, "el swing sin objetivo es válido (golpe al aire)")
	_check(not bool(result.data.hit), "el golpe al aire no conecta")
	_check_equal(str(result.data.miss_code), "NO_TARGET", "el motivo del miss queda registrado")
	_check_equal(int(result.data.damage), 0, "el golpe al aire no hace daño")
	_check_equal(
		hero.position,
		start + Vector2i(GameplayCatalog.combo_forward_advance(1), 0),
		"el golpe al aire avanza el |Accumulation.Y| del .msa hacia el encaramiento"
	)
	_check_equal(
		int(result.data.move_lock_ticks),
		GameplayCatalog.combo_post_hit_lock_ticks(1),
		"el swing devuelve el candado de movimiento post-impacto de su motion"
	)
	# El candado por golpe sale del .msa: lo que resta de motion tras el hit time.
	_check_equal(GameplayCatalog.combo_post_hit_lock_ticks(1), 16, "combo_01: (1.000-0.192)s => 16 ticks")
	_check_equal(GameplayCatalog.combo_post_hit_lock_ticks(4), 12, "combo_04: (1.267-0.659)s => 12 ticks")
	_check_equal(
		GameplayCatalog.combo_post_hit_lock_ticks(7),
		GameplayCatalog.combo_post_hit_lock_ticks(1),
		"índices fuera de la tabla caen al candado del primer golpe (fail-closed)"
	)
	# La cadencia del swing también aplica al aire: el siguiente golpe inmediato
	# está en cooldown.
	var rushed := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, 2))
	_check_equal(rushed.code, "ATTACK_COOLDOWN", "el golpe al aire consume cadencia")


# Ciclo canónico de regen: cadáver visible 10 s (dead_event) → la entidad
# desaparece → reaparece pasado su periodo de regen en una celda ALEATORIA de su
# área (SpawnMobRange); los tríos reaparecen JUNTOS tras el wipe (SpawnGroup); los
# invocados de oleada (sin regen) desaparecen para siempre.
func _test_mob_regen_cycle() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(3501, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "regen-cycle warrior joins")
	var base: Vector2i = hero.position
	var area := Rect2i(base - Vector2i(1000, 1000), Vector2i(2000, 2000))
	var trio: Array[int] = [3_501_101, 3_501_102, 3_501_103]
	for trio_index in range(trio.size()):
		var dog_id: int = trio[trio_index]
		_check(
			world.spawn_mob(
				dog_id, GameplayCatalog.MOB_WILD_DOG, 1, base + Vector2i(150 + 50 * trio_index, 0)
			).ok,
			"regen-cycle trio dog %d spawns" % trio_index
		)
		world.mobs[dog_id]["group_id"] = "regen-test-trio"
		world.mobs[dog_id]["member_index"] = trio_index
		world.mobs[dog_id]["respawn_area"] = area
		world.mobs[dog_id]["respawn_ticks"] = 100

	var sequence := 1
	# Mata al primer perro de un golpe.
	world.mobs[trio[0]].hp = 1
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, sequence, {"target_entity_id": trio[0]}
	)).ok, "regen-cycle first dog selected")
	sequence += 1
	var kill := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": trio[0]}))
	sequence += 1
	_check(kill.ok and bool(kill.data.killed), "regen-cycle first dog dies")
	var death_tick := world.tick
	_check_equal(
		int(world.mobs[trio[0]].corpse_until_tick),
		death_tick + GameplayCatalog.MOB_CORPSE_TICKS,
		"death starts the canonical 10 s corpse timer"
	)
	_check_equal(
		int(world.mobs[trio[0]].respawn_at_tick),
		death_tick + GameplayCatalog.MOB_CORPSE_TICKS + 100,
		"respawn is scheduled AFTER the corpse expires plus the rule regen period"
	)
	# Cadáver visible: el snapshot lo sigue llevando (alive=false).
	var corpse_view: Dictionary = world.build_view_for(hero.character_id)
	var corpse_ids: Array = corpse_view.data.mobs.map(func(m: Dictionary) -> int: return int(m.entity_id))
	_check(trio[0] in corpse_ids, "the corpse stays visible in the snapshot")
	# Pasado el cadáver: la entidad desaparece del snapshot (destruida) y NO
	# reaparece aunque venza su temporizador, porque el resto del trío sigue vivo.
	hero.hp = hero.max_hp
	world.advance_ticks(GameplayCatalog.MOB_CORPSE_TICKS + 150)
	hero.hp = hero.max_hp
	hero.is_dead = false
	var hidden_view: Dictionary = world.build_view_for(hero.character_id)
	var hidden_ids: Array = hidden_view.data.mobs.map(func(m: Dictionary) -> int: return int(m.entity_id))
	_check(trio[0] not in hidden_ids, "the expired corpse leaves the snapshot")
	_check(not bool(world.mobs[trio[0]].alive), "a trio member waits for the group wipe to respawn")

	# Mata a los otros dos: el trío completo reaparece junto tras cadáver+regen.
	for dog_id in [trio[1], trio[2]]:
		world.mobs[dog_id].hp = 1
		world.mobs[dog_id].position = hero.position + Vector2i(150, 0)
		_check(world.process_command(_command(
			GameplayProtocolV1.SELECT_TARGET, hero.character_id, sequence, {"target_entity_id": dog_id}
		)).ok, "regen-cycle next dog selected")
		sequence += 1
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		hero.hp = hero.max_hp
		hero.is_dead = false
		var next_kill := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": dog_id}))
		sequence += 1
		_check(next_kill.ok and bool(next_kill.data.killed), "regen-cycle dog dies")
	var last_respawn_at := int(world.mobs[trio[2]].respawn_at_tick)
	world.advance_ticks(maxi(0, last_respawn_at - world.tick))
	hero.hp = hero.max_hp
	hero.is_dead = false
	for dog_id in trio:
		_check(bool(world.mobs[dog_id].alive), "the trio respawns together after the wipe")
		_check_equal(int(world.mobs[dog_id].hp), int(world.mobs[dog_id].max_hp), "respawn restores full HP")
	var leader_pos: Vector2i = world.mobs[trio[0]].position
	_check(
		area.grow(GameplayCatalog.GROUP_MEMBER_OFFSET_MAX * 2).has_point(leader_pos),
		"the leader respawns inside its regen area"
	)
	for dog_id in [trio[1], trio[2]]:
		var member_pos: Vector2i = world.mobs[dog_id].position
		_check(
			(member_pos - leader_pos).length() <= 2.0 * GameplayCatalog.GROUP_MEMBER_OFFSET_MAX * 2,
			"trio members respawn clustered near their leader"
		)

	# Invocado de oleada (no_respawn): cadáver 10 s y desaparición definitiva.
	var wave_id := 3_501_999
	_check(world.spawn_mob(wave_id, GameplayCatalog.MOB_WILD_DOG, 1, base + Vector2i(200, 0)).ok, "wave dog spawns")
	world.mobs[wave_id]["no_respawn"] = true
	world.mobs[wave_id].hp = 1
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, sequence, {"target_entity_id": wave_id}
	)).ok, "wave dog selected")
	sequence += 1
	world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
	hero.hp = hero.max_hp
	hero.is_dead = false
	var wave_kill := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": wave_id}))
	sequence += 1
	_check(wave_kill.ok and bool(wave_kill.data.killed), "wave dog dies")
	_check(world.mobs.has(wave_id), "the wave corpse persists while the dead_event runs")
	world.advance_ticks(GameplayCatalog.MOB_CORPSE_TICKS + 1)
	_check(not world.mobs.has(wave_id), "a stone-wave mob never respawns: entity removed after its corpse")


# Afecciones del golpe (NormalAttackAffect) y ganancias de nivel canónicas.
func _test_attack_affects_and_level_gains() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(3601, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "affects warrior joins")
	# Mob sintético 100% STUN/SLOW/POISON para no depender de la secuencia RNG:
	# se inyecta la definición vía un perro con probabilidades forzadas en el dict.
	_check(world.spawn_mob(3_601_101, GameplayCatalog.MOB_WILD_DOG, 1, hero.position + Vector2i(100, 0)).ok, "affects dog spawns")
	# _roll_attack_affects lee del catálogo: se simula el golpe directamente con un
	# stub de definición forzando el camino de cada afección con el RNG real.
	var affects_target = hero
	# STUN: forzar vía la API interna con un vnum sintético no es posible sin tocar
	# el catálogo; se ejercita la mecánica fijando la afección y validando efectos.
	world._player_affects[hero.character_id] = {
		"stun_until": world.tick + GameplayCatalog.STUN_TICKS,
		"slow_until": world.tick + GameplayCatalog.SLOW_TICKS,
		"poison_until": world.tick + GameplayCatalog.POISON_TICKS,
		"next_poison_tick": world.tick + GameplayCatalog.POISON_TICK_INTERVAL_TICKS,
	}
	_check(world.is_player_stunned(hero.character_id), "el aturdimiento está activo")
	var impairment: Dictionary = world.movement_impairment_for(hero.character_id)
	_check_equal(int(impairment.speed_percent), 70, "SLOW deja la velocidad al 70% (MOV_SPEED -30)")
	_check(int(impairment.stun_ticks_left) > 0, "el stun proyecta candado de movimiento")
	# Aturdido: el ataque se ignora en silencio (battle.cpp:80-82).
	var stunned_attack := world.process_command(_command(
		GameplayProtocolV1.ATTACK, hero.character_id, 1, {"target_entity_id": 3_601_101}
	))
	_check(
		stunned_attack.ok and str(stunned_attack.data.miss_code) == "ATTACKER_STUNNED",
		"aturdido no puede golpear (silencio canónico)"
	)
	# Veneno: 5% del MaxHP cada 3 s (poison_event).
	var hp_before_poison: int = affects_target.hp
	world.advance_ticks(GameplayCatalog.POISON_TICK_INTERVAL_TICKS + 1)
	var expected_tick_damage: int = maxi(1, affects_target.max_hp * GameplayCatalog.POISON_DAMAGE_PER_MILLE / 1000)
	_check(
		hp_before_poison - affects_target.hp >= expected_tick_damage,
		"el veneno drena 5% del MaxHP por tick de 3 s"
	)
	# Enchants reales del proto vía overlay: Jefe Orco 691 ENCHANT_STUN=10.
	if GameplayCatalog.ensure_generated_data_loaded().ok:
		_check_equal(int(GameplayCatalog.mob(691).get("stun_pct", 0)), 10, "el Jefe Orco trae ENCHANT_STUN=10 del proto")
		_check_equal(int(GameplayCatalog.mob(501).get("penetrate_pct", 0)), 2, "el soldado 501 trae ENCHANT_PENETRATE=2")
	# Ganancias de nivel canónicas: 36..44 HP y 18..22 SP por nivel, deterministas
	# por (personaje, nivel) — SetRandomHP/SP con Random(begin, end).
	for reached_level in range(2, 12):
		var hp_gain := GameplayCatalog.hp_gain_for_level("warrior", 3601, reached_level)
		var sp_gain := GameplayCatalog.sp_gain_for_level("warrior", 3601, reached_level)
		_check(hp_gain >= 36 and hp_gain <= 44, "la ganancia de HP por nivel cae en 36..44")
		_check(sp_gain >= 18 and sp_gain <= 22, "la ganancia de SP por nivel cae en 18..22")
	_check_equal(
		GameplayCatalog.hp_gain_for_level("warrior", 3601, 5),
		GameplayCatalog.hp_gain_for_level("warrior", 3601, 5),
		"la tirada por nivel es determinista y reproducible"
	)
	var lv1 := GameplayCatalog.max_hp_for("warrior", 1, 4, 3601)
	var lv3 := GameplayCatalog.max_hp_for("warrior", 3, 4, 3601)
	_check(lv3 - lv1 >= 72 and lv3 - lv1 <= 88, "dos niveles suman dos tiradas 36..44 de HP")


func _test_safe_zone_no_damage() -> void:
	# En zona segura (plaza, ATTR_BANPK) no hay combate: ni el jugador puede atacar ni
	# el mob dañar. Espeja battle_is_attackable (battle.cpp:67-77).
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(3301, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "safe-zone warrior joins")
	var dog_id := 3_301_101
	_check(world.spawn_mob(dog_id, GameplayCatalog.MOB_WILD_DOG, 1, hero.position + Vector2i(120, 0)).ok, "safe-zone dog spawns")
	_check(world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, 1, {"target_entity_id": dog_id}
	)).ok, "safe-zone dog is selectable")
	# Marca la posición del héroe como zona segura.
	var hero_pos: Vector2i = hero.position
	world.set_safe_zone_query(func(_map_id: int, pos: Vector2i) -> bool: return pos == hero_pos)
	var hp_before: int = int(world.mobs[dog_id].hp)
	var result := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, 2, {"target_entity_id": dog_id}))
	# En zona segura el swing es válido pero el golpe no conecta (miss silencioso,
	# como battle_is_attackable): sin daño alguno.
	_check(result.ok and not bool(result.data.hit), "en zona segura el golpe no conecta")
	_check_equal(str(result.data.miss_code), "ATTACK_IN_SAFE_ZONE", "el motivo del miss queda registrado")
	_check_equal(int(world.mobs[dog_id].hp), hp_before, "el mob no recibe daño en zona segura")
	# Fuera de la zona segura, el ataque vuelve a conectar (pasada la cadencia).
	world.set_safe_zone_query(func(_map_id: int, _pos: Vector2i) -> bool: return false)
	world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
	var out_result := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, 3, {"target_entity_id": dog_id}))
	_check(out_result.ok, "fuera de la zona segura el ataque conecta")
	_check(int(world.mobs[dog_id].hp) < hp_before, "fuera de la zona segura el mob sí recibe daño")


func _test_melee_critical() -> void:
	# Crítico del ataque melé NORMAL (char_battle.cpp:1814): valor DIRECTO (sin el ajuste
	# >=10, que es solo para skills), menos la resistencia. El PC del alpha no tiene
	# crítico (0). El jabalí (108) trae ENCHANT_CRITICAL=5 => 5% real directo.
	_check_equal(GameplayCatalog.melee_critical_chance(0), 0, "sin crítico base (PC en alpha) => 0%")
	_check_equal(GameplayCatalog.melee_critical_chance(5), 5, "jabalí crudo 5 => 5% real (DIRECTO en melé normal)")
	_check_equal(GameplayCatalog.melee_critical_chance(50), 50, "crudo 50 => 50% directo (sin ajuste de skill)")
	_check_equal(GameplayCatalog.melee_critical_chance(50, 10), 40, "la resistencia del defensor resta al %")
	_check_equal(
		int(GameplayCatalog.mob(GameplayCatalog.MOB_WILD_BOAR).get("critical_pct", 0)),
		5,
		"el jabalí trae ENCHANT_CRITICAL=5 en su definición"
	)


func _test_mob_drops_gold() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(1401, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "gold-drop Warrior joins")
	# Espada equipada desde el arranque para que el combate termine en un bound acotado.
	_check(
		hero.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"gold-drop hero starts with the sword equipped"
	)
	# El oro es PROBABILÍSTICO (RewardGold: PAWN 20% modulado por delta de nivel);
	# se matan perros de un golpe hasta que la secuencia determinista suelte oro.
	_check_equal(
		GameplayCatalog.gold_drop_percent("PAWN", 1, GameplayCatalog.WILD_DOG_LEVEL),
		20,
		"PAWN a nivel parejo suelta oro el 20% de las veces (iGoldPercent)"
	)
	var sequence := 1
	var gold_drop_id := 0
	for kill_index in range(40):
		var dog_id: int = 140_101 + kill_index
		var dog_position: Vector2i = hero.position + Vector2i(100, 0)
		_check(world.spawn_mob(dog_id, GameplayCatalog.MOB_WILD_DOG, 1, dog_position).ok, "gold-drop dog spawns")
		world.mobs[dog_id].hp = 1
		hero.hp = hero.max_hp
		hero.is_dead = false
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		var kill := world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": dog_id}))
		sequence += 1
		_check(kill.ok and bool(kill.data.killed), "gold-drop dog dies in one strike")
		var drop_ids := world.drops.keys()
		drop_ids.sort()
		for drop_id in drop_ids:
			if String(world.drops[drop_id].get("kind", "item")) == "gold":
				gold_drop_id = int(drop_id)
		if gold_drop_id > 0:
			break
	_check(gold_drop_id > 0, "killing Wild Dogs eventually drops a gold pile (20% roll)")
	var amount: int = int(world.drops[gold_drop_id].amount)
	# El monto Random(gold_min, gold_max) puede partirse en 1..3 pilas (RewardGold
	# char_battle.cpp:651-663): cada pila lleva iGold/iSplitCount.
	_check(
		amount >= GameplayCatalog.WILD_DOG_GOLD_MIN / 3 and amount <= GameplayCatalog.WILD_DOG_GOLD_MAX,
		"gold pile amount stays inside the canonical split range"
	)

	# Recoger la pila acredita yang directamente, sin ocupar inventario.
	var gold_before: int = hero.gold
	var used_slots_before := 0
	for slot_index in range(hero.inventory.size()):
		if hero.inventory[slot_index] != null:
			used_slots_before += 1
	_check(world.set_character_position_from_movement(
		hero.character_id,
		1,
		world.drops[gold_drop_id].position
	).ok, "hero stands on the gold pile")
	var pickup := world.process_command(_command(
		GameplayProtocolV1.PICKUP_DROP,
		hero.character_id,
		sequence,
		{"drop_entity_id": gold_drop_id}
	))
	sequence += 1
	_check(pickup.ok, "hero picks up the gold pile")
	_check_equal(String(pickup.data.kind), "gold", "gold pickup reports its kind")
	_check_equal(hero.gold, gold_before + amount, "gold pickup credits yang to the hero")
	_check(not world.drops.has(gold_drop_id), "picked gold pile leaves the active world")
	var used_slots_after := 0
	for slot_index in range(hero.inventory.size()):
		if hero.inventory[slot_index] != null:
			used_slots_after += 1
	_check_equal(used_slots_after, used_slots_before, "gold pickup never consumes inventory space")


func _test_shop_sell() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(1501, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "shop-sell Warrior joins")
	var shop_position: Vector2i = hero.position + Vector2i(80, 0)
	_check(
		world.spawn_npc(9_500_001, GameplayCatalog.NPC_GENERAL_STORE, 1, shop_position).ok,
		"shop-sell General Store spawns"
	)
	var potions: Dictionary = hero.add_item(GameplayCatalog.ITEM_RED_POTION_SMALL, 5)
	_check(potions.ok, "hero receives sellable potions")
	var sell_slot: int = potions.slot
	var gold_before: int = hero.gold
	var buy_price := GameplayCatalog.shop_price(
		GameplayCatalog.NPC_GENERAL_STORE, GameplayCatalog.ITEM_RED_POTION_SMALL
	)
	var expected_unit: int = maxi(1, buy_price / 2)
	var sequence := 1
	var result := world.process_command(_command(
		GameplayProtocolV1.SHOP_SELL,
		hero.character_id,
		sequence,
		{"npc_entity_id": 9_500_001, "inventory_slot": sell_slot, "count": 2}
	))
	sequence += 1
	_check(result.ok, "selling potions to the store succeeds")
	_check_equal(
		hero.gold,
		gold_before + expected_unit * 2,
		"a sale credits half the buy price per unit"
	)
	_check_equal(
		hero.count_item(GameplayCatalog.ITEM_RED_POTION_SMALL),
		3,
		"sold items leave the inventory"
	)
	result = world.process_command(_command(
		GameplayProtocolV1.SHOP_SELL,
		hero.character_id,
		sequence,
		{"npc_entity_id": 9_500_001, "inventory_slot": sell_slot, "count": 99}
	))
	sequence += 1
	_check_equal(result.code, "NOT_ENOUGH_ITEMS", "cannot sell more items than held")
	result = world.process_command(_command(
		GameplayProtocolV1.SHOP_SELL,
		hero.character_id,
		sequence,
		{"npc_entity_id": 9_500_001, "inventory_slot": 14, "count": 1}
	))
	sequence += 1
	_check_equal(result.code, "EMPTY_INVENTORY_SLOT", "cannot sell from an empty slot")


# Fundación de habilidades: una skill activa de ataque por clase que consume SP,
# respeta cooldown y hace daño escalado sobre la ruta melee/muerte real.
func _test_class_active_skills() -> void:
	# 1) Integridad del catálogo: una skill por clase, con vnum real y valores >0.
	var expected_vnums := {
		GameplayCatalog.CLASS_WARRIOR: GameplayCatalog.SKILL_WARRIOR_TRES_CORTES,
		GameplayCatalog.CLASS_ASSASSIN: GameplayCatalog.SKILL_ASSASSIN_EMBOSCADA,
		GameplayCatalog.CLASS_SURA: GameplayCatalog.SKILL_SURA_GOLPE_DEDO,
		GameplayCatalog.CLASS_SHAMAN: GameplayCatalog.SKILL_SHAMAN_TALISMAN,
	}
	for class_id: String in GameplayCatalog.SUPPORTED_CLASSES:
		var catalog_skill := GameplayCatalog.class_active_skill(class_id)
		_check(not catalog_skill.is_empty(), "la clase %s tiene una skill activa" % class_id)
		_check_equal(int(catalog_skill.vnum), int(expected_vnums[class_id]), "%s mapea al vnum real de su 1ª skill" % class_id)
		_check_equal(String(catalog_skill.class_id), class_id, "la skill de %s declara su clase" % class_id)
		_check(int(catalog_skill.sp_cost) > 0, "la skill de %s cuesta SP > 0" % class_id)
		_check(int(catalog_skill.cooldown_ticks) > 0, "la skill de %s tiene cooldown > 0" % class_id)
		_check(int(catalog_skill.power_percent) > 100, "la skill de %s pega más que un golpe normal" % class_id)
		_check_equal(
			int(GameplayCatalog.skill(int(catalog_skill.vnum)).vnum),
			int(catalog_skill.vnum),
			"skill(vnum) resuelve la misma entrada que class_active_skill(%s)" % class_id
		)
	# Fail-closed: un vnum de skill inexistente no resuelve.
	_check(GameplayCatalog.skill(999_999).is_empty(), "un vnum de skill inexistente no resuelve")

	# 1b) Cada clase tiene AHORA 2 skills activas de ataque, ordenadas por vnum. El
	# accesor generalizado class_active_skills las devuelve todas; class_active_skill
	# sigue devolviendo la PRIMERA (menor vnum) por compatibilidad con lo ya cableado.
	var expected_second_vnums := {
		GameplayCatalog.CLASS_WARRIOR: GameplayCatalog.SKILL_WARRIOR_GIRO_ESPADA,
		GameplayCatalog.CLASS_ASSASSIN: GameplayCatalog.SKILL_ASSASSIN_ATAQUE_RAPIDO,
		GameplayCatalog.CLASS_SURA: GameplayCatalog.SKILL_SURA_REMOLINO_DRAGON,
		GameplayCatalog.CLASS_SHAMAN: GameplayCatalog.SKILL_SHAMAN_DISPARO_DRAGON,
	}
	for class_id: String in GameplayCatalog.SUPPORTED_CLASSES:
		var class_skills := GameplayCatalog.class_active_skills(class_id)
		_check_equal(class_skills.size(), 2, "la clase %s tiene 2 skills activas" % class_id)
		if class_skills.size() < 2:
			continue
		_check(
			int(class_skills[0].vnum) < int(class_skills[1].vnum),
			"las skills activas de %s van ordenadas por vnum ascendente" % class_id
		)
		_check_equal(
			int(class_skills[0].vnum),
			int(GameplayCatalog.class_active_skill(class_id).vnum),
			"class_active_skill(%s) es la primera de class_active_skills" % class_id
		)
		_check_equal(
			int(class_skills[0].vnum), int(expected_vnums[class_id]),
			"la 1ª skill de %s conserva su vnum real" % class_id
		)
		_check_equal(
			int(class_skills[1].vnum), int(expected_second_vnums[class_id]),
			"la 2ª skill de %s mapea al vnum real de la siguiente de su rama" % class_id
		)
		for class_skill: Dictionary in class_skills:
			_check_equal(String(class_skill.class_id), class_id, "cada skill activa de %s declara su clase" % class_id)
			_check(int(class_skill.sp_cost) > 0, "cada skill activa de %s cuesta SP > 0" % class_id)
			_check(int(class_skill.cooldown_ticks) > 0, "cada skill activa de %s tiene cooldown > 0" % class_id)
			_check(int(class_skill.power_percent) > 100, "cada skill activa de %s pega más que un golpe normal" % class_id)

	var skill := GameplayCatalog.class_active_skill(GameplayCatalog.CLASS_WARRIOR)
	var power: int = int(skill.power_percent)
	var sp_cost: int = int(skill.sp_cost)

	# 2) Daño escalado + consumo EXACTO de SP. Dos mundos idénticos con el mismo RNG
	# sembrado: el golpe normal y la habilidad tiran el MISMO daño base, así que la
	# habilidad = base * power/100 exacto (y > golpe normal porque power > 100).
	var world_a := AuthoritativeGameplay.new()
	var hero_a = GameplayCharacterState.create_warrior(3101, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_a.add_character(hero_a).ok, "skill: héroe de referencia entra")
	_equip_starter_sword(hero_a)
	_check(world_a.spawn_mob(310_101, GameplayCatalog.MOB_WILD_DOG, 1, hero_a.position + Vector2i(100, 0)).ok, "skill: perro de referencia aparece")
	_check(world_a.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero_a.character_id, 1, {"target_entity_id": 310_101}
	)).ok, "skill: perro de referencia seleccionable")
	var normal := world_a.process_command(_command(GameplayProtocolV1.ATTACK, hero_a.character_id, 2, {"target_entity_id": 310_101}))
	_check(normal.ok, "skill: golpe normal de referencia aterriza")
	var normal_damage: int = int(normal.data.damage)

	var world_b := AuthoritativeGameplay.new()
	var hero_b = GameplayCharacterState.create_warrior(3101, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_b.add_character(hero_b).ok, "skill: héroe de la habilidad entra")
	_equip_starter_sword(hero_b)
	_check(world_b.spawn_mob(310_101, GameplayCatalog.MOB_WILD_DOG, 1, hero_b.position + Vector2i(100, 0)).ok, "skill: perro de la habilidad aparece")
	var sp_before: int = hero_b.sp
	var used := world_b.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_b.character_id, 1,
		{"skill_vnum": int(skill.vnum), "target_entity_id": 310_101}
	))
	_check(used.ok, "skill: USE_SKILL aterriza")
	_check_equal(hero_b.sp, sp_before - sp_cost, "usar la skill consume EXACTAMENTE su coste de SP")
	_check_equal(int(used.data.damage), normal_damage * power / 100, "el daño de la skill = daño base melee * power/100")
	_check(int(used.data.damage) > normal_damage, "con power>100 la skill pega más que el golpe normal")
	_check_equal(int(used.data.sp), hero_b.sp, "la respuesta expone el SP restante")
	_check_equal(int(used.data.cooldown_ticks), int(skill.cooldown_ticks), "la respuesta expone el cooldown al cliente")
	_check(_event_seen(world_b.events, "skill_used"), "se registra el evento skill_used")

	# 3) Cooldown: un segundo uso inmediato (mismo tick) se rechaza aunque sobre SP.
	hero_b.sp = hero_b.max_sp
	var immediate := world_b.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_b.character_id, 2,
		{"skill_vnum": int(skill.vnum), "target_entity_id": 310_101}
	))
	_check_equal(immediate.code, "SKILL_ON_COOLDOWN", "un segundo uso inmediato respeta el cooldown")
	# Tras transcurrir el cooldown vuelve a estar disponible (héroe/mob saneados para
	# aislar la lógica de cooldown del combate por ticks).
	world_b.advance_ticks(int(skill.cooldown_ticks))
	hero_b.hp = hero_b.max_hp
	hero_b.is_dead = false
	hero_b.respawn_at_tick = 0
	hero_b.sp = hero_b.max_sp
	if not world_b.mobs[310_101].alive:
		world_b.mobs[310_101].alive = true
		world_b.mobs[310_101].hp = world_b.mobs[310_101].max_hp
	var ready := world_b.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_b.character_id, 3,
		{"skill_vnum": int(skill.vnum), "target_entity_id": 310_101}
	))
	_check(ready.ok, "tras el cooldown la skill vuelve a estar disponible")

	# 4) SP insuficiente: con SP por debajo del coste la skill se rechaza sin gastar.
	var world_sp := AuthoritativeGameplay.new()
	var hero_sp = GameplayCharacterState.create_warrior(3102, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_sp.add_character(hero_sp).ok, "skill: héroe sin SP entra")
	_equip_starter_sword(hero_sp)
	_check(world_sp.spawn_mob(310_201, GameplayCatalog.MOB_WILD_DOG, 1, hero_sp.position + Vector2i(100, 0)).ok, "skill: perro sin-SP aparece")
	hero_sp.sp = sp_cost - 1
	var mob_hp_before: int = world_sp.mobs[310_201].hp
	var poor := world_sp.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_sp.character_id, 1,
		{"skill_vnum": int(skill.vnum), "target_entity_id": 310_201}
	))
	_check_equal(poor.code, "NOT_ENOUGH_SP", "sin SP suficiente la skill se rechaza")
	_check_equal(hero_sp.sp, sp_cost - 1, "un rechazo por SP no gasta SP")
	_check_equal(world_sp.mobs[310_201].hp, mob_hp_before, "un rechazo por SP no hace daño")

	# 5) Skill de otra clase: un guerrero no puede lanzar la skill del asesino.
	var world_cls := AuthoritativeGameplay.new()
	var hero_cls = GameplayCharacterState.create_warrior(3103, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_cls.add_character(hero_cls).ok, "skill: héroe de clase entra")
	_check(world_cls.spawn_mob(310_301, GameplayCatalog.MOB_WILD_DOG, 1, hero_cls.position + Vector2i(100, 0)).ok, "skill: perro de clase aparece")
	var wrong := world_cls.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_cls.character_id, 1,
		{"skill_vnum": GameplayCatalog.SKILL_ASSASSIN_EMBOSCADA, "target_entity_id": 310_301}
	))
	_check_equal(wrong.code, "SKILL_WRONG_CLASS", "un guerrero no puede usar la skill del asesino")

	# 6) La skill mata al mob y dispara la ruta de muerte real (drop del mob).
	var world_kill := AuthoritativeGameplay.new()
	var hero_kill = GameplayCharacterState.create_warrior(3104, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_kill.add_character(hero_kill).ok, "skill: héroe verdugo entra")
	_equip_starter_sword(hero_kill)
	_check(world_kill.spawn_mob(310_401, GameplayCatalog.MOB_WILD_DOG, 1, hero_kill.position + Vector2i(100, 0)).ok, "skill: perro verdugo aparece")
	# El perro queda a poca vida: la habilidad lo remata en un uso.
	world_kill.mobs[310_401].hp = 5
	var kill := world_kill.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_kill.character_id, 1,
		{"skill_vnum": int(skill.vnum), "target_entity_id": 310_401}
	))
	_check(kill.ok, "skill: el remate aterriza")
	_check(bool(kill.data.killed), "la habilidad mata al mob")
	_check(not world_kill.mobs[310_401].alive, "el mob rematado por la skill queda muerto")
	_check(int(kill.data.drop_entity_id) > 0, "matar con la skill genera un drop")
	_check(
		world_kill.drops.has(int(kill.data.drop_entity_id)),
		"el drop de la muerte por skill existe en el mundo"
	)
	_check_equal(
		int(world_kill.drops[int(kill.data.drop_entity_id)].vnum),
		GameplayCatalog.ITEM_RED_POTION_SMALL,
		"el drop es el ítem canónico del Perro Salvaje"
	)

	# 7) La SEGUNDA skill activa del guerrero también consume EXACTAMENTE su SP y hace
	# daño escalado por su PROPIO power. Mismo patrón de dos mundos con RNG sembrado que
	# la sección 2: el golpe normal y la 2ª skill tiran el MISMO daño base, así que la
	# 2ª skill = base * power2/100 exacto (y > golpe normal porque power2 > 100).
	var second := GameplayCatalog.class_active_skills(GameplayCatalog.CLASS_WARRIOR)[1]
	_check(int(second.vnum) != int(skill.vnum), "la 2ª skill del guerrero es distinta de la 1ª")
	var power2: int = int(second.power_percent)
	var sp_cost2: int = int(second.sp_cost)

	var world_c := AuthoritativeGameplay.new()
	var hero_c = GameplayCharacterState.create_warrior(3105, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_c.add_character(hero_c).ok, "skill2: héroe de referencia entra")
	_equip_starter_sword(hero_c)
	_check(world_c.spawn_mob(310_501, GameplayCatalog.MOB_WILD_DOG, 1, hero_c.position + Vector2i(100, 0)).ok, "skill2: perro de referencia aparece")
	_check(world_c.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero_c.character_id, 1, {"target_entity_id": 310_501}
	)).ok, "skill2: perro de referencia seleccionable")
	var normal_c := world_c.process_command(_command(GameplayProtocolV1.ATTACK, hero_c.character_id, 2, {"target_entity_id": 310_501}))
	_check(normal_c.ok, "skill2: golpe normal de referencia aterriza")
	var normal_damage2: int = int(normal_c.data.damage)

	var world_d := AuthoritativeGameplay.new()
	var hero_d = GameplayCharacterState.create_warrior(3105, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_d.add_character(hero_d).ok, "skill2: héroe de la 2ª habilidad entra")
	_equip_starter_sword(hero_d)
	_check(world_d.spawn_mob(310_501, GameplayCatalog.MOB_WILD_DOG, 1, hero_d.position + Vector2i(100, 0)).ok, "skill2: perro de la 2ª habilidad aparece")
	var sp_before2: int = hero_d.sp
	var used2 := world_d.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_d.character_id, 1,
		{"skill_vnum": int(second.vnum), "target_entity_id": 310_501}
	))
	_check(used2.ok, "skill2: USE_SKILL de la 2ª habilidad aterriza")
	_check_equal(hero_d.sp, sp_before2 - sp_cost2, "usar la 2ª skill consume EXACTAMENTE su coste de SP")
	_check_equal(int(used2.data.damage), normal_damage2 * power2 / 100, "el daño de la 2ª skill = daño base melee * power2/100")
	_check(int(used2.data.damage) > normal_damage2, "con power>100 la 2ª skill pega más que el golpe normal")
	_check_equal(int(used2.data.cooldown_ticks), int(second.cooldown_ticks), "la respuesta expone el cooldown de la 2ª skill")
	_check(_event_seen(world_d.events, "skill_used"), "se registra el evento skill_used de la 2ª skill")

	# 8) La 2ª skill también respeta la barrera de clase: un guerrero no puede lanzar la
	# 2ª skill del asesino (SKILL_WRONG_CLASS), igual que con la 1ª.
	var world_wrong2 := AuthoritativeGameplay.new()
	var hero_wrong2 = GameplayCharacterState.create_warrior(3106, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world_wrong2.add_character(hero_wrong2).ok, "skill2: héroe de clase entra")
	_check(world_wrong2.spawn_mob(310_601, GameplayCatalog.MOB_WILD_DOG, 1, hero_wrong2.position + Vector2i(100, 0)).ok, "skill2: perro de clase aparece")
	var wrong2 := world_wrong2.process_command(_command(
		GameplayProtocolV1.USE_SKILL, hero_wrong2.character_id, 1,
		{"skill_vnum": GameplayCatalog.SKILL_ASSASSIN_ATAQUE_RAPIDO, "target_entity_id": 310_601}
	))
	_check_equal(wrong2.code, "SKILL_WRONG_CLASS", "un guerrero no puede usar la 2ª skill del asesino")


func _test_full_authoritative_traversal() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(1001, GameplayCatalog.EMPIRE_SHINSOO)
	var observer = GameplayCharacterState.create_warrior(1002, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "hero joins gameplay domain")
	_check(world.add_character(observer).ok, "second player joins gameplay domain")
	var town: Vector2i = hero.position
	var guard_position: Vector2i = town + Vector2i(50, 0)
	var shop_position: Vector2i = town + Vector2i(80, 0)
	var mob_position: Vector2i = town + Vector2i(100, 0)
	_check(world.spawn_npc(20_354_001, GameplayCatalog.NPC_CITY_GUARD, 1, guard_position).ok, "original City Guard NPC spawns")
	_check(world.spawn_npc(9_003_001, GameplayCatalog.NPC_GENERAL_STORE, 1, shop_position).ok, "original General Store NPC spawns")
	_check(world.spawn_mob(101_001, GameplayCatalog.MOB_WILD_DOG, 1, mob_position).ok, "original Wild Dog mob spawns")

	# El guerrero afronta al perro con la espada equipada desde el arranque: con la
	# fórmula real el golpe a puño nivel 1 apenas hace daño y el perro no muere en un
	# bound acotado. La espada viene puesta de create_warrior.
	_check(
		hero.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"hero starts the intro fight with the sword equipped"
	)

	var sequence := 1
	var result := world.process_command(_command(
		GameplayProtocolV1.QUEST_INTERACT,
		hero.character_id,
		sequence,
		{"npc_entity_id": 20_354_001}
	))
	sequence += 1
	_check(result.ok, "talking to City Guard starts intro quest")
	_check_equal(hero.quest_flags["main_quest_lv1.stage"], 1, "intro quest stage is real state")

	result = world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET,
		hero.character_id,
		sequence,
		{"target_entity_id": 101_001}
	))
	sequence += 1
	_check(result.ok, "player selects authoritative mob target")

	var first_attack := _command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": 101_001})
	result = world.process_command(first_attack)
	_check(result.ok, "in-range attack damages selected target")
	var hp_after_first_attack: int = world.mobs[101_001].hp
	_check(hp_after_first_attack < GameplayCatalog.WILD_DOG_MAX_HP, "mob HP mutates on server")
	var replay := world.process_command(first_attack)
	_check_equal(replay.code, "REPLAY_REJECTED", "identical attack replay is rejected")
	_check_equal(world.mobs[101_001].hp, hp_after_first_attack, "replayed attack cannot apply damage twice")
	sequence += 1

	result = world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence + 1, {"target_entity_id": 101_001}))
	_check_equal(result.code, "OUT_OF_ORDER_SEQUENCE", "sequence gap is rejected")
	result = world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": 101_001}))
	_check_equal(result.code, "ATTACK_COOLDOWN", "attack cooldown is authoritative")
	sequence += 1

	var last_drop_id := 0
	var combat_safety := 0
	while world.mobs[101_001].alive and combat_safety < 20:
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		result = world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": 101_001}))
		sequence += 1
		combat_safety += 1
		if result.ok and result.data.killed:
			last_drop_id = result.data.drop_entity_id
	_check(not world.mobs[101_001].alive, "combat reaches authoritative mob death")
	_check(combat_safety < 20, "combat terminates within deterministic bound")
	_check(last_drop_id > 0, "mob death creates a unique drop id")
	# El perro suelta el ítem y, además, una pila de yang (mob_proto gold_min/max).
	var drops_after_kill: int = world.drops.size()
	_check(drops_after_kill >= 1, "mob death drops its item (gold is a 20% roll)")
	_check_equal(world.drops[last_drop_id].vnum, GameplayCatalog.ITEM_RED_POTION_SMALL, "Wild Dog Alpha drop is original red potion vnum")
	_check_equal(String(world.drops[last_drop_id].kind), "item", "the tracked drop id is the item drop")
	_check(hero.hp < hero.max_hp, "mob AI attacked hero during combat ticks")
	_check_equal(hero.quest_flags["main_quest_lv1.stage"], 2, "Wild Dog kill advances intro quest")
	_check(hero.quest_flags["main_quest_lv1.completed"], "intro quest completes with persisted flag")
	_check_equal(hero.quest_flags["main_quest_lv1.wild_dogs"], 1, "quest kill counter is bounded")

	# Atacar el CADÁVER explícitamente (el cliente manda el dwVID en el paquete):
	# el servidor lo ignora en silencio como battle_is_attackable (battle.cpp:60-64
	# IsDead => false): swing al aire, sin daño ni drop duplicado.
	world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
	result = world.process_command(_command(GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": 101_001}))
	sequence += 1
	_check(result.ok and not bool(result.data.hit), "dead target cannot be hit twice (air swing)")
	_check_equal(str(result.data.miss_code), "TARGET_NOT_ALIVE", "the corpse victim is silently ignored")
	_check_equal(world.drops.size(), drops_after_kill, "post-death attack cannot duplicate drop")
	_check(world.set_character_position_from_movement(
		hero.character_id,
		1,
		town + Vector2i(1000, 0)
	).ok, "trusted movement seam relocates hero inside map")
	result = world.process_command(_command(
		GameplayProtocolV1.PICKUP_DROP,
		hero.character_id,
		sequence,
		{"drop_entity_id": last_drop_id}
	))
	sequence += 1
	_check_equal(result.code, "PICKUP_OUT_OF_RANGE", "owner still cannot pick drop outside interaction range")
	_check(world.drops.has(last_drop_id), "out-of-range pickup leaves drop intact")
	# El drop está donde murió el perro, que el empuje del combo pudo desplazar; se
	# recoloca al héroe SOBRE el drop para el pickup en rango (antes se asumía en Town).
	var drop_pos: Vector2i = world.drops[last_drop_id].position
	_check(world.set_character_position_from_movement(hero.character_id, 1, drop_pos).ok, "trusted movement seam returns hero to the drop")

	var observer_pickup := _command(
		GameplayProtocolV1.PICKUP_DROP,
		observer.character_id,
		1,
		{"drop_entity_id": last_drop_id}
	)
	result = world.process_command(observer_pickup)
	_check_equal(result.code, "DROP_NOT_OWNED", "drop ownership excludes second player before expiry")
	_check(world.drops.has(last_drop_id), "failed foreign pickup leaves drop intact")

	var pickup := _command(
		GameplayProtocolV1.PICKUP_DROP,
		hero.character_id,
		sequence,
		{"drop_entity_id": last_drop_id}
	)
	result = world.process_command(pickup)
	_check(result.ok, "owner picks drop up in range")
	var potion_slot: int = result.data.inventory_slot
	_check_equal(hero.count_item(GameplayCatalog.ITEM_RED_POTION_SMALL), 1, "pickup materializes inventory item")
	_check(not world.drops.has(last_drop_id), "picked drop leaves active world")
	var duplicate_pickup := world.process_command(pickup)
	_check_equal(duplicate_pickup.code, "REPLAY_REJECTED", "pickup packet replay is rejected")
	sequence += 1
	result = world.process_command(_command(
		GameplayProtocolV1.PICKUP_DROP,
		hero.character_id,
		sequence,
		{"drop_entity_id": last_drop_id}
	))
	sequence += 1
	_check_equal(result.code, "DROP_ALREADY_CONSUMED", "new command cannot consume picked drop again")
	_check_equal(hero.count_item(GameplayCatalog.ITEM_RED_POTION_SMALL), 1, "duplicate pickup cannot duplicate inventory")

	var hp_before_potion: int = hero.hp
	var use_potion := _command(
		GameplayProtocolV1.USE_ITEM,
		hero.character_id,
		sequence,
		{"inventory_slot": potion_slot}
	)
	result = world.process_command(use_potion)
	_check(result.ok, "picked potion can be used")
	_check(hero.hp > hp_before_potion, "potion heals real HP")
	_check_equal(hero.count_item(GameplayCatalog.ITEM_RED_POTION_SMALL), 0, "use consumes exactly one potion")
	_check_equal(world.process_command(use_potion).code, "REPLAY_REJECTED", "use replay cannot heal twice")
	sequence += 1

	# Guarda la espada de combate para volver a probar compra + equipado desde una
	# mano libre (por la vía directa de estado, sin perturbar la secuencia).
	_check(
		hero.move_equipment_to_inventory(GameplayCatalog.EQUIPMENT_WEAPON).ok,
		"hero stows the starter sword before the shop test"
	)

	# El héroe camina hasta el General Store antes de comprar: el perro pudo morir
	# lejos por el empuje del combo (que varía con el daño del arma), así que la
	# compra NO debe depender de dónde quedó el drop, sino de estar en la tienda.
	_check(
		world.set_character_position_from_movement(hero.character_id, 1, shop_position).ok,
		"hero walks to the General Store before buying"
	)

	var gold_before_shop: int = hero.gold
	result = world.process_command(_command(
		GameplayProtocolV1.SHOP_BUY,
		hero.character_id,
		sequence,
		{
			"npc_entity_id": 9_003_001,
			"item_vnum": GameplayCatalog.ITEM_SWORD_PLUS_0,
			"count": 1,
		}
	))
	sequence += 1
	_check(result.ok, "General Store purchase succeeds in interaction range")
	_check_equal(hero.gold, gold_before_shop - GameplayCatalog.ALPHA_PLACEHOLDER_SWORD_SHOP_PRICE, "shop deducts gold once")
	var sword_slot: int = result.data.inventory_slot
	_check_equal(hero.item_at(sword_slot).vnum, GameplayCatalog.ITEM_SWORD_PLUS_0, "shop creates requested original sword vnum")

	result = world.process_command(_command(
		GameplayProtocolV1.EQUIP_ITEM,
		hero.character_id,
		sequence,
		{"inventory_slot": sword_slot}
	))
	sequence += 1
	_check(result.ok, "sword equips from bounded inventory")
	_check_equal(hero.equipment.weapon.vnum, GameplayCatalog.ITEM_SWORD_PLUS_0, "weapon slot holds equipped sword")
	_check(hero.item_at(sword_slot) == null, "equipping removes inventory instance")

	result = world.process_command(_command(
		GameplayProtocolV1.UNEQUIP_ITEM,
		hero.character_id,
		sequence,
		{"equipment_slot": GameplayCatalog.EQUIPMENT_WEAPON}
	))
	sequence += 1
	_check(result.ok, "equipped sword can be unequipped")
	sword_slot = result.data.inventory_slot
	_check(hero.equipment.weapon == null, "unequip clears equipment slot")
	result = world.process_command(_command(
		GameplayProtocolV1.EQUIP_ITEM,
		hero.character_id,
		sequence,
		{"inventory_slot": sword_slot}
	))
	sequence += 1
	_check(result.ok, "same unique sword can be equipped again")

	result = world.process_command(_command(
		GameplayProtocolV1.TRAVEL,
		hero.character_id,
		sequence,
		{"destination_map_id": 3}
	))
	sequence += 1
	_check(result.ok, "Shinsoo player travels City1 to City2")
	_check_equal(hero.map_id, 3, "travel changes authoritative map")
	_check_equal(hero.position, CityMapRules.default_spawn(3), "travel lands at City2 Town spawn")
	result = world.process_command(_command(
		GameplayProtocolV1.TRAVEL,
		hero.character_id,
		sequence,
		{"destination_map_id": 21}
	))
	sequence += 1
	_check_equal(result.code, "TRAVEL_NOT_ALLOWED", "travel cannot cross kingdom pairing")
	result = world.process_command(_command(
		GameplayProtocolV1.TRAVEL,
		hero.character_id,
		sequence,
		{"destination_map_id": 1}
	))
	sequence += 1
	_check(result.ok, "Shinsoo player travels City2 back to City1")
	_check_equal(hero.position, CityMapRules.default_spawn(1), "return travel lands at City1 Town spawn")

	var record: Dictionary = world.character_persisted_dict(hero.character_id)
	var restored := GameplayCharacterState.from_persisted_dict(record)
	_check(restored.ok, "complete gameplay state serializes under schema v1")
	_check(restored.value.quest_flags["main_quest_lv1.completed"], "quest completion survives persistence round-trip")
	_check_equal(restored.value.equipment.weapon.vnum, GameplayCatalog.ITEM_SWORD_PLUS_0, "equipment survives persistence round-trip")
	_check_equal(restored.value.gold, hero.gold, "shop gold survives persistence round-trip")
	_check_equal(restored.value.last_gameplay_sequence, sequence - 1, "replay watermark survives persistence round-trip")

	var ticks_until_mob_respawn := maxi(
		0,
		int(world.mobs[101_001].respawn_at_tick) - world.tick
	)
	world.advance_ticks(ticks_until_mob_respawn)
	_check(world.mobs[101_001].alive, "dead mob respawns on deterministic tick")
	_check_equal(world.mobs[101_001].hp, GameplayCatalog.WILD_DOG_MAX_HP, "respawn restores mob HP")
	_check_equal(world.mobs[101_001].position, mob_position, "respawn restores mob spawn position")

	# El perro es pasivo: el fixture fija al héroe como víctima (aggro por daño).
	world.mobs[101_001].target_character_id = hero.character_id
	var death_safety := 0
	while not hero.is_dead and death_safety < 1000:
		world.advance_ticks(1)
		death_safety += 1
	_check(hero.is_dead, "mob aggro AI can kill player through real tick damage")
	_check(death_safety < 1000, "player death occurs within deterministic bound")
	_check_equal(hero.hp, 0, "player death clamps HP to zero")
	var respawn_tick: int = hero.respawn_at_tick
	world.advance_ticks(maxi(0, respawn_tick - world.tick))
	_check(not hero.is_dead, "player automatically respawns after death delay")
	_check(hero.hp > 0, "respawn restores positive HP")
	_check_equal(hero.map_id, 1, "respawn keeps current kingdom city")
	_check_equal(hero.position, CityMapRules.default_spawn(1), "player respawns at Town position")
	_check(_event_seen(world.events, "mob_attack"), "event log proves mob AI attacks")
	_check(_event_seen(world.events, "player_died"), "event log proves player death")
	_check(_event_seen(world.events, "player_respawned"), "event log proves player respawn")


# Misión encadenada main_quest_lv1 -> main_quest_lv2. Recorre el flujo autoritativo
# completo: completar la lv1 matando el Perro, volver a hablar con el Guardián inicia
# la lv2, y matar M Lobos la completa con recompensa de oro + EXP. Determinista: el
# combate se acota curando al héroe cada iteración (no perturba el RNG de daño, sólo
# lo mantiene vivo para aislar la lógica de misión).
func _test_main_quest_lv2_chain() -> void:
	var world := AuthoritativeGameplay.new()
	var hero = GameplayCharacterState.create_warrior(2001, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(hero).ok, "lv2-chain hero joins gameplay domain")
	var town: Vector2i = hero.position
	var guard_id := 20_354_777
	_check(
		world.spawn_npc(guard_id, GameplayCatalog.NPC_CITY_GUARD, 1, town + Vector2i(50, 0)).ok,
		"lv2-chain City Guard spawns"
	)
	# La espada inicial acota el combate; viene equipada desde create_warrior.
	_check(
		hero.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"lv2-chain hero starts with the sword equipped"
	)

	var sequence := 1
	# lv1: hablar con el Guardián inicia la misión introductoria.
	var start_lv1 := world.process_command(_command(
		GameplayProtocolV1.QUEST_INTERACT, hero.character_id, sequence, {"npc_entity_id": guard_id}
	))
	sequence += 1
	_check(start_lv1.ok, "talking to Guard starts lv1")
	_check_equal(
		int(start_lv1.data.objective_mob_vnum),
		GameplayCatalog.MOB_WILD_DOG,
		"lv1 objective mob is the Wild Dog"
	)

	# Matar un Perro Salvaje completa la lv1 y concede su recompensa de oro.
	var dog_id := 101_777
	_check(
		world.spawn_mob(dog_id, GameplayCatalog.MOB_WILD_DOG, 1, town + Vector2i(120, 0)).ok,
		"lv1 Wild Dog spawns"
	)
	var gold_before_lv1: int = hero.gold
	sequence = _grind_kill(world, hero, dog_id, sequence, "lv1 dog")
	_check_equal(hero.quest_flags["main_quest_lv1.stage"], 2, "killing the Wild Dog completes lv1")
	_check(hero.quest_flags["main_quest_lv1.completed"], "lv1 completed flag is set")
	_check(
		hero.gold >= gold_before_lv1 + GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REWARD_GOLD,
		"lv1 grants its gold reward"
	)
	_check_equal(
		hero.quest_flags["main_quest_lv2.stage"], 0, "lv2 stays unstarted until Guard is met again"
	)

	# El combate desplaza al héroe (paso del combo en hits Y misses al aire): se le
	# recoloca en Town con el seam de confianza antes de volver a hablar con el NPC.
	_check(
		world.set_character_position_from_movement(hero.character_id, 1, town).ok,
		"lv2-chain hero returns to Town after the lv1 grind"
	)
	# Encadenado: volver a hablar con el Guardián (mismo NPC) inicia la lv2.
	var start_lv2 := world.process_command(_command(
		GameplayProtocolV1.QUEST_INTERACT, hero.character_id, sequence, {"npc_entity_id": guard_id}
	))
	sequence += 1
	_check(start_lv2.ok, "talking to Guard after lv1 starts lv2")
	_check_equal(String(start_lv2.data.quest), "main_quest_lv2", "chained interact returns lv2")
	_check_equal(
		int(start_lv2.data.objective_mob_vnum),
		GameplayCatalog.MOB_WOLF,
		"lv2 objective mob is the Wolf (vnum 102)"
	)
	_check_equal(hero.quest_flags["main_quest_lv2.stage"], 1, "lv2 is active after chained interact")

	# Con la lv2 en curso, re-hablar con el Guardián se rechaza (fail-closed).
	var re_lv2 := world.process_command(_command(
		GameplayProtocolV1.QUEST_INTERACT, hero.character_id, sequence, {"npc_entity_id": guard_id}
	))
	sequence += 1
	_check_equal(re_lv2.code, "QUEST_ALREADY_ACTIVE", "re-interacting with the active lv2 is rejected")

	# Matar M Lobos: los primeros M-1 sólo incrementan; el M-ésimo completa la lv2.
	var required: int = GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES
	var gold_before_lv2: int = hero.gold
	var exp_before_lv2: int = hero.experience
	for wolf_index in range(required):
		var wolf_id := 102_800 + wolf_index
		_check(
			world.spawn_mob(wolf_id, GameplayCatalog.MOB_WOLF, 1, town + Vector2i(100, 0)).ok,
			"lv2 Wolf %d spawns" % wolf_index
		)
		sequence = _grind_kill(world, hero, wolf_id, sequence, "lv2 wolf %d" % wolf_index)
		if wolf_index < required - 1:
			_check_equal(
				hero.quest_flags["main_quest_lv2.stage"], 1, "lv2 stays active before the last Wolf"
			)
			_check_equal(
				hero.quest_flags["main_quest_lv2.wolves"],
				wolf_index + 1,
				"lv2 counter increments once per Wolf"
			)
			_check(
				not hero.quest_flags["main_quest_lv2.completed"],
				"lv2 is not completed before the last Wolf"
			)
	_check_equal(hero.quest_flags["main_quest_lv2.stage"], 2, "the M-th Wolf completes lv2")
	_check(hero.quest_flags["main_quest_lv2.completed"], "lv2 completed flag is set")
	_check_equal(hero.quest_flags["main_quest_lv2.wolves"], required, "lv2 kill counter caps at M")
	_check(
		hero.gold >= gold_before_lv2 + GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REWARD_GOLD,
		"lv2 grants its gold reward"
	)
	_check(hero.experience > exp_before_lv2, "lv2 grants an EXP reward")
	_check(
		_quest_completed_seen(world.events, "main_quest_lv2"),
		"lv2 completion emits a quest_completed event"
	)

	# El estado encadenado sobrevive el round-trip de persistencia del esquema actual.
	var restored := GameplayCharacterState.from_persisted_dict(hero.to_persisted_dict())
	_check(restored.ok, "chained quest state serializes under the current schema")
	_check(
		restored.value.quest_flags["main_quest_lv2.completed"],
		"lv2 completion survives the persistence round-trip"
	)


# Selecciona un mob y lo golpea hasta matarlo dentro de un bound determinista. Cura al
# héroe al inicio de cada iteración para que el combate no lo mate (aísla la lógica de
# misión de la de combate/muerte). Devuelve la siguiente secuencia libre.
func _grind_kill(world, hero, mob_id: int, sequence: int, label: String) -> int:
	# El combate previo pudo desplazar al héroe (paso del combo en hits y misses):
	# se le recoloca junto al mob con el seam de confianza para aislar la caza.
	var stalk: Vector2i = world.mobs[mob_id].position - Vector2i(100, 0)
	_check(
		world.set_character_position_from_movement(hero.character_id, hero.map_id, stalk).ok,
		"%s: hero stalks next to the mob" % label
	)
	var select: Dictionary = world.process_command(_command(
		GameplayProtocolV1.SELECT_TARGET, hero.character_id, sequence, {"target_entity_id": mob_id}
	))
	sequence += 1
	_check(select.ok, "%s: authoritative target selected" % label)
	var safety := 0
	var killed := false
	while world.mobs[mob_id].alive and safety < 80:
		hero.hp = hero.max_hp
		hero.is_dead = false
		hero.respawn_at_tick = 0
		world.advance_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
		var attack: Dictionary = world.process_command(_command(
			GameplayProtocolV1.ATTACK, hero.character_id, sequence, {"target_entity_id": mob_id}
		))
		sequence += 1
		safety += 1
		if attack.ok and bool(attack.data.killed):
			killed = true
			break
	_check(killed, "%s: mob dies within the deterministic bound" % label)
	return sequence


func _quest_completed_seen(events: Array[Dictionary], quest: String) -> bool:
	for event in events:
		if event.type == "quest_completed" and String(event.get("quest", "")) == quest:
			return true
	return false


func _equip_starter_sword(hero) -> void:
	# El héroe ya arranca con la espada inicial EQUIPADA (create_character); esta
	# función solo lo verifica para las pruebas de combate que la usaban.
	_check(
		hero.equipment.get(GameplayCatalog.EQUIPMENT_WEAPON) != null,
		"el héroe arranca con la espada inicial equipada"
	)


func _command(type_name: String, character_id: int, sequence: int, fields: Dictionary = {}) -> Dictionary:
	return GameplayProtocolV1.make_command(type_name, character_id, sequence, fields)


func _event_seen(events: Array[Dictionary], type_name: String) -> bool:
	for event in events:
		if event.type == type_name:
			return true
	return false


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)


func _check_equal(actual: Variant, expected: Variant, label: String) -> void:
	_checks += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [label, actual, expected])
