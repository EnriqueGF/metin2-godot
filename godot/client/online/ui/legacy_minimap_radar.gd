class_name LegacyMiniMapRadar
extends Control

const RADAR_CENTER := Vector2(64.0, 64.0)
const RADAR_RADIUS := 56.0
const SOURCE_TO_PIXEL := 0.012

var _position_x := 0
var _position_y := 0
var _empire_id := 1
var _zoom := 1.0
var _mobs: Array[Dictionary] = []
var _npcs: Array[Dictionary] = []
var _drops: Array[Dictionary] = []


func adjust_zoom(factor: float) -> void:
	_zoom = clampf(_zoom * factor, 0.5, 4.0)
	queue_redraw()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(128.0, 128.0)
	queue_redraw()


func render(state: RefCounted) -> void:
	_position_x = int(state.position_x)
	_position_y = int(state.position_y)
	_empire_id = int(state.empire_id)
	_mobs.assign(state.visible_mobs)
	_npcs.assign(state.visible_npcs)
	_drops.assign(state.visible_drops)
	queue_redraw()


func _draw() -> void:
	var terrain_color := {
		1: Color(0.20, 0.28, 0.13, 0.96),
		2: Color(0.26, 0.23, 0.12, 0.96),
		3: Color(0.13, 0.24, 0.25, 0.96),
	}.get(_empire_id, Color(0.19, 0.24, 0.14, 0.96)) as Color
	draw_circle(RADAR_CENTER, RADAR_RADIUS, terrain_color)
	for radius: float in [20.0, 40.0, RADAR_RADIUS]:
		draw_arc(
			RADAR_CENTER,
			radius,
			0.0,
			TAU,
			64,
			Color(0.78, 0.72, 0.47, 0.13),
			1.0,
		)
	draw_line(
		RADAR_CENTER + Vector2(-RADAR_RADIUS, 0.0),
		RADAR_CENTER + Vector2(RADAR_RADIUS, 0.0),
		Color(0.78, 0.72, 0.47, 0.10),
	)
	draw_line(
		RADAR_CENTER + Vector2(0.0, -RADAR_RADIUS),
		RADAR_CENTER + Vector2(0.0, RADAR_RADIUS),
		Color(0.78, 0.72, 0.47, 0.10),
	)
	_draw_records(_mobs, Color(0.94, 0.19, 0.13), 2.0)
	_draw_records(_npcs, Color(0.95, 0.79, 0.18), 2.2)
	_draw_records(_drops, Color(0.25, 0.85, 1.0), 1.8)
	var player := PackedVector2Array([
		RADAR_CENTER + Vector2(0.0, -5.0),
		RADAR_CENTER + Vector2(-4.0, 4.0),
		RADAR_CENTER + Vector2(4.0, 4.0),
	])
	draw_colored_polygon(player, Color.WHITE)
	draw_polyline(player, Color(0.08, 0.08, 0.08), 1.0)


func _draw_records(records: Array[Dictionary], color: Color, radius: float) -> void:
	for record: Dictionary in records:
		if record.has("alive") and not bool(record.alive):
			continue
		var offset := Vector2(
			float(int(record.get("position_x", 0)) - _position_x),
			float(int(record.get("position_y", 0)) - _position_y),
		) * SOURCE_TO_PIXEL * _zoom
		if offset.length() > RADAR_RADIUS - 3.0:
			offset = offset.normalized() * (RADAR_RADIUS - 3.0)
		draw_circle(RADAR_CENTER + offset, radius, color)
