class_name Hud
extends CanvasLayer
## Combat HUD (port of HudController): champion portrait, health/shield, cast bar, and the six ability
## slots with cooldown sweep, countdown, charges, recast highlight, rejection flash and tooltips. Built in
## code from champion/ability data, so new champions need no UI work. A top bar in practice swaps the
## champion and leaves.

signal leave_pressed
signal champion_picked(id: String)

const KEY_LABELS := {"Primary": "LMB", "Secondary": "RMB", "Q": "Q", "E": "E", "R": "R", "Space": "SPACE"}

var client
var _root: Control
var _slots: Dictionary = {} # slot -> SlotView
var _portrait: Label
var _name_label: Label
var _health: HudBar
var _cast: HudBar
var _hint: Label
var _top: HBoxContainer


func _init(owner_client) -> void:
	client = owner_client
	name = "Hud"
	layer = 2


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	var bottom := VBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bottom.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom.position = Vector2(0, -20)
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.add_theme_constant_override("separation", 6)
	_root.add_child(bottom)
	bottom.offset_bottom = -18

	_cast = HudBar.new()
	_cast.custom_minimum_size = Vector2(300, 14)
	_cast.fill = Color8(255, 215, 120)
	_cast.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	bottom.add_child(_cast)

	_health = HudBar.new()
	_health.custom_minimum_size = Vector2(470, 22)
	_health.fill = HealthBars.SELF_COLOR
	_health.show_numbers = true
	_health.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	bottom.add_child(_health)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	bottom.add_child(row)
	var portrait_box := VBoxContainer.new()
	row.add_child(portrait_box)
	_portrait = Label.new()
	_portrait.custom_minimum_size = Vector2(64, 64)
	_portrait.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_portrait.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_portrait.add_theme_font_size_override("font_size", 34)
	var portrait_style := StyleBoxFlat.new()
	portrait_style.bg_color = Color(0.08, 0.09, 0.13, 0.9)
	portrait_style.set_corner_radius_all(8)
	portrait_style.set_border_width_all(2)
	portrait_style.border_color = Color(1, 1, 1, 0.25)
	_portrait.add_theme_stylebox_override("normal", portrait_style)
	portrait_box.add_child(_portrait)
	_name_label = Label.new()
	_name_label.add_theme_font_size_override("font_size", 12)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	portrait_box.add_child(_name_label)
	for slot in CombatTypes.SLOTS:
		var view := SlotView.new()
		view.slot = slot
		view.key_label = KEY_LABELS[slot]
		view.ctl = client.abilities
		row.add_child(view)
		_slots[slot] = view

	_top = HBoxContainer.new()
	_top.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_top.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_top.offset_top = 10
	_top.add_theme_constant_override("separation", 6)
	_root.add_child(_top)
	for id in Defs.playable_champions():
		var button := Button.new()
		button.text = Defs.champion(id).DisplayName
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func(): champion_picked.emit(id))
		_top.add_child(button)
	var leave := Button.new()
	leave.text = "LEAVE"
	leave.focus_mode = Control.FOCUS_NONE
	leave.pressed.connect(func(): leave_pressed.emit())
	_top.add_child(leave)

	_hint = Label.new()
	_hint.text = "WASD move · mouse aim · LMB RMB Q E R SPACE abilities · C cancel cast · Y lock camera"
	_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.offset_left = 14
	_hint.offset_top = -30
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.modulate = Color(1, 1, 1, 0.6)
	_root.add_child(_hint)

	client.abilities.rejected.connect(func(slot, _reason):
		if _slots.has(slot):
			_slots[slot].flash_reject())
	visible = false


func on_event(_kind: String, _data: Dictionary) -> void:
	pass


func _process(_dt: float) -> void:
	var body: Combatant = client.local_body()
	if body == null:
		return
	var champion := Defs.champion(body.champion_id)
	var look: Dictionary = champion.get("Appearance", {})
	_portrait.text = look.get("Monogram", "?")
	_portrait.add_theme_color_override("font_color", look.get("Accent", Color.WHITE))
	_name_label.text = "%s\n%s" % [champion.get("DisplayName", ""), champion.get("Role", "")]
	_health.value = body.get_attr("Health", 0.0)
	_health.max_value = body.get_attr("MaxHealth", 1.0)
	_health.shield = body.get_attr("Shield", 0.0)
	_health.queue_redraw()
	var cast: Array = client.abilities.get_cast()
	_cast.visible = cast[0] != ""
	if _cast.visible:
		_cast.value = cast[1]
		_cast.max_value = 1.0
		_cast.caption = Defs.ability(cast[0]).get("DisplayName", "")
		_cast.queue_redraw()
	for slot in _slots:
		var view: SlotView = _slots[slot]
		var definition: Dictionary = client.abilities.slot_definition(slot)
		view.definition = definition
		view.tooltip_text = "%s\n%s" % [definition.get("DisplayName", ""), definition.get("Description", "")]
		view.queue_redraw()


## A horizontal bar with an optional shield segment and numbers.
class HudBar extends Control:
	var value := 0.0
	var max_value := 1.0
	var shield := 0.0
	var fill := Color.WHITE
	var show_numbers := false
	var caption := ""

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0, 0, 0, 0.7))
		var total := maxf(max_value, value + shield)
		if total <= 0.0:
			return
		var w := size.x - 4.0
		draw_rect(Rect2(Vector2(2, 2), Vector2(w * value / total, size.y - 4)), fill)
		if shield > 0.0:
			draw_rect(Rect2(Vector2(2 + w * value / total, 2), Vector2(w * shield / total, size.y - 4)), Color(0.92, 0.95, 1.0))
		var font := ThemeDB.fallback_font
		var text := caption
		if show_numbers:
			text = "%d / %d" % [roundi(value), roundi(max_value)] + ("  (+%d)" % roundi(shield) if shield > 0.0 else "")
		if text != "":
			var fs := int(size.y * 0.7)
			var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			var at := Vector2((size.x - ts.x) / 2.0, size.y / 2.0 + fs * 0.35)
			draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color.BLACK)
			draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)


## One ability slot: icon glyph, key, cooldown sweep and countdown, charges, recast and rejection cues.
class SlotView extends Control:
	var slot := ""
	var key_label := ""
	var ctl # AbilityCtl
	var definition: Dictionary = {}
	var _reject_until := 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(64, 64)
		mouse_filter = Control.MOUSE_FILTER_PASS

	func flash_reject() -> void:
		_reject_until = Sched.clock() + 0.25

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var color: Color = definition.get("Color", Color.GRAY)
		draw_rect(r, Color(0.07, 0.08, 0.12, 0.92))
		draw_rect(r.grow(-3), Color(color, 0.22))
		var font := ThemeDB.fallback_font
		var glyph: String = definition.get("IconText", "?")
		var gs := font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, 30)
		draw_string(font, Vector2((size.x - gs.x) / 2.0, size.y / 2.0 + 11), glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, color.lightened(0.3))
		var cooldown: Array = ctl.get_cooldown(slot)
		var remaining: float = cooldown[0]
		var total: float = cooldown[1]
		if remaining > 0.0 and total > 0.0:
			var f := clampf(remaining / total, 0.0, 1.0)
			draw_rect(Rect2(Vector2(0, size.y * (1.0 - f)), Vector2(size.x, size.y * f)), Color(0, 0, 0, 0.65))
			var text := ("%.1f" % remaining) if remaining < 3.0 else str(ceili(remaining))
			var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20)
			draw_string_outline(font, Vector2((size.x - ts.x) / 2.0, size.y / 2.0 + 8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, 4, Color.BLACK)
			draw_string(font, Vector2((size.x - ts.x) / 2.0, size.y / 2.0 + 8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
		var charges: Array = ctl.get_charges(slot)
		if charges[0] >= 0:
			draw_string(font, Vector2(size.x - 14, size.y - 6), str(charges[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
		var border := Color(1, 1, 1, 0.3)
		if ctl.recast_ends_at.get(slot, 0.0) > Net.now():
			border = Color(1, 0.85, 0.3)
		if ctl.get_block_reason(slot) != "":
			border = Color(0.9, 0.3, 0.3, 0.8)
		if Sched.clock() < _reject_until:
			border = Color(1, 0.2, 0.2)
		draw_rect(r, border, false, 2.0)
		draw_string_outline(font, Vector2(4, 13), key_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, 3, Color.BLACK)
		draw_string(font, Vector2(4, 13), key_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.85))
