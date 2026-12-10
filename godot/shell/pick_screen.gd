# A whole-screen choice among pictures, over any theme: Who's playing? (each user's picture and
# name) and a user's picture (Forma's own, in a grid). The D-pad moves, A picks, B goes back
# when the screen allows it. Forma's own look, as the menu's.
class_name PickScreen
extends Control

const BG := Color("0b0d14")
const ACCENT := Color("4cc9f0")
const TEXT := Color("e8ecf4")
const DIM := Color("8a93a8")
const MOVE := 0.12

## What it asks of main: `blocked() -> bool` (the keyboard is up: it has the buttons), and
## `opened()` once it is on top (the keyboard goes over it).
var hooks := {}

var _title: Label
var _grid: Control
var _hints: FormaHints
var _say: Label
var _cells: Array[Control] = []
var _rings: Array[Panel] = []
var _at := 0
var _columns := 1
var _picked := Callable()
var _back := Callable()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var backdrop := ColorRect.new()
	backdrop.color = BG
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 56)
	_title.add_theme_color_override("font_color", TEXT)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.position = Vector2(0, 110)
	_title.size = Vector2(1920, 80)
	add_child(_title)
	_grid = Control.new()
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_grid)
	_hints = FormaHints.new()
	add_child(_hints)
	_say = _text("", 30, TEXT)
	_say.position = Vector2(0, 960)
	_say.size = Vector2(1920, 48)
	add_child(_say)


## A short message at the bottom, a few seconds.
func say(message: String) -> void:
	_say.text = message
	_say.modulate.a = 1.0
	var tween := _say.create_tween()
	tween.tween_interval(3.0)
	tween.tween_property(_say, "modulate:a", 0.0, 0.4)


func is_open() -> bool:
	return visible


## Shows `items` (`{ texture, label, detail }`), `columns` to a row, each `size` pixels, the one
## at `at` picked out. A calls `picked(index)`; B calls `back()` when given, else does nothing.
func open(title: String, items: Array, columns: int, size: int, at: int, picked: Callable, back := Callable()) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	move_to_front()
	if hooks.has("opened"):
		hooks.opened.call()
	_say.modulate.a = 0.0
	_title.text = title
	_picked = picked
	_back = back
	for old in _grid.get_children():
		old.queue_free()
	_cells.clear()
	_rings.clear()
	_columns = clampi(columns, 1, maxi(1, items.size()))
	var named := items.any(func(i: Dictionary) -> bool: return str(i.get("label", "")) != "")
	var gap := size * 0.35
	var cell := Vector2(size + gap, size + (110.0 if named else gap))
	var rows := ceili(items.size() / float(_columns))
	var top := maxf(240.0, (1080.0 - rows * cell.y) / 2.0 + 30.0)
	for i in items.size():
		var item: Dictionary = items[i]
		var row := i / _columns
		var in_row := mini(_columns, items.size() - row * _columns)
		var left := (1920.0 - in_row * cell.x) / 2.0
		var box := Control.new()
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.position = Vector2(left + (i % _columns) * cell.x + gap / 2.0, top + row * cell.y)
		box.size = Vector2(size, size)
		box.pivot_offset = box.size / 2.0
		_grid.add_child(box)
		var ring := Panel.new()
		var style := StyleBoxFlat.new()
		style.bg_color = Color.TRANSPARENT
		style.border_color = ACCENT
		style.set_border_width_all(6)
		style.set_corner_radius_all(int(size / 2.0) + 10)
		ring.add_theme_stylebox_override("panel", style)
		ring.position = Vector2(-10, -10)
		ring.size = Vector2(size + 20, size + 20)
		ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ring.visible = false
		box.add_child(ring)
		var picture := TextureRect.new()
		picture.texture = item.get("texture")
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		picture.size = box.size
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(picture)
		if named:
			var name := _text(str(item.get("label", "")), 34, TEXT)
			name.position = Vector2(-gap / 2.0, size + 22)
			name.size = Vector2(size + gap, 44)
			box.add_child(name)
			var detail := _text(str(item.get("detail", "")), 22, DIM)
			detail.position = Vector2(-gap / 2.0, size + 66)
			detail.size = Vector2(size + gap, 30)
			box.add_child(detail)
		_cells.append(box)
		_rings.append(ring)
	var hints := [{ "button": "pad:all" if rows > 1 else "pad:h", "label": "Choose" }, { "button": "A", "label": "OK" }]
	if back.is_valid():
		hints.append({ "button": "B", "label": "Back" })
	_hints.show_hints(hints)
	visible = true
	_at = -1
	_select(clampi(at, 0, maxi(0, items.size() - 1)))


func close() -> void:
	visible = false
	for old in _grid.get_children():
		old.queue_free()
	_cells.clear()
	_rings.clear()


func _text(text: String, font_size: int, colour: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", colour)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _select(index: int) -> void:
	if _cells.is_empty() or index < 0 or index >= _cells.size() or index == _at:
		return
	if _at >= 0 and _at < _cells.size():
		_rings[_at].visible = false
		_cells[_at].create_tween().tween_property(_cells[_at], "scale", Vector2.ONE, MOVE)
		_cells[_at].modulate = Color(1, 1, 1, 0.75)
	_at = index
	for i in _cells.size():
		_cells[i].modulate = Color.WHITE if i == _at else Color(1, 1, 1, 0.75)
	_rings[_at].visible = true
	_cells[_at].create_tween().tween_property(_cells[_at], "scale", Vector2(1.08, 1.08), MOVE)


func _unhandled_input(event: InputEvent) -> void:
	if not visible or (hooks.has("blocked") and hooks.blocked.call()):
		return
	if event.is_action_pressed("ui_right", true):
		if (_at + 1) % _columns != 0:
			_select(_at + 1)
	elif event.is_action_pressed("ui_left", true):
		if _at % _columns != 0:
			_select(_at - 1)
	elif event.is_action_pressed("ui_down", true):
		_select(_at + _columns)
	elif event.is_action_pressed("ui_up", true):
		_select(_at - _columns)
	elif event.is_action_pressed("ui_accept"):
		if _picked.is_valid():
			_picked.call(_at)
	elif event.is_action_pressed("ui_cancel"):
		if _back.is_valid():
			_back.call()
	elif not event.is_action_type():
		return
	get_viewport().set_input_as_handled()
