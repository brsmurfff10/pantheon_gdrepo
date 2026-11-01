class_name ArenaEventCtl
extends Node
## Client side of the round events (port of ArenaEventController's logic; the look is ArenaEventFx): turns
## the server's MatchState (Storm, OrbCid) and ArenaEvent events, plus the orb combatant's Health attr, into
## ArenaEventFx calls. The HUD side (timer, orbs claimed, announcements, the in-storm warning) is MatchHud's.

var client
var fx: ArenaEventFx
var storm: Dictionary = {}
var orb_cid := 0
var _orb_shown := false
var _orb_hp := -1.0
var _storm_shown := false


func _init(owner_client) -> void:
	client = owner_client
	name = "ArenaEventCtl"


func _ready() -> void:
	fx = ArenaEventFx.new()
	add_child(fx)


func on_event(kind: String, data: Dictionary) -> void:
	match kind:
		"MatchState":
			storm = data.get("Storm", {})
			orb_cid = int(data.get("OrbCid", 0))
			if orb_cid != 0 and not _orb_shown:
				var c: Combatant = client.world.get_combatant(orb_cid)
				_show_orb(c.global_position if c != null else Config.ARENA.Center)
			elif orb_cid == 0 and _orb_shown and data.get("Phase", "") != "Fighting":
				_clear()
			if storm.is_empty() and _storm_shown:
				_storm_shown = false
				fx.storm_update(Config.ARENA.Center, -1.0)
		"ArenaEvent":
			match str(data.get("Kind", "")):
				"OrbSpawned":
					orb_cid = int(data.get("Cid", 0))
					_show_orb(data.get("Position", Config.ARENA.Center))
				"OrbDestroyed":
					_orb_shown = false
					_orb_hp = -1.0
					fx.orb_destroyed(data.get("Position", Config.ARENA.Center), str(data.get("TeamId", "")))
		"MatchClosed":
			storm = {}
			orb_cid = 0
			_clear()


func _show_orb(position: Vector3) -> void:
	if _orb_shown:
		return
	_orb_shown = true
	_orb_hp = -1.0
	fx.orb_spawned(position)


func _clear() -> void:
	_orb_shown = false
	_orb_hp = -1.0
	_storm_shown = false
	fx.clear()


func _process(_dt: float) -> void:
	if _orb_shown:
		var orb: Combatant = client.world.get_combatant(orb_cid)
		if orb != null:
			var hp := orb.health()
			if hp != _orb_hp:
				_orb_hp = hp
				fx.orb_damaged(hp, float(orb.get_attr("MaxHealth", Config.ARENA_EVENTS.OrbHealth)))
	var t := Net.now()
	var p := ArenaStorm.phase(storm, t)
	if p == "Closing" or p == "Closed":
		_storm_shown = true
		fx.storm_update(ArenaStorm.centre(storm), ArenaStorm.radius_at(storm, t))
	elif _storm_shown:
		_storm_shown = false
		fx.storm_update(ArenaStorm.centre(storm), -1.0)
