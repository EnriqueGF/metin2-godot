extends Node

## Reproduce el audio canónico del alpha publicado por tools/prepare_alpha_audio.py
## (generated/audio). Fail-closed: si el manifiesto falta se avisa una única vez
## con METIN2_AUDIO_MISSING y el manager queda mudo (no-op); si el manifiesto o
## algún archivo no validan su sha256, se avisa con METIN2_AUDIO_INVALID y
## tampoco se reproduce nada (nunca sonido parcial ni fallbacks silenciosos).

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

const SCHEMA_VERSION := 1
const TOOL_NAME := "prepare_alpha_audio.py"
const MANIFEST_FILE := "manifest.json"
const BGM_VOLUME_DB := -12.0
const CATEGORIES := ["bgm", "ui", "sfx"]
# Ids imprescindibles para la API pública; si falta alguno el catálogo no vale.
const REQUIRED_ASSETS := [
	"bgm_city1",
	"bgm_city2",
	"ui_click",
	"ui_eat_potion",
	"ui_money",
	"ui_pick",
	"ui_drop",
	"sfx_levelup",
	"sfx_footstep_dirt",
	"sfx_attack_fist_1",
	"sfx_attack_fist_2",
	"sfx_attack_sword1h_1",
	"sfx_attack_sword1h_2",
	"sfx_attack_sword1h_3",
	"sfx_player_damage_1",
	"sfx_player_damage_2",
	"sfx_player_damage_3",
	"sfx_player_damage_4",
	"sfx_player_dead",
	"sfx_dog_damage_1",
	"sfx_dog_damage_2",
	"sfx_dog_dead",
	"sfx_wolf_dead",
	"sfx_boar_dead",
	"sfx_bear_dead",
	"sfx_tiger_dead",
	"sfx_wolf_damage",
	"sfx_boar_damage",
	"sfx_bear_damage",
	"sfx_tiger_damage",
]
# Dos sets de swing, uno por modo de arma del guerrero (como en la source: el
# sonido sale de la motion de ataque del MODO activo, no del ítem). Sin arma suena
# el puño (2 variantes); con arma a una mano, la espada (3 variantes). Se elige una
# variante AL AZAR por golpe, como GetRandomMotionKey.
const ATTACK_FIST_ASSET_IDS := ["sfx_attack_fist_1", "sfx_attack_fist_2"]
const ATTACK_SWORD1H_ASSET_IDS := ["sfx_attack_sword1h_1", "sfx_attack_sword1h_2", "sfx_attack_sword1h_3"]
const DAMAGE_ASSET_IDS := ["sfx_dog_damage_1", "sfx_dog_damage_2"]
const DEATH_ASSET_ID := "sfx_dog_dead"
# Grito de muerte por vnum de mob (monster/<mob>/dead_1.wav). Los que no estén
# aquí (p.ej. piedras Metin) caen al genérico DEATH_ASSET_ID.
const MOB_DEAD_ASSET_BY_VNUM := {
	101: "sfx_dog_dead",    # Perro Salvaje
	102: "sfx_wolf_dead",   # Lobo
	108: "sfx_boar_dead",   # Jabalí
	110: "sfx_bear_dead",   # Oso
	114: "sfx_tiger_dead",  # Tigre
}
# Gruñido de daño por vnum de mob; los no mapeados caen a las voces del perro.
const MOB_DAMAGE_ASSET_BY_VNUM := {
	102: "sfx_wolf_damage",   # Lobo
	108: "sfx_boar_damage",   # Jabalí
	110: "sfx_bear_damage",   # Oso
	114: "sfx_tiger_damage",  # Tigre
}
const FOOTSTEP_ASSET_ID := "sfx_footstep_dirt"
const UI_CLICK_ASSET_ID := "ui_click"
# Voces de daño del JUGADOR (guerrero, modo general): 4 variantes, una al azar por
# golpe como GetRandomMotionKey. La muerte usa el grito principal dead_1.
const PLAYER_DAMAGE_ASSET_IDS := [
	"sfx_player_damage_1",
	"sfx_player_damage_2",
	"sfx_player_damage_3",
	"sfx_player_damage_4",
]
const PLAYER_DEAD_ASSET_ID := "sfx_player_dead"
const LEVELUP_ASSET_ID := "sfx_levelup"
# Eventos de feedback de UI/inventario del cliente original.
const EAT_POTION_ASSET_ID := "ui_eat_potion"
const MONEY_ASSET_ID := "ui_money"
const PICK_ITEM_ASSET_ID := "ui_pick"
const DROP_ITEM_ASSET_ID := "ui_drop"

var active := false
var load_code := ""

var _streams: Dictionary = {}
var _bgm_asset_by_map_id: Dictionary = {}
var _current_bgm_asset := ""
var _attack_rng := RandomNumberGenerator.new()
var _last_attack_asset := ""
var _last_player_damage_asset := ""
var _damage_rotation := 0
var _footsteps_active := false
var _bgm_player: AudioStreamPlayer
var _ui_player: AudioStreamPlayer
var _attack_player: AudioStreamPlayer
var _damage_player: AudioStreamPlayer
var _footsteps_player: AudioStreamPlayer
var _voice_player: AudioStreamPlayer
var _event_player: AudioStreamPlayer


static func default_root() -> String:
	return ProjectSettings.globalize_path("res://../generated/audio").simplify_path()


func _ready() -> void:
	_attack_rng.randomize()
	_bgm_player = _create_player("BgmPlayer", BGM_VOLUME_DB)
	_ui_player = _create_player("UiPlayer", 0.0)
	_attack_player = _create_player("AttackPlayer", 0.0)
	_damage_player = _create_player("DamagePlayer", 0.0)
	_footsteps_player = _create_player("FootstepsPlayer", 0.0)
	# Voz del avatar (daño/muerte del jugador) y cues de evento (level-up, poción,
	# dinero, coger/soltar ítem) en reproductores dedicados: no cortan al BGM, al
	# clic de UI, al ataque ni entre sí.
	_voice_player = _create_player("VoicePlayer", 0.0)
	_event_player = _create_player("EventPlayer", 0.0)
	_footsteps_player.finished.connect(_on_footsteps_finished)
	load_catalog(default_root())


func load_catalog(root_path: String) -> bool:
	active = false
	_streams.clear()
	_bgm_asset_by_map_id.clear()
	_current_bgm_asset = ""
	var absolute_root := ProjectSettings.globalize_path(root_path).simplify_path()
	var manifest_path := absolute_root.path_join(MANIFEST_FILE)
	if not FileAccess.file_exists(manifest_path):
		load_code = "MANIFEST_NOT_FOUND"
		push_warning(
			"METIN2_AUDIO_MISSING manifiesto de audio ausente (%s); el cliente sigue sin sonido. Ejecuta: python3 tools/prepare_alpha_audio.py"
			% manifest_path
		)
		return false
	var manifest_file := FileAccess.open(manifest_path, FileAccess.READ)
	if manifest_file == null:
		return _fail("MANIFEST_UNREADABLE", manifest_path)
	var parsed: Variant = JSON.parse_string(manifest_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return _fail("MANIFEST_INVALID_JSON", manifest_path)
	var manifest: Dictionary = parsed
	if (
		int(manifest.get("schema_version", 0)) != SCHEMA_VERSION
		or str(manifest.get("tool", "")) != TOOL_NAME
		or typeof(manifest.get("assets", null)) != TYPE_ARRAY
	):
		return _fail("MANIFEST_INVALID_HEADER", manifest_path)

	var streams: Dictionary = {}
	var bgm_by_map: Dictionary = {}
	for value: Variant in manifest.assets:
		if typeof(value) != TYPE_DICTIONARY:
			return _fail("MANIFEST_INVALID_ASSET", manifest_path)
		var record: Dictionary = value
		var asset_id := str(record.get("id", ""))
		var category := str(record.get("category", ""))
		var output := str(record.get("output", ""))
		var expected_sha256 := str(record.get("output_sha256", ""))
		if (
			asset_id.is_empty()
			or streams.has(asset_id)
			or category not in CATEGORIES
			or not _is_safe_relative_audio(output)
			or not _is_sha256(expected_sha256)
		):
			return _fail("MANIFEST_INVALID_ASSET", manifest_path)
		var audio_path := absolute_root.path_join(output).simplify_path()
		if not audio_path.begins_with(absolute_root + "/"):
			return _fail("ASSET_OUTSIDE_ROOT", audio_path)
		if not FileAccess.file_exists(audio_path):
			return _fail("ASSET_NOT_FOUND", audio_path)
		if FileAccess.get_sha256(audio_path) != expected_sha256:
			return _fail("ASSET_HASH_MISMATCH", audio_path)
		var stream := _load_stream(audio_path, output.get_extension().to_lower(), category == "bgm")
		if stream == null:
			return _fail("ASSET_STREAM_INVALID", audio_path)
		streams[asset_id] = stream
		if category == "bgm":
			var map_ids: Variant = record.get("map_ids", [])
			if typeof(map_ids) != TYPE_ARRAY:
				return _fail("MANIFEST_INVALID_ASSET", manifest_path)
			for map_id_variant: Variant in map_ids:
				var map_id := int(map_id_variant)
				if not CityMapRules.is_supported(map_id) or bgm_by_map.has(map_id):
					return _fail("MANIFEST_INVALID_ASSET", manifest_path)
				bgm_by_map[map_id] = asset_id

	for asset_id: String in REQUIRED_ASSETS:
		if not streams.has(asset_id):
			return _fail("REQUIRED_ASSET_MISSING", asset_id)

	_streams = streams
	_bgm_asset_by_map_id = bgm_by_map
	active = true
	load_code = "OK"
	return true


func play_bgm(map_id: int) -> void:
	if not active:
		return
	var asset_id := str(_bgm_asset_by_map_id.get(map_id, ""))
	if asset_id.is_empty():
		push_warning("METIN2_AUDIO_BGM_UNMAPPED map_id=%d sin BGM en el manifiesto" % map_id)
		return
	if asset_id == _current_bgm_asset and _bgm_player.playing:
		return
	_current_bgm_asset = asset_id
	_bgm_player.stream = _streams[asset_id]
	_bgm_player.play()


func play_ui_click() -> void:
	if not active:
		return
	_ui_player.stream = _streams[UI_CLICK_ASSET_ID]
	_ui_player.play()


func play_attack(has_weapon: bool = true) -> void:
	if not active:
		return
	# Fiel a la source: el swing sale del MODO de arma activo. Con arma a una mano
	# suena la espada (w_1h_c_*); sin arma, el puño (hand_*). Se elige UNA variante
	# al azar por golpe y suena una sola vez.
	var candidates: Array = ATTACK_SWORD1H_ASSET_IDS if has_weapon else ATTACK_FIST_ASSET_IDS
	var asset_id := _pick_attack_variant(candidates)
	# Fail-closed: nunca reproducir un swing parcial ni del set equivocado.
	if asset_id.is_empty() or not _streams.has(asset_id):
		return
	_last_attack_asset = asset_id
	_attack_player.stream = _streams[asset_id]
	_attack_player.play()


func _pick_attack_variant(candidates: Array) -> String:
	return _pick_rotation(candidates, _last_attack_asset)


func _pick_rotation(candidates: Array, last_asset: String) -> String:
	# Elige una variante al azar evitando repetir la misma dos golpes/golpes-recibidos
	# seguidos (como la rotación de GetRandomMotionKey en el cliente original).
	if candidates.is_empty():
		return ""
	if candidates.size() == 1:
		return str(candidates[0])
	var choice: String = str(candidates[_attack_rng.randi_range(0, candidates.size() - 1)])
	if choice == last_asset:
		var next_index: int = (candidates.find(choice) + 1) % candidates.size()
		choice = str(candidates[next_index])
	return choice


## Voz de DAÑO del jugador (guerrero). Reproduce una de las 4 voces de daño al azar,
## una sola vez por llamada, sin repetir la misma dos golpes seguidos. El agente
## principal la cablea al evento de "el jugador recibe daño (no letal)".
## Firma: play_player_damage() -> void
func play_player_damage() -> void:
	if not active:
		return
	var asset_id := _pick_rotation(PLAYER_DAMAGE_ASSET_IDS, _last_player_damage_asset)
	# Fail-closed: nunca reproducir una voz parcial si el set no está completo.
	if asset_id.is_empty() or not _streams.has(asset_id):
		return
	_last_player_damage_asset = asset_id
	_voice_player.stream = _streams[asset_id]
	_voice_player.play()


## Grito de MUERTE del jugador (guerrero). Una reproducción por llamada.
## El agente principal la cablea al evento de "el jugador muere".
## Firma: play_player_dead() -> void
func play_player_dead() -> void:
	_play_one_shot(_voice_player, PLAYER_DEAD_ASSET_ID)


## Sonido de SUBIR DE NIVEL. Una reproducción por llamada. El agente principal la
## cablea al evento de subida de nivel del jugador.
## Firma: play_levelup() -> void
func play_levelup() -> void:
	_play_one_shot(_event_player, LEVELUP_ASSET_ID)


## Sonido de COMER POCIÓN / usar consumible. Una reproducción por llamada. El agente
## principal la cablea al uso de una poción/consumible.
## Firma: play_eat_potion() -> void
func play_eat_potion() -> void:
	_play_one_shot(_event_player, EAT_POTION_ASSET_ID)


## Sonido de RECOGER DINERO (yang). Una reproducción por llamada. El agente principal
## la cablea al evento de recoger/soltar dinero.
## Firma: play_pick_money() -> void
func play_pick_money() -> void:
	_play_one_shot(_event_player, MONEY_ASSET_ID)


## Sonido de RECOGER / mover un ítem al inventario. Una reproducción por llamada.
## Firma: play_pick_item() -> void
func play_pick_item() -> void:
	_play_one_shot(_event_player, PICK_ITEM_ASSET_ID)


## Sonido de SOLTAR un ítem al suelo. Una reproducción por llamada.
## Firma: play_drop_item() -> void
func play_drop_item() -> void:
	_play_one_shot(_event_player, DROP_ITEM_ASSET_ID)


func _play_one_shot(player: AudioStreamPlayer, asset_id: String) -> void:
	# Reproductor de un solo disparo, fail-closed: si el manager está inactivo o falta
	# el asset en el catálogo, no suena nada (nunca audio parcial ni fallback silencioso).
	if not active:
		return
	if not _streams.has(asset_id):
		return
	player.stream = _streams[asset_id]
	player.play()


func play_damage(fatal := false) -> void:
	if not active:
		return
	var asset_id := DEATH_ASSET_ID
	if not fatal:
		asset_id = DAMAGE_ASSET_IDS[_damage_rotation % DAMAGE_ASSET_IDS.size()]
		_damage_rotation += 1
	_damage_player.stream = _streams[asset_id]
	_damage_player.play()


# Grito de muerte específico del mob por su vnum, con fallback al genérico.
func play_mob_dead(vnum: int) -> void:
	if not active:
		return
	var asset_id := String(MOB_DEAD_ASSET_BY_VNUM.get(vnum, DEATH_ASSET_ID))
	if not _streams.has(asset_id):
		asset_id = DEATH_ASSET_ID
	_damage_player.stream = _streams[asset_id]
	_damage_player.play()


# Gruñido de daño específico del mob al recibir un golpe; el perro y los no
# mapeados rotan por las voces de daño del perro (fallback genérico).
func play_mob_damage(vnum: int) -> void:
	if not active:
		return
	if MOB_DAMAGE_ASSET_BY_VNUM.has(vnum):
		var asset_id := String(MOB_DAMAGE_ASSET_BY_VNUM[vnum])
		if _streams.has(asset_id):
			_damage_player.stream = _streams[asset_id]
			_damage_player.play()
			return
	play_damage(false)


func play_footsteps(enabled: bool) -> void:
	if not active:
		_footsteps_active = false
		return
	_footsteps_active = enabled
	if not enabled:
		_footsteps_player.stop()
		return
	if not _footsteps_player.playing:
		_footsteps_player.stream = _streams[FOOTSTEP_ASSET_ID]
		_footsteps_player.play()


func current_bgm_asset() -> String:
	return _current_bgm_asset


func _on_footsteps_finished() -> void:
	# El WAV canónico no declara bucle: se reencadena mientras el avatar camine.
	if _footsteps_active and active:
		_footsteps_player.play()


func _create_player(player_name: String, volume_db: float) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = player_name
	player.volume_db = volume_db
	add_child(player)
	return player


func _load_stream(path: String, extension: String, loop: bool) -> AudioStream:
	if extension == "mp3":
		var mp3 := AudioStreamMP3.load_from_file(path)
		if mp3 != null:
			mp3.loop = loop
		return mp3
	return AudioStreamWAV.load_from_file(path)


func _fail(code: String, detail: String) -> bool:
	load_code = code
	push_warning("METIN2_AUDIO_INVALID %s %s; el cliente sigue sin sonido" % [code, detail])
	return false


static func _is_safe_relative_audio(value: String) -> bool:
	if value.is_empty() or value.is_absolute_path() or "\\" in value:
		return false
	var extension := value.get_extension().to_lower()
	if extension != "wav" and extension != "mp3":
		return false
	for component: String in value.split("/", false):
		if component in ["", ".", ".."]:
			return false
	return true


static func _is_sha256(value: String) -> bool:
	if value.length() != 64:
		return false
	for index: int in value.length():
		var codepoint := value.unicode_at(index)
		if not (
			(codepoint >= 48 and codepoint <= 57)
			or (codepoint >= 97 and codepoint <= 102)
		):
			return false
	return true
