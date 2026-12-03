# Start → Devices → Controllers, as ES's controller settings have them: the pads in use now, by
# player; Bluetooth on or off; pairing a new pad (it looks for a minute, saying what it finds);
# and the paired ones: connect or disconnect, forget.
class_name ControllersPage
extends RefCounted

const KIND := { "xbox": "Xbox", "playstation": "PlayStation", "nintendo": "Nintendo", "generic": "Controller" }

var _menu: Menu


func _init(menu: Menu) -> void:
	_menu = menu


## The page's rows. Bluetooth's are asked of Batocera on a thread: rows wait for it.
func rows() -> Array:
	var out := []
	var pads: Array = Core.controllers()
	for pad: Dictionary in pads:
		out.append({ "heading": "In use" if out.is_empty() else "", "label": "Player %d" % pad.player,
			"detail": "%s · %s" % [pad.name, KIND.get(pad.kind, "Controller")] })
	if out.is_empty():
		out.append({ "heading": "In use", "label": "No controller connected" })
	var bt = await Core.task(Core.bluetooth("status", ""))
	if not bt is Dictionary or bt.has("error"):
		return out
	var on: bool = bt.enabled
	out.append({ "heading": "Bluetooth", "label": "Bluetooth: %s" % ("on" if on else "off"),
		"detail": "Batocera restarts its Bluetooth when this changes",
		"run": func() -> void:
			_do("disable" if on else "enable", "", "Turning Bluetooth %s…" % ("off" if on else "on"),
				"Bluetooth %s" % ("off" if on else "on")) })
	if not on:
		return out
	out.append({ "label": "Pair a controller…", "detail": "Looks for a minute for pads in pairing mode",
		"run": _pair })
	var devices: Array = bt.devices
	for i in devices.size():
		var d: Dictionary = devices[i]
		var state := "Connected" if d.connected else "Not connected"
		out.append({ "heading": "Paired" if i == 0 else "", "label": d.name,
			"detail": state if d.controller else state + " · Not a controller",
			"run": func() -> void: _menu.push(d.name, _device_rows(d)) })
	return out


func _device_rows(d: Dictionary) -> Array:
	var connect := { "label": "Disconnect", "detail": "It stays paired",
		"run": func() -> void:
			_menu.back()
			_do("disconnect", d.address, "Disconnecting %s…" % d.name, "%s disconnected" % d.name) }
	if not d.connected:
		connect = { "label": "Connect", "detail": "Turn it on first",
			"run": func() -> void:
				_menu.back()
				_do("connect", d.address, "Connecting %s… turn it on" % d.name, "%s connected" % d.name) }
	return [connect, { "label": "Forget", "detail": "Unpair it: it pairs again from Pair a controller",
		"danger": true,
		"run": func() -> void:
			_menu.back()
			_do("forget", d.address, "Forgetting %s…" % d.name, "%s forgotten" % d.name) }]


func _pair() -> void:
	_menu.notify("Put your controller in pairing mode…")
	var paired = await Core.task(Core.bluetooth("pair", ""), func(message: String) -> void:
		_menu.notify("Put your controller in pairing mode… %s" % message))
	if paired is Dictionary and paired.has("error"):
		_menu.notify("Could not pair: %s" % paired.error)
	elif paired is Array and not paired.is_empty():
		_menu.notify("Paired %s" % ", ".join(paired.map(func(d: Dictionary) -> String: return d.name)))
	else:
		_menu.notify("No new controller found")
	await _refresh()


func _do(action: String, address: String, doing: String, done: String) -> void:
	_menu.notify(doing)
	var got = await Core.task(Core.bluetooth(action, address))
	_menu.notify("Could not: %s" % got.error if got is Dictionary and got.has("error") else done)
	await _refresh()


## Redraws the page if it is still the one showing.
func _refresh() -> void:
	var fresh := await rows()
	if _menu.showing() == "Controllers":
		_menu.refresh(fresh)
