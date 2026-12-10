# The theme contract (#341). A theme draws the browsing, and only that: a level of groups
# (systems, makers, genres, years, the user's own) and a group's games. Forma keeps everything
# else: where the user is, the pad, the menus, the loading screen, launching. It calls these as
# the user moves, and a theme answers by drawing.
#
# A theme is a script (or a scene whose root has one) extending FormaTheme, drawn full screen at
# 1920×1080 under Forma's menus. Its files are a Godot pack (.pck or .zip) holding
# res://themes/<id>/theme.json and what that names, installed as <id>.pck in Forma's themes
# folder (see ThemeStore). theme.json: { "name", "version", "author", "description", "main":
# "res://themes/<id>/<file>.gd or .tscn" }. A pack cannot replace Forma's own files.
#
# Keep the Pi in mind (the PC has room to spare): move things with tweens of position, scale and
# opacity; no endless animations at `light`; art comes decoded off the main thread
# (`request_art`).
class_name FormaTheme
extends Control

## How much the box can draw: `light` (Pi 4), `normal` (Pi 5) or `full` (a PC). Set by Forma
## before `warm_up`; a theme draws less at `light`.
var quality := "normal"
## The systems by name, `{ name, fullname, maker, year, hardware, games, theme }`, for what a
## system's card says (`theme`: the name Batocera's themes know it by).
var systems := {}
## The theme's id, and the settings its theme.json declares (`[{ key, label, description,
## group, select, type: toggle | choice, choices: [{ value, label }], default }]`): Forma's menu
## shows and sets them (Start → Theme, and Select on the lists in `select`).
var id := ""
var declared: Array = []

var _art_cache := {}
## Decodes still running: waited for before the theme goes, so none ends on a freed one.
var _decoding: Array[int] = []


# --- What Forma calls ------------------------------------------------------------------------

## Behind the loading screen, once: draw what the first screens will show, so that nothing is
## prepared on the first real move (on the Pi that was a 135 ms pause). `groups`: the first
## level's items; `games`: a few games. May be awaited.
func warm_up(_groups: Array, _games: Array) -> void:
	pass


## Which screen shows: `groups`, `games`, or `` (none: loading, or a game running).
func show_screen(_which: String) -> void:
	pass


## A level of groups to draw. `group_by` is `system` when they are systems (each item's `key`
## is then the system's name: `system_of`), else the property grouped by (`genre`, `year`…).
func show_groups(_items: Array, _group_by: String) -> void:
	pass


## The group at `index` is selected. `animate` is false when a level is first shown.
func select_group(_index: int, _animate: bool) -> void:
	pass


## A group's games to draw: the core's games, `{ id, name, system, releaseDate, genre, players,
## favorite… }`.
func show_games(_games: Array) -> void:
	pass


func select_game(_index: int, _animate: bool) -> void:
	pass


## The game at `index` changed in place (a favourite set or unset): what shows of it is drawn
## again, the selection staying where it is. A theme that does not say draws it as selected anew.
func game_changed(index: int) -> void:
	select_game(index, false)


## How many games left and right move by.
func page_size() -> int:
	return 13


## Where the selected game's video should play, in screen pixels (1920×1080); an empty Rect2
## for none. Forma plays it there, under everything, once the selection has rested, and leaves
## that area of its own backdrop open: the theme must draw nothing over it while it shows.
func video_area() -> Rect2:
	return Rect2()


## The video shows (`on`), or has gone: hide what is drawn in its area, and show it again.
func video_shown(_on: bool) -> void:
	pass


## A word for the user where the selection is: `No games yet`, a game that did not start.
func show_message(_text: String) -> void:
	pass


# --- Helpers for themes ----------------------------------------------------------------------

static func item_name(item: Dictionary) -> String:
	if item.has("label"):
		return item.label if item.label != "" else "Unknown"
	return item.get("name", "")


## `9449` as `9,449`.
static func number(n: int) -> String:
	var digits := str(absi(n))
	var out := ""
	while digits.length() > 3:
		out = "," + digits.right(3) + out
		digits = digits.left(-3)
	return ("-" if n < 0 else "") + digits + out


## The systems with games of a kind (Batocera's hardware word: console, portable…).
func systems_of_kind(kind: String) -> Array:
	return systems.values().filter(func(s: Dictionary) -> bool:
		return s.get("hardware", "") == kind and s.get("games", 0) > 0)


## The system a group is, when the level groups by system; empty otherwise.
func system_of(item: Dictionary, group_by: String) -> Dictionary:
	return systems.get(item.get("key", ""), {}) if group_by == "system" else {}


## One of the theme's settings: as set, else its default.
func setting(key: String) -> Variant:
	var value = Core.setting("theme.%s.%s" % [id, key])
	if value != null:
		return value
	for one: Dictionary in declared:
		if one.get("key") == key:
			return one.get("default")
	return null


## One of the theme's settings was changed in Forma's menu (Forma then shows the screen again).
func setting_changed(_key: String, _value: Variant) -> void:
	pass


## The levels above the one showing, from the top: `[{ items, groupBy, index }]` (the groups
## each showed and the one opened), each time a level shows, before it. A theme may keep them in
## sight: the kinds across while a kind's systems run down under the one opened, say.
func show_path(_parents: Array) -> void:
	pass


## Whether up and down open the selected group here (`group_by`: `hardware`…), as A does: what
## is in it comes down under it, left and right in it go on to the next group's, and up (on its
## first row, in a list) goes back. False: up and down do nothing on groups that run across.
func down_opens(_group_by: String) -> bool:
	return false


## Whether what is in the selected group shows under it before it is opened (`group_by`:
## `hardware`, `system`…): Forma then reads it at each selection and gives it to `show_preview`.
func previews(_group_by: String) -> bool:
	return false


## What is in the selected group, for a theme that `previews` it: the first of its groups or
## games (`kind`: `groups` or `games`), as `show_groups` or `show_games` would get them.
func show_preview(_items: Array, _kind: String) -> void:
	pass


## Whether LB and RB step a view's top level that groups by `group_by` (`hardware`…) from
## anywhere under it: its next group opens in place of the one open.
func steps_top(_group_by: String) -> bool:
	return false


## Whether these groups (`group_by`: `system`, `hardware`…) run down here: up and down choose
## among them, and left and right step the level above to its next group and open it (another
## kind's systems). False: they run across, left and right choose (the default).
func groups_down(_group_by: String) -> bool:
	return false


## Whether left and right turn something of the selected game here (a box), not page the list.
func turns() -> bool:
	return false


## Left (-1) or right (1) on a game, when `turns` says the theme turns: true when it did.
func turn(_direction: int) -> bool:
	return false


## Someone pressed something: what a theme lets settle when nobody uses Forma may move again.
func pressed() -> void:
	pass


## The screensaver shows (`on`) or has gone: anything that moves by itself should stop meanwhile.
func rest(_on: bool) -> void:
	pass


## Where the user is, from the view's top: the groups opened to get here (`["Consoles",
## "Mega Drive"]`), empty at the top. A theme may show it as breadcrumbs.
func show_trail(_labels: Array) -> void:
	pass


## How long the player rests on a game before its video is asked for (`video_area`), in seconds.
func video_wait() -> float:
	return 1.5


## The buttons that do something here and what (`[{ button, label }]`, see FormaHints), each
## time they change: a theme that draws them itself answers true (a FormaHints in its own
## fonts and colours, say); otherwise Forma draws its own bar at the bottom right.
func show_hints(_hints: Array) -> bool:
	return false


## The view this theme shows the library best in, used where the user chose none: a view's
## id (`kind-system`, `systems`…), or "" for Forma's default.
func suggested_view() -> String:
	return ""


## Where Batocera keeps its systems' logos (its Carbon theme's, on every box), as SVG.
const SYSTEM_LOGOS := "/usr/share/emulationstation/themes/es-theme-carbon/art/logos"


## A system's logo as Batocera has it, an SVG file; "" where there is none (or off Batocera).
## Batocera files it under the system's theme name (`atarijaguar.svg` for `jaguar`).
func system_logo_file(system: String) -> String:
	if system == "":
		return ""
	for name in [str(systems.get(system, {}).get("theme", system)), system]:
		var file := SYSTEM_LOGOS.path_join(name + ".svg")
		if FileAccess.file_exists(file):
			return file
	return ""


## A game's year, genre and players, as words: ["1991", "Platform", "1-2 players"].
static func game_facts(game: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var released = game.get("releaseDate")
	if released is String and released.length() >= 4:
		out.append(released.substr(0, 4))
	if game.get("genre") is String:
		out.append(game.genre)
	var players = game.get("players")
	if players is String:
		out.append("1 player" if players == "1" else "%s players" % players)
	return out


## A game's art of `kind` (`image`, `thumbnail`, `marquee`…) at `width`, found and decoded off
## the main thread: `done(game_id, texture)` follows, at once when it is cached, never when there
## is none.
## Check the game is still the one wanted before showing it.
func request_art(game_id: int, kind: String, width: int, done: Callable) -> void:
	width = _art_width(width)
	var key := "%d/%s/%d" % [game_id, kind, width]
	if _art_cache.has(key):
		done.call(game_id, _art_cache[key])
		return
	# Found to have none a moment ago: not asked again while scrolling past.
	if Time.get_ticks_msec() < int(_no_art.get(key, 0)):
		return
	# Asked already and on its way: this one waits for the same picture.
	if _asking.has(key):
		_asking[key].append(done)
		return
	_asking[key] = [done]
	# Which file is a database lookup and a file check: on the core's reader thread, so the
	# main thread waits for neither (1–4 ms a call on a Pi 5 at light).
	var file := ""
	var id: int = Core.art_later(game_id, kind, width)
	if id < 0:
		file = Core.art(game_id, kind, width)
	else:
		var answer = await Core.task(id)
		file = answer if answer is String else ""
	if file == "":
		_asking.erase(key)
		_no_art[key] = Time.get_ticks_msec() + NO_ART_FOR_MS
		return
	# Finished decodes are waited for (each must be, once) and let go.
	for task in _decoding.duplicate():
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_decoding.erase(task)
	_decoding.append(WorkerThreadPool.add_task(_decode.bind(key, game_id, file, width)))


## Pictures asked for and on their way, by key: who waits for each.
var _asking := {}
## Art a game was found not to have, by key: until when it is not asked again. A minute: a
## scrape may bring it.
var _no_art := {}
const NO_ART_FOR_MS := 60000
## The pictures kept, in pixels at most: the oldest go first. Rows' logos are small, a game's
## art behind the list large; about 32 MB.
const ART_PIXELS := 8_000_000
var _art_pixels := 0


## A game's art of `kind` at `width` if it was read already (by `request_art`), else null.
func cached_art(game_id: int, kind: String, width: int) -> Texture2D:
	return _art_cache.get("%d/%s/%d" % [game_id, kind, _art_width(width)])


## The width art is read at: at light the screen is drawn at 720p, so two thirds of the pixels
## are enough, and less goes to the GPU.
func _art_width(width: int) -> int:
	return ceili(width * 2.0 / 3.0) if quality == "light" else width


## After a game, what it earned on RetroAchievements (`{ game, unlocked, points }`): a theme
## that draws it itself answers true; otherwise Forma shows its own card.
func show_unlocks(_session: Dictionary) -> bool:
	return false


## Who is playing, the pads and the connection (`{ user, controllers: [{ player, name, kind }],
## network: { kind, internet } | null }`), each time it changes: a theme that draws it itself
## answers true; otherwise Forma draws its own, ending at `status_corner`.
func show_status(_status: Dictionary) -> bool:
	return false


## The colour Forma draws its status in, on the screen showing now: light on a dark theme (the
## default), dark on a light one. Asked each time a screen shows.
func status_ink() -> Color:
	return Color(0.93, 0.95, 1.0)


## The top-right corner of Forma's status, in screen pixels (1920×1080): it grows leftwards.
func status_corner() -> Vector2:
	return Vector2(1872, 52)


## The top-left corner of who is playing (their picture and name), in screen pixels: it grows
## rightwards.
func user_corner() -> Vector2:
	return Vector2(48, 52)


## Who is playing ends at `x` (at `user_corner().x` when no one is shown): what the theme draws
## top left can start after it.
func user_shown(_x: float) -> void:
	pass


## A game's art changed (turned, removed): what is kept of it goes, so it is read again.
func forget_art(game_id: int) -> void:
	for key: String in _art_cache.keys():
		if key.begins_with("%d/" % game_id):
			_drop_art(key)
	for key: String in _no_art.keys():
		if key.begins_with("%d/" % game_id):
			_no_art.erase(key)


## On a worker: the file read, and made `width` wide when it is much wider (a picture whose
## thumbnail is not made yet), so that no large picture goes to the GPU from the main thread.
func _decode(key: String, game_id: int, file: String, width: int) -> void:
	var image := Image.load_from_file(file)
	if image != null and image.get_width() > width * 3 / 2:
		image.resize(width, maxi(1, image.get_height() * width / image.get_width()), Image.INTERPOLATE_LANCZOS)
	_decoded.call_deferred(key, game_id, image)


func _decoded(key: String, game_id: int, image: Image) -> void:
	var waiting: Array = _asking.get(key, [])
	_asking.erase(key)
	if image == null:
		return
	var texture := ImageTexture.create_from_image(image)
	_drop_art(key)
	_art_cache[key] = texture
	_art_pixels += image.get_width() * image.get_height()
	# The oldest kept go (a dictionary keeps the order things went in).
	while _art_pixels > ART_PIXELS and _art_cache.size() > 1:
		_drop_art(_art_cache.keys()[0])
	for done: Callable in waiting:
		done.call(game_id, texture)


func _drop_art(key: String) -> void:
	var texture: Texture2D = _art_cache.get(key)
	if texture:
		_art_pixels -= texture.get_width() * texture.get_height()
		_art_cache.erase(key)


func _exit_tree() -> void:
	for task in _decoding:
		WorkerThreadPool.wait_for_task_completion(task)
	_decoding.clear()
