extends Node
## Compiles every script under res://scripts and res://tests and reports the ones that fail.
##   Godot_console.exe --headless --path pantheon res://tests/compile_all.tscn


func _ready() -> void:
	var failed := 0
	var total := 0
	for root in ["res://scripts", "res://tests"]:
		for path in _scripts(root):
			total += 1
			var script := load(path) as GDScript
			if script == null or not script.can_instantiate():
				failed += 1
				print("COMPILE FAILED: ", path)
	print("compiled %d scripts, %d failed" % [total, failed])
	get_tree().quit(failed)


func _scripts(dir_path: String) -> Array:
	var found := []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return found
	for file in dir.get_files():
		if file.ends_with(".gd"):
			found.append(dir_path.path_join(file))
	for sub in dir.get_directories():
		found.append_array(_scripts(dir_path.path_join(sub)))
	return found
