class_name FxEmitter
extends Node3D
## A Roblox ParticleEmitter stand-in. Parent it to an FxPart (it emits from the part's volume or surface,
## sized by part.size) or to an attachment / plain Node3D (it emits from that point). Properties keep their
## Roblox names in `props`; set them at creation (FxWorld.emitter(parent, {...})) or later with set_prop.
##
##   Texture "rbxassetid://..."       Color Color | FxLib.cseq(...)       Size / Transparency / Squash: number | FxLib.seq(...)
##   Lifetime / Speed / Rotation / RotSpeed: number | FxLib.nr(a, b)     Rate (per second)  Enabled
##   SpreadAngle Vector2 (degrees)    Acceleration Vector3 (world)        Drag (speed halves every 1/Drag s)
##   EmissionDirection "Top" "Bottom" "Front" "Back" "Left" "Right"       Shape "Box" "Sphere" "Cylinder" "Disc"
##   ShapeStyle "Volume" "Surface"    ShapeInOut "Outward" "Inward" "InAndOut"
##   Orientation "FacingCamera" "FacingCameraWorldUp" "VelocityParallel" "VelocityPerpendicular"
##   LightEmission (>= 0.5 draws additively) Brightness  ZOffset  LockedToPart  TimeScale  VelocityInheritance
##   FlipbookLayout "None" "Grid2x2" "Grid4x4" "Grid8x8"  FlipbookMode "Loop" "OneShot" "PingPong" "Random"
##   FlipbookFramerate  FlipbookStartRandom
## Size is the sprite's half-width (a particle is 2*Size studs across), as in Roblox.
## A VelocityParallel particle lays its texture's width along its velocity; a negative Squash stretches it.

const DEFAULTS := {
	"Texture": "", "Color": Color.WHITE, "Size": 1.0, "Transparency": 0.0, "Squash": 0.0,
	"Lifetime": Vector2(5, 10), "Speed": Vector2(5, 5), "Rotation": Vector2.ZERO, "RotSpeed": Vector2.ZERO,
	"Rate": 20.0, "Enabled": true, "SpreadAngle": Vector2.ZERO, "Acceleration": Vector3.ZERO, "Drag": 0.0,
	"EmissionDirection": "Top", "Shape": "Box", "ShapeStyle": "Volume", "ShapeInOut": "Outward",
	"Orientation": "FacingCamera", "LightEmission": 0.0, "LightInfluence": 1.0, "Brightness": 1.0, "ZOffset": 0.0,
	"LockedToPart": false, "TimeScale": 1.0, "VelocityInheritance": 0.0,
	"FlipbookLayout": "None", "FlipbookMode": "Loop", "FlipbookFramerate": Vector2(1, 1), "FlipbookStartRandom": false,
}
const DIRECTIONS := {
	"Top": Vector3.UP, "Bottom": Vector3.DOWN, "Front": Vector3.FORWARD, "Back": Vector3.BACK,
	"Left": Vector3.LEFT, "Right": Vector3.RIGHT,
}
const GRIDS := {"None": 1, "Grid2x2": 2, "Grid4x4": 4, "Grid8x8": 8}

static var _shaders: Dictionary = {}

var props: Dictionary = {}
var _particles: Array = [] # {P (world or local), V, Age, Life, Rot, Spin, Frame0}
var _accum := 0.0
var _multimesh: MultiMesh
var _instance: MultiMeshInstance3D
var _material: ShaderMaterial
var _last_origin = null


func _init(initial := {}) -> void:
	props = DEFAULTS.duplicate()
	for key in initial:
		props[key] = initial[key]
	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2) # Size is the half-width
	_multimesh.mesh = quad
	_instance = MultiMeshInstance3D.new()
	_instance.multimesh = _multimesh
	_instance.top_level = true
	_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_instance)
	_refresh_material()


func set_prop(key: String, value) -> void:
	props[key] = value
	if key in ["Texture", "LightEmission", "FlipbookLayout"]:
		_refresh_material()


var enabled: bool:
	get:
		return props.Enabled
	set(value):
		props.Enabled = value

var rate: float:
	get:
		return props.Rate
	set(value):
		props.Rate = value


func _refresh_material() -> void:
	var additive: bool = float(props.LightEmission) >= 0.5
	var key := "add" if additive else "mix"
	if not _shaders.has(key):
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, %s;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float grid = 1.0;
uniform bool has_tex = false;
varying float frame;
varying float bright;
void vertex() {
	frame = INSTANCE_CUSTOM.x;
	bright = INSTANCE_CUSTOM.y;
}
void fragment() {
	vec4 t = vec4(1.0);
	if (has_tex) {
		vec2 cell = vec2(mod(frame, grid), floor(frame / grid));
		t = texture(tex, (cell + UV) / grid);
	} else {
		float r = length(UV - vec2(0.5)) * 2.0;
		t = vec4(1.0, 1.0, 1.0, clamp(1.0 - r, 0.0, 1.0));
	}
	ALBEDO = t.rgb * COLOR.rgb * bright;
	ALPHA = t.a * COLOR.a;
}
""" % ("blend_add" if additive else "blend_mix")
		_shaders[key] = shader
	_material = ShaderMaterial.new()
	_material.shader = _shaders[key]
	var tex := FxLib.texture(props.Texture) if str(props.Texture) != "" else null
	_material.set_shader_parameter("has_tex", tex != null)
	if tex:
		_material.set_shader_parameter("tex", tex)
	_material.set_shader_parameter("grid", float(GRIDS.get(props.FlipbookLayout, 1)))
	_instance.material_override = _material


# ------------------------------------------------------------------ emission

func _frame() -> Transform3D:
	return global_transform


func _part():
	var p = get_parent()
	return p if p is FxPart else null


## Spawns `count` particles now.
func emit(count: int) -> void:
	if not is_inside_tree():
		return
	for i in range(count):
		_spawn_one()


func clear() -> void:
	_particles.clear()


func _random_in_box(half: Vector3) -> Vector3:
	return Vector3(randf_range(-half.x, half.x), randf_range(-half.y, half.y), randf_range(-half.z, half.z))


func _spawn_one() -> void:
	var frame := _frame()
	var part = _part()
	var half: Vector3 = (part.size / 2.0) if part != null else Vector3.ZERO
	var shape: String = props.Shape
	var surface: bool = props.ShapeStyle == "Surface"
	var local_pos := Vector3.ZERO
	var local_dir: Vector3 = DIRECTIONS.get(props.EmissionDirection, Vector3.UP)
	if part != null:
		match shape:
			"Sphere":
				var normal := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized()
				var r: float = 1.0 if surface else pow(randf(), 1.0 / 3.0)
				local_pos = normal * half * r
				local_dir = normal
			"Cylinder":
				var a := randf() * TAU
				var r2: float = 1.0 if surface else sqrt(randf())
				local_pos = Vector3(cos(a) * half.x * r2, randf_range(-half.y, half.y), sin(a) * half.z * r2)
				local_dir = Vector3(cos(a), 0, sin(a)) if surface else local_dir
			"Disc":
				var a2 := randf() * TAU
				var r3: float = 1.0 if surface else sqrt(randf())
				local_pos = Vector3(cos(a2) * half.x * r3, 0, sin(a2) * half.z * r3)
			_:
				if surface:
					var axis := randi() % 3
					var p := _random_in_box(half)
					p[axis] = half[axis] * (1.0 if randf() < 0.5 else -1.0)
					local_pos = p
				else:
					local_pos = _random_in_box(half)
		match props.ShapeInOut:
			"Inward":
				local_dir = -local_dir
			"InAndOut":
				if randf() < 0.5:
					local_dir = -local_dir
	# spread: random rotation about the emission direction's two perpendicular axes
	var spread: Vector2 = props.SpreadAngle
	if spread.x != 0.0 or spread.y != 0.0:
		var ax := deg_to_rad(randf_range(-spread.x, spread.x))
		var az := deg_to_rad(randf_range(-spread.y, spread.y))
		var ref := Vector3.RIGHT if absf(local_dir.dot(Vector3.RIGHT)) < 0.9 else Vector3.BACK
		var u := local_dir.cross(ref).normalized()
		var w := local_dir.cross(u).normalized()
		local_dir = (Basis(u, ax) * Basis(w, az) * local_dir).normalized()
	var speed := FxLib.rand_range(props.Speed)
	var locked: bool = props.LockedToPart
	var position := local_pos if locked else frame * local_pos
	var velocity := (local_dir if locked else frame.basis.orthonormalized() * local_dir) * speed
	var grid: int = GRIDS.get(props.FlipbookLayout, 1)
	var frame0 := 0
	if grid > 1 and (props.FlipbookStartRandom or props.FlipbookMode == "Random"):
		frame0 = randi() % (grid * grid)
	_particles.append({
		"P": position, "V": velocity, "Age": 0.0, "Life": maxf(FxLib.rand_range(props.Lifetime), 0.01),
		"Rot": deg_to_rad(FxLib.rand_range(props.Rotation)), "Spin": deg_to_rad(FxLib.rand_range(props.RotSpeed)),
		"Frame0": frame0, "Fps": FxLib.rand_range(props.FlipbookFramerate),
	})


# ------------------------------------------------------------------ simulation and drawing

func _process(dt: float) -> void:
	if not is_inside_tree():
		return
	dt *= float(props.TimeScale)
	if props.Enabled and float(props.Rate) > 0.0:
		_accum += dt * float(props.Rate)
		var n := int(_accum)
		_accum -= n
		for i in range(mini(n, 200)):
			_spawn_one()
	var drag: float = props.Drag
	var accel: Vector3 = props.Acceleration
	var keep := []
	for p in _particles:
		p.Age += dt
		if p.Age >= p.Life:
			continue
		if drag > 0.0:
			p.V *= pow(0.5, drag * dt)
		p.V += accel * dt
		p.P += p.V * dt
		p.Rot += p.Spin * dt
		keep.append(p)
	_particles = keep
	_draw_particles()


func _draw_particles() -> void:
	var count := _particles.size()
	if _multimesh.instance_count < count:
		_multimesh.instance_count = maxi(count, _multimesh.instance_count * 2)
	_multimesh.visible_instance_count = count
	if count == 0:
		return
	var camera := get_viewport().get_camera_3d()
	var cam_pos: Vector3 = camera.global_position if camera else Vector3.UP * 100.0
	var cam_basis: Basis = camera.global_transform.basis if camera else Basis()
	var frame := _frame()
	var locked: bool = props.LockedToPart
	var orientation: String = props.Orientation
	var grid: int = GRIDS.get(props.FlipbookLayout, 1)
	var frames := grid * grid
	var bright: float = props.Brightness
	var zoffset: float = props.ZOffset
	for i in range(count):
		var p: Dictionary = _particles[i]
		var t: float = p.Age / p.Life
		var world_pos: Vector3 = frame * p.P if locked else p.P
		var world_vel: Vector3 = frame.basis * p.V if locked else p.V
		var s := maxf(FxLib.sample(props.Size, t), 0.0)
		var squash := FxLib.sample(props.Squash, t)
		var sx := s * pow(2.0, -squash)
		var sy := s * pow(2.0, squash)
		var to_cam := (cam_pos - world_pos).normalized()
		var basis: Basis
		match orientation:
			"VelocityParallel":
				var along := world_vel.normalized() if world_vel.length() > 1e-4 else cam_basis.x
				var up := to_cam.cross(along).normalized()
				if up.length() < 1e-3:
					up = cam_basis.y
				var normal := along.cross(up).normalized()
				basis = Basis(along * sx, up * sy, normal)
			"VelocityPerpendicular":
				var n2 := world_vel.normalized() if world_vel.length() > 1e-4 else Vector3.UP
				var ref := Vector3.UP if absf(n2.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
				var x2 := ref.cross(n2).normalized()
				var y2 := n2.cross(x2).normalized()
				var r := Basis(n2, p.Rot)
				basis = Basis(r * x2 * sx, r * y2 * sy, n2)
			"FacingCameraWorldUp":
				var right := Vector3.UP.cross(to_cam).normalized()
				basis = Basis(right * sx, Vector3.UP * sy, to_cam)
			_:
				var r2 := Basis(to_cam, p.Rot)
				basis = Basis(r2 * cam_basis.x * sx, r2 * cam_basis.y * sy, to_cam)
		var origin := world_pos + to_cam * zoffset
		_multimesh.set_instance_transform(i, Transform3D(basis, origin))
		# colours are authored in sRGB (as Roblox's); the shader works in linear, as materials do
		var color := FxLib.sample_color(props.Color, t).srgb_to_linear()
		color.a = 1.0 - clampf(FxLib.sample(props.Transparency, t), 0.0, 1.0)
		_multimesh.set_instance_color(i, color)
		var f := 0.0
		if frames > 1:
			match props.FlipbookMode:
				"OneShot":
					f = float(mini(int(t * frames), frames - 1))
				"PingPong":
					var k := int(p.Age * p.Fps) % (frames * 2 - 2 if frames > 1 else 1)
					f = float(k if k < frames else frames * 2 - 2 - k)
				_:
					f = float((p.Frame0 + int(p.Age * p.Fps)) % frames)
		_multimesh.set_instance_custom_data(i, Color(f, bright, 0, 0))
