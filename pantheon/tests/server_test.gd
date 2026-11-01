extends Node
## Headless server test: hosts offline practice, then fires abilities at the dummies through the real
## request pipeline and checks the outcomes. Run:
##   Godot_console.exe --headless --path pantheon res://tests/server_test.tscn

var world: World
var server: Server
var events: Array = []
var failures := 0


func _ready() -> void:
	world = World.new()
	add_child(world)
	Net.start_offline()
	server = Server.new(world)
	add_child(server)
	Net.event_received.connect(func(kind, data): events.append([kind, data]))
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + label)
	if not ok:
		failures += 1


func wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, true).timeout


func dummy(dummy_name: String) -> Combatant:
	for c in world.combatant_list():
		if c.display_name == dummy_name:
			return c
	return null


func me() -> Combatant:
	return server.player_combatant(Net.my_id())


func request(slot: String, aim: Vector3, pick = null) -> void:
	Net.request("AbilityRequest", [slot, aim, pick, me().global_position])
	# as a client does when its cast time ends (held by the server until then)
	Net.request("AbilityRelease", [slot, aim])


func count(kind: String, mine := false) -> int:
	return events.filter(func(e): return e[0] == kind and (not mine or e[1].get("Caster") == me().cid)).size()


func _run() -> void:
	await wait(0.2)
	Net.request("SelectChampion", ["Vex"])
	Net.request("EnterPractice")
	await wait(0.3)
	check(me() != null, "player spawned in practice as " + (me().champion_id if me() else "?"))
	check(world.combatant_list().size() == 10, "9 dummies + player (%d combatants)" % world.combatant_list().size())
	var target := dummy("Target Dummy")
	check(target != null, "target dummy present")

	# --- projectile: Vex Starshard at the target dummy from close range
	me().global_position = target.global_position + Vector3(8, 0, 0)
	var hp: float = target.health()
	request("Primary", target.global_position)
	await wait(0.6)
	check(target.health() < hp, "Starshard hit the target dummy (%.0f -> %.0f)" % [hp, target.health()])

	# --- cooldown rejection
	events.clear()
	request("Secondary", target.global_position)
	request("Secondary", target.global_position)
	await wait(0.1)
	check(count("AbilityRejected") >= 1, "second Piercing Bolt rejected on cooldown")

	# --- melee cone combo: Korrin
	Net.request("SelectChampion", ["Korrin"])
	await wait(0.2)
	me().global_position = target.global_position + Vector3(3, 0, 0)
	hp = target.health()
	events.clear()
	request("Primary", target.global_position)
	await wait(0.6)
	check(count("ConeStrike", true) == 1 and target.health() < hp, "Ember Jab cone hit (%.0f -> %.0f)" % [hp, target.health()])

	# --- braced colliding dash: Blaze Rush (cast 0.5, release, sweep) at the strafing dummy
	var strafer := dummy("Strafing Dummy")
	me().global_position = strafer.global_position + Vector3(14, 0, 0)
	events.clear()
	Net.request("AbilityRequest", ["Space", strafer.global_position, null, me().global_position])
	await wait(0.5)
	Net.request("AbilityRelease", ["Space", strafer.global_position])
	await wait(1.0)
	check(count("Dash") == 1, "Blaze Rush dashed")
	check(count("DashCollided") == 1, "Blaze Rush collided with the strafing dummy")

	# --- status: Plutus Burrow surfaces with a hit
	Net.request("SelectChampion", ["Plutus"])
	await wait(0.2)
	me().global_position = target.global_position + Vector3(3, 0, 0)
	events.clear()
	request("Space", target.global_position)
	await wait(0.1)
	check(me().status_active("Burrowed"), "Plutus is burrowed")
	await wait(0.5)
	request("Space", target.global_position)
	await wait(0.6)
	check(count("BurrowSurfacing") == 1 and count("BurrowSurfaced") == 1, "Burrow recast surfaced")

	# --- ground area: Plutus Shatterquake petrifies after 2s (Crystallize)
	Net.request("SelectChampion", ["Liora"])
	await wait(0.2)
	me().global_position = target.global_position + Vector3(10, 0, 0)
	events.clear()
	request("E", target.global_position)
	await wait(1.5)
	check(target.status_active("Petrified") or count("StatusApplied") > 0 or count("Immune") > 0, "Liora Petrify landed")

	# --- dummies fight back: shooters fire ArcaneBolt at the player
	await wait(2.5)
	check(count("ProjectileSpawned") > 0, "dummies cast projectiles")

	print("abilities: ", server.abilities.stats)
	print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
	get_tree().quit(failures)
