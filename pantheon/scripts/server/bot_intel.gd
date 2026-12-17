class_name BotIntel
extends RefCounted
## What the AI bots (BotService) can read about telegraphed danger (port of BotIntel): every warned area
## that is about to hit (strike telegraphs, leap landings, whirlpools, a burrow surfacing, wind-ups of
## area casts and long cones, damaging zones), as a circle that resolves at EndsAt. The handlers that warn
## players warn bots here too, so bots dodge what a player could see coming, and nothing more.

var _dangers: Array = [] # [{Id, Position, Radius, EndsAt (Sched.clock()), TeamId}]
# Skillshot lanes being wound up (every player sees the wind-up's cast indicator): they run from the caster along its live
# facing, so they are read from the caster each time. [{Id, Caster, HalfWidth, Length, StartedAt, EndsAt, TeamId}]
var _lanes: Array = []
var _next_id := 0


## Marks a circle of `radius` round `position` (planar) as about to be hit, for `duration` seconds, by an
## effect of `caster`'s team (bots ignore their own team's).
func mark(caster, position: Vector3, radius: float, duration: float) -> void:
	if duration <= 0.0 or radius <= 0.0:
		return
	_next_id += 1
	_dangers.append({
		"Id": _next_id,
		"Position": Vector3(position.x, 0.0, position.z),
		"Radius": radius,
		"EndsAt": Sched.clock() + duration,
		"TeamId": caster.team if is_instance_valid(caster) else "",
	})


## Marks the lane of a skillshot being wound up by `caster`: `half_width` either side of its aim, `length` long,
## until it releases (`duration`).
func mark_lane(caster, half_width: float, length: float, duration: float) -> void:
	if duration <= 0.0 or not is_instance_valid(caster):
		return
	_next_id += 1
	var now := Sched.clock()
	_lanes.append({"Id": _next_id, "Caster": caster, "HalfWidth": half_width, "Length": length, "StartedAt": now,
		"EndsAt": now + duration, "TeamId": caster.team})


## The skillshot lanes still winding up.
func lanes() -> Array:
	var now := Sched.clock()
	if not _lanes.is_empty():
		_lanes = _lanes.filter(func(l): return l.EndsAt > now and is_instance_valid(l.Caster))
	return _lanes


## The warned areas still pending.
func dangers() -> Array:
	var now := Sched.clock()
	if not _dangers.is_empty():
		_dangers = _dangers.filter(func(d): return d.EndsAt > now)
	return _dangers


func clear() -> void:
	_dangers.clear()
	_lanes.clear()
