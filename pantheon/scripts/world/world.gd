class_name World
extends Node3D
## The shared scene: the three maps (Arena, Lobby, Practice; built from data/maps), lighting, ability
## walls, and every combatant by cid. The server and clients both read combatants from here.

var combatants: Dictionary = {} # cid -> Combatant
var spawns: Dictionary = {} # map name -> [{Name, TeamId, Slot, Position}]
var combatants_root: Node3D
var ability_walls: Node3D # walls raised by abilities (Config.LAYER_ABILITY_WALL)


func _ready() -> void:
	ArenaQuery.world = self
	_build_environment()
	for map_name in ["Arena", "Lobby", "Practice"]:
		spawns[map_name] = MapBuilder.build(self, map_name)
	combatants_root = Node3D.new()
	combatants_root.name = "Combatants"
	add_child(combatants_root)
	ability_walls = Node3D.new()
	ability_walls.name = "AbilityWalls"
	add_child(ability_walls)


func _build_environment() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color8(18, 20, 28)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color8(150, 155, 175)
	environment.ambient_light_energy = 0.6
	# Roblox's look: no highlight roll-off (Filmic greys out bright effect colours), and a Bloom (Size 24,
	# Intensity 1, Threshold ~1) that only catches what is brighter than white: Neon and stacked
	# additive particles. Glow levels 2-5 give that medium-wide halo.
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.glow_enabled = true
	environment.glow_intensity = 0.3
	environment.glow_strength = 1.0
	environment.glow_bloom = 0.0
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	environment.glow_hdr_threshold = 0.9
	environment.glow_hdr_scale = 1.0
	for level in 7:
		environment.set_glow_level(level, [0.0, 1.0, 0.7, 0.35, 0.0, 0.0, 0.0][level])
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-58, -35, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 220.0
	add_child(sun)


func combatant_list() -> Array:
	var list := []
	for cid in combatants:
		var c = combatants[cid]
		if is_instance_valid(c):
			list.append(c)
	return list


func get_combatant(cid) -> Combatant:
	if cid == null:
		return null
	var c = combatants.get(int(cid))
	return c if is_instance_valid(c) else null


func add_combatant(info: Dictionary) -> Combatant:
	var combatant := Combatant.new()
	combatants_root.add_child(combatant)
	combatant.setup(info)
	combatants[combatant.cid] = combatant
	return combatant


## Removes a combatant from the game at once. The node lingers hidden and inert for a while before it is
## freed, so delayed effects that still hold it see a dead body rather than a freed object.
func remove_combatant(cid: int) -> void:
	var c = combatants.get(cid)
	combatants.erase(cid)
	if not is_instance_valid(c):
		return
	c.alive = false
	c.removed = true
	c.visible = false
	c.collision_layer = 0
	c.collision_mask = 0
	c.process_mode = Node.PROCESS_MODE_DISABLED
	get_tree().create_timer(10.0).timeout.connect(c.queue_free)


## The spawn markers of a map, optionally only one team's, sorted by slot.
func spawn_points(map_name: String, team := "") -> Array:
	var list := []
	for s in spawns.get(map_name, []):
		if team == "" or s.TeamId == team:
			list.append(s)
	list.sort_custom(func(a, b): return a.Slot < b.Slot)
	return list
