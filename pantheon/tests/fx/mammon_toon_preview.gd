extends Node3D
## Plays Mammon's Blender-exported toon effects (res://assets/vfx/mammon_*, made by
## myth_gamedev/vfx/mammon_champion_toon/scripts/export_pantheon.py) put back together into the Blender kit's
## six stations: every piece at its spot and on its frame of the station's 150-frame timeline, so a frame here
## is the same moment as on the kit's contact sheets (vfx/MammonToon/sheets/). The carried pieces (the gamble
## flask, the oil glob) are moved along the kit's lobs; the Tithe coat walks with the kit's enemy. The stand-in
## enemies aren't exported (the game draws its own); the placeholder Mammon stands at each station's origin.
##
##   godot --path pantheon res://tests/fx/mammon_toon_preview.tscn
##     keys 1-6 frame one station, 0 all of them; the timeline loops.
##   ... -- --shots=<dir> [--stations=Rend,Pyre] [--persp]
##     saves sheet_<station>.png per station: the sheet's 12 frames, at the sheet's framing (orthographic, the
##     kit camera's 50 degree pitch; --persp: Pantheon's game camera instead), and quits.

## The kit is authored at Myth scale (Mammon ~2.5 tall); Pantheon bodies are 5.5 studs: everything at 2x.
const SCALE := 2.0
const GX := 22.0
const GY := 20.0
const ORDER := ["Rend", "Gamble", "Rush", "Hoard", "Tithe", "Pyre"]
const ORIGINS := {"Rend": Vector2(0, 0), "Gamble": Vector2(GX, 0), "Rush": Vector2(2 * GX, 0),
		"Hoard": Vector2(0, -GY), "Tithe": Vector2(GX, -GY), "Pyre": Vector2(2 * GX, -GY)}
## Per station: [effect id, its origin (kit units from the station origin), the station frame its clip frame
## 1 is on] -- the "at" and window f0 of each piece in export_pantheon.py.
const PIECES := {
	"Rend": [["mammon_rend_swing0", Vector2(1.5, 0), 7], ["mammon_rend_swing1", Vector2(2.7, 0), 22],
			["mammon_rend_swing0", Vector2(3.7, 0), 37], ["mammon_rend_target", Vector2(5.4, 0.7), 8]],
	"Gamble": [["mammon_gamble_throw_explosion", "lob0", 26], ["mammon_gamble_explosion", Vector2(7.0, 3.0), 36],
			["mammon_gamble_explosion_target", Vector2(7.4, 3.3), 37],
			["mammon_gamble_throw_poison", "lob1", 72], ["mammon_gamble_poison", Vector2(8.0, -1.4), 82],
			["mammon_gamble_poison_target", Vector2(8.4, -1.1), 83],
			["mammon_gamble_throw_slow", "lob2", 118], ["mammon_gamble_slow", Vector2(6.2, -4.6), 128],
			["mammon_gamble_slow_target", Vector2(6.6, -4.3), 129]],
	"Rush": [["mammon_rush", Vector2(0, 0), 11]],
	"Hoard": [["mammon_hoard", Vector2(0, 0), 6], ["mammon_hoard_burst", Vector2(0, 0), 77],
			["mammon_hoard_target", Vector2(2.3, -0.6), 78], ["mammon_hoard_tink", Vector2(0.871, -0.227), 35]],
	"Tithe": [["mammon_tithe_throw", Vector2(0, 0), 5], ["mammon_tithe_throw", "glob", 5],
			["mammon_tithe_pool", Vector2(6.0, 0), 18], ["mammon_tithe_target", "walk", 56]],
	"Pyre": [["mammon_pyre_cast", Vector2(0, 0), 3], ["mammon_pyre", Vector2(0, 0), 11],
			["mammon_pyre_target", Vector2(1.2, -3.6), 16], ["mammon_pyre_ignite_target", Vector2(3.6, 1.8), 17],
			["mammon_pyre_puddlefire", Vector2(4.2, 2.2), 18]],
}
## render_sheets.py's SHOTS: look-at offset (kit x, y, z), ortho scale, frames.
const SHOTS := {
	"Rend": [Vector3(3.2, 0, 1.0), 11.0, [5, 7, 9, 10, 12, 16, 21, 24, 25, 27, 40, 48]],
	"Gamble": [Vector3(3.8, -0.6, 1.4), 17.0, [9, 14, 20, 24, 28, 34, 44, 58, 70, 76, 110, 130]],
	"Rush": [Vector3(4.2, -1.6, 1.0), 13.0, [11, 13, 14, 16, 18, 22, 30, 58, 60, 62, 66, 80]],
	"Hoard": [Vector3(0.2, 0.2, 1.2), 11.0, [6, 10, 13, 17, 26, 36, 60, 74, 78, 80, 84, 96]],
	"Tithe": [Vector3(3.4, 2.0, 0.8), 15.0, [8, 13, 18, 20, 23, 40, 58, 62, 80, 100, 125, 145]],
	"Pyre": [Vector3(1.2, 0, 1.0), 14.0, [6, 11, 13, 15, 17, 20, 24, 30, 50, 70, 100, 140]],
}
## Toward the kit camera (Blender (0, -cos 50, sin 50)) in Godot axes.
const TOWARD_CAM := Vector3(0, 0.7660444, 0.6427876)
const FPS := 30.0
const TILE := Vector2i(480, 270)

var _cam: Camera3D
var _live: Array = []
var _frame := 1.0
var _only: Array = ORDER


## Kit point (x, y, z) at station `st` -> Godot world.
static func _kit(st: String, p: Vector3) -> Vector3:
	var o: Vector2 = ORIGINS[st]
	return Vector3(o.x + p.x, p.z, -(o.y + p.y)) * SCALE


static func _lob(p0: Vector3, p1: Vector3, h: float, u: float) -> Vector3:
	var p := p0.lerp(p1, u)
	p.z += h * 4.0 * u * (1.0 - u)
	return p


## Where a carried / walking piece's origin is (kit units, station-relative) on station frame f.
static func _moving(kind: String, f: float) -> Vector3:
	if kind.begins_with("lob"):
		var k := int(kind.substr(3))
		var t: float = [6, 52, 98][k]
		var tgt: Vector2 = [Vector2(7.0, 3.0), Vector2(8.0, -1.4), Vector2(6.2, -4.6)][k]
		var home := Vector3((k - 1) * 0.78, 0, 3.45 - 0.3) + Vector3(0, -0.6427876, 0.7660444) * 0.12
		return _lob(home, Vector3(tgt.x, tgt.y, 0.3), 2.2, clampf((f - (t + 20)) / 11.0, 0.0, 1.0))
	if kind == "glob":
		return _lob(Vector3(0.7, -0.9, 1.7), Vector3(6.0, 0, 0), 3.0, clampf((f - 6.0) / 13.0, 0.0, 1.0))
	# the Tithe enemy walking down through the puddle (0.1 a frame, 0.08 once oiled from frame 57)
	var y := 6.0 - 0.1 * (minf(f, 57.0) - 20.0) - 0.08 * maxf(f - 57.0, 0.0)
	return Vector3(6.3, y, 0)


func _ready() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.03, 0.027, 0.022)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.55, 0.6)
	env.environment.glow_enabled = true
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(600, 600)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.08, 0.07, 0.06)
	ground.material_override = gm
	ground.position = Vector3(GX * SCALE, -0.01, GY * SCALE * 0.5)
	add_child(ground)
	for st in ORDER:
		var model := ToonEffect.spawn("mammon_model", self, _kit(st, Vector3.ZERO), 0.0, Vector3.ONE * SCALE)
		model.looping = true
		model.free_on_finish = false
	_cam = Camera3D.new()
	add_child(_cam)

	var shots := ""
	var persp := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots = a.substr(8)
		elif a.begins_with("--stations="):
			_only = Array(a.substr(11).split(","))
		elif a == "--persp":
			persp = true
	if shots != "":
		await _shots(shots, persp)
		get_tree().quit()
		return
	_frame_on("")


func _process(delta: float) -> void:
	if not OS.get_cmdline_user_args().is_empty():
		return
	_frame += delta * FPS
	if _frame > 150.0:
		_frame = 1.0
	_pose(_frame)


## Every piece of every station posed on station frame f (frozen there).
func _pose(f: float) -> void:
	for e in _live:
		if is_instance_valid(e):
			e.free()
	_live.clear()
	for st in _only:
		for entry in PIECES[st]:
			var id: String = entry[0]
			var clip: float = f - float(entry[2]) + 1.0
			var frames := float(ToonEffect._load_effect(id)["meta"].get("frames", 1))
			if clip < 1.0 or clip > frames:
				continue
			var fx := ToonEffect.new()
			fx.effect_id = id
			fx.start_frame = clip
			fx.speed = 0.0
			fx.free_on_finish = false
			fx.scale = Vector3.ONE * SCALE
			add_child(fx)
			var at = entry[1]
			fx.global_position = _kit(st, _moving(at, f) if at is String else Vector3(at.x, at.y, 0))
			if id == "mammon_tithe_throw":
				fx.isolate(func(n: String): return n.contains("Fling") == (at is Vector2))
			_live.append(fx)


func _frame_on(st: String, persp := true) -> void:
	if st == "":
		_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		_cam.fov = 40.0
		var mid := _kit("Rend", Vector3(GX + 4, -GY * 0.5, 0))
		_cam.global_position = mid + Vector3(0, 62, 34) * 2.0
		_cam.look_at(mid, Vector3.UP)
		return
	var shot: Array = SHOTS[st]
	var focus := _kit(st, shot[0])
	if persp:
		# Pantheon's game camera (Config.CAMERA 62 up, 34 back), pulled in to the sheet's width
		_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		_cam.fov = 40.0
		_cam.global_position = focus + Vector3(0, 62, 34).normalized() * float(shot[1]) * SCALE * 1.55
	else:
		_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		_cam.keep_aspect = Camera3D.KEEP_WIDTH
		_cam.size = float(shot[1]) * SCALE
		_cam.far = 1000.0
		_cam.global_position = focus + TOWARD_CAM * 240.0
	_cam.look_at(focus, Vector3.UP)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed:
		var k := (e as InputEventKey).keycode
		if k == KEY_0:
			_frame_on("")
		elif k >= KEY_1 and k <= KEY_6:
			_frame_on(ORDER[k - KEY_1])


## One contact sheet per station: 4 x 3 tiles of the sheet's frames.
func _shots(dir: String, persp: bool) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	get_window().size = TILE * 2
	for st in _only:
		_frame_on(st, persp)
		var frames: Array = SHOTS[st][2]
		var sheet := Image.create(TILE.x * 4, TILE.y * 3, false, Image.FORMAT_RGB8)
		for i in frames.size():
			_pose(float(frames[i]))
			for n in 3:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			img.resize(TILE.x, TILE.y)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, TILE), Vector2i((i % 4) * TILE.x, (i / 4) * TILE.y))
		sheet.save_png(dir.path_join("sheet_%s%s.png" % [st.to_lower(), "_persp" if persp else ""]))
