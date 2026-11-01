class_name Keybinds
extends RefCounted
## Rebindable input actions (port of Shared/Keybinds plus SettingsService's storage). Every gameplay key
## the client reads goes through here: movement (client.gd), ability slots and Cancel Cast (ability_ctl.gd),
## Camera Lock (camera_ctl.gd), Scoreboard (scoreboard.gd, held) and Menu (main_menu.gd).
##
## A binding is one int: a physical keycode (> 0) or a mouse button as its negated index (LMB = -1,
## RMB = -2, MMB = -3, the side buttons -8 / -9). Bindings are saved to user://settings.cfg, section
## "keybinds", one action id -> int each; a missing entry means the default.
##
## Taking a key another action holds swaps the two. Escape, /, Enter and ` can't be bound (Escape
## cancels a rebind). input_blocked is set while a menu overlay is up so gameplay ignores input.

const SAVE_PATH := "user://settings.cfg"
const SECTION := "keybinds"

## Settings lists the actions in this order, under these groups.
const GROUPS := ["Movement", "Abilities", "Interface"]
const ACTIONS := [
	{"Id": "MoveUp", "Group": "Movement", "Label": "Move Up", "Default": KEY_W,
		"Description": "Walk toward the top of the screen."},
	{"Id": "MoveLeft", "Group": "Movement", "Label": "Move Left", "Default": KEY_A,
		"Description": "Walk toward the left of the screen."},
	{"Id": "MoveDown", "Group": "Movement", "Label": "Move Down", "Default": KEY_S,
		"Description": "Walk toward the bottom of the screen."},
	{"Id": "MoveRight", "Group": "Movement", "Label": "Move Right", "Default": KEY_D,
		"Description": "Walk toward the right of the screen."},
	{"Id": "Primary", "Group": "Abilities", "Label": "Primary", "Default": -MOUSE_BUTTON_LEFT,
		"Description": "Basic attack. Hold to keep attacking."},
	{"Id": "Secondary", "Group": "Abilities", "Label": "Secondary", "Default": -MOUSE_BUTTON_RIGHT,
		"Description": "Second attack. Some aim while held."},
	{"Id": "Ability1", "Group": "Abilities", "Label": "Ability 1", "Default": KEY_Q,
		"Description": "Your champion's first ability."},
	{"Id": "Ability2", "Group": "Abilities", "Label": "Ability 2", "Default": KEY_E,
		"Description": "Your champion's second ability."},
	{"Id": "Ability3", "Group": "Abilities", "Label": "Ability 3", "Default": KEY_R,
		"Description": "Your champion's third ability."},
	{"Id": "Mobility", "Group": "Abilities", "Label": "Mobility", "Default": KEY_SPACE,
		"Description": "Dash, leap or blink."},
	{"Id": "CancelCast", "Group": "Abilities", "Label": "Cancel Cast", "Default": KEY_C,
		"Description": "Stop a wind-up before it fires (refunds it)."},
	{"Id": "CameraLock", "Group": "Interface", "Label": "Camera Lock", "Default": KEY_Y,
		"Description": "Lock the camera on you, or follow the cursor."},
	{"Id": "Scoreboard", "Group": "Interface", "Label": "Scoreboard", "Default": KEY_TAB,
		"Description": "Hold for Damage, Protection and Disables by round."},
	{"Id": "Menu", "Group": "Interface", "Label": "Menu", "Default": KEY_M,
		"Description": "Open these settings during a game."},
]
## The action that casts each ability slot.
const SLOT_ACTIONS := {"Primary": "Primary", "Secondary": "Secondary", "Q": "Ability1", "E": "Ability2",
	"R": "Ability3", "Space": "Mobility"}
const RESERVED := [KEY_ESCAPE, KEY_SLASH, KEY_ENTER, KEY_KP_ENTER, KEY_QUOTELEFT]
const MOUSE_NAMES := {MOUSE_BUTTON_LEFT: "LMB", MOUSE_BUTTON_RIGHT: "RMB", MOUSE_BUTTON_MIDDLE: "MMB",
	MOUSE_BUTTON_XBUTTON1: "MB4", MOUSE_BUTTON_XBUTTON2: "MB5"}

## Gameplay ignores input while true (a menu, the picker or Settings is open).
static var input_blocked := false
static var _bindings: Dictionary = {}
static var _loaded := false


static func action(id: String) -> Dictionary:
	for a in ACTIONS:
		if a.Id == id:
			return a
	return {}


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var file := ConfigFile.new()
	if file.load(SAVE_PATH) != OK:
		return
	for a in ACTIONS:
		var value = file.get_value(SECTION, a.Id, 0) if file.has_section_key(SECTION, a.Id) else 0
		if typeof(value) == TYPE_INT and value != 0:
			_bindings[a.Id] = value
	# a hand-edited file could bind one input twice: the later action falls back to its default
	var seen := {}
	for a in ACTIONS:
		var code := get_binding(a.Id)
		if seen.has(code):
			_bindings.erase(a.Id)
		seen[get_binding(a.Id)] = true


static func _save() -> void:
	var file := ConfigFile.new()
	file.load(SAVE_PATH) # keep other sections
	if file.has_section(SECTION):
		file.erase_section(SECTION)
	for a in ACTIONS:
		file.set_value(SECTION, a.Id, get_binding(a.Id))
	file.save(SAVE_PATH)


## The input bound to the action (see the header for the encoding).
static func get_binding(id: String) -> int:
	_ensure_loaded()
	return int(_bindings.get(id, action(id).get("Default", 0)))


## Binds `code` to the action, swapping with whichever action held it. Returns [ok, message].
static func set_binding(id: String, code: int) -> Array:
	_ensure_loaded()
	var definition := action(id)
	if definition.is_empty():
		return [false, "Unknown action"]
	if code > 0 and RESERVED.has(code):
		return [false, "%s can't be bound" % code_name(code)]
	if code < 0 and not MOUSE_NAMES.has(-code):
		return [false, "That mouse button can't be bound"]
	var previous := get_binding(id)
	if previous == code:
		return [true, "Unchanged."]
	var message := "Saved."
	for other in ACTIONS:
		if other.Id != id and get_binding(other.Id) == code:
			_bindings[other.Id] = previous
			message = "Saved. %s is now on %s." % [other.Label, code_name(previous)]
	_bindings[id] = code
	_save()
	return [true, message]


static func reset() -> void:
	_ensure_loaded()
	_bindings.clear()
	_save()


## The binding code an input event stands for (0 if it can't be bound: echoes, wheel, motion...).
static func event_code(event: InputEvent) -> int:
	if event is InputEventKey:
		var code: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		return code
	if event is InputEventMouseButton and MOUSE_NAMES.has(event.button_index):
		return -int(event.button_index)
	return 0


## Whether the event is a press or release of the action's input (key echoes excluded).
static func matches(id: String, event: InputEvent) -> bool:
	if event is InputEventKey and event.echo:
		return false
	var code := event_code(event)
	return code != 0 and code == get_binding(id)


## The action an event's input is bound to, or "".
static func action_for_event(event: InputEvent) -> String:
	if event is InputEventKey and event.echo:
		return ""
	var code := event_code(event)
	if code == 0:
		return ""
	for a in ACTIONS:
		if get_binding(a.Id) == code:
			return a.Id
	return ""


static func is_pressed(id: String) -> bool:
	var code := get_binding(id)
	if code > 0:
		return Input.is_physical_key_pressed(code)
	return code < 0 and Input.is_mouse_button_pressed(-code)


## A short, upper-case name for a binding code: "LMB", "SPACE", "Q", "SHIFT".
static func code_name(code: int) -> String:
	if code < 0:
		return MOUSE_NAMES.get(-code, "MB%d" % -code)
	if code == 0:
		return "-"
	var logical := DisplayServer.keyboard_get_keycode_from_physical(code)
	var text := OS.get_keycode_string(logical if logical != KEY_NONE else code)
	return text.to_upper() if text != "" else "KEY %d" % code


static func label(id: String) -> String:
	return code_name(get_binding(id))
