class_name SkadiLogic
extends RefCounted
## Skadi, the Frostcaller: the ice ground every peer reads the same way (server, players' own clients, bots).
##
## Ice areas replicate as the caster's attr "IceAreas" = [[x, z, radius, ends_at (Net.now())], ...] (SkadiService
## writes it): the Glacial Shard patch, the Avalanche Step trail (a row of circles) and the Fimbulwinter blizzard.
##   Enemies on ice SLIDE: their velocity only eases toward what they want (Combatant._physics_process calls
##   ground_velocity), so starting, stopping and turning are sluggish: ENEMY_GRIP per second, never faster than
##   they could walk (a stun stops them at once: MoveSpeed 0).
##   Skadi on her own ice moves SELF_SPEED faster (SkadiService sets StateService's ground multiplier).
##   Glide from ice: Dash.Distance becomes Glide.IceDistance (dash_definition, read by DashCtl and the server).
##   Avalanche Step dashes AWAY from the cursor (Dash.Away: dash_direction).

const ENEMY_GRIP := 3.2 # 1/s: how fast an enemy's velocity catches up with what they want while on Skadi's ice
const SELF_SPEED := 1.25

static var _frame := -1
static var _areas: Array = [] # [[x, z, r, ends, team, owner cid]] for this physics frame


static func _now() -> float:
	return Net.now()


## Every live ice area this frame: [[x, z, r, ends, team, owner cid], ...] (cached per physics frame).
static func areas() -> Array:
	var f := Engine.get_physics_frames()
	if f == _frame:
		return _areas
	_frame = f
	_areas = []
	var world = ArenaQuery.world
	if world == null or not is_instance_valid(world):
		return _areas
	var now := _now()
	for c in world.combatant_list():
		if c.champion_id != "Skadi":
			continue
		var list = c.get_attr("IceAreas")
		if not (list is Array):
			continue
		for a in list:
			if a is Array and a.size() >= 4 and float(a[3]) > now:
				_areas.append([float(a[0]), float(a[1]), float(a[2]), float(a[3]), c.team, c.cid])
	return _areas


## Whether `pos` is on ice: owner_cid > 0 only that Skadi's ice; team != "" only ice of that team (else any).
static func on_ice(pos: Vector3, owner_cid := 0, team := "") -> bool:
	for a in areas():
		if owner_cid > 0 and int(a[5]) != owner_cid:
			continue
		if team != "" and a[4] != team:
			continue
		var dx: float = pos.x - float(a[0])
		var dz: float = pos.z - float(a[1])
		if dx * dx + dz * dz <= float(a[2]) * float(a[2]):
			return true
	return false


## Whether `c` stands on an enemy Skadi's ice (it slides).
static func on_enemy_ice(c) -> bool:
	if _areas.is_empty() and _frame == Engine.get_physics_frames():
		return false
	for a in areas():
		if a[4] == c.team:
			continue
		var dx: float = c.global_position.x - float(a[0])
		var dz: float = c.global_position.z - float(a[1])
		if dx * dx + dz * dz <= float(a[2]) * float(a[2]):
			return true
	return false


## The velocity a simulated body actually moves at this frame, given the one it wants: on an enemy's ice it eases
## toward `wanted` (momentum), capped at the body's walk speed; anywhere else it is `wanted` at once.
static func ground_velocity(c, wanted: Vector3, dt: float) -> Vector3:
	if c.get_attr("Summon", false) == true or not on_enemy_ice(c):
		c.slide_velocity = wanted
		return wanted
	var cap := maxf(float(c.get_attr("MoveSpeed", 0.0)), 0.0)
	if cap <= 0.01:
		c.slide_velocity = Vector3.ZERO
		return Vector3.ZERO
	var v: Vector3 = c.slide_velocity.lerp(wanted, 1.0 - exp(-ENEMY_GRIP * dt))
	if v.length() > cap:
		v = v.normalized() * cap
	c.slide_velocity = v
	return v


## A dash's direction: Avalanche Step goes directly away from the cursor.
static func dash_direction(definition: Dictionary, direction: Vector3) -> Vector3:
	if definition.has("Dash") and definition.Dash.get("Away", false):
		return -direction
	return direction


## Glide from ice: the long version (Glide.IceDistance in Glide.IceDuration). Returns the definition to dash with.
static func dash_definition(definition: Dictionary, caster, origin: Vector3) -> Dictionary:
	var glide = definition.get("Glide")
	if not (glide is Dictionary) or caster == null or not is_instance_valid(caster):
		return definition
	if not on_ice(origin, 0, caster.team):
		return definition
	var d := definition.duplicate(true)
	d.Dash.Distance = float(glide.IceDistance)
	d.Dash.Duration = float(glide.get("IceDuration", d.Dash.Duration))
	d["OnIce"] = true
	return d
