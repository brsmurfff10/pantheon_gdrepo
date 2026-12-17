class_name CastMeshes
extends RefCounted
## Procedural toon pieces for the skillshot cast indicators (CastIndicators): small solid, flat-shaded meshes
## with their cel bands baked into vertex colours, built once per (piece, palette) and shared by every
## indicator through MultiMeshes. Each vertex carries CUSTOM0 = (direction from its sub-part's centre, hot):
## the ink hull (shaders/cast_ink.gdshader) grows along that direction and hot vertices glow
## (shaders/cast_toon.gdshader). Pieces face -Z (their "front" is local -Z).
##
## Palette keys: D dark, M main, L light, H hot (the only glowing band), X accent, P paper (Tamamo).

static var _cache: Dictionary = {}


## A shared mesh for `piece` in palette `pal` (cached by name + palette id).
static func get_mesh(piece: String, pal: Dictionary, pal_id: String) -> Mesh:
	var key := piece + "|" + pal_id
	if _cache.has(key):
		return _cache[key]
	var b := Builder.new()
	match piece:
		"shard": _shard(b, pal)
		"star": _star(b, pal)
		"dart": _dart_piece(b, pal)
		"axe": _axe(b, pal)
		"kunai": _kunai(b, pal)
		"rock": _rock(b, pal)
		"flame": _flame(b, pal)
		"link": _link(b, pal)
		"bolt": _bolt(b, pal)
		"spark": _spark(b, pal)
		"gem": _gem(b, pal)
		"needle": _needle(b, pal)
		"ofuda": _ofuda(b, pal)
		"foxfire": _foxfire(b, pal)
		"core": _core(b, pal)
		_: _gem(b, pal)
	var mesh := b.commit()
	_cache[key] = mesh
	return mesh


# ------------------------------------------------------------------ builder

class Builder:
	var st := SurfaceTool.new()
	var center := Vector3.ZERO

	func _init() -> void:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)

	func tri(a: Vector3, b: Vector3, c: Vector3, col: Color, hot := false) -> void:
		var n := (b - a).cross(c - a)
		if n.length() < 1e-6:
			return
		n = n.normalized()
		if n.dot((a + b + c) / 3.0 - center) < 0.0:
			n = -n
		for v in [a, b, c]:
			var d: Vector3 = v - center
			d = d.normalized() if d.length() > 1e-4 else Vector3.UP
			st.set_color(col)
			st.set_normal(n)
			st.set_custom(0, Color(d.x, d.y, d.z, 1.0 if hot else 0.0))
			st.add_vertex(v)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, hot := false) -> void:
		tri(a, b, c, col, hot)
		tri(a, c, d, col, hot)

	## A ring prism / frustum / pyramid between heights y0 and y1 (r0 or r1 may be 0 for an apex), in frame xf.
	## Side faces alternate col / col2; the top cap takes top (hot_top makes it glow); sx / sz stretch the ring.
	func prism(sides: int, r0: float, r1: float, y0: float, y1: float, col: Color, col2 = null, top = null,
			xf := Transform3D(), hot_side := false, hot_top := false, sx := 1.0, sz := 1.0, phase := 0.0, bottom = null) -> void:
		var keep := center
		center = xf * Vector3(0, (y0 + y1) * 0.5, 0)
		var lo: Array = []
		var hi: Array = []
		for i in range(sides):
			var a := phase + TAU * i / sides
			lo.append(xf * Vector3(cos(a) * r0 * sx, y0, sin(a) * r0 * sz))
			hi.append(xf * Vector3(cos(a) * r1 * sx, y1, sin(a) * r1 * sz))
		var c_lo := xf * Vector3(0, y0, 0)
		var c_hi := xf * Vector3(0, y1, 0)
		for i in range(sides):
			var j := (i + 1) % sides
			var side_col: Color = col if (i % 2 == 0 or col2 == null) else col2
			if r0 <= 0.0:
				tri(c_lo, hi[i], hi[j], side_col, hot_side)
			elif r1 <= 0.0:
				tri(lo[i], lo[j], c_hi, side_col, hot_side)
			else:
				quad(lo[i], lo[j], hi[j], hi[i], side_col, hot_side)
			if r1 > 0.0:
				tri(c_hi, hi[i], hi[j], top if top != null else side_col, hot_top)
			if r0 > 0.0:
				tri(c_lo, lo[j], lo[i], bottom if bottom != null else col.darkened(0.35), false)
		center = keep

	## A box of size s centred at the frame's origin. Top face col_top, front (+Z, toward the camera) col_front.
	func box(xf: Transform3D, s: Vector3, col: Color, col_top = null, hot := false, col_front = null) -> void:
		var keep := center
		center = xf.origin
		var h := s * 0.5
		var p := func(x: float, y: float, z: float) -> Vector3: return xf * Vector3(x * h.x, y * h.y, z * h.z)
		var top: Color = col_top if col_top != null else col
		var front: Color = col_front if col_front != null else col
		quad(p.call(-1, 1, -1), p.call(1, 1, -1), p.call(1, 1, 1), p.call(-1, 1, 1), top, hot)
		quad(p.call(-1, -1, 1), p.call(1, -1, 1), p.call(1, -1, -1), p.call(-1, -1, -1), col.darkened(0.3), hot)
		quad(p.call(-1, -1, 1), p.call(1, -1, 1), p.call(1, 1, 1), p.call(-1, 1, 1), front, hot)
		quad(p.call(-1, -1, -1), p.call(-1, 1, -1), p.call(1, 1, -1), p.call(1, -1, -1), col, hot)
		quad(p.call(1, -1, -1), p.call(1, 1, -1), p.call(1, 1, 1), p.call(1, -1, 1), col, hot)
		quad(p.call(-1, -1, -1), p.call(-1, -1, 1), p.call(-1, 1, 1), p.call(-1, 1, -1), col, hot)
		center = keep

	## A square-section beam from a to b (thickness th): zig-zags, stems, chain sides.
	func beam(a: Vector3, b: Vector3, th: float, col: Color, col_top = null, hot := false) -> void:
		var d := b - a
		var length := d.length()
		if length < 1e-4:
			return
		var up := Vector3.UP if absf(d.normalized().dot(Vector3.UP)) < 0.95 else Vector3.BACK
		var basis := Basis.looking_at(d.normalized(), up)
		box(Transform3D(basis, (a + b) * 0.5), Vector3(th, th, length), col, col_top, hot)

	## A flat diamond dart pointing -Z: front / back reach, half width w, height h (top) and depth (bottom).
	func dart(xf: Transform3D, front: float, back: float, w: float, h: float, col_a: Color, col_b: Color, col_under: Color, hot := false) -> void:
		var keep := center
		center = xf.origin
		var f := xf * Vector3(0, 0, -front)
		var k := xf * Vector3(0, 0, back)
		var l := xf * Vector3(-w, 0, 0)
		var r := xf * Vector3(w, 0, 0)
		var t := xf * Vector3(0, h, 0)
		var u := xf * Vector3(0, -h * 0.6, 0)
		tri(t, f, l, col_a, hot)
		tri(t, r, f, col_b, hot)
		tri(t, l, k, col_b, hot)
		tri(t, k, r, col_a, hot)
		tri(u, l, f, col_under, hot)
		tri(u, f, r, col_under, hot)
		tri(u, k, l, col_under, hot)
		tri(u, r, k, col_under, hot)
		center = keep

	func commit() -> Mesh:
		return st.commit()


static func _c(pal: Dictionary, key: String) -> Color:
	return pal.get(key, Color.MAGENTA)


static func _t(pos := Vector3.ZERO, rx := 0.0, ry := 0.0, rz := 0.0) -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(rx, ry, rz)), pos)


# ------------------------------------------------------------------ pieces

## Vex: a star shard -- a four-sided crystal spike, dark root, violet facets, white-hot tip.
static func _shard(b: Builder, p: Dictionary) -> void:
	b.prism(4, 0.0, 0.3, 0.0, 0.5, _c(p, "D"), _c(p, "D").lightened(0.1))
	b.prism(4, 0.3, 0.11, 0.5, 1.2, _c(p, "M"), _c(p, "L"))
	b.prism(4, 0.11, 0.0, 1.2, 1.55, _c(p, "H"), null, null, Transform3D(), true)
	# a smaller sister shard leaning off it
	var xf := _t(Vector3(0.22, 0, 0.1), 0.0, 0.6, -0.45)
	b.prism(4, 0.0, 0.17, 0.0, 0.3, _c(p, "D"), null, null, xf)
	b.prism(4, 0.17, 0.0, 0.3, 0.8, _c(p, "M"), _c(p, "L"), null, xf)


## Vex: a four-point star mote with a hot core.
static func _star(b: Builder, p: Dictionary) -> void:
	b.center = Vector3(0, 0.25, 0)
	var top := Vector3(0, 0.47, 0)
	var under := Vector3(0, 0.08, 0)
	for i in range(4):
		var a := TAU * i / 4.0
		var tip := Vector3(cos(a) * 0.72, 0.25, sin(a) * 0.72)
		var a1 := a + TAU / 8.0
		var a0 := a - TAU / 8.0
		var in1 := Vector3(cos(a1) * 0.22, 0.25, sin(a1) * 0.22)
		var in0 := Vector3(cos(a0) * 0.22, 0.25, sin(a0) * 0.22)
		b.tri(top, in0, tip, _c(p, "L"))
		b.tri(top, tip, in1, _c(p, "M"))
		b.tri(under, tip, in0, _c(p, "D"))
		b.tri(under, in1, tip, _c(p, "D"))
	b.prism(4, 0.0, 0.12, 0.3, 0.45, _c(p, "H"), null, null, Transform3D(), true)
	b.prism(4, 0.12, 0.0, 0.45, 0.6, _c(p, "H"), null, null, Transform3D(), true)


## A long lance dart (Vex's Piercing Bolt, Skadi's ice shards): hot spine over a dark keel.
static func _dart_piece(b: Builder, p: Dictionary) -> void:
	b.dart(_t(Vector3(0, 0.35, 0)), 0.95, 0.55, 0.26, 0.18, _c(p, "L"), _c(p, "M"), _c(p, "D"))
	b.dart(_t(Vector3(0, 0.47, -0.1)), 0.5, 0.25, 0.09, 0.08, _c(p, "H"), _c(p, "H"), _c(p, "H"), true)


## Bront: a chevron axe-head, iron with a molten cutting edge at the front.
static func _axe(b: Builder, p: Dictionary) -> void:
	for side in [-1.0, 1.0]:
		var xf := _t(Vector3(side * 0.28, 0.3, 0.05), 0.0, side * 0.75, 0.0)
		b.box(xf, Vector3(0.24, 0.22, 0.85), _c(p, "M"), _c(p, "L"))
		b.box(xf * _t(Vector3(0, 0.02, -0.46)), Vector3(0.26, 0.16, 0.12), _c(p, "H"), null, true)
	b.prism(6, 0.13, 0.13, 0.15, 0.48, _c(p, "D"), null, _c(p, "M"), _t(Vector3(0, 0, 0.32)))


## Nyx: a kunai mote -- a dark diamond blade with a teal core.
static func _kunai(b: Builder, p: Dictionary) -> void:
	b.dart(_t(Vector3(0, 0.35, 0)), 0.8, 0.35, 0.3, 0.15, _c(p, "M"), _c(p, "D"), _c(p, "D"))
	b.dart(_t(Vector3(0, 0.45, -0.05)), 0.42, 0.15, 0.1, 0.07, _c(p, "H"), _c(p, "H"), _c(p, "H"), true)
	b.box(_t(Vector3(0, 0.35, 0.5)), Vector3(0.1, 0.1, 0.3), _c(p, "D"))


## Liora: a chunk of stone with a glowing green crack.
static func _rock(b: Builder, p: Dictionary) -> void:
	b.prism(5, 0.45, 0.3, 0.0, 0.55, _c(p, "D"), _c(p, "M"), _c(p, "L"), _t(Vector3.ZERO, 0.0, 0.3, 0.12), false, false, 1.0, 0.8)
	b.prism(5, 0.26, 0.0, 0.5, 0.95, _c(p, "M"), _c(p, "L"), null, _t(Vector3(0.05, 0, 0), 0.0, 0.0, 0.15))
	b.box(_t(Vector3(0.02, 0.62, 0.05), 0.0, 0.5, 0.0), Vector3(0.07, 0.08, 0.55), _c(p, "H"), null, true)


## Korrin (D / M / H) and Tamamo foxfire: a cel flame tongue -- three nested cones, the hottest smallest.
static func _flame_into(b: Builder, d: Color, m: Color, h: Color) -> void:
	# one tongue banded bottom to top (dark root, main body, white-hot tip), so the bands read from above too
	var lean := _t(Vector3.ZERO, 0.14, 0.0, 0.1)
	b.prism(6, 0.42, 0.33, 0.0, 0.3, d, d.lightened(0.12), null, lean)
	b.prism(6, 0.33, 0.2, 0.3, 0.62, m, m.lightened(0.12), null, lean)
	b.prism(6, 0.2, 0.0, 0.62, 1.1, h, null, null, lean, true)
	# a smaller side tongue licking up off it
	var side := _t(Vector3(0.24, 0, 0.12), 0.1, 0.0, -0.5)
	b.prism(5, 0.2, 0.12, 0.0, 0.25, d, null, null, side)
	b.prism(5, 0.12, 0.0, 0.25, 0.62, m, m.lightened(0.15), null, side)


static func _flame(b: Builder, p: Dictionary) -> void:
	_flame_into(b, _c(p, "D"), _c(p, "M"), _c(p, "H"))


static func _foxfire(b: Builder, p: Dictionary) -> void:
	_flame_into(b, _c(p, "D"), _c(p, "M"), _c(p, "H"))


## Korrin: a chain link lying along the lane, iron with ember-hot links.
static func _link(b: Builder, p: Dictionary) -> void:
	var pts: Array = []
	for i in range(8):
		var a := TAU * i / 8.0
		pts.append(Vector3(cos(a) * 0.26, 0.3, sin(a) * 0.48))
	for i in range(8):
		var hot := i == 2 or i == 6
		b.beam(pts[i], pts[(i + 1) % 8], 0.13, _c(p, "H") if hot else _c(p, "X"), _c(p, "H") if hot else _c(p, "X").lightened(0.35), hot)


## Thessa: a standing zig-zag of lightning, white-hot at its top.
static func _bolt(b: Builder, p: Dictionary) -> void:
	var a := Vector3(0, 0.0, 0)
	var c1 := Vector3(0.28, 0.45, 0)
	var c2 := Vector3(-0.16, 0.82, 0)
	var c3 := Vector3(0.12, 1.35, 0)
	b.beam(a, c1, 0.16, _c(p, "D"), _c(p, "M"))
	b.beam(c1, c2, 0.16, _c(p, "M"), _c(p, "L"))
	b.beam(c2, c3, 0.13, _c(p, "H"), null, true)


## Thessa: a spark -- a bright octahedron.
static func _spark(b: Builder, p: Dictionary) -> void:
	b.prism(4, 0.0, 0.26, 0.1, 0.35, _c(p, "M"), _c(p, "D"))
	b.prism(4, 0.26, 0.0, 0.35, 0.65, _c(p, "H"), null, null, Transform3D(), true)


## Plutus: a cut gem mote.
static func _gem(b: Builder, p: Dictionary) -> void:
	b.prism(6, 0.0, 0.3, 0.05, 0.38, _c(p, "D"), _c(p, "M"))
	b.prism(6, 0.3, 0.16, 0.38, 0.55, _c(p, "L"), _c(p, "M"))
	b.prism(6, 0.16, 0.0, 0.55, 0.62, _c(p, "H"), null, _c(p, "H"), Transform3D(), true, true)


## Ariadne: a flying needle with a crimson eye and a hot point.
static func _needle(b: Builder, p: Dictionary) -> void:
	b.dart(_t(Vector3(0, 0.4, 0)), 0.9, 0.6, 0.1, 0.09, _c(p, "L"), _c(p, "M"), _c(p, "M").darkened(0.3))
	b.box(_t(Vector3(0, 0.44, 0.42)), Vector3(0.16, 0.08, 0.14), _c(p, "X"))
	b.dart(_t(Vector3(0, 0.45, -0.55)), 0.35, 0.1, 0.05, 0.05, _c(p, "H"), _c(p, "H"), _c(p, "H"), true)


## Tamamo: an ofuda paper charm -- a standing paper card with a vermilion band and an ink stroke.
static func _ofuda(b: Builder, p: Dictionary) -> void:
	var paper := _c(p, "P")
	b.box(_t(Vector3(0, 0.55, 0)), Vector3(0.52, 0.95, 0.05), paper.darkened(0.12), paper, false, paper)
	b.box(_t(Vector3(0, 0.88, 0)), Vector3(0.54, 0.18, 0.07), _c(p, "X"), _c(p, "X").lightened(0.2), false, _c(p, "X"))
	b.box(_t(Vector3(0, 0.5, 0)), Vector3(0.08, 0.55, 0.075), Color8(28, 20, 24))
	b.box(_t(Vector3(0, 0.3, 0)), Vector3(0.28, 0.06, 0.075), Color8(28, 20, 24))


## The core charging at the caster's hand: a white-hot octahedron (the only glowing band) inside a crown of six
## banded spikes (main / light, dark undersides) in the champion's colour. Centred on the origin, about 1 across.
static func _core(b: Builder, p: Dictionary) -> void:
	b.prism(4, 0.0, 0.3, -0.32, 0.0, _c(p, "H"), null, null, Transform3D(), true)
	b.prism(4, 0.3, 0.0, 0.0, 0.32, _c(p, "H"), null, null, Transform3D(), true)
	for i in range(6):
		var a := TAU * i / 6.0
		# a spike pointing outward at angle a, tilted up / down a little in alternation
		var tilt := 0.35 if i % 2 == 0 else -0.25
		var xf := _t(Vector3.ZERO, 0.0, -a + PI / 2.0, 0.0) * _t(Vector3.ZERO, 0.0, 0.0, tilt) * _t(Vector3.ZERO, 0.0, 0.0, -PI / 2.0)
		b.prism(4, 0.13, 0.0, 0.18, 0.55, _c(p, "M") if i % 2 == 0 else _c(p, "L"), _c(p, "D"), null, xf)
