extends Node
## VFX bench: offline practice as one champion, standing beside a dummy, casting a scripted sequence and
## saving screenshots at chosen moments. Windowed (not headless), so effects render:
##   Godot_console.exe --path pantheon res://tests/fx_bench.tscn -- --champion=Vex
##       --cast=Primary@0.5,Secondary@2.0,R@3.5 --shots=0.62,0.75,2.1,4.2 --out=C:/tmp/vex [--zoom=0.5]
##       [--target=Target Dummy] [--offset=10,0] [--slow=0.25]
## Times are seconds after the bench starts casting. --offset puts the player that far from the target
## (x, z studs). --zoom scales the camera's follow offset (0.5 = twice as close). --slow sets
## Engine.time_scale for slow-motion inspection.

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
	await get_tree().create_timer(0.4).timeout
	if options.has("slow"):
		Engine.time_scale = float(options.slow)
	var out: String = options.get("out", OS.get_user_data_dir())
	DirAccess.make_dir_recursive_absolute(out)
	var start := Time.get_ticks_msec() / 1000.0
	var events := []
	for item in str(options.get("cast", "")).split(",", false):
		var bits := item.split("@")
		events.append({"At": float(bits[1]) if bits.size() > 1 else 0.0, "Slot": bits[0]})
	for shot in str(options.get("shots", "1")).split(",", false):
		events.append({"At": float(shot), "Shot": true})
	events.sort_custom(func(a, b): return a.At < b.At)
	var index := 0
	for e in events:
		var wait: float = e.At - (Time.get_ticks_msec() / 1000.0 - start) / maxf(Engine.time_scale, 0.01)
		if wait > 0.0:
			await get_tree().create_timer(wait).timeout
		client.aim_override = target.global_position if is_instance_valid(target) else client.aim_override
		if e.has("Slot"):
			client.abilities.try_cast(e.Slot)
		else:
			await RenderingServer.frame_post_draw
			index += 1
			var path := out.path_join("shot_%02d_%.2fs.png" % [index, e.At])
			get_viewport().get_texture().get_image().save_png(path)
			print("shot ", path)
	get_tree().quit()
