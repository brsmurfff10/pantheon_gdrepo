class_name HealthBars
extends Node3D
## Overhead health/shield bars, active crowd-control labels, and a ground ring under every combatant
## (port of HealthBarController). Colour encodes relationship to the local player: self, ally or enemy.
## Invisible enemies are hidden entirely (bar and ring), as is anyone in Phase Shift's smoke; dead ones show nothing.

const STATUS_LABELS := ["Petrified", "Gilded", "Frozen", "Stunned", "Charmed", "Silenced", "Rooted", "Countering", "Phased", "Burrowed",
	"Invulnerable", "Invisible", "Crystallizing", "Burning", "Oiled", "Slowed", "Snared", "Poisoned", "Scorched", "Hasted",
	"Empowered", "RootImmune", "Berserk"]
const STATUS_TEXT := {"RootImmune": "ROOT IMMUNE", "Empowered": "EMPOWERED"}
const SELF_COLOR := Color8(110, 230, 120)
const ALLY_COLOR := Color8(90, 170, 255)
const ENEMY_COLOR := Color8(240, 80, 70)
const NEUTRAL_COLOR := Color8(200, 150, 255) # the centre orb: anyone's target

var client
var _canvas: Control
var _rings: Dictionary = {} # cid -> MeshInstance3D


func _init(owner_client) -> void:
	client = owner_client
	name = "HealthBars"


func _ready() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_bars)
	layer.add_child(_canvas)


func _relation_color(c: Combatant) -> Color:
	var me: Combatant = client.local_body()
	if me != null and c == me:
		return SELF_COLOR
	if c.get_attr("Objective", false) == true:
		return NEUTRAL_COLOR
	var my_team: String = me.team if me else "A" # a spectator sees team A as blue, B as red
	return ALLY_COLOR if c.team == my_team else ENEMY_COLOR


func _shown(c: Combatant) -> bool:
	var my_team: String = client.view_team()
	return not c.is_dead() and not c.status_active("Phased") and not (c.status_active("Invisible") and my_team != "" and c.team != my_team)


func _process(_dt: float) -> void:
	var seen := {}
	for c in client.world.combatant_list():
		seen[c.cid] = true
		var ring: MeshInstance3D = _rings.get(c.cid)
		if ring == null:
			ring = MeshInstance3D.new()
			var torus := TorusMesh.new()
			torus.inner_radius = 1.45
			torus.outer_radius = 1.7
			torus.rings = 32
			torus.ring_segments = 4
			ring.mesh = torus
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			ring.material_override = m
			ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(ring)
			_rings[c.cid] = ring
		ring.visible = _shown(c) and c.get_attr("Objective", false) != true
		ring.global_position = Vector3(c.global_position.x, c.floor_y + 0.07, c.global_position.z)
		ring.scale = Vector3(1, 0.15, 1)
		(ring.material_override as StandardMaterial3D).albedo_color = Color(_relation_color(c), 0.8)
	for cid in _rings.keys():
		if not seen.has(cid):
			_rings[cid].queue_free()
			_rings.erase(cid)
	_canvas.queue_redraw()


func _draw_bars() -> void:
	var camera: Camera3D = client.camera
	var font := ThemeDB.fallback_font
	for c in client.world.combatant_list():
		if not _shown(c) or c.status_active("Burrowed"):
			continue
		var top: Vector3 = c.global_position + Vector3.UP * (4.4 + c.lift + (1.6 if c.get_attr("Objective", false) == true else 0.0))
		if camera.is_position_behind(top):
			continue
		var p := camera.unproject_position(top)
		var height := 8.0
		var max_health: float = maxf(c.get_attr("MaxHealth", 1.0), 1.0)
		var health: float = c.get_attr("Health", 0.0)
		var shield: float = c.get_attr("Shield", 0.0)
		# wounds (max health lost) shrink the whole bar, from its full 64 px at the base max health
		var base_max: float = maxf(c.get_attr("BaseMaxHealth", max_health), max_health)
		var width := 64.0 * max_health / base_max
		var total := maxf(max_health, health + shield)
		var origin := p - Vector2(width / 2.0, height)
		_canvas.draw_rect(Rect2(origin - Vector2(2, 2), Vector2(width + 4, height + 4)), Color(0, 0, 0, 0.75))
		_canvas.draw_rect(Rect2(origin, Vector2(width * health / total, height)), _relation_color(c))
		if shield > 0.0:
			_canvas.draw_rect(Rect2(origin + Vector2(width * health / total, 0), Vector2(width * shield / total, height)), Color(0.92, 0.95, 1.0))
		# crowd control labels (the two most important)
		var labels := []
		for status in STATUS_LABELS:
			if c.status_active(status):
				labels.append("SHIELD UP" if status == "Countering" and c.get_attr("CounterHold", false) else STATUS_TEXT.get(status, status.to_upper()))
			if labels.size() >= 2:
				break
		if not labels.is_empty():
			var text := " · ".join(labels)
			var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
			_canvas.draw_string_outline(font, origin + Vector2((width - size.x) / 2.0, -6), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color.BLACK)
			_canvas.draw_string(font, origin + Vector2((width - size.x) / 2.0, -6), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.9, 0.55))
