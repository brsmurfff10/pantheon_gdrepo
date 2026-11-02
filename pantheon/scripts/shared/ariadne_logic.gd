class_name AriadneLogic
## Ariadne, the Threadspinner: the geometry her server service, her client effects, the dash predictor and
## the bots all agree on. Her planted spindles replicate as the caster attr "Spindles" = [[id, x, z], ...]
## (oldest first); the threads between them are derived here, so every peer strings the same ones.

const THREAD_HEIGHT := 1.5 # studs above the floor a thread's sight line is tested at (and drawn near)


## Her live spindles from the replicated attr: [{Id, Position}], oldest first.
static func spindles_of(c) -> Array:
	var out := []
	if c == null or not is_instance_valid(c):
		return out
	var raw = c.get_attr("Spindles")
	if not (raw is Array):
		return out
	for entry in raw:
		if entry is Array and entry.size() >= 3:
			out.append({"Id": int(entry[0]), "Position": Vector3(float(entry[1]), Config.ARENA.FloorY, float(entry[2]))})
	return out


## The threads strung between spindles: every pair within `link` studs with nothing solid between them.
## [{A, B, PA, PB, Key}] (A < B by planting order), Key = "A:B".
static func threads(spindles: Array, link: float) -> Array:
	var out := []
	for i in range(spindles.size()):
		for j in range(i + 1, spindles.size()):
			var a: Dictionary = spindles[i]
			var b: Dictionary = spindles[j]
			var pa: Vector3 = a.Position
			var pb: Vector3 = b.Position
			if Geo.flat(pb - pa).length() > link:
				continue
			var lift := Vector3(0, THREAD_HEIGHT, 0)
			if ArenaQuery.world != null and ArenaQuery.is_blocked(pa + lift, pb + lift):
				continue
			out.append({"A": int(a.Id), "B": int(b.Id), "PA": pa, "PB": pb, "Key": "%d:%d" % [int(a.Id), int(b.Id)]})
	return out


static func _cross2(o: Vector2, p: Vector2, q: Vector2) -> float:
	return (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x)


## Whether the planar path p -> q crosses the segment a -> b (touching an end counts). Returns the crossing
## point (floor height) or null.
static func path_crosses(p: Vector3, q: Vector3, a: Vector3, b: Vector3):
	var P := Vector2(p.x, p.z)
	var Q := Vector2(q.x, q.z)
	var A := Vector2(a.x, a.z)
	var B := Vector2(b.x, b.z)
	if P.distance_to(Q) < 1e-4:
		return null
	var d1 := _cross2(A, B, P)
	var d2 := _cross2(A, B, Q)
	var d3 := _cross2(P, Q, A)
	var d4 := _cross2(P, Q, B)
	if ((d1 > 0.0 and d2 < 0.0) or (d1 < 0.0 and d2 > 0.0)) and ((d3 > 0.0 and d4 < 0.0) or (d3 < 0.0 and d4 > 0.0)):
		var t := d1 / (d1 - d2)
		var hit := P.lerp(Q, t)
		return Vector3(hit.x, Config.ARENA.FloorY, hit.y)
	return null


## Planar distance from `p` to the segment a -> b.
static func distance_to_segment(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := Geo.flat(b - a)
	var ap := Geo.flat(p - a)
	var l2 := ab.length_squared()
	var t := clampf(ap.dot(ab) / l2, 0.0, 1.0) if l2 > 1e-6 else 0.0
	return (ap - ab * t).length()


## Silk Swing: where the dash goes. The spindle nearest the cursor within Swing.Range of `origin` (in sight)
## draws her to StopShort studs before it; with none, Dash.Distance toward the cursor. Wall-clamped.
## {Destination, Anchor (the spindle, or the far end of the plain zip), SpindleId (0: none)}.
static func swing(c, definition: Dictionary, origin: Vector3, direction: Vector3, aim_point: Vector3) -> Dictionary:
	var dash: Dictionary = definition.Dash
	var settings: Dictionary = dash.get("Swing", {})
	var best = null
	var best_distance := INF
	for s in spindles_of(c):
		var p: Vector3 = s.Position
		var reach := Geo.flat(p - origin).length()
		if reach > float(settings.get("Range", 25.0)) or reach < 2.5:
			continue
		var lift := Vector3(0, THREAD_HEIGHT, 0)
		if ArenaQuery.is_blocked(Vector3(origin.x, Config.ARENA.FloorY, origin.z) + lift, p + lift):
			continue
		var cursor := Geo.flat(p - aim_point).length()
		if cursor < best_distance:
			best = s
			best_distance = cursor
	if best != null:
		var to: Vector3 = best.Position
		var offset := Geo.flat(to - origin)
		var length := maxf(offset.length() - float(settings.get("StopShort", 1.8)), 0.5)
		var destination := ArenaQuery.resolve_sweep(origin, offset.normalized(), length, Config.COMBAT.CharacterRadius)
		return {"Destination": destination, "Anchor": to, "SpindleId": int(best.Id)}
	var destination := ArenaQuery.resolve_sweep(origin, direction, float(dash.Distance), Config.COMBAT.CharacterRadius)
	return {"Destination": destination, "Anchor": origin + Geo.flat(direction).normalized() * float(dash.Distance), "SpindleId": 0}
