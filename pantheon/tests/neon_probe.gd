extends Node3D
## Measures how Neon colours render through FxPart.neon_emission (linear tonemap, no glow), so the curve
## can be checked against measured Roblox Neon. Prints input -> rendered sRGB per swatch.
##   Godot_console.exe --path pantheon res://tests/neon_probe.tscn

const SWATCHES := [
	Color8(60, 60, 60), Color8(100, 100, 100), Color8(80, 255, 195),
	Color8(255, 140, 50), Color8(150, 230, 90), Color8(170, 120, 255),
]


func _ready() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 14.0
	camera.position = Vector3(0, 0, 10)
	add_child(camera)
	for i in SWATCHES.size():
		var quad := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = Vector2(1.8, 1.8)
		quad.mesh = mesh
		var material := StandardMaterial3D.new()
		material.emission_enabled = true
		material.metallic_specular = 0.0
		material.roughness = 1.0
		material.disable_receive_shadows = true
		material.disable_ambient_light = true
		var glow: Array = FxPart.neon_emission(SWATCHES[i])
		material.albedo_color = Color.BLACK
		material.emission = glow[0]
		material.emission_energy_multiplier = glow[1]
		quad.material_override = material
		quad.position = Vector3(-5 + i * 2, 0, 0)
		add_child(quad)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	for i in SWATCHES.size():
		var screen := camera.unproject_position(Vector3(-5 + i * 2, 0, 0))
		var px := image.get_pixelv(Vector2i(screen))
		var c: Color = SWATCHES[i]
		print("%d,%d,%d -> %d,%d,%d" % [c.r8, c.g8, c.b8, px.r8, px.g8, px.b8])
	get_tree().quit()
