extends SceneTree

## Vuelca las afirmaciones canónicas de GameplayCatalog a JSON para que
## tools/check_gameplay_parity.py las contraste contra los protos convertidos
## de la source (generated/gameplay/). Uso:
##   godot --headless --path godot --script res://tools/dump_gameplay_catalog.gd \
##     -- --output=/ruta/absoluta.json

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")


func _init() -> void:
	var output_path := _resolve_output_path()
	var payload := _build_payload()
	var directory := output_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(directory):
		DirAccess.make_dir_recursive_absolute(directory)
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file == null:
		push_error("CATALOG_DUMP_FAILED cannot write %s" % output_path)
		quit(1)
		return
	file.store_string(JSON.stringify(payload, "  ", true) + "\n")
	file.close()
	print("METIN2_CATALOG_DUMP_OK path=%s" % output_path)
	quit(0)


func _resolve_output_path() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--output="):
			return argument.trim_prefix("--output=")
	var repo_root := ProjectSettings.globalize_path("res://").path_join("..")
	return repo_root.path_join("generated/reports/gameplay-catalog-dump.json")


func _string_keyed(dictionary: Dictionary) -> Dictionary:
	var result := {}
	for key in dictionary:
		result[str(key)] = dictionary[key]
	return result


func _build_payload() -> Dictionary:
	return {
		"catalog_version": GameplayCatalog.CATALOG_VERSION,
		"class_base_stats": GameplayCatalog.CLASS_BASE_STATS,
		"hp_per_ht": GameplayCatalog.HP_PER_HT,
		"sp_per_iq": GameplayCatalog.SP_PER_IQ,
		"exp_table": Array(GameplayCatalog.EXP_TABLE),
		"exp_loss_percents": Array(GameplayCatalog.EXP_LOSS_PERCENTS),
		"percent_by_delta_level": GameplayCatalog.PERCENT_BY_DELTA_LEVEL.duplicate(),
		"mobs": _string_keyed(GameplayCatalog.MOBS),
		"metin_stone_vnums": GameplayCatalog.METIN_STONE_VNUMS,
		"items": _string_keyed(GameplayCatalog.ITEMS),
		"npcs": _string_keyed(GameplayCatalog.NPCS),
		"city_patrol_npc_vnums": GameplayCatalog.CITY_PATROL_NPC_VNUMS,
		"skills": _string_keyed(GameplayCatalog.SKILLS),
		"skill_ticks_per_second": GameplayCatalog.SKILL_TICKS_PER_SECOND,
		"general_store_offers": _string_keyed(GameplayCatalog.GENERAL_STORE_OFFERS),
	}
