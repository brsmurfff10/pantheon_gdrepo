class_name FxTrail
extends Node3D
## A Roblox Trail stand-in: a ribbon left behind by two attachments as they move. Each frame records the
## pair; segments live `Lifetime` seconds. Colour, Transparency and WidthScale are sequences over a
## segment's age (0 newest .. 1 oldest). The texture runs from the newest end (u = 0) to the oldest.
##   props: Attachment0, Attachment1 (Node3D), Lifetime, Color, Transparency, WidthScale, Texture,
##          LightEmission, Brightness, FaceCamera, MinLength, Enabled

const DEFAULTS := {
	"Lifetime": 2.0, "Color": Color.WHITE, "Transparency": 0.5, "WidthScale": 1.0, "Texture": "",
	"LightEmission": 0.0, "Brightness": 1.0, "FaceCamera": false, "MinLength": 0.1, "Enabled": true,
}

var props: Dictionary = {}
var _points: Array = [] # [{A, B, At}]
var _mesh: ImmediateMesh
var _node: MeshInstance3D
var _material: ShaderMaterial

static var _shaders: Dictionary = {}


func _init(initial := {}) -> void:
	props = DEFAULTS.duplicate()
	for key in initial:
		props[key] = initial[key]
	_mesh = ImmediateMesh.new()
	_node = MeshInstance3D.new()
	_node.mesh = _mesh
	_node.top_level = true
	_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_node)
	_material = ShaderMaterial.new()
	_material.shader = ribbon_shader(float(props.LightEmission) >= 0.5)
	var tex := FxLib.texture(props.Texture) if str(props.Texture) != "" else null
	_material.set_shader_parameter("has_tex", tex != null)
	if tex:
		_material.set_shader_parameter("tex", tex)
	_material.set_shader_parameter("bright", float(props.Brightness))


var enabled: bool:
	get:
		return props.Enabled
	set(value):
		props.Enabled = value


static func ribbon_shader(additive: bool) -> Shader:
	var key := "add" if additive else "mix"
	if _shaders.has(key):
		return _shaders[key]
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, %s;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_tex = false;
uniform float bright = 1.0;
uniform float scroll = 0.0;
void fragment() {
	vec4 t = has_tex ? texture(tex, UV + vec2(scroll, 0.0)) : vec4(1.0, 1.0, 1.0, 1.0 - abs(UV.y - 0.5) * 2.0);
	ALBEDO = t.rgb * COLOR.rgb * bright;
	ALPHA = t.a * COLOR.a;
}
""" % ("blend_add" if additive else "blend_mix")
	_shaders[key] = shader
	return shader


func clear() -> void:
	_points.clear()


func _process(_dt: float) -> void:
	var a0 = props.get("Attachment0")
	var a1 = props.get("Attachment1")
	var now := Sched.clock()
	var life: float = maxf(props.Lifetime, 0.01)
	if props.Enabled and a0 is Node3D and a1 is Node3D and is_instance_valid(a0) and is_instance_valid(a1) and a0.is_inside_tree():
		var a: Vector3 = a0.global_position
		var b: Vector3 = a1.global_position
		var last = _points.back() if not _points.is_empty() else null
		if last == null or ((a + b) / 2.0).distance_to((last.A + last.B) / 2.0) >= float(props.MinLength) * 0.5:
			_points.append({"A": a, "B": b, "At": now})
		else:
			last.A = a
			last.B = b
	_points = _points.filter(func(p): return now - p.At < life)
	_mesh.clear_surfaces()
	if _points.size() < 2:
		return
	var camera := get_viewport().get_camera_3d()
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, _material)
	var n := _points.size()
	for i in range(n - 1, -1, -1):
		var p: Dictionary = _points[i]
		var age: float = (now - p.At) / life
		var centre: Vector3 = (p.A + p.B) / 2.0
		var half: Vector3 = (p.B - p.A) / 2.0 * FxLib.sample(props.WidthScale, age)
		if props.FaceCamera and camera:
			var along: Vector3 = (_points[mini(i + 1, n - 1)].A + _points[mini(i + 1, n - 1)].B) / 2.0 - centre
			if along.length() < 1e-4 and i > 0:
				along = centre - (_points[i - 1].A + _points[i - 1].B) / 2.0
			var side := along.cross(camera.global_position - centre).normalized()
			if side.length() > 0.0:
				half = side * half.length()
		var color := FxLib.sample_color(props.Color, age).srgb_to_linear() # authored in sRGB
		color.a = 1.0 - clampf(FxLib.sample(props.Transparency, age), 0.0, 1.0)
		_mesh.surface_set_color(color)
		_mesh.surface_set_uv(Vector2(age, 0.0))
		_mesh.surface_add_vertex(centre - half)
		_mesh.surface_set_color(color)
		_mesh.surface_set_uv(Vector2(age, 1.0))
		_mesh.surface_add_vertex(centre + half)
	_mesh.surface_end()
