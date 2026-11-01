class_name LagCompensation
extends RefCounted
## Position history for every combatant, so melee hits and colliding dashes can be judged against where
## an attacker's client saw its targets (port of LagCompensation). A joined client draws others late (its
## round trip plus Net.INTERPOLATION_DELAY), so a swing that looked clean there can miss the server's
## current copy of a strafing target. Only positions rewind: statuses are always judged as they are now.
## The rewind is capped at Config.COMBAT.MaxRewind. The host's own player sees the present: no rewind.

const HISTORY := 1.0 # seconds of samples kept per combatant
const TELEPORT := 10.0 # studs between two samples that count as a teleport (not interpolated across)

var server
var _history: Dictionary = {} # cid -> [{At, Position}]


func _init(owner_server) -> void:
	server = owner_server


func record() -> void:
	var now := Sched.clock()
	var alive := {}
	for c in server.world.combatant_list():
		alive[c.cid] = true
		var samples: Array = _history.get(c.cid, [])
		_history[c.cid] = samples
		samples.append({"At": now, "Position": c.global_position})
		while samples.size() > 1 and samples[0].At < now - HISTORY:
			samples.pop_front()
	for cid in _history.keys():
		if not alive.has(cid):
			_history.erase(cid)


## Where the combatant was `ago` seconds ago (interpolated), or where it is now without history.
func position_at(c: Combatant, ago: float) -> Vector3:
	var samples: Array = _history.get(c.cid, [])
	if ago <= 0.0 or samples.is_empty():
		return c.global_position
	var at := Sched.clock() - ago
	if at <= samples[0].At:
		return samples[0].Position
	for i in range(samples.size() - 1, -1, -1):
		var sample: Dictionary = samples[i]
		if sample.At <= at:
			if i + 1 >= samples.size():
				return c.global_position
			var after: Dictionary = samples[i + 1]
			if sample.Position.distance_to(after.Position) > TELEPORT:
				return sample.Position if at - sample.At < after.At - at else after.Position
			return sample.Position.lerp(after.Position, (at - sample.At) / (after.At - sample.At))
	return c.global_position


func round_trip(peer: int) -> float:
	return Net.round_trip_of(peer)


## How far back the attacker saw others: round trip plus the interpolation delay, capped. Dummies and
## the host's own player see the present.
func rewind_for(peer: int) -> float:
	if peer <= 0 or peer == Net.my_id():
		return 0.0
	return minf(round_trip(peer) + Config.COMBAT.InterpolationDelay, Config.COMBAT.MaxRewind)


## Planar speed of the server's copy over the last `window` seconds (studs/s).
func recent_speed(c: Combatant, window: float) -> float:
	if window <= 0.0:
		return 0.0
	return Geo.flat(c.global_position - position_at(c, window)).length() / window
