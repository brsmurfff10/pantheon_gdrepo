class_name KhepriService
extends RefCounted
## Khepri, the Dunewarden (tank): the parts of his kit no generic handler covers (AbilityHandlers routes here).
##
## Sand Armour (passive, champions.json Khepri.Passive): every Interval seconds without taking damage he gains an
## Amount shield (a CombatService shield layer granted by himself, so what it absorbs counts as Protection), up to
## Max. Any damage restarts the clock. Replicated as attr "SandArmour" (plate level 0..2) + SandArmour events.
## Scarab Maul: a plain Cone combo (the 2nd step's OnHit.Knockback); Sand Surge: a DirectionalDash with
## Collide.Carry (the first enemy met is driven Carry.Distance along with him).
## Sandwall (Barrier + Sandwall): a curved wall of Length studs (an arc of Radius, bowing away from him) at the
## target point, square to his aim, for Duration: ability-wall geometry (Config.LAYER_ABILITY_WALL), so it stops
## movement, dashes, projectiles and sight for both teams. Anyone on its line is pushed off to their side first;
## enemies there are knocked up (Stunned Knockup s).
## Dune Shell (SelfBuff + DuneShell): Duration s of Reduction less damage taken, allies within Radius take
## AllyReduction less (a CombatService damage filter); the damage prevented is his Protection.
## Sinkhole (GroundArea + Sinkhole): after Delay a pit of Radius for Duration; every TICK enemies inside are
## dragged Pull studs/s toward the centre, Slowed (Slow) and take DamagePerSecond.
## Rolling Sun (SelfBuff + RollingSun): Duration s rolling (status Rolling: no other abilities) at Speed, steering
## toward the cursor (TurnRate rad/s; players' clients steer their own body, the server steers bots and dummies),
## Unstoppable (no crowd control, no forced movement). Each enemy within Radius is hit once per roll: Damage,
## knocked aside Knock studs and Stunned Stun s.
##
## Events: SandArmour, SandwallRaised, SandwallLowered, KnockedUp, DuneShell, DuneShellEnded, SinkholeMarked,
## SinkholeOpened, SinkholeClosed, RollStarted, RollHit, RollEnded.

const TICK := 0.1
const LONG := 100000.0 # the passive shield lasts until it is broken

var server
var _armour: Dictionary = {} # cid -> {Next, Layers, Level}
var _shells: Dictionary = {} # caster cid -> {Caster, Until, Self, Ally, Radius}
var _pits: Dictionary = {} # id -> {Id, Caster, Position, Radius, Until, Definition, Slowed, Dragged}
var _walls: Dictionary = {} # id -> {Body, Centre, Radius, From, To, Until}
var _rolls: Dictionary = {} # caster cid -> {Until, Heading, Hit, Settings, Definition}
var _next_id := 0


func _init(owner_server) -> void:
	server = owner_server
	server.combat.damage_filters.append(_filter)
	server.combat.damaged_listeners.append(_on_damaged)
	server.combat.died_listeners.append(_on_died)
	var tick := func():
		_tick()
		return true
	server.sched.every(TICK, tick, TICK)


func _combat() -> CombatService:
	return server.combat


static func _now() -> float:
	return Sched.clock()


func _floor(v: Vector3) -> Vector3:
	return Vector3(v.x, Config.ARENA.FloorY, v.z)


func _enemy(caster, c) -> bool:
	return is_instance_valid(c) and c.alive and c != caster and c.get_attr("Objective", false) != true \
		and _combat().can_affect(caster, c, "Enemies") and not server.state.has(c, "Burrowed")


func _new_id() -> int:
	_next_id += 1
	return _next_id


# ------------------------------------------------------------------ Sand Armour (passive)

func _passive() -> Dictionary:
	return Defs.champion("Khepri").get("Passive", {"Interval": 5, "Amount": 20, "Max": 40})


## The passive shield he wears now (what is left of its layers, never more than his Shield).
func armour(c) -> float:
	if not is_instance_valid(c):
		return 0.0
	var entry = _armour.get(c.cid)
	if entry == null:
		return 0.0
	var left := 0.0
	for layer in entry.Layers:
		left += maxf(float(layer.Amount), 0.0)
	return minf(left, float(c.get_attr("Shield", 0.0)))


func armour_level(c) -> int:
	return int(ceil(armour(c) / float(_passive().Amount) - 0.001))


func _refresh_level(c) -> void:
	var entry = _armour.get(c.cid)
	if entry == null:
		return
	var layers := []
	for layer in entry.Layers:
		if float(layer.Amount) > 0.001:
			layers.append(layer)
	entry.Layers = layers
	var level := armour_level(c)
	if level != entry.Level:
		Net.event("SandArmour", {"Caster": c.cid, "Level": level, "Prev": entry.Level, "Shield": armour(c)})
		entry.Level = level
		c.set_attr("SandArmour", level if level > 0 else null)


func _tick_armour(now: float) -> void:
	var passive := _passive()
	for c in _combat().combatants():
		if c.champion_id != "Khepri" or not c.alive:
			continue
		var entry = _armour.get(c.cid)
		if entry == null:
			entry = {"Next": now + float(passive.Interval), "Layers": [], "Level": 0}
			_armour[c.cid] = entry
		if now >= entry.Next:
			entry.Next = now + float(passive.Interval)
			var give := minf(float(passive.Amount), float(passive.Max) - armour(c))
			if give > 0.5:
				var layer: Dictionary = _combat().add_shield(c, give, LONG, c)
				if not layer.is_empty():
					entry.Layers.append(layer)
		_refresh_level(c)


func _on_damaged(target, amount: float, _source, _ability_id) -> void:
	if not is_instance_valid(target) or target.champion_id != "Khepri" or amount <= 0.0:
		return
	var entry = _armour.get(target.cid)
	if entry != null:
		entry.Next = _now() + float(_passive().Interval)
		_refresh_level(target)


func _on_died(c, _killer) -> void:
	if not is_instance_valid(c):
		return
	if _armour.has(c.cid):
		_armour.erase(c.cid)
		c.set_attr("SandArmour", null)
	_shells.erase(c.cid)
	if _rolls.has(c.cid):
		_end_roll(c, "Died")


# ------------------------------------------------------------------ Dune Shell

func shell(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.DuneShell
	var entry := {"Caster": caster, "Until": _now() + float(settings.Duration), "Self": float(settings.Reduction),
		"Ally": float(settings.AllyReduction), "Radius": float(settings.Radius)}
	_shells[caster.cid] = entry
	var allies := []
	for c in _combat().combatants():
		if c != caster and c.alive and c.get_attr("Objective", false) != true and _combat().can_affect(caster, c, "Allies") \
				and Geo.flat(c.global_position - caster.global_position).length() <= entry.Radius + Config.COMBAT.HitboxRadius * 0.5:
			allies.append(c.cid)
	Net.event("DuneShell", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": float(settings.Duration),
		"Radius": entry.Radius, "Allies": allies})
	server.sched.delay(float(settings.Duration), func():
		if is_same(_shells.get(caster.cid), entry):
			_shells.erase(caster.cid)
			Net.event("DuneShellEnded", {"Caster": caster.cid}))


func shelled(c) -> bool:
	return is_instance_valid(c) and _shells.has(c.cid) and _now() <= float(_shells[c.cid].Until)


## How much less damage `target` takes now (0 if none) and whose shell gives it: [fraction, giver].
func reduction(target) -> Array:
	var best := 0.0
	var giver = null
	var now := _now()
	for entry in _shells.values():
		var caster = entry.Caster
		if not is_instance_valid(caster) or not caster.alive or now > float(entry.Until):
			continue
		var r := 0.0
		if target == caster:
			r = entry.Self
		elif target.team == caster.team and Geo.flat(target.global_position - caster.global_position).length() <= entry.Radius + Config.COMBAT.HitboxRadius * 0.5:
			r = entry.Ally
		if r > best:
			best = r
			giver = caster
	return [best, giver]


func _filter(target, amount: float, _source, _ability_id) -> float:
	if _shells.is_empty() or amount <= 0.0 or not is_instance_valid(target):
		return amount
	var found := reduction(target)
	if float(found[0]) <= 0.0:
		return amount
	var prevented: float = amount * float(found[0])
	_combat().record_protection(found[1], prevented, target)
	return amount - prevented


# ------------------------------------------------------------------ Sandwall

## The wall's arc for a target point and aim: {Centre (of curvature), Radius, From, To (angles), Position}.
static func wall_arc(point: Vector3, direction: Vector3, settings: Dictionary) -> Dictionary:
	var radius: float = float(settings.Radius)
	var half: float = float(settings.Length) / (2.0 * radius)
	var aim := Geo.flat(direction).normalized() if Geo.flat(direction).length() > 0.01 else Vector3.RIGHT
	var centre := point - aim * radius
	var base := atan2(aim.z, aim.x)
	return {"Centre": Vector3(centre.x, point.y, centre.z), "Radius": radius, "From": base - half, "To": base + half, "Position": point}


## Whether `p` lies within `band` of the arc's line (and its angular span, with a little slack).
static func on_arc(arc: Dictionary, p: Vector3, band: float) -> bool:
	var offset := Geo.flat(p - arc.Centre)
	var d := offset.length()
	if absf(d - float(arc.Radius)) > band:
		return false
	var a := atan2(offset.z, offset.x)
	var mid: float = (float(arc.From) + float(arc.To)) * 0.5
	var rel := wrapf(a - mid, -PI, PI)
	var slack: float = band / maxf(float(arc.Radius), 0.1)
	return absf(rel) <= (float(arc.To) - float(arc.From)) * 0.5 + slack


## Box segments along the arc (shared by the server body and every joined client's copy, see Effects).
static func wall_body(arc: Dictionary, segments: int, height: float, thickness: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = Config.LAYER_ABILITY_WALL
	body.collision_mask = 0
	var radius: float = float(arc.Radius)
	var span: float = float(arc.To) - float(arc.From)
	var chord: float = 2.0 * radius * sin(span / segments / 2.0) + thickness * 0.5
	var centre: Vector3 = arc.Centre
	for i in range(segments):
		var angle: float = float(arc.From) + (i + 0.5) / segments * span
		var position := Vector3(centre.x + cos(angle) * radius, Config.ARENA.FloorY + height / 2.0, centre.z + sin(angle) * radius)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(chord, height, thickness)
		shape.shape = box
		shape.transform = Transform3D(Basis.looking_at(Geo.flat_unit(Vector3(centre.x, position.y, centre.z) - position), Vector3.UP), position)
		body.add_child(shape)
	return body


func sandwall(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var wall_def: Dictionary = definition.Barrier
	var settings: Dictionary = wall_def.Sandwall
	var duration: float = float(wall_def.Duration)
	var point := _floor(context.TargetPoint)
	var arc := wall_arc(point, context.Direction, settings)
	var id := _new_id()
	var thickness: float = float(settings.Thickness)
	var band: float = thickness / 2.0 + Config.COMBAT.CharacterRadius + 0.2
	var tossed := []
	for c in _combat().combatants():
		if not c.alive or c.get_attr("Objective", false) == true or not on_arc(arc, c.global_position, band):
			continue
		var offset := Geo.flat(c.global_position - arc.Centre)
		var distance := offset.length()
		var out := offset.normalized() if distance > 0.05 else Geo.flat_unit(context.Direction, Vector3.RIGHT)
		var inward: bool = distance < float(arc.Radius)
		var goal: float = float(arc.Radius) - band - 0.1 if inward else float(arc.Radius) + band + 0.1
		server.forced.push(c, -out if inward else out, absf(goal - distance), 0.12)
		if _enemy(caster, c) and _combat().apply_status(caster, c, "Stunned", float(settings.Knockup)):
			tossed.append(c.cid)
			Net.event("KnockedUp", {"Target": c.cid, "Source": caster.cid, "AbilityId": definition.Id, "Duration": float(settings.Knockup), "Position": c.global_position})
	var segments := int(settings.Segments)
	var height: float = float(settings.Height)
	var body := wall_body(arc, segments, height, thickness)
	body.name = "Sandwall%d" % id
	var entry := {"Body": body, "Arc": arc, "Until": _now() + duration, "Up": true}
	_walls[id] = entry
	Net.event("SandwallRaised", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": point,
		"Centre": arc.Centre, "Radius": arc.Radius, "From": arc.From, "To": arc.To, "Segments": segments, "Height": height,
		"Thickness": thickness, "Duration": duration, "Direction": Geo.flat_unit(context.Direction, Vector3.RIGHT), "Tossed": tossed})
	# solid once the pushes have cleared its line (joined clients raise their own copy from SandwallRaised)
	server.sched.delay(0.15, func():
		if entry.Up:
			server.world.ability_walls.add_child(body))
	server.sched.delay(duration, func():
		entry.Up = false
		_walls.erase(id)
		if is_instance_valid(body):
			body.queue_free()
		Net.event("SandwallLowered", {"Id": id, "Caster": caster.cid if is_instance_valid(caster) else 0}))


## The standing walls: [{Arc, Until}] (bots, tests).
func walls() -> Array:
	return _walls.values()


# ------------------------------------------------------------------ Sinkhole

func sinkhole(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.Sinkhole
	var centre := _floor(context.TargetPoint)
	var id := _new_id()
	var delay: float = float(settings.Delay)
	var duration: float = float(settings.Duration)
	var radius: float = float(settings.Radius)
	Net.event("SinkholeMarked", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": radius,
		"Delay": delay, "Duration": duration})
	server.bot_intel.mark(caster, centre, radius, delay + duration)
	server.sched.delay(delay, func():
		if not _combat().is_alive(caster):
			Net.event("SinkholeClosed", {"Id": id, "Caster": caster.cid, "Reason": "Died"})
			return
		_pits[id] = {"Id": id, "Caster": caster, "Position": centre, "Radius": radius, "Until": _now() + duration,
			"Settings": settings, "Definition": definition, "Slowed": {}, "Dragged": {}}
		Net.event("SinkholeOpened", {"Id": id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": radius, "Duration": duration})
		server.sched.delay(duration, func():
			if _pits.erase(id):
				Net.event("SinkholeClosed", {"Id": id, "Caster": caster.cid, "Reason": "Expired"})))


## The open pits: [{Id, Position, Radius, Until}] (bots, tests).
func pits() -> Array:
	return _pits.values()


func _tick_pits(now: float) -> void:
	var combat := _combat()
	for entry in _pits.values():
		var caster = entry.Caster
		if not is_instance_valid(caster) or not caster.alive:
			continue
		var settings: Dictionary = entry.Settings
		var reach: float = entry.Radius + Config.COMBAT.HitboxRadius * 0.5
		for c in combat.combatants():
			if not _enemy(caster, c):
				continue
			var offset := Geo.flat(entry.Position - c.global_position)
			var distance := offset.length()
			if distance > reach:
				continue
			combat.apply_damage(c, float(settings.DamagePerSecond) * TICK, caster, entry.Definition.Id, entry.Definition.DamageType)
			if not combat.is_alive(c):
				continue
			var until: float = float(entry.Slowed.get(c.cid, 0.0))
			if until - now <= 0.25:
				var slow_for := TICK * 4.0
				if combat.apply_status(caster, c, "Slowed", slow_for):
					server.state.begin_slow(c, slow_for, float(settings.Slow))
					entry.Slowed[c.cid] = now + slow_for
			# the drag: a short push toward the centre every tick (a gentle continuous pull), credited as
			# crowd-control time but one disable per pit
			if distance > 0.9 and not server.state.has(c, "Invulnerable") and not server.state.has(c, "Unstoppable"):
				var step := minf(float(settings.Pull) * TICK, distance - 0.8)
				server.forced.push(c, offset / distance, step, TICK + 0.02)
				combat.record_disable(caster, c, TICK, not entry.Dragged.has(c.cid))
				entry.Dragged[c.cid] = true


# ------------------------------------------------------------------ Rolling Sun

func rolling(c) -> bool:
	return is_instance_valid(c) and _rolls.has(c.cid)


func roll(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var settings: Dictionary = definition.RollingSun
	var duration: float = float(settings.Duration)
	_combat().cleanse(caster) # unstoppable: whatever held him lets go
	server.state.apply(caster, "Unstoppable", duration)
	server.state.apply(caster, "Rolling", duration)
	caster.set_attr("RollSpeed", float(settings.Speed))
	caster.set_attr("RollTurn", float(settings.TurnRate))
	server.validation.grant_displacement(caster, float(settings.Speed) * duration + 4.0, duration + 1.0)
	var heading := Geo.flat_unit(context.Direction, caster.facing())
	_rolls[caster.cid] = {"Until": _now() + duration, "Heading": heading, "Hit": {}, "Settings": settings, "Definition": definition,
		"Aim": _floor(context.get("AimPoint", caster.global_position + heading * 10.0)), "Caster": caster}
	Net.event("RollStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": duration, "Position": caster.global_position,
		"Heading": heading, "Speed": float(settings.Speed)})
	server.sched.each_frame(func(dt):
		return _step_roll(caster, dt))


## A bot steers its roll toward `point` (its target), as a player's cursor does.
func steer(c, point: Vector3) -> void:
	if rolling(c):
		_rolls[c.cid].Aim = _floor(point)


func _server_steers(c: Combatant) -> bool:
	return c.peer_id == 0 or server.bots.is_bot(c)


func _step_roll(c: Combatant, dt: float) -> bool:
	var entry = _rolls.get(c.cid) if is_instance_valid(c) else null
	if entry == null:
		return false
	if not c.alive or _now() > float(entry.Until):
		_end_roll(c, "Expired")
		return false
	var settings: Dictionary = entry.Settings
	if _server_steers(c) and c.simulated:
		var want := Geo.flat(entry.Aim - c.global_position)
		if want.length() > 1.5:
			entry.Heading = _turn(entry.Heading, want.normalized(), float(settings.TurnRate) * dt)
		c.forced_velocity = entry.Heading * float(settings.Speed)
		c.forced_until = Sched.clock() + 0.1
		c.set_facing(entry.Heading)
	else:
		entry.Heading = c.facing() if Geo.flat(c.facing()).length() > 0.1 else entry.Heading
	var combat := _combat()
	var reach: float = float(settings.Radius) + Config.COMBAT.HitboxRadius * 0.5
	for t in combat.combatants():
		if entry.Hit.has(t.cid) or not _enemy(c, t):
			continue
		var offset := Geo.flat(t.global_position - c.global_position)
		if offset.length() > reach:
			continue
		entry.Hit[t.cid] = true
		var heading: Vector3 = entry.Heading
		var side := Vector3(-heading.z, 0.0, heading.x)
		if offset.dot(side) < 0.0:
			side = -side
		combat.apply_damage(t, float(settings.Damage), c, entry.Definition.Id, entry.Definition.DamageType)
		var stunned := false
		if combat.is_alive(t):
			if not server.state.has(t, "Invulnerable"):
				server.forced.push(t, (side * 0.85 + heading * 0.5).normalized(), float(settings.Knock), float(settings.KnockDuration), c)
			stunned = combat.apply_status(c, t, "Stunned", float(settings.Stun))
		Net.event("RollHit", {"Caster": c.cid, "Target": t.cid, "AbilityId": entry.Definition.Id, "Position": t.global_position,
			"Direction": side, "Stunned": stunned})
	return true


static func _turn(from: Vector3, to: Vector3, max_angle: float) -> Vector3:
	var a := atan2(from.z, from.x)
	var b := atan2(to.z, to.x)
	var d := wrapf(b - a, -PI, PI)
	var n := a + clampf(d, -max_angle, max_angle)
	return Vector3(cos(n), 0.0, sin(n))


func _end_roll(c: Combatant, reason: String) -> void:
	var entry = _rolls.get(c.cid)
	if entry == null:
		return
	_rolls.erase(c.cid)
	server.state.remove(c, "Rolling")
	server.state.remove(c, "Unstoppable")
	c.set_attr("RollSpeed", null)
	c.set_attr("RollTurn", null)
	if c.simulated and _server_steers(c):
		c.forced_until = 0.0
	Net.event("RollEnded", {"Caster": c.cid, "Position": c.global_position, "Heading": entry.Heading, "Reason": reason})


# ------------------------------------------------------------------ tick

func _tick() -> void:
	var now := _now()
	_tick_armour(now)
	if not _pits.is_empty():
		_tick_pits(now)
