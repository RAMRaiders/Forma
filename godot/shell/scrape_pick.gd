# A game's details and media, picked by hand from what every scraper offers, as the current
# Forma's Scrape page has it. What the game lacks starts picked from the first scraper that has
# it; what it has stays until the user says otherwise. Each picture's offers can be looked at
# full screen, in the reader. B with picks unsaved asks first.
class_name ScrapePick
extends RefCounted

var _menu: Menu
var _keyboard: Keyboard
var _viewer: Viewer
## Called with the game's id once saved: the list shows it afresh.
var _saved: Callable

var _id := -1
var _offers := {}
## Field → the value to write; kind → the offer's id.
var _text := {}
var _media := {}
## Fields to empty and kinds to delete on saving: nothing takes their place.
var _cleared := {}
var _removed := {}
## Offer id → the preview's file, once fetched ("" when there is none).
var _previews := {}


func _init(menu: Menu, keyboard: Keyboard, viewer: Viewer, saved: Callable) -> void:
	_menu = menu
	_keyboard = keyboard
	_viewer = viewer
	_saved = saved


## Asks every scraper about `game`, then opens the page to pick from.
func open(game: Dictionary) -> void:
	_menu.notify("Asking every scraper…")
	var offers = await Core.task(Core.scraper_offers(game.id))
	if not offers is Dictionary or offers.has("error"):
		_menu.notify("Could not ask: %s" % (offers.error if offers is Dictionary else "no answer"))
		return
	var offered := false
	for s: Dictionary in offers.text + offers.media:
		offered = offered or not s.offers.is_empty()
	var removable: bool = not offers.media.is_empty() or offers.text.any(func(s: Dictionary) -> bool: return s.field != "name")
	if not offered and not removable:
		_menu.notify(offers.problems[0] if not offers.problems.is_empty() else "No scraper knows this game")
		return
	_id = game.id
	_offers = offers
	_text.clear()
	_media.clear()
	_cleared.clear()
	_removed.clear()
	_previews.clear()
	var settings = Core.scraper("settings", {})
	var manuals: bool = settings is Dictionary and settings.get("manuals", false)
	for s: Dictionary in offers.text:
		if s.current == null and not s.offers.is_empty():
			_text[s.field] = s.offers[0].value
	for s: Dictionary in offers.media:
		# Manuals turned off in the profile: on offer, but only taken when chosen.
		if not s.current and not s.offers.is_empty() and not (s.kind == "manual" and not manuals):
			_media[s.kind] = s.offers[0].id
	_menu.push("Scrape %s" % game.name, rows(), _leave)


func _changes() -> int:
	return _text.size() + _media.size() + _cleared.size() + _removed.size()


func rows() -> Array:
	var out := []
	for s: Dictionary in _offers.text:
		out.append(_text_row(s))
	for s: Dictionary in _offers.media:
		out.append(_media_row(s))
	if not out.is_empty():
		out[0].heading = "What will be saved · A to change"
	for i in _offers.problems.size():
		out.append({ "heading": "Could not answer" if i == 0 else "", "label": _offers.problems[i] })
	var changes := _changes()
	out.append({ "heading": "Ready", "label": "Save", "detail": "1 change" if changes == 1 else "%d changes" % changes,
		"run": _save if changes > 0 else func() -> void: _menu.notify("Nothing chosen to change") })
	return out


## Back on the page with what was just chosen.
func _chose() -> void:
	_menu.back()
	_menu.refresh(rows())


func _text_row(s: Dictionary) -> Dictionary:
	var value = _text.get(s.field)
	var from := {}
	for o: Dictionary in s.offers:
		if value != null and o.value == value:
			from = o
	var typed: bool = value != null and from.is_empty()
	var detail: String
	if not from.is_empty():
		detail = "From %s%s: %s" % [from.source, " · %s" % from.note if from.get("note") is String else "", value]
	elif typed:
		detail = "Typed by you: %s" % value
	elif _cleared.has(s.field):
		detail = "Will be cleared"
	elif s.current != null:
		detail = "Keep current: %s" % s.current
	else:
		detail = "Stays empty"
	return { "label": s.label, "detail": detail, "run": func() -> void: _menu.push(s.label, _text_choices(s)) }


func _text_choices(s: Dictionary) -> Array:
	var out := [{ "label": "Leave empty" if s.current == null else "Keep what it has", "detail": s.current if s.current is String else "",
		"run": func() -> void:
			_text.erase(s.field)
			_cleared.erase(s.field)
			_chose() }]
	for o: Dictionary in s.offers:
		out.append({ "label": "%s · %s" % [o.source, o.note] if o.get("note") is String else o.source, "detail": o.value,
			"run": func() -> void:
				_cleared.erase(s.field)
				_text[s.field] = o.value
				_chose() })
	# A game keeps its name; anything else it has can go.
	if s.field != "name" and s.current != null:
		out.append({ "label": "Remove and delete", "danger": true, "detail": "Removes what it has now, and takes nothing in its place",
			"run": func() -> void:
				_text.erase(s.field)
				_cleared[s.field] = true
				_chose() })
	if s.field == "name":
		out.append({ "label": "Type it yourself", "run": func() -> void:
			var typed = await _keyboard.ask(s.label, String(_text.get(s.field, s.current if s.current is String else "")))
			if typed is String and typed.strip_edges() != "":
				_cleared.erase(s.field)
				_text[s.field] = typed.strip_edges()
				_chose() })
	return out


## What tells an offer from the others: `USA · Small file · MP4 · 12 MB`.
static func offer_note(o: Dictionary) -> String:
	var bits := []
	for key in ["region", "variant"]:
		if o.get(key) is String:
			bits.append(o[key])
	if o.get("format") is String:
		bits.append(String(o.format).to_upper())
	if o.get("size") != null:
		var mb := float(o.size) / 1_000_000.0
		bits.append(("%.0f MB" % mb if mb >= 10 else "%.1f MB" % mb) if mb >= 1 else "%d KB" % maxi(1, roundi(mb * 1000)))
	return " · ".join(bits)


func _media_row(s: Dictionary) -> Dictionary:
	var offer := {}
	for o: Dictionary in s.offers:
		if _media.get(s.kind, -1) == o.id:
			offer = o
	var detail: String
	if not offer.is_empty():
		var note := offer_note(offer)
		detail = "From %s%s" % [offer.source, " · " + note if note != "" else ""]
	elif _removed.has(s.kind):
		detail = "Will be deleted"
	else:
		detail = "Keep current" if s.current else "Stays empty"
	return { "label": s.label, "detail": detail, "run": func() -> void: _menu.push(s.label, _media_choices(s)) }


func _media_choices(s: Dictionary) -> Array:
	var chosen: int = _media.get(s.kind, -1)
	var out := []
	if not s.offers.is_empty() and s.kind != "manual":
		out.append({ "label": "Look at them", "detail": "Full screen, one by one: Left and Right, B to come back",
			"run": _look.bind(s) })
	out.append({ "label": ("✓ " if chosen < 0 and not _removed.has(s.kind) else "") + ("Keep what it has" if s.current else "Leave empty"),
		"run": func() -> void:
			_media.erase(s.kind)
			_removed.erase(s.kind)
			_chose() })
	for o: Dictionary in s.offers:
		out.append({ "label": ("✓ " if chosen == o.id else "") + o.source, "detail": offer_note(o),
			"run": func() -> void:
				_removed.erase(s.kind)
				_media[s.kind] = o.id
				_chose() })
	if s.current:
		out.append({ "label": "Remove and delete", "danger": true, "detail": "Deletes its file, and takes nothing in its place",
			"run": func() -> void:
				_media.erase(s.kind)
				_removed[s.kind] = true
				_chose() })
	return out


## The offers of a kind, full screen in the reader, each fetched as it is turned to.
func _look(s: Dictionary) -> void:
	_viewer.open({
		"title": s.label,
		"count": s.offers.size(),
		"labels": s.offers.map(func(o: Dictionary) -> String:
			var note := offer_note(o)
			return o.source + (" · " + note if note != "" else "")),
		"page": func(at: int, _width: int) -> String: return await _preview(s.offers[at].id),
	})


## An offer's small picture as a file; "" when it has none.
func _preview(offer: int) -> String:
	if _previews.has(offer):
		return _previews[offer]
	var got = await Core.task(Core.scraper_preview(offer))
	var url: String = got.get("preview", "") if got is Dictionary else ""
	var file := ""
	var comma := url.find(",")
	if comma > 0:
		file = OS.get_user_data_dir().path_join("scrape-preview-%d.jpg" % offer)
		var out := FileAccess.open(file, FileAccess.WRITE)
		if out:
			out.store_buffer(Marshalls.base64_to_raw(url.substr(comma + 1)))
			out.close()
		else:
			file = ""
	_previews[offer] = file
	return file


func _save() -> void:
	_menu.notify("Saving…")
	var got = await Core.task(Core.scraper_apply(_id, _text, _media.values()))
	var problems: Array = []
	if not got is Dictionary or got.has("error"):
		_menu.notify("Not saved: %s" % (got.error if got is Dictionary else "no answer"))
		return
	problems.append_array(got.get("problems", []))
	for field: String in _cleared:
		var cleared = await Core.task(Core.edit_game(_id, field, ""))
		if cleared is Dictionary and cleared.has("error"):
			problems.append(cleared.error)
	for kind: String in _removed:
		var removed = await Core.task(Core.remove_media(_id, kind))
		if removed is Dictionary:
			problems.append_array(removed.get("problems", []))
			if removed.has("error"):
				problems.append(removed.error)
	_forget_previews()
	_menu.close()
	_menu.notify(problems[0] if not problems.is_empty() else "Saved")
	_saved.call(_id)


func _forget_previews() -> void:
	for file: String in _previews.values():
		if file != "":
			DirAccess.remove_absolute(file)
	_previews.clear()


## B or Start with picks unsaved: asked whether to save them, never dropped unasked.
func _leave() -> bool:
	var changes := _changes()
	if changes == 0:
		_forget_previews()
		return true
	_menu.push("Save changes?", [
		{ "label": "Save", "detail": "1 change" if changes == 1 else "%d changes" % changes, "run": _save },
		{ "label": "Leave without saving", "run": func() -> void:
			_forget_previews()
			_menu.back()
			_menu.back() },
		{ "label": "Keep choosing", "run": _menu.back },
	])
	return false
