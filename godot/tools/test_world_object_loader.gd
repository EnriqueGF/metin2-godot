extends SceneTree

const WorldObjectLoader = preload("res://client/world/world_object_loader.gd")


func _initialize() -> void:
	var loader := WorldObjectLoader.new()
	root.add_child(loader)
	var manifest := {
		"schema_version": 1,
		"source": {"city_map": {"map_name": "fixture_map"}},
		"summary": {"instances": 3},
		"catalog": [
			{"crc": 11},
			{"crc": 22},
			{"crc": 33},
		],
		"instances": [
			fixture_instance("1:000000:000", 11, "Building", Vector3(1, 2, 3), 90.0),
			fixture_instance("1:000000:001", 22, "Tree", Vector3(4, 5, 6), 0.0),
			fixture_instance("1:000000:002", 33, "Effect", Vector3(7, 8, 9), 0.0),
		],
	}
	var error := loader.load_manifest_data(manifest, "fixture_map", true)
	if error != OK:
		fail("valid fixture was rejected: %d" % error)
		return
	if loader.placeholder_count != 3:
		fail("placeholder count mismatch")
		return
	if loader.get_child_count() != 3:
		fail("expected one MultiMesh group per property type")
		return
	for child: Node in loader.get_children():
		if not child is MultiMeshInstance3D:
			fail("placeholder group is not MultiMeshInstance3D")
			return
		if not bool(child.get_meta("migration_placeholder", false)):
			fail("placeholder group is missing its explicit migration marker")
			return
	print("METIN2_WORLD_OBJECT_TEST_OK instances=3 groups=3")
	quit(0)


func fixture_instance(
	stable_id: String,
	crc: int,
	property_type: String,
	position: Vector3,
	heading: float,
) -> Dictionary:
	return {
		"id": stable_id,
		"crc": crc,
		"property_type": property_type,
		"godot_position_meters": [position.x, position.y, position.z],
		"source_rotation_yaw_pitch_roll_degrees": [0.0, 0.0, heading],
	}


func fail(message: String) -> void:
	push_error(message)
	quit(1)
