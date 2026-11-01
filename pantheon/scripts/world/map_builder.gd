class_name MapBuilder
## Builds a map from data/maps/<Name>.parts.json (every part of the Roblox map, exported by
## roblox/tools/extract_rbxlx.py). The Roblox layout contract carries over:
##   <Map>/Floor/...      walkable floor (Config.LAYER_FLOOR)
##   <Map>/Collision/...  solid geometry: blocks movement, dashes, projectiles, sight (Config.LAYER_WALL)
##   <Map>/Spawns/...     spawn markers (SpawnA1 = team A slot 1; PracticeSpawn2 = slot 2)
##   <Map>/Decor/...      cosmetic only, never collides or receives queries
## Parts are blocks or cylinders (Roblox cylinders run along their X axis). Roblox and Godot share axes
## (Y up, -Z forward, right-handed), so positions and rotation matrices copy straight across.

const MATERIAL_NEON := 288
const MATERIAL_GLASS := 1568
const MATERIAL_FORCEFIELD := 1584
const SHAPE_CYLINDER := 2
## Flat see-through floor markings (the rune rings round the centre, the team zones): drawn before every
## effect and before the storm overlay (-50), so cast previews and ability effects always sit on top of them.
## Opaque floor decor (the orb dais) is kept flush with the floor (top <= 0.035) under the previews'
## lowest layer (Effects.FLOOR_LAYER, 0.05 up).
const FLOOR_MARKING_PRIORITY := -60
const FLOOR_MARKING_HEIGHT := 0.1 # a Decor part whose top is at most this far above the floor

static var _materials := {}


## Builds the map under `parent` and returns its spawn markers: [{Name, TeamId, Slot, Position}].
static func build(parent: Node3D, map_name: String) -> Array:
	var root := Node3D.new()
	root.name = map_name
	parent.add_child(root)
	var groups := {}
	for group in ["Floor", "Collision", "Decor"]:
		var node := Node3D.new()
		node.name = group
		root.add_child(node)
		groups[group] = node
	var spawns := []
	var text := FileAccess.get_file_as_string("res://data/maps/%s.parts.json" % map_name)
	var parts = JSON.parse_string(text)
	for part in parts:
		var path: String = part.path
		var segments := path.split("/")
		var group: String = segments[1] if segments.size() > 1 else "Decor"
		var position := Vector3(part.position[0], part.position[1], part.position[2])
		if group == "Spawns":
			spawns.append(_spawn_marker(segments[segments.size() - 1], position))
			continue
		var r: Array = part.rotation
		var basis := Basis(Vector3(r[0], r[3], r[6]), Vector3(r[1], r[4], r[7]), Vector3(r[2], r[5], r[8]))
		var xform := Transform3D(basis, position)
		var size := Vector3(part.size[0], part.size[1], part.size[2])
		var cylinder: bool = int(part.get("shape", 1)) == SHAPE_CYLINDER
		var transparency: float = part.get("transparency", 0.0)
		var holder: Node3D = groups.get(group, groups.Decor)
		if transparency < 0.99:
			var top := position.y + (size.x if cylinder else size.y) / 2.0
			var marking := group == "Decor" and transparency > 0.01 and top <= Config.ARENA.FloorY + FLOOR_MARKING_HEIGHT
			holder.add_child(_mesh(part, xform, size, cylinder, transparency, marking))
		if part.get("canCollide", true) and (group == "Floor" or group == "Collision"):
			holder.add_child(_body(xform, size, cylinder, Config.LAYER_FLOOR if group == "Floor" else Config.LAYER_WALL))
	return spawns


static func _spawn_marker(marker_name: String, position: Vector3) -> Dictionary:
	var team := ""
	var slot := 1
	var m := RegEx.create_from_string("^Spawn([AB])(\\d+)$").search(marker_name)
	if m:
		team = m.get_string(1)
		slot = int(m.get_string(2))
	else:
		var digits := RegEx.create_from_string("(\\d+)$").search(marker_name)
		if digits:
			slot = int(digits.get_string(1))
	return {"Name": marker_name, "TeamId": team, "Slot": slot, "Position": Vector3(position.x, 0.0, position.z)}


static func _material(part: Dictionary, transparency: float, marking := false) -> StandardMaterial3D:
	var c: Array = part.get("color", [160, 160, 160])
	var code := int(part.get("material", 256)) if part.get("material") != null else 256
	var key := "%d,%d,%d,%d,%.2f,%s" % [c[0], c[1], c[2], code, transparency, marking]
	if _materials.has(key):
		return _materials[key]
	var material := StandardMaterial3D.new()
	var color := Color8(int(c[0]), int(c[1]), int(c[2]))
	material.albedo_color = color
	material.roughness = 0.85
	if code == MATERIAL_NEON:
		# Roblox's Neon response (FxPart.neon_emission): black, non-reflective, lit only by HDR emission
		var glow: Array = FxPart.neon_emission(color)
		material.albedo_color = Color(0, 0, 0, color.a)
		material.metallic_specular = 0.0
		material.roughness = 1.0
		material.disable_ambient_light = true
		material.emission_enabled = true
		material.emission = glow[0]
		material.emission_energy_multiplier = glow[1]
	if transparency > 0.01 or code == MATERIAL_GLASS or code == MATERIAL_FORCEFIELD:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = clampf(1.0 - transparency, 0.05, 1.0) if code != MATERIAL_GLASS else 0.35
	if marking:
		material.render_priority = FLOOR_MARKING_PRIORITY
	_materials[key] = material
	return material


static func _mesh(part: Dictionary, xform: Transform3D, size: Vector3, cylinder: bool, transparency: float, marking := false) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	if cylinder:
		var mesh := CylinderMesh.new()
		var radius := minf(size.y, size.z) / 2.0
		mesh.top_radius = radius
		mesh.bottom_radius = radius
		mesh.height = size.x
		instance.mesh = mesh
		# Roblox cylinders run along X; Godot's along Y
		instance.transform = xform * Transform3D(Basis(Vector3.BACK, PI / 2.0), Vector3.ZERO)
	else:
		var mesh := BoxMesh.new()
		mesh.size = size
		instance.mesh = mesh
		instance.transform = xform
	instance.material_override = _material(part, transparency, marking)
	return instance


static func _body(xform: Transform3D, size: Vector3, cylinder: bool, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	if cylinder:
		var s := CylinderShape3D.new()
		s.radius = minf(size.y, size.z) / 2.0
		s.height = size.x
		shape.shape = s
		body.transform = xform * Transform3D(Basis(Vector3.BACK, PI / 2.0), Vector3.ZERO)
	else:
		var s := BoxShape3D.new()
		s.size = size
		shape.shape = s
		body.transform = xform
	body.add_child(shape)
	return body
