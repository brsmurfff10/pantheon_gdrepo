-- Server-authoritative displacement of combatants (knockback). For player characters the server
-- temporarily takes network ownership so the victim's client cannot ignore the push, then hands
-- ownership back and resynchronises movement validation at the landing point.
-- With a driver (the player who caused it), the push is lent to that player's client instead
-- ("DrivePush", DashController), so on their screen it starts with no network delay; the server
-- then checks the target ended up where the push should have left them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local MovementValidationService = require(script.Parent.MovementValidationService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local ForcedMovementService = {}

local tokens: { [Model]: number } = {}

-- Pushes `target` along a planar unit `direction` by up to `distance` studs (wall-clamped) over
-- `duration` seconds. A newer push on the same target supersedes an older one. `source` (the combatant
-- behind a knockback, pull or carry; nil credits nobody) is credited with a disable for the scoreboard.
function ForcedMovementService.Push(target: Model, direction: Vector3, distance: number, duration: number, driver: Player?, source: Model?)
	local combatant = CombatService.Get(target)
	if not combatant or not combatant.Alive then
		return
	end
	if CharacterStateService.Has(target, CombatTypes.Status.Unstoppable) then
		-- Khepri's Rolling Sun
		CombatEvent:FireAllClients("Immune", { Target = target })
		return
	end
	local root = combatant.Root
	local origin = root.Position
	local destination = ArenaQuery.ResolveSweep(origin, direction, distance, Config.Combat.CharacterRadius)
	local travel = Vector3.new(destination.X - origin.X, 0, destination.Z - origin.Z)
	if travel.Magnitude < 0.2 then
		return
	end
	if source then
		CombatService.RecordDisable(source, target, duration)
	end

	local token = (tokens[target] or 0) + 1
	tokens[target] = token

	MovementValidationService.Suspend(target, duration + 0.5)
	if driver and driver.Parent and not root.Anchored then
		root:SetNetworkOwner(driver)
		CombatEvent:FireClient(driver, "DrivePush", { Target = target, Velocity = travel / duration, Duration = duration })
		CombatEvent:FireAllClients("ForcedMovement", { Target = target, From = origin, To = destination, Duration = duration })
		task.delay(duration + 0.2, function()
			if tokens[target] ~= token or not root.Parent then
				return
			end
			tokens[target] = nil
			local now = root.Position
			if Vector3.new(now.X - destination.X, 0, now.Z - destination.Z).Magnitude > 2 then
				-- the driving client left them somewhere implausible: put them where the push ends
				combatant.Model:PivotTo(CFrame.new(destination.X, now.Y, destination.Z) * root.CFrame.Rotation)
			end
			root.AssemblyLinearVelocity = Vector3.new(0, root.AssemblyLinearVelocity.Y, 0)
			if not root.Anchored then
				root:SetNetworkOwner(combatant.Player)
			end
			MovementValidationService.Resync(target)
		end)
		return
	end
	if combatant.Player then
		root:SetNetworkOwner(nil)
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "KnockbackAttachment"
	attachment.Parent = root
	local mover = Instance.new("LinearVelocity")
	mover.Name = "KnockbackVelocity"
	mover.Attachment0 = attachment
	mover.RelativeTo = Enum.ActuatorRelativeTo.World
	mover.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	mover.PrimaryTangentAxis = Vector3.xAxis
	mover.SecondaryTangentAxis = Vector3.zAxis
	local velocity = travel / duration
	mover.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
	mover.MaxForce = math.huge
	mover.Parent = root

	CombatEvent:FireAllClients("ForcedMovement", { Target = target, From = origin, To = destination, Duration = duration })

	task.delay(duration, function()
		mover:Destroy()
		attachment:Destroy()
		if tokens[target] ~= token or not root.Parent then
			return
		end
		tokens[target] = nil
		root.AssemblyLinearVelocity = Vector3.new(0, root.AssemblyLinearVelocity.Y, 0)
		if combatant.Player and combatant.Player.Parent and not root.Anchored then
			root:SetNetworkOwner(combatant.Player)
		end
		MovementValidationService.Resync(target)
	end)
end

-- Ends any server-driven movement of `target` at once (an AI bot's dash stopping at the enemy it met).
-- Pushes lent to a client (DrivePush) are left to that client.
function ForcedMovementService.Stop(target: Model)
	local combatant = CombatService.Get(target)
	if not combatant then
		return
	end
	local root = combatant.Root
	local stopped = false
	for _, child in root:GetChildren() do
		if child.Name == "KnockbackVelocity" or child.Name == "KnockbackAttachment" then
			child:Destroy()
			stopped = true
		end
	end
	if stopped then
		tokens[target] = nil
		root.AssemblyLinearVelocity = Vector3.new(0, root.AssemblyLinearVelocity.Y, 0)
		MovementValidationService.Resync(target)
	end
end

return ForcedMovementService
