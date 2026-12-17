extends Node
## bot_test instrumentation: how often the AI healers' heals land on the ally they meant. BotService tells it
## each heal cast and who it was meant for (heal_listeners); the server's events say who it reached:
##   Mending Flask  SplashLanded Targets (the one ally nearest the splash), and how far the splash centre
##                  landed from the intended ally;
##   Tide Orb       ProjectileEnded Target / Reason (the intended ally, another ally, an enemy in the lane, or
##                  nobody: a wall or out of range), and the shot's closest pass by the intended ally;
##   Morning Bloom  BloomBloomed Targets (did the intended ally stay inside the 1.55 s wait), and how far
##                  they stood from the bud when it bloomed;
##   Undertow       ConeStrike Healed (a poke: allies healed on the way are a bonus);
##   Ray of Dawn    BeamTick Mode Heal amounts against the nominal (overheal).
## Overheal: the part of each landed heal the target was already full for.

const NOMINAL := {"MendingFlask": 25.0, "TideOrb": 10.0, "MorningBloom": 22.0}

var server
var _pending: Dictionary = {} # "cid:ability" -> [{Intended, Health, At}]
var _orbs: Dictionary = {} # projectile id -> {Intent, Closest}
var _buds: Dictionary = {} # bloom id -> intent
var _thrown: Dictionary = {} # caster cid -> [bloom id, physics frame]: a bud thrown before its intent was told (no wind-up)
var _last_heal: Dictionary = {} # "source:target" -> [amount, physics frame]
var run: Dictionary = {}
var total: Dictionary = {}


func _init(owner_server) -> void:
	server = owner_server
	run = _fresh()
	total = _fresh()


func start() -> void:
	server.bots.heal_listeners.append(_on_intent)
	Net.event_received.connect(_on_event)


static func _fresh() -> Dictionary:
	var d := {}
	for id in ["MendingFlask", "TideOrb", "MorningBloom"]:
		d[id] = {"Casts": 0, "Landed": 0, "Other": 0, "SelfOnly": 0, "Nobody": 0, "Enemy": 0, "Lost": 0,
			"SelfAim": 0, "MissSum": 0.0, "MissN": 0, "Nominal": 0.0, "Healed": 0.0, "AttackCasts": 0, "AttackAlly": 0}
	d["Undertow"] = {"Casts": 0, "Healing": 0, "AlliesHealed": 0}
	d["OstraRay"] = {"HealTicks": 0, "BurnTicks": 0, "Nominal": 0.0, "Healed": 0.0}
	return d


func begin_run() -> void:
	run = _fresh()
	_pending.clear()
	_orbs.clear()
	_buds.clear()
	_thrown.clear()


func _on_intent(caster, ability_id: String, intended, health: float) -> void:
	if not NOMINAL.has(ability_id) or not is_instance_valid(caster):
		return
	var intent := {"Caster": caster, "Ability": ability_id, "Intended": intended, "Health": health, "At": Sched.clock()}
	var thrown = _thrown.get(caster.cid)
	if ability_id == "MorningBloom" and thrown != null and int(thrown[1]) == Engine.get_physics_frames():
		_thrown.erase(caster.cid)
		_buds[int(thrown[0])] = intent
		return
	var key := "%d:%s" % [caster.cid, ability_id]
	if not _pending.has(key):
		_pending[key] = []
	_pending[key].append(intent)


## The oldest cast still waiting for its outcome (casts that never went out, e.g. cancelled, are dropped).
func _pop(caster_cid: int, ability_id: String):
	var list: Array = _pending.get("%d:%s" % [caster_cid, ability_id], [])
	while not list.is_empty():
		var intent: Dictionary = list.pop_front()
		if Sched.clock() - float(intent.At) < 2.0:
			return intent
		_count(intent, "Lost")
	return null


func _count(intent: Dictionary, outcome: String, miss := -1.0, healed := 0.0) -> void:
	for d in [run, total]:
		var s: Dictionary = d[intent.Ability]
		if intent.Intended == null:
			s.AttackCasts += 1
			if outcome == "Other":
				s.AttackAlly += 1
			continue
		s.Casts += 1
		s[outcome] += 1
		if intent.Intended == intent.Caster:
			s.SelfAim += 1
		if miss >= 0.0:
			s.MissSum += miss
			s.MissN += 1
		if outcome == "Landed":
			s.Nominal += NOMINAL[intent.Ability]
			s.Healed += healed


func _healed_now(source_cid: int, target_cid: int) -> float:
	var entry = _last_heal.get("%d:%d" % [source_cid, target_cid])
	if entry == null or int(entry[1]) != Engine.get_physics_frames():
		return 0.0
	return float(entry[0])


func _distance_to(intended, point: Vector3) -> float:
	if not is_instance_valid(intended):
		return -1.0
	return Geo.flat(intended.global_position - point).length()


func _on_event(kind: String, data: Dictionary) -> void:
	match kind:
		"Heal":
			_last_heal["%d:%d" % [int(data.Source), int(data.Target)]] = [float(data.Amount), Engine.get_physics_frames()]
		"SplashLanded":
			if str(data.AbilityId) != "MendingFlask":
				return
			var intent = _pop(int(data.Caster), "MendingFlask")
			if intent == null:
				return
			var targets: Array = data.Targets
			_classify(intent, targets, _distance_to(intent.Intended, data.Position))
		"ProjectileSpawned":
			if str(data.AbilityId) != "TideOrb":
				return
			var intent = _pop(int(data.Owner), "TideOrb")
			if intent != null:
				_orbs[int(data.Id)] = {"Intent": intent, "Closest": INF}
		"ProjectileEnded":
			var orb = _orbs.get(int(data.Id))
			if orb == null:
				return
			_orbs.erase(int(data.Id))
			var intent: Dictionary = orb.Intent
			var target_cid := int(data.get("Target", 0))
			var closest: float = orb.Closest if orb.Closest < INF else -1.0
			if target_cid == 0:
				_count(intent, "Nobody", closest)
				return
			var target: Combatant = server.world.get_combatant(target_cid)
			var ally: bool = target != null and is_instance_valid(intent.Caster) and target.team == intent.Caster.team
			if intent.Intended != null and target_cid == intent.Intended.cid:
				_count(intent, "Landed", 0.0, _healed_now(intent.Caster.cid, target_cid))
			elif ally:
				_count(intent, "Other", closest)
			else:
				_count(intent, "Enemy", closest)
		"BloomThrown":
			# the bud goes out inside the bot's press, before BotService tells the intent (_on_intent binds it)
			_thrown[int(data.Caster)] = [int(data.Id), Engine.get_physics_frames()]
		"BloomBloomed":
			var intent = _buds.get(int(data.Id))
			if intent == null:
				return
			_buds.erase(int(data.Id))
			if intent.Intended == null:
				_count(intent, "Nobody")
				return
			_classify(intent, data.Targets, _distance_to(intent.Intended, data.Position))
		"ConeStrike":
			if str(data.AbilityId) != "Undertow":
				return
			var healed: Array = data.get("Healed", [])
			for d in [run, total]:
				d.Undertow.Casts += 1
				d.Undertow.Healing += 1 if not healed.is_empty() else 0
				d.Undertow.AlliesHealed += healed.size()
		"BeamTick":
			for d in [run, total]:
				if str(data.Mode) == "Heal":
					d.OstraRay.HealTicks += 1
					d.OstraRay.Nominal += 3.0
					d.OstraRay.Healed += float(data.Amount)
				else:
					d.OstraRay.BurnTicks += 1


## An area heal's outcome from the cids it reached.
func _classify(intent: Dictionary, targets: Array, miss: float) -> void:
	var caster: Combatant = intent.Caster
	var intended = intent.Intended
	if intended != null and is_instance_valid(intended) and targets.has(intended.cid):
		_count(intent, "Landed", 0.0, _healed_now(caster.cid, intended.cid) if is_instance_valid(caster) else 0.0)
	elif targets.is_empty():
		_count(intent, "Nobody", miss)
	elif is_instance_valid(caster) and targets.size() == 1 and int(targets[0]) == caster.cid:
		_count(intent, "SelfOnly", miss)
	else:
		_count(intent, "Other", miss)


func _physics_process(_dt: float) -> void:
	if _orbs.is_empty():
		return
	var positions := {}
	for p in server.projectiles.get_active():
		positions[int(p.Id)] = p.Position
	for id in _orbs:
		var orb: Dictionary = _orbs[id]
		var intended = orb.Intent.Intended
		if positions.has(id) and intended != null and is_instance_valid(intended):
			orb.Closest = minf(orb.Closest, Geo.flat(intended.global_position - positions[id]).length())


## One line per ability: casts meant for an ally, how many healed that ally, and where the rest went.
static func lines(d: Dictionary) -> Array:
	var out := []
	for id in ["MendingFlask", "TideOrb", "MorningBloom"]:
		var s: Dictionary = d[id]
		var casts: int = maxi(s.Casts, 1)
		var missed: int = s.Casts - s.Landed
		out.append("%-12s ally casts %4d  landed %4d (%5.1f%%)  MISS %5.1f%% [other ally %d, self only %d, nobody %d, enemy in lane %d, lost %d]  self-aimed %d  mean miss dist %.2f  overheal %4.1f%%  | at enemies %d (healed an ally %d)" % [
			id, s.Casts, s.Landed, 100.0 * s.Landed / casts, 100.0 * missed / casts, s.Other, s.SelfOnly, s.Nobody,
			s.Enemy, s.Lost, s.SelfAim, s.MissSum / maxi(s.MissN, 1), 100.0 * (1.0 - s.Healed / maxf(s.Nominal, 1.0)) if s.Nominal > 0.0 else 0.0,
			s.AttackCasts, s.AttackAlly])
	var u: Dictionary = d.Undertow
	out.append("%-12s casts %4d  healed an ally %4d (%5.1f%%)  allies healed %d" % ["Undertow", u.Casts, u.Healing, 100.0 * u.Healing / maxi(u.Casts, 1), u.AlliesHealed])
	var r: Dictionary = d.OstraRay
	out.append("%-12s heal ticks %5d  burn ticks %5d  healed %6.0f of %6.0f (overheal %4.1f%%)" % ["OstraRay", r.HealTicks, r.BurnTicks, r.Healed, r.Nominal, 100.0 * (1.0 - r.Healed / maxf(r.Nominal, 1.0)) if r.Nominal > 0.0 else 0.0])
	return out
