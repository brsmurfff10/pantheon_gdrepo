--!strict
-- Resolves spawn CFrames from Workspace.Arena.Spawns markers (attributes TeamId, Slot) and
-- Workspace.Lobby.Spawns and Workspace.Practice.Spawns markers (attribute Slot).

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

-- rootHeight: distance from floor to HumanoidRootPart centre for the character being placed.
function SpawnService.GetSpawnCFrame(teamId: string, slot: number, rootHeight: number): CFrame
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

-- Next practice spawn point in rotation, facing north into the range.
function SpawnService.GetPracticeCFrame(rootHeight: number): CFrame
	local marker = nextMarker("Practice")
	local position = Vector3.new(marker.Position.X, Config.Practice.FloorY + rootHeight, marker.Position.Z)
	return CFrame.lookAt(position, position - Vector3.zAxis)
end

return SpawnService
