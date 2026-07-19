class_name LegacyCursorManager
extends Node

## Gestor de cursor del cliente online. Aplica el puntero canónico de Metin2
## como cursor por defecto y lo conmuta por el icono de giro mientras se orbita
## la cámara con el botón derecho, reproduciendo
## CPythonApplication::SetCursorNum(NORMAL / CAMERA_ROTATE) del cliente 0.4.1
## (ver PythonPlayerInputMouse.cpp NEW_SetMouseCameraState).
##
## Fail-closed: si los assets de cursor no están preparados (son opcionales en el
## catálogo), no se toca el cursor del sistema. La selección de cursor es lógica
## pura y testeable; el efecto (Input.set_custom_mouse_cursor) solo se aplica
## cuando hay ventana (no en modo headless).

const LegacyUiAssetCatalog = preload(
	"res://client/online/ui/legacy_ui_asset_catalog.gd"
)

const NORMAL_ID := "cursor_normal"
const CAMERA_ID := "cursor_camera"
# El puntero de Metin2 apunta a la esquina superior izquierda: el punto activo
# es la punta en (0,0). El icono de giro es simétrico, así que su punto activo
# va al centro del recorte de 32×32.
const NORMAL_HOTSPOT := Vector2.ZERO
const CAMERA_HOTSPOT := Vector2(16, 16)

# Número de aplicaciones reales de cursor. Sirve para verificar en test que un
# arrastre continuado no reaplica el cursor (evita parpadeos).
var apply_count := 0

var _normal_texture: Texture2D
var _camera_texture: Texture2D
var _is_orbiting := false
var _active_cursor_id := ""


# Lógica pura: qué cursor corresponde al estado de arrastre de la cámara.
static func cursor_id_for_state(is_orbiting: bool) -> String:
	return CAMERA_ID if is_orbiting else NORMAL_ID


# Carga las texturas de cursor desde el catálogo de UI heredada. Devuelve true
# solo si al menos el puntero por defecto está disponible.
func load_from_catalog(root_path := "") -> bool:
	var root := root_path
	if root.is_empty():
		root = LegacyUiAssetCatalog.default_root()
	var result := LegacyUiAssetCatalog.load_catalog(root)
	if not bool(result.ok):
		return false
	var textures: Dictionary = result.textures
	set_cursor_textures(
		textures.get(NORMAL_ID, null),
		textures.get(CAMERA_ID, null),
	)
	return _normal_texture != null


# Inyección directa de texturas (usada por el arranque tras cargar el catálogo y
# por los tests, sin depender del sistema de archivos).
func set_cursor_textures(normal_texture: Texture2D, camera_texture: Texture2D) -> void:
	_normal_texture = normal_texture
	_camera_texture = camera_texture


# Aplica el cursor por defecto del juego (puntero). Fail-closed.
func apply_default_cursor() -> void:
	_refresh_cursor()


# Conmuta entre puntero y cursor de giro según el arrastre de la cámara. La
# de-duplicación evita reaplicar el cursor en cada evento (sin parpadeos).
func set_orbiting(active: bool) -> void:
	if active == _is_orbiting:
		return
	_is_orbiting = active
	_refresh_cursor()


func get_active_cursor_id() -> String:
	return _active_cursor_id


func _refresh_cursor() -> void:
	_apply_cursor(cursor_id_for_state(_is_orbiting))


func _apply_cursor(cursor_id: String) -> void:
	if cursor_id == _active_cursor_id:
		return
	var texture := _texture_for(cursor_id)
	if texture == null:
		# Sin asset preparado no cambiamos el cursor del sistema.
		return
	_active_cursor_id = cursor_id
	apply_count += 1
	# En headless no hay ventana ni cursor que aplicar; la decisión ya quedó
	# registrada arriba para poder verificarla en test.
	if DisplayServer.get_name() != "headless":
		Input.set_custom_mouse_cursor(
			texture, Input.CURSOR_ARROW, _hotspot_for(cursor_id)
		)


func _texture_for(cursor_id: String) -> Texture2D:
	return _camera_texture if cursor_id == CAMERA_ID else _normal_texture


func _hotspot_for(cursor_id: String) -> Vector2:
	return CAMERA_HOTSPOT if cursor_id == CAMERA_ID else NORMAL_HOTSPOT
