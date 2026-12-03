# Start → System → Network: Ethernet (automatic or a fixed address) and Wi-Fi (on or off, the
# networks in range, joining one), through Batocera's connman. Every call is a core task, so the
# menu keeps moving while connman answers.
class_name NetworkPage
extends RefCounted

## Restarting connman takes a few seconds; a status read before then is the old one.
const SETTLE := 4.0

var _menu: Menu
var _keyboard: Keyboard
var _draft := {}  # the fixed address being edited, before it is saved


func _init(menu: Menu, keyboard: Keyboard) -> void:
	_menu = menu
	_keyboard = keyboard


func rows() -> Array:
	var status = await _ask("status")
	if not status is Dictionary or status.has("error"):
		var why: String = status.error if status is Dictionary else "No answer"
		return [{ "label": "Only on Batocera" if "only" in why else "Cannot read the network", "detail": why }]
	var out := []
	var ethernet = status.get("ethernet")
	if ethernet is Dictionary:
		out.append({ "heading": "Ethernet", "label": "Ethernet", "detail": _ethernet_line(ethernet),
			"run": func() -> void:
				_draft = {}
				_menu.push("Ethernet", _ethernet_rows(ethernet)) })
	var wifi = status.get("wifi")
	if not wifi is Dictionary:
		return out
	var on: bool = wifi.enabled
	out.append({ "heading": "Wi-Fi", "label": "Wi-Fi: %s" % ("on" if on else "off"),
		"detail": _wifi_line(wifi, ethernet is Dictionary and ethernet.connected),
		"run": func() -> void:
			await _change("wifi", { "enabled": not on }, "Turning Wi-Fi %s…" % ("off" if on else "on"),
				"Wi-Fi %s" % ("off" if on else "on"), 0.0 if on else SETTLE) })
	if on:
		out.append({ "label": "Join a network…", "detail": "The networks in range",
			"run": func() -> void: _menu.push("Wi-Fi networks", await _network_rows()) })
	return out


func _network_rows() -> Array:
	_menu.notify("Looking for networks…")
	var found = await _ask("scan")
	var out := [{ "label": "Look again", "detail": "Scans for a few seconds",
		"run": func() -> void: _menu.refresh(await _network_rows()) }]
	if found is Dictionary and found.has("error"):
		out.append({ "label": "Could not scan", "detail": found.error })
		found = []
	for n: Dictionary in found:
		var marks := []
		if n.connected:
			marks.append("Connected")
		elif n.saved:
			marks.append("Saved")
		if n.security == "open":
			marks.append("Open")
		elif n.security == "enterprise":
			marks.append("802.1X")
		out.append({ "label": "%s  %s" % [_bars(n.strength), n.ssid], "detail": " · ".join(marks),
			"run": _join.bind(n.ssid, n.security) })
	out.append({ "label": "Other network…", "detail": "A hidden network, by name",
		"run": func() -> void:
			var ssid = await _keyboard.ask("Network name")
			if ssid is String and ssid.strip_edges() != "":
				await _join(ssid.strip_edges(), "") })
	return out


## `security` is empty when not known (a hidden network): a password is asked, and may be empty.
func _join(ssid: String, security: String) -> void:
	if security == "enterprise":
		_menu.notify("%s needs 802.1X, which Batocera's Wi-Fi cannot set up" % ssid)
		return
	var args := { "ssid": ssid }
	if security != "open":
		var typed = await _keyboard.ask("Password for %s" % ssid, "", true)
		if not typed is String:
			return
		if typed != "":
			args.passphrase = typed
	_menu.notify("Connecting to %s…" % ssid)
	var joined = await _ask("join", args)
	if joined is Dictionary and joined.has("error"):
		_menu.notify("Could not join %s: %s" % [ssid, joined.error])
	elif joined == "connected":
		_menu.notify("Connected to %s" % ssid)
	else:
		_menu.notify("%s is saved. The cable stays in use; unplug it to use Wi-Fi" % ssid)
	if _menu.showing() == "Wi-Fi networks":
		_menu.back()
	await _refresh()


func _ethernet_rows(ethernet: Dictionary) -> Array:
	var saved: Dictionary = ethernet.config
	if _draft.is_empty() and saved.method == "manual":
		_draft = saved.duplicate(true)
	var manual := not _draft.is_empty()
	var out := [
		{ "label": ("○ " if manual else "● ") + "Automatic (DHCP)", "detail": "The router gives the box its address",
			"run": func() -> void:
				if saved.method == "dhcp" and not manual:
					return
				_draft = {}
				await _change("ethernet", { "config": { "method": "dhcp" } },
					"Switching to an automatic address…", "Ethernet uses an automatic address", SETTLE, true) },
		{ "label": ("● " if manual else "○ ") + "Manual", "detail": "A fixed address, kept across reboots",
			"run": func() -> void:
				if manual:
					return
				var now = ethernet.get("ipv4")
				var dns: Array = ethernet.get("nameservers", [])
				_draft = { "method": "manual",
					"address": now.address if now is Dictionary else "",
					"netmask": now.netmask if now is Dictionary else "255.255.255.0",
					"gateway": now.get("gateway") if now is Dictionary else null,
					"nameservers": dns.slice(0, 1) }
				_menu.refresh(_ethernet_rows(ethernet)) },
	]
	if not manual:
		return out
	var servers: Array = _draft.get("nameservers", [])
	out.append(_field(ethernet, "Address", "address", _draft.address))
	out.append(_field(ethernet, "Netmask", "netmask", _draft.netmask))
	out.append(_field(ethernet, "Gateway", "gateway", _draft.get("gateway") if _draft.get("gateway") is String else ""))
	out.append(_field(ethernet, "DNS server", "nameservers", servers[0] if not servers.is_empty() else ""))
	out.append({ "label": "Save", "detail": "The connection drops for a few seconds",
		"run": func() -> void:
			await _change("ethernet", { "config": _draft }, "Saving…", "Ethernet uses %s" % _draft.address,
				SETTLE, true) })
	return out


func _field(ethernet: Dictionary, label: String, key: String, value: String) -> Dictionary:
	return { "label": label, "detail": value if value != "" else "—",
		"run": func() -> void:
			var typed = await _keyboard.ask(label, value, false, "address")
			if not typed is String:
				return
			typed = typed.strip_edges()
			if key == "nameservers":
				_draft[key] = [typed] if typed != "" else []
			elif key == "gateway":
				_draft[key] = typed if typed != "" else null
			else:
				_draft[key] = typed
			_menu.refresh(_ethernet_rows(ethernet)) }


## Runs a change, waits `settle` seconds for connman, then redraws. `leave`: back out of the
## page it was asked from.
func _change(action: String, args: Dictionary, doing: String, done: String, settle: float,
		leave := false) -> void:
	_menu.notify(doing)
	var got = await _ask(action, args)
	if settle > 0.0:
		await _menu.get_tree().create_timer(settle).timeout
	_menu.notify("Could not: %s" % got.error if got is Dictionary and got.has("error") else done)
	if leave and _menu.showing() == "Ethernet":
		_menu.back()
	await _refresh()


## Redraws the Network page if it is still the one showing.
func _refresh() -> void:
	var fresh := await rows()
	if _menu.showing() == "Network":
		_menu.refresh(fresh)


func _ask(action: String, args := {}) -> Variant:
	return await Core.task(Core.network(action, args))


func _ethernet_line(e: Dictionary) -> String:
	var how := "fixed address" if e.config.method == "manual" else "automatic"
	return "%s · %s" % [e.ipv4.address, how] if e.connected and e.ipv4 is Dictionary else "No cable · %s" % how


func _wifi_line(w: Dictionary, cable: bool) -> String:
	var saved = w.get("saved")
	if not w.enabled:
		return "%s is saved; A turns Wi-Fi on" % saved if saved is String else "A turns Wi-Fi on"
	if w.get("connected") is String:
		return "Connected to %s%s" % [w.connected, " · " + w.ipv4.address if w.get("ipv4") is Dictionary else ""]
	if saved is String:
		return "%s is saved; the cable is in use" % saved if cable else "%s is saved, not in range" % saved
	return "Not connected"


## Signal strength as four bars.
static func _bars(strength) -> String:
	var n := 0 if strength == null else ceili(strength / 25.0)
	return "▮".repeat(n) + "▯".repeat(4 - n)
