class_name BotIntel
extends RefCounted
## What the AI bots (BotService) can read about telegraphed danger (port of BotIntel): every warned area
## that is about to hit (strike telegraphs, leap landings, whirlpools, a burrow surfacing, wind-ups of
## area casts and long cones, damaging zones), as a circle that resolves at EndsAt. The handlers that warn
## players warn bots here too, so bots dodge what a player could see coming, and nothing more.

var _dangers: Array = [] # [{Id, Position, Radius, EndsAt (Sched.clock()), TeamId}]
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


## The warned areas still pending.
func dangers() -> Array:
	var now := Sched.clock()
	if not _dangers.is_empty():
		_dangers = _dangers.filter(func(d): return d.EndsAt > now)
	return _dangers


func clear() -> void:
	_dangers.clear()
