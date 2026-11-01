extends Node3D
## Plays Plutus's Blender-exported toon effects (res://assets/vfx/plutus_*, made by
## myth_gamedev/vfx/plutus_champion_toon/scripts/export_pantheon.py) with Pantheon's camera angle.
## Each effect is authored with Plutus at its origin facing +X; the stand-in Plutus and the enemies
## aren't in the exports (the game draws its own), so the placeholder model stands on its own spot.
##
##   godot --path pantheon res://tests/fx/plutus_toon_preview.tscn
##     keys 1-6 frame one ability, 7-9 / - the on-enemy parts, M the model, 0 all of them; the effects loop.
##   ... -- --shots=<dir> [--frames=4,8,..] [--zoom=0.5]   saves a screenshot per ability frame and quits.

const IDS := ["plutus_staff", "plutus_barrage", "plutus_burrow", "plutus_wall", "plutus_aura", "plutus_petrify",
		## the parts that ride each enemy hit (spawn on the enemy with `follow`)
		"plutus_barrage_target", "plutus_burrow_target", "plutus_aura_target", "plutus_petrify_target"]
## The model is 2.76 tall as authored; Pantheon bodies are 5.5 studs, so everything plays at 2x.
const SCALE := 2.0
const SPACING := 44.0
const SHOT_FRAMES := [4, 8, 14, 22, 32, 44, 60, 80, 100, 120]

var _cam: Camera3D
var _spots: Array[Vector3] = []
var _shot_frames: Array = SHOT_FRAMES
var _shot_zoom := 0.5


func _ready() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.09, 0.09, 0.11)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.55, 0.6)
	env.environment.glow_enabled = true
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.32, 0.33, 0.36)
	ground.material_override = gm
	add_child(ground)
	for i in IDS.size() + 1:
		_spots.append(Vector3((i % 4) * SPACING - 1.5 * SPACING, 0, (i / 4) * SPACING))
	# (the on-enemy parts are authored with the enemy at the origin)
	_cam = Camera3D.new()
	_cam.fov = 40.0
	add_child(_cam)
	var model := ToonEffect.spawn("plutus_model", self, _spots[IDS.size()], 0.0, Vector3.ONE * SCALE)
	model.looping = true
	model.free_on_finish = false

	var shots := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots = a.substr(8)
		elif a.begins_with("--frames="):
			_shot_frames = Array(a.substr(9).split(",")).map(func(x): return int(x))
		elif a.begins_with("--zoom="):
			_shot_zoom = float(a.substr(7))
	if shots != "":
		await _shots(shots)
		get_tree().quit()
		return
	for i in IDS.size():
		_loop(i)
	_frame_on(-1)


func _loop(i: int) -> void:
	var fx := ToonEffect.spawn(IDS[i], self, _spots[i], 0.0, Vector3.ONE * SCALE)
	fx.finished.connect(func() -> void: get_tree().create_timer(0.6).timeout.connect(_loop.bind(i)))


## Pantheon's camera: 62 up, 34 back (Config.CAMERA), here pulled in by `zoom`.
func _frame_on(i: int, zoom: float = 0.5) -> void:
	var focus := Vector3(0, 0, SPACING) if i < 0 else _spots[i] + Vector3(4.0 if i < 6 else 0.0, 0, 0)
	if i < 0:
		zoom = 2.6
	elif i >= 6:
		zoom = 0.22
	_cam.global_position = focus + Vector3(0, 62, 34) * zoom
	_cam.look_at(focus, Vector3.UP)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed:
		var k := (e as InputEventKey).keycode
		if k == KEY_0:
			_frame_on(-1)
		elif k >= KEY_1 and k <= KEY_9:
			_frame_on(k - KEY_1)
		elif k == KEY_MINUS:
			_frame_on(9)
		elif k == KEY_M:
			_frame_on(IDS.size())


func _shots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	for i in IDS.size() + 1:
		_frame_on(i, _shot_zoom)
		var frames: Array = [1] if i == IDS.size() else _shot_frames
		for f in frames:
			var fx: ToonEffect = null
			if i < IDS.size():
				fx = ToonEffect.new()
				fx.effect_id = IDS[i]
				fx.start_frame = float(f)
				fx.speed = 0.0
				fx.scale = Vector3.ONE * SCALE
				add_child(fx)
				fx.global_position = _spots[i]
			for n in 3:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			var name := "model" if i == IDS.size() else "%s_f%03d" % [IDS[i], f]
			get_viewport().get_texture().get_image().save_png(dir.path_join(name + ".png"))
			if fx:
				fx.free()
