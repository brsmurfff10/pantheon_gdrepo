class_name GlowFx
extends RefCounted
## Glowing particle effects: layered additive sprites (energy wisps, sparks, flares, smoke and shockwaves)
## rendered in Blender (see ArenaVFX/Nyx/poe). Port of GlowFx.module.lua. All sprites are white with
## alpha, so each emitter tints them. Purely cosmetic; the router (effects.gd) calls init.
##
## Handles (Dictionaries, as the Luau tables):
##   Projectile  {Part, Emitters, Trail, Light}          new_projectile / place_projectile / end_projectile
##   Persistent  {Part, Emitters, Light, Core}           new_gather / new_shell / new_aura, stopped with stop

const TEXTURES := {
	"Wisp": "rbxassetid://89098456622187", # 4x4 flipbook
	"Smoke": "rbxassetid://85978123583046", # 4x4 flipbook
	"Spark": "rbxassetid://110902944443310",
	"Flare": "rbxassetid://130671782879476",
	"Shockwave": "rbxassetid://103756160072557",
	"Strands": "rbxassetid://112649324719448",
}

var fx: FxWorld
var ready := false


func init(world: FxWorld) -> void:
	fx = world
	ready = true


static func _lighten(color: Color, amount: float) -> Color:
	return color.lerp(Color(1, 1, 1), amount)


## Ability colours are pastel; additive glow washes pastels to white, so effects use a richer version that
## keeps its hue under bloom.
static func vivid(color: Color) -> Color:
	return Color.from_hsv(color.h, minf(1.0, color.s * 1.35 + 0.15), maxf(color.v, 0.85))


func _holder(position: Vector3) -> FxPart:
	var part := fx.holder(FxLib.cf(position), 0.2)
	part.name = "GlowFx"
	return part


## Emitters default to additive glow (LightEmission 1) and do not emit on their own unless Rate is given;
## one-shot effects call emit.
func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	# Additive sprites stack quickly under bloom; at Brightness 1 they keep their hue instead of clipping.
	var base := {
		"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.0, "Rate": 0.0,
		"Speed": FxLib.nr(0), "Lifetime": FxLib.nr(0.3), "Rotation": FxLib.nr(0, 360),
	}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


# ======================================================================= projectiles

## A glowing bolt: hot flickering core, an energy wake left behind it, sparks shed backwards, a short
## strand trail and a travelling light. Move it with place_projectile.
func new_projectile(color: Color, radius: float, position: Vector3) -> Dictionary:
	var part := _holder(position)
	color = vivid(color)
	var hot := _lighten(color, 0.25)
	var emitters := [
		_emitter(part, {
			"Texture": TEXTURES.Flare, "LockedToPart": true, "Rate": 40.0, "Lifetime": FxLib.nr(0.06, 0.1),
			"Size": FxLib.seq(0, radius * 4, 1, radius * 3), "Transparency": FxLib.seq(0, 0.2, 1, 0.5),
			"Color": FxLib.cseq(hot), "ZOffset": 1.0,
		}),
		_emitter(part, {
			"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "Rate": 70.0,
			"Lifetime": FxLib.nr(0.25, 0.4), "Size": FxLib.seq(0, radius * 2.5, 1, radius * 5),
			"Transparency": FxLib.seq(0, 0.35, 1, 1), "Color": FxLib.cseq(hot, color), "Speed": FxLib.nr(0.5, 1.5),
			"SpreadAngle": Vector2(180, 180), "Drag": 4.0,
		}),
		_emitter(part, {
			"Texture": TEXTURES.Spark, "Orientation": "VelocityParallel", "EmissionDirection": "Back", "Rate": 30.0,
			"Lifetime": FxLib.nr(0.15, 0.3), "Size": FxLib.seq(0, 0.9, 1, 0), "Color": FxLib.cseq(hot),
			"Speed": FxLib.nr(6, 12), "SpreadAngle": Vector2(35, 35), "Drag": 5.0, "Rotation": FxLib.nr(0),
		}),
	]
	var left := part.attachment(Vector3(-radius * 1.1, 0, 0))
	var right := part.attachment(Vector3(radius * 1.1, 0, 0))
	var trail := fx.trail(part, {
		"Attachment0": left, "Attachment1": right, "Texture": TEXTURES.Strands, "Lifetime": 0.16, "MinLength": 0.05,
		"FaceCamera": true, "LightEmission": 1.0, "Brightness": 1.0, "Color": FxLib.cseq(hot, color),
		"Transparency": FxLib.seq(0, 0.1, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0.2),
	})
	var light := fx.light(part, {"Color": color, "Range": 10.0, "Brightness": 3.0})
	return {"Part": part, "Emitters": emitters, "Trail": trail, "Light": light}


func place_projectile(projectile: Dictionary, position: Vector3, direction: Vector3) -> void:
	var part: FxPart = projectile.Part
	if not is_instance_valid(part):
		return
	part.cframe = FxLib.look_at(position, position + direction) if direction.length() > 0.01 else FxLib.cf(position)


## Stops emitting at the final position and lets the wake and trail finish before cleanup.
func end_projectile(projectile: Dictionary, position: Vector3) -> void:
	var part: FxPart = projectile.Part
	if not is_instance_valid(part):
		return
	part.pos = position
	for e in projectile.Emitters:
		e.enabled = false
	projectile.Light.visible = false
	fx.debris(part, 0.5)


# ======================================================================= one-shots

## Impact: a white-hot flash, an energy burst, a spray of falling sparks, a ground shockwave, lingering
## smoke and a light pulse. scale 1 suits a dagger hit.
func impact(position: Vector3, color: Color, scale: float, smoke_color = null) -> void:
	var part := _holder(position)
	color = vivid(color)
	var hot := _lighten(color, 0.3)
	_emitter(part, {
		"Texture": TEXTURES.Flare, "Lifetime": FxLib.nr(0.16), "Size": FxLib.seq(0, 2 * scale, 0.3, 5 * scale, 1, 4 * scale),
		"Transparency": FxLib.seq(0, 0.1, 0.4, 0.35, 1, 1), "Color": FxLib.cseq(hot), "ZOffset": 2.0,
	}).emit(1)
	_emitter(part, {
		"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "Lifetime": FxLib.nr(0.35, 0.55),
		"Size": FxLib.seq(0, 2 * scale, 1, 5 * scale), "Transparency": FxLib.seq(0, 0.25, 1, 1), "Color": FxLib.cseq(hot, color),
		"Speed": FxLib.nr(4 * scale, 9 * scale), "SpreadAngle": Vector2(180, 180), "Drag": 7.0, "RotSpeed": FxLib.nr(-90, 90),
	}).emit(6)
	_emitter(part, {
		"Texture": TEXTURES.Spark, "Orientation": "VelocityParallel", "Lifetime": FxLib.nr(0.25, 0.5),
		"Size": FxLib.seq(0, 1.1 * scale, 1, 0), "Color": FxLib.cseq(hot), "Speed": FxLib.nr(14 * scale, 28 * scale),
		"SpreadAngle": Vector2(180, 180), "Acceleration": Vector3(0, -35, 0), "Drag": 4.0, "Rotation": FxLib.nr(0),
	}).emit(roundi(16 * scale))
	_emitter(part, {
		"Texture": TEXTURES.Shockwave, "Orientation": "VelocityPerpendicular", "EmissionDirection": "Top",
		"Speed": FxLib.nr(0.01), "Lifetime": FxLib.nr(0.32), "Size": FxLib.seq(0, 1 * scale, 1, 9 * scale),
		"Transparency": FxLib.seq(0, 0.2, 0.6, 0.45, 1, 1), "Color": FxLib.cseq(color),
	}).emit(1)
	_emitter(part, {
		"Texture": TEXTURES.Smoke, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "LightEmission": 0.0,
		"Brightness": 1.0, "Lifetime": FxLib.nr(0.7, 1), "Size": FxLib.seq(0, 2.5 * scale, 1, 6 * scale),
		"Transparency": FxLib.seq(0, 0.35, 1, 1),
		"Color": FxLib.cseq(smoke_color if smoke_color != null else color.lerp(Color(0, 0, 0), 0.6)),
		"Speed": FxLib.nr(1, 2.5), "SpreadAngle": Vector2(180, 180), "Drag": 2.0, "RotSpeed": FxLib.nr(-40, 40), "ZOffset": -1.0,
	}).emit(3)
	var light := fx.light(part, {"Color": color, "Range": 14 * scale, "Brightness": 4.0})
	fx.tween(light, 0.35, {"brightness": 0.0}, "Quad", "Out")
	fx.debris(part, 1.2)


# Small one-shot helpers shared by the effects below.
func _emit_wisps(part: Node3D, color: Color, count: int, size: float, speed: float, lifetime: float) -> void:
	_emitter(part, {
		"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot",
		"Lifetime": FxLib.nr(lifetime * 0.8, lifetime * 1.2), "Size": FxLib.seq(0, size, 1, size * 2),
		"Transparency": FxLib.seq(0, 0.25, 1, 1), "Color": FxLib.cseq(_lighten(color, 0.3), color),
		"Speed": FxLib.nr(speed * 0.5, speed), "SpreadAngle": Vector2(180, 180), "Drag": 5.0, "RotSpeed": FxLib.nr(-90, 90),
	}).emit(count)


func _emit_sparks(part: Node3D, color: Color, count: int, speed: float, gravity: float) -> void:
	_emitter(part, {
		"Texture": TEXTURES.Spark, "Orientation": "VelocityParallel", "Lifetime": FxLib.nr(0.2, 0.45),
		"Size": FxLib.seq(0, 1, 1, 0), "Color": FxLib.cseq(_lighten(color, 0.3)), "Speed": FxLib.nr(speed * 0.5, speed),
		"SpreadAngle": Vector2(180, 180), "Acceleration": Vector3(0, -gravity, 0), "Drag": 4.0, "Rotation": FxLib.nr(0),
	}).emit(count)


func _emit_smoke(part: Node3D, color: Color, count: int, size: float, lifetime: float) -> void:
	_emitter(part, {
		"Texture": TEXTURES.Smoke, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "LightEmission": 0.0,
		"Lifetime": FxLib.nr(lifetime * 0.8, lifetime * 1.2), "Size": FxLib.seq(0, size, 1, size * 2.2),
		"Transparency": FxLib.seq(0, 0.3, 1, 1), "Color": FxLib.cseq(color), "Speed": FxLib.nr(0.8, 2.2),
		"SpreadAngle": Vector2(180, 180), "Drag": 2.0, "RotSpeed": FxLib.nr(-40, 40), "ZOffset": -1.0,
	}).emit(count)


func _flash(part: Node3D, color: Color, size: float, lifetime: float) -> void:
	_emitter(part, {
		"Texture": TEXTURES.Flare, "Lifetime": FxLib.nr(lifetime), "Size": FxLib.seq(0, size * 0.4, 0.3, size, 1, size * 0.8),
		"Transparency": FxLib.seq(0, 0.1, 0.4, 0.35, 1, 1), "Color": FxLib.cseq(_lighten(color, 0.3)), "ZOffset": 2.0,
	}).emit(1)


func _pulse_light(part: Node3D, color: Color, light_range: float, brightness: float, time: float) -> void:
	var light := fx.light(part, {"Color": color, "Range": light_range, "Brightness": brightness})
	fx.tween(light, time, {"brightness": 0.0}, "Quad", "Out")


## A puff of smoke shot through with energy: blinks, vanishing, fizzled casts.
func poof(position: Vector3, color: Color, scale: float, smoke_color: Color) -> void:
	color = vivid(color)
	var part := _holder(position)
	_flash(part, color, 3.5 * scale, 0.16)
	_emit_wisps(part, color, roundi(5 * scale + 1), 1.8 * scale, 6 * scale, 0.45)
	_emit_smoke(part, smoke_color, roundi(4 * scale + 1), 2.4 * scale, 0.8)
	_emit_sparks(part, color, roundi(8 * scale), 12 * scale, 20)
	_pulse_light(part, color, 10 * scale, 3, 0.3)
	fx.debris(part, 1.3)


## Large ground strike (Earthshatter, Astral Barrage, Nightfall's arrival): an impact at the centre plus
## energy, sparks and smoke spread across the whole area and a wide shockwave.
func nova(position: Vector3, color: Color, radius: float, smoke_color: Color) -> void:
	impact(position, color, clampf(radius / 3.0, 0.8, 2.5), smoke_color)
	color = vivid(color)
	var area := _holder(position)
	area.size = Vector3(radius * 1.6, 0.5, radius * 1.6)
	var wisps := _emitter(area, {
		"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "Shape": "Box",
		"EmissionDirection": "Top", "Lifetime": FxLib.nr(0.4, 0.7), "Size": FxLib.seq(0, 2, 1, 4),
		"Transparency": FxLib.seq(0, 0.3, 1, 1), "Color": FxLib.cseq(_lighten(color, 0.3), color),
		"Speed": FxLib.nr(2, 6), "SpreadAngle": Vector2(25, 25), "Drag": 3.0,
	})
	wisps.emit(roundi(radius * 1.6))
	_emitter(area, {
		"Texture": TEXTURES.Spark, "Orientation": "VelocityParallel", "Shape": "Box", "EmissionDirection": "Top",
		"Lifetime": FxLib.nr(0.3, 0.6), "Size": FxLib.seq(0, 1.2, 1, 0), "Color": FxLib.cseq(_lighten(color, 0.3)),
		"Speed": FxLib.nr(10, 22), "SpreadAngle": Vector2(30, 30), "Acceleration": Vector3(0, -40, 0), "Rotation": FxLib.nr(0),
	}).emit(roundi(radius * 3))
	_emitter(area, {
		"Texture": TEXTURES.Smoke, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "LightEmission": 0.0,
		"Shape": "Box", "EmissionDirection": "Top", "Lifetime": FxLib.nr(0.8, 1.3), "Size": FxLib.seq(0, 3, 1, 7),
		"Transparency": FxLib.seq(0, 0.35, 1, 1), "Color": FxLib.cseq(smoke_color), "Speed": FxLib.nr(1, 3),
		"Drag": 1.5, "RotSpeed": FxLib.nr(-30, 30), "ZOffset": -1.0,
	}).emit(roundi(radius * 0.8))
	_emitter(area, {
		"Texture": TEXTURES.Shockwave, "Orientation": "VelocityPerpendicular", "EmissionDirection": "Top", "Shape": "Box",
		"Speed": FxLib.nr(0.01), "Lifetime": FxLib.nr(0.45), "Size": FxLib.seq(0, radius * 0.6, 1, radius * 2.6),
		"Transparency": FxLib.seq(0, 0.15, 0.6, 0.4, 1, 1), "Color": FxLib.cseq(color),
	}).emit(1)
	_pulse_light(area, color, radius * 3, 5, 0.5)
	fx.debris(area, 1.6)


## Melee swing: energy sweeps across the arc in quick steps, throwing sparks outward.
func slash(origin: Vector3, direction: Vector3, range_: float, angle: float, color: Color, smoke_color = null) -> void:
	var flat := Vector3(direction.x, 0, direction.z)
	if flat.length() < 0.01:
		return
	color = vivid(color)
	flat = flat.normalized()
	var steps := maxi(ceili(angle / 15.0), 4)
	var radius := range_ * 0.7
	var facing := FxLib.look_at(origin, origin + flat)
	for i in range(steps):
		var yaw := deg_to_rad(-angle / 2.0 + angle * (i + 0.5) / steps)
		var outward := FxLib.look(facing * FxLib.angles(0, -yaw, 0))
		var tangent := outward.cross(Vector3.UP)
		var point := origin + outward * radius
		fx.later(0.12 * i / steps, func():
			var part := _holder(point)
			part.cframe = FxLib.look_at(point, point + tangent)
			var wisps := _emitter(part, {
				"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "EmissionDirection": "Front",
				"Lifetime": FxLib.nr(0.2, 0.32), "Size": FxLib.seq(0, range_ * 0.35, 1, range_ * 0.55),
				"Transparency": FxLib.seq(0, 0.2, 1, 1), "Color": FxLib.cseq(_lighten(color, 0.35), color),
				"Speed": FxLib.nr(6, 10), "SpreadAngle": Vector2(15, 15), "Drag": 8.0,
			})
			var sparks := _emitter(part, {
				"Texture": TEXTURES.Spark, "Orientation": "VelocityParallel", "Lifetime": FxLib.nr(0.15, 0.3),
				"Size": FxLib.seq(0, 0.9, 1, 0), "Color": FxLib.cseq(_lighten(color, 0.3)), "Speed": FxLib.nr(10, 18),
				"SpreadAngle": Vector2(25, 25), "Drag": 4.0, "Rotation": FxLib.nr(0),
			})
			part.cframe = FxLib.look_at(point, point + outward)
			# Roblox's Emit spawns on the next simulation step, after the turn above, so the wisps (emitted
			# first in the Luau) also leave the facing-outward part: they burst outward with the sparks.
			wisps.emit(2)
			sparks.set_prop("EmissionDirection", "Front")
			sparks.emit(2)
			if smoke_color != null:
				_emit_smoke(part, smoke_color, 1, 1.6, 0.6)
			fx.debris(part, 1.0))
	var center := _holder(origin + flat * radius * 0.6)
	_pulse_light(center, color, range_ * 1.6, 3, 0.25)
	fx.debris(center, 0.4)


## A dash or knockback path: energy and smoke left along it, front to back.
func streak(from: Vector3, to: Vector3, color, smoke_color: Color) -> void:
	var has_color: bool = color != null
	var bright: Color = vivid(color) if has_color else Color.WHITE
	var length := (to - from).length()
	var steps := clampi(floori(length / 1.6), 2, 10)
	for i in range(steps + 1):
		var point := from.lerp(to, float(i) / steps)
		fx.later(0.02 * i, func():
			var part := _holder(point)
			if has_color:
				_emit_wisps(part, bright, 1, 1.6, 2, 0.35)
				if i % 2 == 0:
					_emit_sparks(part, bright, 1, 6, 10)
			_emit_smoke(part, smoke_color, 1, 1.4, 0.6)
			fx.debris(part, 1.0))


# ======================================================================= persistent effects
# Persistent effects return a handle; the caller moves them each frame and stops them.

func stop(effect: Dictionary, linger: float) -> void:
	for e in effect.Emitters:
		if is_instance_valid(e):
			e.enabled = false
	if effect.get("Light") != null and is_instance_valid(effect.Light):
		effect.Light.visible = false
	fx.debris(effect.Part, linger)


## Cast wind-up: sparks streak inward to the hand while a core of light grows.
func new_gather(color: Color, position: Vector3) -> Dictionary:
	color = vivid(color)
	var part := _holder(position)
	part.size = Vector3.ONE * 4.5
	var converge := _emitter(part, {
		"Texture": TEXTURES.Spark, "Orientation": "VelocityParallel", "Shape": "Sphere", "ShapeStyle": "Surface",
		"ShapeInOut": "Inward", "Rate": 45.0, "Lifetime": FxLib.nr(0.28), "Speed": FxLib.nr(7, 8),
		"Size": FxLib.seq(0, 0.3, 0.6, 0.8, 1, 0.1), "Transparency": FxLib.seq(0, 1, 0.3, 0.1, 1, 0.3),
		"Color": FxLib.cseq(_lighten(color, 0.3)), "Rotation": FxLib.nr(0),
	})
	var swirl := _emitter(part, {
		"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "Shape": "Sphere",
		"ShapeStyle": "Surface", "ShapeInOut": "Inward", "Rate": 18.0, "Lifetime": FxLib.nr(0.3), "Speed": FxLib.nr(6),
		"Size": FxLib.seq(0, 1.6, 1, 0.6), "Transparency": FxLib.seq(0, 0.8, 0.5, 0.3, 1, 1), "Color": FxLib.cseq(color),
	})
	var core := _emitter(part, {
		"Texture": TEXTURES.Flare, "LockedToPart": true, "Rate": 35.0, "Lifetime": FxLib.nr(0.08),
		"Size": FxLib.seq(0, 0.6, 1, 0.5), "Color": FxLib.cseq(_lighten(color, 0.4)), "ZOffset": 1.0,
	})
	var light := fx.light(part, {"Color": color, "Range": 8.0, "Brightness": 1.0})
	return {"Part": part, "Emitters": [converge, swirl, core], "Light": light, "Core": core}


func update_gather(effect: Dictionary, position: Vector3, progress: float) -> void:
	if not is_instance_valid(effect.Part):
		return
	effect.Part.pos = position
	var size := 0.6 + 2.4 * progress
	effect.Core.set_prop("Size", FxLib.seq(0, size, 1, size * 0.85))
	effect.Light.brightness = 1 + 3 * progress


## Counter stance: a shimmering shell of energy around the combatant. Move its Part.
func new_shell(color: Color, position: Vector3, diameter: float) -> Dictionary:
	color = vivid(color)
	var part := _holder(position)
	part.size = Vector3.ONE * diameter
	var shimmer := _emitter(part, {
		"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "Shape": "Sphere",
		"ShapeStyle": "Surface", "LockedToPart": true, "Rate": 45.0, "Lifetime": FxLib.nr(0.25, 0.4), "Speed": FxLib.nr(0),
		"Size": FxLib.seq(0, 1.2, 1, 2), "Transparency": FxLib.seq(0, 0.45, 1, 1), "Color": FxLib.cseq(_lighten(color, 0.3), color),
	})
	var motes := _emitter(part, {
		"Texture": TEXTURES.Flare, "Shape": "Sphere", "ShapeStyle": "Surface", "Rate": 20.0, "Lifetime": FxLib.nr(0.3, 0.5),
		"Speed": FxLib.nr(0.5, 1), "Size": FxLib.seq(0, 0.5, 1, 0), "Color": FxLib.cseq(_lighten(color, 0.4)),
	})
	var light := fx.light(part, {"Color": color, "Range": diameter * 1.6, "Brightness": 2.0})
	return {"Part": part, "Emitters": [shimmer, motes], "Light": light}


## Lingering zone (Nightfall): smoke rolling off the rim and energy drifting up inside.
func new_aura(position: Vector3, radius: float, color: Color, smoke_color: Color) -> Dictionary:
	color = vivid(color)
	var part := _holder(position)
	part.size = Vector3(radius * 2, 0.4, radius * 2)
	part.cframe = FxLib.cf(position)
	var rim := _emitter(part, {
		"Texture": TEXTURES.Smoke, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "LightEmission": 0.0,
		"Shape": "Cylinder", "ShapeStyle": "Surface", "Rate": radius * 3, "Lifetime": FxLib.nr(1, 1.6),
		"Speed": FxLib.nr(0.3, 1), "Acceleration": Vector3(0, 1.5, 0), "Size": FxLib.seq(0, 3, 1, 6),
		"Transparency": FxLib.seq(0, 1, 0.25, 0.4, 1, 1), "Color": FxLib.cseq(smoke_color), "RotSpeed": FxLib.nr(-20, 20),
	})
	# Zone colours tend to be dark (Nightfall); lift them so the energy reads against the floor.
	var inside := _emitter(part, {
		"Texture": TEXTURES.Wisp, "FlipbookLayout": "Grid4x4", "FlipbookMode": "OneShot", "Shape": "Cylinder",
		"ShapeStyle": "Volume", "Rate": radius * 1.2, "Lifetime": FxLib.nr(0.8, 1.2), "Speed": FxLib.nr(0.5, 1.5),
		"EmissionDirection": "Top", "Size": FxLib.seq(0, 1.5, 1, 3), "Transparency": FxLib.seq(0, 1, 0.3, 0.4, 1, 1),
		"Color": FxLib.cseq(_lighten(color, 0.4), color),
	})
	var light := fx.light(part, {"Color": color, "Range": radius * 1.5, "Brightness": 1.5})
	return {"Part": part, "Emitters": [rim, inside], "Light": light}


## A glowing bolt that falls from the sky onto a point over `duration`: the warning for area strikes. The
## landing itself is a separate nova.
func comet(from: Vector3, to: Vector3, duration: float, color: Color) -> void:
	var projectile := new_projectile(color, 0.9, from)
	place_projectile(projectile, from, to - from)
	fx.tween(projectile.Part, duration, {"cframe": FxLib.look_at(to, to + (to - from))}, "Quad", "In")
	fx.later(duration, func(): end_projectile(projectile, to))
