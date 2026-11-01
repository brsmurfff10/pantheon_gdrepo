class_name SettingsMenu
extends Control
## Settings (port of MenuController's Settings page): every Keybinds action, grouped Movement / Abilities /
## Interface, with a label, a one-line description and a key button. Clicking a key button waits for the
## next key or mouse button (Escape cancels); taking an input another action holds swaps the two.
## "Reset to defaults" restores every binding; Back (or Escape) closes the panel. Bindings save at once.

signal closed

const ROW_SIZE := Vector2(430, 48)
const ROW_STEP := 56
const HEADER_HEIGHT := 24
const COLUMN_GAP := 20
const PAD := 24
const KEY_SIZE := Vector2(112, 34)

var _panel: Panel
var _key_buttons: Dictionary = {} # action id -> Button
var _status: Label
var _listening := "" # the action waiting for an input


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiKit.theme()
	var shade := ColorRect.new()
	shade.color = Color(0.024, 0.02, 0.047, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

	# Movement and Interface in the left column, Abilities in the right.
	var columns := [["Movement", "Interface"], ["Abilities"]]
	var top := 88.0
	var bottom := top
	_panel = UiKit.panel(Vector2.ZERO)
	add_child(_panel)
	for c in columns.size():
		var x := PAD + c * (ROW_SIZE.x + COLUMN_GAP)
		var y := top
		for group in columns[c]:
			if y > top:
				y += 10
			var header := UiKit.label(group.to_upper(), 13, "Bold", UiKit.ACCENT)
			header.position = Vector2(x + 2, y)
			_panel.add_child(header)
			y += HEADER_HEIGHT
			for a in Keybinds.ACTIONS:
				if a.Group == group:
					_build_row(a, Vector2(x, y))
					y += ROW_STEP
		bottom = maxf(bottom, y)
	var width := PAD * 2 + ROW_SIZE.x * 2 + COLUMN_GAP
	var height := bottom + 96
	_panel.size = Vector2(width, height)
	_panel.pivot_offset = _panel.size / 2.0
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.offset_left = -width / 2.0
	_panel.offset_right = width / 2.0
	_panel.offset_top = -height / 2.0
	_panel.offset_bottom = height / 2.0

	var title := UiKit.label("SETTINGS", 26, "Black")
	title.position = Vector2(PAD, 18)
	_panel.add_child(title)
	var subtitle := UiKit.label("KEYBINDS", 13, "Bold", UiKit.SUBTEXT)
	subtitle.position = Vector2(PAD, 54)
	_panel.add_child(subtitle)
	var hint := UiKit.label("Click a key, then press the new key or mouse button. Esc cancels.", 12, "Regular", UiKit.SUBTEXT)
	hint.position = Vector2(PAD + 90, 55)
	_panel.add_child(hint)

	_status = UiKit.label("", 13, "Medium", UiKit.SUBTEXT)
	_status.position = Vector2(PAD, bottom + 4)
	_status.size = Vector2(width - PAD * 2, 20)
	_panel.add_child(_status)
	var reset := UiKit.button("Reset to defaults", Vector2(200, 42), 14, UiKit.PANEL_LIGHT, UiKit.TEXT)
	reset.position = Vector2(PAD, height - 42 - 22)
	reset.pressed.connect(_reset)
	_panel.add_child(reset)
	var back := UiKit.button("Back", Vector2(130, 42), 15)
	back.position = Vector2(width - PAD - 130, height - 42 - 22)
	back.pressed.connect(close)
	_panel.add_child(back)
	UiKit.auto_scale(_panel, 820)
	visible = false


func _build_row(a: Dictionary, at: Vector2) -> void:
	var row := Panel.new()
	row.position = at
	row.size = ROW_SIZE
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_stylebox_override("panel", UiKit.box(UiKit.PANEL_LIGHT, 8))
	_panel.add_child(row)
	var name_label := UiKit.label(a.Label, 15, "Bold")
	name_label.position = Vector2(14, 5)
	row.add_child(name_label)
	var description := UiKit.label(a.Description, 11, "Regular", UiKit.SUBTEXT)
	description.position = Vector2(14, 26)
	description.size = Vector2(ROW_SIZE.x - KEY_SIZE.x - 40, 16)
	description.clip_text = true
	description.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(description)
	var key := UiKit.button("", KEY_SIZE, 15)
	key.position = Vector2(ROW_SIZE.x - KEY_SIZE.x - 8, (ROW_SIZE.y - KEY_SIZE.y) / 2.0)
	key.pressed.connect(func(): _listen(a.Id))
	row.add_child(key)
	_key_buttons[a.Id] = key


func open() -> void:
	_listening = ""
	_set_status("", UiKit.SUBTEXT)
	_refresh()
	visible = true


func close() -> void:
	if not visible:
		return
	_listening = ""
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func _refresh() -> void:
	for id in _key_buttons:
		var button: Button = _key_buttons[id]
		button.text = "PRESS..." if _listening == id else Keybinds.label(id)


func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)


func _listen(id: String) -> void:
	_listening = id
	_set_status("Press a key or mouse button for %s (Esc to cancel)" % Keybinds.action(id).Label, UiKit.SUBTEXT)
	_refresh()


func _reset() -> void:
	_listening = ""
	Keybinds.reset()
	_set_status("Keybinds reset to defaults.", UiKit.GOOD)
	_refresh()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var pressed: bool = (event is InputEventKey and event.pressed and not event.echo) \
			or (event is InputEventMouseButton and event.pressed)
	if _listening == "":
		if pressed and event is InputEventKey and event.physical_keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			close()
		return
	if not pressed:
		return
	if event is InputEventMouseButton and not Keybinds.MOUSE_NAMES.has(event.button_index):
		return # the wheel: keep waiting
	get_viewport().set_input_as_handled()
	var id := _listening
	_listening = ""
	if event is InputEventKey and event.physical_keycode == KEY_ESCAPE:
		_set_status("Rebind cancelled.", UiKit.SUBTEXT)
	else:
		var result: Array = Keybinds.set_binding(id, Keybinds.event_code(event))
		_set_status(result[1], UiKit.GOOD if result[0] and result[1] != "Unchanged." else (UiKit.SUBTEXT if result[0] else UiKit.BAD))
	_refresh()
