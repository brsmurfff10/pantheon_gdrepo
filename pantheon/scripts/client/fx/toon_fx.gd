class_name ToonFx
extends RefCounted
## Cartoon-style effect primitives built from plain parts: bold flat colours, shapes that pop in with
## overshoot, and shapes that shrink away instead of fading (the classic toon read). Port of
## ToonFx.module.lua. Purely cosmetic; the router (effects.gd) calls init.
##
## part(props) takes the Roblox property names: Name, Shape ("Block" | "Ball" | "Cylinder"), Material,
## Color, Size, CFrame, Position, Transparency. An Orb handle is {Core, Shell, Stretch, Light, Trail}.

const WHITE := Color(1, 1, 1)
const BLACK := Color(0, 0, 0)
const TINY := Vector3(0.05, 0.05, 0.05)

var fx: FxWorld
var ready := false


func init(world: FxWorld) -> void:
	fx = world
	ready = true


static func lighten(color: Color, amount: float) -> Color:
	return color.lerp(WHITE, amount)


static func darken(color: Color, amount: float) -> Color:
	return color.lerp(BLACK, amount)


## Neon washes pastel colours out to white, so glowing shapes use a deeper, more saturated version of the
## ability colour to keep a clear hue.
static func vivid(color: Color) -> Color:
	return Color.from_hsv(color.h, minf(1.0, color.s * 1.5 + 0.25), color.v * 0.8)


func part(props: Dictionary) -> FxPart:
	var p := fx.part(props.get("Shape", "Block"), props.get("Size", Vector3.ONE))
	p.material = props.get("Material", "Neon")
	if props.has("Name"):
		p.name = props.Name
	if props.has("Color"):
		p.color = props.Color
	if props.has("Transparency"):
		p.transparency = props.Transparency
	if props.has("CFrame"):
		p.cframe = props.CFrame
	if props.has("Position"):
		p.pos = props.Position
	return p


func _tween(target: Object, time: float, style: String, direction: String, goals: Dictionary) -> Tween:
	return fx.tween(target, time, goals, style, direction)


## Pops a part to its full size with overshoot, then shrinks it to nothing.
func _pop_and_shrink(p: FxPart, size: Vector3, lifetime: float, final_cframe = null) -> void:
	var grow := lifetime * 0.3
	_tween(p, grow, "Back", "Out", {"size": size})
	fx.later(grow, func():
		if is_instance_valid(p):
			var goals := {"size": TINY}
			if final_cframe != null:
				goals["cframe"] = final_cframe
			_tween(p, lifetime - grow, "Quad", "In", goals))
	fx.debris(p, lifetime)


static func _random_direction(up_bias: float) -> Vector3:
	var v := Vector3(randf_range(-1, 1), randf_range(0, up_bias), randf_range(-1, 1))
	return v.normalized() if v.length() > 0.01 else Vector3.RIGHT


static func _spread_direction(direction: Vector3, degrees: float) -> Vector3:
	var flat := Vector3(direction.x, 0, direction.z)
	if flat.length() < 0.01:
		return _random_direction(0.5)
	var yaw := deg_to_rad(randf_range(-degrees, degrees))
	var pitch := deg_to_rad(randf_range(0, degrees * 0.5))
	return FxLib.look(FxLib.look_at(Vector3.ZERO, flat) * FxLib.angles(pitch, yaw, 0))


## A soft cartoon smoke ball that drifts while it pops and shrinks.
func puff(position: Vector3, color: Color, size: float, lifetime: float, drift = null) -> void:
	var travel: Vector3 = drift if drift != null else Vector3.ZERO
	var p := part({"Name": "Puff", "Shape": "Ball", "Material": "SmoothPlastic", "Color": color,
		"Size": Vector3.ONE * size * 0.3, "Position": position})
	_tween(p, lifetime, "Quad", "Out", {"pos": position + travel})
	_pop_and_shrink(p, Vector3.ONE * size, lifetime)


## A cluster of puffs spreading outward from a point.
func puffs(position: Vector3, color: Color, count: int, spread: float, size: float, lifetime: float) -> void:
	for _i in range(count):
		var direction := _random_direction(0.6)
		var start := position + direction * spread * 0.25
		var scale := randf_range(0.7, 1.2)
		puff(start, color, size * scale, lifetime * randf_range(0.8, 1.15), direction * spread)


## Diamond shards that streak outward and shrink. With a direction they spray in a cone.
func sparks(position: Vector3, color: Color, count: int, distance: float, lifetime: float, direction = null, cone_degrees = null) -> void:
	var bright := vivid(color)
	for _i in range(count):
		var dir: Vector3 = _spread_direction(direction, cone_degrees if cone_degrees != null else 35.0) if direction != null else _random_direction(0.7)
		var travel := distance * randf_range(0.6, 1.1)
		var length := randf_range(0.8, 1.6)
		var p := part({
			"Name": "Spark", "Color": lighten(color, 0.6) if randf() < 0.3 else bright, "Size": Vector3(0.28, 0.28, length),
			"CFrame": FxLib.look_at(position, position + dir) * FxLib.angles(0, 0, deg_to_rad(45)),
		})
		var finish := FxLib.look_at(position + dir * travel, position + dir * (travel + 1)) * FxLib.angles(0, 0, deg_to_rad(45))
		var time := lifetime * randf_range(0.75, 1.1)
		_tween(p, time, "Quad", "Out", {"cframe": finish, "size": Vector3(0.05, 0.05, 0.1)})
		fx.debris(p, time)


## A bright core that pops and vanishes: the "impact frame" at the centre of a hit.
func core(position: Vector3, color: Color, size: float, lifetime: float) -> void:
	var p := part({"Name": "Core", "Shape": "Ball", "Color": lighten(color, 0.75), "Size": Vector3.ONE * size * 0.4, "Position": position})
	_pop_and_shrink(p, Vector3.ONE * size, lifetime)


## Flat spikes radiating in the floor plane, like a comic-book impact star.
func starburst(position: Vector3, color: Color, radius: float, lifetime: float, count = null) -> void:
	var spikes: int = count if count != null else 8
	var bright := vivid(color)
	var offset := randf_range(0, PI)
	for i in range(1, spikes + 1):
		var angle := offset + float(i) / spikes * PI * 2
		var dir := Vector3(cos(angle), 0, sin(angle))
		var reach := radius * (1.0 if i % 2 == 0 else 0.65)
		var p := part({"Name": "Spike", "Color": color if i % 2 == 0 else bright, "Size": Vector3(0.7, 0.12, 0.2),
			"CFrame": FxLib.look_at(position, position + dir)})
		var middle := position + dir * reach * 0.75
		_tween(p, lifetime, "Quart", "Out", {"cframe": FxLib.look_at(middle, middle + dir), "size": Vector3(0.05, 0.12, reach * 0.5)})
		fx.debris(p, lifetime)


## [frame, length] of one segment of a ring of `count` segments.
static func _ring_segment(center: Vector3, angle: float, radius: float, count: int) -> Array:
	var point := center + Vector3(cos(angle), 0, sin(angle)) * radius
	var tangent := Vector3(-sin(angle), 0, cos(angle))
	return [FxLib.look_at(point, point + tangent), maxf(2 * PI * radius / count * 1.08, 0.05)]


## Parts for a flat ring placed with place_ring (parts cannot be hollow, so rings are segmented).
func new_ring(count: int, color: Color, transparency = null) -> Array:
	var parts := []
	for i in range(count):
		parts.append(part({"Name": "RingSegment", "Color": color, "Transparency": transparency if transparency != null else 0.0, "Size": TINY}))
	return parts


func place_ring(parts: Array, center: Vector3, radius: float, thickness: float, spin = null) -> void:
	var count := parts.size()
	var turn: float = spin if spin != null else 0.0
	for i in range(count):
		var p: FxPart = parts[i]
		if not is_instance_valid(p):
			continue
		var segment := _ring_segment(center, turn + float(i + 1) / count * PI * 2, radius, count)
		p.cframe = segment[0]
		p.size = Vector3(thickness, 0.08, segment[1])


## A thick shockwave ring that expands outward while it thins away.
func shockwave(center: Vector3, color: Color, diameter: float, lifetime: float, thickness = null) -> void:
	var count := clampi(floori(diameter * 1.6), 14, 30)
	var width: float = thickness if thickness != null else 0.7
	var start_radius := minf(diameter * 0.12, 1.0)
	var end_radius := diameter / 2.0
	var parts := new_ring(count, vivid(color))
	for i in range(count):
		var p: FxPart = parts[i]
		var angle := float(i + 1) / count * PI * 2
		var start := _ring_segment(center, angle, start_radius, count)
		var finish := _ring_segment(center, angle, end_radius, count)
		p.cframe = start[0]
		p.size = Vector3(width, 0.08, start[1])
		_tween(p, lifetime, "Quart", "Out", {"cframe": finish[0], "size": Vector3(0.05, 0.08, finish[1])})
		fx.debris(p, lifetime)


## A sweeping crescent: segments appear one after another across the arc (white-hot leading edge cooling to
## the ability colour), then thin away. The arc is tapered at both ends.
func slash(origin: Vector3, direction: Vector3, range_: float, angle: float, color: Color, lifetime: float) -> void:
	var flat := Vector3(direction.x, 0, direction.z)
	if flat.length() < 0.01:
		return
	flat = flat.normalized()
	var radius := range_ * 0.72
	var band := range_ * 0.38
	var count := maxi(ceili(angle / 7.0), 6)
	var sweep := lifetime * 0.3
	var step := deg_to_rad(angle) / count
	var facing := FxLib.look_at(origin, origin + flat)
	for i in range(count):
		var yaw := -deg_to_rad(angle) / 2.0 + step * (i + 0.5)
		var dir := FxLib.look(facing * FxLib.angles(0, -yaw, 0))
		var point := origin + dir * radius
		var tangent := dir.cross(Vector3.UP)
		var taper := pow(sin(PI * (i + 0.5) / count), 0.7)
		var width := band * taper
		var length := radius * step * 1.25
		var p := part({"Name": "Slash", "Color": lighten(color, 0.85), "Size": Vector3(0.05, 0.1, length),
			"CFrame": FxLib.look_at(point, point + tangent), "Transparency": 1.0})
		var delay := sweep * i / count
		fx.later(delay, func():
			if not is_instance_valid(p):
				return
			p.transparency = 0.0
			p.size = Vector3(width, 0.1, length)
			var rest := lifetime - delay
			_tween(p, rest * 0.4, "Quad", "Out", {"color": vivid(color)})
			var shifted := point + dir * width * 0.4
			_tween(p, rest, "Quad", "In", {"size": Vector3(0.05, 0.1, length), "cframe": FxLib.look_at(shifted, shifted + tangent)}))
		fx.debris(p, lifetime)


## Chunky rocks thrown out in an arc that land on the floor and shrink away.
func rocks(position: Vector3, color: Color, count: int, distance: float, lifetime: float, floor_y: float) -> void:
	for _i in range(count):
		var dir := _random_direction(0)
		var size := randf_range(0.5, 1.1)
		var landing := Vector3(position.x, floor_y + size / 2.0, position.z) + Vector3(dir.x, 0, dir.z) * distance * randf_range(0.5, 1)
		var peak := (position + landing) / 2.0 + Vector3(0, randf_range(2, 4), 0)
		var spin := FxLib.angles(randf_range(0, 6), randf_range(0, 6), randf_range(0, 6))
		var p := part({"Name": "Rock", "Material": "SmoothPlastic", "Color": darken(color, randf_range(0, 0.25)),
			"Size": Vector3.ONE * size, "CFrame": FxLib.cf(position) * spin})
		var up := lifetime * 0.35
		var down := lifetime * 0.35
		_tween(p, up, "Quad", "Out", {"cframe": FxLib.cf(peak) * spin * FxLib.angles(2, 1, 0)})
		fx.later(up, func():
			if is_instance_valid(p):
				_tween(p, down, "Quad", "In", {"cframe": FxLib.cf(landing) * spin * FxLib.angles(4, 2, 0)}))
		fx.later(up + down, func():
			if is_instance_valid(p):
				_tween(p, lifetime - up - down, "Quad", "In", {"size": TINY}))
		fx.debris(p, lifetime)


## A two-tone projectile: pale core inside a saturated shell, stretched along its travel, with a tapered
## solid-colour tail. Move it with place_orb.
func new_orb(color: Color, radius: float, stretch: float) -> Dictionary:
	var bright := vivid(color)
	# a SpecialMesh sphere scaled (1, 1, stretch): a ball stretched along the part's Z
	var shell := part({"Name": "OrbShell", "Shape": "Ball", "Color": bright, "Size": Vector3(1, 1, stretch) * radius * 2, "Transparency": 0.15})
	var core_part := part({"Name": "OrbCore", "Shape": "Ball", "Color": lighten(color, 0.8), "Size": Vector3(1, 1, stretch) * radius * 1.15, "Transparency": 0.0})
	var left := shell.attachment(Vector3(-radius * 0.9, 0, 0))
	var right := shell.attachment(Vector3(radius * 0.9, 0, 0))
	var trail := fx.trail(shell, {
		"Attachment0": left, "Attachment1": right, "Lifetime": 0.2, "MinLength": 0.05, "Color": FxLib.cseq(color, bright),
		"Transparency": FxLib.seq(0, 0.05, 0.7, 0.3, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0), "LightEmission": 0.4,
	})
	var light := fx.light(shell, {"Color": color, "Range": 7.0, "Brightness": 2.0})
	return {"Core": core_part, "Shell": shell, "Stretch": stretch, "Trail": trail, "Light": light}


func place_orb(orb: Dictionary, position: Vector3, direction: Vector3) -> void:
	if not is_instance_valid(orb.Shell):
		return
	var frame := FxLib.look_at(position, position + direction) if direction.length() > 0.01 else FxLib.cf(position)
	orb.Shell.cframe = frame
	if is_instance_valid(orb.Core):
		orb.Core.cframe = frame * FxLib.cfxyz(0, 0, -orb.Core.size.x * 0.15)


## Hides an orb at its final position; its tail finishes drawing before the parts are removed.
func end_orb(orb: Dictionary, position: Vector3) -> void:
	if not is_instance_valid(orb.Shell):
		return
	orb.Shell.pos = position
	orb.Shell.transparency = 1.0
	if is_instance_valid(orb.Core):
		orb.Core.queue_free()
	orb.Light.visible = false
	fx.debris(orb.Shell, 0.25)
