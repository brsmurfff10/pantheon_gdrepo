class_name TrainingService
extends RefCounted
## Training dummies for the practice range (port of TrainingService). Dummies are ordinary combatants, so
## they go through exactly the same damage, team and status rules as players. Shooters cast at practising
## players they can see; brawlers attack the ally dummies, so there is incoming fire to dodge and allies to
## keep alive. Fallen dummies come back at their station after Config.PRACTICE.RespawnDelay.

const CHAMPION_ID := "TrainingDummy"

# Stations: Position is an offset from Config.PRACTICE.Center; Strafe walks back and forth along Strafe.
const SPECS := [
	{"Name": "Target Dummy", "TeamId": "B", "Position": Vector3(-36, 0, -12), "Facing": Vector3.RIGHT},
	{"Name": "Strafing Dummy", "TeamId": "B", "Position": Vector3(-25, 0, -2), "Facing": Vector3.RIGHT, "Strafe": Vector3(0, 0, 8)},
	{"Name": "Heavy Dummy", "TeamId": "B", "Position": Vector3(-36, 0, 9), "Facing": Vector3.RIGHT, "MaxHealth": 2000.0},
	{"Name": "Shooter Dummy", "TeamId": "B", "Position": Vector3(20, 0, -24), "Facing": Vector3.BACK, "Behavior": "Shooter", "Attack": "ArcaneBolt", "Interval": 1.6, "Reach": 48.0},
	{"Name": "Shooter Dummy", "TeamId": "B", "Position": Vector3(34, 0, -24), "Facing": Vector3.BACK, "Behavior": "Shooter", "Attack": "ArcaneBolt", "Interval": 1.6, "Reach": 48.0},
	{"Name": "Ally Dummy", "TeamId": "A", "Position": Vector3(29, 0, 14), "Facing": Vector3.RIGHT, "MaxHealth": 300.0},
	{"Name": "Ally Dummy", "TeamId": "A", "Position": Vector3(38, 0, 23), "Facing": Vector3.RIGHT, "MaxHealth": 300.0},
	{"Name": "Brawler Dummy", "TeamId": "B", "Position": Vector3(32.5, 0, 14), "Facing": Vector3.LEFT, "Behavior": "Brawler", "Attack": "KorrinJab", "Interval": 1.4, "Reach": 7.0},
	{"Name": "Brawler Dummy", "TeamId": "B", "Position": Vector3(41.5, 0, 23), "Facing": Vector3.LEFT, "Behavior": "Brawler", "Attack": "KorrinJab", "Interval": 1.4, "Reach": 7.0},
]

var server
var active := false
var _generation := 0 # bumped on every start/stop so stale respawns and behaviours end
var _spec_by_cid: Dictionary = {}


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)


func start_practice() -> void:
	if active:
		return
	active = true
	_generation += 1
	for spec in SPECS:
		_spawn(spec)


func stop_practice() -> void:
	if not active:
		return
	active = false
	_generation += 1
	for cid in _spec_by_cid.keys():
		var c = server.world.get_combatant(cid)
		if c != null:
			server.projectiles.cancel_owned_by(c)
			server.despawn(c)
	_spec_by_cid.clear()


func _spawn(spec: Dictionary) -> void:
	var champion := Defs.champion(CHAMPION_ID)
	var position: Vector3 = Config.PRACTICE.Center + spec.Position
	var c: Combatant = server.spawn_combatant({
		"Name": spec.Name, "TeamId": spec.TeamId, "ChampionId": CHAMPION_ID, "Peer": 0,
		"Position": position, "Facing": spec.Facing,
	})
	server.combat.register(c, spec.TeamId, CHAMPION_ID, spec.get("MaxHealth", champion.MaxHealth))
	server.state.set_base_move_speed(c, champion.MoveSpeed)
	_spec_by_cid[c.cid] = spec
	var generation := _generation
	if spec.has("Strafe"):
		var run := {"Sign": 1.0}
		server.sched.each_frame(func(_dt):
			if generation != _generation or not server.combat.is_alive(c):
				return false
			var goal: Vector3 = position + spec.Strafe * run.Sign
			var offset := Geo.flat(goal - c.global_position)
			if offset.length() < 0.5:
				run.Sign = -run.Sign
			c.move_velocity = offset.normalized() * c.get_attr("MoveSpeed", 0.0)
			return true)
	if spec.has("Behavior"):
		_run_attacks(c, spec, generation)


func _nearest_enemy(c: Combatant, reach: float, accepts: Callable):
	var best = null
	var best_distance := reach
	for other in server.combat.combatants():
		if other.alive and other.team != c.team and accepts.call(other):
			var distance := Geo.flat(other.global_position - c.global_position).length()
			if distance <= best_distance:
				best = other
				best_distance = distance
	return best


func _pick_target(c: Combatant, spec: Dictionary):
	if spec.Behavior == "Shooter":
		# line of sight at projectile height, so cover walls and pillars really block it
		var height: float = Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
		var from := Vector3(c.global_position.x, height, c.global_position.z)
		return _nearest_enemy(c, spec.Reach, func(o): return o.peer_id != 0 and not ArenaQuery.is_blocked(from, Vector3(o.global_position.x, height, o.global_position.z)))
	return _nearest_enemy(c, spec.Reach, func(o): return o.peer_id == 0)


## Turns to face and casts spec.Attack at a target every spec.Interval (jittered) while alive.
func _run_attacks(c: Combatant, spec: Dictionary, generation: int) -> void:
	var attack := func():
		if generation != _generation or not server.combat.is_alive(c):
			return false
		var target = _pick_target(c, spec)
		if target != null:
			c.set_facing(target.global_position - c.global_position)
			server.abilities.force_cast(c, spec.Attack, target.global_position)
		return true
	server.sched.every(spec.Interval, attack, spec.Interval * randf_range(0.8, 1.2))


func _on_died(c: Combatant, _killer) -> void:
	var spec = _spec_by_cid.get(c.cid)
	if spec == null:
		return
	_spec_by_cid.erase(c.cid)
	var generation := _generation
	server.sched.delay(Config.PRACTICE.RespawnDelay, func():
		if is_instance_valid(c):
			server.despawn(c)
		if generation == _generation:
			_spawn(spec))
