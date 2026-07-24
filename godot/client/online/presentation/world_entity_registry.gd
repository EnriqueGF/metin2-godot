class_name OnlineWorldEntityRegistry
extends Node3D

const CitySourceTransform = preload("res://client/online/world/source_transform.gd")
const WorldEntityPresenter = preload(
	"res://client/online/presentation/world_entity_presenter.gd"
)

signal map_changed(previous_map_id: int, map_id: int)
signal entity_added(kind: String, entity_id: int, presenter: Node3D)
signal entity_removed(kind: String, entity_id: int, vnum: int)
## Reemite el daño de un mob (para su sonido de daño específico).
signal mob_damaged(vnum: int)
## Un mob pasó de vivo a muerto entre snapshots (momento de la muerte visible).
signal mob_died(vnum: int)
## Un mob empujado terminó su deslizamiento (golpe contra el suelo).
signal mob_knocked_down(vnum: int)

var active_map_id := 0
var last_snapshot_sequence := 0
var entities: Dictionary = {
	"mob": {},
	"npc": {},
	"drop": {},
}
var height_resolver := Callable()


func set_height_resolver(resolver: Callable) -> void:
	height_resolver = resolver


func apply_gameplay_snapshot(snapshot: Dictionary) -> Dictionary:
	if str(snapshot.get("type", "")) != "gameplay_snapshot":
		return {"ok": false, "code": "INVALID_GAMEPLAY_SNAPSHOT"}
	var sequence := int(snapshot.get("sequence", 0))
	var map_id := int(snapshot.get("map_id", 0))
	if sequence <= last_snapshot_sequence or map_id <= 0:
		return {"ok": false, "code": "STALE_GAMEPLAY_PRESENTATION"}
	if map_id != active_map_id:
		var previous_map_id := active_map_id
		clear_entities()
		active_map_id = map_id
		map_changed.emit(previous_map_id, map_id)
	last_snapshot_sequence = sequence
	for mapping: Dictionary in [
		{"kind": "mob", "field": "mobs"},
		{"kind": "npc", "field": "npcs"},
		{"kind": "drop", "field": "drops"},
	]:
		var result := _reconcile_kind(
			str(mapping.kind), snapshot.get(str(mapping.field), []), map_id
		)
		if not result.ok:
			return result
	return {
		"ok": true,
		"code": "OK",
		"map_id": active_map_id,
		"entity_count": entity_count(),
	}


func selection_record(node: Node3D) -> Dictionary:
	if node == null or not is_instance_valid(node) or not node.has_method("selection_record"):
		return {}
	var value: Variant = node.call("selection_record")
	return value if typeof(value) == TYPE_DICTIONARY else {}


func presenter_for(kind: String, entity_id: int) -> Node3D:
	return entities.get(kind, {}).get(entity_id) as Node3D


## Presentador del mob VIVO más cercano a una posición source (o null si no hay).
## Lo usa el root para animar el ataque del mob que acaba de golpear al jugador.
func nearest_alive_mob(position_x: int, position_y: int) -> Node3D:
	var best: Node3D = null
	var best_distance := INF
	for entity_id: Variant in entities["mob"]:
		var presenter := entities["mob"][entity_id] as Node3D
		if presenter == null or not is_instance_valid(presenter):
			continue
		var mob_record: Dictionary = presenter.call("selection_record")
		if not bool(mob_record.get("alive", false)):
			continue
		var dx := float(int(mob_record.get("position_x", 0)) - position_x)
		var dy := float(int(mob_record.get("position_y", 0)) - position_y)
		var distance := dx * dx + dy * dy
		if distance < best_distance:
			best_distance = distance
			best = presenter
	return best


func entity_count() -> int:
	var count := 0
	for registry: Dictionary in entities.values():
		count += registry.size()
	return count


func clear_entities() -> void:
	for kind: String in entities:
		var registry: Dictionary = entities[kind]
		for entity_variant: Variant in registry.keys():
			_remove_entity(kind, int(entity_variant))
	last_snapshot_sequence = 0


func reset() -> void:
	clear_entities()
	active_map_id = 0


func _reconcile_kind(kind: String, records: Variant, map_id: int) -> Dictionary:
	if typeof(records) != TYPE_ARRAY:
		return {"ok": false, "code": "INVALID_ENTITY_RECORDS"}
	var registry: Dictionary = entities[kind]
	var visible: Dictionary = {}
	for record_variant: Variant in records:
		if typeof(record_variant) != TYPE_DICTIONARY:
			return {"ok": false, "code": "INVALID_ENTITY_RECORD"}
		var record: Dictionary = record_variant
		var entity_id := int(record.get("entity_id", 0))
		if entity_id <= 0 or visible.has(entity_id):
			return {"ok": false, "code": "DUPLICATE_ENTITY_RECORD"}
		visible[entity_id] = true
		var presenter := registry.get(entity_id) as Node3D
		if presenter == null:
			presenter = WorldEntityPresenter.new()
			if not presenter.call("configure", record):
				presenter.free()
				return {"ok": false, "code": "ENTITY_PRESENTER_REJECTED"}
			registry[entity_id] = presenter
			add_child(presenter)
			if presenter.has_signal("took_damage"):
				presenter.took_damage.connect(func(hit_vnum: int) -> void: mob_damaged.emit(hit_vnum))
			if presenter.has_signal("died"):
				presenter.died.connect(func(dead_vnum: int) -> void: mob_died.emit(dead_vnum))
			if presenter.has_signal("knocked_down"):
				presenter.knocked_down.connect(func(kd_vnum: int) -> void: mob_knocked_down.emit(kd_vnum))
			entity_added.emit(kind, entity_id, presenter)
		var position := _record_to_godot(map_id, record)
		if not presenter.call("apply_authoritative_record", record, position):
			return {"ok": false, "code": "ENTITY_PRESENTATION_REJECTED"}
	for entity_variant: Variant in registry.keys():
		var entity_id := int(entity_variant)
		if not visible.has(entity_id):
			_remove_entity(kind, entity_id)
	return {"ok": true, "code": "OK"}


func _record_to_godot(map_id: int, record: Dictionary) -> Vector3:
	var source_position := Vector2i(int(record.position_x), int(record.position_y))
	var height := 0.0
	if height_resolver.is_valid():
		var resolved: Variant = height_resolver.call(map_id, source_position)
		if typeof(resolved) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(resolved)):
			height = float(resolved)
	return CitySourceTransform.source_global_to_godot(map_id, source_position, height)


func _remove_entity(kind: String, entity_id: int) -> void:
	var registry: Dictionary = entities[kind]
	var presenter := registry.get(entity_id) as Node3D
	if presenter == null:
		return
	# Se captura el vnum antes de liberar el presentador para que el sonido de
	# muerte pueda ser el específico del mob (monster/<mob>/dead_*.wav).
	var vnum := int(presenter.get("vnum")) if presenter.get("vnum") != null else 0
	registry.erase(entity_id)
	remove_child(presenter)
	presenter.free()
	entity_removed.emit(kind, entity_id, vnum)
