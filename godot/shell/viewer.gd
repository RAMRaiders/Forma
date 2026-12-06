# Forma's reader, over everything: a magazine, a game's manual or its media, one page fitted to
# the screen, as the current Forma has it. Left and right (or L1 and R1) turn pages; A or R2
# zooms in, X or L2 out, and zoomed, the pad moves over the page (L1 and R1 still turn). B
# closes. A game's video is one of its media: it plays full screen, under the see-through
# window.
class_name Viewer
extends Control

signal closed

const ZOOMS := [1.0, 1.5, 2.0, 3.0, 4.0]
const PAN := 160.0

## What it asks of Forma: `see_through(on)` (a video shows under the window).
var hooks := {}

## The open document: `{ title, count, start, labels (names instead of numbers), page(at,
## width) -> file (may be awaited), video(at) -> game id or -1, on_page(at) }`.
var _doc := {}
var _at := 0
var _zoom := 0
var _pan := Vector2.ZERO
var _textures := {}
var _video_on := false
## Counts turns: a page that comes after the user moved on is not shown.
var _turn := 0
var _decoding: Array[int] = []

var _shade: ColorRect
var _page: TextureRect
var _status: Label


func _ready() -> void:
	# Main's size, whatever the screen draws (see main's stage).
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_shade = ColorRect.new()
	_shade.color = Color(0.02, 0.02, 0.03, 0.97)
	_shade.size = size
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shade)
	_page = TextureRect.new()
	_page.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_page.stretch_mode = TextureRect.STRETCH_SCALE
	_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_page)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 24)
	_status.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	_status.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_status.add_theme_constant_override("shadow_offset_y", 2)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.position = Vector2(0, size.y - 56)
	_status.size = Vector2(size.x, 40)
	add_child(_status)


func is_open() -> bool:
	return visible


func open(doc: Dictionary) -> void:
	_doc = doc
	_textures.clear()
	_zoom = 0
	visible = true
	_show(clampi(doc.get("start", 0), 0, maxi(doc.count - 1, 0)))


func close() -> void:
	if not visible:
		return
	_turn += 1
	_stop_video()
	visible = false
	_page.texture = null
	_textures.clear()
	closed.emit()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	get_viewport().set_input_as_handled()
	if event.is_action_pressed("ui_cancel"):
		close()
	elif event.is_action_pressed("ui_page_up") or event.is_action_pressed("ui_page_down"):
		_show(_at + (1 if event.is_action_pressed("ui_page_down") else -1))
	elif event.is_action_pressed("ui_accept") or event.is_action_pressed("forma_r2"):
		_set_zoom(_zoom + 1)
	elif event.is_action_pressed("forma_west") or event.is_action_pressed("forma_l2"):
		_set_zoom(_zoom - 1)
	elif _zoom > 0:
		var move := Vector2.ZERO
		if event.is_action_pressed("ui_left", true):
			move.x = PAN
		elif event.is_action_pressed("ui_right", true):
			move.x = -PAN
		elif event.is_action_pressed("ui_up", true):
			move.y = PAN
		elif event.is_action_pressed("ui_down", true):
			move.y = -PAN
		if move != Vector2.ZERO:
			_pan += move
			_layout()
	elif event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
		_show(_at + (1 if event.is_action_pressed("ui_right") else -1))


func _show(at: int) -> void:
	if at < 0 or at >= _doc.count:
		return
	_at = at
	_turn += 1
	var turn := _turn
	_zoom = 0
	_pan = Vector2.ZERO
	_stop_video()
	if _doc.has("on_page"):
		_doc.on_page.call(at)
	var video: int = _doc.video.call(at) if _doc.has("video") else -1
	if video >= 0:
		_page.texture = null
		_say("Starting the video…")
		var got = await Core.task(Core.video_play(video, Rect2(), false))
		if turn != _turn:
			return
		if got is Dictionary and got.get("playing", false):
			_video_on = true
			_shade.visible = false
			hooks.see_through.call(true)
			_say("")
		else:
			_say("This video does not play")
		return
	if _textures.has(at):
		_page.texture = _textures[at]
		_layout()
		_say("")
	else:
		_page.texture = null
		_say("Loading…")
		var texture = await _load(at)
		if turn != _turn:
			return
		if texture == null:
			_say("This page cannot be shown")
			return
		_page.texture = texture
		_layout()
		_say("")
	# The next page, ready when the user turns to it.
	if at + 1 < _doc.count and not _textures.has(at + 1) and (not _doc.has("video") or _doc.video.call(at + 1) < 0):
		_load(at + 1)


func _say(note: String) -> void:
	var where: String
	var labels: Array = _doc.get("labels", [])
	if _at < labels.size():
		where = labels[_at]
	else:
		where = "%d / %d" % [_at + 1, _doc.count]
	var bits := [_doc.title, where]
	if _zoom > 0:
		bits.append("×%s" % ZOOMS[_zoom])
	if note != "":
		bits.append(note)
	_status.text = " · ".join(bits)


## The page's picture, decoded off the main thread and kept; null when there is none.
func _load(at: int) -> Texture2D:
	var file = await _doc.page.call(at, int(size.x))
	if not file is String or file == "":
		return null
	for task in _decoding.duplicate():
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_decoding.erase(task)
	var result := [null, false]
	_decoding.append(WorkerThreadPool.add_task(func() -> void:
		result[0] = Image.load_from_file(file)
		result[1] = true))
	while not result[1]:
		await get_tree().process_frame
	if result[0] == null or result[0].is_empty():
		return null
	var texture := ImageTexture.create_from_image(result[0])
	# Only those near are kept: a magazine has hundreds of pages.
	for kept: int in _textures.keys():
		if absi(kept - _at) > 1:
			_textures.erase(kept)
	_textures[at] = texture
	return texture


func _set_zoom(level: int) -> void:
	if _page.texture == null:
		return
	_zoom = clampi(level, 0, ZOOMS.size() - 1)
	if _zoom == 0:
		_pan = Vector2.ZERO
	_layout()
	_say("")


## The page fitted to the screen, times the zoom, moved by the pan (kept on the screen).
func _layout() -> void:
	if _page.texture == null:
		return
	var picture := _page.texture.get_size()
	var zoom: float = ZOOMS[_zoom]
	var fit: float = minf(size.x / picture.x, size.y / picture.y) * zoom
	var shown: Vector2 = picture * fit
	var room: Vector2 = ((shown - size) / 2).max(Vector2.ZERO)
	_pan = _pan.clamp(-room, room)
	_page.size = shown
	_page.position = (size - shown) / 2 + _pan


func _stop_video() -> void:
	if not _video_on:
		return
	_video_on = false
	_shade.visible = true
	Core.video_stop()
	hooks.see_through.call(false)


func _exit_tree() -> void:
	for task in _decoding:
		WorkerThreadPool.wait_for_task_completion(task)
