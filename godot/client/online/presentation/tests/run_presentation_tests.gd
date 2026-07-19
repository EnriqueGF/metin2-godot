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
const WorldEntityPresenter = preload("res://client/online/presentation/world_entity_presenter.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_test_armor_model_mapping()
	_test_armor_models_load()
	_test_class_models_load()
	await _test_actor_body_swap()
	await _test_actor_class_swap()
	await _test_attack_combo_and_pacing()
	await _test_hit_frame_signal()
	await _test_mob_attack_animation()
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


func _test_class_models_load() -> void:
	# Cada clase jugable mapea a su modelo de cuerpo y ese GLB carga (meshes_ok) con
	# el set general_* compartido y las animaciones de intro (preview de creación).
	var expected := {
		GameplayCatalog.CLASS_WARRIOR: WarriorActor.DEFAULT_CHARACTER,
		GameplayCatalog.CLASS_ASSASSIN: "assassin_m",
		GameplayCatalog.CLASS_SURA: "sura_m",
		GameplayCatalog.CLASS_SHAMAN: "shaman_m",
	}
	for class_id in GameplayCatalog.SUPPORTED_CLASSES:
		var model := WarriorActor.class_model_for(class_id)
		_check_equal(
			model, String(expected[class_id]), "class_model_for(%s) mapea a su modelo" % class_id
		)
		var result: Dictionary = WarriorActor.load_model(model)
		var meshes_ok := bool(result.get("ok", false))
		_check(meshes_ok, "el modelo de %s (%s) carga (meshes_ok)" % [class_id, model])
		if not meshes_ok:
			continue
		var scene: PackedScene = result.get("scene")
		var instance: Node = scene.instantiate()
		var player := _find_animation_player(instance)
		_check(player != null, "el modelo de %s trae AnimationPlayer" % class_id)
		if player != null:
			_check(
				player.has_animation("general_wait"), "el modelo de %s tiene general_wait" % class_id
			)
			_check(
				player.has_animation("intro_wait"), "el modelo de %s tiene intro_wait" % class_id
			)
		instance.free()


func _test_actor_class_swap() -> void:
	# El actor construye el cuerpo de su clase. set_class_model antes de entrar al
	# árbol levanta directamente el GLB de la clase; el pelo overlay sigue siendo
	# exclusivo del guerrero. Cambiar de clase en caliente intercambia el cuerpo.
	var world := Node3D.new()
	get_root().add_child(world)
	var actor := WarriorActor.new()
	actor.set_class_model(GameplayCatalog.CLASS_SHAMAN)
	world.add_child(actor)
	await process_frame
	_check(bool(actor.status.get("ok", false)), "el actor de chamán arranca OK")
	_check_equal(
		actor._current_body_path,
		WarriorActor.model_path_for("shaman_m"),
		"el cuerpo del chamán es shaman_m",
	)
	_check(actor._hair_player == null, "el chamán no lleva el pelo overlay del guerrero")
	_check(
		actor._player != null and actor._player.has_animation("general_wait"),
		"el cuerpo del chamán conserva general_wait",
	)
	# Cambio de clase en caliente: vuelve al guerrero y recupera el pelo overlay.
	actor.set_class_model(GameplayCatalog.CLASS_WARRIOR)
	await process_frame
	await process_frame
	_check_equal(
		actor._current_body_path,
		WarriorActor.model_path_for(WarriorActor.DEFAULT_CHARACTER),
		"volver a guerrero restaura el cuerpo base",
	)
	_check(actor._hair_player != null, "el guerrero recupera el pelo overlay")
	world.queue_free()


func _test_attack_combo_and_pacing() -> void:
	# Verifica la máquina de combo con pacing: el primer golpe se lanza; un segundo
	# golpe inmediato (antes de la ventana de combo) se IGNORA (anti-spam); y con
	# arma la motion es de espada (combo), no el puño.
	var world := Node3D.new()
	get_root().add_child(world)
	var actor := WarriorActor.new()
	actor.set("character_id", "warrior")
	world.add_child(actor)
	await process_frame
	await process_frame
	_check(bool(actor.status.get("ok", false)), "el actor de combate arranca OK")
	# Con arma: primer golpe del COMBO de espada (onehand_sword/combo_01), no el puño.
	_check(actor.play_attack(true), "el primer golpe con arma se lanza")
	_check(actor.is_attacking(), "el actor queda en estado de ataque")
	_check_equal(actor.current_motion(), "sword_combo_1", "el primer golpe es el combo de espada (no el puño)")
	# Segundo golpe inmediato (posición ~0 de la motion, antes de COMBO_INPUT_RATIO):
	# se ignora -> esto elimina el spam de sonido/animación al pulsar repetidamente.
	_check(not actor.play_attack(true), "un segundo golpe inmediato se ignora (anti-spam)")
	_check_equal(actor.current_motion(), "sword_combo_1", "la motion no se reinicia por el spam")
	# Progresión del combo: al avanzar la motion más allá de la ventana de combo
	# (COMBO_INPUT_RATIO) y volver a atacar, se ENCADENA el siguiente golpe del combo
	# de espada EN ORDEN (combo_01 -> combo_02 -> combo_03) y luego cicla al primero.
	_seek_past_combo_window(actor)
	_check(actor.play_attack(true), "dentro de la ventana, el segundo golpe encadena")
	_check_equal(actor.current_motion(), "sword_combo_2", "el segundo golpe del combo es sword_combo_2")
	_seek_past_combo_window(actor)
	_check(actor.play_attack(true), "el tercer golpe encadena")
	_check_equal(actor.current_motion(), "sword_combo_3", "el tercer golpe del combo es sword_combo_3")
	_seek_past_combo_window(actor)
	_check(actor.play_attack(true), "el cuarto golpe encadena")
	_check_equal(actor.current_motion(), "sword_combo_4", "el cuarto golpe del combo es sword_combo_4")
	_seek_past_combo_window(actor)
	_check(actor.play_attack(true), "el quinto golpe encadena")
	_check_equal(actor.current_motion(), "sword_combo_1", "el combo cicla de vuelta al primer golpe")
	# Sin arma: el puño (general_attack), un solo golpe (no combo de espada).
	var actor2 := WarriorActor.new()
	actor2.set("character_id", "warrior")
	world.add_child(actor2)
	await process_frame
	await process_frame
	_check(actor2.play_attack(false), "el golpe sin arma se lanza")
	_check_equal(actor2.current_motion(), "general_attack", "sin arma la motion es el puño")
	world.queue_free()
	await process_frame


func _test_hit_frame_signal() -> void:
	# El actor emite attack_hit_frame UNA vez cuando la motion de ataque alcanza su
	# frame de impacto real (HIT_FRAME_RATIO_BY_MOTION), no al lanzar el swing.
	var world := Node3D.new()
	get_root().add_child(world)
	var actor := WarriorActor.new()
	actor.set("character_id", "warrior")
	world.add_child(actor)
	await process_frame
	await process_frame
	var hits := [0]
	actor.attack_hit_frame.connect(func(_hw: bool) -> void: hits[0] += 1)
	_check(actor.play_attack(true), "hit-frame: el golpe se lanza")
	# Justo tras lanzar (posición ~0, antes del frame de impacto) aún no ha sonado.
	actor._check_hit_frame()
	_check_equal(hits[0], 0, "no suena al lanzar el swing (antes del frame de impacto)")
	# Se avanza la motion pasado su frame de impacto (combo_1 = 0.192) y se comprueba.
	var player: AnimationPlayer = actor._player
	player.seek(player.current_animation_length * 0.25, true)
	actor._check_hit_frame()
	_check_equal(hits[0], 1, "suena UNA vez al alcanzar el frame de impacto")
	# No se repite en frames posteriores del mismo golpe.
	player.seek(player.current_animation_length * 0.5, true)
	actor._check_hit_frame()
	_check_equal(hits[0], 1, "no se repite el frame de impacto en el mismo golpe")
	world.queue_free()
	await process_frame


func _test_mob_attack_animation() -> void:
	# El presentador de mob reproduce general_attack al recibir play_attack_animation
	# (lo dispara el root cuando el jugador recibe daño), y la locomoción no lo pisa.
	var world := Node3D.new()
	get_root().add_child(world)
	var presenter := WorldEntityPresenter.new()
	world.add_child(presenter)
	# vnum 101 = Perro Salvaje (stray_dog): tiene GLB con general_attack.
	var record := {
		"kind": "mob",
		"entity_id": 1,
		"vnum": 101,
		"name": "Perro Salvaje",
		"position_x": 1000,
		"position_y": 1000,
		"hp": 100,
		"max_hp": 100,
		"alive": true,
	}
	_check(presenter.configure(record), "el presentador de mob se configura")
	await process_frame
	await process_frame
	_check(presenter._actor != null, "el mob adjunta su actor GLB")
	if presenter._actor != null:
		presenter.play_attack_animation()
		_check(bool(presenter._actor.call("is_attacking")), "el mob queda en estado de ataque")
		_check_equal(
			str(presenter._actor.call("current_motion")),
			"general_attack",
			"el mob reproduce general_attack al golpear"
		)
		# La locomoción de reposo no pisa la animación de ataque en curso.
		presenter._update_label_and_color()
		_check_equal(
			str(presenter._actor.call("current_motion")),
			"general_attack",
			"la locomoción no pisa el ataque del mob mientras dura"
		)
	world.queue_free()
	await process_frame


# Avanza la motion de ataque en curso justo pasada la ventana de combo
# (COMBO_INPUT_RATIO) para que el siguiente golpe pueda encadenar en la prueba.
func _seek_past_combo_window(actor) -> void:
	var player: AnimationPlayer = actor._player
	var length: float = player.current_animation_length
	# Usa el ratio REAL de la motion en curso (DirectInputTime/Duration por combo).
	var motion: String = actor.current_motion()
	var ratio: float = WarriorActor.COMBO_INPUT_RATIO_BY_MOTION.get(motion, WarriorActor.COMBO_INPUT_RATIO)
	player.seek(length * (ratio + 0.05), true)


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
