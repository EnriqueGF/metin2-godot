extends SceneTree

# Pruebas de presentación de armaduras de cuerpo. Verifican que:
#  1) armor_model_for mapea cada vnum de armadura nuevo a su modelo de cuerpo.
#  2) el cuerpo base y cada modelo de armadura cargan (meshes_ok) con el set de
#     locomoción general_* compartido.
#  3) equipar una armadura en el WarriorActor intercambia el modelo de cuerpo,
#     re-adjunta el pelo y el arma equipada, y desequipar vuelve al cuerpo base.
# Uso:
#   godot --headless --path godot \
#     --script client/online/presentation/tests/run_presentation_tests.gd

const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_test_armor_model_mapping()
	_test_armor_models_load()
	await _test_actor_body_swap()
	if _failures.is_empty():
		print("METIN2_PRESENTATION_TESTS_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("PRESENTATION_TEST_FAILURE: %s" % failure)
	print("METIN2_PRESENTATION_TESTS_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(1)


func _test_armor_model_mapping() -> void:
	var expected := {
		GameplayCatalog.ITEM_ARMOR_MONK: "warrior_nahan",
		GameplayCatalog.ITEM_ARMOR_LION: "warrior_saja",
		GameplayCatalog.ITEM_ARMOR_BLUE_SCALE: "warrior_cheongrin",
	}
	for vnum in expected:
		_check_equal(
			GameplayCatalog.armor_model_for(int(vnum)),
			String(expected[vnum]),
			"armor_model_for(%d) mapea a su modelo de cuerpo" % int(vnum)
		)
	# Fail-closed: lo que no es armadura de cuerpo no mapea a modelo.
	_check_equal(GameplayCatalog.armor_model_for(0), "", "vnum 0 no mapea a modelo de cuerpo")


func _test_armor_models_load() -> void:
	# El cuerpo base y cada armadura cargan y comparten el set general_*.
	for model in ["warrior", "warrior_nahan", "warrior_saja", "warrior_cheongrin"]:
		var result: Dictionary = WarriorActor.load_model(model)
		var meshes_ok := bool(result.get("ok", false))
		_check(meshes_ok, "el modelo %s carga (meshes_ok)" % model)
		if not meshes_ok:
			continue
		var scene: PackedScene = result.get("scene")
		var instance: Node = scene.instantiate()
		var player := _find_animation_player(instance)
		_check(player != null, "el modelo %s trae AnimationPlayer" % model)
		if player != null:
			_check(player.has_animation("general_wait"), "el modelo %s tiene general_wait" % model)
			_check(player.has_animation("general_run"), "el modelo %s tiene general_run" % model)
		instance.free()


func _test_actor_body_swap() -> void:
	var world := Node3D.new()
	get_root().add_child(world)
	var actor := WarriorActor.new()
	world.add_child(actor)
	await process_frame
	_check(bool(actor.status.get("ok", false)), "el actor arranca con el cuerpo base")
	var base_path: String = actor._current_body_path
	# Arma equipada: debe re-adjuntarse tras el intercambio de cuerpo.
	actor.set_weapon(GameplayCatalog.ITEM_SWORD_PLUS_0)
	await process_frame
	var weapon_on_base := actor._weapon_attachment != null

	# Equipar la Armadura de Monje intercambia el cuerpo por warrior_nahan.
	actor.set_body_armor(GameplayCatalog.ITEM_ARMOR_MONK)
	await process_frame
	await process_frame
	_check(bool(actor.status.get("ok", false)), "el actor sigue OK tras equipar la armadura")
	var armor_path: String = actor._current_body_path
	_check(armor_path != base_path, "equipar armadura intercambia el modelo de cuerpo")
	_check_equal(
		armor_path,
		WarriorActor.model_path_for("warrior_nahan"),
		"el cuerpo cargado es el modelo de la armadura (warrior_nahan)"
	)
	_check(actor._hair_player != null, "el pelo se re-adjunta tras el intercambio")
	if weapon_on_base:
		_check(actor._weapon_attachment != null, "el arma equipada se re-adjunta tras el intercambio")
	_check(
		actor._player != null and actor._player.has_animation("general_wait"),
		"el nuevo cuerpo conserva las animaciones general_*"
	)

	# Desequipar la armadura de cuerpo (vnum 0) vuelve fail-closed al cuerpo base.
	actor.set_body_armor(0)
	await process_frame
	await process_frame
	_check_equal(actor._current_body_path, base_path, "desequipar la armadura vuelve al cuerpo base")

	# Cache: re-pedir el mismo cuerpo no reconstruye el placement.
	var placement_ref: Node3D = actor._placement
	actor.set_body_armor(0)
	await process_frame
	_check(actor._placement == placement_ref, "re-pedir el mismo cuerpo no reconstruye (cache)")

	world.queue_free()


func _find_animation_player(root: Node) -> AnimationPlayer:
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node is AnimationPlayer:
			return node as AnimationPlayer
		for child: Node in node.get_children():
			pending.push_back(child)
	return null


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)


func _check_equal(actual: Variant, expected: Variant, label: String) -> void:
	_checks += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [label, actual, expected])
