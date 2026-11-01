class_name NightfallFx
extends RefCounted
## Nyx's Nightfall as the "Low Fog Pool" approved in Blender (ArenaVFX/Nyx/nightfall, variant 1): dense dark
## shadow fog hugging the ground across the zone, spreading out from Nyx when it is cast, slowly churning while
## it lasts, with a few mint motes drifting up through it. Port of NightfallFx.module.lua.
## The fog sprite is a flipbook rendered from a smoke simulation with the same settings (fog_sprite.py).

const FOG := "rbxassetid://120009489169857" # 4x4 flipbook, white, the patch fills ~half of each cell
const MOTE := "rbxassetid://107282696611538" # banded soft dot
const FOG_COLOR := Color8(30, 18, 52)
const FOG_EDGE := Color8(46, 32, 74)
const MINT := Color8(90, 255, 200)

var fx: FxWorld
var ready := false


func init(world: FxWorld) -> void:
	fx = world
	ready = true


func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {"Rate": 0.0, "LightInfluence": 0.0}
	for key in props:
		base[key] = props[key]
	return fx.emitter(parent, base)


func _fog_emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {
		"Texture": FOG,
		"FlipbookLayout": "Grid4x4",
		"FlipbookMode": "OneShot",
		"LightEmission": 0.0,
		"Brightness": 1.0,
		"Color": FxLib.cseq(FOG_EDGE, FOG_COLOR),
		"Orientation": "FacingCamera",
		"Rotation": FxLib.nr(0, 360),
		"RotSpeed": FxLib.nr(-12, 12),
	}
	for key in props:
		base[key] = props[key]
	return _emitter(parent, base)


# Pool = {Part, Emitters, Light}

## Starts the pool at `center` (floor level). Call stop when the zone ends.
func start(center: Vector3, radius: float) -> Dictionary:
	var part := fx.holder(FxLib.cf(center + Vector3(0, 0.25, 0)))
	part.name = "NightfallPool"
	part.size = Vector3(radius * 1.45, 0.2, radius * 1.45)

	# The cast: fog erupts from Nyx's feet and rolls outward to the pool's edge. These puffs stand up
	# (camera-facing), so they start above the floor and are drawn in front of it.
	var burst_holder := part.attachment(Vector3(0, 1.8, 0))
	var burst := _fog_emitter(burst_holder, {
		"EmissionDirection": "Top",
		"SpreadAngle": Vector2(180, 0), # a flat ring of directions around Nyx
		"Lifetime": FxLib.nr(0.9, 1.3),
		"Speed": FxLib.nr(12, 18),
		"Drag": 2.6,
		"Size": FxLib.seq(0, 6, 1, 13),
		"Transparency": FxLib.seq(0, 0.4, 0.5, 0.45, 1, 1),
		"ZOffset": 2.0,
	})
	burst.emit(24)

	# The pool: wide fog patches lying flat on the ground (moving straight up so they orient flat, barely
	# moving), overlapping across the area, churning as their flipbook plays.
	var flat := {
		"Shape": "Box",
		"ShapeStyle": "Volume",
		"Orientation": "VelocityPerpendicular",
		"EmissionDirection": "Top",
		"SpreadAngle": Vector2(0, 0),
		"Speed": FxLib.nr(0.05, 0.15),
	}
	var flat_fog := func(props: Dictionary) -> FxEmitter:
		for key in flat:
			props[key] = flat[key]
		return _fog_emitter(part, props)
	var pool: FxEmitter = flat_fog.call({
		"Rate": 44.0,
		"Lifetime": FxLib.nr(1.8, 2.4),
		"Size": FxLib.seq(0, 11, 1, 15),
		"Transparency": FxLib.seq(0, 0.3, 1, 1),
		"RotSpeed": FxLib.nr(-15, 15),
	})
	# A denser layer near the centre, where Nyx hides.
	var core: FxEmitter = flat_fog.call({
		"Rate": 8.0,
		"Lifetime": FxLib.nr(1.6, 2.2),
		"Size": FxLib.seq(0, 9, 1, 12),
		"Transparency": FxLib.seq(0, 0.3, 1, 1),
		"Color": FxLib.cseq(FOG_COLOR),
	})
	core.set_prop("Shape", "Disc")
	# Lay down the first flat patches at once so the pool is there as soon as the burst rolls out.
	pool.emit(26)
	core.emit(6)
	# Low drifting wisps standing just above the floor, so the pool has some height at its edges.
	var wisps := _fog_emitter(part, {
		"Shape": "Box",
		"ShapeStyle": "Volume",
		"Rate": 10.0,
		"Lifetime": FxLib.nr(1.6, 2.2),
		"Speed": FxLib.nr(0.4, 1.2),
		"SpreadAngle": Vector2(180, 180),
		"Size": FxLib.seq(0, 5, 1, 8),
		"Transparency": FxLib.seq(0, 0.55, 1, 1),
		"ZOffset": 1.5,
	})

	# Mint motes drifting up through the fog.
	var motes := _emitter(part, {
		"Texture": MOTE,
		"Shape": "Cylinder",
		"ShapeStyle": "Volume",
		"LightEmission": 1.0,
		"Brightness": 2.0,
		"Rate": 14.0,
		"Lifetime": FxLib.nr(1.4, 2.2),
		"Speed": FxLib.nr(0.3, 1),
		"EmissionDirection": "Top",
		"Acceleration": Vector3(0, 0.8, 0),
		"Size": FxLib.seq(0, 0, 0.2, 0.22, 0.8, 0.18, 1, 0),
		"Transparency": FxLib.seq(0, 0.2, 1, 1),
		"Color": FxLib.cseq(MINT),
		"ZOffset": 1.0,
	})

	var light := fx.light(part, {"Color": Color8(110, 60, 200), "Range": radius * 1.4, "Brightness": 0.0})
	fx.tween(light, 0.5, {"brightness": 0.8}, "Quad", "Out")

	return {"Part": part, "Emitters": [pool, core, wisps, motes], "Light": light}


## Ends the pool: stops feeding fog and lets the live patches dissolve on their own.
func stop(pool: Dictionary) -> void:
	for e in pool.Emitters:
		if is_instance_valid(e):
			e.enabled = false
	fx.tween(pool.Light, 1.0, {"brightness": 0.0}, "Quad", "Out")
	fx.debris(pool.Part, 2.6)
