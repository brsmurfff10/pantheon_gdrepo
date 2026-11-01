class_name RodService
extends RefCounted
## Thessa's lightning rods (port of RodService): planted by Static Step and Pylon Toss, each standing
## ROD_DURATION seconds unless detonated first (Forked Lightning striking it, or Thunderhead). Server
## state only: clients draw them from RodPlanted / RodMoved / RodRemoved. Rods block nothing.

const ROD_DURATION := 7.0

var server
var _rods: Dictionary = {} # id -> {Id, Owner, Position}
var _next_id := 0


func _init(owner_server) -> void:
	server = owner_server


func _remove(id: int, reason: String):
	var rod = _rods.get(id)
	if rod == null:
		return null
	_rods.erase(id)
	Net.event("RodRemoved", {"Id": id, "Reason": reason})
	return rod


func plant(owner_c: Combatant, position: Vector3) -> Dictionary:
	_next_id += 1
	var id := _next_id
	var rod := {"Id": id, "Owner": owner_c, "Position": Vector3(position.x, Config.ARENA.FloorY, position.z)}
	_rods[id] = rod
	Net.event("RodPlanted", {"Id": id, "Owner": owner_c.cid, "Position": rod.Position, "Duration": ROD_DURATION})
	server.sched.delay(ROD_DURATION, func(): _remove(id, "Expired"))
	return rod


## Removes the rod as it explodes; false if it is already gone.
func detonate(rod: Dictionary) -> bool:
	return _remove(rod.Id, "Detonated") != null


func is_standing(rod) -> bool:
	return rod != null and is_same(_rods.get(rod.Id), rod)


func move(rod: Dictionary, position: Vector3) -> void:
	rod.Position = Vector3(position.x, Config.ARENA.FloorY, position.z)
	Net.event("RodMoved", {"Id": rod.Id, "Position": rod.Position})


func owned_by(owner_c) -> Array:
	var owned := []
	for rod in _rods.values():
		if rod.Owner == owner_c:
			owned.append(rod)
	return owned


## The first of the owner's rods a sweep passes within `radius` of: [rod, distance] or [].
func first_on_path(owner_c, from: Vector3, direction: Vector3, length: float, radius: float) -> Array:
	var best = null
	var best_at := -1.0
	for rod in _rods.values():
		if rod.Owner == owner_c:
			var offset := Vector3(rod.Position.x - from.x, 0.0, rod.Position.z - from.z)
			var along := offset.dot(direction)
			var side := (offset - direction * along).length()
			if side <= radius and along >= 0.0 and along <= length and (best_at < 0.0 or along < best_at):
				best = rod
				best_at = along
	return [best, best_at] if best != null else []
