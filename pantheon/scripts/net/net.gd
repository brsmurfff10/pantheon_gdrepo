extends Node
## Networking: the Godot stand-in for Roblox's remotes, replication and server clock.
##
## One process is the server (offline practice, or a host); others join it. The host's own player runs
## in the server process and sees every combatant directly. A joined client keeps puppet copies of other
## combatants, fed by snapshots and drawn INTERPOLATION_DELAY late (as Roblox draws others late).
##
## Server -> clients:  event(kind, data[, peer])   the CombatEvent / MatchEvent channel (kind + data)
##                     attr(cid, key, value)       a combatant attribute changed (Health, Status_*, ...)
##                     spawn(info) / despawn(cid)  combatants appearing and leaving
##                     snapshot(t, data)           positions of every combatant, 20 times a second
##                     to_owner(peer, cmd, args)   to the client that owns a body: Forced, Teleport, Correct
## Client -> server:   request(method, args)       AbilityRequest, AbilityRelease, CancelCast, Lobby ...
##                     report_move(position, yaw)  the client simulates its own body, as in Roblox
## Data carries combatants as their cid (int), never as nodes.

signal event_received(kind: String, data: Dictionary)
signal spawn_received(info: Dictionary)
signal despawn_received(cid: int)
signal attr_received(cid: int, key: String, value)
signal snapshot_received(time: float, data: Array)
signal owner_command(command: String, args: Array)
signal session_started
signal session_failed(reason: String)
signal peer_joined(peer: int)
signal peer_left(peer: int)

const PORT := 24680
const INTERPOLATION_DELAY := 0.1 # seconds joined clients draw other combatants behind the server
const SNAPSHOT_RATE := 20.0

var server: Node = null # the Server, in the process that hosts
var clock_offset := 0.0 # server time minus local time (0 on the server)
var round_trip := 0.0 # joined clients: measured to the server
var _ping_accum := 0.0


func _ready() -> void:
	multiplayer.peer_connected.connect(func(id): peer_joined.emit(id))
	multiplayer.peer_disconnected.connect(func(id): peer_left.emit(id))
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): session_failed.emit("Could not connect"))
	multiplayer.server_disconnected.connect(func(): session_failed.emit("Disconnected from server"))


func now() -> float:
	return Time.get_ticks_usec() / 1000000.0 + clock_offset


func my_id() -> int:
	return multiplayer.get_unique_id()


func is_server() -> bool:
	return server != null


func networked() -> bool:
	return multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)


func start_offline() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	clock_offset = 0.0
	session_started.emit()


func start_host(port := PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 8)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	clock_offset = 0.0
	session_started.emit()
	return OK


func start_join(address: String, port := PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	return OK


func _on_connected() -> void:
	_send_ping()
	session_started.emit()


## The measured round trip of a joined player, from the server's side (seconds).
func round_trip_of(peer: int) -> float:
	if not networked() or peer == my_id() or peer <= 0:
		return 0.0
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return 0.0
	var packet := enet.get_peer(peer)
	if packet == null:
		return 0.0
	return packet.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) / 1000.0


func _process(dt: float) -> void:
	if networked() and not is_server():
		_ping_accum += dt
		if _ping_accum >= 1.0:
			_ping_accum = 0.0
			_send_ping()


# ------------------------------------------------------------------ server -> clients

func event(kind: String, data: Dictionary, peer := 0) -> void:
	if peer == 0:
		if networked():
			_event.rpc(kind, data)
		else:
			event_received.emit(kind, data)
	elif peer == my_id() or not networked():
		event_received.emit(kind, data)
	else:
		_event.rpc_id(peer, kind, data)


@rpc("authority", "call_local", "reliable")
func _event(kind: String, data: Dictionary) -> void:
	event_received.emit(kind, data)


func send_attr(cid: int, key: String, value) -> void:
	if networked():
		_attr.rpc(cid, key, value)


@rpc("authority", "call_remote", "reliable")
func _attr(cid: int, key: String, value) -> void:
	attr_received.emit(cid, key, value)


func send_spawn(info: Dictionary, peer := 0) -> void:
	if not networked():
		return
	if peer == 0:
		_spawn.rpc(info)
	elif peer != my_id():
		_spawn.rpc_id(peer, info)


@rpc("authority", "call_remote", "reliable")
func _spawn(info: Dictionary) -> void:
	spawn_received.emit(info)


func send_despawn(cid: int) -> void:
	if networked():
		_despawn.rpc(cid)


@rpc("authority", "call_remote", "reliable")
func _despawn(cid: int) -> void:
	despawn_received.emit(cid)


func send_snapshot(time: float, data: Array) -> void:
	if networked():
		_snapshot.rpc(time, data)


@rpc("authority", "call_remote", "unreliable_ordered")
func _snapshot(time: float, data: Array) -> void:
	snapshot_received.emit(time, data)


## A command to the client simulating a body (its owner): "Forced" [velocity, duration],
## "Teleport" [position], "Correct" [position].
func to_owner(peer: int, command: String, args: Array) -> void:
	if peer == my_id() or not networked():
		owner_command.emit(command, args)
	else:
		_owner.rpc_id(peer, command, args)


@rpc("authority", "call_remote", "reliable")
func _owner(command: String, args: Array) -> void:
	owner_command.emit(command, args)


# ------------------------------------------------------------------ client -> server

func request(method: String, args := []) -> void:
	if is_server():
		server.handle_request(my_id(), method, args)
	else:
		_request.rpc_id(1, method, args)


@rpc("any_peer", "call_remote", "reliable")
func _request(method: String, args: Array) -> void:
	if is_server():
		server.handle_request(multiplayer.get_remote_sender_id(), method, args)


func report_move(position: Vector3, yaw: float) -> void:
	if is_server():
		server.handle_move(my_id(), position, yaw)
	else:
		_move.rpc_id(1, position, yaw)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _move(position: Vector3, yaw: float) -> void:
	if is_server():
		server.handle_move(multiplayer.get_remote_sender_id(), position, yaw)


# ------------------------------------------------------------------ clock

func _send_ping() -> void:
	_ping.rpc_id(1, Time.get_ticks_usec() / 1000000.0)


@rpc("any_peer", "call_remote", "unreliable")
func _ping(sent: float) -> void:
	_pong.rpc_id(multiplayer.get_remote_sender_id(), sent, now())


@rpc("authority", "call_remote", "unreliable")
func _pong(sent: float, server_time: float) -> void:
	var local := Time.get_ticks_usec() / 1000000.0
	var rtt := local - sent
	var offset := server_time + rtt / 2.0 - local
	if round_trip == 0.0:
		clock_offset = offset
		round_trip = rtt
	else:
		clock_offset = lerpf(clock_offset, offset, 0.2)
		round_trip = lerpf(round_trip, rtt, 0.2)
