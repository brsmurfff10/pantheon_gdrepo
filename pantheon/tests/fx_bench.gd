extends Node
## VFX bench: offline practice as one champion, standing beside a dummy, casting a scripted sequence and
## saving screenshots at chosen moments. Windowed (not headless), so effects render:
##   Godot_console.exe --path pantheon res://tests/fx_bench.tscn -- --champion=Vex
##       --cast=Primary@0.5,Secondary@2.0,R@3.5 --shots=0.62,0.75,2.1,4.2 --out=C:/tmp/vex [--zoom=0.5]
##       [--target=Target Dummy] [--offset=10,0] [--slow=0.25]
## Times are seconds after the bench starts casting. --offset puts the player that far from the target
## (x, z studs). --zoom scales the camera's follow offset (0.5 = twice as close). --slow sets
## Engine.time_scale for slow-motion inspection.
## Helpers (champions that heal or channel):
##   --ally=x/z            moves the first "Ally Dummy" to the target + (x, z) (the default target stays the enemy)
##   --cast=Slot@t:ally    aims that cast at the ally dummy (":me" at yourself, ":x/z" at target + offset)
##   --hold=Slot@t0-t1[:ally],...  keeps pressing the slot every frame between t0 and t1 (held primaries, channels)
##   --hit=ally@t:amount,...  deals `amount` to the ally (or "target") at t, from the target dummy

var world: World
var server: Server
var client: Client
var options: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		options[parts[0]] = parts[1] if parts.size() > 1 else ""
	world = World.new()
	add_child(world)
	client = Client.new(world)
	add_child(client)
	Net.start_offline()
	server = Server.new(world)
	add_child(server)
	Net.request("SelectChampion", [options.get("champion", "Vex")])
	Net.request("EnterPractice")
	client.hud.visible = true
	client.camera.locked = true
	client.camera.zoom = float(options.get("zoom", "1"))
	_run.call_deferred()


func _target() -> Combatant:
	var wanted: String = options.get("target", "Target Dummy")
	for c in world.combatant_list():
		if c.display_name == wanted:
			return c
	return null


func _ally() -> Combatant:
	for c in world.combatant_list():
		if c.display_name == "Ally Dummy":
			return c
	return null


## Where a scripted cast aims: "" the target, "ally" the ally dummy, "me" the player, "x/z" target + offset.
func _aim_point(aim: String, target: Combatant) -> Vector3:
	if aim == "ally" and _ally() != null:
		return _ally().global_position
	if aim == "me" and client.local_body() != null:
		return client.local_body().global_position
	if aim.contains("/"):
		var xz := aim.split("/")
		return target.global_position + Vector3(float(xz[0]), 0, float(xz[1]))
	return target.global_position


## Presses `slot` every frame from t0 to t1 (seconds after casting starts), aimed per _aim_point.
func _hold(slot: String, t0: float, t1: float, aim: String, target: Combatant) -> void:
	var begin := Time.get_ticks_msec() / 1000.0
	await get_tree().create_timer(t0).timeout
	while Time.get_ticks_msec() / 1000.0 - begin < t1:
		if is_instance_valid(target):
			client.aim_override = _aim_point(aim, target)
		client.abilities.try_cast(slot)
		await get_tree().process_frame


func _run() -> void:
	await get_tree().create_timer(1.0).timeout
	var body := client.local_body()
	var target := _target()
	if body == null or target == null:
		push_error("bench: no body or target")
		get_tree().quit(1)
		return
	var offset := Vector3(10, 0, 0)
	if options.has("offset"):
		var xz: PackedStringArray = options.offset.split(",")
		offset = Vector3(float(xz[0]), 0, float(xz[1]))
	body.global_position = target.global_position + offset
	client.aim_override = target.global_position
	var ally := _ally()
	if ally != null and options.has("ally"):
		var axz: PackedStringArray = options.ally.split("/")
		ally.global_position = target.global_position + Vector3(float(axz[0]), 0, float(axz[1]))
	await get_tree().create_timer(0.4).timeout
	if options.has("slow"):
		Engine.time_scale = float(options.slow)
	var out: String = options.get("out", OS.get_user_data_dir())
	DirAccess.make_dir_recursive_absolute(out)
	var start := Time.get_ticks_msec() / 1000.0
	var events := []
	for item in str(options.get("cast", "")).split(",", false):
		var bits := item.split("@")
		var when := bits[1].split(":", true, 1) if bits.size() > 1 else PackedStringArray(["0"])
		events.append({"At": float(when[0]), "Slot": bits[0], "Aim": when[1] if when.size() > 1 else ""})
	for item in str(options.get("hold", "")).split(",", false):
		var bits := item.split("@")
		var when := bits[1].split(":", true, 1)
		var span := when[0].split("-")
		_hold(bits[0], float(span[0]), float(span[1]), when[1] if when.size() > 1 else "", target)
	for item in str(options.get("hit", "")).split(",", false):
		var bits := item.split("@")
		var when := bits[1].split(":")
		events.append({"At": float(when[0]), "Hit": bits[0], "Amount": float(when[1]) if when.size() > 1 else 50.0})
	for shot in str(options.get("shots", "1")).split(",", false):
		events.append({"At": float(shot), "Shot": true})
	events.sort_custom(func(a, b): return a.At < b.At)
	var index := 0
	for e in events:
		var wait: float = e.At - (Time.get_ticks_msec() / 1000.0 - start) / maxf(Engine.time_scale, 0.01)
		if wait > 0.0:
			await get_tree().create_timer(wait).timeout
		client.aim_override = target.global_position if is_instance_valid(target) else client.aim_override
		if e.has("Hit"):
			var victim: Combatant = _ally() if e.Hit == "ally" else target
			if victim != null:
				server.combat.apply_damage(victim, e.Amount, target if victim != target else null, "BenchHit")
		elif e.has("Slot"):
			client.aim_override = _aim_point(e.Aim, target)
			client.abilities.try_cast(e.Slot)
		else:
			await RenderingServer.frame_post_draw
			index += 1
			var path := out.path_join("shot_%02d_%.2fs.png" % [index, e.At])
			get_viewport().get_texture().get_image().save_png(path)
			print("shot ", path)
	get_tree().quit()
