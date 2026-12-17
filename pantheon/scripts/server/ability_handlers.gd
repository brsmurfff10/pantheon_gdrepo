class_name AbilityHandlers
extends RefCounted
## One execution function per targeting type (port of AbilityHandlers). AbilityService has already
## validated ownership, state, cooldown and aim before a handler runs; handlers only resolve the effect.
##
## A cast context (Dictionary): Caster (Combatant), Peer (owning player, 0 for dummies), Definition, Slot,
## Direction (planar unit), AimPoint, TargetPoint (floor point clamped to Range), ComboStep, Pick (a
## Toggle's option), Origin (where the caster's client stood, or null), Rewind (seconds), DisplacementGranted,
## PlantedRod, Hold (Callable(duration, finish(reason)): EndOnRecast effects).

const DASH_HIT_SLACK := 0.4 # studs added to a colliding dash's reach on the server (rewind is not exact)
const GAMBLE_POTIONS := ["Explosion", "Poison", "Slow"]

var server
var _marks: Dictionary = {} # caster cid -> target cid -> {Count, LastAt}
var _oil_pools: Dictionary = {} # id -> {Id, Caster, Position, Radius}
var _next_pool_id := 0
var _next_zone_id := 0
var _next_ring_id := 0


func _init(owner_server) -> void:
	server = owner_server


func handler_for(targeting: String) -> Callable:
	match targeting:
		"DirectionalProjectile": return directional_projectile
		"Cone": return cone
		"DirectionalDash", "TargetedDash": return execute_dash
		"GroundArea": return ground_area
		"SelfBuff": return self_buff
		"Counter": return counter
		"Barrier": return barrier
		"SelfArea": return self_area
		"Beam": return server.ostra.beam
	return Callable()


# ------------------------------------------------------------------ helpers

func _combat() -> CombatService:
	return server.combat


func _state() -> StateService:
	return server.state


func _floor(v: Vector3) -> Vector3:
	return Vector3(v.x, Config.ARENA.FloorY, v.z)


## Burrowed combatants are underground: nothing on the surface reaches them.
func _underground(c) -> bool:
	return _state().has(c, "Burrowed")


static func _cids(list: Array) -> Array:
	var out := []
	for c in list:
		if is_instance_valid(c):
			out.append(c.cid)
	return out


## OnHit.Pull: drags the target toward the caster, stopping Gap studs from them.
func _pull_target(definition: Dictionary, caster: Combatant, target: Combatant) -> void:
	var pull: Dictionary = definition.OnHit.Pull
	if not _combat().is_alive(target) or not is_instance_valid(caster) or _state().has(target, "Invulnerable"):
		return
	var offset := Geo.flat(caster.global_position - target.global_position)
	var distance: float = offset.length() - pull.Gap
	if distance < 0.5:
		return
	var duration: float = distance / pull.Speed
	server.forced.push(target, offset.normalized(), distance, duration, caster)
	Net.event("TargetPulled", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Duration": duration})


## OnHit.Knockback: shoves the target straight away from the caster.
func _knock_back(definition: Dictionary, caster: Combatant, target: Combatant) -> void:
	var knockback: Dictionary = definition.OnHit.Knockback
	if not _combat().is_alive(target) or not is_instance_valid(caster) or _state().has(target, "Invulnerable"):
		return
	var direction := Geo.flat_unit(target.global_position - caster.global_position, caster.facing())
	server.forced.push(target, direction, knockback.Distance, knockback.Duration, caster)


func _apply_on_hit(definition: Dictionary, caster: Combatant, target: Combatant) -> void:
	var on_hit = definition.get("OnHit")
	if not (on_hit is Dictionary):
		return
	var combat := _combat()
	# before this hit's own statuses, so an ability that both applies and consumes Scorch needs an earlier mark
	var consume = on_hit.get("ConsumeScorch")
	if consume != null and _state().has(target, "Scorched"):
		_state().remove(target, "Scorched")
		Net.event("ScorchConsumed", {"Target": target.cid, "Source": caster.cid, "AbilityId": definition.Id})
		if consume.get("Damage", 0) > 0:
			combat.apply_damage(target, consume.Damage, caster, definition.Id, definition.DamageType)
		for effect in consume.get("Statuses", []):
			combat.apply_status(caster, target, effect.Status, effect.Duration)
	if on_hit.has("Pull") and combat.is_alive(target):
		_pull_target(definition, caster, target)
	if on_hit.has("Knockback") and combat.is_alive(target):
		_knock_back(definition, caster, target)
	var ignite = on_hit.get("Ignite")
	if ignite != null and combat.is_alive(target) and _state().has(target, "Oiled"):
		_state().remove(target, "Oiled")
		if combat.burn(caster, target, ignite.Damage, ignite.Ticks, definition.Id):
			Net.event("Ignited", {"Target": target.cid, "Source": caster.cid, "AbilityId": definition.Id, "Duration": ignite.Ticks})
	for effect in on_hit.get("Statuses", []):
		combat.apply_status(caster, target, effect.Status, effect.Duration)
	if on_hit.has("FadingSnare"):
		_state().begin_snare_fade(target, on_hit.FadingSnare)
		combat.apply_status(caster, target, "Snared", on_hit.FadingSnare)
	if on_hit.has("Poison"):
		combat.poison(caster, target, on_hit.Poison.Damage, on_hit.Poison.Ticks, definition.Id)
	if on_hit.has("Petrify"):
		combat.petrify(caster, target, on_hit.Petrify.Duration, on_hit.Petrify.Shell)
	# Crystallize: crystal climbs the target; unless cleansed first, it is petrified when it runs out
	var crystallize = on_hit.get("Crystallize")
	if crystallize != null and combat.apply_status(caster, target, "Crystallizing", crystallize.Delay + 0.1):
		Net.event("Crystallizing", {"Target": target.cid, "Source": caster.cid, "AbilityId": definition.Id, "Duration": crystallize.Delay})
		server.sched.delay(crystallize.Delay, func():
			if combat.is_alive(target) and _state().has(target, "Crystallizing"):
				_state().remove(target, "Crystallizing")
				combat.petrify(caster, target, crystallize.Duration, crystallize.Shell))


## Marks: every hit from the ability adds a stack on the target (per caster); at Mark.Stacks they are
## consumed for Mark.Damage and Mark.Statuses. Stacks lapse after Mark.Window seconds without a hit.
func _apply_mark(context: Dictionary, target: Combatant) -> void:
	var definition: Dictionary = context.Definition
	var mark = definition.get("Mark")
	if mark == null or not _combat().is_alive(target):
		return
	var caster: Combatant = context.Caster
	var by_target: Dictionary = _marks.get(caster.cid, {})
	_marks[caster.cid] = by_target
	var now := Sched.clock()
	var entry = by_target.get(target.cid)
	var count: int = entry.Count + 1 if entry != null and now - entry.LastAt <= mark.Window else 1
	if count >= int(mark.Stacks):
		by_target.erase(target.cid)
		Net.event("MarkStacks", {"Target": target.cid, "Source": caster.cid, "AbilityId": definition.Id, "Stacks": 0, "Proc": true})
		if float(mark.Damage) > 0.0:
			_combat().apply_damage(target, mark.Damage, caster, definition.Id, definition.DamageType)
		for effect in mark.get("Statuses", []):
			# RootImmunity: a mark root (Vex's Starshard) leaves the target RootImmune to mark roots for that
			# long after it ends (other roots still land)
			var root_immunity := float(effect.get("RootImmunity", 0.0))
			if root_immunity > 0.0 and _state().has(target, "RootImmune"):
				Net.event("Immune", {"Target": target.cid})
				continue
			var landed := _combat().apply_status(caster, target, effect.Status, effect.Duration)
			if landed and root_immunity > 0.0:
				_state().apply(target, "RootImmune", float(effect.Duration) + root_immunity)
			# Multiplier: a Slowed of its own strength (Ariadne's stitch)
			if landed and effect.has("Multiplier") and effect.Status == "Slowed":
				_state().begin_slow(target, effect.Duration, effect.Multiplier)
		return
	by_target[target.cid] = {"Count": count, "LastAt": now}
	Net.event("MarkStacks", {"Target": target.cid, "Source": caster.cid, "AbilityId": definition.Id, "Stacks": count, "Window": mark.Window, "Proc": false})


## Removes every caster's mark stacks from the target (a cleanse). True if there were any.
func _clear_marks(target: Combatant) -> bool:
	var cleared := false
	for caster_cid in _marks:
		if _marks[caster_cid].has(target.cid):
			_marks[caster_cid].erase(target.cid)
			cleared = true
			Net.event("MarkStacks", {"Target": target.cid, "Source": caster_cid, "Stacks": 0, "Proc": false})
	return cleared


## Standard hit: the definition's damage (or `amount`) then its OnHit effects and mark. Melee and
## projectile hits (delivery given) can be countered; returns true if this one was (nothing applied).
func _hit(context: Dictionary, target: Combatant, amount = null, delivery := "", info := {}) -> bool:
	if delivery != "" and server.counters.try_counter(target, context.Caster, delivery, info):
		return true
	var definition: Dictionary = context.Definition
	var damage: float = amount if amount != null else definition.Damage
	# Empowered (Nyx after her Fade counter): the next damaging hit on an enemy deals the bonus, once
	if damage > 0.0 and _state().has(context.Caster, "Empowered") and _combat().can_affect(context.Caster, target, "Enemies"):
		damage += float(context.Caster.get_attr("EmpowerBonus", 0.0))
		_state().remove(context.Caster, "Empowered")
		context.Caster.set_attr("EmpowerBonus", null)
		Net.event("EmpowerUsed", {"Caster": context.Caster.cid, "Target": target.cid, "AbilityId": definition.Id})
	if damage > 0.0:
		_combat().apply_damage(target, damage, context.Caster, definition.Id, definition.DamageType)
	_apply_on_hit(definition, context.Caster, target)
	_apply_mark(context, target)
	if definition.get("InkStroke", false):
		server.oren.add_stroke(context.Caster, target)
	if int(definition.get("Chill", 0)) > 0 and _combat().can_affect(context.Caster, target, "Enemies"):
		server.skadi.add_chill(context.Caster, target, int(definition.Chill))
	return false


## AllyHeal (with Affects = "All"): allies the ability reaches are healed instead of hit.
func _heals_ally(context: Dictionary, target: Combatant) -> bool:
	var amount = context.Definition.get("AllyHeal")
	if amount == null or not _combat().can_affect(context.Caster, target, "Allies"):
		return false
	_combat().heal(context.Caster, target, amount)
	return true


## Hits every valid combatant whose hitbox overlaps the circle. Returns who was hit.
func _resolve_area(context: Dictionary, center: Vector3, radius: float, amount = null) -> Array:
	var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
	var struck := []
	for c in _combat().combatants():
		if c.alive and not _underground(c) and _combat().can_affect(context.Caster, c, context.Definition.Affects):
			if Geo.flat(c.global_position - center).length() <= reach:
				struck.append(c)
				_hit(context, c, amount)
	return struck


## A rod explodes: enemies within blast.Radius take blast.Damage and blast.Statuses (an area blast, so
## counters do not apply). sky: struck from above (Thunderhead) rather than by a bolt.
func _detonate_rod(context: Dictionary, rod: Dictionary, blast: Dictionary, sky: bool) -> void:
	if not server.rods.detonate(rod):
		return
	var definition: Dictionary = context.Definition
	var reach: float = blast.Radius + Config.COMBAT.HitboxRadius * 0.5
	var struck := []
	for c in _combat().combatants():
		if c.alive and _combat().can_affect(context.Caster, c, "Enemies") and Geo.flat(c.global_position - rod.Position).length() <= reach:
			if blast.get("Damage", 0) > 0:
				_combat().apply_damage(c, blast.Damage, context.Caster, definition.Id, definition.DamageType)
			for effect in blast.get("Statuses", []):
				_combat().apply_status(context.Caster, c, effect.Status, effect.Duration)
			struck.append(c)
	Net.event("RodDetonated", {"Id": rod.Id, "Caster": context.Caster.cid, "AbilityId": definition.Id, "Position": rod.Position, "Radius": blast.Radius, "Sky": sky, "Hits": _cids(struck)})


# ------------------------------------------------------------------ projectiles

## Hook: drags the caster to `anchor`, stopping `stop_short` studs before it. Dashing meanwhile.
func _pull_caster(context: Dictionary, anchor: Vector3, stop_short: float) -> void:
	var caster: Combatant = context.Caster
	var hook: Dictionary = context.Definition.Hook
	var offset := Geo.flat(anchor - caster.global_position)
	var distance := offset.length() - stop_short
	if distance < 0.5 or not _combat().is_alive(caster):
		return
	var duration: float = distance / hook.PullSpeed
	_state().apply(caster, "Dashing", duration)
	server.forced.push(caster, offset.normalized(), distance, duration)
	Net.event("HookPull", {"Caster": caster.cid, "AbilityId": context.Definition.Id, "Anchor": anchor, "Duration": duration})


## Where a bouncing projectile (Bounce) goes next from `from`: the nearest living, visible enemy of the caster
## (the arena orb included) within `range_` studs and in sight, not in `exclude`; null if none.
func bounce_target(caster: Combatant, from: Vector3, exclude: Array, range_: float) -> Combatant:
	var combat := _combat()
	var height := Vector3(0, Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight, 0)
	var best: Combatant = null
	var best_distance := range_ + Config.COMBAT.HitboxRadius * 0.5
	for c in combat.combatants():
		if exclude.has(c) or not c.alive or not combat.can_affect(caster, c, "Enemies") or _underground(c):
			continue
		if _state().has(c, "Invisible") or _state().has(c, "Phased"):
			continue
		var distance := Geo.flat(c.global_position - from).length()
		if distance > best_distance:
			continue
		if ArenaQuery.is_blocked(Geo.flat(from) + height, Geo.flat(c.global_position) + height):
			continue
		best = c
		best_distance = distance
	return best


## Fires one projectile of the context's definition. A counter that reflects it fires a copy from the
## counterer, owned by them. origin defaults to the caster; ignore lists combatants it passes through.
func _fire_projectile(context: Dictionary, direction: Vector3, origin = null, ignore := [], style := "", range_override := -1.0) -> void:
	var definition: Dictionary = context.Definition
	var projectile: Dictionary = definition.Projectile
	var caster: Combatant = context.Caster
	var hooked := {"C": null} # the combatant a hook latched onto (or a forking bolt struck)
	var obstacle := Callable()
	var blast = definition.get("DetonatesRods")
	if blast is Dictionary:
		var reach: float = Config.COMBAT.HitboxRadius + projectile.Radius
		obstacle = func(from: Vector3, step: Vector3, length: float) -> Array:
			var found: Array = server.rods.first_on_path(caster, from, step, length + reach, reach)
			if found.is_empty():
				return []
			var rod: Dictionary = found[0]
			return [maxf(found[1] - reach, 0.0), func(): _detonate_rod(context, rod, blast, false)]
	var reflect := func(new_owner: Combatant, new_direction: Vector3):
		if not is_instance_valid(new_owner):
			return
		var reflected := context.duplicate(false)
		reflected.Caster = new_owner
		reflected.Peer = new_owner.peer_id
		reflected.Direction = new_direction
		_fire_projectile(reflected, new_direction)
	var info := {"Reflect": reflect}
	var on_end := Callable()
	var fork = definition.get("Fork")
	if fork is Dictionary:
		on_end = func(position: Vector3, reason: String):
			if reason != "Hit" or not is_instance_valid(hooked.C):
				return
			var fork_context := context.duplicate(false)
			var fork_definition := definition.duplicate(false)
			fork_definition.Damage = fork.Damage
			fork_definition.Projectile = {"Speed": fork.Speed, "Radius": fork.Radius, "Range": fork.Range, "Pierce": false}
			fork_definition.erase("OnHit")
			fork_definition.erase("Fork")
			fork_definition.erase("DetonatesRods")
			fork_definition.erase("Mark")
			fork_context.Definition = fork_definition
			var base := atan2(direction.z, direction.x)
			var spread := deg_to_rad(fork.Spread)
			var count := int(fork.Count)
			for i in range(count):
				var angle := base - spread / 2.0 + spread * i / maxf(count - 1, 1)
				_fire_projectile(fork_context, Geo.from_angle(angle), position, [hooked.C], "Fork")
	elif definition.has("Bounce"):
		# Bounce = {Count, Range}: from a hit, a fresh dagger flies on to the nearest other enemy within Range
		# in sight (the arena orb counts), at most Count times, never at one already struck
		on_end = func(position: Vector3, reason: String):
			if reason != "Hit" or not is_instance_valid(hooked.C) or not _combat().is_alive(caster):
				return
			var bounce: Dictionary = definition.Bounce
			var struck: Array = context.get("Bounced", []).duplicate()
			struck.append(hooked.C)
			if struck.size() > int(bounce.Count):
				return
			var next = bounce_target(caster, hooked.C.global_position, struck, float(bounce.Range))
			if next == null:
				return
			var to := Geo.flat(next.global_position - position)
			var bounce_context := context.duplicate(false)
			bounce_context.Bounced = struck
			_fire_projectile(bounce_context, Geo.flat_unit(to, direction), position, struck, "Bounce",
				to.length() + Config.COMBAT.HitboxRadius + 1.5)
	elif definition.has("Reel"):
		on_end = func(_position: Vector3, reason: String):
			if reason == "Hit" and _combat().is_alive(hooked.C):
				server.ariadne.reel_hooked(context, hooked.C)
	elif definition.has("Hook"):
		on_end = func(position: Vector3, reason: String):
			if reason == "Hit" and _combat().is_alive(hooked.C):
				if definition.Hook.has("Root"):
					_combat().apply_status(caster, hooked.C, "Rooted", float(definition.Hook.Root))
				var stop: float = Config.COMBAT.HitboxRadius + Config.COMBAT.CharacterRadius + 0.3
				_pull_caster(context, hooked.C.global_position, stop)
			elif reason == "Wall":
				_pull_caster(context, position, 0.0)
	var on_hit := func(target: Combatant, _position: Vector3) -> bool:
		var countered := false
		if not _heals_ally(context, target):
			countered = _hit(context, target, null, CombatTypes.PROJECTILE, info)
			if not countered:
				hooked.C = target
		# SelfHeal: the caster heals whenever it reaches someone, ally or enemy
		if definition.has("SelfHeal") and not countered and _combat().is_alive(caster):
			_combat().heal(caster, caster, definition.SelfHeal)
		return countered
	server.projectiles.fire({
		"Owner": caster, "AbilityId": definition.Id,
		"Origin": origin if origin != null else caster.global_position,
		"Direction": direction, "Speed": projectile.Speed, "Radius": projectile.Radius,
		"Range": range_override if range_override > 0.0 else projectile.Range,
		"Pierce": projectile.get("Pierce", false), "Affects": definition.Affects,
		"Obstacle": obstacle, "Ignore": ignore, "Style": style, "OnEnd": on_end, "OnHit": on_hit,
		# a healing shot is forgiving to allies (enemies keep the plain hitbox)
		"AllyHitScale": float(Config.COMBAT.AllyHitScale) if definition.get("AllyHeal") != null else 1.0,
	})


## Channel = { Count, Interval, MoveSpeedMultiplier }: Count shots, one every Interval (the first at once),
## each along the caster's facing at that moment. A cast meanwhile; a stun ends it. Shots alternate Style "Violet".
func _channel_shots(context: Dictionary, channel: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var count := int(channel.Count)
	var length: float = (count - 1) * channel.Interval
	var token := _state().begin_cast(caster, length + 0.05, channel.MoveSpeedMultiplier, true)
	Net.event("ChannelStarted", {"Caster": caster.cid, "AbilityId": context.Definition.Id, "Count": count, "Interval": channel.Interval})
	_fire_projectile(context, context.Direction)
	for i in range(2, count + 1):
		var shot := i
		server.sched.delay((shot - 1) * channel.Interval, func():
			if not _combat().is_alive(caster) or not _state().is_casting(caster, token):
				return
			var facing := caster.facing()
			_fire_projectile(context, facing if facing.length() > 0.01 else context.Direction, null, [], "Violet" if shot % 2 == 0 else "")
			if shot == count:
				_state().end_cast(caster, token))


## One projectile, or an evenly spaced fan of Count across Spread degrees; a Channel fires one after another.
func directional_projectile(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	if definition.has("Javelin"):
		server.skadi.javelin(context)
		return
	if definition.has("NoteBounce"):
		server.lyra.note_shot(context)
		return
	if definition.has("Wisp"):
		server.tamamo.wisp(context)
		return
	if definition.has("Charm"):
		server.tamamo.charm_shot(context)
		return
	if definition.has("Channel"):
		_channel_shots(context, definition.Channel)
		return
	var projectile: Dictionary = definition.Projectile
	var count := int(projectile.get("Count", 1))
	var spread := deg_to_rad(projectile.get("Spread", 0.0))
	var base := atan2(context.Direction.z, context.Direction.x)
	for i in range(count):
		var angle := base - spread / 2.0 + spread * i / (count - 1) if count > 1 else base
		_fire_projectile(context, Geo.from_angle(angle))


# ------------------------------------------------------------------ cones

## Whether a target standing at `position` is in the cone, with line of sight. Hitboxes overlapping the
## edge count, and anything inside the caster's own hitbox is always in.
func _in_cone(origin: Vector3, direction: Vector3, shape: Dictionary, position: Vector3) -> bool:
	var hitbox: float = Config.COMBAT.HitboxRadius
	var offset := Geo.flat(position - origin)
	var distance := offset.length()
	if distance > shape.Range + hitbox * 0.5:
		return false
	var inside := distance <= hitbox
	if not inside:
		var edge_slack := asin(minf(hitbox * 0.6 / distance, 1.0))
		var angle := acos(clampf(offset.normalized().dot(direction), -1.0, 1.0))
		inside = angle <= deg_to_rad(shape.Angle / 2.0) + edge_slack
	return inside and not ArenaQuery.is_blocked(origin, Vector3(position.x, origin.y, position.z))


## Enemies in the cone. Each target is tested where the caster's client saw it (context.Rewind ago),
## then where it is now; its statuses are judged as they are now.
func _strike_cone(context: Dictionary, origin: Vector3, direction: Vector3, shape: Dictionary) -> Array:
	var definition: Dictionary = context.Definition
	var struck := []
	var healed := []
	var rewind: float = context.get("Rewind", 0.0)
	for c in _combat().combatants():
		if c.alive and c != context.Caster and not _underground(c) and _combat().can_affect(context.Caster, c, definition.Affects):
			var seen_in := rewind > 0.0 and _in_cone(origin, direction, shape, server.lag.position_at(c, rewind))
			if seen_in or _in_cone(origin, direction, shape, c.global_position):
				if _heals_ally(context, c):
					healed.append(c)
				elif not _hit(context, c, null, CombatTypes.MELEE):
					struck.append(c)
	Net.event("ConeStrike", {
		"Caster": context.Caster.cid, "AbilityId": definition.Id, "Origin": origin, "Direction": direction,
		"Range": shape.Range, "Angle": shape.Angle, "ComboStep": context.get("ComboStep", 0),
		"Hits": _cids(struck), "Healed": _cids(healed),
	})
	return struck


func cone(context: Dictionary) -> void:
	if context.Definition.has("Discord"):
		server.lyra.discord(context)
		return
	var origin = context.get("Origin")
	_strike_cone(context, origin if origin != null else context.Caster.global_position, context.Direction, context.Definition.Cone)


# ------------------------------------------------------------------ dashes

## The owning client predicts the dash motion at once (DashController); the server resolves the same
## wall-clamped endpoint, marks the caster Dashing and authorises the movement. A colliding dash without
## Carry sweeps its path every frame, meeting enemies where the caster's client saw them.
func execute_dash(context: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var origin: Vector3 = context.Origin if context.get("Origin") != null else caster.global_position
	# Tamamo's Swap Step: with her Mirror Fox alive, she and the clone trade places (TamamoService); else the dash
	if context.Definition.has("SwapStep") and server.tamamo.swap_step(context, origin):
		return
	# Lyra's Waltz: a swap with the ally by the cursor (LyraService); with no partner, the plain dash below
	if context.Definition.has("Waltz") and server.lyra.waltz(context, origin):
		return
	# Skadi: Avalanche Step goes away from the cursor; a Glide from ice goes further (SkadiLogic, as DashCtl does)
	context.Definition = SkadiLogic.dash_definition(context.Definition, caster, origin)
	context.Direction = SkadiLogic.dash_direction(context.Definition, context.Direction)
	if context.Definition.Dash.get("Away", false):
		context.AimPoint = origin + context.Direction * float(context.Definition.Dash.Distance)
	var definition: Dictionary = context.Definition
	var dash: Dictionary = definition.Dash
	var combat := _combat()
	var rewind: float = context.get("Rewind", 0.0)
	var seen_at := func(c: Combatant) -> Vector3:
		return server.lag.position_at(c, rewind) if rewind > 0.0 else c.global_position
	var collide = dash.get("Collide")
	var sweeping: bool = collide != null and collide.get("Carry") == null and not dash.get("Teleport", false)
	var destination: Vector3
	var collided = null
	var carried = null
	if dash.has("Swing"):
		destination = server.ariadne.swing(context, origin)
	elif sweeping:
		destination = ArenaQuery.resolve_dash(definition, origin, context.Direction, context.AimPoint, Config.COMBAT.CharacterRadius)
	else:
		var resolved := ArenaQuery.resolve_colliding_dash(definition, origin, context.Direction, context.AimPoint,
			Config.COMBAT.CharacterRadius, Config.COMBAT.HitboxRadius,
			func(c): return combat.can_affect(caster, c, definition.Affects))
		destination = resolved.Destination
		collided = resolved.Hit
		carried = resolved.Carry
	var duration := ArenaQuery.dash_duration(definition, origin, destination)
	var total: float = dash.Startup + duration + dash.Recovery
	if definition.get("PlantRod"):
		context.PlantedRod = server.rods.plant(caster, origin)

	_state().apply(caster, "Dashing", total)
	if dash.get("Invulnerable"):
		server.sched.delay(dash.Startup, func(): combat.apply_status(null, caster, "Invulnerable", dash.Duration))
	var haste = dash.get("Haste")
	if haste != null:
		server.sched.delay(dash.Startup + duration, func():
			if combat.is_alive(caster):
				_state().begin_haste(caster, haste.Duration, haste.Multiplier)
				Net.event("Hasted", {"Target": caster.cid, "AbilityId": definition.Id, "Duration": haste.Duration}))
	if not context.get("DisplacementGranted", false):
		server.validation.grant_displacement(caster, destination.distance_to(origin) + 3.0, total + 1.0)
	# the server moves a dummy's body itself (players' clients move their own)
	if caster.simulated and caster.peer_id == 0:
		_move_dummy(caster, origin, destination, dash, duration)

	Net.event("Dash", {"Caster": caster.cid, "AbilityId": definition.Id, "From": origin, "To": destination,
		"Startup": dash.Startup, "Duration": duration, "Teleport": dash.get("Teleport", false) == true})

	var leap = dash.get("Leap")
	if leap != null:
		var land_after: float = dash.Startup + dash.Duration
		Net.event("LeapStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": destination, "Radius": leap.Radius, "Duration": land_after})
		server.bot_intel.mark(caster, destination, leap.Radius, land_after + 0.1)
		server.sched.delay(land_after, func():
			if not combat.is_alive(caster):
				return
			# resolve at the telegraphed circle: the caster's replicated position still trails the landing
			var reach: float = leap.Radius + Config.COMBAT.HitboxRadius * 0.5
			for c in combat.combatants():
				if c.alive and combat.can_affect(caster, c, "Enemies"):
					var offset := Geo.flat(destination - c.global_position)
					if offset.length() <= reach and not _state().has(c, "Invulnerable"):
						_state().interrupt(c)
						# Snare = {Multiplier, Duration}: slowed to Multiplier, fading back to full speed
						var snare = leap.get("Snare")
						if snare is Dictionary and combat.apply_status(caster, c, "Slowed", float(snare.Duration)):
							_state().begin_slow(c, float(snare.Duration), float(snare.Multiplier), true)
						var room: float = offset.length() - (Config.COMBAT.HitboxRadius + Config.COMBAT.CharacterRadius)
						var pull := minf(leap.Pull, room)
						if pull > 0.3:
							server.forced.push(c, offset.normalized(), pull, leap.PullDuration, caster)
			Net.event("LeapLanded", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": destination, "Radius": leap.Radius}))

	# Cleave = { Range, Angle }: a cone strike from where the dash ends, the moment it gets there
	var cleave = definition.get("Cleave")
	if cleave != null:
		server.sched.delay(dash.Startup + duration, func():
			if combat.is_alive(caster):
				_strike_cone(context, destination, context.Direction, cleave))

	if definition.has("PassAllies"):
		server.ostra.sunstep(context, origin, destination, duration)
	if definition.has("PassEnemies"):
		server.oren.lunge(context, origin, destination, duration)
	if definition.has("InkPool"):
		server.oren.pool(context, origin)
	if definition.has("Avalanche"):
		server.skadi.avalanche(context, origin, destination, duration)
	if definition.has("Glide"):
		server.skadi.glide(context, definition.get("OnIce", false) == true)

	if collide != null and collided != null and carried != null:
		_carry(context, collide, collided, carried, origin, destination, duration)
	elif collide != null and sweeping:
		_sweep(context, collide, origin, destination, duration, seen_at)


## A dummy dashing (ForceCast): the server drives its body along the dash.
func _move_dummy(caster: Combatant, origin: Vector3, destination: Vector3, dash: Dictionary, duration: float) -> void:
	server.sched.delay(dash.Startup, func():
		if not is_instance_valid(caster):
			return
		if dash.get("Teleport", false):
			caster.global_position = Vector3(destination.x, caster.global_position.y, destination.z)
		else:
			caster.forced_velocity = Geo.flat(destination - origin) / maxf(duration, 0.01)
			caster.forced_until = Sched.clock() + duration)


## Carry: the dash runs through. When the caster reaches the enemy, the enemy is hit and pushed ahead at
## the dash's own speed for the rest of the dash. They must still be on the path (sidestepping works).
func _carry(context: Dictionary, collide: Dictionary, collided: Combatant, carried: Dictionary, origin: Vector3, destination: Vector3, duration: float) -> void:
	var caster: Combatant = context.Caster
	var dash: Dictionary = context.Definition.Dash
	var carry: Dictionary = collide.Carry
	var path_length := maxf(Geo.flat(destination - origin).length(), 0.01)
	var speed := path_length / maxf(duration, 0.01)
	server.sched.delay(dash.Startup + carried.Contact / speed, func():
		if not _combat().is_alive(collided) or not _combat().is_alive(caster):
			return
		var offset := Geo.flat(collided.global_position - origin)
		var along := offset.dot(context.Direction)
		var side: float = (offset - context.Direction * along).length()
		if side > Config.COMBAT.HitboxRadius + Config.COMBAT.CharacterRadius + 1.0 or along < -1.0:
			return
		if _hit(context, collided, collide.Damage, CombatTypes.MELEE):
			return
		if _state().has(collided, "Invulnerable") or carried.Travel < 0.3:
			return
		var carry_time: float = carried.Travel / speed
		server.forced.push(collided, context.Direction, carried.Travel, carry_time, caster)
		if carried.Travel < carry.Distance - 0.5 and carry.has("WallStun"):
			server.sched.delay(carry_time, func():
				if _combat().is_alive(collided):
					_combat().apply_status(caster, collided, "Stunned", carry.WallStun)))


## A sweeping dash's damage after `travelled` studs: Collide.DamageRamp = {Min, Max} rises linearly from Min
## (struck at once) to Max (at the dash's full Distance); else Collide.Damage.
static func sweep_damage(definition: Dictionary, travelled: float) -> float:
	var collide: Dictionary = definition.Dash.Collide
	var ramp = collide.get("DamageRamp")
	if not (ramp is Dictionary):
		return float(collide.get("Damage", 0.0))
	var t := clampf(travelled / maxf(float(definition.Dash.Distance), 0.01), 0.0, 1.0)
	return roundf(lerpf(float(ramp.Min), float(ramp.Max), t))


## Sweep: each frame the dash's own path advances and the stretch covered is tested against enemies where
## the caster's client saw them (else where they are now), as DashController does there. The first one
## met is struck; the caster's client stops itself there.
func _sweep(context: Dictionary, collide: Dictionary, origin: Vector3, destination: Vector3, duration: float, seen_at: Callable) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var reach: float = Config.COMBAT.HitboxRadius + DASH_HIT_SLACK + Config.COMBAT.CharacterRadius * 0.5
	var length := Geo.flat(destination - origin).length()
	var is_enemy := func(c) -> bool:
		return c != caster and _combat().is_alive(c) and not _underground(c) and _combat().can_affect(caster, c, definition.Affects)
	var run := {"Started": 0.0, "Covered": 0.0}
	server.sched.delay(definition.Dash.Startup, func():
		run.Started = Sched.clock()
		server.sched.each_frame(func(_dt):
			if run.Covered >= length:
				return false
			if not _combat().is_alive(caster) or _state().has(caster, "Stunned"):
				return false
			var reached := minf((Sched.clock() - run.Started) / maxf(duration, 0.01), 1.0) * length
			var from: Vector3 = origin + context.Direction * run.Covered
			var found := ArenaQuery.first_combatant_on_path(from, context.Direction, reached - run.Covered, reach, is_enemy, seen_at)
			if found[0] == null:
				found = ArenaQuery.first_combatant_on_path(from, context.Direction, reached - run.Covered, reach, is_enemy)
			run.Covered = reached
			var victim = found[0]
			if victim == null:
				return true
			var damage: float = collide.Damage
			var ramp = collide.get("DamageRamp")
			if ramp is Dictionary:
				damage = sweep_damage(definition, Geo.flat(from - origin).length() + float(found[1]))
			if _hit(context, victim, damage, CombatTypes.MELEE):
				return false # countered
			Net.event("DashCollided", {"Caster": caster.cid, "Target": victim.cid, "AbilityId": definition.Id})
			if collide.get("Stun", 0) > 0:
				_combat().apply_status(caster, victim, "Stunned", collide.Stun)
			if collide.has("KnockbackDistance") and not _state().has(victim, "Invulnerable"):
				server.forced.push(victim, context.Direction, collide.KnockbackDistance, collide.KnockbackDuration, caster)
			# a dummy's dash stops at the contact, as a player's client stops its own
			if caster.peer_id == 0:
				caster.forced_until = 0.0
			return false))


# ------------------------------------------------------------------ ground areas

## Splash: thrown to the target point, landing after FlightTime; Heal heals the ally nearest the centre,
## Cleanse removes every debuff (and mark stacks) from all allies in the area.
func _throw_splash(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	var splash: Dictionary = definition.Splash
	var center: Vector3 = context.TargetPoint
	var radius: float = definition.Area.Radius
	var caster: Combatant = context.Caster
	Net.event("SplashThrown", {"Caster": caster.cid, "AbilityId": definition.Id, "From": caster.global_position, "Position": center, "Radius": radius, "FlightTime": splash.FlightTime})
	server.sched.delay(splash.FlightTime, func():
		if not _combat().is_alive(caster):
			return
		var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
		# Heal catches the nearest ally within CatchRadius (a little wider than the splash drawn), so a moving ally is not lost
		var catch_reach: float = float(splash.get("CatchRadius", radius)) + Config.COMBAT.HitboxRadius * 0.5 if splash.has("Heal") else reach
		var inside := []
		for c in _combat().combatants():
			if c.alive and _combat().can_affect(caster, c, "Allies") and c.get_attr("Objective", false) != true:
				var distance := Geo.flat(c.global_position - center).length()
				if distance <= maxf(reach, catch_reach):
					inside.append({"C": c, "Distance": distance})
		inside.sort_custom(func(a, b): return a.Distance < b.Distance)
		var affected := []
		if splash.has("Heal") and not inside.is_empty() and inside[0].Distance <= catch_reach:
			_combat().heal(caster, inside[0].C, splash.Heal)
			affected.append(inside[0].C)
		if splash.get("Cleanse"):
			for entry in inside:
				if entry.Distance > reach:
					continue
				var removed := _combat().cleanse(entry.C)
				if _clear_marks(entry.C):
					removed.append("Marks")
				affected.append(entry.C)
				if not removed.is_empty():
					Net.event("Cleansed", {"Target": entry.C.cid, "Removed": removed})
		Net.event("SplashLanded", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": center, "Radius": radius, "Targets": _cids(affected)}))


## Whirlpool: opens at the target point and gathers for Gather seconds; then every enemy in Radius is
## dragged to its centre over PullDuration and takes Damage and OnHit there (no counters).
func _open_whirlpool(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	var pool: Dictionary = definition.Whirlpool
	var centre: Vector3 = context.TargetPoint
	var radius: float = definition.Area.Radius
	var caster: Combatant = context.Caster
	Net.event("WhirlpoolOpened", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": radius, "Gather": pool.Gather})
	server.bot_intel.mark(caster, centre, radius, pool.Gather + 0.1)
	server.sched.delay(pool.Gather, func():
		if not _combat().is_alive(caster):
			Net.event("WhirlpoolBurst", {"AbilityId": definition.Id, "Position": centre, "Radius": radius, "Targets": [], "Fizzled": true})
			return
		var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
		var inside := []
		for c in _combat().combatants():
			if c.alive and _combat().can_affect(caster, c, "Enemies"):
				var offset := Geo.flat(centre - c.global_position)
				if offset.length() <= reach:
					inside.append({"C": c, "Offset": offset})
		inside.sort_custom(func(a, b): return a.Offset.length() < b.Offset.length())
		var caught := []
		for i in range(inside.size()):
			var entry: Dictionary = inside[i]
			caught.append(entry.C)
			if not _state().has(entry.C, "Invulnerable"):
				var stop_short: float = 0.0 if i == 0 else Config.COMBAT.CharacterRadius * 2.0 + 0.2
				var travel: float = entry.Offset.length() - stop_short
				if travel > 0.3:
					server.forced.push(entry.C, entry.Offset.normalized(), travel, pool.PullDuration, caster)
		Net.event("WhirlpoolPulled", {"AbilityId": definition.Id, "Position": centre, "Duration": pool.PullDuration, "Targets": _cids(caught)})
		server.sched.delay(pool.PullDuration, func():
			var struck := []
			for c in caught:
				if _combat().is_alive(c):
					_hit(context, c)
					struck.append(c)
			Net.event("WhirlpoolBurst", {"AbilityId": definition.Id, "Position": centre, "Radius": radius, "Targets": _cids(struck)})))


## Gamble: one of three potions (the one lit when the Toggle shuffle stopped, else random) lands at the
## target point after FlightTime and hits every enemy in the area with its effect.
func _throw_gamble(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	var gamble: Dictionary = definition.Gamble
	var pick_index: int = context.get("Pick", 0)
	var pick: String = GAMBLE_POTIONS[pick_index - 1] if pick_index >= 1 and pick_index <= 3 else GAMBLE_POTIONS.pick_random()
	var center: Vector3 = context.TargetPoint
	var radius: float = definition.Area.Radius
	var caster: Combatant = context.Caster
	Net.event("GambleThrown", {"Caster": caster.cid, "AbilityId": definition.Id, "Pick": pick, "From": caster.global_position, "Position": center, "Radius": radius, "FlightTime": gamble.FlightTime})
	server.sched.delay(gamble.FlightTime, func():
		if not _combat().is_alive(caster):
			return
		var effect: Dictionary = gamble[pick]
		var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
		var struck := []
		for c in _combat().combatants():
			if c.alive and _combat().can_affect(caster, c, "Enemies") and Geo.flat(c.global_position - center).length() <= reach:
				struck.append(c)
				_hit(context, c, effect.get("Damage", 0.0))
				if effect.has("Poison"):
					_combat().poison(caster, c, effect.Poison.Damage, effect.Poison.Ticks, definition.Id)
				if effect.has("Slowed"):
					_combat().apply_status(caster, c, "Slowed", effect.Slowed)
				var ignite = effect.get("Ignite")
				if ignite != null and _combat().is_alive(c) and _state().has(c, "Oiled"):
					_state().remove(c, "Oiled")
					if _combat().burn(caster, c, ignite.Damage, ignite.Ticks, definition.Id):
						Net.event("Ignited", {"Target": c.cid, "Source": caster.cid, "AbilityId": definition.Id, "Duration": ignite.Ticks})
		if effect.has("Ignite"):
			_ignite_oil_pools(context, center, radius, effect.Ignite)
		Net.event("GambleLanded", {"Caster": caster.cid, "AbilityId": definition.Id, "Pick": pick, "Position": center, "Radius": radius, "Hits": _cids(struck)}))


## An enemy in an oil puddle is Oiled and Slowed; standing in it extends both quietly.
func _coat(context: Dictionary, c: Combatant, duration: float) -> void:
	if _state().has(c, "Oiled"):
		if not _state().has(c, "Invulnerable"):
			_state().apply(c, "Oiled", duration)
			_state().apply(c, "Slowed", duration)
	elif _combat().apply_status(context.Caster, c, "Oiled", duration):
		_combat().apply_status(context.Caster, c, "Slowed", duration)


## OilPool: a glob lobbed to the target point splashes into a puddle lasting Duration.
func _throw_oil(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	var oil: Dictionary = definition.OilPool
	var center: Vector3 = context.TargetPoint
	var radius: float = definition.Area.Radius
	var caster: Combatant = context.Caster
	Net.event("OilThrown", {"Caster": caster.cid, "AbilityId": definition.Id, "From": caster.global_position, "Position": center, "FlightTime": oil.FlightTime})
	server.sched.delay(oil.FlightTime, func():
		if not _combat().is_alive(caster):
			return
		_next_pool_id += 1
		var pool := {"Id": _next_pool_id, "Caster": caster, "Position": center, "Radius": radius}
		_oil_pools[pool.Id] = pool
		Net.event("OilPoolCreated", {"Id": pool.Id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": center, "Radius": radius, "Duration": oil.Duration})
		var run := {"Elapsed": 0.0}
		server.sched.every(oil.TickInterval, func():
			if run.Elapsed >= oil.Duration or not is_same(_oil_pools.get(pool.Id), pool) or not _combat().is_alive(caster):
				if is_same(_oil_pools.get(pool.Id), pool):
					_oil_pools.erase(pool.Id)
					Net.event("OilPoolEnded", {"Id": pool.Id, "Reason": "Expired"})
				return false
			for c in _combat().combatants():
				if c.alive and _combat().can_affect(caster, c, "Enemies") and Geo.flat(c.global_position - center).length() <= radius:
					_coat(context, c, oil.OilDuration)
			run.Elapsed += oil.TickInterval
			return true))


## Fire with Ignite reaching an oil puddle of the caster's team: it goes up in flames and is gone, and
## every enemy standing in it starts burning.
func _ignite_oil_pools(context: Dictionary, center: Vector3, radius: float, ignite: Dictionary) -> void:
	for id in _oil_pools.keys():
		var pool: Dictionary = _oil_pools[id]
		if _combat().can_affect(context.Caster, pool.Caster, "Allies") and Geo.flat(pool.Position - center).length() <= radius + pool.Radius:
			_oil_pools.erase(id)
			Net.event("OilPoolEnded", {"Id": id, "Reason": "Ignited"})
			for c in _combat().combatants():
				if c.alive and _combat().can_affect(context.Caster, c, "Enemies") \
						and Geo.flat(c.global_position - pool.Position).length() <= pool.Radius and not _state().has(c, "Burning"):
					_state().remove(c, "Oiled")
					if _combat().burn(context.Caster, c, ignite.Damage, ignite.Ticks, context.Definition.Id):
						Net.event("Ignited", {"Target": c.cid, "Source": context.Caster.cid, "AbilityId": context.Definition.Id, "Duration": ignite.Ticks})


## Marks the target area for everyone, then resolves each strike: a telegraph for Area.Warning, then an
## area hit. Area.Tick: enemies anywhere in the area take Damage every Interval and the strikes are visual.
func ground_area(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	if definition.has("Splash"):
		_throw_splash(context)
		return
	if definition.has("Gamble"):
		_throw_gamble(context)
		return
	if definition.has("OilPool"):
		_throw_oil(context)
		return
	if definition.has("Whirlpool"):
		_open_whirlpool(context)
		return
	if definition.has("Bloom"):
		server.ostra.throw_bloom(context)
		return
	if definition.has("Spindle"):
		server.ariadne.plant(context)
		return
	if definition.has("Sinkhole"):
		server.khepri.sinkhole(context)
		return
	if definition.has("GlacialShard"):
		server.skadi.shard(context)
		return
	if definition.has("Sentinel"):
		server.skadi.sentinel(context)
		return
	if definition.has("Blizzard"):
		server.skadi.blizzard(context)
		return
	if definition.has("Lanterns"):
		server.tamamo.lanterns(context)
		return
	var caster: Combatant = context.Caster
	var throw = definition.get("Rod")
	if throw != null:
		Net.event("RodThrown", {"Caster": caster.cid, "AbilityId": definition.Id, "From": caster.global_position, "To": context.TargetPoint, "FlightTime": throw.FlightTime})
		server.sched.delay(throw.FlightTime, func():
			if _combat().is_alive(caster):
				server.rods.plant(caster, context.TargetPoint))
		return
	var area: Dictionary = definition.Area
	var center: Vector3 = context.TargetPoint
	var strikes: Array = area.get("Strikes", [{"Offset": Vector2.ZERO, "Delay": 0.0}])
	var last_delay := 0.0
	for strike in strikes:
		last_delay = maxf(last_delay, strike.Delay)
	var duration: float = last_delay + area.Warning
	Net.event("AreaMarked", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": center, "Radius": area.Radius, "Duration": duration})
	var tick = area.get("Tick")
	if tick != null:
		var run := {"Elapsed": 0.0}
		server.sched.every(tick.Interval, func():
			if run.Elapsed > duration + 1e-3 or not _combat().is_alive(caster):
				return false
			_resolve_area(context, center, area.Radius, tick.Damage)
			run.Elapsed += tick.Interval
			return true)
	for strike in strikes:
		var offset: Vector2 = strike.Offset
		var position: Vector3 = center + Vector3(offset.x, 0.0, offset.y) * area.Radius
		server.sched.delay(strike.Delay, func():
			if not _combat().is_alive(caster):
				return
			Net.event("AreaTelegraph", {"AbilityId": definition.Id, "Position": position, "Radius": area.StrikeRadius, "Duration": area.Warning})
			server.bot_intel.mark(caster, position, area.StrikeRadius, area.Warning + 0.1)
			server.sched.delay(area.Warning, func():
				if not _combat().is_alive(caster):
					return
				if tick == null:
					_resolve_area(context, position, area.StrikeRadius)
				Net.event("AreaImpact", {"AbilityId": definition.Id, "Position": position, "Radius": area.StrikeRadius})))


# ------------------------------------------------------------------ zones and self abilities

## Persistent zone: every TickInterval, enemies inside take Damage (and OnHit), allies inside are Shrouded
## (ShroudAllies), the caster inside is Invisible (CasterInvisible). Follow: centred on the caster.
func _run_zone(context: Dictionary, start_center: Vector3) -> void:
	var definition: Dictionary = context.Definition
	var zone: Dictionary = definition.Zone
	var caster: Combatant = context.Caster
	_next_zone_id += 1
	var zone_id := _next_zone_id
	Net.event("ZoneCreated", {"Id": zone_id, "Caster": caster.cid, "AbilityId": definition.Id, "Position": start_center, "Radius": zone.Radius, "Duration": zone.Duration, "Follow": zone.get("Follow", false) == true})
	if not zone.get("Follow", false) and (float(definition.get("Damage", 0.0)) > 0.0 or definition.has("OnHit")):
		server.bot_intel.mark(caster, start_center, zone.Radius, zone.Duration)
	var run := {"Elapsed": 0.0, "Center": start_center}
	server.sched.every(zone.TickInterval, func():
		if run.Elapsed >= zone.Duration or not _combat().is_alive(caster):
			Net.event("ZoneEnded", {"Id": zone_id})
			return false
		if zone.get("Follow"):
			run.Center = _floor(caster.global_position)
		for c in _combat().combatants():
			if c.alive and not _underground(c) and Geo.flat(c.global_position - run.Center).length() <= zone.Radius:
				if _combat().can_affect(caster, c, definition.Affects):
					_hit(context, c)
				elif zone.get("ShroudAllies") and _combat().can_affect(caster, c, "Allies"):
					_state().apply(c, "Shrouded", zone.TickInterval + 0.15)
				if zone.get("CasterInvisible") and c == caster:
					_state().apply(c, "Invisible", zone.TickInterval + 0.15)
		run.Elapsed += zone.TickInterval
		return true)


## Who an AllyShield cast at `aim_point` lands on: the living ally (never the arena orb) within `range_` of
## the caster standing nearest the aim point, or the caster when they are nearest.
func ally_shield_target(caster: Combatant, aim_point: Vector3, range_: float) -> Combatant:
	var combat := _combat()
	var best: Combatant = caster
	var best_distance := Geo.flat(caster.global_position - aim_point).length()
	for c in combat.combatants():
		if c == caster or not c.alive or c.get_attr("Objective", false) == true or not combat.can_affect(caster, c, "Allies"):
			continue
		if Geo.flat(c.global_position - caster.global_position).length() > range_:
			continue
		var distance := Geo.flat(c.global_position - aim_point).length()
		if distance < best_distance:
			best = c
			best_distance = distance
	return best


func self_buff(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	var caster: Combatant = context.Caster
	var combat := _combat()
	# Storm: every one of the caster's rods is struck by lightning and explodes
	var storm = definition.get("Storm")
	if storm != null:
		Net.event("StormCalled", {"Caster": caster.cid, "AbilityId": definition.Id})
		for rod in server.rods.owned_by(caster):
			_detonate_rod(context, rod, storm, true)
		return
	if definition.has("Snap"):
		server.ariadne.snap(context)
		return
	if definition.has("Labyrinth"):
		server.ariadne.labyrinth(context)
		return
	if definition.has("Link"):
		server.ostra.link(context)
		return
	if definition.has("Seal"):
		server.oren.seal(context)
		return
	if definition.has("Final"):
		server.oren.final(context)
		return
	if definition.has("Sunrise"):
		server.ostra.sunrise(context)
		return
	if definition.has("DuneShell"):
		server.khepri.shell(context)
		return
	if definition.has("RollingSun"):
		server.khepri.roll(context)
		return
	if definition.has("Chorus"):
		server.lyra.chorus(context)
		return
	if definition.has("Crescendo"):
		server.lyra.crescendo(context)
		return
	if definition.has("Finale"):
		server.lyra.finale(context)
		return
	if definition.has("MirrorFox"):
		server.tamamo.mirror_fox(context)
		return
	if definition.has("Gates"):
		server.tamamo.gates(context)
		return
	var self_shield = definition.get("SelfShield")
	if self_shield != null:
		combat.add_shield(caster, self_shield.Amount, self_shield.Duration)
		Net.event("SelfShield", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": self_shield.Duration})
		return
	# AllyShield: the ally (or the caster) standing nearest the aim point, within Range of the caster if it
	# has one (Sanctuary has none: any distance)
	var ally_shield = definition.get("AllyShield")
	if ally_shield != null:
		var target := ally_shield_target(caster, context.get("AimPoint", caster.global_position), float(ally_shield.get("Range", INF)))
		combat.add_shield(target, ally_shield.Amount, ally_shield.Duration, caster)
		Net.event("SelfShield", {"Caster": caster.cid, "Target": target.cid, "AbilityId": definition.Id, "Duration": ally_shield.Duration})
		return
	var team_shield = definition.get("TeamShield")
	if team_shield != null:
		var centre := caster.global_position
		var shielded := []
		for c in combat.combatants():
			if c.alive and combat.can_affect(caster, c, "Allies") and Geo.flat(c.global_position - centre).length() <= team_shield.Radius:
				combat.add_shield(c, team_shield.Amount, team_shield.Duration, caster)
				shielded.append(c)
		Net.event("TeamShield", {"Caster": caster.cid, "AbilityId": definition.Id, "Radius": team_shield.Radius, "Targets": _cids(shielded), "Duration": team_shield.Duration})
		return
	# Statue: turned to gold (Gilded + Invulnerable), healing over Duration; then the gold bursts
	var statue = definition.get("Statue")
	if statue != null:
		_state().apply(caster, "Gilded", statue.Duration)
		combat.apply_status(null, caster, "Invulnerable", statue.Duration)
		Net.event("StatueStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": statue.Duration})
		var ticks := int(statue.HealTicks)
		for i in range(1, ticks + 1):
			server.sched.delay(statue.Duration * i / ticks, func(): combat.heal(caster, caster, statue.Heal / ticks))
		server.sched.delay(statue.Duration, func():
			if not combat.is_alive(caster):
				return
			var centre := _floor(caster.global_position)
			var reach: float = statue.Radius + Config.COMBAT.HitboxRadius * 0.5
			var struck := []
			for c in combat.combatants():
				if c.alive and combat.can_affect(caster, c, "Enemies") and Geo.flat(c.global_position - centre).length() <= reach:
					struck.append(c)
					_hit(context, c, statue.Damage)
					var push = statue.get("Knockback")
					if push != null and combat.is_alive(c) and not _state().has(c, "Invulnerable"):
						var direction := Geo.flat_unit(c.global_position - centre, caster.facing())
						server.forced.push(c, direction, push.Distance, push.Duration, caster)
			Net.event("StatueBurst", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": statue.Radius, "Hits": _cids(struck)}))
		return
	var burrow = definition.get("Burrow")
	if burrow != null:
		_burrow(context, burrow)
		return
	var phase: Dictionary = definition.Phase
	combat.apply_status(null, caster, "Invulnerable", phase.Duration)
	_state().begin_phase(caster, phase.Duration, phase.get("MoveSpeedMultiplier", 1.0))
	Net.event("PhaseStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": phase.Duration})


## Burrow: underground until it runs out or the slot is pressed again (context.Hold); then the caster stops
## for SurfaceTime (still underground; everyone sees the area) and bursts out, hitting enemies round the
## hole and shielding the caster ShieldPerHit for each. Underground: invulnerable, projectiles pass over,
## passes under ability walls (the body's collision mask drops them while Burrowed).
func _burrow(context: Dictionary, burrow: Dictionary) -> void:
	var caster: Combatant = context.Caster
	var definition: Dictionary = context.Definition
	var combat := _combat()
	var hold: float = burrow.Duration + 1.0 # the surfacing ends these, not the clock
	combat.apply_status(null, caster, "Invulnerable", hold)
	_state().begin_burrow(caster, hold, burrow.get("MoveSpeedMultiplier", 1.0))
	Net.event("BurrowStarted", {"Caster": caster.cid, "AbilityId": definition.Id, "Duration": burrow.Duration})
	var surface := func(reason: String):
		_state().remove(caster, "Burrowed")
		_state().remove(caster, "Invulnerable")
		if reason == "Died" or not combat.is_alive(caster):
			return
		var centre := _floor(caster.global_position)
		var struck := _resolve_area(context, centre, burrow.Radius)
		var landed := 0
		for c in struck:
			if not _state().has(c, "Invulnerable"):
				landed += 1
		var shield: float = landed * burrow.ShieldPerHit
		if shield > 0.0:
			combat.add_shield(caster, shield, burrow.ShieldDuration)
		Net.event("BurrowSurfaced", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": centre, "Radius": burrow.Radius, "Hits": _cids(struck), "Shield": shield, "ShieldDuration": burrow.ShieldDuration})
	context.Hold.call(burrow.Duration, func(reason: String):
		var pause: float = burrow.get("SurfaceTime", 0.0)
		if reason == "Died" or pause <= 0.0 or not combat.is_alive(caster):
			surface.call(reason)
			return
		_state().apply(caster, "Planted", pause)
		Net.event("BurrowSurfacing", {"Caster": caster.cid, "AbilityId": definition.Id, "Position": _floor(caster.global_position), "Radius": burrow.Radius, "Duration": pause})
		server.bot_intel.mark(caster, caster.global_position, burrow.Radius, pause + 0.1)
		server.sched.delay(pause, func(): surface.call(reason)))


func counter(context: Dictionary) -> void:
	server.counters.begin(context.Caster, context.Definition)


## Ring = { Radius, Segments, Height, Thickness }: a solid ring of wall round the caster (ability-wall
## geometry for movement, dashes, projectiles and sight; only a Burrow passes under it) until context.Hold
## ends it. Anyone standing on its line is first pushed off to whichever side they are on.
func _raise_ring(context: Dictionary, wall_def: Dictionary) -> void:
	var ring: Dictionary = wall_def.Ring
	var caster: Combatant = context.Caster
	var centre := _floor(caster.global_position)
	_next_ring_id += 1
	var id := _next_ring_id
	var band: float = ring.Thickness / 2.0 + Config.COMBAT.CharacterRadius + 0.2
	for c in _combat().combatants():
		var offset := Geo.flat(c.global_position - centre)
		var distance := offset.length()
		if c.alive and absf(distance - ring.Radius) < band:
			var out := offset.normalized() if distance > 0.05 else Vector3.RIGHT
			var inward: bool = distance < ring.Radius
			var goal: float = ring.Radius - band - 0.1 if inward else ring.Radius + band + 0.1
			server.forced.push(c, -out if inward else out, absf(goal - distance), 0.12, caster)
	var wall := StaticBody3D.new()
	wall.name = "Ring%d" % id
	wall.collision_layer = Config.LAYER_ABILITY_WALL
	wall.collision_mask = 0
	var segments := int(ring.Segments)
	var chord: float = 2.0 * ring.Radius * sin(PI / segments) + ring.Thickness * 0.5 # overlapping, no gaps
	for i in range(segments):
		var angle := (i + 0.5) / segments * TAU
		var position := centre + Vector3(cos(angle) * ring.Radius, ring.Height / 2.0, sin(angle) * ring.Radius)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(chord, ring.Height, ring.Thickness)
		shape.shape = box
		shape.transform = Transform3D(Basis.looking_at(Geo.flat(centre - position).normalized(), Vector3.UP), position)
		wall.add_child(shape)
	Net.event("WallRaised", {"Id": id, "Caster": caster.cid, "AbilityId": context.Definition.Id, "Position": centre, "Radius": ring.Radius, "Segments": segments, "Height": ring.Height, "Thickness": ring.Thickness, "Duration": wall_def.Duration})
	var holder := {"Wall": wall, "Up": true}
	# solid once the pushes have cleared its line (joined clients raise their own copy from WallRaised)
	server.sched.delay(0.15, func():
		if holder.Up:
			server.world.ability_walls.add_child(wall))
	context.Hold.call(wall_def.Duration, func(reason: String):
		holder.Up = false
		if is_instance_valid(wall):
			wall.queue_free()
		Net.event("WallLowered", {"Id": id, "Caster": caster.cid, "Reason": reason}))


## Barrier = { Distance, Length, Duration }: a wall in front of the caster, square to their aim, that stops
## enemy projectiles. { Radius, Duration }: a bubble at the cursor instead. { Ring }: a solid ring (above).
func barrier(context: Dictionary) -> void:
	var wall_def: Dictionary = context.Definition.Barrier
	var caster: Combatant = context.Caster
	if wall_def.has("Ring"):
		_raise_ring(context, wall_def)
		return
	if wall_def.has("Sandwall"):
		server.khepri.sandwall(context)
		return
	if wall_def.has("Radius"):
		var centre: Vector3 = context.TargetPoint
		var dome_id: int = server.projectiles.add_dome(caster, centre, wall_def.Radius, wall_def.Duration)
		Net.event("DomeRaised", {"Id": dome_id, "Caster": caster.cid, "AbilityId": context.Definition.Id, "Position": centre, "Radius": wall_def.Radius, "Duration": wall_def.Duration})
		return
	var centre: Vector3 = _floor(caster.global_position) + context.Direction * wall_def.Distance
	var across := Vector3(-context.Direction.z, 0.0, context.Direction.x)
	var a: Vector3 = centre - across * wall_def.Length / 2.0
	var b: Vector3 = centre + across * wall_def.Length / 2.0
	var id: int = server.projectiles.add_barrier(caster, a, b, wall_def.Duration)
	Net.event("BarrierRaised", {"Id": id, "Caster": caster.cid, "AbilityId": context.Definition.Id, "From": a, "To": b, "Duration": wall_def.Duration})


## Centred on the caster at release: a persistent Zone if defined, otherwise an instant Area hit.
## CleanseAllies: the hit also removes every debuff from allies inside, the caster included.
func self_area(context: Dictionary) -> void:
	var definition: Dictionary = context.Definition
	var caster: Combatant = context.Caster
	var center := _floor(caster.global_position)
	if definition.has("Zone"):
		_run_zone(context, center)
		return
	var radius: float = definition.Area.Radius
	var struck := _resolve_area(context, center, radius)
	var on_hit = definition.get("OnHit")
	if on_hit is Dictionary and on_hit.has("Ignite"):
		_ignite_oil_pools(context, center, radius, on_hit.Ignite)
	var washed := []
	if definition.get("CleanseAllies"):
		var reach: float = radius + Config.COMBAT.HitboxRadius * 0.5
		for c in _combat().combatants():
			if c.alive and _combat().can_affect(caster, c, "Allies") and Geo.flat(c.global_position - center).length() <= reach:
				var removed := _combat().cleanse(c)
				if _clear_marks(c):
					removed.append("Marks")
				if not removed.is_empty():
					washed.append(c)
					Net.event("Cleansed", {"Target": c.cid, "Removed": removed})
	Net.event("AreaImpact", {"AbilityId": definition.Id, "Position": center, "Radius": radius, "Hits": _cids(struck), "Cleansed": _cids(washed)})
