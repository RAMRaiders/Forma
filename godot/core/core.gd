# The core, everywhere as `Core`: Forma's Rust core (the forma-godot extension) as a node.
extends FormaCore

# Keys for the pad's buttons without a Godot action of their own, as in the HTML Forma: the
# pads themselves reach these actions through the core (see `start`).
const KEYS := {
	"forma_start": KEY_F1,
	"forma_select": KEY_TAB,
	"forma_west": KEY_X,
	"forma_north": KEY_Y,
}


func _ready() -> void:
	for action: String in KEYS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		var key := InputEventKey.new()
		key.physical_keycode = KEYS[action]
		InputMap.action_add_event(action, key)
