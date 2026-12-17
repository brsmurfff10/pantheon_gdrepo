class_name MatchService
extends RefCounted
## VS AI matches on the Arena (a simplified port of MatchService, for its Play vs AI mode).
##
## An unranked match, Config.BOTS.VsAITeamSize a side: the player (team A) and AI bots (BotService) in
## every other slot, each team one Melee, one Ranged and one Healer (the player's champion covers its
## own lane), no champion twice on a team. Every fighter takes wounds (CombatService.register), so
## healers can't stall a round forever. It starts at once (no lobby or countdown) and runs:
##   PreRound  everyone spawns at the Arena's team spawns, frozen (Preparing) and invulnerable
##   Fighting  until a team is eliminated (no round timer: ArenaEventService's centre orb appears
##             Config.ARENA_EVENTS.OrbSpawnTime in and its storm closes in from StormStartTime; see also
##             Config.BOTS.RoundSafetyLimit)
##   RoundEnd  result banner; then the next round, or MatchEnd once a team has RoundsToWin
##   MatchEnd  results; then everything is cleared and the player goes back to the menu
## Clients hear every change as one "MatchState" event (see _state_data: it carries the orbs claimed per
## team, the storm circle and the orb's cid too) and "MatchClosed" at the end. Every participant's
## scoreboard stats (CombatService.stat_listeners: Damage, Protection = Healing + Shielding, Disables) are
## kept per round; they ride on MatchState and, once a second while a match runs, on "MatchStats"
## (see stats_data) for the hold-Tab scoreboard.
## Requests: PlayVsAI [champion, difficulty], LeaveMatch [], Rematch [].
## An all-AI match (start_all_ai) runs the same flow with no player, for tests.

signal match_ended(result: Dictionary)

const LANES := ["Melee", "Ranged", "Healer"]
## One round's (or the match's) scoreboard figures for a participant.
const STAT_KEYS := ["Damage", "Objective", "Healing", "Shielding", "Disable", "Disables"]
const STATS_INTERVAL := 1.0 # seconds between MatchStats broadcasts

var server
var match_data = null # Dictionary while a match runs
var phase := "None"
var phase_ends_at := 0.0 # Net.now()
var _generation := 0 # bumped on every phase change, so stale timers do nothing
var arena_events_enabled := true # the centre orb and the closing storm (tests can turn them off)


func _init(owner_server) -> void:
	server = owner_server
	server.combat.died_listeners.append(_on_died)
	server.combat.stat_listeners.append(_on_stat)
	server.arena_events.claimed_listeners.append(_on_orb_claimed)
	server.arena_events.changed_listeners.append(_on_arena_changed)


func active() -> bool:
	return match_data != null


func participant_of_peer(peer: int):
	if match_data == null:
		return null
	for p in match_data.Participants:
		if p.Peer == peer and not p.IsBot:
			return p
	return null


# ------------------------------------------------------------------ starting

## VS AI for one player: their champion on team A, bots everywhere else. False if a match is running.
func start_vs_ai(peer: int, champion_id: String, difficulty: String, rounds_to_win := -1) -> bool:
	if match_data != null:
		return false
	var humans := [{"Peer": peer, "ChampionId": champion_id, "TeamId": "A"}]
	_begin(humans, {"A": [], "B": []}, int(Config.BOTS.VsAITeamSize), difficulty, rounds_to_win)
	return true


## An all-AI match (tests): `team_a` / `team_b` are champion ids (missing slots get lane picks).
func start_all_ai(team_a: Array, team_b: Array, difficulty: String, rounds_to_win := 1) -> bool:
	if match_data != null:
		return false
	_begin([], {"A": team_a, "B": team_b}, int(Config.BOTS.VsAITeamSize), difficulty, rounds_to_win)
	return true


## Spectate AI: an all-AI 3v3 (each side one random champion per lane, at `difficulty`) watched by `peer`, who
## has no body (MatchState's Spectators lists them; the client follows a fighter). False if a match is running.
func start_spectate(peer: int, difficulty: String, rounds_to_win := -1) -> bool:
	if match_data != null:
		return false
	_begin([], {"A": [], "B": []}, int(Config.BOTS.VsAITeamSize), difficulty, rounds_to_win, [peer])
	return true


func is_spectator(peer: int) -> bool:
	return match_data != null and match_data.Spectators.has(peer)


func _begin(humans: Array, preset: Dictionary, team_size: int, difficulty: String, rounds_to_win: int, spectators: Array = []) -> void:
	if not Config.BOTS.Difficulties.has(difficulty):
		difficulty = Config.BOTS.DefaultDifficulty
	var participants := []
	var slots := {"A": 0, "B": 0}
	for human in humans:
		slots[human.TeamId] += 1
		participants.append(_participant(human.Peer, "You" if human.Peer == Net.my_id() else "Player %d" % human.Peer,
			human.TeamId, slots[human.TeamId], human.ChampionId, false, difficulty))
	for team in ["A", "B"]:
		var covered := {}
		var taken := {}
		for p in participants:
			if p.TeamId == team:
				covered[str(Defs.champion(p.ChampionId).get("Lane", ""))] = true
				taken[p.ChampionId] = true
		var lanes := LANES.filter(func(lane): return not covered.has(lane))
		var picks: Array = preset.get(team, [])
		while slots[team] < team_size:
			slots[team] += 1
			var champion_id: String
			if not picks.is_empty():
				champion_id = picks.pop_front()
				lanes.erase(str(Defs.champion(champion_id).get("Lane", "")))
			else:
				var lane: String = lanes.pop_front() if not lanes.is_empty() else LANES[server.bots.rng.randi_range(0, LANES.size() - 1)]
				champion_id = server.bots.pick_champion(lane, taken)
			taken[champion_id] = true
			participants.append(_participant(0, "%s (AI)" % Defs.champion(champion_id).DisplayName, team, slots[team], champion_id, true, difficulty))
	match_data = {
		"Participants": participants, "TeamSize": team_size, "Difficulty": difficulty, "Round": 0,
		"Score": {"A": 0, "B": 0}, "Orbs": {"A": 0, "B": 0}, "OrbClaims": [], "OrbSpawned": false, "RoundsToWin": rounds_to_win if rounds_to_win > 0 else int(Config.MATCH.RoundsToWin),
		"Winner": "", "LastRoundWinner": "", "RoundStartedAt": 0.0, "StartedAt": Net.now(), "RoundDurations": [],
		"Spectators": spectators.duplicate(),
	}
	var this_match: Dictionary = match_data
	server.sched.every(STATS_INTERVAL, func():
		if not is_same(match_data, this_match):
			return false
		Net.event("MatchStats", stats_data())
		return true)
	_start_round()


func _participant(peer: int, display: String, team: String, slot: int, champion_id: String, is_bot: bool, difficulty: String) -> Dictionary:
	return {
		"Peer": peer, "Name": display, "TeamId": team, "Slot": slot, "ChampionId": champion_id, "IsBot": is_bot,
		"Difficulty": difficulty, "Cid": 0, "Alive": true, "Damage": 0.0, "Kills": 0, "Rounds": [],
	}


static func blank_stats() -> Dictionary:
	var stats := {}
	for key in STAT_KEYS:
		stats[key] = 0.0
	return stats


## A stats dictionary rounded for the wire, with Protection (Healing + Shielding) added.
static func _rounded_stats(stats: Dictionary) -> Dictionary:
	var out := {}
	for key in STAT_KEYS:
		out[key] = snappedf(float(stats.get(key, 0.0)), 0.1) if key == "Disable" else roundf(float(stats.get(key, 0.0)))
	out.Protection = out.Healing + out.Shielding
	return out


## A participant's scoreboard: {"Rounds": [per-round stats], "Total": stats}.
static func participant_stats(p: Dictionary) -> Dictionary:
	var rounds := []
	var total := blank_stats()
	for round_stats in p.Rounds:
		rounds.append(_rounded_stats(round_stats))
		for key in STAT_KEYS:
			total[key] += float(round_stats.get(key, 0.0))
	return {"Rounds": rounds, "Total": _rounded_stats(total)}


# ------------------------------------------------------------------ phases

func _set_phase(new_phase: String, duration: float, then := Callable()) -> void:
	_generation += 1
	phase = new_phase
	phase_ends_at = Net.now() + duration if duration > 0.0 else 0.0
	if then.is_valid() and duration > 0.0:
		var generation := _generation
		server.sched.delay(duration, func():
			if generation == _generation:
				then.call())
	_broadcast()


func _freeze(c: Combatant, duration: float, protection: float) -> void:
	if duration > 0.0:
		server.state.apply(c, "Preparing", duration)
	server.state.apply(c, "Invulnerable", duration + protection)


func _freeze_all_living(duration: float) -> void:
	for p in match_data.Participants:
		var c: Combatant = server.world.get_combatant(p.Cid)
		if c != null and c.alive:
			_freeze(c, duration, 0.0)


func _clear_arena() -> void:
	server.arena_events.stop_round()
	server.projectiles.cancel_all()
	server.bot_intel.clear()
	for p in match_data.Participants:
		var c: Combatant = server.world.get_combatant(p.Cid)
		if c != null:
			server.bots.remove(c)
			server.despawn(c)
		p.Cid = 0


func _start_round() -> void:
	_clear_arena()
	match_data.Round += 1
	match_data.LastRoundWinner = ""
	match_data.OrbSpawned = false
	var settings: Dictionary = Config.MATCH
	_set_phase("PreRound", settings.PreRoundDuration, _begin_fight)
	for p in match_data.Participants:
		p.Alive = true
		p.Rounds.append(blank_stats())
		var points: Array = server.world.spawn_points("Arena", p.TeamId)
		var point: Dictionary = points[(p.Slot - 1) % points.size()]
		var facing := Vector3.RIGHT if p.TeamId == "A" else Vector3.LEFT
		var c: Combatant
		if p.IsBot:
			c = server.bots.spawn(p.Name, p.TeamId, p.ChampionId, p.Difficulty, point.Position, facing)
		else:
			c = server.spawn_match_player(p.Peer, p.ChampionId, p.TeamId, point.Position, facing)
		p.Cid = c.cid
		_freeze(c, settings.PreRoundDuration, settings.SpawnProtection)
	_broadcast()


func _begin_fight() -> void:
	match_data.RoundStartedAt = Net.now()
	if arena_events_enabled:
		server.arena_events.start_round(match_data.RoundStartedAt, _round_combatants)
	_set_phase("Fighting", float(Config.BOTS.RoundSafetyLimit), _on_round_safety_limit)


## Testing (the Roblox ArenaSkip debug command): jumps the running round's clock forward by `seconds`; the
## storm follows and an orb due by then is spawned afresh.
func debug_skip_round_clock(seconds: float) -> void:
	if match_data == null or phase != "Fighting" or not arena_events_enabled:
		return
	match_data.RoundStartedAt -= seconds
	server.arena_events.start_round(match_data.RoundStartedAt, _round_combatants)
	_broadcast()


## The round's fighters, for the storm and the orb's reward.
func _round_combatants() -> Array:
	var list := []
	if match_data != null:
		for p in match_data.Participants:
			var c: Combatant = server.world.get_combatant(p.Cid)
			if c != null:
				list.append(c)
	return list


## A round still going long after the storm has closed (a backstop; the storm normally forces the end):
## more remaining health (as a fraction of the team's total) wins; equal is a draw.
func _on_round_safety_limit() -> void:
	var totals := {"A": 0.0, "B": 0.0}
	for p in match_data.Participants:
		var c: Combatant = server.world.get_combatant(p.Cid)
		if p.Alive and c != null:
			totals[p.TeamId] += c.health() / maxf(c.get_attr("MaxHealth", 1.0), 1.0)
	if absf(totals.A - totals.B) < 1e-3:
		_end_round("")
	else:
		_end_round("A" if totals.A > totals.B else "B")


func _team_alive() -> Dictionary:
	var alive := {"A": 0, "B": 0}
	for p in match_data.Participants:
		if p.Alive:
			alive[p.TeamId] += 1
	return alive


func _check_round_end() -> void:
	if match_data == null or phase != "Fighting":
		return
	var alive := _team_alive()
	if alive.A == 0 and alive.B == 0:
		_end_round("")
	elif alive.A == 0:
		_end_round("B")
	elif alive.B == 0:
		_end_round("A")


func _end_round(winner: String) -> void:
	var settings: Dictionary = Config.MATCH
	match_data.LastRoundWinner = winner if winner != "" else "Draw"
	match_data.RoundDurations.append(Net.now() - match_data.RoundStartedAt)
	if winner != "":
		match_data.Score[winner] += 1
	server.arena_events.stop_round()
	server.projectiles.cancel_all()
	_freeze_all_living(settings.RoundEndDuration + 1.0)
	if winner != "" and match_data.Score[winner] >= match_data.RoundsToWin:
		_set_phase("RoundEnd", settings.RoundEndDuration, func(): _end_match(winner))
	else:
		_set_phase("RoundEnd", settings.RoundEndDuration, _start_round)


func _end_match(winner: String) -> void:
	var settings: Dictionary = Config.MATCH
	match_data.Winner = winner
	server.projectiles.cancel_all()
	_freeze_all_living(settings.ResultsDuration + 1.0)
	_set_phase("MatchEnd", settings.ResultsDuration, close)
	match_ended.emit(result())


## Clears the arena and ends the match (the results timer, a leave, or a rematch). Clients hear
## "MatchClosed" (and go back to the menu) unless `notify` is false (a rematch follows at once).
func close(notify := true) -> void:
	if match_data == null:
		return
	_clear_arena()
	match_data = null
	_generation += 1
	phase = "None"
	phase_ends_at = 0.0
	if notify:
		Net.event("MatchClosed", {})


## Plays the same line-up again (the results screen's PLAY AGAIN), new bots and all.
func rematch(peer: int) -> void:
	if is_spectator(peer) and phase == "MatchEnd":
		var level: String = match_data.Difficulty
		var to_win: int = match_data.RoundsToWin
		close(false)
		start_spectate(peer, level, to_win) # fresh random line-ups
		return
	var p = participant_of_peer(peer)
	if p == null or phase != "MatchEnd":
		return
	var champion_id: String = p.ChampionId
	var difficulty: String = match_data.Difficulty
	var rounds: int = match_data.RoundsToWin
	close(false)
	start_vs_ai(peer, champion_id, difficulty, rounds)


## The player (or the spectator) leaves: the match is abandoned (bots alone don't play on).
func leave(peer: int) -> void:
	if participant_of_peer(peer) != null or is_spectator(peer):
		close()


# ------------------------------------------------------------------ events

func _participant_of(c: Combatant):
	if match_data == null or c == null:
		return null
	for p in match_data.Participants:
		if p.Cid == c.cid:
			return p
	return null


func _on_died(c: Combatant, killer) -> void:
	var p = _participant_of(c)
	if p == null:
		return
	p.Alive = false
	var k = _participant_of(killer) if is_instance_valid(killer) else null
	if k != null and k != p:
		k.Kills += 1
	_broadcast()
	server.sched.delay(0.0, _check_round_end)


## Scoreboard stats (CombatService.stat_listeners) for this round of the participant behind `source`.
## Damage is effective damage to enemy fighters (the centre orb counts separately as Objective).
func _on_stat(source, stat: String, amount: float, _target) -> void:
	if match_data == null:
		return
	var p = _participant_of(source)
	if p == null or p.Rounds.is_empty():
		return
	var round_stats: Dictionary = p.Rounds[p.Rounds.size() - 1]
	round_stats[stat] = float(round_stats.get(stat, 0.0)) + amount
	if stat == "Damage":
		p.Damage += amount


## The centre orb was destroyed: its team's tally (the reward itself is ArenaEventService's).
func _on_orb_claimed(team: String) -> void:
	if match_data == null or phase != "Fighting":
		return
	if match_data.Orbs.has(team):
		match_data.Orbs[team] += 1
	match_data.OrbClaims.append({"TeamId": team, "Round": match_data.Round, "At": Net.now() - match_data.RoundStartedAt})
	_broadcast()


## The orb appeared or went.
func _on_arena_changed() -> void:
	if match_data == null:
		return
	if server.arena_events.live_orb() != null:
		match_data.OrbSpawned = true
	_broadcast()


func _state_data() -> Dictionary:
	var events: ArenaEventService = server.arena_events
	var orb: Combatant = events.live_orb()
	var roster := []
	for p in match_data.Participants:
		roster.append({"Name": p.Name, "TeamId": p.TeamId, "Slot": p.Slot, "ChampionId": p.ChampionId, "IsBot": p.IsBot,
			"Peer": p.Peer, "Cid": p.Cid, "Alive": p.Alive, "Damage": roundf(p.Damage), "Kills": p.Kills,
			"Stats": participant_stats(p)})
	return {
		"Phase": phase, "EndsAt": phase_ends_at, "Round": match_data.Round, "Score": match_data.Score.duplicate(),
		"RoundsToWin": match_data.RoundsToWin, "Winner": match_data.Winner, "LastRoundWinner": match_data.LastRoundWinner,
		"Difficulty": match_data.Difficulty, "TeamSize": match_data.TeamSize, "Participants": roster, "Mode": "VsAI",
		"Orbs": match_data.Orbs.duplicate(), "RoundStartedAt": match_data.RoundStartedAt,
		"Storm": events.storm.duplicate() if phase == "Fighting" else {},
		"OrbSpawnsAt": events.orb_spawns_at if phase == "Fighting" and not events.storm.is_empty() else 0.0,
		"OrbCid": orb.cid if orb != null else 0, "Spectators": match_data.Spectators.duplicate(),
	}


## The scoreboard alone (the once-a-second "MatchStats" event): the round, the phase and each
## participant's identity and stats, in roster order.
func stats_data() -> Dictionary:
	if match_data == null:
		return {}
	var roster := []
	for p in match_data.Participants:
		roster.append({"Name": p.Name, "TeamId": p.TeamId, "Slot": p.Slot, "ChampionId": p.ChampionId, "IsBot": p.IsBot,
			"Peer": p.Peer, "Alive": p.Alive, "Stats": participant_stats(p)})
	return {"Mode": "VsAI", "Round": match_data.Round, "Phase": phase, "Participants": roster, "Spectators": match_data.Spectators.duplicate()}


func _broadcast() -> void:
	if match_data != null:
		Net.event("MatchState", _state_data())


## The match so far (tests): phase, score, winner, round durations and the roster with damage.
func result() -> Dictionary:
	if match_data == null:
		return {}
	var data := _state_data()
	data.RoundDurations = match_data.RoundDurations.duplicate()
	data.OrbClaims = match_data.OrbClaims.duplicate(true)
	data.OrbSpawned = match_data.OrbSpawned
	data.Duration = Net.now() - match_data.StartedAt
	return data
