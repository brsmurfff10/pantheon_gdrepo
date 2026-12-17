extends Node
## Headless AI test: all-AI 3v3 VS AI rounds on the Arena through the real match, bot and ability code.
##   Godot_console.exe --headless --path pantheon res://tests/bot_test.tscn -- [--runs=<list>] [--timeout=260]
##       [--cohesion=0|1] [--events=0|1] [--skip=<seconds>]
## <list> is runs separated by ";", each "seed:difficulty:A1,A2,A3:B1,B2,B3" (champion ids; an empty team
## gets lane picks). Default: sixteen Normal runs that between them field all 16 champions (5 and 6 bring Ariadne in, 7 and 8 Oren, 9 and 10 Khepri, 11 and 12 Skadi, 13 and 14 Lyra, 15 and 16 Tamamo).
## --cohesion=0 turns the bots' team cohesion off (BotService.cohesion_enabled) and --events=0 the centre orb
## and closing storm (MatchService.arena_events_enabled), for before/after comparisons. --skip jumps each
## round's clock forward that far once the fight starts (MatchService.debug_skip_round_clock), so the storm
## closes in early: a check that the storm ends rounds. --los=0 turns off the bots' line-of-sight checks
## (BotService.los_checks_enabled) for a before/after comparison of the LOS metric: projectile shots fired,
## "blind" shots (fired with walls / cover between the bot and its aimed point) and wall stops (the bots'
## projectiles that ended on geometry, misses that flew on into a wall included).
## Per run it prints casts per bot (by slot), rejected requests, the round's duration and winner, the
## longest time any bot spent walking into geometry without moving (stuck), the team cohesion (the mean
## distance of each living bot from its team's centroid, sampled every 0.5 s while 2+ of the team live;
## overall and before the storm starts closing), who claimed the centre orb and when, the storm damage,
## ticks, MaxHealth lost to it and deaths, and how often each bot went rogue. A run fails on a stalemate (no winner by --timeout), a
## round shorter than 20 s, or a bot stuck for more than 3 s.
## It also prints each bot's scoreboard per round (MatchService stats: Damage, Protection = heal + shield
## absorbed, Disables in seconds and applications) and fails a run on a negative or absurd figure; at the
## end, per champion over all runs, and checks that the healers protect and the CC kits disable.
## HEALER ACCURACY (tests/heal_audit.gd): per heal ability, the bots' ally-meant casts that healed that ally
## and where the misses went; HEALING lines: each healer's healing per round and per minute.

const DEFAULT_RUNS := "1:Normal:Bront,Vex,Liora:Korrin,Thessa,Maren;2:Normal:Nyx,Thessa,Maren:Mammon,Vex,Liora;3:Normal:Plutus,Vex,Maren:Bront,Thessa,Liora;4:Normal:Korrin,Vex,Ostra:Plutus,Thessa,Maren;5:Normal:Bront,Ariadne,Liora:Korrin,Thessa,Ostra;6:Normal:Nyx,Vex,Maren:Mammon,Ariadne,Liora;7:Normal:Oren,Vex,Liora:Bront,Thessa,Ostra;8:Normal:Korrin,Ariadne,Maren:Oren,Vex,Liora;9:Normal:Khepri,Vex,Liora:Oren,Thessa,Maren;10:Normal:Bront,Ariadne,Ostra:Khepri,Thessa,Liora;11:Normal:Khepri,Skadi,Liora:Oren,Vex,Ostra;12:Normal:Korrin,Thessa,Maren:Bront,Skadi,Liora;13:Normal:Khepri,Vex,Lyra:Oren,Ariadne,Ostra;14:Normal:Korrin,Skadi,Maren:Bront,Thessa,Lyra;15:Normal:Khepri,Tamamo,Lyra:Oren,Skadi,Ostra;16:Normal:Bront,Vex,Maren:Korrin,Tamamo,Liora"
const STUCK_LIMIT := 3.0

var world: World
var server: Server
var timeout := 260.0
var skip := 0.0
var failures := 0
var summaries := []
var totals := {"Runs": 0, "Duration": 0.0, "CohesionSum": 0.0, "CohesionRuns": 0, "PreStormSum": 0.0, "PreStormRuns": 0,
	"OrbA": 0, "OrbB": 0, "OrbNone": 0, "OrbNotUp": 0, "BeforeStorm": 0, "Closing": 0, "Closed": 0, "StormDeaths": 0, "Rogue": 0,
	"StormTicks": 0, "StormMaxLost": 0.0, "Shots": 0, "BlindShots": 0, "WallStops": 0, "LaneDodges": 0}
# per run (listeners)
var _storm_damage := 0.0
var _storm_deaths := 0
var _last_hit_storm: Dictionary = {} # cid -> bool
var stat_totals: Dictionary = {} # champion id -> summed scoreboard stats over every run
const HealAudit := preload("res://tests/heal_audit.gd")
var heal_audit # the healers' accuracy: heal casts that reached the ally they were meant for


func _ready() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	timeout = float(options.get("timeout", "260"))
	skip = float(options.get("skip", "0"))
	world = World.new()
	add_child(world)
	Net.start_offline()
	server = Server.new(world)
	add_child(server)
	server.bots.cohesion_enabled = str(options.get("cohesion", "1")) != "0"
	server.matches.arena_events_enabled = str(options.get("events", "1")) != "0"
	server.bots.los_checks_enabled = str(options.get("los", "1")) != "0"
	print("bot_test: cohesion=%s events=%s los=%s" % [server.bots.cohesion_enabled, server.matches.arena_events_enabled, server.bots.los_checks_enabled])
	server.combat.damaged_listeners.append(_on_damaged)
	heal_audit = HealAudit.new(server)
	add_child(heal_audit)
	heal_audit.start()
	server.combat.died_listeners.append(_on_died)
	_run_all.call_deferred(str(options.get("runs", DEFAULT_RUNS)))


func _on_damaged(target, amount: float, _source, ability_id) -> void:
	if not is_instance_valid(target):
		return
	var storm: bool = str(ability_id) == "Storm"
	if storm:
		_storm_damage += amount
	_last_hit_storm[target.cid] = storm


func _on_died(c, _killer) -> void:
	if is_instance_valid(c) and _last_hit_storm.get(c.cid, false) and c.get_attr("Objective", false) != true:
		_storm_deaths += 1


func wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, true).timeout


func _team(text: String) -> Array:
	var list := []
	for id in text.split(",", false):
		list.append(id.strip_edges())
	return list


func _run_all(runs_text: String) -> void:
	await wait(0.3)
	for run_text in runs_text.split(";", false):
		var parts := run_text.split(":")
		var run_seed := int(parts[0])
		var difficulty := parts[1] if parts.size() > 1 else "Normal"
		var team_a := _team(parts[2]) if parts.size() > 2 else []
		var team_b := _team(parts[3]) if parts.size() > 3 else []
		await _run(run_seed, difficulty, team_a, team_b)
		await wait(1.0)
	print("")
	print("SUMMARY")
	for line in summaries:
		print(line)
	var runs: int = maxi(totals.Runs, 1)
	print("TOTALS LOS: projectile shots=%d  blind (fired without line of sight)=%d (%.1f%%)  wall stops=%d (%.1f%%)" % [
		totals.Shots, totals.BlindShots, 100.0 * totals.BlindShots / maxi(totals.Shots, 1), totals.WallStops,
		100.0 * totals.WallStops / maxi(totals.Shots, 1)])
	print("TOTALS skillshot wind-ups side-stepped by bots: %d" % totals.LaneDodges)
	print("TOTALS runs=%d  mean_duration=%.1fs  mean_cohesion=%.2f  mean_cohesion_prestorm=%.2f  orb: A=%d B=%d unclaimed=%d not_up=%d  ended: before_storm=%d closing=%d closed=%d  storm_deaths=%d  storm_ticks=%d storm_max_hp_lost=%.0f  rogue=%d" % [
		totals.Runs, totals.Duration / runs, totals.CohesionSum / maxi(totals.CohesionRuns, 1),
		totals.PreStormSum / maxi(totals.PreStormRuns, 1), totals.OrbA, totals.OrbB, totals.OrbNone, totals.OrbNotUp,
		totals.BeforeStorm, totals.Closing, totals.Closed, totals.StormDeaths, totals.StormTicks, totals.StormMaxLost, totals.Rogue])
	_print_stat_totals()
	print("HEALER ACCURACY (all runs; MISS = ally-meant casts that did not heal that ally)")
	for line in HealAudit.lines(heal_audit.total):
		print("  " + line)
	var lt: Dictionary = server.lyra.tally
	if int(lt.Casts) > 0:
		print("LYRA TEMPO casts=%d on_beat=%d (%.0f%%)  note_bounces=%d  waltz_swaps=%d  finales=%d" % [lt.Casts, lt.OnBeat,
			100.0 * float(lt.OnBeat) / maxf(float(lt.Casts), 1.0), lt.Bounces, lt.Swaps, lt.Finales])
	var tt: Dictionary = server.tamamo.tally
	if int(tt.Clones) > 0 or int(tt.TailsSpent) > 0:
		print("TAMAMO clones=%d clone_hits=%d fooled=%d/%d rolls  gates_passed=%d  tails_spent=%d  splits=%d  charms=%d  swaps=%d  lanterns=%d" % [
			tt.Clones, tt.CloneHits, tt.Fooled, tt.FoolRolls, tt.GatesPassed, tt.TailsSpent, tt.Splits, tt.Charms, tt.Swaps, tt.Lanterns])
	print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
	get_tree().quit(failures)


## The mean planar distance of each living member from its team's centroid, per team with 2+ alive.
func _cohesion_sample(data: Dictionary) -> Array:
	var samples := []
	for team in ["A", "B"]:
		var points := []
		for p in data.Participants:
			if p.TeamId == team and p.Alive:
				var c: Combatant = server.world.get_combatant(p.Cid)
				if c != null and c.alive:
					points.append(Geo.flat(c.global_position))
		if points.size() < 2:
			continue
		var centre := Vector3.ZERO
		for point in points:
			centre += point
		centre /= points.size()
		var sum := 0.0
		for point in points:
			sum += (point - centre).length()
		samples.append(sum / points.size())
	return samples


func _run(run_seed: int, difficulty: String, team_a: Array, team_b: Array) -> void:
	seed(run_seed)
	server.bots.rng.seed = run_seed
	_storm_damage = 0.0
	_storm_deaths = 0
	_last_hit_storm.clear()
	var rejected_before: int = server.abilities.stats.Rejected
	heal_audit.begin_run()
	server.matches.start_all_ai(team_a, team_b, difficulty, 1)
	var lineup := {"A": [], "B": []}
	for p in server.matches.match_data.Participants:
		lineup[p.TeamId].append(p.ChampionId)
	print("=== run seed=%d %s  A=%s  B=%s" % [run_seed, difficulty, ",".join(lineup.A), ",".join(lineup.B)])
	var started := Sched.clock()
	var deaths := []
	var last_alive := {}
	var snapshot := []
	var cohesion_sum := 0.0
	var cohesion_n := 0
	var prestorm_sum := 0.0
	var prestorm_n := 0
	var storm_start: float = float(Config.ARENA_EVENTS.StormStartTime)
	var skipped := false
	while true:
		await wait(0.5)
		var data: Dictionary = server.matches.result()
		if data.is_empty():
			break
		if skip > 0.0 and not skipped and data.Phase == "Fighting":
			skipped = true
			server.matches.debug_skip_round_clock(skip)
			started -= skip
		var elapsed := Sched.clock() - started - Config.MATCH.PreRoundDuration
		for p in data.Participants:
			var key := "%s%d" % [p.TeamId, p.Slot]
			if last_alive.get(key, true) and not p.Alive:
				deaths.append("%s %s@%.0fs" % [p.TeamId, p.ChampionId, elapsed])
			last_alive[key] = p.Alive
		if data.Phase == "Fighting":
			for sample in _cohesion_sample(data):
				cohesion_sum += sample
				cohesion_n += 1
				if elapsed < storm_start:
					prestorm_sum += sample
					prestorm_n += 1
		if data.Phase == "Fighting" or data.Phase == "PreRound":
			snapshot = _describe_all()
		if data.Phase == "RoundEnd" or data.Phase == "MatchEnd":
			snapshot = _describe_all()
			break
		if Sched.clock() - started > timeout + skip + Config.MATCH.PreRoundDuration:
			break
	var data: Dictionary = server.matches.result()
	var winner: String = data.get("LastRoundWinner", "")
	var duration: float = data.RoundDurations[0] if not data.get("RoundDurations", []).is_empty() else Sched.clock() - started - Config.MATCH.PreRoundDuration
	var problems := []
	if winner == "" or winner == "Draw":
		problems.append("stalemate")
	if duration < 20.0:
		problems.append("too short")
	var worst_stuck := 0.0
	var total_casts := 0
	var rogue := 0
	var los := {"Shots": 0, "BlindShots": 0, "WallStops": 0, "LaneDodges": 0}
	for d in snapshot:
		for key in los:
			los[key] += int(d.get(key, 0))
		var casts := 0
		for slot in d.Uses:
			casts += d.Uses[slot]
		total_casts += casts
		rogue += int(d.get("Rogues", 0))
		worst_stuck = maxf(worst_stuck, d.MaxStuck)
		var uses := []
		for slot in CombatTypes.SLOTS:
			uses.append("%s %d" % [slot, d.Uses.get(slot, 0)])
		print("  %s %-14s %-6s casts %3d [%s]  rejects %s  stuck max %.1fs total %.1fs  rogue %d  orb hits %d  %s" % [
			d.Team, d.Champion, d.Lane, casts, ", ".join(uses), JSON.stringify(d.Rejects), d.MaxStuck, d.StuckTotal,
			int(d.get("Rogues", 0)), int(d.get("OrbHits", 0)), "alive %.0f%%" % (d.Health * 100.0) if d.Alive else "dead"])
		if d.MaxStuck > STUCK_LIMIT:
			problems.append("%s stuck %.1fs" % [d.Champion, d.MaxStuck])
	var rejected: int = server.abilities.stats.Rejected - rejected_before
	print("  deaths: %s" % ", ".join(deaths))
	print("  LOS: shots %d  blind %d  wall stops %d  skillshot wind-ups side-stepped %d" % [los.Shots, los.BlindShots, los.WallStops, los.LaneDodges])
	for key in los:
		totals[key] += los[key]
	problems.append_array(_print_stats(data, duration))
	for heal_line in HealAudit.lines(heal_audit.run):
		print("  heal " + heal_line)
	# the centre orb and the storm
	var claims: Array = data.get("OrbClaims", [])
	var orb_text := "not up"
	if not claims.is_empty():
		var parts := []
		for claim in claims:
			parts.append("%s@%.0fs" % [claim.TeamId if claim.TeamId != "" else "nobody", claim.At])
		orb_text = ",".join(parts)
	elif data.get("OrbSpawned", false):
		orb_text = "unclaimed"
	var stage := "before_storm"
	if duration >= storm_start + float(Config.ARENA_EVENTS.StormCloseTime):
		stage = "closed"
	elif duration >= storm_start:
		stage = "closing"
	var storm_ticks := 0
	var storm_max_lost := 0.0
	for entry in server.arena_events.storm_log.values():
		storm_ticks += int(entry.Ticks)
		storm_max_lost += float(entry.MaxHealthLost)
	var cohesion := cohesion_sum / maxi(cohesion_n, 1)
	var prestorm := prestorm_sum / maxi(prestorm_n, 1)
	var line := "seed=%d %-6s A=%s B=%s  winner=%s  duration=%.1fs (%s)  cohesion=%.2f prestorm=%.2f  orb=%s  storm_dmg=%.0f storm_ticks=%d storm_max_hp_lost=%.0f storm_deaths=%d  rogue=%d  casts=%d  rejected=%d  worst_stuck=%.1fs  %s" % [
		run_seed, difficulty, ",".join(lineup.A), ",".join(lineup.B), winner, duration, stage, cohesion, prestorm, orb_text,
		_storm_damage, storm_ticks, storm_max_lost, _storm_deaths, rogue, total_casts, rejected, worst_stuck,
		"OK" if problems.is_empty() else "PROBLEM: " + ", ".join(problems)]
	print("  " + line)
	summaries.append(line)
	totals.Runs += 1
	totals.Duration += duration
	if cohesion_n > 0:
		totals.CohesionSum += cohesion
		totals.CohesionRuns += 1
	if prestorm_n > 0:
		totals.PreStormSum += prestorm
		totals.PreStormRuns += 1
	if claims.is_empty():
		totals["OrbNone" if data.get("OrbSpawned", false) else "OrbNotUp"] += 1
	else:
		var team: String = claims[0].TeamId
		totals["OrbA" if team == "A" else ("OrbB" if team == "B" else "OrbNone")] += 1
	totals[{"before_storm": "BeforeStorm", "closing": "Closing", "closed": "Closed"}[stage]] += 1
	totals.StormDeaths += _storm_deaths
	totals.StormTicks += storm_ticks
	totals.StormMaxLost += storm_max_lost
	totals.Rogue += rogue
	if not problems.is_empty():
		failures += 1
	server.matches.close()


## Each participant's scoreboard per round; returns the problems found (negative or absurd figures).
func _print_stats(data: Dictionary, duration: float) -> Array:
	var problems := []
	for p in data.get("Participants", []):
		var stats: Dictionary = p.get("Stats", {})
		var rounds: Array = stats.get("Rounds", [])
		for i in rounds.size():
			var s: Dictionary = rounds[i]
			print("  stats R%d %s %-8s dmg %5d (orb %4d)  prot %5d (heal %5d + shield %4d)  disables %5.1fs x%d" % [
				i + 1, p.TeamId, p.ChampionId, int(s.Damage), int(s.Objective), int(s.Protection), int(s.Healing),
				int(s.Shielding), float(s.Disable), int(s.Disables)])
			for key in s:
				var value := float(s[key])
				if value < 0.0 or is_nan(value) or is_inf(value):
					problems.append("%s %s=%s" % [p.ChampionId, key, value])
			# absurd: more damage or healing than a fighter could plausibly do, or more CC seconds than three
			# enemies could be held for over the round
			if float(s.Damage) > 40000.0 or float(s.Protection) > 40000.0 or float(s.Disable) > maxf(duration, 1.0) * 3.0 + 10.0:
				problems.append("%s absurd stats %s" % [p.ChampionId, JSON.stringify(s)])
		var total: Dictionary = stats.get("Total", {})
		if not stat_totals.has(p.ChampionId):
			stat_totals[p.ChampionId] = {"Runs": 0, "Seconds": 0.0, "Damage": 0.0, "Objective": 0.0, "Healing": 0.0, "Shielding": 0.0, "Protection": 0.0, "Disable": 0.0, "Disables": 0.0}
		var sum: Dictionary = stat_totals[p.ChampionId]
		sum.Runs += 1
		sum.Seconds += duration
		for key in total:
			if sum.has(key):
				sum[key] += float(total[key])
	return problems


## Per champion over every run, and the sanity checks: healers protect, Liora's shields absorb, and the
## crowd-control kits disable.
func _print_stat_totals() -> void:
	print("STATS per champion (sum over runs)")
	var ids := stat_totals.keys()
	ids.sort()
	for id in ids:
		var s: Dictionary = stat_totals[id]
		print("  %-8s %-6s runs %d  dmg %6d  prot %6d (heal %6d + shield %5d)  disables %6.1fs x%d" % [id,
			str(Defs.champion(id).get("Lane", "")), int(s.Runs), int(s.Damage), int(s.Protection), int(s.Healing),
			int(s.Shielding), float(s.Disable), int(s.Disables)])
	for id in ids:
		var s: Dictionary = stat_totals[id]
		if str(Defs.champion(id).get("Lane", "")) == "Healer":
			print("  HEALING %-8s per round %6.0f  per minute %5.0f  (shield per round %4.0f)" % [id, float(s.Healing) / maxi(int(s.Runs), 1),
				60.0 * float(s.Healing) / maxf(float(s.Seconds), 1.0), float(s.Shielding) / maxi(int(s.Runs), 1)])
	var checks := []
	for id in ids:
		var s: Dictionary = stat_totals[id]
		if str(Defs.champion(id).get("Lane", "")) == "Healer":
			checks.append(["%s (healer) protection > 0" % id, float(s.Protection) > 0.0])
		if float(s.Damage) <= 0.0:
			checks.append(["%s dealt damage" % id, false])
	if stat_totals.has("Liora"):
		checks.append(["Liora shields absorbed damage", float(stat_totals.Liora.Shielding) > 0.0])
	# the kits with enemy crowd control (Nyx has none in this build: Umbral Hook pulls Nyx, not the target)
	for id in ["Plutus", "Mammon", "Bront", "Maren", "Vex", "Korrin", "Ostra", "Ariadne", "Oren", "Khepri"]:
		if stat_totals.has(id):
			checks.append(["%s disables > 0" % id, float(stat_totals[id].Disable) > 0.0])
	for check in checks:
		print("  CHECK %s: %s" % [check[0], "ok" if check[1] else "FAILED"])
		if not check[1]:
			failures += 1


func _describe_all() -> Array:
	var list := []
	for c in server.bots.bot_list():
		list.append(server.bots.describe(c))
	list.sort_custom(func(a, b): return a.Team < b.Team)
	return list
