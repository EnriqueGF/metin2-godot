class_name LegacyUiAssetCatalog
extends RefCounted

const SCHEMA_VERSION := 1
const TOOL_NAME := "prepare_legacy_ui_assets.py"
const LOCALE := "es"
const MANIFEST_FILE := "manifest.json"
const REQUIRED_ASSETS := [
	"login_background",
	"select_background",
	"login_board",
	"warrior_label",
	"empire_flag_a",
	"empire_flag_b",
	"empire_flag_c",
	"button_large_01",
	"button_large_02",
	"button_large_03",
	"button_xlarge_01",
	"button_xlarge_02",
	"button_xlarge_03",
	"button_middle_01",
	"button_middle_02",
	"button_middle_03",
	"button_small_01",
	"button_small_02",
	"button_small_03",
	"parameter_slot_00",
	"parameter_slot_03",
	"parameter_slot_05",
]
const REQUIRED_WORLD_CORE := [
	"taskbar_base",
	"taskbar_gauge",
	"taskbar_exp_gauge",
	"taskbar_exp_point",
	"taskbar_slot_base",
	"taskbar_quick_board",
	"taskbar_hp_fill",
	"taskbar_sp_fill",
	"taskbar_st_fill",
	"minimap_frame",
	"minimap_open",
]
const TASKBAR_BUTTON_GROUPS := [
	"mouse", "character", "inventory", "community", "system", "chat",
	"quick_up", "quick_down", "send_chat",
]
const MINIMAP_BUTTON_GROUPS := ["scale_up", "scale_down", "close", "atlas"]

# Assets adicionales que el tool publica para recomponer 1:1 las ventanas
# heredadas (inventario, personaje, pantalla de carga, cinturón). Se cargan
# igual que el resto del manifest, pero NO se exigen en `_required_asset_ids()`:
# son opcionales para no romper el arranque si un pack opcional (p. ej. el
# overlay del parche w21 del cinturón) no está presente. Se registran aquí como
# fuente única de verdad de sus ids para los consumidores del HUD.
const OPTIONAL_INVENTORY_CORE := ["inventory_equipment_base", "inventory_money_icon"]
const OPTIONAL_CHARACTER_CORE := ["character_box_face", "character_skill_board"]
const OPTIONAL_CHARACTER_FACES := ["warrior", "assassin", "sura", "shaman"]
const OPTIONAL_CHARACTER_LABELS := ["level", "cur_exp", "last_exp", "std", "ext", "uppt"]
const OPTIONAL_BOARD_CORNERS := ["lefttop", "righttop", "leftbottom", "rightbottom"]
const OPTIONAL_BOARD_LINES := ["top", "bottom", "left", "right"]
const OPTIONAL_BELT_TOGGLE_STATES := ["normal", "over", "down", "disabled"]
# Iconos de item (un .tga completo por vnum). El inventario los busca por id
# `item_icon_<vnum>` con fallback a texto, así que son opcionales: si el pack de
# iconos no está presente el arranque no debe romperse.
const OPTIONAL_ITEM_ICON_VNUMS := ["10", "27001"]
# Cursores del juego (recortes de cursor/*.sub sobre Cursor.dds). El gestor de
# cursor (legacy_cursor_manager.gd) los aplica con Input.set_custom_mouse_cursor:
# `cursor_normal` es el puntero por defecto y `cursor_camera` el icono de giro
# que aparece al orbitar la cámara con el botón derecho. Son opcionales
# (fail-closed): si faltan, el cliente conserva el cursor del sistema.
const OPTIONAL_CURSORS := ["cursor_normal", "cursor_camera"]


static func default_root() -> String:
	return ProjectSettings.globalize_path("res://../generated/ui").simplify_path()


static func load_catalog(root_path: String) -> Dictionary:
	var absolute_root := ProjectSettings.globalize_path(root_path).simplify_path()
	var manifest_path := absolute_root.path_join(MANIFEST_FILE)
	if not FileAccess.file_exists(manifest_path):
		return _failure("MANIFEST_NOT_FOUND", manifest_path)
	var manifest_file := FileAccess.open(manifest_path, FileAccess.READ)
	if manifest_file == null:
		return _failure("MANIFEST_UNREADABLE", manifest_path)
	var parsed: Variant = JSON.parse_string(manifest_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return _failure("MANIFEST_INVALID_JSON", manifest_path)
	var manifest: Dictionary = parsed
	if (
		int(manifest.get("schema_version", 0)) != SCHEMA_VERSION
		or str(manifest.get("tool", "")) != TOOL_NAME
		or str(manifest.get("locale", "")) != LOCALE
		or typeof(manifest.get("assets", null)) != TYPE_ARRAY
	):
		return _failure("MANIFEST_INVALID_HEADER", manifest_path)

	var textures: Dictionary = {}
	var metadata: Dictionary = {}
	for value: Variant in manifest.assets:
		if typeof(value) != TYPE_DICTIONARY:
			return _failure("MANIFEST_INVALID_ASSET", manifest_path)
		var record: Dictionary = value
		var asset_id := str(record.get("id", ""))
		var output := str(record.get("output", ""))
		var expected_sha256 := str(record.get("output_sha256", ""))
		var expected_size: Variant = record.get("output_size", null)
		if (
			asset_id.is_empty()
			or textures.has(asset_id)
			or not _is_safe_relative_png(output)
			or not _is_sha256(expected_sha256)
			or not _is_image_size(expected_size)
		):
			return _failure("MANIFEST_INVALID_ASSET", manifest_path)
		var image_path := absolute_root.path_join(output).simplify_path()
		if not image_path.begins_with(absolute_root + "/"):
			return _failure("ASSET_OUTSIDE_ROOT", image_path)
		if not FileAccess.file_exists(image_path):
			return _failure("ASSET_NOT_FOUND", image_path)
		if FileAccess.get_sha256(image_path) != expected_sha256:
			return _failure("ASSET_HASH_MISMATCH", image_path)
		var image := Image.new()
		var load_error := image.load(image_path)
		if load_error != OK:
			return _failure("ASSET_IMAGE_INVALID", image_path)
		if image.get_size() != Vector2i(int(expected_size[0]), int(expected_size[1])):
			return _failure("ASSET_SIZE_MISMATCH", image_path)
		textures[asset_id] = ImageTexture.create_from_image(image)
		metadata[asset_id] = record.duplicate(true)

	for asset_id: String in _required_asset_ids():
		if not textures.has(asset_id):
			return _failure("REQUIRED_ASSET_MISSING", asset_id)
	return {
		"ok": true,
		"code": "OK",
		"root": absolute_root,
		"textures": textures,
		"metadata": metadata,
	}


static func _required_asset_ids() -> Array[String]:
	var required: Array[String] = []
	required.assign(REQUIRED_ASSETS)
	required.append_array(REQUIRED_WORLD_CORE)
	for key: String in ["1", "2", "3", "4", "f1", "f2", "f3", "f4"]:
		required.append("taskbar_key_%s" % key)
	for group: String in TASKBAR_BUTTON_GROUPS:
		for state: String in ["01", "02", "03"]:
			required.append("taskbar_%s_%s" % [group, state])
	for group: String in MINIMAP_BUTTON_GROUPS:
		for state: String in ["default", "over", "down"]:
			required.append("minimap_%s_%s" % [group, state])
	for key: String in ["at", "backspace", "enter", "shift", "space", "normal"]:
		for state: String in ["01", "02", "03"]:
			required.append("vkey_%s_%s" % [key, state])
	return required


# Ids opcionales (cargados si están, ignorados si el pack falta). No participan
# en la comprobación de arranque; existen para documentar/consultar el conjunto
# ampliado de texturas de ventanas heredadas.
static func optional_asset_ids() -> Array[String]:
	var optional: Array[String] = []
	# Botones comunes añadidos (public/*.sub).
	for state: String in ["01", "02", "03"]:
		optional.append("button_xsmall_%s" % state)
		optional.append("close_button_%s" % state)
	optional.append("parameter_slot_01")
	# Ventana de inventario.
	optional.append_array(OPTIONAL_INVENTORY_CORE)
	for size: String in ["large", "small"]:
		for state: String in ["01", "02", "03"]:
			optional.append("inventory_tab_%s_%s" % [size, state])
	# Fondo board 9-slice (base + 4 esquinas + 4 bordes).
	optional.append("board_base")
	for corner: String in OPTIONAL_BOARD_CORNERS:
		optional.append("board_corner_%s" % corner)
	for side: String in OPTIONAL_BOARD_LINES:
		optional.append("board_line_%s" % side)
	# Ventana de personaje.
	optional.append_array(OPTIONAL_CHARACTER_CORE)
	for clazz: String in OPTIONAL_CHARACTER_FACES:
		optional.append("character_face_%s" % clazz)
	for state: String in ["01", "02", "03"]:
		optional.append("character_skill_tab_%s" % state)
	for state: String in ["up", "over", "down"]:
		optional.append("character_btn_plus_%s" % state)
		optional.append("character_btn_minus_%s" % state)
	for label: String in OPTIONAL_CHARACTER_LABELS:
		optional.append("character_label_%s" % label)
	for index: String in ["1", "2", "3", "4"]:
		optional.append("character_tab_%s" % index)
	# Pantalla de carga (24 fotogramas + gauges vacío/lleno).
	for frame: int in 24:
		optional.append("loading_frame_%02d" % frame)
	optional.append("loading_gauge_empty")
	optional.append("loading_gauge_full")
	# Cinturón de acceso rápido (overlay del parche w21).
	optional.append("belt_bg")
	for state: String in OPTIONAL_BELT_TOGGLE_STATES:
		optional.append("belt_expand_%s" % state)
		optional.append("belt_minimize_%s" % state)
	for state: String in ["normal", "disabled"]:
		optional.append("belt_slot_%s" % state)
	# Iconos de item por vnum (un .tga completo por vnum).
	for vnum: String in OPTIONAL_ITEM_ICON_VNUMS:
		optional.append("item_icon_%s" % vnum)
	# Cursores del juego (puntero + icono de giro de cámara).
	optional.append_array(OPTIONAL_CURSORS)
	return optional


static func _is_safe_relative_png(value: String) -> bool:
	if (
		value.is_empty()
		or value.is_absolute_path()
		or "\\" in value
		or value.get_extension().to_lower() != "png"
	):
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


static func _is_image_size(value: Variant) -> bool:
	return (
		typeof(value) == TYPE_ARRAY
		and value.size() == 2
		and typeof(value[0]) in [TYPE_INT, TYPE_FLOAT]
		and typeof(value[1]) in [TYPE_INT, TYPE_FLOAT]
		and int(value[0]) > 0
		and int(value[1]) > 0
		and int(value[0]) <= 16_384
		and int(value[1]) <= 16_384
	)


static func _failure(code: String, detail: String) -> Dictionary:
	return {
		"ok": false,
		"code": code,
		"detail": detail,
		"textures": {},
		"metadata": {},
	}
