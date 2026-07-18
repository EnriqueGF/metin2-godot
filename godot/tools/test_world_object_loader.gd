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
	# Un grupo por tipo, más el grupo de copa del sustituto de árbol.
	if loader.get_child_count() != 4:
		fail("expected one MultiMesh group per property type plus tree canopy")
		return
	var canopy_groups := 0
	for child: Node in loader.get_children():
		if str(child.name).begins_with("TEMP_Tree_canopy_"):
			canopy_groups += 1
	if canopy_groups != 1:
		fail("expected exactly one tree canopy substitute group")
		return
	for child: Node in loader.get_children():
		# Los efectos MSE se representan como nodos de partículas por
		# instancia; el resto de placeholders siguen siendo MultiMesh.
		if str(child.name).begins_with("TEMP_effect_"):
			if not bool(child.get_meta("migration_placeholder", false)):
				fail("effect substitute is missing its migration marker")
				return
			continue
		if not child is MultiMeshInstance3D:
			fail("placeholder group is not MultiMeshInstance3D")
			return
		if not bool(child.get_meta("migration_placeholder", false)):
			fail("placeholder group is missing its explicit migration marker")
			return

	var temporary_root := OS.get_cache_dir().path_join(
		"metin2-world-object-%d" % Time.get_ticks_usec()
	)
	var index_base := temporary_root.path_join("city-assets")
	var asset_base := temporary_root.path_join("assets")
	if DirAccess.make_dir_recursive_absolute(index_base) != OK:
		fail("could not create synthetic index directory")
		return
	if DirAccess.make_dir_recursive_absolute(asset_base) != OK:
		fail("could not create synthetic asset directory")
		return
	var glb_path := asset_base.path_join("fixture.glb")
	var glb_error := create_fixture_glb(glb_path)
	if glb_error != OK:
		fail("could not create synthetic GLB: %d" % glb_error)
		return
	var metadata_path := asset_base.path_join("metadata.json")
	var metadata_file := FileAccess.open(metadata_path, FileAccess.WRITE)
	if metadata_file == null:
		fail("could not create synthetic metadata")
		return
	metadata_file.store_string("{}\n")
	metadata_file.close()

	var mapped_manifest: Dictionary = manifest.duplicate(true)
	mapped_manifest["catalog"][0]["selected_resource"] = "fixture/model.gr2"
	var runtime_index := fixture_runtime_index(
		FileAccess.get_sha256(glb_path),
		FileAccess.get_sha256(metadata_path),
	)
	error = loader.load_manifest_data(
		mapped_manifest,
		"fixture_map",
		true,
		runtime_index,
		index_base,
	)
	if error != OK:
		fail("valid mapped fixture was rejected: %d" % error)
		return
	if loader.real_visual_count != 1 or loader.placeholder_count != 2:
		fail("mapped/placeholder partition mismatch")
		return
	if loader.mapped_asset_count != 1 or loader.loaded_asset_count != 1:
		fail("mapped GLB was not loaded exactly once")
		return

	var real_group: MultiMeshInstance3D = null
	for child: Node in loader.get_children():
		if bool(child.get_meta("runtime_asset", false)):
			if real_group != null:
				fail("synthetic GLB unexpectedly produced multiple real groups")
				return
			real_group = child as MultiMeshInstance3D
	if real_group == null or real_group.multimesh.instance_count != 1:
		fail("mapped real group is absent or has the wrong instance count")
		return
	# The dummy headless renderer does not round-trip MultiMesh transforms. Exercise the
	# exact composition used by the builder separately from the successful GLB import.
	var initial_result := loader._initial_placement_transform(
		runtime_index["assets"][0]["model"]["initial_placement"]
	)
	var mapped_transform := loader._compose_runtime_transform(
		mapped_manifest["instances"][0],
		initial_result["transform"],
		Transform3D.IDENTITY,
	)
	if not mapped_transform.origin.is_equal_approx(Vector3(1.0, 0.0, 3.0)):
		fail(
			"documented area/raw/initial transform composition was not applied: %s"
			% mapped_transform.origin
		)
		return

	error = loader.load_manifest_data(
		mapped_manifest,
		"fixture_map",
		true,
		runtime_index,
		index_base,
		"1".repeat(64),
	)
	if error == OK:
		fail("stale object-manifest hash was accepted by the runtime index")
		return
	if loader.get_child_count() != 0 or loader.placeholder_count != 0:
		fail("stale runtime index left partial visuals")
		return

	var broken_index: Dictionary = runtime_index.duplicate(true)
	broken_index["assets"][0]["glb_sha256"] = "0".repeat(64)
	error = loader.load_manifest_data(
		mapped_manifest,
		"fixture_map",
		true,
		broken_index,
		index_base,
	)
	if error == OK:
		fail("invalid mapped GLB hash fell back to a placeholder")
		return
	if loader.get_child_count() != 0 or loader.placeholder_count != 0:
		fail("failed mapped entry left partial visuals or placeholder fallback")
		return

	print(
		"METIN2_WORLD_OBJECT_TEST_OK legacy=3 mapped=1 placeholders=2 fail_closed=true"
	)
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


func create_fixture_glb(path: String) -> int:
	var scene := Node3D.new()
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = BoxMesh.new()
	scene.add_child(mesh_instance)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_scene(scene, state)
	if error == OK:
		error = document.write_to_filesystem(state, path)
	scene.free()
	return error


func fixture_runtime_index(glb_hash: String, metadata_hash: String) -> Dictionary:
	return {
		"schema": "metin2.city_runtime_asset_index",
		"schema_version": 1,
		"coordinate_policy": {
			"id": "raw_granny_rigid_v1",
			"source_units_per_meter": 100,
		},
		"source_manifests": [
			{
				"map_name": "fixture_map",
				"instances": 3,
				"path": "fixture_map/objects_manifest.json",
				"sha256": "0".repeat(64),
			},
		],
		"summary": {"assets": 1, "maps": 1, "object_instances": 3},
		"assets": [
			{
				"id": "fixture",
				"resource": "fixture/model.gr2",
				"crcs": [11],
				"glb_path": "../assets/fixture.glb",
				"glb_sha256": glb_hash,
				"metadata_path": "../assets/metadata.json",
				"metadata_sha256": metadata_hash,
				"model": {
					"initial_placement": {
						"flags": 1,
						"position": [0.0, 0.0, -200.0],
						"orientation": [0.0, 0.0, 0.0, 1.0],
						"scale_shear": [
							[1.0, 0.0, 0.0],
							[0.0, 1.0, 0.0],
							[0.0, 0.0, 1.0],
						],
					},
				},
			},
		],
	}


func fail(message: String) -> void:
	push_error(message)
	quit(1)
