class_name Server
extends Node
## The authoritative game: exists only in the process that hosts (offline practice or a host). Owns the
## services (the ports of the Roblox ServerScriptService modules), player sessions, combatant spawning,
## and position snapshots for joined clients.
##
## Requests from clients (Net.request): SelectChampion [id], EnterPractice [], LeavePractice [],
## PlayVsAI [champion, difficulty], SpectateAI [difficulty], LeaveMatch [], Rematch [],
## AbilityRequest [slot, aim, pick, origin], AbilityRelease [slot, aim], CancelCast [], ChargeStart [slot].

var world: World
var sched: Sched
var state: StateService
var combat: CombatService
var cooldowns: CooldownService
var counters: CounterService
var forced: ForcedMovement
var lag: LagCompensation
var projectiles: ProjectileService
var rods: RodService
var validation: MovementValidation
var abilities: AbilityService
var training: TrainingService
var ostra: OstraService
var ariadne: AriadneService
var oren: OrenService
var khepri: KhepriService
var skadi: SkadiService
var lyra: LyraService
var tamamo: TamamoService
var bot_intel: BotIntel
var bots: BotService
var arena_events: ArenaEventService
var matches: MatchService

var players: Dictionary = {} # peer -> {ChampionId, Cid, Practicing}
var _next_cid := 0
var _snapshot_accum := 0.0


func _init(game_world: World) -> void:
	world = game_world
	name = "Server"


func _ready() -> void:
	sched = Sched.new()
	sched.name = "Sched"
	add_child(sched)
	state = StateService.new(self)
	combat = CombatService.new(self)
	cooldowns = CooldownService.new(self)
	validation = MovementValidation.new(self)
	forced = ForcedMovement.new(self)
	counters = CounterService.new(self)
	lag = LagCompensation.new(self)
	projectiles = ProjectileService.new(self)
	rods = RodService.new(self)
	ostra = OstraService.new(self)
	ariadne = AriadneService.new(self)
	oren = OrenService.new(self)
	khepri = KhepriService.new(self)
	skadi = SkadiService.new(self)
	lyra = LyraService.new(self)
	tamamo = TamamoService.new(self)
	bot_intel = BotIntel.new()
	abilities = AbilityService.new(self)
	training = TrainingService.new(self)
	bots = BotService.new(self)
	arena_events = ArenaEventService.new(self)
	matches = MatchService.new(self)
	combat.died_listeners.append(_on_died)
	Net.server = self
	Net.peer_joined.connect(_on_peer_joined)
	Net.peer_left.connect(_on_peer_left)
	_add_player(Net.my_id())


func _exit_tree() -> void:
	if Net.server == self:
		Net.server = null


# ------------------------------------------------------------------ combatants

## Creates a combatant everywhere. info: Name, TeamId, ChampionId, Peer, Position, Facing.
func spawn_combatant(info: Dictionary) -> Combatant:
	_next_cid += 1
	info = info.duplicate()
	info.Cid = _next_cid
	info.FloorY = Config.ARENA.FloorY
	var c := world.add_combatant(info)
	var peer: int = info.get("Peer", 0)
	c.simulated = peer == 0 or peer == Net.my_id()
	c.proxy = not c.simulated
	Net.send_spawn(_spawn_info(c))
	Net.event("CombatantSpawned", {"Cid": c.cid, "Peer": peer})
	return c


func _spawn_info(c: Combatant) -> Dictionary:
	return {"Cid": c.cid, "Peer": c.peer_id, "Name": c.display_name, "TeamId": c.team, "ChampionId": c.champion_id,
		"Position": c.global_position, "Facing": c.facing(), "FloorY": c.floor_y, "Attrs": c.attrs}


func despawn(c: Combatant) -> void:
	if not is_instance_valid(c):
		return
	projectiles.cancel_owned_by(c)
	state.forget(c)
	cooldowns.forget(c)
	validation.untrack(c)
	Net.send_despawn(c.cid)
	Net.event("CombatantRemoved", {"Cid": c.cid})
	world.remove_combatant(c.cid)


func player_combatant(peer: int) -> Combatant:
	var session = players.get(peer)
	return world.get_combatant(session.Cid) if session != null else null


# ------------------------------------------------------------------ sessions

func _add_player(peer: int) -> void:
	players[peer] = {"ChampionId": Config.COMBAT.DefaultChampion, "Cid": 0, "Practicing": false}


func _on_peer_joined(peer: int) -> void:
	_add_player(peer)
	for c in world.combatant_list():
		Net.send_spawn(_spawn_info(c), peer)


func _on_peer_left(peer: int) -> void:
	matches.leave(peer)
	var c := player_combatant(peer)
	if c != null:
		despawn(c)
	players.erase(peer)
	abilities.forget_peer(peer)
	_update_practice()


func _update_practice() -> void:
	var anyone := false
	for session in players.values():
		anyone = anyone or session.Practicing
	if anyone:
		training.start_practice()
	else:
		training.stop_practice()


func _spawn_player(peer: int) -> void:
	var session: Dictionary = players[peer]
	var old := player_combatant(peer)
	if old != null:
		despawn(old)
	var champion := Defs.champion(session.ChampionId)
	var points := world.spawn_points("Practice")
	var point: Dictionary = points[(peer % points.size())] if not points.is_empty() else {"Position": Config.PRACTICE.Center}
	var c := spawn_combatant({
		"Name": "Player %d" % peer if peer != 1 else "You", "TeamId": "A", "ChampionId": session.ChampionId,
		"Peer": peer, "Position": point.Position, "Facing": Vector3.FORWARD,
	})
	combat.register(c, "A", session.ChampionId, champion.MaxHealth, true)
	state.set_base_move_speed(c, champion.MoveSpeed)
	cooldowns.reset_all(c, peer)
	if not c.simulated:
		validation.track(c, Config.PRACTICE)
	session.Cid = c.cid
	Net.event("YouAre", {"Cid": c.cid}, peer)


## A player's body for a match (MatchService), at `position` facing `facing`; replaces any body they had.
func spawn_match_player(peer: int, champion_id: String, team: String, position: Vector3, facing: Vector3) -> Combatant:
	var session = players.get(peer)
	if session != null:
		var old := player_combatant(peer)
		if old != null:
			despawn(old)
	var champion := Defs.champion(champion_id)
	var c := spawn_combatant({
		"Name": "Player %d" % peer if peer != 1 else "You", "TeamId": team, "ChampionId": champion_id,
		"Peer": peer, "Position": position, "Facing": facing,
	})
	combat.register(c, team, champion_id, champion.MaxHealth, true)
	state.set_base_move_speed(c, champion.MoveSpeed)
	cooldowns.reset_all(c, peer)
	if not c.simulated:
		validation.track(c, Config.ARENA)
	if session != null:
		session.Cid = c.cid
	Net.event("YouAre", {"Cid": c.cid}, peer)
	return c


func _on_died(c: Combatant, _killer) -> void:
	if c.peer_id == 0:
		return
	var peer := c.peer_id
	sched.delay(Config.PRACTICE.RespawnDelay, func():
		var session = players.get(peer)
		if session != null and session.Practicing and session.Cid == c.cid:
			_spawn_player(peer))


func handle_request(peer: int, method: String, args: Array) -> void:
	var session = players.get(peer)
	if session == null:
		return
	match method:
		"SelectChampion":
			var id = args[0] if args.size() > 0 else ""
			var champion := Defs.champion(str(id))
			if champion.is_empty() or not champion.get("Playable", true):
				return
			session.ChampionId = id
			if session.Practicing:
				_spawn_player(peer)
		"EnterPractice":
			matches.leave(peer)
			session.Practicing = true
			_update_practice()
			_spawn_player(peer)
		"LeavePractice":
			session.Practicing = false
			var c := player_combatant(peer)
			if c != null:
				despawn(c)
			session.Cid = 0
			_update_practice()
		"PlayVsAI":
			var id := str(args[0]) if args.size() > 0 else str(session.ChampionId)
			var champion := Defs.champion(id)
			if champion.is_empty() or not champion.get("Playable", true):
				return
			var difficulty := str(args[1]) if args.size() > 1 else str(Config.BOTS.DefaultDifficulty)
			session.ChampionId = id
			if session.Practicing:
				session.Practicing = false
				var old := player_combatant(peer)
				if old != null:
					despawn(old)
				session.Cid = 0
				_update_practice()
			if not matches.start_vs_ai(peer, id, difficulty):
				Net.event("Notice", {"Text": "The arena is busy. Try again when the current match ends."}, peer)
		"SpectateAI":
			var level := str(args[0]) if args.size() > 0 else str(Config.BOTS.DefaultDifficulty)
			if session.Practicing:
				session.Practicing = false
				_update_practice()
			var body := player_combatant(peer)
			if body != null:
				despawn(body)
			session.Cid = 0
			if not matches.start_spectate(peer, level):
				Net.event("Notice", {"Text": "The arena is busy. Try again when the current match ends."}, peer)
		"LeaveMatch":
			matches.leave(peer)
			session.Cid = 0
		"Rematch":
			matches.rematch(peer)
		"AbilityRequest":
			abilities.on_request(peer, player_combatant(peer), args[0] if args.size() > 0 else null,
				args[1] if args.size() > 1 else null, args[2] if args.size() > 2 else null, args[3] if args.size() > 3 else null)
		"AbilityRelease":
			abilities.on_release(peer, args[0] if args.size() > 0 else null, args[1] if args.size() > 1 else null)
		"CancelCast":
			abilities.on_cancel(peer, player_combatant(peer))
		"ChargeStart": # a hold-to-charge press (Skadi's Frost Javelin); the release is the AbilityRequest
			skadi.begin_charge(peer, player_combatant(peer), args[0] if args.size() > 0 else null)


## A joined client's report of where its own body is.
func handle_move(peer: int, position: Vector3, body_yaw: float) -> void:
	var c := player_combatant(peer)
	if c == null or c.simulated or not c.alive:
		return
	validation.check(c, position, body_yaw)


func _physics_process(dt: float) -> void:
	lag.record()
	bots.tick(dt)
	arena_events.tick(dt)
	projectiles.tick(dt)
	if Net.networked():
		_snapshot_accum += dt
		if _snapshot_accum >= 1.0 / Net.SNAPSHOT_RATE:
			_snapshot_accum = 0.0
			var data := []
			for c in world.combatant_list():
				data.append([c.cid, c.global_position.x, c.global_position.z, c.yaw()])
			Net.send_snapshot(Net.now(), data)
