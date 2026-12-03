# Forma's heavy background work at the top of the screen, a card each (Core's `jobs_changed`):
# a scrape of systems, and whatever else joins the queue. Forma runs one at a time; one waiting
# for its turn says so. Over every theme and the menus; drawn only when a job changes.
class_name JobCards
extends VBoxContainer

const WIDTH := 640.0
## How long an ended job's card stays, saying what it did.
const LINGER := 4.0
const PANEL := Color(0.06, 0.07, 0.1, 0.94)
const LINE := Color("232838")
const ACCENT := Color("4cc9f0")
const TEXT := Color("e8ecf4")
const DIM := Color("8a93a8")

## Each job's card by id, and where its time left is measured from: `{ card, since }`.
var _cards := {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	position = Vector2((1920 - WIDTH) / 2, 20)
	size = Vector2(WIDTH, 0)
	add_theme_constant_override("separation", 10)
	Core.jobs_changed.connect(show_jobs)
	var now = Core.jobs()
	if now is Array:
		show_jobs(now)


func show_jobs(jobs) -> void:
	if not jobs is Array:
		return
	var ids: Array = jobs.map(func(j: Dictionary) -> int: return int(j.id))
	for id in _cards.keys():
		if not id in ids:
			_drop(id)
	for job: Dictionary in jobs:
		var id := int(job.id)
		if not _cards.has(id):
			_cards[id] = { "card": _card(), "since": {} }
			add_child(_cards[id].card)
		var shown: Dictionary = _cards[id]
		var total := int(job.get("total", 0))
		var done := int(job.get("done", 0))
		var count := "%d / %d" % [done, total] if total > 0 else ""
		var share := done / float(total) if total > 0 else 0.0
		if job.get("ended") is String:
			# Nothing worth a word (no files were new): it goes at once.
			if job.ended == "":
				_drop(id)
				continue
			_fill(shown.card, job.title, count, job.ended, 1.0)
			_cards.erase(id)
			get_tree().create_timer(LINGER).timeout.connect(shown.card.queue_free)
			continue
		if not job.get("running", false):
			_fill(shown.card, job.title, "Waiting", str(job.get("current", "")) if job.get("current") is String else "", share)
			continue
		shown.since = _since(shown.since, job)
		var left := _time_left(shown.since, job)
		_fill(shown.card, job.title, "%s · %s" % [count, left] if left != "" else count,
			job.current if job.get("current") is String else "Starting…", share)


func _drop(id: int) -> void:
	if _cards.has(id):
		_cards[id].card.queue_free()
		_cards.erase(id)


func _card() -> PanelContainer:
	var card := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.border_color = LINE
	style.set_border_width_all(1)
	style.set_corner_radius_all(12)
	style.content_margin_left = 22
	style.content_margin_right = 22
	style.content_margin_top = 14
	style.content_margin_bottom = 16
	card.add_theme_stylebox_override("panel", style)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	var top := HBoxContainer.new()
	var title := _label(24, TEXT)
	title.name = "Title"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var count := _label(20, DIM)
	count.name = "Count"
	top.add_child(title)
	top.add_child(count)
	rows.add_child(top)
	var current := _label(20, DIM)
	current.name = "Current"
	rows.add_child(current)
	var track := ColorRect.new()
	track.name = "Track"
	track.color = LINE
	track.custom_minimum_size = Vector2(WIDTH - 44, 4)
	var fill := ColorRect.new()
	fill.name = "Fill"
	fill.color = ACCENT
	fill.size = Vector2(0, 4)
	track.add_child(fill)
	rows.add_child(track)
	card.add_child(rows)
	return card


func _fill(card: PanelContainer, title: String, count: String, current: String, share: float) -> void:
	(card.find_child("Title", true, false) as Label).text = title
	(card.find_child("Count", true, false) as Label).text = count
	(card.find_child("Current", true, false) as Label).text = current
	(card.find_child("Fill", true, false) as ColorRect).size = Vector2((WIDTH - 44) * clampf(share, 0.0, 1.0), 4)


func _label(font_size: int, colour: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", colour)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


## Where a job's time left is measured from: measured afresh when it goes on to another
## system (its title) or starts over.
static func _since(was: Dictionary, job: Dictionary) -> Dictionary:
	if was.is_empty() or was.title != job.title or int(job.get("done", 0)) < was.done:
		return { "title": job.title, "done": int(job.get("done", 0)), "at": Time.get_ticks_msec() }
	return was


## About how long it has left, from how fast it went so far: only once there is enough to tell
## (a few steps, half a minute).
static func _time_left(from: Dictionary, job: Dictionary) -> String:
	var went := int(job.get("done", 0)) - int(from.done)
	var spent := Time.get_ticks_msec() - int(from.at)
	if went < 3 or spent < 30000:
		return ""
	var minutes := maxi(1, roundi((int(job.get("total", 0)) - int(job.get("done", 0))) * spent / float(went) / 60000.0))
	if minutes < 60:
		return "~%d min left" % minutes
	var hours := minutes / 60
	var rest := minutes % 60
	return "~%d h %d min left" % [hours, rest] if rest > 0 else "~%d h left" % hours
