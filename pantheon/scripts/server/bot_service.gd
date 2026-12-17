class_name BotService
extends RefCounted
## AI bots: champions played by the server, for VS AI (port of the Roblox BotService).
##
## A bot is an ordinary combatant with a champion kit (peer 0, simulated by the server like a dummy). It
## plays fair: it presses its slots through AbilityService.bot_request (the same checks as a player:
## cooldowns, crowd control, cast times, late aim via bot_release), moves at the speed its statuses allow,
## and sees the world `Reaction` seconds late (it reads positions from LagCompensation's history) with
## imperfect aim. Config.BOTS.Difficulties sets those numbers.
##
## Each champion has a playbook: one intent per slot (Attack, Poke, Engage, Escape, Counter, Heal,
## Cleanse, Peel, Area, SelfArea, SelfShield, AllyShield, TeamShield, Barrier, or a Custom plan). Every
## Think the bot picks the first intent whose moment has come, by priority: defend itself, keep allies
## alive, peel, area and ultimate plays, engage, poke, then its basic attack. Movement follows its Lane:
## melee dive their target, ranged keep their distance and kite melee, healers stay behind allies and
## within heal range of the most hurt one. Everyone strafes, steps out of incoming projectiles and warned
## areas (BotIntel), steers round walls and stays inside the arena.
## Dashes are driven by the server's handlers, as they are for any server-simulated body (a player's
## client drives its own; a bot has no client).
## Arena events (ported from the Roblox bots): melee and ranged go for the centre orb when it is clearly
## nearer than any enemy, and everyone steers inside the storm's safe circle (where it will be in a moment).
## Team cohesion (cohesion_enabled; Config.BOTS.Cohesion, added in the port): bots keep within a leash of
## their anchor (melee and ranged: the healer; the healer: the allies' centroid), a melee bot in contact may
## fight a little further out; bots regroup when outnumbered nearby or hurt with enemies round them, peel
## enemies off their healer, and don't chase far from support when hurt. Now and then (Difficulty.Rogue) a
## melee or ranged bot goes rogue for a few seconds, a dive onto the enemy backline or a flank, then regroups.
## Line of sight (los_checks_enabled, added in the port): a projectile is only fired when a sweep as wide as
## the shot reaches the aimed point past walls, pillars, cover and raised ability walls (a wind-up whose aim
## is walled off by its release is cancelled, cooldown refunded); shooters prefer enemies they can hit, and
## strafe round the cover (closing in a little) while their target is walled off. Lobbed abilities (flasks,
## potions, oil, rods, Astral Barrage) land on the point regardless and are not checked.

# Crowd control worth cleansing off an ally.
const CLEANSE_WORTHY := ["Stunned", "Rooted", "Snared", "Petrified", "Silenced", "Crystallizing", "Poisoned", "Burning"]
# Statuses that make an enemy a soft target (combo it).
const DISABLED := ["Stunned", "Rooted", "Snared", "Petrified", "Slowed"]
# Statuses during which nothing can be pressed (a counter stance or smoke form runs its course).
const LOCKED := ["Stunned", "Petrified", "Gilded", "Preparing", "Countering", "Phased", "Charmed"]

# Playbooks: one intent per slot. Range is how far the target may be; MinRange how close.
const PLAYBOOKS := {
	"Vex": {
		"Primary": {"Use": "Attack", "Range": 48.0},
		"Secondary": {"Use": "Poke", "Range": 41.0},
		"Q": {"Use": "Counter"},
		"E": {"Use": "Peel", "Range": 36.0},
		"R": {"Use": "Area", "Range": 36.0, "Radius": 8.0},
		"Space": {"Use": "Escape", "Below": 0.4},
	},
	"Bront": {
		"Primary": {"Use": "Attack", "Range": 6.5},
		"Secondary": {"Use": "Poke", "Range": 29.0, "MinRange": 6.0},
		"Q": {"Use": "Counter", "Projectiles": true},
		"E": {"Use": "Engage", "Range": 23.0, "MinRange": 6.0},
		"R": {"Use": "TeamShield", "Radius": 12.0},
		"Space": {"Use": "Engage", "Range": 23.0, "MinRange": 9.0},
	},
	"Nyx": {
		"Primary": {"Use": "Attack", "Range": 5.5},
		"Secondary": {"Use": "Poke", "Range": 37.0},
		"Q": {"Use": "Counter"},
		"E": {"Use": "Engage", "Range": 32.0, "MinRange": 8.0},
		"R": {"Use": "SelfArea", "Radius": 10.0},
		"Space": {"Use": "Escape", "Below": 0.35},
	},
	"Liora": {
		"Primary": {"Use": "Attack", "Range": 40.0},
		"Secondary": {"Use": "Heal", "Range": 28.0, "Below": 0.85},
		"Q": {"Use": "Cleanse", "Range": 24.0},
		"E": {"Use": "Peel", "Range": 27.0},
		"R": {"Use": "Escape", "Below": 0.6},
		"Space": {"Use": "AllyShield", "Below": 0.6, "Range": 500.0}, # Sanctuary reaches any distance
	},
	"Korrin": {
		"Primary": {"Use": "Attack", "Range": 5.0},
		"Secondary": {"Use": "Area", "Range": 6.0, "Radius": 4.8},
		"Q": {"Use": "Counter"},
		"E": {"Use": "Poke", "Range": 22.0, "MinRange": 7.0},
		"R": {"Use": "SelfArea", "Radius": 6.5, "Targets": 2},
		"Space": {"Use": "Engage", "Range": 40.0, "MinRange": 10.0},
	},
	"Thessa": {
		"Primary": {"Use": "Attack", "Range": 36.0},
		"Secondary": {"Use": "Poke", "Range": 28.0},
		"Q": {"Use": "Barrier"},
		"E": {"Use": "Custom", "Plan": "Rod"},
		"R": {"Use": "Custom", "Plan": "Storm"},
		"Space": {"Use": "Escape", "Below": 0.5},
	},
	"Maren": {
		"Primary": {"Use": "Custom", "Plan": "TideOrb"},
		"Secondary": {"Use": "Poke", "Range": 13.0},
		"Q": {"Use": "Barrier", "Range": 20.0},
		"E": {"Use": "Peel", "Range": 21.0},
		"R": {"Use": "SelfArea", "Radius": 8.0, "Targets": 2, "Cleanses": true},
		"Space": {"Use": "Escape", "Below": 0.5},
	},
	"Mammon": {
		"Primary": {"Use": "Attack", "Range": 6.2},
		"Secondary": {"Use": "Custom", "Plan": "Gamble", "Range": 24.0},
		"Q": {"Use": "SelfShield", "Below": 0.35, "Near": 6.0},
		"E": {"Use": "Area", "Range": 23.0, "Radius": 4.4},
		"R": {"Use": "SelfArea", "Radius": 7.0, "Targets": 1},
		"Space": {"Use": "Engage", "Range": 12.0, "MinRange": 5.0},
	},
	"Plutus": {
		"Primary": {"Use": "Attack", "Range": 5.8},
		"Secondary": {"Use": "Poke", "Range": 21.0},
		"Q": {"Use": "Custom", "Plan": "Ring"},
		"E": {"Use": "SelfArea", "Radius": 5.0, "Targets": 1},
		"R": {"Use": "Poke", "Range": 13.0},
		"Space": {"Use": "Custom", "Plan": "Burrow"},
	},
	# Priority overrides PRIORITY for a plan: her beam is the fallback, kept up between thinks (_keep_ray)
	"Ostra": {
		"Primary": {"Use": "Custom", "Plan": "Ray", "Priority": 14},
		"Secondary": {"Use": "Custom", "Plan": "Bloom", "Range": 24.0, "Priority": 9},
		"Q": {"Use": "Custom", "Plan": "Link", "Range": 28.0, "Priority": 6},
		"E": {"Use": "Custom", "Plan": "Daybreak", "Range": 10.0, "Priority": 8},
		"R": {"Use": "Custom", "Plan": "Sunrise", "Range": 28.0, "Below": 0.4, "Priority": 3},
		"Space": {"Use": "Custom", "Plan": "Sunstep", "Below": 0.45, "Priority": 2},
	},
	# Ariadne lays her web first (spindles between her and the fight), springs it, and keeps the needle going
	"Ariadne": {
		"Primary": {"Use": "Attack", "Range": 46.0},
		"Secondary": {"Use": "Custom", "Plan": "Spindle", "Range": 19.0, "Priority": 10},
		"Q": {"Use": "Custom", "Plan": "Snap", "Priority": 4},
		"E": {"Use": "Custom", "Plan": "Reel", "Range": 20.0, "Priority": 8},
		"R": {"Use": "Custom", "Plan": "Labyrinth", "Radius": 8.0, "Priority": 5},
		"Space": {"Use": "Custom", "Plan": "Swing", "Below": 0.5, "Priority": 2},
	},
	# Oren sticks to a target painting strokes, seals at 3 (or for the kill), parries wind-ups, lunges in and
	# snaps back out when hurt (_oren_recast), and draws his Final on a crowd or a weak target
	"Oren": {
		"Primary": {"Use": "Attack", "Range": 6.0},
		"Secondary": {"Use": "Custom", "Plan": "Riposte", "Priority": 1},
		"Q": {"Use": "Custom", "Plan": "InkLunge", "Range": 9.0, "MinRange": 3.5, "Priority": 9},
		"E": {"Use": "Custom", "Plan": "Seal", "Priority": 4},
		"R": {"Use": "Custom", "Plan": "Final", "Range": 12.0, "Priority": 5},
		"Space": {"Use": "Custom", "Plan": "InkStep", "Below": 0.35, "Priority": 2},
	},
	# Khepri holds the front by his allies: walls a diver off the backline (or a shooter's lane onto a low ally),
	# shells up when he or the allies by him are focused, sinks clumps, rolls through a line of enemies (or onto a
	# diver to peel), and surges into an enemy healer or diver to carry them off
	"Khepri": {
		"Primary": {"Use": "Attack", "Range": 7.0},
		"Secondary": {"Use": "Custom", "Plan": "Sandwall", "Range": 18.0, "Priority": 4},
		"Q": {"Use": "Custom", "Plan": "DuneShell", "Priority": 3},
		"E": {"Use": "Area", "Range": 20.0, "Radius": 5.0},
		"R": {"Use": "Custom", "Plan": "RollingSun", "Range": 18.0, "Priority": 6},
		"Space": {"Use": "Custom", "Plan": "SandSurge", "Priority": 7},
	},
	# Skadi charges her javelin from range (taps it when pressed or primed), steps back from divers on her ice, sets her
	# owl by the fight, shatters a shard on clumps, glides out when hurt, and calls the blizzard on a clump (or a frozen one)
	"Skadi": {
		"Primary": {"Use": "Custom", "Plan": "Javelin", "Range": 44.0, "Priority": 14},
		"Secondary": {"Use": "Area", "Range": 21.0, "Radius": 4.0},
		"Q": {"Use": "Custom", "Plan": "Sentinel", "Range": 15.0, "Priority": 8},
		"E": {"Use": "Custom", "Plan": "Avalanche", "Priority": 2},
		"R": {"Use": "Custom", "Plan": "Fimbul", "Range": 22.0, "Radius": 7.0, "Priority": 5},
		"Space": {"Use": "Custom", "Plan": "Glide", "Below": 0.45, "Priority": 3},
	},
	# Lyra keeps her allies inside her Chorus, lifts the melee ally who engages with Crescendo, strikes Discord on
	# divers, swaps a trapped or dying ally out with Waltz (or waltzes off when dived), calls the Grand Finale on a
	# teamfight or when two of them are low, and bounces notes off enemies next to hurt allies. She leans her casts
	# onto her Tempo beat (Difficulty.Beat: _press holds the press up to a beat)
	"Lyra": {
		"Primary": {"Use": "Custom", "Plan": "NoteShot", "Range": 32.0, "Priority": 14},
		"Secondary": {"Use": "Custom", "Plan": "Chorus", "Priority": 6},
		"Q": {"Use": "Custom", "Plan": "Crescendo", "Range": 24.0, "Priority": 9},
		"E": {"Use": "Custom", "Plan": "Discord", "Range": 8.0, "Priority": 7},
		"R": {"Use": "Custom", "Plan": "Finale", "Radius": 14.0, "Priority": 4},
		"Space": {"Use": "Custom", "Plan": "Waltz", "Below": 0.4, "Priority": 2},
	},
	# Tamamo pelts wisps from range, hangs lanterns on a close target, sends a Mirror Fox off when an enemy closes
	# in, charms a diver (or a weak target) into her fire, swaps with the clone (or hops) to escape, and raises the
	# Shrine Gates on a lined-up pair or a close target, then runs down them for the tails. She keeps 5 tails for
	# the gates while R is ready (_tails_ok)
	"Tamamo": {
		"Primary": {"Use": "Attack", "Range": 38.0},
		"Secondary": {"Use": "Custom", "Plan": "KitsuneBi", "Range": 14.0, "Priority": 9},
		"Q": {"Use": "Custom", "Plan": "MirrorFox", "Range": 14.0, "Priority": 7},
		"E": {"Use": "Custom", "Plan": "FoxMask", "Range": 18.0, "Priority": 6},
		"R": {"Use": "Custom", "Plan": "ShrineGates", "Priority": 5},
		"Space": {"Use": "Custom", "Plan": "SwapStep", "Below": 0.45, "Priority": 2},
	},
}

# Which intents a bot considers first (lower first).
const PRIORITY := {
	"Counter": 1, "Escape": 2, "SelfShield": 3, "AllyShield": 3, "Barrier": 4, "Heal": 5, "Cleanse": 6, "TeamShield": 7,
	"Peel": 8, "SelfArea": 9, "Area": 10, "Custom": 11, "Engage": 12, "Poke": 13, "Attack": 14,
}


## What a bot sees of another combatant (positions Reaction seconds old).
class Seen:
	var c: Combatant
	var position: Vector3
	var velocity := Vector3.ZERO
	var health := 1.0
	var distance := 0.0
	var lane := ""
	var melee := false


## A bot's mind.
class Bot:
	var c: Combatant
	var team := ""
	var champion_id := ""
	var champion: Dictionary
	var lane := "Melee"
	var playbook: Dictionary
	var difficulty: Dictionary
	var difficulty_name := ""
	var facing := Vector3.FORWARD
	var next_think := 0.0
	var strafe_sign := 1.0
	var strafe_until := 0.0
	var dodge_until := 0.0
	var dodge_direction := Vector3.ZERO
	var rolled: Dictionary = {}
	var forget_at := 0.0
	var wanted := Vector3.ZERO
	var rejects: Dictionary = {}
	var uses: Dictionary = {}
	var casting = null # {Slot, ReleaseAt, Definition, Reaim}
	var target: Combatant = null
	var gamble_at := 0.0
	var burrowed_at := 0.0
	# going rogue (cohesion): until when, when it may roll again / go again, which side it flanks, the dive target
	var rogue_until := 0.0
	var next_rogue_roll := 0.0
	var rogue_ready_at := 0.0
	var rogue_side := 1.0
	var rogue_target: Combatant = null
	var rogues := 0
	var orb_presses := 0
	# test instrumentation: time pushing into geometry without moving
	var stuck_time := 0.0
	var max_stuck := 0.0
	var stuck_total := 0.0
	# line of sight: the side it strafes to while its target is walled off, until when; test instrumentation:
	# projectile shots fired, and those fired with geometry between the bot and the aimed point
	var los_side := 0.0
	var los_until := 0.0
	var shots := 0
	var blind_shots := 0
	# Ostra: who her Ray of Dawn pours into, renewed every step between thinks (_keep_ray)
	var ray_target: Combatant = null
	# Ariadne: when she last planted a spindle
	var spindle_at := 0.0
	# Lyra: a press held for her next beat {Slot, Aim, Reaim, Pick, At (Net.now())}; test instrumentation: presses held
	var beat_press = null
	var beat_waits := 0
	# Tamamo's Mirror Fox: whether this bot was fooled by each enemy clone (rolled once per clone): cid -> bool
	var fooled: Dictionary = {}
	# test instrumentation: hostile skillshot wind-ups side-stepped (rolled to dodge)
	var lane_dodges := 0


var server
var rng := RandomNumberGenerator.new()
var cohesion_enabled := true # team cohesion, regrouping, peeling for the healer and going rogue (tests can turn it off)
var los_checks_enabled := true # hold projectiles that walls would stop, retarget and strafe for sight (tests can turn it off)
var _bots: Dictionary = {} # cid -> Bot
const HEAL_LEAD_CAP := 5.0 # studs: the most a heal aimed at an ally is led ahead of where they are seen
## Test instrumentation: Callable(caster, ability_id, intended, intended_health) each time a bot's heal
## ability goes out at someone (intended: the ally it means to heal, or null when it aims at an enemy).
var heal_listeners: Array = []


func _init(owner_server) -> void:
	server = owner_server
	rng.randomize()


# ------------------------------------------------------------------ helpers

static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


static func _unit(v: Vector3, fallback := Vector3.FORWARD) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	return f.normalized() if f.length() > 1e-3 else fallback


func _gaussian() -> float:
	var u1 := maxf(rng.randf(), 1e-6)
	return sqrt(-2.0 * log(u1)) * cos(TAU * rng.randf())


static func _rotate_y(v: Vector3, degrees: float) -> Vector3:
	return v.rotated(Vector3.UP, deg_to_rad(degrees))


func _definition_of(bot: Bot, slot: String) -> Dictionary:
	return Defs.ability(str(bot.champion.get("Abilities", {}).get(slot, "")))


static func _health_of(c: Combatant) -> float:
	return c.get_attr("Health", 0.0) / maxf(c.get_attr("MaxHealth", 1.0), 1.0)


func _has(c: Combatant, status: String) -> bool:
	return server.state.has(c, status)


func _hitbox() -> float:
	return Config.COMBAT.HitboxRadius


## Whether a shot of `radius` from `from` gets to `to` (or `reach` studs along the way, if nearer) without
## geometry stopping it: a sphere sweep at projectile height, as ProjectileService steps it (walls, pillars,
## cover, raised ability walls), a little wider so a shot grazing a corner counts as blocked.
static func _line_clear(from: Vector3, to: Vector3, radius: float, reach := INF) -> bool:
	var offset := _flat(to - from)
	var distance := minf(offset.length() - Config.COMBAT.HitboxRadius * 0.5, reach)
	if distance < 0.5:
		return true
	var height: float = Config.ARENA.FloorY + Config.COMBAT.ProjectileHeight
	var origin := Vector3(from.x, height, from.z)
	return ArenaQuery.sphere_cast(origin, radius + 0.15, offset.normalized() * distance) < 0.0


## Whether the bot's projectile ability would reach `point` (true for anything that is not a projectile).
func _shot_clear(bot: Bot, definition: Dictionary, point: Vector3) -> bool:
	var projectile = definition.get("Projectile")
	if not (projectile is Dictionary):
		return true
	return _line_clear(bot.c.global_position, point, float(projectile.get("Radius", 0.5)), float(projectile.get("Range", INF)))


## Bots whose damage comes from projectiles (their basic attack is one): they pick and position for sight.
func _shooter(bot: Bot) -> bool:
	return _definition_of(bot, "Primary").get("Projectile") is Dictionary


## Test instrumentation: a projectile shot leaving now toward `point`, and whether a wall was in the way.
func _count_shot(bot: Bot, definition: Dictionary, point: Vector3) -> void:
	if definition.get("Projectile") is Dictionary:
		bot.shots += 1
		if not _shot_clear(bot, definition, point):
			bot.blind_shots += 1


func _self_seen(bot: Bot, melee := false) -> Seen:
	var me := Seen.new()
	me.c = bot.c
	me.position = bot.c.global_position
	me.health = _health_of(bot.c)
	me.lane = bot.lane
	me.melee = melee
	return me


## The world as the bot sees it: positions `Reaction` seconds old, the enemies it can see (not invisible,
## not underground, nearest first), its living allies, and the centre orb if it is up (not an enemy):
## [enemies, allies, orb or null].
func _perceive(bot: Bot) -> Array:
	var reaction: float = bot.difficulty.Reaction
	var me := bot.c.global_position
	var enemies := []
	var allies := []
	var orb: Seen = null
	for other in server.combat.combatants():
		if other == bot.c or not other.alive:
			continue
		var objective: bool = other.get_attr("Objective", false) == true
		if other.get_attr("Summon", false) == true and other.team == bot.team:
			continue # an ally's summon (Skadi's owl) is no one to heal, guard or regroup on
		if other.get_attr("Decoy") != null and not _fooled_by(bot, other):
			continue # a Mirror Fox: allies ignore it, enemies only see it when fooled (Difficulty.Fooled)
		var enemy: bool = other.team != bot.team and not objective
		if enemy and (_has(other, "Invisible") or _has(other, "Burrowed") or _has(other, "Phased")):
			continue
		var now: Vector3 = server.lag.position_at(other, reaction)
		var before: Vector3 = server.lag.position_at(other, reaction + 0.15)
		var seen := Seen.new()
		seen.c = other
		seen.position = now
		seen.velocity = _flat(now - before) / 0.15
		seen.health = _health_of(other)
		seen.distance = _flat(now - me).length()
		seen.lane = str(Defs.champion(other.champion_id).get("Lane", ""))
		seen.melee = seen.lane == "Melee"
		if objective:
			orb = seen
		elif enemy:
			enemies.append(seen)
		else:
			allies.append(seen)
	enemies.sort_custom(func(a, b): return a.distance < b.distance)
	return [enemies, allies, orb]


## Whether the bot takes Tamamo's Mirror Fox `clone` for the real thing: never its own team's; an enemy clone is
## rolled once (Difficulty.Fooled) and remembered.
func _fooled_by(bot: Bot, clone: Combatant) -> bool:
	if clone.team == bot.team:
		return false
	if bot.fooled.has(clone.cid):
		return bot.fooled[clone.cid]
	if bot.fooled.size() > 32:
		bot.fooled.clear()
	var fooled: bool = rng.randf() < float(bot.difficulty.get("Fooled", 0.45))
	bot.fooled[clone.cid] = fooled
	server.tamamo.tally.FoolRolls += 1
	if fooled:
		server.tamamo.tally.Fooled += 1
	return fooled


## Where `target` will be when something reaching it after `delay` seconds arrives (led by the bot's Lead
## skill), with one refinement of the intercept for a shot of `speed` studs/s (0: instant).
func _predict(bot: Bot, target: Seen, delay: float, speed: float) -> Vector3:
	var lead: float = bot.difficulty.Lead
	var position := target.position + target.velocity * delay * lead
	if speed > 0.0:
		var travel := _flat(position - bot.c.global_position).length() / speed
		position = target.position + target.velocity * (delay + travel) * lead
	return position


## Aims from the bot at `point` with its aim wobble applied.
func _wobble(bot: Bot, point: Vector3) -> Vector3:
	var from := bot.c.global_position
	var offset := _flat(point - from)
	if offset.length() < 0.5:
		return point
	var turned := _rotate_y(offset, _gaussian() * bot.difficulty.AimError)
	return Vector3(from.x + turned.x, point.y, from.z + turned.z)


## The point to aim an ability at `target` (an enemy or an ally), from its definition.
func _aim_at(bot: Bot, definition: Dictionary, target: Seen) -> Vector3:
	var delay := float(definition.get("CastTime", 0.0))
	var projectile = definition.get("Projectile")
	var speed: float = float(projectile.get("Speed", 0.0)) if projectile is Dictionary else 0.0
	if definition.get("Splash") is Dictionary:
		delay += float(definition.Splash.get("FlightTime", 0.0))
	elif definition.get("Gamble") is Dictionary:
		delay += float(definition.Gamble.get("FlightTime", 0.0))
	elif definition.get("OilPool") is Dictionary:
		delay += float(definition.OilPool.get("FlightTime", 0.0))
	elif definition.get("Bloom") is Dictionary:
		delay += float(definition.Bloom.get("FlightTime", 0.0))
	elif definition.get("Whirlpool") is Dictionary:
		delay += float(definition.Whirlpool.get("Gather", 0.0))
	elif definition.get("Area") is Dictionary and definition.Area.has("Warning"):
		delay += float(definition.Area.Warning)
	elif definition.get("Dash") is Dictionary and definition.Dash.has("Leap"):
		# a leap lands after its air time (Bront's 0.9s arc): lead the target to where they will be
		delay += float(definition.Dash.Startup) + float(definition.Dash.Duration)
	return _wobble(bot, _predict(bot, target, delay, speed))


## A point `distance` studs from the bot, away from the enemies' centre.
func _away_point(bot: Bot, enemies: Array, distance: float) -> Vector3:
	var me := bot.c.global_position
	var push := Vector3.ZERO
	for enemy in enemies:
		if enemy.distance < 25.0:
			push += _unit(me - enemy.position) / maxf(enemy.distance, 2.0)
	var direction := _unit(push, _unit(me - Config.ARENA.Center))
	return me + direction * distance


func _count_near(list: Array, point: Vector3, radius: float) -> int:
	var count := 0
	for seen in list:
		if _flat(seen.position - point).length() <= radius + _hitbox() * 0.5:
			count += 1
	return count


## The enemy projectile that will reach the bot soonest, if one is on course for it: [projectile, seconds]
## or [null, -1]. A bot only notices a shot once it has been in the air for its Reaction time.
func _incoming(bot: Bot, horizon: float) -> Array:
	var me := bot.c.global_position
	var best = null
	var best_time := -1.0
	for p in server.projectiles.get_active():
		var owner_c = p.Owner
		if not is_instance_valid(owner_c) or owner_c.team == bot.team or p.Age < bot.difficulty.Reaction:
			continue
		var offset := _flat(me - p.Position)
		var along: float = offset.dot(p.Direction)
		if along > 0.0 and along <= p.Remaining:
			var miss: float = (offset - p.Direction * along).length()
			var time: float = along / maxf(p.Speed, 1.0)
			if miss < _hitbox() + p.Radius + 0.6 and time <= horizon and (best_time < 0.0 or time < best_time):
				best = p
				best_time = time
	return [best, best_time]


## Whether an ally (or the bot) is being dived: an enemy melee within `range` of a non-melee one. The diver.
func _dived_ally(bot: Bot, enemies: Array, allies: Array, range_: float) -> Seen:
	var protect := allies.duplicate()
	protect.append(_self_seen(bot, bot.lane == "Melee"))
	for enemy in enemies:
		if enemy.melee:
			for ally in protect:
				if not ally.melee and _flat(enemy.position - ally.position).length() <= range_:
					return enemy
	return null


# ------------------------------------------------------------------ acting

func _face(bot: Bot, point: Vector3) -> void:
	var direction := _unit(point - bot.c.global_position, bot.facing)
	bot.facing = direction
	var c := bot.c
	if not (_has(c, "Stunned") or _has(c, "Petrified") or _has(c, "Gilded")):
		c.set_facing(direction)


## Presses `slot` aiming at `aim_point`. For a cast with a CastTime the release is sent when it ends,
## re-aimed by `reaim` then (late aim). A dash runs from the server's handler. Returns whether the server
## took it.
func _press(bot: Bot, slot: String, aim_point: Vector3, reaim := Callable(), pick = null) -> bool:
	var definition := _definition_of(bot, slot)
	if los_checks_enabled and not _shot_clear(bot, definition, aim_point):
		return false # a wall would take it: hold the shot (the bot retargets or strafes for sight)
	if bot.champion_id == "Lyra" and _hold_for_beat(bot, slot, aim_point, reaim, pick):
		return true
	return _press_now(bot, slot, aim_point, reaim, pick)


## Lyra's Tempo: with chance Difficulty.Beat she times the press onto her next beat (at most one beat away),
## pressing in _step when it comes (re-checked then); otherwise, or already on the beat, she presses now.
func _hold_for_beat(bot: Bot, slot: String, aim_point: Vector3, reaim: Callable, pick) -> bool:
	if rng.randf() >= float(bot.difficulty.get("Beat", 0.0)):
		return false
	var now := Net.now()
	var offset := LyraLogic.beat_offset(bot.c, now)
	if absf(offset) <= LyraLogic.window() * 0.6:
		return false
	bot.beat_press = {"Slot": slot, "Aim": aim_point, "Reaim": reaim, "Pick": pick, "At": now + LyraLogic.next_beat_in(bot.c, now)}
	bot.beat_waits += 1
	return true


## The held press, on the beat (in _step): dropped if the bot can no longer act or the slot is not ready.
func _beat_release(bot: Bot) -> void:
	var held: Dictionary = bot.beat_press
	bot.beat_press = null
	var c := bot.c
	if not c.alive or bot.casting != null or _has(c, "Casting") or _has(c, "Dashing") or not _ready_slot(bot, held.Slot):
		return
	for status in LOCKED:
		if _has(c, status):
			return
	if held.Slot != "Primary" and _has(c, "Silenced"):
		return
	var reaim: Callable = held.Reaim
	var aim: Vector3 = reaim.call() if reaim.is_valid() else held.Aim
	_press_now(bot, held.Slot, aim, reaim, held.Pick)


func _press_now(bot: Bot, slot: String, aim_point: Vector3, reaim := Callable(), pick = null) -> bool:
	var definition := _definition_of(bot, slot)
	_face(bot, aim_point)
	var outcome: Dictionary = server.abilities.bot_request(bot.c, slot, aim_point, pick)
	if not outcome.Ok:
		var key := "%s:%s" % [slot, outcome.Reason]
		bot.rejects[key] = int(bot.rejects.get(key, 0)) + 1
		return false
	bot.uses[slot] = int(bot.uses.get(slot, 0)) + 1
	if is_instance_valid(bot.target) and bot.target.get_attr("Objective", false) == true:
		bot.orb_presses += 1
	var fired = outcome.Fired
	if fired == null:
		return true
	if float(fired.CastTime) <= 0.0:
		_count_shot(bot, fired.Definition, aim_point)
	else:
		bot.casting = {
			"Slot": slot, "ReleaseAt": Sched.clock() + float(fired.CastTime) - 0.02, "Definition": fired.Definition,
			"Reaim": reaim if reaim.is_valid() else func(): return aim_point,
		}
	return true


func _ready_slot(bot: Bot, slot: String) -> bool:
	return server.abilities.bot_ready(bot.c, slot)


## A bot's skill roll for using an ability now (its basic attack always goes).
func _willing(bot: Bot) -> bool:
	return rng.randf() < bot.difficulty.Skill


func _aim_callable(bot: Bot, definition: Dictionary, target: Seen) -> Callable:
	return func(): return _aim_at(bot, definition, target)


# ------------------------------------------------------------------ intents (each returns true if it pressed)

func _intent(use: String, bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	match use:
		"Attack": return _attack(bot, slot, plan, definition, ctx)
		"Poke": return _poke(bot, slot, plan, definition, ctx)
		"Engage": return _engage(bot, slot, plan, definition, ctx)
		"Escape": return _escape(bot, slot, plan, definition, ctx)
		"Counter": return _counter(bot, slot, plan, definition, ctx)
		"SelfShield": return _self_shield(bot, slot, plan, definition, ctx)
		"AllyShield": return _ally_shield(bot, slot, plan, definition, ctx)
		"TeamShield": return _team_shield(bot, slot, plan, definition, ctx)
		"Heal": return _heal(bot, slot, plan, definition, ctx)
		"Cleanse": return _cleanse(bot, slot, plan, definition, ctx)
		"Peel": return _peel(bot, slot, plan, definition, ctx)
		"Area": return _area(bot, slot, plan, definition, ctx)
		"SelfArea": return _self_area(bot, slot, plan, definition, ctx)
		"Barrier": return _barrier(bot, slot, plan, definition, ctx)
		"Custom":
			match str(plan.get("Plan", "")):
				"Rod": return _plan_rod(bot, slot, plan, definition, ctx)
				"Storm": return _plan_storm(bot, slot, plan, definition, ctx)
				"TideOrb": return _plan_tide_orb(bot, slot, plan, definition, ctx)
				"Gamble": return _plan_gamble(bot, slot, plan, definition, ctx)
				"Ring": return _plan_ring(bot, slot, plan, definition, ctx)
				"Burrow": return _plan_burrow(bot, slot, plan, definition, ctx)
				"Ray": return _plan_ray(bot, slot, plan, definition, ctx)
				"Bloom": return _plan_bloom(bot, slot, plan, definition, ctx)
				"Link": return _plan_link(bot, slot, plan, definition, ctx)
				"Daybreak": return _plan_daybreak(bot, slot, plan, definition, ctx)
				"Sunrise": return _plan_sunrise(bot, slot, plan, definition, ctx)
				"Sunstep": return _plan_sunstep(bot, slot, plan, definition, ctx)
				"Spindle": return _plan_spindle(bot, slot, plan, definition, ctx)
				"Snap": return _plan_snap(bot, slot, plan, definition, ctx)
				"Reel": return _plan_reel(bot, slot, plan, definition, ctx)
				"Labyrinth": return _plan_labyrinth(bot, slot, plan, definition, ctx)
				"Swing": return _plan_swing(bot, slot, plan, definition, ctx)
				"Riposte": return _plan_riposte(bot, slot, plan, definition, ctx)
				"InkLunge": return _plan_ink_lunge(bot, slot, plan, definition, ctx)
				"Seal": return _plan_seal(bot, slot, plan, definition, ctx)
				"Final": return _plan_final(bot, slot, plan, definition, ctx)
				"InkStep": return _plan_ink_step(bot, slot, plan, definition, ctx)
				"Sandwall": return _plan_sandwall(bot, slot, plan, definition, ctx)
				"DuneShell": return _plan_dune_shell(bot, slot, plan, definition, ctx)
				"RollingSun": return _plan_rolling_sun(bot, slot, plan, definition, ctx)
				"SandSurge": return _plan_sand_surge(bot, slot, plan, definition, ctx)
				"Javelin": return _plan_javelin(bot, slot, plan, definition, ctx)
				"Sentinel": return _plan_sentinel(bot, slot, plan, definition, ctx)
				"Avalanche": return _plan_avalanche(bot, slot, plan, definition, ctx)
				"Fimbul": return _plan_fimbul(bot, slot, plan, definition, ctx)
				"Glide": return _plan_glide(bot, slot, plan, definition, ctx)
				"NoteShot": return _plan_note_shot(bot, slot, plan, definition, ctx)
				"Chorus": return _plan_chorus(bot, slot, plan, definition, ctx)
				"Crescendo": return _plan_crescendo(bot, slot, plan, definition, ctx)
				"Discord": return _plan_discord(bot, slot, plan, definition, ctx)
				"Finale": return _plan_finale(bot, slot, plan, definition, ctx)
				"Waltz": return _plan_waltz(bot, slot, plan, definition, ctx)
				"KitsuneBi": return _plan_kitsune_bi(bot, slot, plan, definition, ctx)
				"MirrorFox": return _plan_mirror_fox(bot, slot, plan, definition, ctx)
				"FoxMask": return _plan_fox_mask(bot, slot, plan, definition, ctx)
				"SwapStep": return _plan_swap_step(bot, slot, plan, definition, ctx)
				"ShrineGates": return _plan_shrine_gates(bot, slot, plan, definition, ctx)
	return false


func _attack(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if target == null or target.distance > plan.Range:
		return false
	return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))


func _poke(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if target == null or target.distance > plan.Range or target.distance < float(plan.get("MinRange", 0.0)) or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))


func _engage(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if target == null or target.distance > plan.Range or target.distance < float(plan.get("MinRange", 0.0)):
		return false
	# dive when healthy, or onto a weak target
	if (ctx.Health < 0.35 and target.health > 0.3) or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))


func _escape(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest == null or ctx.Health > float(plan.get("Below", 0.4)) or nearest.distance > 10.0 or not _willing(bot):
		return false
	var reach: float = float(definition.Dash.Distance) if definition.get("Dash") is Dictionary else 12.0
	return _press(bot, slot, _away_point(bot, ctx.Enemies, reach))


func _counter(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var shot: Array = _incoming(bot, 0.35)
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	var melee: bool = nearest != null and nearest.melee and nearest.distance < 4.5 and _has(nearest.c, "Casting")
	var projectile_coming: bool = shot[0] != null and shot[1] > 0.05
	if not projectile_coming and not (melee and not plan.get("Projectiles", false)):
		return false
	if rng.randf() > bot.difficulty.Dodge:
		return false
	var toward: Vector3 = shot[0].Position if projectile_coming else nearest.position
	return _press(bot, slot, toward)


func _self_shield(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if ctx.Health > float(plan.get("Below", 0.5)) or nearest == null or nearest.distance > float(plan.get("Near", 14.0)) or not _willing(bot):
		return false
	return _press(bot, slot, nearest.position)


## A shield cast at whoever is nearest the aim point: the most hurt of the bot and its allies in Range
## with an enemy close to them. The aim point is that ally's position, so the server's nearest-to-the-aim
## pick lands on them (only the bot itself counts unless the definition carries AllyShield).
func _ally_shield(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var threatened := func(position: Vector3) -> bool:
		for enemy in ctx.Enemies:
			if _flat(enemy.position - position).length() <= 14.0:
				return true
		return false
	var me := bot.c.global_position
	var best = null
	var lowest := float(plan.get("Below", 0.6))
	if ctx.Health < lowest and threatened.call(me):
		best = me
		lowest = ctx.Health
	if definition.has("AllyShield"):
		for ally in ctx.Allies:
			if ally.distance <= float(plan.get("Range", 28.0)) and ally.health < lowest and threatened.call(ally.position):
				best = ally.position
				lowest = ally.health
	if best == null or not _willing(bot):
		return false
	return _press(bot, slot, best)


func _team_shield(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var hurt := 0
	for ally in ctx.Allies:
		if ally.distance <= plan.Radius and ally.health < 0.65:
			hurt += 1
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if (hurt == 0 and ctx.Health > 0.5) or nearest == null or nearest.distance > 15.0 or not _willing(bot):
		return false
	return _press(bot, slot, nearest.position)


## The most hurt ally within `range_` below `below` health (the bot itself counts).
func _neediest(bot: Bot, ctx: Dictionary, range_: float, below: float) -> Seen:
	var best: Seen = null
	for ally in ctx.Allies:
		if ally.distance <= range_ and ally.health < below and (best == null or ally.health < best.health):
			best = ally
	if ctx.Health < below and (best == null or ctx.Health < best.health):
		best = _self_seen(bot)
	return best


func _heal(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var ally := _neediest(bot, ctx, plan.Range, float(plan.get("Below", 0.8)))
	if ally == null:
		return false
	return _note_heal(bot, definition, ally, _press(bot, slot, _heal_aim(bot, definition, ally.c, true), _heal_reaim(bot, definition, ally.c)))


## Where an ally (or the bot) is seen now (Reaction seconds late), with the velocity it is seen moving at.
func _seen_now(bot: Bot, c: Combatant) -> Seen:
	if c == bot.c:
		return _self_seen(bot)
	var reaction: float = bot.difficulty.Reaction
	var seen := Seen.new()
	seen.c = c
	seen.position = server.lag.position_at(c, reaction)
	seen.velocity = _flat(seen.position - server.lag.position_at(c, reaction + 0.15)) / 0.15
	seen.health = _health_of(c)
	seen.distance = _flat(seen.position - bot.c.global_position).length()
	return seen


## Where to aim a heal so it meets `ally`: their seen position led by their velocity over the Reaction lag
## plus the time the heal still takes to reach them (`whole`: the wind-up too, else only the flight), as far as
## the bot's Lead allows. The lead is capped (HealLeadCap studs): strafing allies turn, and the heals catch
## a little wide. Ostra's bud waits Bloom.Delay, which is led only by half (allies drift, not dash, in a fight).
func _heal_aim(bot: Bot, definition: Dictionary, ally: Combatant, whole: bool) -> Vector3:
	var seen := _seen_now(bot, ally)
	if ally == bot.c:
		return seen.position
	var delay := float(definition.get("CastTime", 0.0)) if whole else 0.0
	for key in ["Splash", "Bloom"]:
		if definition.get(key) is Dictionary:
			delay += float(definition[key].get("FlightTime", 0.0)) + float(definition[key].get("Delay", 0.0)) * 0.5
	var projectile = definition.get("Projectile")
	if projectile is Dictionary:
		delay += seen.distance / maxf(float(projectile.get("Speed", 1.0)), 1.0)
	var horizon: float = (float(bot.difficulty.Reaction) + delay) * float(bot.difficulty.Lead)
	var lead: Vector3 = seen.velocity * horizon
	if lead.length() > HEAL_LEAD_CAP:
		lead = lead.normalized() * HEAL_LEAD_CAP
	return _wobble(bot, seen.position + lead)


## The late aim of a heal with a wind-up: re-read the ally at release and lead only what is left.
func _heal_reaim(bot: Bot, definition: Dictionary, ally: Combatant) -> Callable:
	return func():
		if not is_instance_valid(ally) or not ally.alive:
			return bot.c.global_position + bot.facing * 5.0
		return _heal_aim(bot, definition, ally, false)


## Whether a shot of `definition` from the bot at `ally` would reach them before any enemy (Tide Orb heals
## the first ally it reaches, or hits the first enemy in the way).
func _lane_to_ally(bot: Bot, definition: Dictionary, ally: Seen, enemies: Array) -> bool:
	var from := _flat(bot.c.global_position)
	var to := _flat(ally.position)
	var offset := to - from
	var length := offset.length()
	if length < 0.5:
		return true
	var direction := offset / length
	var contact: float = _hitbox() + float(definition.Projectile.get("Radius", 0.5)) + 0.4
	var ally_reach: float = length - (_hitbox() + float(definition.Projectile.get("Radius", 0.5))) * float(Config.COMBAT.AllyHitScale)
	for enemy in enemies:
		var e := _flat(enemy.position) - from
		var along: float = e.dot(direction)
		if along > 0.0 and along < maxf(ally_reach, 0.5) and (e - direction * along).length() < contact:
			return false
	return true


## Test instrumentation: tells heal_listeners a heal went out (when `pressed`) at `ally` (null: an enemy).
func _note_heal(bot: Bot, definition: Dictionary, ally: Seen, pressed: bool) -> bool:
	if pressed:
		for fn in heal_listeners:
			fn.call(bot.c, str(definition.get("Id", "")), ally.c if ally != null else null, ally.health if ally != null else 0.0)
	return pressed


func _cleanse(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var candidates: Array = ctx.Allies.duplicate()
	candidates.append(_self_seen(bot))
	for ally in candidates:
		if ally.distance <= plan.Range:
			for status in CLEANSE_WORTHY:
				if _has(ally.c, status):
					return _willing(bot) and _press(bot, slot, ally.position)
	return false


## Crowd control on an enemy melee diving the bot or a squishy ally; otherwise on the target in range.
func _peel(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var diver := _dived_ally(bot, ctx.Enemies, ctx.Allies, 9.0)
	var target: Seen = diver if diver != null else ctx.Target
	if target == null or target.distance > plan.Range or not _willing(bot):
		return false
	if diver == null and target.c.get_attr("Objective", false) == true:
		return false # no crowd control wasted on the orb
	if diver == null and target.health > 0.5 and rng.randf() < 0.5:
		return false # hold it for a dive more often than not
	return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))


## A ground area at the best enemy cluster in range (the target if nothing better).
func _area(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var best: Seen = null
	var best_count := 0
	for enemy in ctx.Enemies:
		if enemy.distance <= plan.Range:
			var count := _count_near(ctx.Enemies, enemy.position, plan.Radius)
			if _has(enemy.c, "Rooted") or _has(enemy.c, "Stunned"):
				count += 1
			if count > best_count:
				best = enemy
				best_count = count
	if best == null or (best_count < 2 and rng.randf() < 0.4) or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, best), _aim_callable(bot, definition, best))


func _self_area(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var count := _count_near(ctx.Enemies, bot.c.global_position, plan.Radius)
	var needed := int(plan.get("Targets", 1))
	if plan.get("Cleanses", false):
		for ally in ctx.Allies:
			if ally.distance <= plan.Radius and (_has(ally.c, "Stunned") or _has(ally.c, "Rooted")):
				count = maxi(count, needed)
	var target: Seen = ctx.Target
	var weak: bool = target != null and target.distance <= plan.Radius and target.health < 0.35
	if (count < needed and not (weak and count >= 1)) or not _willing(bot):
		return false
	return _press(bot, slot, target.position if target != null else bot.c.global_position + bot.facing)


## A projectile wall or bubble: in the path of a shot about to hit the bot, or over a hurt ally in range.
func _barrier(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var shot: Array = _incoming(bot, 0.8)
	if shot[0] != null and shot[1] > 0.15 and rng.randf() < bot.difficulty.Dodge:
		var barrier = definition.get("Barrier")
		var dome: bool = barrier is Dictionary and barrier.has("Radius")
		return _press(bot, slot, bot.c.global_position if dome else shot[0].Position)
	if plan.has("Range"):
		var ally := _neediest(bot, ctx, plan.Range, 0.45)
		var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
		if ally != null and nearest != null and nearest.distance < 30.0 and _willing(bot):
			return _press(bot, slot, ally.position)
	return false


# ------------------------------------------------------------------ custom plans

## Thessa: a rod at the target's feet, for Forked Lightning and Thunderhead to detonate.
func _plan_rod(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if target == null or target.distance > float(definition.get("Range", 20.0)) or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, target))


## Thessa: call the storm while an enemy stands near one of her rods.
func _plan_storm(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var radius: float = definition.Storm.Radius
	for rod in server.rods.owned_by(bot.c):
		if _count_near(ctx.Enemies, rod.Position, radius - 1.0) > 0:
			return _willing(bot) and _press(bot, slot, rod.Position)
	return false


## Maren: Tide Orb heals the first ally it reaches, so it goes to the most hurt ally it has a clear lane to
## (no enemy in front of them), led like her other heals; else at her target.
func _plan_tide_orb(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var range_: float = float(definition.Projectile.Range) - 2.0
	var ally: Seen = null
	for seen in ctx.Allies:
		if seen.c.get_attr("Objective", false) == true or seen.distance > range_ or seen.health >= 0.8:
			continue
		if (ally == null or seen.health < ally.health) and _lane_to_ally(bot, definition, seen, ctx.Enemies):
			ally = seen
	if ally != null:
		return _note_heal(bot, definition, ally, _press(bot, slot, _heal_aim(bot, definition, ally.c, true), _heal_reaim(bot, definition, ally.c)))
	var target: Seen = ctx.Target
	if target == null or target.distance > range_:
		return false
	return _note_heal(bot, definition, null, _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target)))


## Mammon: start the potion shuffle, then throw a moment later (whatever is lit).
func _plan_gamble(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if server.abilities.bot_holding(bot.c, slot):
		if Sched.clock() < bot.gamble_at or target == null or target.distance > plan.Range:
			return false
		return _press(bot, slot, _aim_at(bot, definition, target))
	if target == null or target.distance > plan.Range + 4.0 or not _willing(bot):
		return false
	bot.gamble_at = Sched.clock() + 0.5 + rng.randf() * 1.5
	return _press(bot, slot, target.position)


## Plutus: raise the ring when an enemy melee is on him (trap them in, or wall them off).
func _plan_ring(bot: Bot, slot: String, _plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	if server.abilities.bot_holding(bot.c, slot):
		return false # let it stand until it falls
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest == null or nearest.distance > 6.5 or not _willing(bot):
		return false
	return _press(bot, slot, nearest.position)


## Plutus: burrow toward a target out of reach, surface on top of them.
func _plan_burrow(bot: Bot, slot: String, _plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if server.abilities.bot_holding(bot.c, slot):
		var long: bool = Sched.clock() - bot.burrowed_at > 2.1
		if (target != null and target.distance < 2.5) or long:
			return _press(bot, slot, bot.c.global_position + bot.facing)
		return false
	if target == null or target.distance < 8.0 or target.distance > 22.0 or ctx.Health < 0.4 or not _willing(bot):
		return false
	if _press(bot, slot, target.position):
		bot.burrowed_at = Sched.clock()
		return true
	return false


# ------------------------------------------------------------------ Ostra

## Whether Ostra's beam could reach `target` now (range and line of sight, as the server checks it).
func _ray_reaches(bot: Bot, target: Combatant, range_: float) -> bool:
	return is_instance_valid(target) and target.alive and _flat(target.global_position - bot.c.global_position).length() <= range_ \
		and OstraService.has_sight(bot.c, target)


## Ray of Dawn: on the most hurt ally in range (the one it pours into now unless another is clearly worse off);
## an enemy is only burnt while every ally in reach is healthy.
func _plan_ray(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var range_: float = float(definition.Range) - 1.0
	var best: Seen = null
	var best_score := 0.95
	for ally in ctx.Allies:
		if ally.c.get_attr("Objective", false) == true or not _ray_reaches(bot, ally.c, range_):
			continue
		var score: float = ally.health - (0.12 if ally.c == bot.ray_target else 0.0)
		if score < best_score:
			best = ally
			best_score = score
	if best == null and ctx.Target != null and ctx.Target.c.get_attr("Objective", false) != true and _ray_reaches(bot, ctx.Target.c, range_):
		best = ctx.Target
	if best == null:
		bot.ray_target = null
		return false
	bot.ray_target = best.c
	return _press(bot, slot, best.position)


## Keeps the beam's lease up between thinks: the press again as soon as the 0.25s cooldown allows.
func _keep_ray(bot: Bot) -> void:
	var c := bot.c
	var target := bot.ray_target
	var range_: float = float(_definition_of(bot, "Primary").get("Range", 22.0))
	if not _ray_reaches(bot, target, range_ + 0.5):
		bot.ray_target = null
		return
	if bot.casting != null or _has(c, "Casting") or _has(c, "Dashing") or not _ready_slot(bot, "Primary"):
		return
	for status in LOCKED:
		if _has(c, status):
			return
	_press(bot, "Primary", server.lag.position_at(target, float(bot.difficulty.Reaction)))


## Morning Bloom: at a hurt ally's feet in a fight (where most hurt allies stand), else, with both charges, in
## the path of an enemy closing in (the bloom roots them).
func _plan_bloom(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if not _willing(bot):
		return false
	var radius: float = float(definition.Area.Radius)
	var candidates: Array = ctx.Allies.duplicate()
	candidates.append(_self_seen(bot))
	var best: Seen = null
	var best_score := 0.0
	for ally in candidates:
		if ally.c.get_attr("Objective", false) == true or ally.distance > plan.Range or ally.health > 0.8:
			continue
		if _count_near(ctx.Enemies, ally.position, 14.0) == 0:
			continue
		var score := 0.0
		for other in candidates:
			if other.health < 0.9 and _flat(other.position - ally.position).length() <= radius:
				score += 1.0 - other.health
		if score > best_score:
			best = ally
			best_score = score
	if best != null:
		return _note_heal(bot, definition, best, _press(bot, slot, _heal_aim(bot, definition, best.c, true)))
	var full: bool = server.cooldowns.get_charges_full_at(bot.c, slot) <= Net.now()
	for enemy in ctx.Enemies:
		if full and enemy.distance <= plan.Range and enemy.distance >= 6.0 and enemy.velocity.length() > 5.0 \
				and enemy.velocity.dot(bot.c.global_position - enemy.position) > 0.0:
			# where they will be when the bud blooms
			return _note_heal(bot, definition, null, _press(bot, slot, _wobble(bot, _predict(bot, enemy, float(definition.Bloom.FlightTime) + float(definition.Bloom.Delay), 0.0))))
	return false


## Dawnlink: onto the melee ally once they are in the thick of it (an enemy on them), or any ally in trouble.
func _plan_link(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var best: Seen = null
	for ally in ctx.Allies:
		if ally.distance > plan.Range or ally.c.get_attr("Objective", false) == true:
			continue
		var engaged := _count_near(ctx.Enemies, ally.position, 7.0) > 0
		if ally.melee and engaged and ally.health < 0.95:
			best = ally
			break
		if engaged and ally.health < 0.5 and (best == null or ally.health < best.health):
			best = ally
	if best == null or ctx.Health < 0.3 or not _willing(bot):
		return false
	return _press(bot, slot, best.position)


## Daybreak: an enemy within reach of her, or on her backline (a ranged ally) and in her cone's reach.
func _plan_daybreak(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var cone_range: float = float(definition.Cone.Range) - 1.0
	var pick: Seen = null
	for enemy in ctx.Enemies:
		if enemy.distance <= plan.Range:
			pick = enemy
			break
	if pick == null:
		for ally in ctx.Allies:
			if ally.lane != "Ranged":
				continue
			for enemy in ctx.Enemies:
				if enemy.distance <= cone_range and _flat(enemy.position - ally.position).length() <= plan.Range:
					pick = enemy
					break
			if pick != null:
				break
	if pick == null or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, pick), _aim_callable(bot, definition, pick))


## Second Sunrise: on an ally (or herself) under Below health with an enemy on them.
func _plan_sunrise(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var candidates: Array = ctx.Allies.duplicate()
	candidates.append(_self_seen(bot))
	var best: Seen = null
	for ally in candidates:
		if ally.distance > plan.Range or ally.health >= float(plan.Below) or ally.c.get_attr("Objective", false) == true:
			continue
		if server.ostra.sunrise_marked(ally.c) or _count_near(ctx.Enemies, ally.position, 14.0) == 0:
			continue
		if best == null or ally.health < best.health:
			best = ally
	if best == null or not _willing(bot):
		return false
	return _press(bot, slot, best.c.global_position)


## Sunstep: away when hurt with an enemy on her, else through a hurt ally a few studs off (heal and haste).
func _plan_sunstep(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var reach: float = float(definition.Dash.Distance)
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest != null and ctx.Health < float(plan.Below) and nearest.distance < 9.0:
		return _willing(bot) and _press(bot, slot, _away_point(bot, ctx.Enemies, reach))
	for ally in ctx.Allies:
		if ally.health < 0.6 and ally.distance >= 3.0 and ally.distance <= reach - 2.0 and _willing(bot):
			var beyond: Vector3 = bot.c.global_position + _unit(ally.position - bot.c.global_position) * reach
			# not into the enemies: the far side of the ally must not land on the nearest enemy
			if nearest != null and _flat(beyond - nearest.position).length() < 5.0:
				continue
			return _press(bot, slot, beyond)
	return false


# ------------------------------------------------------------------ Ariadne

## Spindle: build a web between her and the fight (or round the contested orb in a lull): each new spindle
## goes near the point 60% of the way to her target, where it strings threads to the ones already planted
## (6-17 studs from them) without crowding one (4 studs). A full web is only rebuilt once the fight has left it.
func _plan_spindle(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var now := Sched.clock()
	if now - bot.spindle_at < 2.0 or not _willing(bot):
		return false
	var me := bot.c.global_position
	var goal = null
	var target: Seen = ctx.Target
	if target != null and target.c.get_attr("Objective", false) != true and target.distance <= 34.0:
		goal = me.lerp(target.position, 0.6 if target.distance > 10.0 else 0.4)
	elif ctx.Orb != null and ctx.Orb.distance <= 30.0:
		goal = ctx.Orb.position
	if goal == null:
		return false
	var link: float = float(definition.Spindle.Link)
	var max_count: int = int(definition.Spindle.Max)
	var posts: Array = server.ariadne.spindles(bot.c)
	if posts.size() >= max_count:
		# the web still holds the fight: leave it
		var near := false
		for s in posts:
			if _flat(s.Position - goal).length() < 14.0:
				near = true
		if near:
			return false
	var best = null
	var best_score := -INF
	for i in range(10):
		var angle := TAU * i / 10.0 + rng.randf() * 0.4
		var p: Vector3 = goal + Vector3(cos(angle), 0, sin(angle)) * (0.0 if i == 0 else 6.0)
		if _flat(p - me).length() > plan.Range:
			p = me + _unit(p - me) * plan.Range
		var score := -_flat(p - goal).length() * 0.4
		for s in posts.slice(1 if posts.size() >= max_count else 0):
			var d := _flat(s.Position - p).length()
			if d < 4.0:
				score -= 8.0
			elif d >= 6.0 and d <= link - 1.0:
				score += 4.0
		if score > best_score:
			best = p
			best_score = score
	if best == null or not _press(bot, slot, best):
		return false
	bot.spindle_at = now
	return true


## Snap: as soon as an enemy is touching one of her threads.
func _plan_snap(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var reach: float = float(definition.Snap.Reach) + _hitbox() * 0.5 - 0.2
	for t in server.ariadne.threads_of(bot.c):
		for enemy in ctx.Enemies:
			if AriadneLogic.distance_to_segment(enemy.position, t.PA, t.PB) <= reach:
				return _press(bot, slot, bot.c.global_position)
	return false


## Reel: a diver on her or a ranged ally, an enemy her pull would drag across a thread, or a weak one in reach.
func _plan_reel(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var me := bot.c.global_position
	var pick: Seen = _dived_ally(bot, ctx.Enemies, ctx.Allies, 9.0)
	if pick != null and pick.distance > plan.Range:
		pick = null
	if pick == null:
		var threads: Array = server.ariadne.threads_of(bot.c)
		for enemy in ctx.Enemies:
			if enemy.distance > plan.Range or enemy.distance < 7.0:
				continue
			var pulled: Vector3 = enemy.position + _unit(me - enemy.position) * float(definition.Reel.Distance)
			for t in threads:
				if AriadneLogic.path_crosses(enemy.position, pulled, t.PA, t.PB) != null:
					pick = enemy
					break
			if pick != null:
				break
	if pick == null and ctx.Target != null and ctx.Target.distance <= plan.Range and ctx.Target.health < 0.35 			and ctx.Target.c.get_attr("Objective", false) != true:
		pick = ctx.Target
	if pick == null or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, pick), _aim_callable(bot, definition, pick))


## Labyrinth: two or more enemies inside the ring's reach, or a melee diver right on her.
func _plan_labyrinth(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var near := _count_near(ctx.Enemies, bot.c.global_position, float(plan.Radius))
	var diver := false
	for enemy in ctx.Enemies:
		if enemy.melee and enemy.distance <= 6.0:
			diver = true
	if (near < 2 and not diver) or not _willing(bot):
		return false
	return _press(bot, slot, bot.c.global_position)


## Silk Swing: threatened and hurt, zip to the spindle farthest from the enemy (else simply away).
func _plan_swing(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest == null or nearest.distance > 9.0 or ctx.Health > float(plan.Below) or not _willing(bot):
		return false
	var me := bot.c.global_position
	var best = null
	var best_gain := 4.0
	for s in server.ariadne.spindles(bot.c):
		var reach := _flat(s.Position - me).length()
		if reach > float(definition.Dash.Swing.Range) - 1.0 or reach < 6.0:
			continue
		var gain := _flat(s.Position - nearest.position).length() - nearest.distance
		if gain > best_gain:
			best = s.Position
			best_gain = gain
	return _press(bot, slot, best if best != null else _away_point(bot, ctx.Enemies, float(definition.Dash.Distance)))


# ------------------------------------------------------------------ Oren

## Riposte: an enemy melee winding up on him (Casting, in reach) or a shot about to land; else, now and then
## in a close melee trade.
func _plan_riposte(bot: Bot, _slot: String, _plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var shot: Array = _incoming(bot, 0.35)
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	var winding: bool = nearest != null and nearest.distance < 7.0 and _has(nearest.c, "Casting")
	if shot[0] != null and shot[1] > 0.05 or winding:
		if rng.randf() > bot.difficulty.Dodge + 0.15:
			return false
		return _press(bot, _slot, shot[0].Position if shot[0] != null else nearest.position)
	if nearest != null and nearest.distance < 5.0 and rng.randf() < 0.035 * bot.difficulty.Skill:
		return _press(bot, _slot, nearest.position)
	return false


## Ink Lunge: dive through the target (the lunge cuts everyone on the way) from a few studs out.
func _plan_ink_lunge(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if target == null or target.c.get_attr("Objective", false) == true:
		return false
	if target.distance > float(plan.Range) or target.distance < float(plan.MinRange) or ctx.Health < 0.3 or not _willing(bot):
		return false
	var me := bot.c.global_position
	# aim a little past them so the lunge carries through
	return _press(bot, slot, target.position + _unit(target.position - me) * 3.0)


## The lunge's recast: hurt and pressed in, snap back to the ink copy (where it started).
func _oren_recast(bot: Bot, ctx: Dictionary) -> bool:
	var recast = server.abilities._recasts.get(bot.c.cid, {}).get("Q")
	if recast == null or Sched.clock() > float(recast.Until):
		return false
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	var pressed: bool = nearest != null and nearest.distance < 8.0 and (ctx.Health < 0.35 or _count_near(ctx.Enemies, bot.c.global_position, 9.0) >= 3)
	if not pressed or _flat(recast.Origin - bot.c.global_position).length() < 4.0 or not _willing(bot):
		return false
	return _press(bot, "Q", recast.Origin)


## Seal: the nearest-to-aim enemy in reach carrying 3 strokes, or strokes enough to finish them.
func _plan_seal(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var settings: Dictionary = definition.Seal
	var reach: float = float(settings.Range) + _hitbox() * 0.5 - 0.3
	for enemy in ctx.Enemies:
		if enemy.distance > reach or enemy.c.get_attr("Objective", false) == true:
			continue
		var count: int = server.oren.strokes(enemy.c)
		if count <= 0:
			continue
		var lethal: bool = enemy.c.health() <= float(settings.DamagePerStroke) * count
		if count >= OrenService.MAX_STROKES or lethal:
			return _press(bot, slot, enemy.position)
	return false


## Final Calligraphy: two or more enemies in reach, or a weak one to finish.
func _plan_final(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var me := bot.c.global_position
	var near := 0
	var weak := false
	for enemy in ctx.Enemies:
		if enemy.c.get_attr("Objective", false) == true:
			continue
		if _flat(enemy.position - me).length() <= float(plan.Range) - 1.0:
			near += 1
			weak = weak or enemy.c.health() <= 22.0
	if (near < 2 and not weak) or not _willing(bot):
		return false
	return _press(bot, slot, ctx.Target.position if ctx.Target != null else me)


## Ink Step: hurt with an enemy on him, blink away (the pool slows the chase); or close on a fleeing weak target.
func _plan_ink_step(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var reach: float = float(definition.Dash.Distance)
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest != null and ctx.Health < float(plan.Below) and nearest.distance < 9.0:
		return _willing(bot) and _press(bot, slot, _away_point(bot, ctx.Enemies, reach))
	var target: Seen = ctx.Target
	if target != null and target.health < 0.45 and target.distance > 9.0 and target.distance < 16.0 			and target.c.get_attr("Objective", false) != true and _willing(bot):
		return _press(bot, slot, target.position)
	return false


# ------------------------------------------------------------------ Khepri

## Sandwall: across a diver's way to a soft ally, or across a shooter's lane onto a low one (the wall rises square
## to his aim, so only when he stands roughly behind that line), or across a shot about to hit him.
func _plan_sandwall(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var me := bot.c.global_position
	var reach: float = float(plan.Range)
	var place := func(point: Vector3, across: Vector3) -> bool:
		var aim := _flat(point - me)
		if aim.length() < 3.0 or aim.length() > reach:
			return false
		# the wall's face is square to his aim: it blocks `across` (the threat's way) when they line up
		return absf(aim.normalized().dot(_unit(across))) > 0.6
	var diver := _dived_ally(bot, ctx.Enemies, ctx.Allies, 10.0)
	if diver != null:
		for ally in ctx.Allies:
			if not ally.melee and _flat(diver.position - ally.position).length() <= 10.0:
				var mid: Vector3 = diver.position.lerp(ally.position, 0.45)
				if place.call(mid, ally.position - diver.position) and _willing(bot):
					return _press(bot, slot, mid)
	for ally in ctx.Allies:
		if ally.health >= 0.45:
			continue
		for enemy in ctx.Enemies:
			if enemy.melee or _flat(enemy.position - ally.position).length() > 40.0:
				continue
			var point: Vector3 = ally.position + _unit(enemy.position - ally.position) * 5.0
			if place.call(point, ally.position - enemy.position) and _willing(bot):
				return _press(bot, slot, point)
	var shot: Array = _incoming(bot, 0.8)
	if shot[0] != null and shot[1] > 0.25 and rng.randf() < bot.difficulty.Dodge:
		var toward := _unit(shot[0].Position - me)
		return _press(bot, slot, me + toward * 4.0)
	return false


## Dune Shell: hurt with enemies on him, or allies by him under fire.
func _plan_dune_shell(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var me := bot.c.global_position
	var radius: float = float(definition.DuneShell.Radius)
	var close := _count_near(ctx.Enemies, me, 10.0)
	var focused: bool = (ctx.Health < 0.7 and close >= 1) or close >= 2
	var covered := 0
	for ally in ctx.Allies:
		if ally.distance <= radius and ally.health < 0.6 and _count_near(ctx.Enemies, ally.position, 12.0) >= 1:
			covered += 1
	if not (focused or covered >= 1) or not _willing(bot):
		return false
	return _press(bot, slot, me + bot.facing)


## Rolling Sun: through a line of two or more enemies, or onto a diver to peel it off a soft ally.
func _plan_rolling_sun(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var me := bot.c.global_position
	var reach: float = float(plan.Range)
	var corridor: float = float(definition.RollingSun.Radius) + 1.0
	for enemy in ctx.Enemies:
		if enemy.distance > reach or enemy.c.get_attr("Objective", false) == true:
			continue
		var way := _unit(enemy.position - me)
		var lined := 0
		for other in ctx.Enemies:
			var off := _flat(other.position - me)
			var along := off.dot(way)
			if along > -1.0 and along < reach and (off - way * along).length() <= corridor:
				lined += 1
		if lined >= 2 and _willing(bot):
			return _press(bot, slot, enemy.position)
	var diver := _dived_ally(bot, ctx.Enemies, ctx.Allies, 8.0)
	if diver != null and diver.distance <= reach * 0.8 and ctx.Health > 0.3 and _willing(bot):
		return _press(bot, slot, diver.position)
	return false


## While he rolls: steer the ball at the nearest enemy ahead (else the target), as a player's cursor would.
func _steer_roll(bot: Bot, ctx: Dictionary) -> void:
	var me := bot.c.global_position
	var heading: Vector3 = bot.c.facing()
	var best = null
	var best_d := INF
	for enemy in ctx.Enemies:
		var off := _flat(enemy.position - me)
		if off.length() < 1.0 or off.normalized().dot(heading) < 0.2:
			continue
		if off.length() < best_d:
			best = enemy
			best_d = off.length()
	if best == null:
		best = ctx.Target
	if best != null:
		server.khepri.steer(bot.c, best.position)


## Sand Surge: into an enemy healer (or a diver on a soft ally) a few studs out, carrying them off; else now and
## then to close on a weak target.
func _plan_sand_surge(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var reach: float = float(definition.Dash.Distance)
	for enemy in ctx.Enemies:
		if enemy.distance >= 2.5 and enemy.distance <= reach and enemy.lane == "Healer" and _willing(bot):
			return _press(bot, slot, enemy.position)
	var diver := _dived_ally(bot, ctx.Enemies, ctx.Allies, 8.0)
	if diver != null and diver.distance >= 2.0 and diver.distance <= reach and _willing(bot):
		return _press(bot, slot, diver.position)
	var target: Seen = ctx.Target
	if target != null and target.health < 0.4 and target.distance > 4.0 and target.distance <= reach 			and target.c.get_attr("Objective", false) != true and rng.randf() < 0.3 and _willing(bot):
		return _press(bot, slot, target.position)
	return false


# ------------------------------------------------------------------ Skadi

## A melee enemy (not her owl or anyone's summon) within `reach` of the bot, nearest first; or null.
func _diver_on(bot: Bot, ctx: Dictionary, reach: float) -> Seen:
	for enemy in ctx.Enemies:
		if enemy.melee and enemy.distance <= reach and enemy.c.get_attr("Summon", false) != true:
			return enemy
	return null


## Frost Javelin: from range she holds the charge to full (it flies 50% further and pierces); pressed by a diver, or
## close, she taps; a primed javelin (Avalanche Step) goes at once. The hold is a ChargeStart, the release a press.
func _plan_javelin(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	var c := bot.c
	var j: Dictionary = definition.Javelin
	var charging: bool = server.skadi.charging(c)
	if target == null or target.distance > float(j.ChargedRange) - 2.0:
		return charging
	var pressed := _diver_on(bot, ctx, 9.0) != null
	var want_full: bool = not pressed and (target.distance > 15.0 or target.distance > float(plan.Range))
	if charging:
		var held: float = server.skadi.charge_of(c)
		if held >= 0.999 or pressed or (not want_full and target.distance <= float(plan.Range)):
			return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))
		return true # keep holding
	if server.skadi.primed(c) or (not want_full and target.distance <= float(plan.Range)):
		return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))
	if los_checks_enabled and not _line_clear(c.global_position, target.position, 0.5):
		return false
	return server.skadi.begin_charge(0, c, slot)


## Frost Sentinel: no owl out and a target within reach of a perch: set the owl ~6 studs short of it, in sight of it.
func _plan_sentinel(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var target: Seen = ctx.Target
	if target == null or target.c.get_attr("Objective", false) == true or not server.skadi.owls_of(bot.c).is_empty():
		return false
	var reach := float(definition.Sentinel.Reach)
	if target.distance > float(plan.Range) + reach - 4.0 or not _willing(bot):
		return false
	var me := bot.c.global_position
	var along := clampf(target.distance - 6.0, 2.0, float(plan.Range) - 0.5)
	var point: Vector3 = me + _unit(target.position - me) * along
	if los_checks_enabled and not _line_clear(point, target.position, 0.3):
		return false
	return _press(bot, slot, point)


## Avalanche Step: a diver on her (or hurt with an enemy close): skate away -- the step goes away from the cursor, so
## the aim point is the diver. It leaves ice behind her (the diver slides) and primes her next javelin.
func _plan_avalanche(bot: Bot, slot: String, _plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var diver := _diver_on(bot, ctx, 7.5)
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if diver == null and (nearest == null or nearest.distance > 8.0 or ctx.Health > 0.4):
		return false
	var from: Seen = diver if diver != null else nearest
	if rng.randf() > bot.difficulty.Dodge + 0.25:
		return false
	return _press(bot, slot, from.position)


## Fimbulwinter: two or more enemies within the blizzard's reach of one point, or one locked down (frozen, stunned,
## rooted) and hurt; aimed where they will be when the 1s channel ends.
func _plan_fimbul(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if _diver_on(bot, ctx, 6.0) != null:
		return false # the channel would be broken
	var best: Seen = null
	var best_count := 0
	for enemy in ctx.Enemies:
		if enemy.distance > float(plan.Range) or enemy.c.get_attr("Summon", false) == true:
			continue
		var count := _count_near(ctx.Enemies, enemy.position, float(plan.Radius) - 1.0)
		if (_has(enemy.c, "Frozen") or _has(enemy.c, "Stunned") or _has(enemy.c, "Rooted")) and enemy.health < 0.5:
			count += 1
		if count > best_count:
			best = enemy
			best_count = count
	if best == null or best_count < 2 or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, best), _aim_callable(bot, definition, best))


## Glide: hurt with an enemy close: skate away (from ice: far, and the free re-glide follows); now and then off ice
## onto her own ice to reposition.
func _plan_glide(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest == null:
		return false
	var free: bool = server.skadi._glides.has(bot.c.cid)
	var threatened: bool = nearest.distance < 9.0 and (ctx.Health < float(plan.Below) or free or _diver_on(bot, ctx, 6.0) != null)
	if not threatened or not _willing(bot):
		return false
	return _press(bot, slot, _away_point(bot, ctx.Enemies, float(definition.Dash.Distance)))


# ------------------------------------------------------------------ Lyra

## Allies (the bot too) within `radius` of `point` below `below` health.
func _hurt_near(bot: Bot, ctx: Dictionary, point: Vector3, radius: float, below: float) -> int:
	var n := 0
	var candidates: Array = ctx.Allies.duplicate()
	candidates.append(_self_seen(bot))
	for ally in candidates:
		if ally.health < below and _flat(ally.position - point).length() <= radius:
			n += 1
	return n


## Note Shot: preferably an enemy standing within the bounce reach of a hurt ally (the note heals them), else the target.
func _plan_note_shot(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var reach := float(definition.NoteBounce.Range) - 1.5
	var best: Seen = null
	var best_score := INF
	for enemy in ctx.Enemies:
		if enemy.distance > float(plan.Range) or enemy.c.get_attr("Summon", false) == true:
			continue
		var score: float = enemy.distance
		for ally in ctx.Allies:
			if ally.health < 0.9 and _flat(ally.position - enemy.position).length() <= reach:
				score -= 20.0 * (1.0 - ally.health) + 8.0
				break
		if los_checks_enabled and not _line_clear(bot.c.global_position, enemy.position, 0.5):
			score += 30.0
		if score < best_score:
			best = enemy
			best_score = score
	if best == null:
		best = ctx.Target
	if best == null or best.distance > float(plan.Range):
		return false
	return _press(bot, slot, _aim_at(bot, definition, best), _aim_callable(bot, definition, best))


## Chorus: two or more of them hurt inside its reach, or one badly hurt, or herself with an enemy on her.
func _plan_chorus(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if server.lyra.singing(bot.c):
		return false
	var r := float(definition.Chorus.Radius) - 1.0
	var me := bot.c.global_position
	var hurt := _hurt_near(bot, ctx, me, r, 0.85)
	var bad := _hurt_near(bot, ctx, me, r, 0.5)
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	var pressed: bool = ctx.Health < 0.6 and nearest != null and nearest.distance < 14.0
	if (hurt < 2 and bad < 1 and not pressed) or not _willing(bot):
		return false
	return _press(bot, slot, me + bot.facing * 3.0)


## Crescendo: the melee ally who has engaged (an enemy on them), else any ally fighting; aimed at their feet.
func _plan_crescendo(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var best: Seen = null
	for ally in ctx.Allies:
		if ally.distance > float(plan.Range) or ally.health < 0.25:
			continue
		if _count_near(ctx.Enemies, ally.position, 7.0) == 0:
			continue
		if ally.melee:
			best = ally
			break
		if best == null:
			best = ally
	if best == null or not _willing(bot):
		return false
	return _press(bot, slot, best.position)


## Discord: an enemy diving her (within Range), or a melee one on a ranged ally beside her and inside the cone's reach.
func _plan_discord(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var cone_range := float(definition.Cone.Range) - 1.0
	var pick: Seen = null
	for enemy in ctx.Enemies:
		if enemy.c.get_attr("Summon", false) == true:
			continue
		if enemy.distance <= float(plan.Range):
			pick = enemy
			break
		if enemy.distance <= cone_range and enemy.melee:
			for ally in ctx.Allies:
				if not ally.melee and _flat(enemy.position - ally.position).length() <= 7.0:
					pick = enemy
					break
		if pick != null:
			break
	if pick == null or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, pick), _aim_callable(bot, definition, pick))


## Grand Finale: a teamfight round her (2+ enemies and an ally inside, someone hurt) or two of them low; not with a
## diver on her (a stun would break the channel) unless she is low anyway.
func _plan_finale(bot: Bot, slot: String, plan: Dictionary, _definition: Dictionary, ctx: Dictionary) -> bool:
	var me := bot.c.global_position
	var r := float(plan.Radius)
	if _diver_on(bot, ctx, 4.5) != null and ctx.Health > 0.3:
		return false
	var enemies := _count_near(ctx.Enemies, me, r)
	var allies := _count_near(ctx.Allies, me, r)
	var low := _hurt_near(bot, ctx, me, r, 0.45)
	var hurt := _hurt_near(bot, ctx, me, r, 0.7)
	var teamfight := enemies >= 2 and allies >= 1 and hurt >= 1
	if not (teamfight or (low >= 2 and enemies >= 1)) or not _willing(bot):
		return false
	return _press(bot, slot, me + bot.facing * 3.0)


## Whether an ally is caught: rooted, frozen, stunned, in an enemy Khepri's sinkhole or inside an enemy Ariadne's ring.
func _trapped(bot: Bot, ally: Seen) -> bool:
	var c := ally.c
	if _has(c, "Rooted") or _has(c, "Frozen") or _has(c, "Stunned"):
		return true
	for pit in server.khepri.pits():
		if is_instance_valid(pit.Caster) and pit.Caster.team != bot.team and _flat(c.global_position - pit.Position).length() <= float(pit.Radius):
			return true
	for enemy in server.combat.combatants():
		if enemy.champion_id != "Ariadne" or enemy.team == bot.team:
			continue
		for ring in server.ariadne.labyrinths_of(enemy):
			if _flat(c.global_position - ring.Center).length() <= float(ring.Radius):
				return true
	return false


## Waltz: swap places with a trapped ally under fire or a dying one (while she is the healthier), or waltz off when
## dived and low -- away from the enemies, or into a swap with a healthy ally that takes her out of it.
func _plan_waltz(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var w: Dictionary = definition.Waltz
	var me := bot.c.global_position
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if ctx.Health > 0.5 and (nearest == null or nearest.distance > 5.0):
		for ally in ctx.Allies:
			if ally.distance > float(w.Range) - 1.0 or ally.c.get_attr("Summon", false) == true:
				continue
			if _count_near(ctx.Enemies, ally.position, 8.0) == 0:
				continue
			if (_trapped(bot, ally) and ally.health < 0.8) or ally.health < 0.3:
				if LyraLogic.waltz_partner(bot.c, me, ally.c.global_position, definition) == ally.c and _willing(bot):
					return _press(bot, slot, ally.c.global_position)
	if nearest == null or ctx.Health > float(plan.Below) or nearest.distance > 7.0 or not _willing(bot):
		return false
	var reach := float(definition.Dash.Distance)
	var away := _away_point(bot, ctx.Enemies, reach)
	for turn in [0.0, 35.0, -35.0, 70.0, -70.0]:
		var point: Vector3 = me + _rotate_y(away - me, turn)
		var partner = LyraLogic.waltz_partner(bot.c, me, point, definition)
		if partner == null or (_health_of(partner) > 0.6 and _flat(partner.global_position - nearest.position).length() > 9.0):
			return _press(bot, slot, point)
	return false


# ------------------------------------------------------------------ Tamamo

## Whether Tamamo can spend `cost` tails now: she keeps enough for the Shrine Gates while R is ready, unless escaping.
func _tails_ok(bot: Bot, cost: int, escaping := false) -> bool:
	var tails := TamamoLogic.tails(bot.c)
	if tails < cost:
		return false
	if escaping:
		return true
	return not _ready_slot(bot, "R") or tails - cost >= TamamoLogic.cost(_definition_of(bot, "R"))


## The distance from `point` to the nearest enemy (INF with none).
func _enemy_gap(enemies: Array, point: Vector3) -> float:
	var best := INF
	for enemy in enemies:
		best = minf(best, _flat(enemy.position - point).length())
	return best


## Kitsune-bi: the lanterns by the target (or the enemy in range) when it is within Range; they fire after Delay at
## whoever is nearest each lantern, so the aim only needs to be close.
func _plan_kitsune_bi(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if not _tails_ok(bot, TamamoLogic.cost(definition)) or not _willing(bot):
		return false
	var target: Seen = ctx.Target
	if target == null or target.distance > float(plan.Range) or target.c.get_attr("Objective", false) == true:
		target = null
		for enemy in ctx.Enemies:
			if enemy.distance <= float(plan.Range):
				target = enemy
				break
	if target == null:
		return false
	return _press(bot, slot, _wobble(bot, _predict(bot, target, float(definition.Lanterns.Delay) * 0.5, 0.0)))


## Mirror Fox: an enemy close and no clone out: send the copy running off to a side (a little forward).
func _plan_mirror_fox(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if server.tamamo.clone_of(bot.c) != null or not _tails_ok(bot, TamamoLogic.cost(definition)):
		return false
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest == null or nearest.distance > float(plan.Range) or not _willing(bot):
		return false
	var me := bot.c.global_position
	var toward := _unit(nearest.position - me)
	var side := Vector3(-toward.z, 0.0, toward.x) * (1.0 if rng.randf() < 0.5 else -1.0)
	return _press(bot, slot, me + (side + toward * 0.4).normalized() * float(definition.MirrorFox.Run))


## Fox Mask Charm: on a melee enemy closing on her, else on a weak target in reach (walk it into her fire).
func _plan_fox_mask(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if not _tails_ok(bot, TamamoLogic.cost(definition)):
		return false
	var target: Seen = _diver_on(bot, ctx, float(plan.Range))
	var weak: Seen = ctx.Target
	if target == null and weak != null and weak.health < 0.35 and weak.distance <= float(plan.Range) and weak.c.get_attr("Objective", false) != true:
		target = weak
	if target == null or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))


## Swap Step: hurt (or dived) with an enemy close: trade places with her clone when it stands further from the
## enemies than she does, else (no clone) hop away.
func _plan_swap_step(bot: Bot, slot: String, plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	var nearest: Seen = ctx.Enemies[0] if not ctx.Enemies.is_empty() else null
	if nearest == null or nearest.distance > 9.0:
		return false
	if not (ctx.Health < float(plan.Below) or _diver_on(bot, ctx, 5.0) != null) or not _willing(bot):
		return false
	if not _tails_ok(bot, TamamoLogic.cost(definition), true):
		return false
	var clone = server.tamamo.clone_of(bot.c)
	if clone != null:
		if _enemy_gap(ctx.Enemies, clone.global_position) > _enemy_gap(ctx.Enemies, bot.c.global_position) + 2.0:
			return _press(bot, slot, clone.global_position)
		return false # the swap would put her nearer them
	return _press(bot, slot, _away_point(bot, ctx.Enemies, float(definition.Dash.Distance)))


## Hundred Shrine Gates: two or more enemies in the corridor toward the target, or the target within 18; then she
## walks down the corridor for the refunds (_tamamo_gates_goal).
func _plan_shrine_gates(bot: Bot, slot: String, _plan: Dictionary, definition: Dictionary, ctx: Dictionary) -> bool:
	if TamamoLogic.tails(bot.c) < TamamoLogic.cost(definition):
		return false
	var target: Seen = ctx.Target
	if target == null or target.c.get_attr("Objective", false) == true or target.distance > 24.0:
		return false
	var g: Dictionary = definition.Gates
	var me := bot.c.global_position
	var dir := _unit(target.position - me)
	var side := Vector3(-dir.z, 0.0, dir.x)
	var inside := 0
	for enemy in ctx.Enemies:
		var rel := _flat(enemy.position - me)
		var along := rel.dot(dir)
		if along >= 0.0 and along <= float(g.Length) and absf(rel.dot(side)) <= float(g.Width) * 0.5 + 0.5:
			inside += 1
	if not (inside >= 2 or target.distance <= 18.0) or not _willing(bot):
		return false
	return _press(bot, slot, _aim_at(bot, definition, target), _aim_callable(bot, definition, target))


## While her corridor stands and she has gates ahead, she runs down its centre line (each gate refunds a tail).
func _tamamo_gates_goal(bot: Bot, goal: Vector3) -> Vector3:
	var me := _flat(bot.c.global_position)
	for e in server.tamamo.corridors():
		if e.Caster != bot.c:
			continue
		var dir: Vector3 = e.Direction
		var rel: Vector3 = me - _flat(e.Origin)
		var along := rel.dot(dir)
		if along > float(e.Length) - 1.0 or along < -3.0:
			continue
		var side := Vector3(-dir.z, 0.0, dir.x)
		var lateral := rel.dot(side)
		return _unit(dir - side * clampf(lateral * 0.35, -1.0, 1.0) + goal * 0.15, dir)
	return goal


# ------------------------------------------------------------------ thinking and moving

## The enemy the bot fights: melee take the nearest (preferring the soft and the squishy), ranged and
## healers the most hurt in reach, then the nearest; teammates' targets are focused. With cohesion, an
## enemy on the bot's healer is peeled off it, a rogue diver keeps to its dive target, and a hurt bot
## prefers enemies near its own team. Melee and ranged go for the centre orb (`orb`, while it is up) when
## it is clearly nearer than any enemy.
func _choose_target(bot: Bot, enemies: Array, orb: Seen = null, ctx: Dictionary = {}) -> Seen:
	var focused := {}
	for other in _bots.values():
		if other != bot and other.team == bot.team and is_instance_valid(other.target):
			focused[other.target.cid] = int(focused.get(other.target.cid, 0)) + 1
	var best: Seen = null
	var best_score := INF
	var shooter := los_checks_enabled and _shooter(bot)
	for enemy in enemies:
		var score: float = enemy.distance + enemy.health * (8.0 if bot.lane == "Melee" else 22.0)
		score -= int(focused.get(enemy.c.cid, 0)) * 9.0
		if enemy.c.get_attr("Summon", false) == true: # an enemy's summon (Skadi's owl): worth breaking when it is close
			score += 10.0 if enemy.distance > 10.0 else 3.0
		if not enemy.melee:
			score -= 3.0
		for status in DISABLED:
			if _has(enemy.c, status):
				score -= 4.0
				break
		# stick to the current target unless something is clearly better
		if bot.target == enemy.c:
			score -= 6.0
		# shooters prefer an enemy they can actually hit
		if shooter and not _line_clear(bot.c.global_position, enemy.position, 0.5):
			score += 25.0
		if cohesion_enabled:
			score += _cohesion_target_bias(bot, enemy, ctx)
		if score < best_score:
			best = enemy
			best_score = score
	if orb != null and bot.lane != "Healer":
		var orb_score: float = orb.distance + 14.0 - int(focused.get(orb.c.cid, 0)) * 6.0 - (6.0 if bot.target == orb.c else 0.0)
		# (port addition) a lull in the fight: no enemy within 18 studs; or the orb nearly broken: contest it
		var nearest_enemy: float = enemies[0].distance if not enemies.is_empty() else INF
		if nearest_enemy > 18.0:
			orb_score -= 12.0
		if orb.health < 0.4:
			orb_score -= 10.0
		if orb_score < best_score:
			best = orb
	return best


## Cohesion's adjustments to an enemy's target score (lower is preferred).
func _cohesion_target_bias(bot: Bot, enemy: Seen, ctx: Dictionary) -> float:
	var settings: Dictionary = Config.BOTS.Cohesion
	var bias := 0.0
	var healer: Seen = ctx.get("Healer")
	# peel: an enemy on our healer
	if bot.lane != "Healer" and healer != null and _flat(enemy.position - healer.position).length() <= float(settings.HealerPeelRadius):
		bias -= 14.0
	# a rogue dive keeps to its target
	if bot.rogue_until > Sched.clock() and enemy.c == bot.rogue_target:
		bias -= 30.0
	# hurt: don't chase the far ones, fight what comes to the team
	var anchor = ctx.get("Anchor")
	if bot.lane != "Healer" and anchor != null and float(ctx.get("Health", 1.0)) < float(settings.LowHealth):
		bias += maxf(_flat(enemy.position - anchor).length() - 15.0, 0.0) * 0.8
	return bias


func _decide(bot: Bot, ctx: Dictionary) -> void:
	var c := bot.c
	if _has(c, "Casting") or _has(c, "Dashing") or bot.casting != null or bot.beat_press != null:
		return
	for status in LOCKED:
		if _has(c, status):
			return
	var burrowed := _has(c, "Burrowed")
	var silenced := _has(c, "Silenced")
	if bot.champion_id == "Oren" and not silenced and _oren_recast(bot, ctx):
		return
	if server.khepri.rolling(c):
		_steer_roll(bot, ctx)
		return
	var order := []
	for slot in CombatTypes.SLOTS:
		var plan = bot.playbook.get(slot)
		if plan != null:
			order.append({"Slot": slot, "Plan": plan, "Priority": int(plan.get("Priority", PRIORITY.get(plan.Use, 20)))})
	order.sort_custom(func(a, b): return a.Priority < b.Priority)
	for entry in order:
		var slot: String = entry.Slot
		var holding: bool = server.abilities.bot_holding(c, slot)
		var allowed: bool = (not burrowed or holding) and (not silenced or slot == "Primary" or holding)
		if allowed and (holding or _ready_slot(bot, slot)):
			var definition := _definition_of(bot, slot)
			var plan: Dictionary = entry.Plan
			if not definition.is_empty() and _intent(plan.Use, bot, slot, plan, definition, ctx):
				return


## The preferred fighting distance from the target, by lane.
func _preferred_range(bot: Bot) -> float:
	var primary = bot.playbook.get("Primary", {})
	if bot.lane == "Melee":
		return maxf(float(primary.get("Range", 5.0)) - 1.5, 2.5)
	elif bot.lane == "Healer":
		return 20.0
	return float(primary.get("Range", 30.0)) * 0.55


## Where the bot wants to go this Think, as a planar direction (zero to hold still).
func _steer(bot: Bot, ctx: Dictionary) -> Vector3:
	var me := bot.c.global_position
	var target: Seen = ctx.Target
	var enemies: Array = ctx.Enemies
	var goal := Vector3.ZERO
	if bot.lane == "Healer":
		# behind the most hurt ally, or else behind the one nearest the enemy (the frontline)
		var anchor = null
		var lowest := 0.95
		for ally in ctx.Allies:
			if ally.health < lowest:
				lowest = ally.health
				anchor = ally.position
		if anchor == null:
			var front := INF
			for ally in ctx.Allies:
				for enemy in enemies:
					var gap: float = _flat(ally.position - enemy.position).length()
					if gap < front:
						front = gap
						anchor = ally.position
		if anchor != null:
			var away := _unit(anchor - enemies[0].position) if not enemies.is_empty() else Vector3.ZERO
			var spot: Vector3 = anchor + away * (6.0 if bot.champion_id == "Lyra" else 9.0) # Lyra: inside her Chorus
			if _flat(spot - me).length() > 3.0:
				goal = _unit(spot - me)
		elif target != null and target.distance > _preferred_range(bot):
			goal = _unit(target.position - me)
		if not enemies.is_empty() and enemies[0].distance < 11.0:
			goal = _unit(goal * 0.5 + _unit(me - enemies[0].position) * 1.5)
	elif target != null:
		var range_ := _preferred_range(bot)
		var toward := _unit(target.position - me)
		if bot.lane == "Melee":
			# hurt and with a healer about: fall back to them for a moment
			if ctx.Health < 0.25 and ctx.Healer != null and target.health > 0.4:
				goal = _unit(ctx.Healer.position - me)
			elif target.distance > range_:
				goal = toward
		else:
			if target.distance > range_ + 4.0:
				goal = toward
			elif target.distance < range_ - 4.0:
				goal = -toward
			# kite melee that close in
			for enemy in enemies:
				if enemy.melee and enemy.distance < 10.0:
					goal = _unit(goal + _unit(me - enemy.position) * 2.0)
					break
		# strafe round the target while fighting
		if target.distance < 40.0:
			if Sched.clock() >= bot.strafe_until:
				bot.strafe_sign = -1.0 if rng.randf() < 0.5 else 1.0
				bot.strafe_until = Sched.clock() + 0.5 + rng.randf() * 1.1
			var side := Vector3(-toward.z, 0.0, toward.x) * bot.strafe_sign
			goal = goal + side * float(bot.difficulty.Juke) * (0.4 if bot.lane == "Melee" else 0.8)
	else:
		# nobody in sight: drift toward the middle of the arena
		var centre: Vector3 = Config.ARENA.Center
		if _flat(centre - me).length() > 10.0:
			goal = _unit(centre - me)
	if los_checks_enabled:
		goal = _seek_sight(bot, ctx, goal)
	if cohesion_enabled:
		goal = _cohere(bot, ctx, goal)
	if bot.champion_id == "Tamamo":
		goal = _tamamo_gates_goal(bot, goal)
	# keep inside the storm's safe circle (where it will be in a moment)
	var storm: Dictionary = server.arena_events.storm
	if not storm.is_empty() and ArenaStorm.phase(storm, Net.now() + 6.0) != "Waiting":
		var radius := ArenaStorm.radius_at(storm, Net.now() + 1.5)
		var from_centre := _flat(me - ArenaStorm.centre(storm))
		if from_centre.length() > radius:
			goal = _unit(-from_centre) # outside: straight back in
		elif from_centre.length() > radius - 3.0:
			goal = _unit(goal * 0.3 - _unit(from_centre) * 2.0)
	return goal.normalized() if goal.length() > 0.05 else Vector3.ZERO


## A shooter whose target (in reach) is walled off strafes to a side, closing in a little, until it has a
## clear shot: the side with sight from a step that way, else the one it was already taking (kept for a
## moment so it does not dither). _avoid then steers that round the cover.
func _seek_sight(bot: Bot, ctx: Dictionary, goal: Vector3) -> Vector3:
	var target: Seen = ctx.Target
	if target == null or not _shooter(bot):
		return goal
	var reach := float(bot.playbook.get("Primary", {}).get("Range", 30.0)) + 6.0
	var me := bot.c.global_position
	if target.distance > reach or _line_clear(me, target.position, 0.5):
		bot.los_until = 0.0
		return goal
	var toward := _unit(target.position - me)
	var side := Vector3(-toward.z, 0.0, toward.x)
	var now := Sched.clock()
	if now >= bot.los_until or bot.los_side == 0.0:
		var right := _line_clear(me + side * 5.0, target.position, 0.5)
		var left := _line_clear(me - side * 5.0, target.position, 0.5)
		if right != left:
			bot.los_side = 1.0 if right else -1.0
		elif bot.los_side == 0.0:
			bot.los_side = bot.strafe_sign
		bot.los_until = now + 1.2
	var weight := 0.6 if bot.lane == "Healer" else 0.25 # a healer keeps most of its own positioning
	return goal * weight + side * bot.los_side * 1.2 + toward * 0.5


# ------------------------------------------------------------------ cohesion

## Where the bot keeps to: melee and ranged their healer (support), else (and the healer) the allies'
## centroid. Null with no allies.
func _anchor(bot: Bot, ctx: Dictionary):
	var allies: Array = ctx.Allies
	if allies.is_empty():
		return null
	if bot.lane != "Healer" and ctx.Healer != null:
		return _flat(ctx.Healer.position)
	var centroid := Vector3.ZERO
	for ally in allies:
		centroid += _flat(ally.position)
	return centroid / allies.size()


## Going rogue: every RogueCheck a healthy melee or ranged bot with allies may roll its Rogue chance; then
## for RogueDuration it dives (melee: onto the softest of the enemy backline) or flanks (ranged), ignoring
## its leash, until the time is up, its dive target falls or it drops below RogueAbortHealth. At most once
## per RogueCooldown.
func _update_rogue(bot: Bot, ctx: Dictionary) -> void:
	var settings: Dictionary = Config.BOTS.Cohesion
	var now := Sched.clock()
	if bot.rogue_until > now:
		var target_gone: bool = not is_instance_valid(bot.rogue_target) or not bot.rogue_target.alive
		if ctx.Health < float(settings.RogueAbortHealth) or target_gone:
			bot.rogue_until = 0.0
		return
	if bot.lane == "Healer" or ctx.Anchor == null or ctx.Enemies.is_empty() or now < bot.next_rogue_roll:
		return
	bot.next_rogue_roll = now + float(settings.RogueCheck)
	if now < bot.rogue_ready_at or ctx.Health < float(settings.RogueMinHealth):
		return
	if rng.randf() >= float(bot.difficulty.get("Rogue", 0.0)):
		return
	var duration: Array = settings.RogueDuration
	bot.rogue_until = now + rng.randf_range(float(duration[0]), float(duration[1]))
	bot.rogue_ready_at = bot.rogue_until + float(settings.RogueCooldown)
	bot.rogue_side = -1.0 if rng.randf() < 0.5 else 1.0
	bot.rogues += 1
	# the dive target: the softest of their backline (a healer first), else the nearest
	var pick: Seen = ctx.Enemies[0]
	var best := INF
	for enemy in ctx.Enemies:
		if not enemy.melee:
			var score: float = enemy.health * 30.0 + enemy.distance * 0.3 - (10.0 if enemy.lane == "Healer" else 0.0)
			if score < best:
				best = score
				pick = enemy
	bot.rogue_target = pick.c


## Team cohesion on the steering goal: a rogue bot dives or flanks; otherwise the bot regroups when
## outnumbered nearby or hurt among enemies, and is pulled back toward its anchor past its leash.
func _cohere(bot: Bot, ctx: Dictionary, goal: Vector3) -> Vector3:
	var anchor = ctx.Anchor
	if anchor == null:
		return goal
	var settings: Dictionary = Config.BOTS.Cohesion
	var me := _flat(bot.c.global_position)
	var to_anchor: Vector3 = anchor - me
	var distance := to_anchor.length()
	var discipline: float = float(bot.difficulty.get("Discipline", 1.0))
	var target: Seen = ctx.Target
	var hostile: bool = target != null and target.c.get_attr("Objective", false) != true
	if bot.rogue_until > Sched.clock():
		if bot.lane == "Ranged" and hostile:
			# flank: swing round to the side of the target, at range, off the team's line
			var line := _unit(target.position - anchor)
			var side := Vector3(-line.z, 0.0, line.x) * bot.rogue_side
			var spot: Vector3 = target.position + (side * 0.8 - line * 0.3).normalized() * _preferred_range(bot)
			return _unit(spot - me) * 1.5 + goal * 0.3
		return goal # a melee dive: straight at its target, no leash
	if bot.lane == "Healer":
		var healer_leash: float = float(settings.Leash.Healer)
		if distance > healer_leash:
			goal += _unit(to_anchor) * clampf((distance - healer_leash) / 8.0, 0.0, 1.5) * discipline
		return goal
	var allies: Array = ctx.Allies
	var near_enemies := _count_near(ctx.Enemies, me, float(settings.LocalRadius))
	var near_allies := _count_near(allies, me, float(settings.LocalRadius)) + 1
	var hurt: bool = ctx.Health < float(settings.LowHealth) and near_enemies >= 2
	if (near_enemies > near_allies or hurt) and distance > float(settings.RegroupDistance):
		# regroup: back to support, still sidestepping a little
		return _unit(to_anchor) * 2.0 + goal * (1.0 - discipline) * 0.6
	var leash: float = float(settings.Leash.get(bot.lane, 16.0))
	if ctx.Enemies.size() > allies.size() + 1:
		leash *= float(settings.OutnumberedLeash)
	var hard: float = float(settings.HardLeash)
	if bot.lane == "Melee" and hostile and target.distance <= _preferred_range(bot) + 3.0 and ctx.Health >= float(settings.LowHealth):
		leash = maxf(leash, hard * 0.85) # in contact: let it fight
	if distance > leash:
		var pull := clampf((distance - leash) / maxf(hard - leash, 1.0), 0.0, 1.0)
		goal += _unit(to_anchor) * (0.4 + 2.2 * pull) * discipline
	return goal


## Steps out of an incoming projectile or a warned area the bot noticed (each one rolled once).
func _dodge(bot: Bot):
	var me := bot.c.global_position
	var now := Sched.clock()
	if bot.dodge_until > now:
		return bot.dodge_direction
	var shot: Array = _incoming(bot, 0.7)
	if shot[0] != null and shot[1] > 0.08:
		var p: Dictionary = shot[0]
		var key := "P%d" % p.Id
		if not bot.rolled.has(key):
			bot.rolled[key] = rng.randf() < bot.difficulty.Dodge
		if bot.rolled[key]:
			var across := Vector3(-p.Direction.z, 0.0, p.Direction.x)
			var side: float = _flat(me - p.Position).dot(across)
			bot.dodge_direction = across if side >= 0.0 else -across
			bot.dodge_until = now + 0.3
			return bot.dodge_direction
	var lane_step = _lane_dodge(bot, me, now)
	if lane_step != null:
		return lane_step
	for danger in server.bot_intel.dangers():
		if danger.TeamId != bot.team:
			var offset := _flat(me - danger.Position)
			if offset.length() < danger.Radius + _hitbox() + 0.5:
				var key := "D%d" % danger.Id
				if not bot.rolled.has(key):
					# areas are drawn on the floor: easier to see than a fast shot
					bot.rolled[key] = rng.randf() < minf(bot.difficulty.Dodge + 0.3, 1.0)
				if bot.rolled[key]:
					bot.dodge_direction = _unit(offset, bot.facing)
					bot.dodge_until = now + 0.15
					return bot.dodge_direction
	return null


## Side-steps out of the lane of a hostile skillshot winding up at the bot (BotIntel.lanes: the lane runs from
## the caster along its live facing; players read the wind-up from its cast indicator), once it has been up for
## the bot's Reaction time.
## Each lane is rolled once against Difficulty.LaneDodge (0 on Easy: those bots only dodge the shot itself).
func _lane_dodge(bot: Bot, me: Vector3, now: float):
	var chance := float(bot.difficulty.get("LaneDodge", 0.0))
	if chance <= 0.0:
		return null
	for lane in server.bot_intel.lanes():
		var caster: Combatant = lane.Caster
		if lane.TeamId == bot.team or caster == bot.c or now - float(lane.StartedAt) < float(bot.difficulty.Reaction):
			continue
		var dir := _unit(caster.facing())
		var offset := _flat(me - caster.global_position)
		var along := offset.dot(dir)
		if along < 0.0 or along > float(lane.Length) + 1.0:
			continue
		var across := Vector3(-dir.z, 0.0, dir.x)
		var side := offset.dot(across)
		if absf(side) > float(lane.HalfWidth) + _hitbox() + 0.4:
			continue
		var key := "L%d" % lane.Id
		if not bot.rolled.has(key):
			bot.rolled[key] = rng.randf() < chance
			if bot.rolled[key]:
				bot.lane_dodges += 1
		if bot.rolled[key]:
			var away := 1.0 if side > 0.05 else (-1.0 if side < -0.05 else bot.strafe_sign)
			bot.dodge_direction = across * away
			bot.dodge_until = now + 0.22
			return bot.dodge_direction
	return null


## Turns a wanted direction aside from walls and back inside the arena.
func _avoid(bot: Bot, direction: Vector3) -> Vector3:
	if direction.length() < 0.05:
		return direction
	var me := bot.c.global_position
	# a sweep as wide as a body (a thin ray slips past corners the body then catches on)
	var clear := func(d: Vector3) -> bool:
		var reached := ArenaQuery.resolve_sweep(me, d, 5.0, Config.COMBAT.CharacterRadius + 0.3)
		return _flat(reached - me).length() >= 4.5 and Geo.inside_region(me + d * 5.0, Config.ARENA)
	if clear.call(direction):
		return direction
	for turn in [40.0, -40.0, 80.0, -80.0, 125.0, -125.0]:
		var d := _rotate_y(direction, turn * bot.strafe_sign)
		if clear.call(d):
			return d
	return _unit(Config.ARENA.Center - me)


func _think(bot: Bot) -> void:
	var seen: Array = _perceive(bot)
	var ctx := {
		"Enemies": seen[0], "Allies": seen[1], "Health": _health_of(bot.c), "Target": null, "Healer": null,
		"Orb": seen[2], "Anchor": null,
	}
	for ally in seen[1]:
		if ally.lane == "Healer":
			ctx.Healer = ally
	if cohesion_enabled:
		ctx.Anchor = _anchor(bot, ctx)
		_update_rogue(bot, ctx)
	var target := _choose_target(bot, seen[0], seen[2], ctx)
	ctx.Target = target
	bot.target = target.c if target != null else null
	_decide(bot, ctx)
	bot.wanted = _steer(bot, ctx)
	if target != null and bot.casting == null and not _has(bot.c, "Dashing"):
		_face(bot, target.position)


func _step(bot: Bot, dt: float) -> void:
	var c := bot.c
	if not c.alive:
		c.move_velocity = Vector3.ZERO
		return
	var now := Sched.clock()
	# late aim: release the cast in progress as it ends, re-aimed then (a dash then runs on the server)
	var casting = bot.casting
	if casting != null and now >= casting.ReleaseAt:
		bot.casting = null
		var aim: Vector3 = casting.Reaim.call()
		var released := true
		if los_checks_enabled and not _shot_clear(bot, casting.Definition, aim):
			# the target slipped behind cover during the wind-up: cancel it (cooldown refunded), as a player would
			server.abilities.on_cancel(-c.cid, c)
			released = _has(c, "Casting") # not cancellable: it goes anyway
		if released:
			_face(bot, aim)
			_count_shot(bot, casting.Definition, aim)
			server.abilities.bot_release(c, casting.Slot, aim)
	elif casting != null and is_instance_valid(bot.target) and bot.target.alive:
		# keep turning with the target through the wind-up (a channel's shots follow the facing)
		_face(bot, bot.target.global_position)
	if now >= bot.next_think:
		bot.next_think = now + float(bot.difficulty.Think) * (0.8 + 0.4 * rng.randf())
		_think(bot)
	if bot.ray_target != null:
		_keep_ray(bot)
	if bot.beat_press != null and Net.now() >= float(bot.beat_press.At):
		_beat_release(bot)
	var direction = _dodge(bot)
	if direction == null:
		direction = bot.wanted
	direction = _avoid(bot, direction)
	var speed: float = maxf(c.get_attr("MoveSpeed", 0.0), 0.0)
	# a dash's startup and recovery hold the body still (the server drives the dash itself)
	if _has(c, "Dashing"):
		speed = 0.0
	c.move_velocity = direction * speed
	_track_stuck(bot, dt)
	# forget old dodge rolls now and then
	if now >= bot.forget_at:
		bot.forget_at = now + 3.0
		bot.rolled.clear()


## Test instrumentation: time spent walking into geometry without getting anywhere.
func _track_stuck(bot: Bot, dt: float) -> void:
	var c := bot.c
	var wanted := c.move_velocity.length()
	var free: bool = Sched.clock() >= c.forced_until and not c.dash_active
	if free and wanted > 2.0 and c.get_real_velocity().length() < wanted * 0.25:
		bot.stuck_time += dt
		bot.stuck_total += dt
		bot.max_stuck = maxf(bot.max_stuck, bot.stuck_time)
	else:
		bot.stuck_time = 0.0


# ------------------------------------------------------------------ lifecycle

## A champion for `lane`, avoiding `taken` (champion ids already on the bot's team) when it can.
func pick_champion(lane: String, taken: Dictionary = {}) -> String:
	var pool: Array = Config.BOTS.Lanes.get(lane, Config.BOTS.Lanes.Melee)
	var free := pool.filter(func(id): return not taken.has(id))
	var from: Array = free if not free.is_empty() else pool
	return from[rng.randi_range(0, from.size() - 1)]


## Spawns a bot playing `champion_id` for `team` at `position` facing `facing`, at `difficulty`
## (Config.BOTS.Difficulties key). Returns its combatant; despawning it (remove) ends the bot.
func spawn(bot_name: String, team: String, champion_id: String, difficulty: String, position: Vector3, facing: Vector3) -> Combatant:
	var champion := Defs.champion(champion_id)
	assert(not champion.is_empty() and champion.get("Playable", true), "unknown champion " + champion_id)
	var c: Combatant = server.spawn_combatant({
		"Name": bot_name, "TeamId": team, "ChampionId": champion_id, "Peer": 0, "Position": position, "Facing": facing,
	})
	server.combat.register(c, team, champion_id, champion.MaxHealth, true)
	server.state.set_base_move_speed(c, champion.MoveSpeed)
	server.cooldowns.reset_all(c, 0)
	c.set_attr("IsBot", true)
	var difficulty_name := difficulty if Config.BOTS.Difficulties.has(difficulty) else str(Config.BOTS.DefaultDifficulty)
	var bot := Bot.new()
	bot.c = c
	bot.team = team
	bot.champion_id = champion_id
	bot.champion = champion
	bot.lane = str(champion.get("Lane", "Melee"))
	bot.playbook = PLAYBOOKS.get(champion_id, PLAYBOOKS.Bront)
	bot.difficulty = Config.BOTS.Difficulties[difficulty_name]
	bot.difficulty_name = difficulty_name
	bot.facing = Geo.flat_unit(facing)
	bot.next_think = Sched.clock() + 0.3 + rng.randf() * 0.3
	bot.forget_at = Sched.clock() + 3.0
	_bots[c.cid] = bot
	return c


## Stops driving a bot (before it is despawned).
func remove(c: Combatant) -> void:
	if c == null:
		return
	_bots.erase(c.cid)
	server.abilities.forget_bot(c)


func is_bot(c: Combatant) -> bool:
	return c != null and _bots.has(c.cid)


## What a bot is doing (debug / tests): its champion, lane, target, health, casts and rejections.
func describe(c: Combatant) -> Dictionary:
	var bot: Bot = _bots.get(c.cid)
	if bot == null:
		return {}
	return {
		"Name": c.display_name, "Team": bot.team, "Champion": bot.champion_id, "Lane": bot.lane, "Difficulty": bot.difficulty_name,
		"Target": bot.target.display_name if is_instance_valid(bot.target) else "", "Health": _health_of(c),
		"Casting": bot.casting.Slot if bot.casting != null else "", "Wanted": bot.wanted, "Position": c.global_position,
		"Uses": bot.uses.duplicate(), "Rejects": bot.rejects.duplicate(),
		"MaxStuck": bot.max_stuck, "StuckTotal": bot.stuck_total, "Alive": c.alive,
		"Rogues": bot.rogues, "Rogue": bot.rogue_until > Sched.clock(), "OrbHits": bot.orb_presses,
		"Shots": bot.shots, "BlindShots": bot.blind_shots, "WallStops": int(server.projectiles.wall_stops.get(c.cid, 0)),
		"LaneDodges": bot.lane_dodges,
	}


func bot_list() -> Array:
	var list := []
	for bot in _bots.values():
		list.append(bot.c)
	return list


func tick(dt: float) -> void:
	for cid in _bots.keys():
		var bot: Bot = _bots.get(cid)
		if bot == null:
			continue
		if not is_instance_valid(bot.c) or bot.c.removed:
			_bots.erase(cid)
			continue
		_step(bot, dt)
