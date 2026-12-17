class_name Hud
extends CanvasLayer
## Combat HUD (port of HudController, in its current minimal form): the six ability slots flush against
## the bottom edge, each with its key chip (the bound key, from Keybinds) under it, cooldown sweep and
## countdown, charges, ready / rejection / blocked / recast cues and a hover tooltip; and the cast bar just
## above them. Health is shown only on the overhead bars (HealthBars). Built in code from champion and
## ability data, so new champions need no UI work.

const SLOT_SIZE := 58.0
const SLOT_GAP := 8.0
const CHIP_HEIGHT := 16.0
const TOOLTIP_WIDTH := 260.0
const READY_FLASH := Color.WHITE
const REJECT_FLASH := Color8(255, 80, 80)
const BLOCKED := Color8(255, 160, 60)
const RECAST := Color8(255, 215, 90)

var client
var _root: Control
var _group: Control # the slots, cast bar and tooltip; scaled with the screen height
var _slots: Dictionary = {} # slot -> SlotView
var _cast: CastBar
var _tooltip: PanelContainer
var _tooltip_title: Label
var _tooltip_body: Label
var _tooltip_stats: RichTextLabel
var _tooltip_slot := ""


func _init(owner_client) -> void:
	client = owner_client
	name = "Hud"
	layer = 2


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiKit.theme()
	add_child(_root)

	var count := CombatTypes.SLOTS.size()
	var width := count * SLOT_SIZE + (count - 1) * SLOT_GAP
	var height := SLOT_SIZE + CHIP_HEIGHT / 2.0 + 2.0 # the chips sit 2 px off the bottom edge
	_group = Control.new()
	_group.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_group.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_group.offset_left = -width / 2.0
	_group.offset_right = width / 2.0
	_group.offset_top = -height
	_group.offset_bottom = 0
	_group.pivot_offset = Vector2(width / 2.0, height)
	_root.add_child(_group)
	for i in count:
		var view := SlotView.new()
		view.slot = CombatTypes.SLOTS[i]
		view.ctl = client.abilities
		view.position = Vector2(i * (SLOT_SIZE + SLOT_GAP), 0)
		view.size = Vector2(SLOT_SIZE, SLOT_SIZE + CHIP_HEIGHT / 2.0)
		_group.add_child(view)
		_slots[view.slot] = view

	_cast = CastBar.new()
	_cast.size = Vector2(220, 14)
	_cast.position = Vector2((width - 220) / 2.0, -24)
	_cast.visible = false
	_group.add_child(_cast)

	_build_tooltip()
	UiKit.auto_scale(_group, 820)
	client.abilities.rejected.connect(func(slot, _reason):
		if _slots.has(slot):
			_slots[slot].flash(REJECT_FLASH))
	visible = false


func _build_tooltip() -> void:
	_tooltip = PanelContainer.new()
	_tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := UiKit.box(UiKit.PANEL, 8, UiKit.PANEL_STROKE, 2)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	_tooltip.add_theme_stylebox_override("panel", style)
	_tooltip.custom_minimum_size = Vector2(TOOLTIP_WIDTH, 0)
	_tooltip.visible = false
	_group.add_child(_tooltip)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 5)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tooltip.add_child(column)
	_tooltip_title = UiKit.label("", 14, "Bold")
	column.add_child(_tooltip_title)
	_tooltip_body = UiKit.label("", 12, "Regular", UiKit.SUBTEXT)
	_tooltip_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tooltip_body.custom_minimum_size = Vector2(TOOLTIP_WIDTH - 20, 0)
	column.add_child(_tooltip_body)
	_tooltip_stats = RichTextLabel.new()
	_tooltip_stats.bbcode_enabled = true
	_tooltip_stats.fit_content = true
	_tooltip_stats.scroll_active = false
	_tooltip_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tooltip_stats.custom_minimum_size = Vector2(TOOLTIP_WIDTH - 20, 0)
	_tooltip_stats.add_theme_font_override("normal_font", UiKit.font("Regular"))
	_tooltip_stats.add_theme_font_override("bold_font", UiKit.font("Bold"))
	_tooltip_stats.add_theme_font_size_override("normal_font_size", 12)
	_tooltip_stats.add_theme_font_size_override("bold_font_size", 12)
	_tooltip_stats.add_theme_color_override("default_color", UiKit.TEXT)
	column.add_child(_tooltip_stats)


func _exit_tree() -> void:
	UiKit.clear_cache()


func on_event(_kind: String, _data: Dictionary) -> void:
	pass


func _process(_dt: float) -> void:
	var body: Combatant = client.local_body()
	_group.visible = body != null and not client.spectate.active()
	if not _group.visible:
		return
	var cast: Array = client.abilities.get_cast()
	var cast_definition := Defs.ability(cast[0]) if cast[0] != "" else {}
	# very short casts (primary attacks) would just flicker; only deliberate wind-ups show
	_cast.visible = not cast_definition.is_empty() and float(cast_definition.get("CastTime", 0.0)) >= 0.2
	if _cast.visible:
		_cast.progress = cast[1]
		_cast.fill = cast_definition.get("Color", UiKit.ACCENT)
		_cast.caption = cast_definition.get("DisplayName", "")
		_cast.queue_redraw()
	var mouse := _root.get_viewport().get_mouse_position()
	var hovered := ""
	for slot in _slots:
		var view: SlotView = _slots[slot]
		view.definition = client.abilities.slot_definition(slot)
		view.visible = not view.definition.is_empty()
		view.queue_redraw()
		if view.visible and not Keybinds.input_blocked and view.slot_rect().has_point(mouse):
			hovered = slot
	_show_tooltip(hovered)


func _show_tooltip(slot: String) -> void:
	if slot == "":
		_tooltip.visible = false
		_tooltip_slot = ""
		return
	var view: SlotView = _slots[slot]
	var definition := view.definition
	if slot != _tooltip_slot:
		_tooltip_slot = slot
		_tooltip_title.text = "%s  [%s]" % [definition.get("DisplayName", ""), Keybinds.label(Keybinds.SLOT_ACTIONS[slot])]
		_tooltip_body.text = definition.get("Description", "")
		_tooltip_stats.text = "\n".join(tooltip_stats(definition))
		_tooltip.size = Vector2(TOOLTIP_WIDTH, 0)
		_tooltip.reset_size()
	_tooltip.visible = true
	var centre := view.position.x + SLOT_SIZE / 2.0
	var x := clampf(centre - _tooltip.size.x / 2.0, -100.0, _group.size.x + 100.0 - _tooltip.size.x)
	_tooltip.position = Vector2(x, -8.0 - _tooltip.size.y - (30.0 if _cast.visible else 0.0))


# ------------------------------------------------------------------ tooltip text (HudController's)

## 0.25 -> "0.25", 15 -> "15", 0.5 -> "0.5"
static func num(value) -> String:
	var text := "%.2f" % float(value)
	text = text.rstrip("0").rstrip(".")
	return text


## Per-step values of a combo ("11 / 15"), or the single value.
static func per_step(definition: Dictionary, field: String, suffix: String = "") -> String:
	var combo = definition.get("Combo")
	if combo == null:
		return num(definition.get(field, 0.0)) + suffix
	var parts := []
	for step in combo.Steps:
		parts.append(num(step.get(field, definition.get(field, 0.0))) + suffix)
	return " / ".join(parts)


static func damage_text(definition: Dictionary) -> String:
	var text := ""
	var area = definition.get("Area")
	var zone = definition.get("Zone")
	var dash = definition.get("Dash")
	var damage := float(definition.get("Damage", 0.0))
	if area is Dictionary and area.get("Tick") is Dictionary:
		text = "%s every %ss" % [num(area.Tick.get("Damage", 0)), num(area.Tick.get("Interval", 0))]
	elif zone is Dictionary and zone.has("TickInterval") and damage > 0.0:
		text = "%s every %ss" % [num(damage), num(zone.TickInterval)]
	elif dash is Dictionary and dash.get("Collide") is Dictionary and dash.Collide.has("Damage"):
		text = num(dash.Collide.Damage)
	elif definition.has("Combo"):
		text = per_step(definition, "Damage")
	elif damage > 0.0:
		var projectile = definition.get("Projectile")
		var count := int(projectile.get("Count", 1)) if projectile is Dictionary else 1
		text = "%d × %s" % [count, num(damage)] if count > 1 else num(damage)
	var on_hit = definition.get("OnHit")
	if on_hit is Dictionary and on_hit.get("Poison") is Dictionary:
		var poison: Dictionary = on_hit.Poison
		var dot := "%s/s poison for %ss" % [num(poison.get("Damage", 0)), num(poison.get("Ticks", 0))]
		text = text + " + " + dot if text != "" else dot
	var mark = definition.get("Mark")
	if text != "" and mark is Dictionary:
		text += " (+%s on hit %d)" % [num(mark.get("Damage", 0)), int(mark.get("Stacks", 0))]
	return text


static func cast_time_text(definition: Dictionary) -> String:
	if definition.has("Combo"):
		return per_step(definition, "CastTime", "s")
	if float(definition.get("CastTime", 0.0)) > 0.0:
		return num(definition.CastTime) + "s"
	var dash = definition.get("Dash")
	if dash is Dictionary and dash.get("Telegraph"):
		return num(dash.get("Startup", 0)) + "s wind-up"
	return "Instant"


static func tooltip_stats(definition: Dictionary) -> Array:
	var lines := []
	var damage := damage_text(definition)
	if damage != "":
		lines.append("[b]Damage[/b]  " + damage)
	var splash = definition.get("Splash")
	if splash is Dictionary and splash.has("Heal"):
		lines.append("[b]Heal[/b]  " + num(splash.Heal))
	var shield = definition.get("SelfShield", definition.get("TeamShield", definition.get("AllyShield")))
	if shield is Dictionary:
		lines.append("[b]Shield[/b]  %s for %ss" % [num(shield.get("Amount", 0)), num(shield.get("Duration", 0))])
	lines.append("[b]Cast time[/b]  " + cast_time_text(definition))
	if definition.has("PlantedTime"):
		lines.append("[b]Immobile[/b]  %ss after use" % num(definition.PlantedTime))
	var charges = definition.get("Charges")
	if charges is Dictionary:
		lines.append("[b]Charges[/b]  %d, one back every %ss" % [int(charges.Count), num(charges.Recharge)])
	else:
		lines.append("[b]Cooldown[/b]  " + per_step(definition, "Cooldown", "s"))
	return lines


## The cast bar: the casting ability's colour filling left to right, its name over it.
class CastBar extends Control:
	var progress := 0.0
	var fill := Color.WHITE
	var caption := ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_style_box(UiKit.box(UiKit.PANEL, 4, UiKit.PANEL_STROKE, 1), r)
		if progress > 0.0:
			draw_style_box(UiKit.box(fill, 4), Rect2(Vector2.ZERO, Vector2(maxf(size.x * progress, 8.0), size.y)))
		var font := UiKit.font("Bold")
		var ts := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
		var at := Vector2((size.x - ts.x) / 2.0, (size.y + font.get_ascent(10) - font.get_descent(10)) / 2.0)
		draw_string_outline(font, at, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, 3, Color(0, 0, 0, 0.7))
		draw_string(font, at, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UiKit.TEXT)


## One ability slot: the coloured icon with its glyph, cooldown sweep and countdown, charges, the key chip
## below it, and a stroke that flashes white when a long cooldown ends and red on a rejection, and turns
## orange while crowd control blocks the slot (gold while a recast is open).
class SlotView extends Control:
	var slot := ""
	var ctl # AbilityCtl
	var definition: Dictionary = {}
	var _flash_color := Color.WHITE
	var _flash_at := -10.0
	var _was_cooling := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	## The slot square (without the chip) on screen.
	func slot_rect() -> Rect2:
		var xform := get_global_transform_with_canvas()
		return Rect2(xform.origin, Vector2(SLOT_SIZE, SLOT_SIZE) * xform.get_scale())

	func flash(color: Color) -> void:
		_flash_color = color
		_flash_at = Sched.clock()

	func _text(font: Font, text: String, centre: Vector2, fs: int, color: Color, outline: int = 0) -> void:
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := Vector2(centre.x - ts.x / 2.0, centre.y + (font.get_ascent(fs) - font.get_descent(fs)) / 2.0)
		if outline > 0:
			draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, outline, Color(0, 0, 0, 0.85))
		draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)

	func _draw() -> void:
		if definition.is_empty():
			return
		var square := Rect2(Vector2.ZERO, Vector2(SLOT_SIZE, SLOT_SIZE))
		var centre := square.get_center()
		var cooldown: Array = ctl.get_cooldown(slot)
		var remaining: float = cooldown[0]
		var total: float = cooldown[1]
		var cooling := remaining > 0.0
		if _was_cooling and not cooling and total >= 2.0:
			flash(READY_FLASH)
		_was_cooling = cooling
		var blocked: bool = ctl.get_block_reason(slot) != ""

		# stroke: flash (fading over 0.35 s), else blocked / recast / plain
		var stroke := UiKit.PANEL_STROKE
		var width := 2
		if blocked:
			stroke = BLOCKED
		elif ctl.recast_ends_at.get(slot, 0.0) > Net.now():
			stroke = RECAST
		var since := Sched.clock() - _flash_at
		if since < 0.35:
			stroke = _flash_color.lerp(stroke, since / 0.35)
			width = 3
		draw_style_box(UiKit.box(UiKit.PANEL, 8, stroke, width), square)

		# icon: the ability colour, darker toward the bottom
		var color: Color = definition.get("Color", Color.GRAY)
		var alpha := 0.4 if blocked else 1.0
		var icon := square.grow(-4.0)
		draw_style_box(UiKit.box(Color(color, alpha), 6), icon)
		var lower := UiKit.box(Color(color * Color(0.62, 0.62, 0.7), alpha), 6)
		lower.corner_radius_top_left = 0
		lower.corner_radius_top_right = 0
		draw_style_box(lower, Rect2(icon.position + Vector2(0, icon.size.y * 0.5), Vector2(icon.size.x, icon.size.y * 0.5)))
		var font := UiKit.font("Black")
		var glyph: String = definition.get("IconText", str(definition.get("DisplayName", "?")).left(1))
		var glyph_size := 30
		while glyph_size > 10 and font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, glyph_size).x > icon.size.x * 0.7:
			glyph_size -= 2
		_text(font, glyph, centre, glyph_size, Color(Color8(20, 16, 34), alpha))

		# cooldown sweep from the bottom, and the countdown (primary attacks cycle too fast to read)
		if cooling and total > 0.0:
			var f := clampf(remaining / total, 0.0, 1.0)
			var sweep_height := icon.size.y * f
			if sweep_height >= 1.0:
				draw_style_box(UiKit.box(Color(0, 0, 0, 0.65), 6),
					Rect2(Vector2(icon.position.x, icon.end.y - sweep_height), Vector2(icon.size.x, sweep_height)))
			if slot != "Primary":
				var text := "%.1f" % remaining if remaining < 1.0 else str(ceili(remaining))
				_text(font, text, centre, 22, Color.WHITE, 5)
		var charges: Array = ctl.get_charges(slot)
		if charges[0] >= 0:
			var cs := str(charges[0])
			var w := font.get_string_size(cs, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
			_text(font, cs, Vector2(SLOT_SIZE - 5.0 - w / 2.0, 10.0), 15, Color.WHITE, 4)

		# key chip, centred on the bottom edge
		var key := Keybinds.label(Keybinds.SLOT_ACTIONS[slot])
		var chip_font := UiKit.font("Bold")
		var chip_width := 22.0 if key.length() <= 1 else maxf(44.0, chip_font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 12.0)
		var chip := Rect2(Vector2(centre.x - chip_width / 2.0, SLOT_SIZE - CHIP_HEIGHT / 2.0), Vector2(chip_width, CHIP_HEIGHT))
		draw_style_box(UiKit.box(UiKit.PANEL, 4, UiKit.PANEL_STROKE, 1), chip)
		_text(chip_font, key, chip.get_center(), 11, UiKit.SUBTEXT)
