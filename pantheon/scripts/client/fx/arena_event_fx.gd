class_name ArenaEventFx
extends Node3D
## The look of the round events (the centre orb and the closing storm), behind one small interface so the
## Blender-exported visuals can replace these placeholders without touching the game code. ArenaEventCtl
## drives it from the server's MatchState / ArenaEvent events; nothing else calls it.
##
## Entry points (positions are world space; the orb's is its root, ~3 studs above the floor):
##   orb_spawned(pos: Vector3)                  the orb appears (also when joining a round it is already up)
##   orb_damaged(hp: float, max_hp: float)      its health changed (every change, including the first)
##   orb_destroyed(pos: Vector3, team: String)  it broke; team is "A"/"B" (the claimers) or "" (nobody)
##   storm_update(centre: Vector3, radius: float)  every frame while the storm closes / is closed; radius <= 0
##                                              hides it (no storm, or not closing yet)
##   clear()                                    drop everything at once (round over, match closed)
##
## The orb (USE_TOON): the approved Blender orb (vfx/arena_events_toon, station "Orb"), exported as one-beat
## ToonEffects (res://assets/vfx/orb_*, see pantheon_gdrepo/vfx/ArenaEventsGodot/README.md):
##   orb_spawn         motes gather in, it pops (event "pop" -> the idle loop starts on that frame)
##   orb_idle          the violet diamond (cel bands, ink hull), the double floor ring, motes with tails, three
##                     chips; loops while the orb is up. Its "hit" (violet tint) and "crack" (0..1) instance
##                     uniforms are driven here from the orb's real health: crack = 1 - hp/max, a hit flash and
##                     a wobble on every damage
##   orb_hit           a small pop + sparks on the side facing the striker (the nearest fighter)
##   orb_break         shards, a pop, two rings, the floor rings swelling out
##   orb_claim_stream  energy motes streaming to each living claimer (aimed + stretched to the distance); on
##                     arrival orb_claim_target (ring + rising motes) rides them and their body glows violet
## The health bar stays HealthBars' overhead bar, in the neutral colour. USE_TOON = false brings back the
## placeholder: a floating, spinning violet octahedron that flashes when hit and pops when it breaks.
## The storm is the approved look (below) and is not part of the toon exports.

const USE_TOON := true
const ORB_COLOR := Color8(170, 120, 255)
## The storm (approved in Blender: vfx/arena_events_toon): a dark translucent toxic sludge laid over EVERYTHING
## outside the safe circle -- floor, obstacles, players -- with ripples drifting in hard bands, rare acid
## glints on the crests, a jagged acid foam rim, and a crisp border line (white-hot core, toxic green, an ink
## edge). It is one box over the arena, drawn without a depth test; each pixel rebuilds the world position of
## whatever the camera sees there from the depth buffer, so the tint lands on whatever stands in the field.
## It draws before the other transparent effects (render_priority), so ability VFX stay on top of it.
const STORM_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, depth_test_disabled, shadows_disabled, blend_mix;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 centre = vec3(0.0);
uniform float radius = 50.0;
uniform vec2 half_size = vec2(70.0, 50.0);
uniform float floor_y = 0.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) { return vnoise(p) * 0.6 + vnoise(p * 2.1 + 3.7) * 0.3 + vnoise(p * 4.3 + 9.1) * 0.1; }

void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	view.xyz /= view.w;
	vec3 p = (INV_VIEW_MATRIX * vec4(view.xyz, 1.0)).xyz;
	vec2 q = p.xz - centre.xz;
	float s = length(q) - radius; // < 0 safe, > 0 in the storm
	if (s < -0.4 || p.y < floor_y - 1.0 || abs(p.x - centre.x) > half_size.x + 2.0 || abs(p.z - centre.z) > half_size.y + 2.0) {
		discard;
	}
	vec2 w = p.xz * 0.06 + vec2(TIME * 0.03, TIME * 0.017);
	// ripples: long bands bent by smooth noise (Blender's WOOD band-noise), drifting; colours are linear
	float bend = fbm(w) * 5.0 + fbm(w * 2.3 + 7.0) * 1.5;
	float band = sin(dot(p.xz, vec2(0.55, 0.32)) + bend + TIME * 0.6) * 0.5 + 0.5;
	float tone = band * 0.82 + fbm(w * 3.0 + 11.0) * 0.18;
	vec3 col = vec3(0.002, 0.007, 0.003);
	if (tone > 0.45) col = vec3(0.006, 0.022, 0.008);
	if (tone > 0.74) col = vec3(0.014, 0.052, 0.016);
	float alpha = 0.86;
	if (tone > 0.9 && fbm(w * 5.0 - 5.0) > 0.5) { col = vec3(0.1, 0.32, 0.04); alpha = 0.92; }
	// the rim: foam (jagged), an ink edge, the green line and its white-hot core
	float jag = (fbm(vec2(atan(q.y, q.x) * 14.0, TIME * 0.4)) - 0.5) * 1.1;
	if (s < 1.5 + jag) { col = vec3(0.2, 0.6, 0.05); alpha = 0.95; }
	if (s < 0.6) { col = vec3(0.001, 0.004, 0.002); alpha = 0.95; }
	if (s < 0.32) { col = vec3(0.35, 0.9, 0.08); alpha = 1.0; }
	if (abs(s) < 0.11) { col = vec3(0.85, 1.0, 0.6); alpha = 1.0; }
	ALBEDO = col;
	ALPHA = alpha;
}
"""

var _orb: MeshInstance3D = null # the placeholder (USE_TOON off)
var _orb_material: StandardMaterial3D
var _orb_base := Vector3.ZERO
var _orb_born := 0.0
var _flash := 0.0
var _storm: MeshInstance3D
var _storm_material: ShaderMaterial
var _bursts: Array = [] # [{node, born, life}]
var _storm_centre := Vector3.ZERO
var _storm_radius := -1.0
var _bubbles: Array = [] # [{node, born, grow, size}]
var _bubble_clock := 0.0
var _bubble_material: StandardMaterial3D
var _bubble_mesh: SphereMesh

const BUBBLE_EVERY := 0.06 # seconds between bubbles somewhere in the storm
const BUBBLE_COLOR := Color(0.16, 0.42, 0.08, 0.75)
const POP_COLOR := Color(0.55, 0.95, 0.25)


func _ready() -> void:
	name = "ArenaEventFx"
	# after the ToonEffects (children, priority 0) have posed their frame: the hit wobble goes on top of it
	process_priority = 1
	_storm = MeshInstance3D.new()
	var box := BoxMesh.new()
	var arena: Dictionary = Config.ARENA
	box.size = Vector3(arena.HalfSizeX * 2.0 + 24.0, 16.0, arena.HalfSizeZ * 2.0 + 24.0)
	_storm.mesh = box
	var shader := Shader.new()
	shader.code = STORM_SHADER
	_storm_material = ShaderMaterial.new()
	_storm_material.shader = shader
	_storm_material.render_priority = -50
	_storm_material.set_shader_parameter("half_size", Vector2(arena.HalfSizeX, arena.HalfSizeZ))
	_storm_material.set_shader_parameter("floor_y", arena.FloorY)
	_storm.material_override = _storm_material
	_storm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_storm.extra_cull_margin = 64.0
	_storm.position = Vector3(arena.Center.x, arena.FloorY + 8.0, arena.Center.z)
	_storm.visible = false
	add_child(_storm)


# ------------------------------------------------------------------ entry points

func orb_spawned(pos: Vector3) -> void:
	_drop_orb()
	if USE_TOON:
		_toon_spawn(pos)
		return
	_orb = MeshInstance3D.new()
	_orb.mesh = _octahedron(float(Config.ARENA_EVENTS.OrbSize) * 0.6)
	_orb_material = StandardMaterial3D.new()
	_orb_material.albedo_color = ORB_COLOR
	_orb_material.emission_enabled = true
	_orb_material.emission = ORB_COLOR
	_orb_material.emission_energy_multiplier = 0.8
	_orb_material.roughness = 0.4
	_orb_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_orb.material_override = _orb_material
	_orb_base = Vector3(pos.x, Config.ARENA.FloorY + float(Config.ARENA_EVENTS.OrbHeight), pos.z)
	_orb.position = _orb_base
	_orb_born = _now()
	add_child(_orb)
	_burst(_orb_base, ORB_COLOR, 4.0)


func orb_damaged(hp: float, max_hp: float) -> void:
	if USE_TOON:
		_toon_damaged(hp, max_hp)
		return
	_flash = 0.15


func orb_destroyed(pos: Vector3, team: String) -> void:
	_drop_orb()
	if USE_TOON:
		_toon_destroyed(pos, team)
		return
	var color := ORB_COLOR
	if team != "":
		color = Combatant.TEAM_COLORS.get(team, ORB_COLOR).lerp(ORB_COLOR, 0.35)
	_burst(Vector3(pos.x, Config.ARENA.FloorY + float(Config.ARENA_EVENTS.OrbHeight), pos.z), color, 9.0)


func storm_update(centre: Vector3, radius: float) -> void:
	if radius <= 0.0:
		_storm.visible = false
		return
	_storm.visible = true
	_storm_material.set_shader_parameter("centre", centre)
	_storm_material.set_shader_parameter("radius", radius)
	_storm_centre = centre
	_storm_radius = radius


func clear() -> void:
	_drop_orb()
	for e in _toon_live:
		if is_instance_valid(e):
			e.queue_free()
	_toon_live.clear()
	for c in _claim_glows.keys():
		if is_instance_valid(c) and _fxw() != null:
			_fxw().set_glow(c, CLAIM_GLOW_KEY, null)
	_claim_glows.clear()
	_storm.visible = false
	for burst in _bursts:
		if is_instance_valid(burst.node):
			burst.node.queue_free()
	_bursts.clear()
	for bubble in _bubbles:
		if is_instance_valid(bubble.node):
			bubble.node.queue_free()
	_bubbles.clear()
	_storm_radius = -1.0


# ------------------------------------------------------------------ placeholder look

func _process(dt: float) -> void:
	var t := _now()
	if USE_TOON:
		_toon_step(dt)
	if is_instance_valid(_orb):
		var grow := clampf((t - _orb_born) / 0.35, 0.0, 1.0)
		_orb.scale = Vector3.ONE * (0.2 + 0.8 * grow) * (1.0 + _flash * 0.8)
		_orb.position = _orb_base + Vector3.UP * sin(t * 2.2) * 0.35
		_orb.rotation.y = t * 1.3
		_orb_material.emission = ORB_COLOR.lerp(Color.WHITE, clampf(_flash / 0.15, 0.0, 1.0))
		_orb_material.emission_energy_multiplier = 0.8 + _flash * 4.0
		_flash = maxf(_flash - dt, 0.0)
	_update_bubbles(dt, t)
	for burst in _bursts.duplicate():
		var age: float = (t - burst.born) / burst.life
		if age >= 1.0 or not is_instance_valid(burst.node):
			if is_instance_valid(burst.node):
				burst.node.queue_free()
			_bursts.erase(burst)
			continue
		# (a burst made later this frame than `t` -- a bubble's pop -- has a slightly negative age: sqrt gave NaN)
		burst.node.scale = Vector3.ONE * lerpf(0.2, 1.0, sqrt(maxf(age, 0.0))) * burst.radius
		var material: StandardMaterial3D = burst.node.material_override
		material.albedo_color.a = 0.8 * (1.0 - age)


## Bubbles swell on the sludge and pop with a small ring (drawn after the overlay, so they sit on it).
func _update_bubbles(dt: float, t: float) -> void:
	if _storm.visible and _storm_radius > 0.0:
		_bubble_clock += dt
		while _bubble_clock >= BUBBLE_EVERY:
			_bubble_clock -= BUBBLE_EVERY
			_spawn_bubble(t)
	for bubble in _bubbles.duplicate():
		var age: float = (t - bubble.born) / bubble.grow
		if age >= 1.0 or not is_instance_valid(bubble.node):
			if is_instance_valid(bubble.node):
				_burst(bubble.node.position, POP_COLOR, bubble.size * 2.4, 0.25, 0.28)
				bubble.node.queue_free()
			_bubbles.erase(bubble)
			continue
		var r: float = bubble.size * (0.2 + 0.8 * age)
		bubble.node.scale = Vector3(r, r * 0.75, r)


func _spawn_bubble(t: float) -> void:
	var arena: Dictionary = Config.ARENA
	for _try in 6:
		var at := Vector3(arena.Center.x + randf_range(-arena.HalfSizeX, arena.HalfSizeX), arena.FloorY + 0.05,
				arena.Center.z + randf_range(-arena.HalfSizeZ, arena.HalfSizeZ))
		if Vector2(at.x - _storm_centre.x, at.z - _storm_centre.z).length() < _storm_radius + 2.0:
			continue
		if _bubble_material == null:
			_bubble_material = StandardMaterial3D.new()
			_bubble_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			_bubble_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			_bubble_material.albedo_color = BUBBLE_COLOR
			_bubble_material.render_priority = 10
			_bubble_mesh = SphereMesh.new()
			_bubble_mesh.radius = 1.0
			_bubble_mesh.height = 2.0
			_bubble_mesh.radial_segments = 12
			_bubble_mesh.rings = 6
		var node := MeshInstance3D.new()
		node.mesh = _bubble_mesh
		node.material_override = _bubble_material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.position = at
		node.scale = Vector3.ONE * 0.01
		add_child(node)
		_bubbles.append({"node": node, "born": t, "grow": randf_range(0.3, 0.5), "size": randf_range(0.35, 0.7)})
		return


func _drop_orb() -> void:
	if is_instance_valid(_orb):
		_orb.queue_free()
	_orb = null
	for e in [_toon_spawn_fx, _toon_idle]:
		if is_instance_valid(e):
			e.queue_free()
	_toon_spawn_fx = null
	_toon_idle = null
	_diamond = null
	_toon_up = false


## A flat ring that grows and fades.
func _burst(pos: Vector3, color: Color, radius: float, life := 0.6, height := 0.3) -> void:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.85
	torus.outer_radius = 1.0
	torus.rings = 48
	torus.ring_segments = 4
	ring.mesh = torus
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(color, 0.8)
	ring.material_override = material
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material.render_priority = 10
	ring.position = Vector3(pos.x, Config.ARENA.FloorY + height, pos.z)
	add_child(ring)
	_bursts.append({"node": ring, "born": _now(), "life": life, "radius": radius})


static func _octahedron(r: float) -> ArrayMesh:
	var top := Vector3(0, r * 1.3, 0)
	var bottom := Vector3(0, -r * 1.3, 0)
	var ring := [Vector3(r, 0, 0), Vector3(0, 0, r), Vector3(-r, 0, 0), Vector3(0, 0, -r)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 4:
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % 4]
		for tri in [[top, b, a], [bottom, a, b]]:
			var n: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
			for v in tri:
				st.set_normal(n)
				st.add_vertex(v)
	return st.commit()


static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


# ------------------------------------------------------------------ the Blender orb (USE_TOON)
# res://assets/vfx/orb_* (arena_events_toon/scripts/export_pantheon.py), played by ToonEffect at 3x (the kit's
# diamond is as tall as its stand-in; at 3x it is again about a body tall, ~3.1 studs across -- OrbSize -- from the
# game camera; the champions' 2x left it a small gem). Every piece's origin is the floor under the orb, authored
# facing +X; the diamond's centre sits at OrbHeight (the export puts it there for 3x). Frame numbers are the
# clips' (1-based, 30 fps).

const TOON_SCALE := 3.0
const CLAIM_SCALE := 2.6 # orb_claim_target: the kit's ring round its 0.6-wide stand-in onto a ~3.5-stud body
const T_POP := 14.0 # orb_spawn: the frame it pops (the idle loop starts here)
const T_STREAM_LEN := 3.225 # orb_claim_stream: authored kit units from the orb to the claimer (along +X)
const T_HIT_TIME := 0.15 # seconds the violet hit tint takes to fade
const T_WOBBLE := 8.0 / 30.0 # the hit wobble (build.py: 8 frames)
const CLAIM_GLOW_KEY := "OrbClaim"
const CLAIM_GLOW_TIME := 0.9
const CLAIM_FILL := Color(0.62, 0.42, 1.0)
const CLAIM_EDGE := Color(0.9, 0.82, 1.0)

var _toon_spawn_fx: ToonEffect = null
var _toon_idle: ToonEffect = null
var _diamond: GeometryInstance3D = null
var _toon_up := false # the diamond is showing (popped)
var _toon_live: Array = [] # every orb ToonEffect still playing (clear() drops them)
var _orb_floor := Vector3.ZERO
var _orb_hp_seen := -1.0
var _crack := 0.0
var _hit := 0.0
var _wobble_age := 99.0
var _claim_glows: Dictionary = {} # Combatant -> token
var _streams: Array = [] # orb_claim_stream effects (their motes are kept unstretched, see _toon_step)


func _toon_play(id: String, at: Vector3, aim := Vector3.ZERO, authored_axis := Vector3(1, 0, 0), s := Vector3.ONE * TOON_SCALE) -> ToonEffect:
	var e: ToonEffect
	if aim == Vector3.ZERO:
		e = ToonEffect.spawn(id, self, at, NAN, s)
	else:
		e = ToonEffect.spawn_aimed(id, self, at, aim, authored_axis, s)
	_toon_live.append(e)
	return e


func _toon_spawn(pos: Vector3) -> void:
	_orb_hp_seen = -1.0
	_crack = 0.0
	_hit = 0.0
	_wobble_age = 99.0
	_toon_spawn_fx = _toon_play("orb_spawn", pos)
	_orb_floor = _toon_spawn_fx.global_position
	_toon_spawn_fx.event.connect(_on_spawn_event)


func _on_spawn_event(event_name: String) -> void:
	if event_name == "pop" and not _toon_up:
		_toon_start_idle()


func _toon_start_idle() -> void:
	_toon_up = true
	_toon_idle = _toon_play("orb_idle", _orb_floor)
	_toon_idle.looping = true
	_toon_idle.free_on_finish = false
	_diamond = _toon_idle.find_child("AEV_Orb_Diamond", true, false) as GeometryInstance3D
	_quiet_floor_rings(_toon_idle)
	_apply_diamond()


## The idle orb's double floor ring, toned down (it read as part of the orb and fought cast previews for
## attention) and drawn before every other see-through effect, so ability previews over the centre always
## sit cleanly on top of it.
const FLOOR_RING_FADE := 0.45 # the export's 0.55 opacity -> ~0.3
const FLOOR_RING_PRIORITY := -40 # after the storm overlay (-50), before every effect (0)


func _quiet_floor_rings(e: ToonEffect) -> void:
	for ring_name in ["AEV_Orb_FloorOuter", "AEV_Orb_FloorInner"]:
		var ring := e.find_child(ring_name, true, false) as GeometryInstance3D
		if ring == null:
			continue
		ring.set_instance_shader_parameter("fade", FLOOR_RING_FADE)
		var mesh_instance := ring as MeshInstance3D
		var material: Material = ring.material_override
		if material == null and mesh_instance != null and mesh_instance.mesh != null:
			material = mesh_instance.get_active_material(0)
		if material != null:
			material.render_priority = FLOOR_RING_PRIORITY


func _toon_damaged(hp: float, max_hp: float) -> void:
	_crack = clampf(1.0 - hp / maxf(max_hp, 1.0), 0.0, 1.0)
	if _orb_hp_seen >= 0.0 and hp < _orb_hp_seen:
		_hit = 1.0
		_wobble_age = 0.0
		var at := _orb_floor
		var striker := _striker()
		var aim := Vector3(0, 0, 1) # toward the camera when nobody is near
		if striker != null:
			aim = Geo.flat(striker.global_position - at)
			if aim.length() < 0.1:
				aim = Vector3(0, 0, 1)
		_toon_play("orb_hit", at, aim, Vector3(-1, 0, 0)) # authored on the -X side
	_orb_hp_seen = hp
	_apply_diamond()


## The fighter most likely to have struck the orb: the nearest living one.
func _striker() -> Combatant:
	var client = _client()
	if client == null:
		return null
	var best: Combatant = null
	var best_d := 60.0
	for c in client.world.combatant_list():
		if c.is_dead() or c.get_attr("Objective", false) == true:
			continue
		var d := Geo.flat(c.global_position - _orb_floor).length()
		if d < best_d:
			best_d = d
			best = c
	return best


func _toon_destroyed(pos: Vector3, team: String) -> void:
	var at := _orb_floor if _orb_floor != Vector3.ZERO else pos
	var brk := _toon_play("orb_break", at)
	at = brk.global_position
	_orb_floor = Vector3.ZERO
	var client = _client()
	if team == "" or client == null:
		return
	for c in client.world.combatant_list():
		if c.team != team or c.is_dead() or c.get_attr("Objective", false) == true:
			continue
		var to := Geo.flat(c.global_position - at)
		var d := maxf(to.length(), 1.0)
		var stream := _toon_play("orb_claim_stream", at, to if to.length() > 0.1 else Vector3(1, 0, 0), Vector3(1, 0, 0),
				Vector3(d / T_STREAM_LEN, TOON_SCALE, TOON_SCALE))
		stream.event.connect(_on_stream_event.bind(c))
		_streams.append(stream)


## A stream reached its claimer: the ring and motes ride them, their body glows violet for a moment.
func _on_stream_event(event_name: String, c: Combatant) -> void:
	if event_name != "arrive" or not is_instance_valid(c) or c.is_dead():
		return
	var e := _toon_play("orb_claim_target", c.global_position, Vector3.ZERO, Vector3(1, 0, 0), Vector3.ONE * CLAIM_SCALE)
	e.follow = c
	var fxw = _fxw()
	if fxw == null:
		return
	fxw.flash(c, CLAIM_EDGE)
	var token: int = int(_claim_glows.get(c, 0)) + 1
	_claim_glows[c] = token
	fxw.set_glow(c, CLAIM_GLOW_KEY, CLAIM_FILL, 0.45, CLAIM_EDGE)
	get_tree().create_timer(CLAIM_GLOW_TIME).timeout.connect(_end_claim_glow.bind(c, token))


func _end_claim_glow(c: Combatant, token: int) -> void:
	if _claim_glows.get(c, -1) != token:
		return
	_claim_glows.erase(c)
	var fxw = _fxw()
	if fxw != null and is_instance_valid(c):
		fxw.set_glow(c, CLAIM_GLOW_KEY, null)


## Each frame, after the ToonEffects posed theirs: the stream motes are unstretched, the hit tint fades, the wobble
## rides on the diamond's pose.
func _toon_step(dt: float) -> void:
	_toon_live = _toon_live.filter(func(e): return is_instance_valid(e) and not e.is_queued_for_deletion())
	_streams = _streams.filter(func(e): return is_instance_valid(e) and not e.is_queued_for_deletion())
	for stream in _streams:
		_unstretch(stream)
	if not is_instance_valid(_diamond):
		return
	if _hit > 0.0:
		_hit = maxf(_hit - dt / T_HIT_TIME, 0.0)
		_apply_diamond()
	if _wobble_age < T_WOBBLE:
		_wobble_age += dt
		var f := _wobble_age * 30.0
		var w := exp(-f * 0.45) * sin(f * 2.4) * 0.12
		# build.py: a tip about Blender X and a squash (x, y out, z down) -> Godot (x, z out, y down)
		var b := Basis(Vector3.RIGHT, w) * Basis.from_scale(Vector3(1.0 + w, 1.0 - w, 1.0 + w))
		_diamond.transform = _diamond.transform * Transform3D(b, Vector3.ZERO)


## A stream is stretched along +X to its claimer's distance (x up to ~15x for one across the arena); its motes
## would stretch with it into long slashes, so each is put back to the uniform play scale (its own animated scale
## kept) where it stands.
static func _unstretch(stream: ToonEffect) -> void:
	for mi in stream.find_children("AEV_Orb_Stream*", "MeshInstance3D", true, false):
		var node := mi as Node3D
		var local_scale: float = node.transform.basis.get_scale().x
		if local_scale < 1e-4:
			continue
		var gt: Transform3D = node.global_transform
		var b := gt.basis.orthonormalized() * Basis.from_scale(Vector3.ONE * local_scale * TOON_SCALE)
		node.global_transform = Transform3D(b, gt.origin)


func _apply_diamond() -> void:
	if is_instance_valid(_diamond):
		_diamond.set_instance_shader_parameter("crack", _crack)
		_diamond.set_instance_shader_parameter("hit", _hit)


func _client():
	var ctl = get_parent()
	if ctl == null or not ("client" in ctl) or ctl.client == null:
		return null
	return ctl.client


func _fxw() -> FxWorld:
	var client = _client()
	if client == null or not ("effects" in client) or client.effects == null:
		return null
	return client.effects.fx
