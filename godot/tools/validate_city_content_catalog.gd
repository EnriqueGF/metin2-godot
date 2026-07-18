extends SceneTree

const CityContentCatalog = preload("res://server/content/city_content_catalog.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")


func _init() -> void:
	var content_root := _argument_value(OS.get_cmdline_user_args(), "--content-root=")
	if content_root.is_empty():
		push_error("Expected --content-root=<generated/maps>")
		quit(2)
		return
	var catalog = CityContentCatalog.new()
	var collision = CollisionRegistry.new()
	if catalog.load_all(content_root) != OK or collision.load_all(content_root) != OK:
		quit(3)
		return
	if not catalog.is_loaded() or catalog.loaded_map_count() != 6:
		push_error("City content catalog did not load all six maps")
		quit(4)
		return
	if catalog.total_spawn_rule_count() != 4879:
		push_error("Unexpected canonical spawn-rule count: %d" % catalog.total_spawn_rule_count())
		quit(4)
		return
	for map_id in CityContentCatalog.TRAVEL_PAIRS:
		var spawn: Vector2i = catalog.town_spawn(map_id)
		var pair: int = catalog.paired_city_map(map_id)
		if (
			spawn != CityMapRules.default_spawn(map_id)
			or not collision.is_walkable_global(map_id, spawn)
			or CityContentCatalog.TRAVEL_PAIRS.get(pair, 0) != map_id
			or catalog.map_city_number(map_id) == catalog.map_city_number(pair)
			or catalog.map_empire(map_id) != catalog.map_empire(pair)
			or catalog.spawn_rules_for_map(map_id, true).is_empty()
		):
			push_error("City content invariant failed for map %d" % map_id)
			quit(4)
			return
	print(
		"METIN2_CITY_CONTENT_QUERY_OK maps=6 rules=%d travel_pairs=3"
		% catalog.total_spawn_rule_count()
	)
	quit(0)


static func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""
