-- Thessa's lightning rods: planted by Static Step and Pylon Toss, each standing ROD_DURATION seconds
-- unless it is detonated first (Forked Lightning striking it, or Thunderhead). Server state only:
-- clients draw the rods from RodPlanted / RodRemoved. Rods do not block movement or projectiles.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local ROD_DURATION = 7

local RodService = {}

export type Rod = { Id: number, Owner: Model, Position: Vector3 }

local rods: { [number]: Rod } = {}
local nextId = 0

local function remove(id: number, reason: string): Rod?
	local rod = rods[id]
	if not rod then
		return nil
	end
	rods[id] = nil
	CombatEvent:FireAllClients("RodRemoved", { Id = id, Reason = reason })
	return rod
end

-- Plants one of owner's rods on the floor at position (planar). Returns it.
function RodService.Plant(owner: Model, position: Vector3): Rod
	nextId += 1
	local id = nextId
	local rod: Rod = { Id = id, Owner = owner, Position = Vector3.new(position.X, Config.Arena.FloorY, position.Z) }
	rods[id] = rod
	CombatEvent:FireAllClients("RodPlanted", { Id = id, Owner = owner, Position = rod.Position, Duration = ROD_DURATION })
	task.delay(ROD_DURATION, remove, id, "Expired")
	return rod
end

-- Removes the rod as it explodes. Returns false if it is already gone (expired, or detonated by
-- something else first).
function RodService.Detonate(rod: Rod): boolean
	return remove(rod.Id, "Detonated") ~= nil
end

-- Whether the rod is still standing (not expired or detonated).
function RodService.IsStanding(rod: Rod): boolean
	return rods[rod.Id] == rod
end

-- Moves a standing rod to position (planar), keeping its remaining time (Static Step's swap).
function RodService.Move(rod: Rod, position: Vector3)
	rod.Position = Vector3.new(position.X, Config.Arena.FloorY, position.Z)
	CombatEvent:FireAllClients("RodMoved", { Id = rod.Id, Position = rod.Position })
end

-- The owner's standing rods.
function RodService.OwnedBy(owner: Model): { Rod }
	local owned = {}
	for _, rod in rods do
		if rod.Owner == owner then
			table.insert(owned, rod)
		end
	end
	return owned
end

-- The first of owner's rods that a sweep from `from` along planar unit `direction` for `length` studs
-- passes within `radius` of, and how far along the sweep it is reached.
function RodService.FirstOnPath(owner: Model, from: Vector3, direction: Vector3, length: number, radius: number): (Rod?, number?)
	local best, bestAt = nil, nil
	for _, rod in rods do
		if rod.Owner == owner then
			local offset = Vector3.new(rod.Position.X - from.X, 0, rod.Position.Z - from.Z)
			local along = offset:Dot(direction)
			local side = (offset - direction * along).Magnitude
			if side <= radius and along >= 0 and along <= length and (bestAt == nil or along < bestAt) then
				best, bestAt = rod, along
			end
		end
	end
	return best, bestAt
end

return RodService
