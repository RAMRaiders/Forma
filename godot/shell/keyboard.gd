# Forma's keyboard for the gamepad, the same in every theme: the d-pad moves, A types, B deletes
# (or cancels when nothing is typed), X switches case, Y shows a password, Start finishes. A real
# keyboard types straight in, and Enter finishes.
#   var text = await keyboard.ask("Name contains", "mar")   # null when cancelled
class_name Keyboard
extends Control

signal answered(value)

const LETTERS := ["1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm-_."]
const SYMBOLS := ["1234567890", "!@#$%^&*()", "'\"/\\:;?+=", ",<>[]{}|~`"]
const DIGITS := ["123", "456", "789", ".0"]
const SPECIALS := [["shift", "Shift"], ["symbols", "#+="], ["space", "Space"], ["delete", "Delete"], ["done", "Done"]]

const KEY := Vector2(96, 80)
const GAP := 10.0
const PANEL := Color(0.06, 0.07, 0.1, 0.97)
const KEY_BG := Color("1a1f2e")
const ACCENT := Color("4cc9f0")
const TEXT := Color("e8ecf4")
const DIM := Color("8a93a8")

var _title: Label
var _field: Label
var _grid: Control
var _value := ""
var _secret := false
var _reveal := false
var _upper := false
var _symbols := false
var _layout := "text"
var _row := 0
var _col := 0
var _rows: Array = []  # of Array of { char } or { special, label }
var _keys: Array = []  # Panels, by row and column


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var panel := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.set_corner_radius_all(24)
	panel.add_theme_stylebox_override("panel", style)
	panel.position = Vector2(360, 260)
	panel.size = Vector2(1200, 640)
	add_child(panel)
	_title = _label(30, DIM)
	_title.position = Vector2(48, 32)
	_title.size = Vector2(1104, 40)
	panel.add_child(_title)
	_field = _label(44, TEXT)
	_field.position = Vector2(48, 80)
	_field.size = Vector2(1104, 64)
	panel.add_child(_field)
	_grid = Control.new()
	_grid.position = Vector2(48, 170)
	panel.add_child(_grid)


func is_open() -> bool:
	return visible


## Asks for a text. `layout` is "text", or "address" for digits and dots.
func ask(title: String, value := "", secret := false, layout := "text") -> Variant:
	_title.text = title
	_value = value
	_secret = secret
	_reveal = false
	_upper = false
	_symbols = false
	_layout = layout
	_row = 1 if layout == "text" else 0
	_col = 0
	_build_keys()
	visible = true
	return await answered


func _finish(value) -> void:
	visible = false
	answered.emit(value)


func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.clip_text = true
	return label


func _build_keys() -> void:
	for child in _grid.get_children():
		child.queue_free()
	_rows.clear()
	_keys.clear()
	var lines: Array = DIGITS if _layout == "address" else (SYMBOLS if _symbols else LETTERS)
	for line: String in lines:
		var row := []
		for c in line:
			row.append({ "char": c.to_upper() if _upper else c })
		_rows.append(row)
	var specials := []
	for s in SPECIALS:
		if _layout == "address" and s[0] in ["shift", "symbols", "space"]:
			continue
		specials.append({ "special": s[0], "label": s[1] })
	_rows.append(specials)
	for r in _rows.size():
		var row: Array = _rows[r]
		var panels := []
		var wide := 1.0 if r < _rows.size() - 1 else 2.0
		var x := 0.0
		for key: Dictionary in row:
			var panel := Panel.new()
			var style := StyleBoxFlat.new()
			style.bg_color = KEY_BG
			style.set_corner_radius_all(12)
			style.border_color = ACCENT
			panel.add_theme_stylebox_override("panel", style)
			panel.size = Vector2(KEY.x * wide + GAP * (wide - 1), KEY.y)
			panel.position = Vector2(x, r * (KEY.y + GAP))
			var label := _label(32, TEXT)
			label.text = key.get("char", key.get("label", ""))
			label.size = panel.size
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			panel.add_child(label)
			_grid.add_child(panel)
			panels.append(panel)
			x += panel.size.x + GAP
		_keys.append(panels)
	_show()


func _show() -> void:
	_row = clampi(_row, 0, _rows.size() - 1)
	_col = clampi(_col, 0, _rows[_row].size() - 1)
	for r in _keys.size():
		for c in _keys[r].size():
			var style: StyleBoxFlat = _keys[r][c].get_theme_stylebox("panel")
			var on: bool = r == _row and c == _col
			style.border_width_bottom = 4 if on else 0
			style.border_width_top = 4 if on else 0
			style.border_width_left = 4 if on else 0
			style.border_width_right = 4 if on else 0
	var shown := "•".repeat(_value.length()) if _secret and not _reveal else _value
	_field.text = shown + "_"


func _type(text: String) -> void:
	_value += text
	_show()


func _delete() -> void:
	if _value.is_empty():
		_finish(null)
		return
	_value = _value.substr(0, _value.length() - 1)
	_show()


func _press() -> void:
	var key: Dictionary = _rows[_row][_col]
	if key.has("char"):
		_type(key.char)
		return
	match key.special:
		"shift":
			_upper = not _upper
			_build_keys()
		"symbols":
			_symbols = not _symbols
			_build_keys()
		"space":
			_type(" ")
		"delete":
			_delete()
		"done":
			_finish(_value)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	# A real keyboard types straight in.
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
			_finish(_value)
		elif event.keycode == KEY_BACKSPACE:
			_delete()
		elif event.keycode == KEY_ESCAPE:
			_finish(null)
		elif event.unicode >= 32:
			_type(char(event.unicode))
		else:
			return
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_up", true):
		_row -= 1
	elif event.is_action_pressed("ui_down", true):
		_row += 1
	elif event.is_action_pressed("ui_left", true):
		_col -= 1
	elif event.is_action_pressed("ui_right", true):
		_col += 1
	elif event.is_action_pressed("ui_accept"):
		_press()
	elif event.is_action_pressed("ui_cancel"):
		_delete()
	elif event.is_action_pressed("forma_west"):
		_upper = not _upper
		_build_keys()
	elif event.is_action_pressed("forma_north"):
		_reveal = not _reveal
	elif event.is_action_pressed("forma_start"):
		_finish(_value)
	else:
		return
	if visible:
		_show()
	get_viewport().set_input_as_handled()
