# Forma's menus: a panel over the theme with a stack of pages of rows. Forma owns it, so every
# theme has the same menus; themes only colour it. A row is a Dictionary:
#   label: String       what it is
#   detail: String      one line under it (optional)
#   heading: String     a section title above it (optional)
#   danger: bool        drawn as a warning (optional)
#   run: Callable       what A does
# B goes back a page; from the first page it closes the menu.
class_name Menu
extends Control

signal closed

const WIDTH := 760.0
const ROW := 84.0
const HEADING := 44.0
const MOVE := 0.15

const PANEL := Color(0.06, 0.07, 0.1, 0.94)
const LINE := Color("232838")
const ACCENT := Color("4cc9f0")
const DANGER := Color("ff5d73")
const TEXT := Color("e8ecf4")
const DIM := Color("8a93a8")

var _pages: Array[Dictionary] = []  # { title, rows, index }
var _panel: Panel
var _title: Label
var _list: Control
var _highlight: ColorRect
var _toast: Label
var _slide: Tween  # the panel sliding in or out
var _toast_tween: Tween


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_panel = Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.border_color = LINE
	style.border_width_left = 2
	_panel.add_theme_stylebox_override("panel", style)
	_panel.position = Vector2(1920, 0)
	_panel.size = Vector2(WIDTH, 1080)
	add_child(_panel)
	_title = _label(40, TEXT)
	_title.position = Vector2(48, 48)
	_title.size = Vector2(WIDTH - 96, 56)
	_panel.add_child(_title)
	_list = Control.new()
	_list.position = Vector2(0, 140)
	_list.size = Vector2(WIDTH, 1080 - 200)
	_list.clip_contents = true
	_panel.add_child(_list)
	_highlight = ColorRect.new()
	_highlight.color = Color(ACCENT, 0.14)
	_highlight.size = Vector2(WIDTH, ROW)
	_toast = _label(28, TEXT)
	_toast.position = Vector2(0, 960)
	_toast.size = Vector2(1920, 48)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.modulate.a = 0.0
	add_child(_toast)


func is_open() -> bool:
	return not _pages.is_empty()


## The title of the page showing; empty when the menu is closed.
func showing() -> String:
	return _pages[-1].title if is_open() else ""


## Opens the menu on a first page.
func open(title: String, rows: Array) -> void:
	_pages.clear()
	visible = true
	push(title, rows)
	# A close still sliding out would hide it when done.
	if _slide:
		_slide.kill()
	_slide = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_slide.tween_property(_panel, "position:x", 1920 - WIDTH, MOVE)


## A page over the current one; B comes back. `leave`, if given, is asked first when B or
## Start would leave it, and answers whether to go (it may push a page to ask the user).
func push(title: String, rows: Array, leave := Callable()) -> void:
	var page := { "title": title, "rows": rows, "index": 0 }
	if leave.is_valid():
		page.leave = leave
	_pages.append(page)
	_draw_page()


## A page of text to read, such as a game's description; up and down scroll it.
func push_text(title: String, text: String) -> void:
	_pages.append({ "title": title, "rows": [], "index": 0, "text": text })
	_draw_page()


## Redraws the current page with `rows`, keeping the selection: after a row changed.
func refresh(rows: Array) -> void:
	if is_open():
		_pages[-1].rows = rows
		_draw_page()


## Selects the row whose label starts with `label` and runs it, as A would. For the bench.
func choose(label: String) -> bool:
	if not is_open():
		return false
	var page: Dictionary = _pages[-1]
	for i in page.rows.size():
		if String(page.rows[i].label).trim_prefix("✓ ").trim_prefix("● ").begins_with(label):
			_select(i, false)
			page.rows[i].run.call()
			return true
	return false


func back() -> void:
	_pages.pop_back()
	if _pages.is_empty():
		close()
		return
	# A page drawn from what the one over it changed is drawn again (see `rebuild_on_return`).
	if _pages[-1].has("rebuild"):
		_pages[-1].rows = _pages[-1].rebuild.call()
	_draw_page()


## The current page's rows are made again by `rows` each time B comes back to it: for a page
## that sums up what a page over it chooses (a scrape's systems).
func rebuild_on_return(rows: Callable) -> void:
	if is_open():
		_pages[-1].rebuild = rows


func close() -> void:
	_pages.clear()
	if _slide:
		_slide.kill()
	_slide = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_slide.tween_property(_panel, "position:x", 1920.0, MOVE)
	# Hidden once out, unless a message is still showing (it hides the menu when it goes).
	_slide.tween_callback(func() -> void: visible = _toast.modulate.a > 0.0)
	closed.emit()


## A short message at the bottom of the screen, menu open or not.
func notify(message: String, seconds := 2.4) -> void:
	_toast.text = message
	# The message is the menu's: shown with it closed too (its panel stays out of sight), then
	# hidden again unless the menu opened meanwhile.
	visible = true
	if _toast_tween:
		_toast_tween.kill()
	_toast_tween = _toast.create_tween()
	_toast_tween.tween_property(_toast, "modulate:a", 1.0, 0.12)
	_toast_tween.tween_interval(seconds)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.4)
	_toast_tween.tween_callback(func() -> void:
		if not is_open():
			visible = false)


func _unhandled_input(event: InputEvent) -> void:
	if not is_open():
		return
	var page: Dictionary = _pages[-1]
	if page.has("text"):
		var text: Label = page.label
		if event.is_action_pressed("ui_down", true):
			text.position.y = maxf(text.position.y - 120, minf(0.0, _list.size.y - text.size.y))
		elif event.is_action_pressed("ui_up", true):
			text.position.y = minf(text.position.y + 120, 0.0)
		elif event.is_action_pressed("ui_cancel"):
			back()
		elif event.is_action_pressed("forma_start"):
			close()
		else:
			return
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_down", true):
		_select(page.index + 1)
	elif event.is_action_pressed("ui_up", true):
		_select(page.index - 1)
	elif event.is_action_pressed("ui_accept"):
		var row: Dictionary = page.rows[page.index]
		if row.has("run"):
			row.run.call()
	elif event.is_action_pressed("ui_cancel"):
		# A page with something unsaved asks first (`leave` answers whether to go).
		if page.has("leave") and not page.leave.call():
			pass
		else:
			back()
	elif event.is_action_pressed("forma_start"):
		if not page.has("leave") or page.leave.call():
			close()
	elif event.is_action_pressed("ui_left", true) or event.is_action_pressed("ui_right", true) \
			or event.is_action_pressed("ui_page_up", true) or event.is_action_pressed("ui_page_down", true):
		# Nothing here, but not the list behind either: it moved a page under the menu.
		pass
	else:
		return
	get_viewport().set_input_as_handled()


func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _draw_page() -> void:
	var page: Dictionary = _pages[-1]
	_title.text = page.title
	for child in _list.get_children():
		_list.remove_child(child)
		if child != _highlight:
			child.queue_free()
	if page.has("text"):
		var text := _label(26, TEXT)
		text.clip_text = false
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.text = page.text
		text.position = Vector2(48, 0)
		text.size = Vector2(WIDTH - 96, 0)
		_list.add_child(text)
		page["label"] = text
		return
	_list.add_child(_highlight)
	var y := 0.0
	page["tops"] = []
	for row: Dictionary in page.rows:
		if row.get("heading", "") != "":
			var heading := _label(22, ACCENT)
			heading.text = String(row.heading).to_upper()
			heading.position = Vector2(48, y + 12)
			heading.size = Vector2(WIDTH - 96, 28)
			_list.add_child(heading)
			y += HEADING
		page.tops.append(y)
		var label := _label(30, DANGER if row.get("danger", false) else TEXT)
		label.text = row.label
		label.position = Vector2(48, y + 8)
		label.size = Vector2(WIDTH - 96, 40)
		_list.add_child(label)
		var detail := _label(22, DIM)
		# One line, whatever it holds (a description has its own line breaks).
		detail.text = " ".join(String(row.get("detail", "")).split("\n", false))
		detail.position = Vector2(48, y + 46)
		detail.size = Vector2(WIDTH - 96, 30)
		_list.add_child(detail)
		y += ROW
	_select(page.index, false)


func _select(index: int, animate := true) -> void:
	var page: Dictionary = _pages[-1]
	if page.rows.is_empty():
		return
	page.index = clampi(index, 0, page.rows.size() - 1)
	var top: float = page.tops[page.index]
	# The list scrolls so the selected row stays in the lower part's view.
	var scroll := maxf(0.0, top - (_list.size.y - ROW * 2))
	for child in _list.get_children():
		if child != _highlight and not child.has_meta("y"):
			child.set_meta("y", child.position.y)
		if child != _highlight:
			child.position.y = child.get_meta("y") - scroll
	var y := top - scroll
	if animate:
		_highlight.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
			.tween_property(_highlight, "position:y", y, MOVE * 0.7)
	else:
		_highlight.position.y = y
