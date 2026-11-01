extends Node3D
## Plays the centre orb's Blender-exported toon effects (res://assets/vfx/orb_*, made by
## myth_gamedev/vfx/arena_events_toon/scripts/export_pantheon.py) put back together into the kit's "Orb" station:
## every piece on its frame of the station's 150-frame timeline, the diamond's hit/crack set as the build keys
## them, so a frame here is the same moment as on vfx/arena_events_toon/render/sheet_Orb.png. The stand-in
## striker is a grey capsule (the game's bodies aren't exported).
##
##   godot --path pantheon res://tests/fx/orb_toon_preview.tscn             the timeline loops
##   ... -- --shots=<dir> [--persp]   saves sheet_orb.png (the sheet's 12 frames and framing; --persp: Pantheon's
##                                    game camera instead) and quits.

const SCALE := 3.0 # ArenaEventFx.TOON_SCALE (the claim ring: CLAIM_SCALE)
const HITS := [60, 72, 84]
const POP := 14
const BREAK := 100
const HITTER := Vector3(-3.2, 0.4, 0.0) # kit units
## [effect id, station frame its clip frame 1 is on, at the striker]
const PIECES := [["orb_spawn", 1, false], ["orb_idle", POP, false], ["orb_hit", HITS[0] - 1, false],
		["orb_hit", HITS[1] - 1, false], ["orb_hit", HITS[2] - 1, false], ["orb_break", BREAK - 1, false],
		["orb_claim_stream", BREAK, false], ["orb_claim_target", BREAK + 11, true]]
## render_sheets.py's Orb shot: look-at (kit x, y, z), ortho scale, frames.
const LOOK := Vector3(-1.2, 0.2, 1.0)
const ORTHO := 7.5
const FRAMES := [3, 9, 14, 16, 30, 50, 60, 72, 86, 100, 104, 114]
const TOWARD_CAM := Vector3(0, 0.7660444, 0.6427876)
const FPS := 30.0
const TILE := Vector2i(480, 270)

var _cam: Camera3D
var _live: Array = []
var _frame := 1.0


static func _kit(p: Vector3) -> Vector3:
	return Vector3(p.x, p.z, -p.y) * SCALE


func _ready() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.03, 0.027, 0.022)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.55, 0.6)
	# Pantheon's glow (world.gd)
	env.environment.glow_enabled = true
	env.environment.glow_intensity = 0.3
	env.environment.glow_strength = 1.0
	env.environment.glow_bloom = 0.0
	env.environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.environment.glow_hdr_threshold = 0.9
	for level in 7:
		env.environment.set_glow_level(level, [0.0, 1.0, 0.7, 0.35, 0.0, 0.0, 0.0][level])
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.28, 0.26)
	ground.material_override = gm
	ground.position = Vector3(0, -0.01, 0)
	add_child(ground)
	var guy := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.3 * SCALE
	cap.height = 1.8 * SCALE
	guy.mesh = cap
	var cm := StandardMaterial3D.new()
	cm.albedo_color = Color(0.3, 0.36, 0.46)
	guy.material_override = cm
	guy.position = _kit(HITTER) + Vector3(0, 0.9 * SCALE, 0)
	add_child(guy)
	_cam = Camera3D.new()
	add_child(_cam)
	var shots := ""
	var persp := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots = a.substr(8)
		elif a == "--persp":
			persp = true
	_frame_on(persp)
	if shots != "":
		await _shots(shots, persp)
		get_tree().quit()


func _process(delta: float) -> void:
	if not OS.get_cmdline_user_args().is_empty():
		return
	_frame += delta * FPS
	if _frame > 150.0:
		_frame = 1.0
	_pose(_frame)


## The diamond's build keys: hit 1 on each strike falling to 0 over 4 frames; crack 0.3 a strike.
static func _hit_crack(f: float) -> Vector2:
	var hit := 0.0
	var crack := 0.0
	for k in HITS.size():
		var h: float = HITS[k]
		if f >= h:
			crack = 0.3 * k + 0.3
			if f < h + 4.0:
				hit = 1.0 - (f - h) / 4.0
		elif f >= h - 1.0:
			crack = 0.3 * k + 0.3 * (f - (h - 1.0))
	return Vector2(hit, crack)


func _pose(f: float) -> void:
	for e in _live:
		if is_instance_valid(e):
			e.free()
	_live.clear()
	for entry in PIECES:
		var id: String = entry[0]
		var clip: float = f - float(entry[1]) + 1.0
		var frames := float(ToonEffect._load_effect(id)["meta"].get("frames", 1))
		if clip < 1.0 or clip > frames or (id == "orb_idle" and f > BREAK):
			continue
		var fx := ToonEffect.new()
		fx.effect_id = id
		fx.start_frame = clip
		fx.speed = 0.0
		fx.free_on_finish = false
		var at := _kit(HITTER) if entry[2] else Vector3.ZERO
		if id == "orb_claim_stream":
			var to := _kit(HITTER)
			fx.rotation.y = atan2(-to.x, -to.z) - atan2(-1.0, 0.0)
			fx.scale = Vector3(to.length() / 3.225, SCALE, SCALE)
			fx.fix_billboards = true
		else:
			fx.scale = Vector3.ONE * (ArenaEventFx.CLAIM_SCALE if entry[2] else SCALE)
		add_child(fx)
		fx.global_position = at
		if id == "orb_idle":
			var hc := _hit_crack(f)
			var d := fx.find_child("AEV_Orb_Diamond", true, false) as GeometryInstance3D
			d.set_instance_shader_parameter("hit", hc.x)
			d.set_instance_shader_parameter("crack", hc.y)
		_live.append(fx)


func _frame_on(persp: bool) -> void:
	var focus := _kit(LOOK)
	if persp:
		_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		_cam.fov = 40.0
		_cam.global_position = focus + Vector3(0, 62, 34).normalized() * ORTHO * SCALE * 1.55
	else:
		_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		_cam.keep_aspect = Camera3D.KEEP_WIDTH
		_cam.size = ORTHO * SCALE
		_cam.far = 1000.0
		_cam.global_position = focus + TOWARD_CAM * 240.0
	_cam.look_at(focus, Vector3.UP)


func _shots(dir: String, persp: bool) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	get_window().size = TILE * 2
	var sheet := Image.create(TILE.x * 4, TILE.y * 3, false, Image.FORMAT_RGB8)
	for i in FRAMES.size():
		_pose(float(FRAMES[i]))
		for n in 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		img.resize(TILE.x, TILE.y)
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, TILE), Vector2i((i % 4) * TILE.x, (i / 4) * TILE.y))
	sheet.save_png(dir.path_join("sheet_orb%s.png" % ("_persp" if persp else "")))
