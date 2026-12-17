--!strict
-- Resolves spawn CFrames from Workspace.Arena.Spawns markers (attributes TeamId, Slot) and
-- Workspace.Lobby.Spawns and Workspace.Practice.Spawns markers (attribute Slot).
-- Team "World" (Pantheon Online, ONLINE.md) has no markers: WorldService registers each world slot's spawn point
-- with SetWorldSpawn and GetSpawnCFrame hands it out (CharacterService places match-team characters through it).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local SpawnService = {}

local function getMarkers(teamId: string): { BasePart }
	local arena = workspace:WaitForChild("Arena")
	local folder = arena:WaitForChild("Spawns")
	local markers = {}
	for _, marker in folder:GetChildren() do
		if marker:IsA("BasePart") and marker:GetAttribute("TeamId") == teamId then
			table.insert(markers, marker)
		end
	end
	table.sort(markers, function(a, b)
		return (a:GetAttribute("Slot") :: number) < (b:GetAttribute("Slot") :: number)
	end)
	return markers
end

local worldSpawns: { [number]: { Position: Vector3, Facing: Vector3 } } = {}

-- WorldService: where world slot `slot` spawns next (`position` on the zone floor, `facing` planar), nil clears it.
function SpawnService.SetWorldSpawn(slot: number, position: Vector3?, facing: Vector3?)
	if position then
		local look = if facing and Vector3.new(facing.X, 0, facing.Z).Magnitude > 0.01 then Vector3.new(facing.X, 0, facing.Z).Unit else -Vector3.zAxis
		worldSpawns[slot] = { Position = position, Facing = look }
	else
		worldSpawns[slot] = nil
	end
end

-- A world character's spawn: its slot's registered point (the floor position) lifted by rootHeight. Unregistered
-- slots fall back to Config.Online.WorldOrigin.
function SpawnService.GetWorldSpawnCFrame(slot: number, rootHeight: number): CFrame
	local spot = worldSpawns[slot]
	local online = (Config :: any).Online
	local origin = if online and typeof(online.WorldOrigin) == "Vector3" then online.WorldOrigin else Vector3.new(-6000, 0, 0)
	local position = if spot then spot.Position else origin
	local facing = if spot then spot.Facing else -Vector3.zAxis
	local at = Vector3.new(position.X, position.Y + rootHeight, position.Z)
	return CFrame.lookAt(at, at + facing)
end

-- rootHeight: distance from floor to HumanoidRootPart centre for the character being placed.
function SpawnService.GetSpawnCFrame(teamId: string, slot: number, rootHeight: number): CFrame
	if teamId == "World" then
		return SpawnService.GetWorldSpawnCFrame(slot, rootHeight)
	end
	local markers = getMarkers(teamId)
	assert(#markers > 0, `No spawn markers for team {teamId}`)
	local marker = markers[(slot - 1) % #markers + 1]
	local position = Vector3.new(marker.Position.X, Config.Arena.FloorY + rootHeight, marker.Position.Z)
	-- Face the arena centre.
	local lookTarget = Vector3.new(0, position.Y, position.Z)
	return CFrame.lookAt(position, lookTarget)
end

local cursors: { [string]: number } = {}

-- Next spawn marker of `place` ("Lobby" or "Practice") in rotation.
local function nextMarker(place: string): BasePart
	local markers = workspace:WaitForChild(place):WaitForChild("Spawns"):GetChildren()
	assert(#markers > 0, `No {place} spawn markers`)
	table.sort(markers, function(a, b)
		return (a:GetAttribute("Slot") :: number) < (b:GetAttribute("Slot") :: number)
	end)
	cursors[place] = (cursors[place] or 0) % #markers + 1
	return markers[cursors[place]] :: BasePart
end

-- Next lobby spawn point in rotation, facing the lobby centre.
function SpawnService.GetLobbyCFrame(_player: Player, rootHeight: number): CFrame
	local marker = nextMarker("Lobby")
	local position = Vector3.new(marker.Position.X, Config.Lobby.FloorY + rootHeight, marker.Position.Z)
	local center = Config.Lobby.Center
	return CFrame.lookAt(position, Vector3.new(center.X, position.Y, center.Z))
end

-- A Trials room's party spawn `slot` (RealmBuilder's Spawns markers: Kind = "Player", Slot), facing north into the
-- room. `room` is the room folder (Workspace.Trials.Run_<id>.Room_<n>) or a RealmBuilder room record.
function SpawnService.GetTrialSpawnCFrame(room: any, slot: number, rootHeight: number?): CFrame
	local roomFolder: Instance = if typeof(room) == "Instance" then room else room.Folder
	local spawns = roomFolder:FindFirstChild("Spawns")
	local markers = {}
	if spawns then
		for _, marker in spawns:GetChildren() do
			if marker:IsA("BasePart") and marker:GetAttribute("Kind") == "Player" then
				table.insert(markers, marker)
			end
		end
	end
	assert(#markers > 0, `No player spawn markers in {roomFolder:GetFullName()}`)
	table.sort(markers, function(a, b)
		return (a:GetAttribute("Slot") or 0) < (b:GetAttribute("Slot") or 0)
	end)
	local marker = markers[(slot - 1) % #markers + 1]
	local position = Vector3.new(marker.Position.X, Config.Trials.FloorY + (rootHeight or 3), marker.Position.Z)
	return CFrame.lookAt(position, position - Vector3.zAxis)
end

-- Next practice spawn point in rotation, facing north into the range.
function SpawnService.GetPracticeCFrame(rootHeight: number): CFrame
	local marker = nextMarker("Practice")
	local position = Vector3.new(marker.Position.X, Config.Practice.FloorY + rootHeight, marker.Position.Z)
	return CFrame.lookAt(position, position - Vector3.zAxis)
end

return SpawnService
