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


func _rebuild_material() -> void:
	_material = StandardMaterial3D.new()
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED if double_sided else BaseMaterial3D.CULL_BACK
	match material:
		"Neon", "ForceField":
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
	if _material.emission_enabled:
		_material.emission = color
		_material.emission_energy_multiplier = 1.25
	var see_through := alpha < 0.999
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if see_through else BaseMaterial3D.TRANSPARENCY_DISABLED
	if mesh_node:
		mesh_node.visible = alpha > 0.002


## An Attachment: a frame on this part (Position/CFrame in the part's local space).
func attachment(local_position := Vector3.ZERO) -> Node3D:
	var a := Node3D.new()
	a.name = "Attachment"
	a.position = local_position
	add_child(a)
	return a
