extends SceneTree

## Test headless del pipeline de audio canónico (BGM por mapa + SFX de evento).
## Valida contra el catálogo real publicado por tools/prepare_alpha_audio.py en
## generated/audio: que el manifiesto se parsea, que el mapeo mapa->BGM cubre los
## seis mapas City, que los eventos SFX esperados están presentes y que su API
## selecciona los streams canónicos. Además comprueba que la carga es fail-closed
## (sin sonido parcial) ante manifiesto ausente, JSON corrupto, cabecera inválida
## o assets referenciados que no existen.
##
## Ejecutar: godot --headless --path godot \
##   --script res://client/online/tests/run_audio_manager_tests.gd

const OnlineAudioManager = preload("res://client/online/audio/online_audio_manager.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

var _assertion_count := 0
var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run_tests")


func _run_tests() -> void:
	var manager := OnlineAudioManager.new()
	manager.name = "AudioUnderTest"
	# Al entrar en el árbol, _ready() crea los reproductores y carga el catálogo
	# real por defecto (res://../generated/audio).
	root.add_child(manager)

	_test_real_catalog_parses_and_maps_all_cities(manager)
	_test_bgm_mapping_covers_exactly_the_six_maps(manager)
	_test_sfx_event_api_selects_canonical_streams(manager)
	_test_player_and_event_api_selects_canonical_streams(manager)
	_test_missing_manifest_is_fail_closed(manager)
	_test_corrupt_json_is_fail_closed(manager)
	_test_invalid_header_is_fail_closed(manager)
	_test_absent_asset_is_fail_closed(manager)

	await _teardown(manager)

	if _failures.is_empty():
		print("METIN2_AUDIO_TEST_OK assertions=%d" % _assertion_count)
		quit(0)
		return
	for failure: String in _failures:
		push_error(failure)
	quit(1)


func _test_real_catalog_parses_and_maps_all_cities(manager: Node) -> void:
	# El catálogo real debe estar publicado; si falta, el error dice cómo generarlo.
	_assert_true(
		manager.active,
		"catálogo real activo (ejecuta: python3 tools/prepare_alpha_audio.py)",
	)
	_assert_equal(manager.load_code, "OK", "load_code del catálogo real es OK")


func _test_bgm_mapping_covers_exactly_the_six_maps(manager: Node) -> void:
	if not manager.active:
		return
	var mapped_ids: Array = manager._bgm_asset_by_map_id.keys()
	mapped_ids.sort()
	var expected_ids: Array = CityMapRules.MAPS.keys()
	expected_ids.sort()
	_assert_equal(
		mapped_ids,
		expected_ids,
		"el mapeo mapa->BGM cubre exactamente los seis mapas City",
	)
	# Cada mapa reproduce su BGM canónico sin dejar el reproductor en vacío.
	for map_id_variant: Variant in expected_ids:
		var map_id := int(map_id_variant)
		manager.play_bgm(map_id)
		_assert_equal(
			manager.current_bgm_asset(),
			str(manager._bgm_asset_by_map_id[map_id]),
			"play_bgm(%d) selecciona el BGM mapeado" % map_id,
		)
		_assert_true(
			manager._bgm_player.stream != null,
			"play_bgm(%d) deja un stream cargado" % map_id,
		)
	# Un mapa no soportado no debe inventar BGM ni desactivar el manager.
	var previous_asset: String = manager.current_bgm_asset()
	manager.play_bgm(9999)
	_assert_equal(
		manager.current_bgm_asset(),
		previous_asset,
		"play_bgm sobre mapa no mapeado no cambia el BGM activo",
	)
	_assert_true(manager.active, "un mapa no mapeado no desactiva el manager")


func _test_sfx_event_api_selects_canonical_streams(manager: Node) -> void:
	if not manager.active:
		return
	# Todos los eventos SFX esperados (clic UI, pasos, ataque, daño, muerte) están
	# presentes en el catálogo real.
	for asset_id: String in OnlineAudioManager.REQUIRED_ASSETS:
		_assert_true(
			manager._streams.has(asset_id),
			"el evento SFX '%s' está mapeado en el catálogo" % asset_id,
		)

	# El clic canónico usa exactamente el asset ui_click.
	manager.play_ui_click()
	_assert_equal(
		manager._ui_player.stream,
		manager._streams[OnlineAudioManager.UI_CLICK_ASSET_ID],
		"play_ui_click reproduce el clic canónico",
	)

	# El swing respeta el modo de arma: sin arma suena el puño (hand_*), con arma la
	# espada a una mano (w_1h_c_*). Se elige una variante al azar por golpe (una sola
	# reproducción) sin repetir la misma dos golpes seguidos, y ambos sets nunca se
	# cruzan. Se fija la semilla para que la cobertura sea determinista.
	manager._attack_rng.seed = 1337
	_assert_attack_set(
		manager,
		false,
		OnlineAudioManager.ATTACK_FIST_ASSET_IDS,
		OnlineAudioManager.ATTACK_SWORD1H_ASSET_IDS,
		"puño",
	)
	_assert_attack_set(
		manager,
		true,
		OnlineAudioManager.ATTACK_SWORD1H_ASSET_IDS,
		OnlineAudioManager.ATTACK_FIST_ASSET_IDS,
		"espada 1 mano",
	)

	# Daño no letal rota por las voces de daño; el letal usa la muerte canónica.
	manager.play_damage(false)
	_assert_equal(
		manager._damage_player.stream,
		manager._streams[OnlineAudioManager.DAMAGE_ASSET_IDS[0]],
		"play_damage(false) reproduce la primera voz de daño",
	)
	manager.play_damage(true)
	_assert_equal(
		manager._damage_player.stream,
		manager._streams[OnlineAudioManager.DEATH_ASSET_ID],
		"play_damage(true) reproduce la muerte canónica",
	)

	# Muerte por vnum: cada mob suena distinto; un vnum desconocido cae al genérico.
	manager.play_mob_dead(102)
	_assert_equal(
		manager._damage_player.stream,
		manager._streams["sfx_wolf_dead"],
		"play_mob_dead(102) reproduce el grito del lobo",
	)
	manager.play_mob_dead(114)
	_assert_equal(
		manager._damage_player.stream,
		manager._streams["sfx_tiger_dead"],
		"play_mob_dead(114) reproduce el grito del tigre",
	)
	manager.play_mob_dead(999999)
	_assert_equal(
		manager._damage_player.stream,
		manager._streams[OnlineAudioManager.DEATH_ASSET_ID],
		"play_mob_dead con vnum desconocido cae al grito genérico",
	)

	# Daño por vnum: cada bestia tiene su gruñido; el desconocido cae al del perro.
	manager.play_mob_damage(110)
	_assert_equal(
		manager._damage_player.stream,
		manager._streams["sfx_bear_damage"],
		"play_mob_damage(110) reproduce el gruñido del oso",
	)
	manager.play_mob_damage(999999)
	var dog_damage_streams := [
		manager._streams[OnlineAudioManager.DAMAGE_ASSET_IDS[0]],
		manager._streams[OnlineAudioManager.DAMAGE_ASSET_IDS[1]],
	]
	_assert_true(
		manager._damage_player.stream in dog_damage_streams,
		"play_mob_damage con vnum desconocido cae a una voz de daño del perro",
	)

	# Los pasos arrancan al caminar y paran al detenerse.
	manager.play_footsteps(true)
	_assert_true(manager._footsteps_player.playing, "play_footsteps(true) arranca los pasos")
	manager.play_footsteps(false)
	_assert_true(not manager._footsteps_player.playing, "play_footsteps(false) detiene los pasos")
	_assert_true(manager.active, "la reproducción de SFX no desactiva el manager")


func _test_player_and_event_api_selects_canonical_streams(manager: Node) -> void:
	if not manager.active:
		return
	# Voz de DAÑO del jugador: rota al azar por las 4 voces de daño del guerrero, una
	# sola reproducción por golpe, sin repetir la misma dos golpes seguidos, y cubre
	# todas las variantes. Semilla fija para cobertura determinista.
	manager._attack_rng.seed = 4242
	var damage_streams: Array = []
	for asset_id: String in OnlineAudioManager.PLAYER_DAMAGE_ASSET_IDS:
		_assert_true(
			manager._streams.has(asset_id),
			"la voz de daño del jugador '%s' está en el catálogo" % asset_id,
		)
		damage_streams.append(manager._streams[asset_id])
	var covered: Dictionary = {}
	var previous: AudioStream = null
	for _iteration: int in 64:
		manager.play_player_damage()
		var stream: AudioStream = manager._voice_player.stream
		_assert_true(
			stream in damage_streams,
			"play_player_damage reproduce una voz de daño canónica del guerrero",
		)
		_assert_true(
			stream != previous,
			"play_player_damage no repite la misma voz dos golpes seguidos",
		)
		_assert_true(
			manager._voice_player.playing,
			"play_player_damage deja una única reproducción en curso",
		)
		covered[stream] = true
		previous = stream
	_assert_equal(
		covered.size(),
		OnlineAudioManager.PLAYER_DAMAGE_ASSET_IDS.size(),
		"play_player_damage cubre al azar las 4 voces de daño",
	)

	# Muerte del jugador: grito canónico dead_1.
	manager.play_player_dead()
	_assert_equal(
		manager._voice_player.stream,
		manager._streams[OnlineAudioManager.PLAYER_DEAD_ASSET_ID],
		"play_player_dead reproduce el grito de muerte canónico",
	)

	# Cues de evento (level-up, poción, dinero, coger/soltar ítem) suenan por el
	# reproductor de eventos con su asset canónico exacto.
	var event_cases := {
		"play_levelup": OnlineAudioManager.LEVELUP_ASSET_ID,
		"play_eat_potion": OnlineAudioManager.EAT_POTION_ASSET_ID,
		"play_pick_money": OnlineAudioManager.MONEY_ASSET_ID,
		"play_pick_item": OnlineAudioManager.PICK_ITEM_ASSET_ID,
		"play_drop_item": OnlineAudioManager.DROP_ITEM_ASSET_ID,
	}
	for method_name: String in event_cases:
		var asset_id: String = event_cases[method_name]
		_assert_true(
			manager._streams.has(asset_id),
			"el asset de evento '%s' está en el catálogo" % asset_id,
		)
		manager.call(method_name)
		_assert_equal(
			manager._event_player.stream,
			manager._streams[asset_id],
			"%s reproduce el asset canónico '%s'" % [method_name, asset_id],
		)
		_assert_true(
			manager._event_player.playing,
			"%s deja una única reproducción en curso" % method_name,
		)
	_assert_true(manager.active, "la API de voz/eventos no desactiva el manager")


func _assert_attack_set(
	manager: Node,
	has_weapon: bool,
	expected_ids: Array,
	forbidden_ids: Array,
	label: String,
) -> void:
	# Streams válidos (el set del modo activo) y prohibidos (el set contrario) para
	# comprobar que play_attack nunca cruza puño y espada.
	var expected_streams: Array = []
	for asset_id: String in expected_ids:
		expected_streams.append(manager._streams[asset_id])
	var forbidden_streams: Array = []
	for asset_id: String in forbidden_ids:
		forbidden_streams.append(manager._streams[asset_id])

	var covered: Dictionary = {}
	var previous: AudioStream = null
	for _iteration: int in 64:
		manager.play_attack(has_weapon)
		var stream: AudioStream = manager._attack_player.stream
		_assert_true(
			stream in expected_streams,
			"play_attack(%s) reproduce un swing del set de %s" % [has_weapon, label],
		)
		_assert_true(
			not (stream in forbidden_streams),
			"play_attack(%s) nunca reproduce el set contrario" % has_weapon,
		)
		_assert_true(
			stream != previous,
			"play_attack(%s) no repite la misma variante dos golpes seguidos" % has_weapon,
		)
		_assert_true(
			manager._attack_player.playing,
			"play_attack(%s) deja una única reproducción en curso" % has_weapon,
		)
		covered[stream] = true
		previous = stream
	_assert_equal(
		covered.size(),
		expected_ids.size(),
		"play_attack(%s) cubre al azar las %d variantes de %s" % [has_weapon, expected_ids.size(), label],
	)


func _test_missing_manifest_is_fail_closed(manager: Node) -> void:
	var empty_root := _make_temp_dir("audio_missing")
	var loaded: bool = manager.load_catalog(empty_root)
	_assert_true(not loaded, "un directorio sin manifiesto no carga")
	_assert_equal(manager.load_code, "MANIFEST_NOT_FOUND", "manifiesto ausente => MANIFEST_NOT_FOUND")
	_assert_true(not manager.active, "sin manifiesto el manager queda mudo")
	_assert_no_sound_after_failure(manager)


func _test_corrupt_json_is_fail_closed(manager: Node) -> void:
	var corrupt_root := _make_temp_dir("audio_corrupt_json")
	_write_manifest(corrupt_root, "{ esto no es json valido")
	var loaded: bool = manager.load_catalog(corrupt_root)
	_assert_true(not loaded, "un manifiesto con JSON corrupto no carga")
	_assert_equal(manager.load_code, "MANIFEST_INVALID_JSON", "JSON corrupto => MANIFEST_INVALID_JSON")
	_assert_true(not manager.active, "JSON corrupto deja el manager mudo")
	_assert_no_sound_after_failure(manager)


func _test_invalid_header_is_fail_closed(manager: Node) -> void:
	var header_root := _make_temp_dir("audio_bad_header")
	# JSON válido pero de otra herramienta: cabecera inaceptable.
	var payload := {
		"schema_version": 1,
		"tool": "otra_herramienta.py",
		"assets": [],
	}
	_write_manifest(header_root, JSON.stringify(payload))
	var loaded: bool = manager.load_catalog(header_root)
	_assert_true(not loaded, "una cabecera inválida no carga")
	_assert_equal(
		manager.load_code,
		"MANIFEST_INVALID_HEADER",
		"cabecera inválida => MANIFEST_INVALID_HEADER",
	)
	_assert_true(not manager.active, "cabecera inválida deja el manager mudo")


func _test_absent_asset_is_fail_closed(manager: Node) -> void:
	var asset_root := _make_temp_dir("audio_absent_asset")
	# Manifiesto estructuralmente válido que referencia un audio inexistente:
	# jamás debe reproducirse audio parcial.
	var payload := {
		"schema_version": 1,
		"tool": "prepare_alpha_audio.py",
		"assets": [
			{
				"id": "bgm_field",
				"category": "bgm",
				"output": "bgm/no_existe.mp3",
				"output_sha256": "0".repeat(64),
				"map_ids": [1],
			},
		],
	}
	_write_manifest(asset_root, JSON.stringify(payload))
	var loaded: bool = manager.load_catalog(asset_root)
	_assert_true(not loaded, "un asset ausente no carga")
	_assert_equal(manager.load_code, "ASSET_NOT_FOUND", "audio inexistente => ASSET_NOT_FOUND")
	_assert_true(not manager.active, "un asset ausente deja el manager mudo")
	_assert_no_sound_after_failure(manager)


func _teardown(manager: Node) -> void:
	# Detiene toda reproducción y suelta las referencias a los streams. Después
	# cede unos frames para que el AudioServer recicle los playbacks terminados y
	# no queden objetos de audio vivos al salir del proceso headless.
	for player: AudioStreamPlayer in [
		manager._bgm_player,
		manager._ui_player,
		manager._attack_player,
		manager._damage_player,
		manager._footsteps_player,
		manager._voice_player,
		manager._event_player,
	]:
		player.stop()
		player.stream = null
	manager._streams.clear()
	for _frame: int in 4:
		await process_frame
	root.remove_child(manager)
	manager.free()


func _assert_no_sound_after_failure(manager: Node) -> void:
	# Tras un fallo el manager está inactivo: la API pública es un no-op seguro.
	manager.play_bgm(1)
	manager.play_ui_click()
	manager.play_attack()
	manager.play_damage(true)
	manager.play_footsteps(true)
	manager.play_player_damage()
	manager.play_player_dead()
	manager.play_levelup()
	manager.play_eat_potion()
	manager.play_pick_money()
	manager.play_pick_item()
	manager.play_drop_item()
	_assert_true(not manager.active, "la API es no-op tras un fallo de carga")


func _make_temp_dir(label: String) -> String:
	var unique := "user://audio_test_%s_%d" % [label, Time.get_ticks_usec()]
	var absolute := ProjectSettings.globalize_path(unique)
	var error := DirAccess.make_dir_recursive_absolute(absolute)
	_assert_true(
		error == OK or error == ERR_ALREADY_EXISTS,
		"se crea el directorio temporal %s" % label,
	)
	return unique


func _write_manifest(root_path: String, contents: String) -> void:
	var manifest_path := root_path.path_join("manifest.json")
	var file := FileAccess.open(manifest_path, FileAccess.WRITE)
	_assert_true(file != null, "se escribe el manifiesto temporal en %s" % manifest_path)
	if file == null:
		return
	file.store_string(contents)
	file.close()


func _assert_true(value: bool, message: String) -> void:
	_assertion_count += 1
	if not value:
		_failures.append(message)


func _assert_equal(actual: Variant, expected: Variant, message: String) -> void:
	_assertion_count += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])
