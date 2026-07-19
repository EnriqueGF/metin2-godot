class_name SafeboxWindow
extends LegacyBoard

## Ventana de ALMACÉN (safebox / caja fuerte) recompuesta 1:1 desde el cliente
## original. Extiende LegacyBoard (marco 9-slice de root/ui.py, barra de título
## arrastrable y botón de cierre), igual que inventory_window.gd / skill_window.gd;
## esta clase coloca DENTRO de `content` la rejilla paginada de slots, las pestañas de
## página y los botones inferiores usando las coordenadas EXACTAS del original.
##
## PROVENANCE (client-0.4.1/bin/pack): el layout del almacén son DATOS + LÓGICA:
##   - datos estáticos: uiscript/uiscript/safeboxwindow.py:3-24 -> SafeboxWindow 176x250
##     (tamaño inicial), estilo ("movable","float"). TitleBar (8,7) w=161 color yellow,
##     TitleName centrado en (77,3) = uiScriptLocale.SAFE_TITLE (safeboxwindow.py:30-42).
##     ChangePasswordButton (0,58) y ExitButton (0,37), ambos large_button.sub con
##     horizontal_align "center" + vertical_align "bottom" (safeboxwindow.py:47-76).
##   - lógica que construye la rejilla y pagina: root/uisafebox.py:232-366:
##       * la rejilla wndItem (ui.GridSlotWindow) se posiciona en (8,35) (uisafebox.py:246).
##       * SetTableSize (uisafebox.py:351-366) hace ArrangeSlot(0, SAFEBOX_SLOT_X_COUNT=5,
##         SAFEBOX_SLOT_Y_COUNT=9, 32, 32, 0, 0) -> 5x9 = 45 celdas 32x32 por página, con
##         SetSlotBaseImage Slot_Base.sub.
##       * el board se redimensiona a 176 x (130 + 32*9) = 176x418 al mostrar una página
##         completa (uisafebox.py:363-365).
##       * pestañas de página: __MakePageButton (uisafebox.py:312-336) crea RadioButton
##         tab_button_middle.sub (52x19) en y=85 con align vertical bottom + horizontal
##         center, paso 52 y texto I/II/III; el nº de páginas es min(3, size/9)
##         (uisafebox.py:353-354).
##   - constantes: PythonSafeBox.h:8-10 -> SAFEBOX_SLOT_X_COUNT=5, SAFEBOX_SLOT_Y_COUNT=9,
##     SAFEBOX_PAGE_SIZE = 5*9 = 45.
##
## Semántica de alineación (EterPythonLib/PythonWindow.cpp:226-292):
##   vertical_align bottom -> top = alto_del_padre - y ; horizontal_align center ->
##   left = (ancho_del_padre - ancho_del_widget)/2 + x. De ahí salen las cotas absolutas
##   de las pestañas y los dos botones sobre el board de 176x418.
##
## Tamaños de asset (recortes .sub del original, verificados): slot_base.sub 32x32,
## large_button_01.sub 88x21, tab_button_middle_01.sub 52x19.
##
## ESTADO INERTE / nota de fidelidad honesta:
## El sistema de almacén AÚN NO EXISTE (no hay módulo `safebox`, ni paquetes
## SendSafebox*). Esta ventana es una recreación FIEL del LAYOUT, no funcionalidad de
## almacén: reproduce el marco, la rejilla de 45 celdas de una página, las pestañas de
## página y los botones inferiores en sus cotas canónicas, en estado inerte (celdas
## vacías, pestañas y "Cambiar contraseña" deshabilitados). NO inventa ítems guardados.
## Cuando exista el backend se poblará aquí sin mover geometría (RefreshSafebox del
## original).
##
## Diferencias documentadas frente a la fuente (honestidad de provenance):
##   - 0.4.1 NO tiene campo de yang visible en el almacén: en el uiscript no hay hijo
##     "Money", y en uisafebox.py el slot de dinero está COMENTADO (uisafebox.py:276-278)
##     con RefreshSafeboxMoney vacío (uisafebox.py:382-384). El dinero se depositaba
##     arrastrando yang sobre un slot. Por fidelidad NO se inventa un campo de yang.
##   - nº de páginas: es dato del servidor (1-3 según el tamaño del almacén del jugador).
##     Sin backend se muestra la configuración canónica MÁXIMA (3 pestañas) inerte, con
##     la pestaña I seleccionada; la rejilla visible es siempre una página de 45 celdas.
##   - tab_button_middle.sub no está en el manifest legacy: las pestañas se dibujan como
##     botones anotados a su tamaño canónico (52x19), igual que los botones de grupo de
##     skill_window.gd. El botón "Cerrar" sí usa las piezas large_button del catálogo.

const OnlineClientState = preload("res://client/online/online_client_state.gd")

# Constantes del almacén (PythonSafeBox.h:8-10).
const SLOT_X_COUNT := 5
const SLOT_Y_COUNT := 9
const PAGE_SIZE := SLOT_X_COUNT * SLOT_Y_COUNT  # 45

# Board de una página completa: 176 x (130 + 32*9) = 176x418 (uisafebox.py:363-365).
const BOX_WIDTH := 176.0
const BOARD_SIZE := Vector2(BOX_WIDTH, 130.0 + 32.0 * float(SLOT_Y_COUNT))  # (176, 418)

# Rejilla wndItem en (8,35), 5x9 celdas 32x32 paso 32 (uisafebox.py:246,359).
const GRID_ORIGIN := Vector2(8.0, 35.0)
const CELL_STEP := 32.0
const SLOT_SIZE := Vector2(32.0, 32.0)

# Pestañas de página (tab_button_middle.sub 52x19): y=85 align vertical bottom, paso 52,
# align horizontal center (uisafebox.py:322-333). Máximo 3 páginas (uisafebox.py:354).
const PAGE_TAB_SIZE := Vector2(52.0, 19.0)
const PAGE_TAB_BOTTOM_Y := 85.0
const PAGE_TAB_STEP := 52.0
const MAX_PAGES := 3

# Botones inferiores large_button.sub (88x21), align horizontal center + vertical bottom
# (safeboxwindow.py:47-76).
const LARGE_BUTTON_SIZE := Vector2(88.0, 21.0)
const CHANGE_PASSWORD_BOTTOM_Y := 58.0  # safeboxwindow.py:52
const EXIT_BOTTOM_Y := 37.0             # safeboxwindow.py:67

const _FONT_COLOR := Color(0.95, 0.92, 0.80)
const _CAPTION_COLOR := Color(0.94, 0.88, 0.66)
const _TAB_DOWN_COLOR := Color(0.96, 0.82, 0.32)

# Celdas de la página visible (45), creadas una sola vez en _init (inertes).
var _item_slots: Array[Control] = []
var _page_tabs: Array[Button] = []
var _change_password_button: Button
var _exit_button: Button
var _current_page := 0


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "ALMACÉN")
	_build_item_grid()
	_build_page_tabs()
	_build_bottom_buttons()


# --- Construcción de la vista (una sola vez) --------------------------------

# Rejilla de la página visible: 45 celdas (5x9) en (8,35), paso 32. Índice canónico
# (fila*5 + columna), el mismo con el que uisafebox.py llama a SetItemSlot(i, ...).
func _build_item_grid() -> void:
	for row: int in range(SLOT_Y_COUNT):
		for col: int in range(SLOT_X_COUNT):
			var index := row * SLOT_X_COUNT + col
			var cell := _make_slot_cell()
			cell.name = "SafeboxSlot%02d" % index
			cell.position = (
				GRID_ORIGIN + Vector2(float(col) * CELL_STEP, float(row) * CELL_STEP)
			)
			content.add_child(cell)
			_item_slots.append(cell)


# Pestañas de página (I/II/III). Centradas: pos = -int((n-1)/2 * 52), y luego el motor
# aplica horizontal_align center -> left = (176 - 52)/2 + pos (PythonWindow.cpp:286-288).
# Para 3 páginas -> pos {-52, 0, 52} -> left {10, 62, 114}, arriba en y = 418 - 85 = 333.
func _build_page_tabs() -> void:
	var group := ButtonGroup.new()
	var start_pos := -int(float(MAX_PAGES - 1) / 2.0 * PAGE_TAB_STEP)
	var romans := ["I", "II", "III"]
	for i: int in range(MAX_PAGES):
		var pos := float(start_pos) + float(i) * PAGE_TAB_STEP
		var left := (BOX_WIDTH - PAGE_TAB_SIZE.x) / 2.0 + pos
		var top := BOARD_SIZE.y - PAGE_TAB_BOTTOM_Y
		var tab := Button.new()
		tab.name = "SafeboxPageTab%d" % (i + 1)
		tab.flat = true
		tab.toggle_mode = true
		tab.focus_mode = Control.FOCUS_NONE
		tab.button_group = group
		tab.custom_minimum_size = PAGE_TAB_SIZE
		tab.size = PAGE_TAB_SIZE
		tab.position = Vector2(left, top)
		tab.text = romans[i]
		tab.tooltip_text = "Página %d del almacén" % (i + 1)
		tab.add_theme_font_size_override("font_size", 11)
		tab.add_theme_color_override("font_color", _CAPTION_COLOR)
		# Sin backend de almacén: la rejilla es la misma (vacía) en toda página, así que
		# las pestañas quedan inertes con la I seleccionada (uisafebox.py:336 Down()).
		tab.disabled = true
		tab.button_pressed = i == 0
		content.add_child(tab)
		_page_tabs.append(tab)


func _build_bottom_buttons() -> void:
	# Cerrar (ExitButton): acción de pura UI, faithful sin backend -> oculta la ventana
	# (el original envía /safebox_close, uisafebox.py:389-390; aquí sólo cierra).
	_exit_button = _make_large_button("ExitButton", "Cerrar", EXIT_BOTTOM_Y)
	_exit_button.pressed.connect(hide_window)
	# Cambiar contraseña: necesita el backend del almacén -> inerte/deshabilitado.
	_change_password_button = _make_large_button(
		"ChangePasswordButton", "Cambiar contraseña", CHANGE_PASSWORD_BOTTOM_Y
	)
	_change_password_button.disabled = true
	_change_password_button.tooltip_text = (
		"Cambiar la contraseña del almacén (inerte hasta que exista el sistema)"
	)


# Botón inferior large_button centrado y anclado al fondo del board.
func _make_large_button(button_name: String, label_text: String, bottom_y: float) -> Button:
	var button := Button.new()
	button.name = button_name
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = LARGE_BUTTON_SIZE
	button.size = LARGE_BUTTON_SIZE
	var left := (BOX_WIDTH - LARGE_BUTTON_SIZE.x) / 2.0
	button.position = Vector2(left, BOARD_SIZE.y - bottom_y)
	button.text = label_text
	button.add_theme_font_size_override("font_size", 11)
	button.add_theme_color_override("font_color", _FONT_COLOR)

	var bg := _texture("button_large_01")
	if bg != null:
		var bg_rect := TextureRect.new()
		bg_rect.name = "Bg"
		bg_rect.texture = bg
		bg_rect.stretch_mode = TextureRect.STRETCH_SCALE
		bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg_rect.show_behind_parent = true
		button.add_child(bg_rect)

	content.add_child(button)
	return button


# Celda base de almacén: la misma pieza canónica que usan inventario/skills/quickslots
# (taskbar_slot_base = Slot_Base.sub, 32x32). Inerte (mouse IGNORE) para no bloquear el
# arrastre de la ventana; lleva un Icon oculto donde el futuro backend de almacén
# colocará el icono real, sin mover geometría.
func _make_slot_cell() -> Control:
	var cell := Control.new()
	cell.custom_minimum_size = SLOT_SIZE
	cell.size = SLOT_SIZE
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var bg := _texture("taskbar_slot_base")
	if bg != null:
		var bg_rect := TextureRect.new()
		bg_rect.name = "Background"
		bg_rect.texture = bg
		bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(bg_rect)

	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Vacío hasta que exista el sistema de almacén: NO se inventan ítems guardados.
	icon.visible = false
	cell.add_child(icon)
	return cell


# --- Render -----------------------------------------------------------------

# Fail-closed: sólo valida el estado. El almacén no está implementado, así que la
# rejilla queda vacía; render() existe para el contrato del HUD (paridad con las otras
# ventanas) y para no romper cuando el mundo refresca la UI. Idempotente.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return
	# Sin backend de almacén: nada que pintar. Cuando exista se poblarán aquí las 45
	# celdas de la página actual (_item_slots) con RefreshSafebox del original.


# --- Accesores (para el HUD y los tests) ------------------------------------

func item_slot_count() -> int:
	return _item_slots.size()


func page_tab_count() -> int:
	return _page_tabs.size()
