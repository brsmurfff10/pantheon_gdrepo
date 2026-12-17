--!strict
-- Drives the local Humanoid from InputController. Movement is immediate: the character starts,
-- stops and changes direction on the frame the input changes, with no acceleration or drift.
-- Default Roblox controls are disabled via StarterPlayer.DevComputerMovementMode = Scriptable.
-- Speed cap comes from the character's server-set "MoveSpeed" attribute; the server validates the result.
-- Khepri's Rolling Sun (status Rolling + attr RollSpeed): the ball keeps rolling at RollSpeed, turning
-- toward the cursor at RollTurn rad/s; facing follows the roll (AimController asks GetRollHeading).
-- On an enemy Skadi's ice, movement eases toward the input instead (SkadiLogic.GroundVelocity).
-- SetMoveOverride (Online/ClickToMove): a planar direction to walk when no movement keys / stick are held, so
-- click-to-move goes through the same speed, Skadi-ice and dash rules as the keys. Without one, nothing changes.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local InputController = require(script.Parent.InputController)
local DashController = require(script.Parent.DashController)
local AimController = require(script.Parent.AimController)

local Shared = ReplicatedStorage:WaitForChild("Shared")

local MovementController = {}

local player = Players.LocalPlayer
local planarVelocity = Vector3.zero -- studs/s, the velocity we are asking the Humanoid for
local heldUntil = 0 -- os.clock(): stand still until then (Hold), before the server's root reaches us
local rollHeading = Vector3.zero -- Khepri's Rolling Sun heading while it rolls, else zero
local moveOverride: (() -> Vector3?)? = nil -- click-to-move's wanted direction (keys win), or nil

-- The direction to walk this frame: the keys / stick, else the move override's (unit, planar; zero to stand).
local function wantedMove(): Vector3
	local move = InputController.GetMoveVector()
	if move ~= Vector3.zero or not moveOverride then
		return move
	end
	local ok, direction = pcall(moveOverride :: () -> Vector3?)
	if ok and typeof(direction) == "Vector3" then
		local flat = Vector3.new(direction.X, 0, direction.Z)
		if flat.Magnitude > 1e-3 then
			return flat.Unit
		end
	end
	return Vector3.zero
end

-- SkadiLogic (Shared/Champions, written by the Skadi port), once it exists and loads.
local skadiLogic: any = nil
local function getSkadiLogic(): any
	if skadiLogic == nil then
		local folder = Shared:FindFirstChild("Champions")
		local module = folder and folder:FindFirstChild("SkadiLogic")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			skadiLogic = if ok then result else false
		end
	end
	return skadiLogic or nil
end

local function statusActive(character: Model, status: string): boolean
	local endsAt = character:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow()
end

-- Turns the planar unit vector `from` toward `to` by at most maxAngle radians (KhepriService._turn).
local function turn(from: Vector3, to: Vector3, maxAngle: number): Vector3
	local a = math.atan2(from.Z, from.X)
	local b = math.atan2(to.Z, to.X)
	local d = (b - a + math.pi) % (2 * math.pi) - math.pi
	local n = a + math.clamp(d, -maxAngle, maxAngle)
	return Vector3.new(math.cos(n), 0, math.sin(n))
end

local function onCharacterAdded(character: Model)
	planarVelocity = Vector3.zero
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	-- Humanoid states run on the owning client, so they are disabled here.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
end

local function update(dt: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		planarVelocity = Vector3.zero
		rollHeading = Vector3.zero
		return
	end
	-- Dashes own the character's motion for their whole duration.
	if DashController.IsActive() or os.clock() < heldUntil then
		planarVelocity = Vector3.zero
		humanoid:Move(Vector3.zero, false)
		return
	end

	local moveSpeed = character:GetAttribute("MoveSpeed")
	local maxSpeed = math.max(if typeof(moveSpeed) == "number" then moveSpeed else Config.Movement.WalkSpeed, 0)
	planarVelocity = wantedMove() * maxSpeed
	local rollSpeed = character:GetAttribute("RollSpeed")
	if typeof(rollSpeed) == "number" and statusActive(character, "Rolling") then
		-- the ball keeps rolling, turning toward the cursor
		local want = AimController.GetAimDirection()
		if rollHeading.Magnitude < 0.5 then
			local look = character:GetPivot().LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			rollHeading = if flat.Magnitude > 0.01 then flat.Unit else want
		end
		local rollTurn = character:GetAttribute("RollTurn")
		rollHeading = turn(rollHeading, want, (if typeof(rollTurn) == "number" then rollTurn else 2.6) * dt)
		planarVelocity = rollHeading * rollSpeed
	else
		rollHeading = Vector3.zero
		local SkadiLogic = getSkadiLogic()
		if SkadiLogic and SkadiLogic.GroundVelocity then
			planarVelocity = SkadiLogic.GroundVelocity(character, planarVelocity, dt)
		end
	end
	local speed = planarVelocity.Magnitude

	if speed < 0.05 then
		planarVelocity = Vector3.zero
		humanoid:Move(Vector3.zero, false)
	else
		humanoid.WalkSpeed = speed
		humanoid:Move(planarVelocity / speed, false)
	end
end

-- Stops the character on this frame for `duration` seconds, for a root the server applies a moment later
-- (a Burrow surfacing), so we stop where we pressed rather than a ping further on.
function MovementController.Hold(duration: number)
	heldUntil = math.max(heldUntil, os.clock() + duration)
end

-- Installs (or clears, nil) a source of a planar move direction used while no movement input is held.
function MovementController.SetMoveOverride(source: (() -> Vector3?)?)
	moveOverride = source
end

function MovementController.GetPlanarVelocity(): Vector3
	return planarVelocity
end

-- Khepri's Rolling Sun: the direction the ball is rolling (the body faces it), or nil when not rolling.
function MovementController.GetRollHeading(): Vector3?
	return if rollHeading.Magnitude > 0.5 then rollHeading else nil
end

function MovementController.Start()
	player.CharacterAdded:Connect(onCharacterAdded)
	if player.Character then
		task.spawn(onCharacterAdded, player.Character)
	end
	AimController.SetRollHeadingSource(MovementController.GetRollHeading)
	RunService:BindToRenderStep("ArenaMovement", Enum.RenderPriority.Input.Value + 1, update)
end

return MovementController
