class_name FxBeam
extends Node3D
## A Roblox Beam stand-in: a textured ribbon between two attachments, redrawn every frame.
##   props: Attachment0, Attachment1 (Node3D), Width0, Width1, Color, Transparency (sequences along the
##          beam, 0 at Attachment0), Texture, TextureMode "Stretch" | "Wrap" | "Static", TextureLength,
##          TextureSpeed, FaceCamera, Segments, CurveSize0, CurveSize1, LightEmission, Brightness, Enabled
## CurveSize bends the beam along its attachments' X axes (Roblox's Bezier), so arcs come out as in Roblox.

const DEFAULTS := {
	"Width0": 1.0, "Width1": 1.0, "Color": Color.WHITE, "Transparency": 0.5, "Texture": "",
	"TextureMode": "Stretch", "TextureLength": 1.0, "TextureSpeed": 1.0, "FaceCamera": false, "Segments": 10,
	"CurveSize0": 0.0, "CurveSize1": 0.0, "LightEmission": 0.0, "Brightness": 1.0, "Enabled": true,
}

var props: Dictionary = {}
var _mesh: ImmediateMesh
var _node: MeshInstance3D
var _material: ShaderMaterial
var _scroll := 0.0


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
	_material.shader = FxTrail.ribbon_shader(float(props.LightEmission) >= 0.5)
	var tex := FxLib.texture(props.Texture) if str(props.Texture) != "" else null
	_material.set_shader_parameter("has_tex", tex != null)
	if tex:
		_material.set_shader_parameter("tex", tex)
	_material.set_shader_parameter("bright", float(props.Brightness))


var width0: float:
	get:
		return props.Width0
	set(value):
		props.Width0 = value

var width1: float:
	get:
		return props.Width1
	set(value):
		props.Width1 = value

var enabled: bool:
	get:
		return props.Enabled
	set(value):
		props.Enabled = value


func _point(p0: Vector3, c0: Vector3, c1: Vector3, p1: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return p0 * u * u * u + c0 * 3.0 * u * u * t + c1 * 3.0 * u * t * t + p1 * t * t * t


func _process(dt: float) -> void:
	_mesh.clear_surfaces()
	var a0 = props.get("Attachment0")
	var a1 = props.get("Attachment1")
	if not props.Enabled or not (a0 is Node3D) or not (a1 is Node3D) or not is_instance_valid(a0) or not is_instance_valid(a1) \
			or not a0.is_inside_tree() or not a1.is_inside_tree():
		return
	var p0: Vector3 = a0.global_position
	var p1: Vector3 = a1.global_position
	var c0: Vector3 = p0 + a0.global_transform.basis.x.normalized() * float(props.CurveSize0)
	var c1: Vector3 = p1 - a1.global_transform.basis.x.normalized() * float(props.CurveSize1)
	var length := p0.distance_to(p1)
	if length < 1e-4:
		return
	var camera := get_viewport().get_camera_3d()
	var segments: int = maxi(int(props.Segments), 1)
	_scroll += dt * float(props.TextureSpeed)
	var mode: String = props.TextureMode
	var repeat: float = 1.0 if mode == "Stretch" else length / maxf(float(props.TextureLength), 0.01)
	_material.set_shader_parameter("scroll", -_scroll if mode != "Static" else 0.0)
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, _material)
	for i in range(segments + 1):
		var t := float(i) / segments
		var p := _point(p0, c0, c1, p1, t)
		var ahead := _point(p0, c0, c1, p1, minf(t + 0.01, 1.0)) - _point(p0, c0, c1, p1, maxf(t - 0.01, 0.0))
		var side: Vector3
		if props.FaceCamera and camera:
			side = ahead.cross(camera.global_position - p).normalized()
		else:
			side = a0.global_transform.basis.z.lerp(a1.global_transform.basis.z, t).normalized()
		var width := lerpf(float(props.Width0), float(props.Width1), t)
		var color := FxLib.sample_color(props.Color, t).srgb_to_linear() # authored in sRGB
		color.a = 1.0 - clampf(FxLib.sample(props.Transparency, t), 0.0, 1.0)
		_mesh.surface_set_color(color)
		_mesh.surface_set_uv(Vector2(t * repeat, 0.0))
		_mesh.surface_add_vertex(p - side * width / 2.0)
		_mesh.surface_set_color(color)
		_mesh.surface_set_uv(Vector2(t * repeat, 1.0))
		_mesh.surface_add_vertex(p + side * width / 2.0)
	_mesh.surface_end()
