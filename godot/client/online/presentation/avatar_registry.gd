class_name OnlineAvatarRegistry
extends Node3D

const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const LocalAvatarPresenter = preload("res://client/controls/local_avatar_presenter.gd")
const RemoteAvatarPresenter = preload(
	"res://client/online/presentation/remote_avatar_presenter.gd"
)
const CitySourceTransform = preload("res://client/online/world/source_transform.gd")

signal local_avatar_available(avatar: CharacterBody3D)
signal map_changed(previous_map_id: int, map_id: int)
signal remote_avatar_added(entity_id: int, avatar: Node3D)
signal remote_avatar_removed(entity_id: int)

var local_character_id := 0
# Clase canónica del personaje local, fijada al seleccionarlo. El avatar local se
# construye con el modelo de esta clase. Los remotos derivan la suya del class_id
# que ahora transporta cada record del world_snapshot (ver RemoteAvatarPresenter).
var local_class_id := "warrior"
var local_entity_id := 0
var active_map_id := 0
var last_snapshot_sequence := 0
var local_avatar: CharacterBody3D
var remote_avatars: Dictionary = {}
var height_resolver := Callable()


func configure_local_character(character_id: int, class_id: String = "warrior") -> bool:
	if character_id <= 0:
		return false
	if local_character_id != 0 and local_character_id != character_id:
		clear_avatars()
	local_character_id = character_id
	local_class_id = class_id
	return true


func set_height_resolver(resolver: Callable) -> void:
	height_resolver = resolver


func apply_world_snapshot(snapshot: Dictionary) -> Dictionary:
	var validation := ProtocolV1.validate_snapshot(snapshot)
	if not validation.ok:
		return {"ok": false, "code": validation.code}
	var normalized: Dictionary = validation.value
	var snapshot_sequence := int(normalized.sequence)
	if snapshot_sequence <= last_snapshot_sequence:
		return {"ok": false, "code": "STALE_SNAPSHOT"}
	if local_character_id <= 0:
		return {"ok": false, "code": "LOCAL_CHARACTER_NOT_CONFIGURED"}

	var local_record: Dictionary = {}
	var seen_entities: Dictionary = {}
	for player_variant: Variant in normalized.players:
		var player: Dictionary = player_variant
		var entity_id := int(player.entity_id)
		if seen_entities.has(entity_id):
			return {"ok": false, "code": "DUPLICATE_ENTITY"}
		seen_entities[entity_id] = true
		if int(player.character_id) == local_character_id:
			if not local_record.is_empty():
				return {"ok": false, "code": "DUPLICATE_LOCAL_CHARACTER"}
			local_record = player
	if local_record.is_empty():
		return {"ok": false, "code": "LOCAL_PLAYER_MISSING"}

	last_snapshot_sequence = snapshot_sequence
	var next_map_id := int(local_record.map_id)
	var map_was_changed := active_map_id != 0 and active_map_id != next_map_id
	if next_map_id != active_map_id:
		var previous_map_id := active_map_id
		active_map_id = next_map_id
		_clear_remote_avatars()
		map_changed.emit(previous_map_id, active_map_id)

	if local_avatar == null:
		local_avatar = LocalAvatarPresenter.new()
		local_avatar.name = "LocalAvatar_%d" % local_character_id
		# Fija la clase ANTES de entrar al árbol: el _ready() del presentador
		# construye el actor con el modelo de cuerpo de la clase seleccionada.
		local_avatar.set("class_id", local_class_id)
		add_child(local_avatar)
		local_avatar_available.emit(local_avatar)
	local_entity_id = int(local_record.entity_id)
	var local_position := _record_to_godot(local_record)
	var local_ack := int(local_record.ack_sequence)
	if not local_avatar.apply_authoritative_snapshot(local_position, local_ack):
		return {"ok": false, "code": "LOCAL_SNAPSHOT_REJECTED"}
	# El servidor solo dicta la orientación cuando el avatar no se mueve en
	# local; durante el movimiento manda la predicción suave del presentador.
	local_avatar.set_authoritative_yaw(
		CitySourceTransform.rotation_tenths_to_godot_yaw(
			int(local_record.rotation_tenths)
		)
	)

	var visible_remote_entities: Dictionary = {}
	for player_variant: Variant in normalized.players:
		var player: Dictionary = player_variant
		if int(player.character_id) == local_character_id:
			continue
		if int(player.map_id) != active_map_id:
			continue
		var entity_id := int(player.entity_id)
		visible_remote_entities[entity_id] = true
		var remote := remote_avatars.get(entity_id) as Node3D
		if remote == null:
			remote = RemoteAvatarPresenter.new()
			# El world_snapshot ya transporta la clase canónica del remoto: se pasa al
			# presentador para que construya el modelo de su clase (igual que el local).
			remote.call(
				"configure",
				entity_id,
				int(player.character_id),
				str(player.class_id),
			)
			remote_avatars[entity_id] = remote
			add_child(remote)
			remote_avatar_added.emit(entity_id, remote)
		remote.call(
			"apply_authoritative_snapshot",
			_record_to_godot(player),
			CitySourceTransform.rotation_tenths_to_godot_yaw(
				int(player.rotation_tenths)
			),
			snapshot_sequence,
			map_was_changed,
		)

	for entity_variant: Variant in remote_avatars.keys():
		var entity_id := int(entity_variant)
		if not visible_remote_entities.has(entity_id):
			_remove_remote_avatar(entity_id)
	return {
		"ok": true,
		"code": "OK",
		"map_id": active_map_id,
		"remote_count": remote_avatars.size(),
	}


func clear_avatars() -> void:
	_clear_remote_avatars()
	if local_avatar != null:
		remove_child(local_avatar)
		local_avatar.free()
	local_avatar = null
	local_entity_id = 0
	active_map_id = 0
	last_snapshot_sequence = 0


func _record_to_godot(record: Dictionary) -> Vector3:
	var map_id := int(record.map_id)
	var source_position := Vector2i(int(record.position_x), int(record.position_y))
	var presentation_height := 0.0
	if height_resolver.is_valid():
		var resolved: Variant = height_resolver.call(map_id, source_position)
		if typeof(resolved) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(resolved)):
			presentation_height = float(resolved)
	return CitySourceTransform.source_global_to_godot(
		map_id,
		source_position,
		presentation_height,
	)


func _clear_remote_avatars() -> void:
	for entity_variant: Variant in remote_avatars.keys():
		_remove_remote_avatar(int(entity_variant))


func _remove_remote_avatar(entity_id: int) -> void:
	var remote := remote_avatars.get(entity_id) as Node3D
	if remote == null:
		return
	remote_avatars.erase(entity_id)
	remove_child(remote)
	remote.free()
	remote_avatar_removed.emit(entity_id)
