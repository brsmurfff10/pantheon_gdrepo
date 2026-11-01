extends Node
## Joined-client test: connects to a host on localhost (run main with --host first), enters practice as
## Vex, walks its own body toward the Target Dummy (validated by the server), fires Starshards at it and
## checks the server's events arrive. Run:
##   Godot_console.exe --headless --path pantheon res://tests/net_client_test.tscn

var world: World
var client: Client
var events: Array = []
var failures := 0
var walking_to = null


func _ready() -> void:
	world = World.new()
	add_child(world)
	client = Client.new(world)
	add_child(client)
	Net.event_received.connect(func(kind, data): events.append([kind, data]))
	Net.session_started.connect(_run, CONNECT_ONE_SHOT)
	Net.session_failed.connect(func(reason):
		print("FAIL  connection: ", reason)
		get_tree().quit(1))
	var err := Net.start_join("127.0.0.1")
	print("joining: ", error_string(err))


func check(ok: bool, label: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + label)
	if not ok:
		failures += 1


func wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, true).timeout


func count(kind: String) -> int:
	return events.filter(func(e): return e[0] == kind).size()


func dummy(dummy_name: String) -> Combatant:
	for c in world.combatant_list():
		if c.display_name == dummy_name:
			return c
	return null


func _physics_process(dt: float) -> void:
	var body := client.local_body()
	if walking_to == null or body == null:
		return
	var offset := Geo.flat(walking_to - body.global_position)
	if offset.length() < 1.0:
		walking_to = null
		return
	# walk like the movement controller would (within the speed the server allows)
	body.global_position += offset.normalized() * minf(15.0 * dt, offset.length())


func _run() -> void:
	print("connected as peer ", Net.my_id())
	Net.request("SelectChampion", ["Vex"])
	Net.request("EnterPractice")
	await wait(2.0)
	var me := client.local_body()
	check(me != null and me.simulated, "own body spawned and simulated here")
	check(world.combatant_list().size() >= 10, "sees the dummies and the host (%d combatants)" % world.combatant_list().size())
	check(Net.round_trip > 0.0, "clock synced (round trip %.1f ms)" % (Net.round_trip * 1000.0))
	var target := dummy("Target Dummy")
	check(target != null and target.puppet, "target dummy is a puppet fed by snapshots")
	if me == null or target == null:
		get_tree().quit(1)
		return
	var strafer := dummy("Strafing Dummy")
	var z0 := strafer.global_position.z
	await wait(0.6)
	check(absf(strafer.global_position.z - z0) > 1.0, "strafing dummy moves on this client (%.1f -> %.1f)" % [z0, strafer.global_position.z])
	walking_to = target.global_position + Vector3(10, 0, 0)
	await wait(4.0)
	check(me.global_position.distance_to(walking_to if walking_to != null else me.global_position) < 2.0 or walking_to == null, "walked to the dummy without being snapped back")
	client.aim_override = target.global_position
	var hp := target.health()
	events.clear()
	for i in range(3):
		client.abilities.try_cast("Primary")
		await wait(0.7)
	await wait(0.5)
	check(count("ProjectileSpawned") >= 3, "Starshards spawned (%d)" % count("ProjectileSpawned"))
	check(target.health() < hp, "target damaged on the server, health replicated (%.0f -> %.0f)" % [hp, target.health()])
	check(count("AbilityRejected") == 0, "no rejections (%d)" % count("AbilityRejected"))
	print("RESULT: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
	get_tree().quit(failures)
