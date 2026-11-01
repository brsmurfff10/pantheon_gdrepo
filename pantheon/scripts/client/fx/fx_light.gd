class_name FxLight
extends OmniLight3D
## A Roblox PointLight stand-in: brightness, range and color are tweenable (FxWorld.tween).
## Roblox Brightness 1..5 maps to a comparable Godot energy; shadows are off as in the Roblox effects.

const ENERGY_PER_BRIGHTNESS := 0.8

var brightness := 1.0:
	set(value):
		brightness = value
		light_energy = maxf(value, 0.0) * ENERGY_PER_BRIGHTNESS

var range := 8.0:
	set(value):
		range = value
		omni_range = maxf(value, 0.01)

var color := Color.WHITE:
	set(value):
		color = value
		light_color = value


func _init(props := {}) -> void:
	shadow_enabled = false
	omni_attenuation = 1.2
	color = props.get("Color", Color.WHITE)
	range = props.get("Range", 8.0)
	brightness = props.get("Brightness", 1.0)
