--!strict
-- Server-side sanity checks on client-simulated character movement.
--
-- Roblox gives each client physics ownership of its own character, so positions arrive from the client.
-- Every CheckInterval the server compares the new position against the last accepted one and rejects:
--   * speed: planar distance beyond a token-bucket budget derived from the character's MoveSpeed
--     (after a speed drop the previous speed still counts for SpeedDropGrace seconds)
--   * wall:  the straight path crosses Arena.Collision geometry (noclip)
--   * bounds: the position is outside the playable footprint or too high above the floor
-- Rejected characters are snapped back to the last accepted position.
-- Server-initiated relocation must go through Teleport() so the accepted position stays in sync.
-- Server-approved fast movement (dashes) is allowed through GrantDisplacement(), and approved jumps
-- (leaping dashes) through GrantHeight().

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Geometry = require(ReplicatedStorage.Shared.Util.Geometry)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)

-- A playable region: Config.Arena, Config.Lobby, Config.Practice or a Trials room's region (RealmBuilder).
type Region = { Center: Vector3, FloorY: number, HalfSizeX: number, HalfSizeZ: number, CornerCut: number, MaxRootHeightAboveFloor: number }

type Record = {
	Region: Region,
	Root: BasePart,
	Humanoid: Humanoid,
	LastValid: Vector3,
	Budget: number,
	Bonus: number, -- extra distance granted by the server (dashes)
	BonusExpiresAt: number,
	SuspendedUntil: number, -- server is moving the character itself (knockback); skip checks
	Violations: number,
	HeldSpeed: number, -- the speed before the latest drop, allowed until HeldUntil
	HeldUntil: number,
	ExtraHeight: number, -- granted height above the region's limit, until ExtraHeightUntil
	ExtraHeightUntil: number,
	UnderWallsUntil: number, -- burrowing: may pass under ability walls until then (PassUnderWalls)
}

local MovementValidationService = {}

local settings = Config.MovementValidation
local records: { [Model]: Record } = {}

local function getMoveSpeed(character: Model, humanoid: Humanoid): number
	local speed = character:GetAttribute("MoveSpeed")
	if typeof(speed) == "number" then
		return math.max(speed, 0)
	end
	return humanoid.WalkSpeed
end

local function snapBack(record: Record)
	local root = record.Root
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = CFrame.new(record.LastValid) * root.CFrame.Rotation
end

local function findViolation(record: Record, position: Vector3): string?
	local arena = record.Region
	if not Geometry.IsInsideArena(position, arena) then
		return "bounds"
	end
	local extraHeight = if os.clock() <= record.ExtraHeightUntil then record.ExtraHeight else 0
	if position.Y > arena.FloorY + arena.MaxRootHeightAboveFloor + extraHeight then
		return "height"
	end
	local travelled = Geometry.Flatten(position - record.LastValid).Magnitude
	if travelled > record.Budget + record.Bonus then
		return "speed"
	end
	if travelled > 0.1 then
		local flatTarget = Vector3.new(position.X, record.LastValid.Y, position.Z)
		if ArenaQuery.IsBlocked(record.LastValid, flatTarget, os.clock() <= record.UnderWallsUntil) then
			return "wall"
		end
	end
	return nil
end

local function validate(character: Model, record: Record, elapsed: number)
	if record.Humanoid.Health <= 0 or os.clock() < record.SuspendedUntil then
		return
	end
	if record.Bonus > 0 and os.clock() > record.BonusExpiresAt then
		record.Bonus = 0
	end
	local speed = getMoveSpeed(character, record.Humanoid)
	if os.clock() <= record.HeldUntil then
		speed = math.max(speed, record.HeldSpeed)
	end
	local speedAllowance = speed * settings.SpeedTolerance
	local cap = speedAllowance * settings.MaxBudgetSeconds + settings.FlatLeeway
	record.Budget = math.min(record.Budget + speedAllowance * elapsed, cap)

	local position = record.Root.Position
	local violation = findViolation(record, position)
	if violation then
		record.Violations += 1
		record.Budget = settings.FlatLeeway
		snapBack(record)
		warn(`[MovementValidation] Rejected {character.Name} ({violation}); total rejections: {record.Violations}`)
		return
	end

	-- Spend granted bonus distance first, then the regular budget.
	local travelled = Geometry.Flatten(position - record.LastValid).Magnitude
	local fromBonus = math.min(record.Bonus, travelled)
	record.Bonus -= fromBonus
	record.Budget -= travelled - fromBonus
	record.LastValid = position
end

-- Registers a character and places it at cframe. The position becomes the first accepted position.
-- `region` bounds the character (defaults to the arena).
function MovementValidationService.Track(character: Model, cframe: CFrame, region: Region?)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	assert(humanoid and root and root:IsA("BasePart"), "Character is missing Humanoid or HumanoidRootPart")

	records[character] = {
		Region = region or Config.Arena,
		Root = root,
		Humanoid = humanoid,
		LastValid = cframe.Position,
		Budget = settings.FlatLeeway,
		Bonus = 0,
		BonusExpiresAt = 0,
		SuspendedUntil = 0,
		Violations = 0,
		HeldSpeed = 0,
		HeldUntil = 0,
		ExtraHeight = 0,
		ExtraHeightUntil = 0,
		UnderWallsUntil = 0,
	}
	character:PivotTo(cframe)

	local lastSpeed = getMoveSpeed(character, humanoid)
	character:GetAttributeChangedSignal("MoveSpeed"):Connect(function()
		local record = records[character]
		local speed = getMoveSpeed(character, humanoid)
		if record and speed < lastSpeed then
			local held = if os.clock() <= record.HeldUntil then math.max(record.HeldSpeed, lastSpeed) else lastSpeed
			record.HeldSpeed = held
			record.HeldUntil = os.clock() + settings.SpeedDropGrace
		end
		lastSpeed = speed
	end)

	character.Destroying:Connect(function()
		records[character] = nil
	end)
end

-- Moves a tracked character's bounds to another region (a Trials room transition; pair with Teleport).
function MovementValidationService.SetRegion(character: Model, region: Region)
	local record = records[character]
	if record then
		record.Region = region
	end
end

function MovementValidationService.Untrack(character: Model)
	records[character] = nil
end

-- Server-authorised relocation (spawns, dashes resolved on the server, etc).
function MovementValidationService.IsTracked(character: Model): boolean
	return records[character] ~= nil
end

function MovementValidationService.Teleport(character: Model, cframe: CFrame)
	local record = records[character]
	assert(record, `{character.Name} is not tracked`)
	record.LastValid = cframe.Position
	record.Budget = settings.FlatLeeway
	record.Root.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(cframe)
end

-- Allows `distance` extra studs of travel within the next `window` seconds (server-approved dashes).
function MovementValidationService.GrantDisplacement(character: Model, distance: number, window: number)
	local record = records[character]
	if not record then
		return
	end
	record.Bonus += distance
	record.BonusExpiresAt = math.max(record.BonusExpiresAt, os.clock() + window)
end

-- Withdraws any granted distance not yet used (an authorised dash that will not happen after all).
function MovementValidationService.RevokeDisplacement(character: Model)
	local record = records[character]
	if record then
		record.Bonus = 0
	end
end

-- Allows the character `height` studs higher than usual for the next `window` seconds (server-approved
-- jumps).
function MovementValidationService.GrantHeight(character: Model, height: number, window: number)
	local record = records[character]
	if not record then
		return
	end
	local active = os.clock() <= record.ExtraHeightUntil
	record.ExtraHeight = if active then math.max(record.ExtraHeight, height) else height
	record.ExtraHeightUntil = math.max(record.ExtraHeightUntil, os.clock() + window)
end

-- Lets the character cross ability walls (Workspace.AbilityWalls) for `duration` seconds: it is passing
-- under them (a burrow). 0 ends it.
function MovementValidationService.PassUnderWalls(character: Model, duration: number)
	local record = records[character]
	if record then
		record.UnderWallsUntil = os.clock() + duration
	end
end

-- Pauses validation while the server itself drives the character (forced movement).
function MovementValidationService.Suspend(character: Model, duration: number)
	local record = records[character]
	if record then
		record.SuspendedUntil = math.max(record.SuspendedUntil, os.clock() + duration)
	end
end

-- Accepts the character's current position as valid and resumes validation.
function MovementValidationService.Resync(character: Model)
	local record = records[character]
	if record then
		record.LastValid = record.Root.Position
		record.Budget = settings.FlatLeeway
		record.SuspendedUntil = 0
	end
end

function MovementValidationService.GetViolationCount(character: Model): number
	local record = records[character]
	return if record then record.Violations else 0
end

function MovementValidationService.Start()
	ArenaQuery.GetCollisionParams()

	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated < settings.CheckInterval then
			return
		end
		local elapsed = accumulated
		accumulated = 0
		for character, record in records do
			validate(character, record, elapsed)
		end
	end)
end

return MovementValidationService
