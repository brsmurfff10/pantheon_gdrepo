class_name FxPart
extends Node3D
## A Roblox Part / MeshPart stand-in. The node itself carries the CFrame (no scale), so attachments,
## emitters, lights and trails parented to it sit in the part's frame as they do in Roblox; the mesh child
## is scaled so the part's `size` matches Roblox's Size (a MeshPart's template Size is its mesh's bounding box).
##
## Properties (tweenable with FxWorld.tween): cframe, pos, size, color, transparency,
## local_transparency_modifier. material: "Neon" (unlit, glowing), "SmoothPlastic"/"Plastic" (lit),
## "Glass", "ForceField", "Foil", "Metal". Meshes named ...Ink are the inside-out outline hulls of the toon
## pieces: drawn single-sided so only their rim shows; everything else is double-sided as in MeshLibrary.

var mesh_node: MeshInstance3D
var template_size := Vector3.ONE
var mesh_name := "" # the template's name (Roblox part.Name without the prefix)
var _base_basis := Basis() # a primitive's own orientation (cylinders run along X, as in Roblox)
var _material: StandardMaterial3D

var size := Vector3.ONE:
	set(value):
		size = value
		_apply_scale()

var color := Color.WHITE:
	set(value):
		color = value
		_apply_material()

var transparency := 0.0:
	set(value):
		transparency = value
		_apply_material()

var local_transparency_modifier := 0.0:
	set(value):
		local_transparency_modifier = value
		_apply_material()

var material := "Neon":
	set(value):
		material = value
		_rebuild_material()

var double_sided := true:
	set(value):
		double_sided = value
		_rebuild_material()

## The part's CFrame (world).
var cframe: Transform3D:
	get:
		return global_transform if is_inside_tree() else transform
	set(value):
		var t := Transform3D(value.basis.orthonormalized(), value.origin)
		if is_inside_tree():
			global_transform = t
		else:
			transform = t

## The part's Position (world); keeps its rotation.
var pos: Vector3:
	get:
		return global_position if is_inside_tree() else position
	set(value):
		if is_inside_tree():
			global_position = value
		else:
			position = value


func _init() -> void:
	mesh_node = MeshInstance3D.new()
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_node)
	_rebuild_material()


## A clone of a library mesh (MeshLibrary template).
static func from_template(prefix: String, template_name: String) -> FxPart:
	var part := FxPart.new()
	var tpl := FxLib.template(prefix, template_name)
	part.name = prefix + template_name
	part.mesh_name = template_name
	if tpl.is_empty():
		push_warning("[FxPart] missing mesh %s%s" % [prefix, template_name])
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		part.mesh_node.mesh = box
		part.template_size = Vector3.ONE
	else:
		part.mesh_node.mesh = tpl.Mesh
		part.template_size = tpl.Size
	part.double_sided = not template_name.ends_with("Ink")
	part.size = part.template_size
	return part


## Instance.new("Part") with a Shape: "Block" (default), "Ball" or "Cylinder" (along X).
static func primitive(shape := "Block", part_size := Vector3.ONE) -> FxPart:
	var part := FxPart.new()
	part.name = shape
	match shape:
		"Ball":
			var sphere := SphereMesh.new()
			sphere.radius = 0.5
			sphere.height = 1.0
			sphere.radial_segments = 24
			sphere.rings = 12
			part.mesh_node.mesh = sphere
		"Cylinder":
			var cylinder := CylinderMesh.new()
			cylinder.top_radius = 0.5
			cylinder.bottom_radius = 0.5
			cylinder.height = 1.0
			cylinder.radial_segments = 24
			part.mesh_node.mesh = cylinder
			part._base_basis = Basis(Vector3.BACK, -PI / 2.0) # Godot cylinders run along Y
		"Wedge":
			part.mesh_node.mesh = _wedge_mesh()
		_:
			var box := BoxMesh.new()
			box.size = Vector3.ONE
			part.mesh_node.mesh = box
	part.template_size = Vector3.ONE
	part.material = "SmoothPlastic"
	part.size = part_size
	return part


## Roblox WedgePart: a ramp rising toward -Z (front low, back high), 1x1x1.
static func _wedge_mesh() -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-0.5, -0.5, -0.5)
	var b := Vector3(0.5, -0.5, -0.5)
	var c := Vector3(0.5, -0.5, 0.5)
	var d := Vector3(-0.5, -0.5, 0.5)
	var e := Vector3(-0.5, 0.5, 0.5)
	var f := Vector3(0.5, 0.5, 0.5)
	for tri in [[a, c, b], [a, d, c], [d, e, f], [d, f, c], [a, e, d], [b, c, f], [a, b, f], [a, f, e]]:
		for p in tri:
			st.add_vertex(p)
	st.generate_normals()
	return st.commit()


func _apply_scale() -> void:
	if mesh_node == null:
		return
	var s := Vector3(size.x / template_size.x, size.y / template_size.y, size.z / template_size.z)
	if _base_basis != Basis():
		# a cylinder: Roblox Size.X is its length, Y and Z its diameter
		mesh_node.basis = Basis.from_scale(s) * _base_basis
	else:
		mesh_node.basis = Basis.from_scale(s)


## Roblox Neon's response, per sRGB channel: [input, rendered], measured in the Roblox arena (the same table
## MammonFx/PlutusFx/MarenFx invert to pre-compensate their colours). Dark channels sink, mid ones climb
## steeply, and from 160 up a channel renders white. Channels over 160 also go a little past white (up to
## NEON_PEAK at 255), so the Bloom (world.gd, threshold 0.9) catches only the brightest, as in Roblox.
const NEON_CURVE := [[0, 0], [20, 2], [40, 8], [60, 32], [80, 82], [100, 146], [120, 198], [140, 241], [160, 255]]
const NEON_PEAK := 1.1


static func _neon_rendered(v: float) -> float:
	for i in range(1, NEON_CURVE.size()):
		var a: Array = NEON_CURVE[i - 1]
		var b: Array = NEON_CURVE[i]
		if v <= b[0]:
			return a[1] + (b[1] - a[1]) * (v - a[0]) / float(b[0] - a[0])
	return 255.0


## Returns [emission colour (sRGB, peak 1), energy] for a Neon part of colour c.
static func neon_emission(c: Color) -> Array:
	var out := Vector3.ZERO
	for i in 3:
		var v: float = [c.r8, c.g8, c.b8][i]
		var rendered := _neon_rendered(v) / 255.0
		var linear := Color(rendered, rendered, rendered).srgb_to_linear().r
		out[i] = linear * (1.0 + (NEON_PEAK - 1.0) * clampf((v - 160.0) / 95.0, 0.0, 1.0))
	var peak := maxf(maxf(out.x, out.y), maxf(out.z, 1e-4))
	var unit := Color(out.x / peak, out.y / peak, out.z / peak).linear_to_srgb()
	return [unit, peak]


func _rebuild_material() -> void:
	_material = StandardMaterial3D.new()
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED if double_sided else BaseMaterial3D.CULL_BACK
	match material:
		"Neon":
			# lit, but black and non-reflective, so only the (HDR) emission shows: an unshaded material
			# ignores emission and cannot go brighter than white
			_material.emission_enabled = true
			_material.metallic_specular = 0.0
			_material.roughness = 1.0
			_material.disable_receive_shadows = true
			_material.disable_ambient_light = true
		"ForceField":
			_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			_material.emission_enabled = true
		"Glass":
			_material.roughness = 0.1
			_material.metallic_specular = 0.8
		"Metal", "Foil", "DiamondPlate":
			_material.roughness = 0.35
			_material.metallic = 0.6
		_:
			_material.roughness = 0.65
			_material.metallic_specular = 0.25
	if mesh_node:
		mesh_node.material_override = _material
	_apply_material()


func _apply_material() -> void:
	if _material == null:
		return
	var alpha := (1.0 - clampf(transparency, 0.0, 1.0)) * (1.0 - clampf(local_transparency_modifier, 0.0, 1.0))
	if material == "Glass":
		alpha *= 0.6
	elif material == "ForceField":
		alpha *= 0.5
	_material.albedo_color = Color(color.r, color.g, color.b, alpha)
	if material == "Neon":
		# all of the colour comes from emission, on Roblox's Neon curve (see neon_emission)
		var glow := FxPart.neon_emission(color)
		_material.albedo_color = Color(0, 0, 0, alpha)
		_material.emission = glow[0]
		_material.emission_energy_multiplier = glow[1]
		if alpha < 0.999:
			# the curve was measured on opaque Neon; translucent Neon (telegraph lanes, fills) reads closer
			# to its plain colour, so blend back toward it as transparency rises
			var plain := Color(color.r, color.g, color.b)
			var lit: Color = (glow[0] as Color).srgb_to_linear() * float(glow[1])
			var mixed := plain.srgb_to_linear().lerp(lit, alpha)
			var peak := maxf(maxf(mixed.r, mixed.g), maxf(mixed.b, 1e-4))
			_material.emission = Color(mixed.r / peak, mixed.g / peak, mixed.b / peak).linear_to_srgb()
			_material.emission_energy_multiplier = peak
	elif _material.emission_enabled:
		_material.emission = color
		_material.emission_energy_multiplier = 1.25
	var see_through := alpha < 0.999
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if see_through else BaseMaterial3D.TRANSPARENCY_DISABLED
	if mesh_node:
		mesh_node.visible = alpha > 0.002
	_keep_shader()


## Godot frees a material shader once no material uses its settings, and compiles it again (a stall of
## milliseconds) the next time one does. Effects make and fade hundreds of parts, so one idle copy of each
## combination is kept alive here and its shader stays compiled.
static var _keepers: Dictionary = {}


## Compiles every material combination effects use up front, so no first cast stalls on it.
static func prewarm() -> void:
	if not _keepers.is_empty():
		return
	for kind in ["Neon", "SmoothPlastic", "ForceField", "Glass", "Metal"]:
		for sided in [true, false]:
			for fade in [0.0, 0.5]:
				var part := FxPart.new()
				part.double_sided = sided
				part.material = kind
				part.transparency = fade
				part.free()


func _keep_shader() -> void:
	var key := "%s|%d|%d" % [material, _material.cull_mode, _material.transparency]
	if not _keepers.has(key):
		_keepers[key] = _material.duplicate()


## An Attachment: a frame on this part (Position/CFrame in the part's local space).
func attachment(local_position := Vector3.ZERO) -> Node3D:
	var a := Node3D.new()
	a.name = "Attachment"
	a.position = local_position
	add_child(a)
	return a
