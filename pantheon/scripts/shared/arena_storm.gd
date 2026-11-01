class_name ArenaStorm
extends RefCounted
## The closing storm's circle (port of Shared.Storm), for the server, the bots and the client. A storm is
## the Dictionary MatchService sends in MatchState.Storm: StartsAt / ClosedAt (server times, Net.now()),
## StartRadius / EndRadius and Centre. Before StartsAt the circle is the full start radius; it shrinks
## evenly to the end radius by ClosedAt and stays there. An empty Dictionary: no storm this round.


## "" (no storm), "Waiting", "Closing" or "Closed" at server time `t`.
static func phase(storm: Dictionary, t: float) -> String:
	if storm.is_empty():
		return ""
	if t < float(storm.StartsAt):
		return "Waiting"
	return "Closing" if t < float(storm.ClosedAt) else "Closed"


## Radius of the safe circle at server time `t`, or -1 with no storm.
static func radius_at(storm: Dictionary, t: float) -> float:
	if storm.is_empty():
		return -1.0
	var starts: float = storm.StartsAt
	var closed: float = storm.ClosedAt
	var alpha := clampf((t - starts) / maxf(closed - starts, 1e-3), 0.0, 1.0)
	return lerpf(float(storm.StartRadius), float(storm.EndRadius), alpha)


static func centre(storm: Dictionary) -> Vector3:
	return storm.get("Centre", Config.ARENA.Center)


## Whether `position` is in the storm (outside the safe circle) at server time `t`. Only once it closes:
## while Waiting nobody is outside.
static func is_outside(storm: Dictionary, position: Vector3, t: float) -> bool:
	var p := phase(storm, t)
	if p == "" or p == "Waiting":
		return false
	var c := centre(storm)
	return Vector2(position.x - c.x, position.z - c.z).length() > radius_at(storm, t)
