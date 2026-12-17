class_name ArenaEventService
extends RefCounted
## Round events in the arena (port of ArenaEventService; Config.ARENA_EVENTS), started by MatchService
## when a round's fight begins:
##   The centre orb: OrbSpawnTime after FIGHT a neutral combatant (TeamId "Neutral", ChampionId "CenterOrb",
##     attr Objective) appears over the arena centre. Every ability can hit it like an enemy; it never moves,
##     takes no wounds and cannot be petrified. Whoever lands the killing blow (or else the last hit) wins it
##     for their team: each living member gets OrbMaxHealth of lost MaxHealth back
##     (CombatService.restore_max_health), then OrbHeal health. OrbRespawnTime after it breaks, a fresh orb
##     appears again, for as long as the round runs.
##   The storm: StormStartTime after FIGHT the safe circle closes in on the centre over StormCloseTime and
##     stays at StormEndRadius. A round fighter continuously outside it for StormDelay takes a tick, then one
##     every StormTickInterval while it stays out (stepping back in resets the timer). A tick deals
##     StormDamage ("Storm") and lowers MaxHealth by StormMaxHealthLoss for the rest of the round (on top of
##     wounds; Health is clamped to it). MaxHealth reaching 0 kills, credited to the storm (no killer).
##     The orb's restore can give storm losses back too, never above BaseMaxHealth.
## MatchService sends `storm` and the orb's cid with its MatchState (ArenaStorm reads the circle).
## Clients also hear Net "ArenaEvent" {Kind: "OrbSpawned", Position, Cid} / {Kind: "OrbDestroyed", TeamId,
## Position} / {Kind: "StormClosing"}.
## Not ported: the invisible collider that made the Roblox orb solid for movement and dashes.

const ORB_TEAM := "Neutral"

var server
var storm: Dictionary = {} # StartsAt, ClosedAt, StartRadius, EndRadius, Centre; {} with no round running
var orb_spawns_at := 0.0 # Net.now()
var orb: Combatant = null
var orb_spawned := false # this round (the first orb has appeared)
var claimed_listeners: Array = [] # Callable(team_id: String) ("" if nobody could be credited)
var changed_listeners: Array = [] # Callable(): the orb appeared or went (the match state changed)

var _token := 0
var _round_combatants := Callable() # () -> Array of the round's fighters
var _orb_home := Vector3.ZERO
var _last_hit_team := ""
var _outside: Dictionary = {} # cid -> Net.now() of its next storm tick, while it stays outside
var storm_log: Dictionary = {} # cid -> {Ticks, MaxHealthLost} this round (tests; cleared when a round starts)


func _init(owner_server) -> void:
	server = owner_server
	server.combat.damaged_listeners.append(_on_damaged)
	server.combat.died_listeners.append(_on_died)


func settings() -> Dictionary:
	return Config.ARENA_EVENTS


## Starts the orb and storm timers for a round whose fight began at `started_at` (Net.now()).
## `combatants` returns the round's fighters (storm damage, the orb's reward).
func start_round(started_at: float, combatants: Callable) -> void:
	stop_round()
	var token := _token
	var s := settings()
	_round_combatants = combatants
	storm_log.clear()
	orb_spawns_at = started_at + float(s.OrbSpawnTime)
	storm = {
		"StartsAt": started_at + float(s.StormStartTime),
		"ClosedAt": started_at + float(s.StormStartTime) + float(s.StormCloseTime),
		"StartRadius": float(s.StormStartRadius),
		"EndRadius": float(s.StormEndRadius),
		"Centre": Config.ARENA.Center,
	}
	server.sched.delay(maxf(orb_spawns_at - Net.now(), 0.0), func():
		if _token == token:
			_spawn_orb())
	server.sched.delay(maxf(float(storm.StartsAt) - Net.now(), 0.0), func():
		if _token == token:
			Net.event("ArenaEvent", {"Kind": "StormClosing"}))


## Ends the round's events: removes the orb and the storm.
func stop_round() -> void:
	_token += 1
	_round_combatants = Callable()
	storm = {}
	orb_spawned = false
	_outside.clear()
	_remove_orb()


## The orb while it stands, else null.
func live_orb() -> Combatant:
	return orb if is_instance_valid(orb) and orb.alive else null


func _remove_orb() -> void:
	if is_instance_valid(orb):
		server.despawn(orb)
	orb = null
	_last_hit_team = ""


func _spawn_orb() -> void:
	_remove_orb()
	var s := settings()
	var centre: Vector3 = Config.ARENA.Center
	var c: Combatant = server.spawn_combatant({
		"Name": "Arcane Orb", "TeamId": ORB_TEAM, "ChampionId": "CenterOrb", "Peer": 0, "Position": centre,
		"Facing": Vector3.FORWARD,
	})
	server.combat.register(c, ORB_TEAM, "CenterOrb", float(s.OrbHealth), false)
	c.set_attr("Objective", true)
	server.state.set_base_move_speed(c, 0.0)
	orb = c
	orb_spawned = true
	_orb_home = c.global_position
	Net.event("ArenaEvent", {"Kind": "OrbSpawned", "Position": _orb_home, "Cid": c.cid})
	for fn in changed_listeners:
		fn.call()


func _fighters() -> Array:
	return _round_combatants.call() if _round_combatants.is_valid() else []


func _on_damaged(target, _amount: float, source, _ability_id) -> void:
	if target == orb and is_instance_valid(source) and source.team != ORB_TEAM:
		_last_hit_team = source.team


func _on_died(c, killer) -> void:
	if c != orb or orb == null:
		return
	var s := settings()
	var team := _last_hit_team
	if is_instance_valid(killer) and killer.team != ORB_TEAM:
		team = killer.team
	if team != "":
		for member in _fighters():
			if is_instance_valid(member) and member.alive and member.team == team:
				server.combat.restore_max_health(member, float(s.OrbMaxHealth))
				server.combat.heal(null, member, float(s.OrbHeal))
	Net.event("ArenaEvent", {"Kind": "OrbDestroyed", "TeamId": team, "Position": _orb_home})
	for fn in claimed_listeners:
		fn.call(team)
	var dead := orb
	var token := _token
	server.sched.delay(0.2, func():
		if _token == token and orb == dead:
			_remove_orb()
			for fn in changed_listeners:
				fn.call())
	# the next orb
	orb_spawns_at = Net.now() + float(s.OrbRespawnTime)
	server.sched.delay(float(s.OrbRespawnTime), func():
		if _token == token and orb == null:
			_spawn_orb())


## Every physics frame (Server): keeps the orb in place and burns everyone outside the storm.
func tick(_dt: float) -> void:
	var standing := live_orb()
	if standing != null:
		# the orb never moves (pulls and knockbacks may try)
		if Geo.flat(standing.global_position - _orb_home).length() > 0.05:
			standing.global_position = _orb_home
		standing.forced_until = 0.0
		standing.dash_active = false
	if storm.is_empty():
		return
	var s := settings()
	var t := Net.now()
	var p := ArenaStorm.phase(storm, t)
	if p == "" or p == "Waiting":
		return
	for c in _fighters():
		if not is_instance_valid(c) or not c.alive or not ArenaStorm.is_outside(storm, c.global_position, t):
			if is_instance_valid(c):
				_outside.erase(c.cid) # back inside (or gone): the delay starts over
			continue
		if not _outside.has(c.cid):
			_outside[c.cid] = t + float(s.StormDelay)
		elif t >= float(_outside[c.cid]):
			_outside[c.cid] = float(_outside[c.cid]) + float(s.StormTickInterval)
			_storm_tick(c)


## One storm tick: StormDamage, then StormMaxHealthLoss off MaxHealth (Health clamped to it; 0 kills).
func _storm_tick(c: Combatant) -> void:
	var s := settings()
	var entry: Dictionary = storm_log.get(c.cid, {"Ticks": 0, "MaxHealthLost": 0.0})
	storm_log[c.cid] = entry
	entry.Ticks += 1
	server.combat.apply_damage(c, float(s.StormDamage), null, "Storm", "Magic")
	if not c.alive:
		return
	var max_health: float = c.get_attr("MaxHealth", 0.0)
	var lowered := maxf(max_health - float(s.StormMaxHealthLoss), 0.0)
	entry.MaxHealthLost += max_health - lowered
	c.set_attr("MaxHealth", lowered)
	if lowered <= 0.0:
		server.combat.kill(c, null)
	elif c.get_attr("Health", 0.0) > lowered:
		c.set_attr("Health", lowered)
