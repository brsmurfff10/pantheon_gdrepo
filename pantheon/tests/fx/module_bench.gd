extends Node
## Base for per-champion VFX benches: offline practice as a champion beside the Target Dummy, with the
## effect runtime ready, so a bench can call its effect module directly and screenshot the result.
## Extend it, set `champion`, implement `bench()` (a coroutine), and run windowed:
##   Godot_console.exe --path pantheon res://tests/fx/<name>_bench.tscn -- --out=C:/some/dir [--zoom=0.45]
##
##   me()        the player's body           target()   the Target Dummy     fx   the FxWorld
##   wait(s)     await it                    shot(name) await it: saves <out>/<name>.png
##   place(offset) put the player at target + offset (x, 0, z), facing the target

var champion := "Vex"
var world: World
var server: Server
var client: Client
var fx: FxWorld
var out_dir := ""
var _options: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		_options[parts[0]] = parts[1] if parts.size() > 1 else ""
	out_dir = _options.get("out", OS.get_user_data_dir().path_join("bench"))
	DirAccess.make_dir_recursive_absolute(out_dir)
	world = World.new()
	add_child(world)
	client = Client.new(world)
	add_child(client)
	Net.start_offline()
	server = Server.new(world)
	add_child(server)
	fx = client.effects.fx
	Net.request("SelectChampion", [champion])
	Net.request("EnterPractice")
	client.camera.locked = true
	client.camera.zoom = float(_options.get("zoom", "0.45"))
	_start.call_deferred()


func _start() -> void:
	await wait(1.0)
	if me() == null or target() == null:
		push_error("bench: no body or target")
		get_tree().quit(1)
		return
	place(Vector3(10, 0, 0))
	await wait(0.3)
	await bench()
	print("bench done: ", out_dir)
	get_tree().quit()


## Override: the effect sequence to look at.
func bench() -> void:
	pass


func me() -> Combatant:
	return client.local_body()


func target(target_name := "Target Dummy") -> Combatant:
	for c in world.combatant_list():
		if c.display_name == target_name:
			return c
	return null


func place(offset: Vector3) -> void:
	var t := target()
	me().global_position = Vector3(t.global_position.x + offset.x, me().global_position.y, t.global_position.z + offset.z)
	me().set_facing(t.global_position - me().global_position)
	client.aim_override = t.global_position


func wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := out_dir.path_join(shot_name + ".png")
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)
