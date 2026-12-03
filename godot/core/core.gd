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


## Waits for a task's answer (see `bluetooth`): its value, or `{ error }`. `on_progress` hears
## what the task says on the way.
func task(id: int, on_progress := Callable()) -> Variant:
	if id < 0:
		return { "error": "Forma's core is not started" }
	var hear := func(from: int, message: String) -> void:
		if from == id and on_progress.is_valid():
			on_progress.call(message)
	task_progress.connect(hear)
	var answer: Variant = null
	while true:
		var done: Array = await task_done
		if done[0] == id:
			answer = done[1]
			break
	task_progress.disconnect(hear)
	return answer
