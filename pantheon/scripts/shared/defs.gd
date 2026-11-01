extends Node
## Ability and champion definitions, loaded from data/*.json (generated from the Roblox modules by
## roblox/tools/defs_to_json.py). Keys keep their Luau names (PascalCase), so ported code reads the same
## fields. Colours arrive as [r, g, b] and are turned into Color; strike offsets into Vector2.
## Optional fields are missing keys: read them with .get().

var abilities: Dictionary = {}
var champions: Dictionary = {}

const COLOR_KEYS := {"Color": true, "Body": true, "Trim": true, "Accent": true}


func _init() -> void:
	abilities = _load("res://data/abilities.json")
	champions = _load("res://data/champions.json")


func _load(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	var data = JSON.parse_string(text)
	assert(data is Dictionary, "could not parse " + path)
	return _convert(data)


func _convert(value):
	if value is Dictionary:
		var out := {}
		for key in value:
			var v = value[key]
			if COLOR_KEYS.has(key) and v is Array and v.size() == 3:
				out[key] = Color8(int(v[0]), int(v[1]), int(v[2]))
			elif key == "Offset" and v is Array and v.size() == 2:
				out[key] = Vector2(v[0], v[1])
			else:
				out[key] = _convert(v)
		return out
	if value is Array:
		var arr := []
		for v in value:
			arr.append(_convert(v))
		return arr
	return value


func ability(id: String) -> Dictionary:
	return abilities.get(id, {})


func champion(id: String) -> Dictionary:
	return champions.get(id, {})


func playable_champions() -> Array:
	var ids := []
	for id in champions:
		if champions[id].get("Playable", true):
			ids.append(id)
	return ids


## A Combo step of a definition: the base fields overridden by the step's (1-based) fields.
func combo_variant(definition: Dictionary, step: int) -> Dictionary:
	var variant := definition.duplicate(false)
	var fields: Dictionary = definition.Combo.Steps[step - 1]
	for key in fields:
		variant[key] = fields[key]
	return variant
