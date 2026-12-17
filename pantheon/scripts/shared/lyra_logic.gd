class_name LyraLogic
extends RefCounted
## Lyra, the Songweaver: the beat and the Waltz partner every peer reads the same way (server, her own client, the
## FX, the bots).
##
## TEMPO: a beat every Tempo.Period (0.8 s) on the server clock (Net.now()), phased per Lyra from her spawn: her
##   attr "TempoStart" (Net.now() when she was first registered; CombatService.register sets it once per body).
##   Beat k is at TempoStart + k * Period. A cast within Tempo.Window (0.15 s) of a beat is On Beat (LyraService
##   judges it at request time).
## WALTZ: the partner of a swap is the living ally (never Lyra) within Waltz.CursorReach of the aim point and
##   Waltz.Range of her, nearest the cursor, in sight; not Unstoppable, Burrowed, Dashing, a summon or the orb.
##   Rooted / Frozen / Stunned / trapped allies are eligible (the swap is how she rescues them).

const PERIOD := 0.8
const WINDOW := 0.15
const BONUS := 0.3


static func tempo() -> Dictionary:
	return Defs.champion("Lyra").get("Passive", {}).get("Tempo", {})


static func period() -> float:
	return maxf(float(tempo().get("Period", PERIOD)), 0.05)


static func window() -> float:
	return float(tempo().get("Window", WINDOW))


static func bonus() -> float:
	return float(tempo().get("Bonus", BONUS))


## The beat phase origin of this Lyra (Net.now() time of beat 0); 0 when unknown.
static func start_of(c) -> float:
	if c == null or not is_instance_valid(c):
		return 0.0
	return float(c.get_attr("TempoStart", 0.0))


## Signed seconds from time `t` (Net.now() clock) to the nearest beat (negative: the beat is still to come).
static func beat_offset(c, t: float) -> float:
	var p := period()
	var x := fposmod(t - start_of(c), p)
	return x if x <= p * 0.5 else x - p


## Seconds from `t` until the next beat (0 exactly on one).
static func next_beat_in(c, t: float) -> float:
	var p := period()
	var x := fposmod(t - start_of(c), p)
	return 0.0 if x < 1e-6 else p - x


## Beat number at `t` (the nearest one).
static func beat_index(c, t: float) -> int:
	return int(round((t - start_of(c)) / period()))


## Whether time `t` is within `slack` (+ the window) of a beat.
static func on_beat(c, t: float, slack := 0.0) -> bool:
	return absf(beat_offset(c, t)) <= window() + slack


## Who a Waltz cast at `aim_point` swaps with (or null: the fallback dash).
static func waltz_partner(caster, origin: Vector3, aim_point: Vector3, definition: Dictionary):
	var w: Dictionary = definition.get("Waltz", {})
	var reach := float(w.get("CursorReach", 15.0))
	var range_ := float(w.get("Range", 20.0))
	var world = ArenaQuery.world
	if world == null or not is_instance_valid(world) or caster == null or not is_instance_valid(caster):
		return null
	var h := Vector3(0, Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight, 0)
	var best = null
	var best_d := INF
	for c in world.combatant_list():
		if c == caster or not is_instance_valid(c) or c.removed or not c.alive or c.is_dead() or c.team != caster.team:
			continue
		if c.get_attr("Summon", false) == true or c.get_attr("Objective", false) == true or c.get_attr("Decoy") != null:
			continue
		if c.status_active("Unstoppable") or c.status_active("Burrowed") or c.status_active("Dashing") or c.status_active("Rolling"):
			continue
		var d_me := Geo.flat(c.global_position - origin).length()
		var d_aim := Geo.flat(c.global_position - aim_point).length()
		if d_me > range_ or d_aim > reach or d_aim >= best_d:
			continue
		if ArenaQuery.is_blocked(Geo.flat(origin) + h, Geo.flat(c.global_position) + h):
			continue
		best = c
		best_d = d_aim
	return best
