class_name FxLib
## Shared helpers for the effect modules: the Godot stand-ins for the Roblox types the Luau VFX code is
## written against, so a module ports line for line.
##
##   Roblox                              here
##   "rbxassetid://123" texture          FxLib.texture("rbxassetid://123") (data/vfx/textures.json -> assets/fx)
##   MeshLibrary.Load(prefix, meshes)    FxLib.load_library(prefix, names) / FxLib.template(prefix, name)
##   NumberSequence.new(...)             FxLib.seq(t0, v0, t1, v1, ...)  or a plain number
##   ColorSequence.new(a, b)             FxLib.cseq(a, b)  or FxLib.cseq_points([[t, color], ...])
##   NumberRange.new(a, b)               FxLib.nr(a, b)  (a Vector2)
##   CFrame.new(p) / CFrame.new(x,y,z)   FxLib.cf(p)  (Transform3D; no scale)
##   CFrame.lookAt(a, b)                 FxLib.look_at(a, b)
##   CFrame.Angles(x, y, z)              FxLib.angles(x, y, z)  (a Transform3D rotation, Roblox order)
##   cf.LookVector / RightVector / UpVector   FxLib.look(cf) / cf.basis.x / cf.basis.y
##   cf:Lerp(other, t)                   cf.interpolate_with(other, t)
##   Color3.fromRGB / :Lerp              Color8(...) / color.lerp(other, t)
##   TweenInfo easing                    FxLib.ease(style, direction, t)
## Roblox and Godot share axes (Y up, -Z forward, right-handed) and units here are studs, so positions,
## directions and rotation matrices carry over unchanged.

static var _texture_paths: Dictionary = {}
static var _textures: Dictionary = {}
static var _libraries: Dictionary = {} # prefix -> {name: {Mesh, Size}}
static var _raw: Dictionary = {} # prefix -> parsed JSON


# ------------------------------------------------------------------ assets

static func texture(id) -> Texture2D:
	if id == null or str(id) == "":
		return null
	var key := str(id).trim_prefix("rbxassetid://")
	if _textures.has(key):
		return _textures[key]
	if _texture_paths.is_empty():
		_texture_paths = JSON.parse_string(FileAccess.get_file_as_string("res://data/vfx/textures.json"))
	var path: String = _texture_paths.get(key, key if key.begins_with("res://") else "")
	var tex: Texture2D = load(path) if path != "" and ResourceLoader.exists(path) else null
	if tex == null:
		push_warning("[FxLib] no texture for " + str(id))
	_textures[key] = tex
	return tex


## Builds (once) every mesh of a library; returns whether all of `names` exist (all if empty).
static func load_library(prefix: String, names := []) -> bool:
	var library := _library(prefix)
	for n in names:
		if not library.has(n):
			push_warning("[FxLib] missing mesh %s%s" % [prefix, n])
			return false
	return not library.is_empty()


## {Mesh: ArrayMesh, Size: Vector3 (the Roblox MeshPart template Size: the mesh's bounding box)} or {}.
static func template(prefix: String, mesh_name: String) -> Dictionary:
	return _library(prefix).get(mesh_name, {})


static func _library(prefix: String) -> Dictionary:
	if _libraries.has(prefix):
		return _libraries[prefix]
	var path := "res://data/vfx/%s.json" % prefix.trim_suffix("_")
	var built := {}
	if FileAccess.file_exists(path):
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		for mesh_name in data:
			var entry: Dictionary = data[mesh_name]
			built[mesh_name] = _build(entry.V, entry.T)
	else:
		push_warning("[FxLib] no mesh library " + path)
	_libraries[prefix] = built
	return built


## Vertices in Roblox axes, triangles counter-clockwise from the front (both sources); Godot's front faces
## are clockwise, so each triangle is reversed. Normals are smoothed where vertices are shared.
static func _build(v: Array, t: Array) -> Dictionary:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for i in range(0, v.size(), 3):
		var p := Vector3(v[i], v[i + 1], v[i + 2])
		lo = lo.min(p)
		hi = hi.max(p)
		st.add_vertex(p)
	for i in range(0, t.size(), 3):
		st.add_index(int(t[i]))
		st.add_index(int(t[i + 2]))
		st.add_index(int(t[i + 1]))
	st.generate_normals()
	var size := (hi - lo) if v.size() > 0 else Vector3.ONE
	return {"Mesh": st.commit(), "Size": size.max(Vector3(0.001, 0.001, 0.001))}


# ------------------------------------------------------------------ sequences and ranges

## NumberSequence: seq(0, a, 1, b) -> [[0, a], [1, b]]; seq(x) -> constant.
static func seq(a, b = null, c = null, d = null, e = null, f = null, g = null, h = null, i = null, j = null) -> Array:
	var values := [a, b, c, d, e, f, g, h, i, j].filter(func(x): return x != null)
	if values.size() == 1:
		return [[0.0, float(values[0])], [1.0, float(values[0])]]
	var points := []
	for k in range(0, values.size() - 1, 2):
		points.append([float(values[k]), float(values[k + 1])])
	return points


static func seq_points(points: Array) -> Array:
	return points


## ColorSequence.new(a) or ColorSequence.new(a, b).
static func cseq(a: Color, b = null) -> Array:
	return [[0.0, a], [1.0, b if b != null else a]]


## ColorSequence from keypoints [[t, Color], ...].
static func cseq_points(points: Array) -> Array:
	return points


## NumberRange.new(a, b).
static func nr(a: float, b = null) -> Vector2:
	return Vector2(a, b if b != null else a)


static func sample(sequence, t: float) -> float:
	if sequence is float or sequence is int:
		return float(sequence)
	if sequence is Vector2:
		return sequence.x
	var points: Array = sequence
	if points.is_empty():
		return 0.0
	if t <= points[0][0]:
		return points[0][1]
	for k in range(points.size() - 1):
		var p0: Array = points[k]
		var p1: Array = points[k + 1]
		if t <= p1[0]:
			var span: float = maxf(p1[0] - p0[0], 1e-6)
			return lerpf(p0[1], p1[1], (t - p0[0]) / span)
	return points[points.size() - 1][1]


static func sample_color(sequence, t: float) -> Color:
	if sequence is Color:
		return sequence
	var points: Array = sequence
	if points.is_empty():
		return Color.WHITE
	if t <= points[0][0]:
		return points[0][1]
	for k in range(points.size() - 1):
		var p0: Array = points[k]
		var p1: Array = points[k + 1]
		if t <= p1[0]:
			var span: float = maxf(p1[0] - p0[0], 1e-6)
			return (p0[1] as Color).lerp(p1[1], (t - p0[0]) / span)
	return points[points.size() - 1][1]


static func rand_range(r) -> float:
	if r is Vector2:
		return randf_range(r.x, r.y)
	return float(r)


# ------------------------------------------------------------------ CFrame maths

static func cf(position := Vector3.ZERO, basis := Basis()) -> Transform3D:
	return Transform3D(basis, position)


static func cfxyz(x: float, y: float, z: float) -> Transform3D:
	return Transform3D(Basis(), Vector3(x, y, z))


## CFrame.lookAt(from, to, up): -Z toward `to`. Degenerate cases fall back as Roblox does.
static func look_at(from: Vector3, to: Vector3, up := Vector3.UP) -> Transform3D:
	var d := to - from
	if d.length() < 1e-6:
		return Transform3D(Basis(), from)
	d = d.normalized()
	if absf(d.dot(up.normalized())) > 0.999:
		up = Vector3.BACK if absf(d.y) > 0.5 else Vector3.UP
	return Transform3D(Basis.looking_at(d, up), from)


## CFrame.Angles(rx, ry, rz) = Rx * Ry * Rz (Z applied first), as a rotation-only Transform3D.
static func angles(rx: float, ry: float, rz: float) -> Transform3D:
	return Transform3D(Basis(Vector3.RIGHT, rx) * Basis(Vector3.UP, ry) * Basis(Vector3.BACK, rz), Vector3.ZERO)


## CFrame.fromAxisAngle(axis, angle).
static func axis_angle(axis: Vector3, angle: float) -> Transform3D:
	return Transform3D(Basis(axis.normalized(), angle), Vector3.ZERO)


## CFrame.fromMatrix(position, right, up[, back]).
static func from_matrix(position: Vector3, right: Vector3, up: Vector3, back = null) -> Transform3D:
	var z: Vector3 = back if back != null else right.cross(up)
	return Transform3D(Basis(right, up, z), position)


static func look(t: Transform3D) -> Vector3:
	return -t.basis.z


static func rotation_of(t: Transform3D) -> Transform3D:
	return Transform3D(t.basis, Vector3.ZERO)


## Planar unit vector (Vector3.new(d.X, 0, d.Z).Unit), or -Z when degenerate.
static func flat_unit(d: Vector3) -> Vector3:
	var f := Vector3(d.x, 0.0, d.z)
	return f.normalized() if f.length() > 1e-4 else Vector3.FORWARD


# ------------------------------------------------------------------ easing (TweenService styles)

const TRANS := {
	"Linear": Tween.TRANS_LINEAR, "Sine": Tween.TRANS_SINE, "Quad": Tween.TRANS_QUAD, "Cubic": Tween.TRANS_CUBIC,
	"Quart": Tween.TRANS_QUART, "Quint": Tween.TRANS_QUINT, "Exponential": Tween.TRANS_EXPO,
	"Circular": Tween.TRANS_CIRC, "Back": Tween.TRANS_BACK, "Bounce": Tween.TRANS_BOUNCE, "Elastic": Tween.TRANS_ELASTIC,
}
const EASES := {"In": Tween.EASE_IN, "Out": Tween.EASE_OUT, "InOut": Tween.EASE_IN_OUT}


## Eased alpha for t in 0..1 with a Roblox easing style and direction.
static func ease(style: String, direction: String, t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return Tween.interpolate_value(0.0, 1.0, t, 1.0, TRANS.get(style, Tween.TRANS_QUAD), EASES.get(direction, Tween.EASE_OUT))
