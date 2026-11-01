class_name UiKit
extends RefCounted
## Shared theme and building blocks for the menus and HUD (port of Ui/UiKit). Montserrat (bundled under
## assets/ui/fonts, SIL OFL) stands in for Roblox's Gotham. Layouts are positioned in pixels as in
## Roblox and scaled with the screen height by auto_scale.

const PANEL := Color8(16, 15, 26)
const PANEL_LIGHT := Color8(28, 26, 44)
const PANEL_STROKE := Color8(70, 62, 110)
const TEXT := Color8(240, 238, 250)
const SUBTEXT := Color8(170, 165, 200)
const ACCENT := Color8(170, 130, 255)
const INK := Color8(16, 12, 30) # dark text on accent fills
const GOOD := Color8(110, 230, 120)
const BAD := Color8(255, 95, 85)
const WARNING := Color8(255, 200, 90)

const FONT_FILES := {
	"Black": "res://assets/ui/fonts/Montserrat-Black.ttf",
	"Bold": "res://assets/ui/fonts/Montserrat-Bold.ttf",
	"Medium": "res://assets/ui/fonts/Montserrat-Medium.ttf",
	"Regular": "res://assets/ui/fonts/Montserrat-Regular.ttf",
}

static var _fonts: Dictionary = {}
static var _theme: Theme


## Montserrat in a weight: "Black", "Bold", "Medium" or "Regular".
static func font(weight: String = "Bold") -> Font:
	if not _fonts.has(weight):
		var loaded = load(FONT_FILES.get(weight, FONT_FILES.Bold)) if ResourceLoader.exists(FONT_FILES.get(weight, "")) else null
		if loaded is FontFile and loaded.fallbacks.is_empty():
			loaded.fallbacks = [ThemeDB.fallback_font] # glyphs Montserrat lacks (ability icons)
		_fonts[weight] = loaded if loaded is Font else ThemeDB.fallback_font
	return _fonts[weight]


## Drops the cached fonts and theme (Hud calls it on exit, so nothing is reported as leaked at quit).
static func clear_cache() -> void:
	_fonts.clear()
	_theme = null


## A theme with Montserrat as the default font; set it on each UI root.
static func theme() -> Theme:
	if _theme == null:
		_theme = Theme.new()
		_theme.default_font = font("Medium")
		_theme.default_font_size = 14
		_theme.set_stylebox("normal", "LineEdit", box(PANEL_LIGHT, 6, PANEL_STROKE, 1))
		_theme.set_stylebox("focus", "LineEdit", box(PANEL_LIGHT, 6, ACCENT, 1))
	return _theme


static func box(color: Color, radius: int = 10, border: Color = Color.TRANSPARENT, border_width: int = 0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.corner_detail = 6
	if border_width > 0:
		style.border_color = border
		style.set_border_width_all(border_width)
	style.anti_aliasing = true
	return style


static func label(text: String, size: int, weight: String = "Bold", color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## A panel (rounded, stroked) as a plain Panel control.
static func panel(size: Vector2, color: Color = PANEL, alpha: float = 0.92) -> Panel:
	var p := Panel.new()
	p.size = size
	p.add_theme_stylebox_override("panel", box(Color(color, alpha), 10, PANEL_STROKE, 2))
	return p


## A styled button: accent fill and dark ink by default, a white outline on hover.
static func button(text: String, size: Vector2, font_size: int = 16, fill: Color = ACCENT, ink: Color = INK) -> Button:
	var b := Button.new()
	b.text = text
	b.size = size
	b.custom_minimum_size = size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", font("Black"))
	b.add_theme_font_size_override("font_size", font_size)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(state, ink)
	b.add_theme_color_override("font_disabled_color", Color(ink, 0.5))
	b.add_theme_stylebox_override("normal", box(fill, 8))
	b.add_theme_stylebox_override("hover", box(fill.lightened(0.06), 8, Color.WHITE, 2))
	b.add_theme_stylebox_override("pressed", box(fill.darkened(0.12), 8, Color.WHITE, 2))
	b.add_theme_stylebox_override("hover_pressed", box(fill.darkened(0.12), 8, Color.WHITE, 2))
	b.add_theme_stylebox_override("disabled", box(Color(fill, 0.5), 8))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return b


## A rounded pill with centred text (the "SOON" tag).
static func pill(text: String, size: Vector2, fill: Color, ink: Color, font_size: int = 13) -> Panel:
	var p := Panel.new()
	p.size = size
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", box(fill, int(size.y / 2.0)))
	var l := label(text, font_size, "Black", ink)
	l.size = size
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p


## Scales `control` with the viewport height (reference_height = scale 1, clamped 0.65 to 1.3), about its
## pivot_offset. Call after the control's size is set.
static func auto_scale(control: Control, reference_height: float) -> void:
	var update := func():
		if not is_instance_valid(control) or not control.is_inside_tree():
			return
		var height := control.get_viewport().get_visible_rect().size.y
		var s := clampf(height / reference_height, 0.65, 1.3)
		control.scale = Vector2(s, s)
	control.ready.connect(func(): control.get_viewport().size_changed.connect(update), CONNECT_ONE_SHOT)
	control.ready.connect(update, CONNECT_DEFERRED | CONNECT_ONE_SHOT)
	if control.is_inside_tree():
		control.get_viewport().size_changed.connect(update)
		update.call()
