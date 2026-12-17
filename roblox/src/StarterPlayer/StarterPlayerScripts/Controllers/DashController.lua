-- Client-predicted dash motion. Runs immediately on input for responsiveness; the server
-- independently resolves the same wall-clamped endpoint and validates the resulting movement.
-- Phases: Startup (rooted) -> Active (driven by LinearVelocity, or an instant relocation for
-- Teleport dashes) -> Recovery (rooted).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Geometry = require(Shared.Util:WaitForChild("Geometry"))
local ArenaQuery = require(Shared.Util:WaitForChild("ArenaQuery"))
local Signal = require(Shared.Util:WaitForChild("Signal"))

local CombatEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("CombatEvent")

local DashController = {}
-- (definition, origin, destination): fired on press, so the caster's own wind-up effects need not
-- wait for the server's Dash event.
DashController.Started = Signal.new()
-- (definition, enemy, direction): a colliding dash (Dash.Collide without Carry) reached the enemy it
-- stops at, so the impact can show immediately; the server confirms the hit a moment later. Such a
-- dash sweeps each frame's stretch of its path against the enemies as shown, so it meets one that
-- walks into the way and runs past one that walked out of it (the server sweeps the same way).
DashController.Collided = Signal.new()

local player = Players.LocalPlayer
local active = false

-- Champion shared logic (Shared/Champions/<Name>Logic, written by the champion ports), or nil until it
-- exists or if it fails to load. Successful loads are cached.
local logicCache: { [string]: any } = {}
local function championLogic(name: string): any
	if logicCache[name] then
		return logicCache[name]
	end
	local folder = Shared:FindFirstChild("Champions")
	local module = folder and folder:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok then
		logicCache[name] = result
		return result
	end
	return nil
end
local token = 0

local function isStunnedOrDead(character: Model): boolean
	if (character:GetAttribute("Health") or 0) <= 0 then
		return true
	end
	for _, status in { "Status_Stunned", "Status_Petrified", "Status_Gilded" } do
		local endsAt = character:GetAttribute(status)
		if typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow() then
			return true
		end
	end
	return false
end

function DashController.IsActive(): boolean
	return active
end

-- Client-side mirror of the server's enemy test, from replicated attributes.
local function isLivingEnemy(model: Model): boolean
	local myTeam = player.Character and player.Character:GetAttribute("TeamId")
	return model ~= player.Character
		and model:GetAttribute("TeamId") ~= myTeam
		and (model:GetAttribute("Health") or 0) > 0
end

-- Moves an enemy whose physics the server lent this client (Carry, Collide knockback, and pushes it
-- asks this client to drive with "DrivePush", e.g. Cinder Chain's pull) at a planar velocity for
-- `duration` seconds.
local function pushEnemy(enemyRoot: BasePart, velocity: Vector3, duration: number)
	local enemyAttachment = Instance.new("Attachment")
	enemyAttachment.Name = "PushAttachment"
	enemyAttachment.Parent = enemyRoot
	local push = Instance.new("LinearVelocity")
	push.Name = "PushVelocity"
	push.Attachment0 = enemyAttachment
	push.RelativeTo = Enum.ActuatorRelativeTo.World
	push.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	push.PrimaryTangentAxis = Vector3.xAxis
	push.SecondaryTangentAxis = Vector3.zAxis
	push.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
	push.MaxForce = math.huge
	push.Parent = enemyRoot
	task.delay(duration, function()
		push:Destroy()
		enemyAttachment:Destroy()
		if enemyRoot.Parent then
			enemyRoot.AssemblyLinearVelocity = Vector3.new(0, enemyRoot.AssemblyLinearVelocity.Y, 0)
		end
	end)
end

local function teleport(root: BasePart, destination: Vector3)
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = CFrame.new(destination.X, root.Position.Y, destination.Z) * root.CFrame.Rotation
end

function DashController.Execute(definition, direction: Vector3, aimPoint: Vector3)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not character or not root then
		return
	end
	local origin = root.Position
	-- Lyra's Waltz: with an ally by the cursor it is a swap the server performs (a teleport after the twirl),
	-- so nothing is predicted; with no partner it is the plain dash below (the server agrees).
	if definition.Waltz then
		local LyraLogic = championLogic("LyraLogic")
		if LyraLogic and LyraLogic.WaltzPartner and LyraLogic.WaltzPartner(character, origin, aimPoint, definition) ~= nil then
			return
		end
	end
	-- Tamamo's Swap Step with her Mirror Fox alive: the server swaps them, nothing predicted.
	if definition.SwapStep then
		local TamamoLogic = championLogic("TamamoLogic")
		if TamamoLogic and TamamoLogic.LiveClone and TamamoLogic.LiveClone(character) ~= nil then
			return
		end
	end
	-- Skadi: a Glide from ice goes further, Avalanche Step goes away from the cursor (the server resolves
	-- the same).
	local SkadiLogic = if definition.Glide then championLogic("SkadiLogic") else nil
	if SkadiLogic and SkadiLogic.DashDefinition then
		definition = SkadiLogic.DashDefinition(definition, character, origin)
	end
	if definition.Dash.Away then
		direction = -direction
		aimPoint = origin + direction * definition.Dash.Distance
	end
	local dash = definition.Dash
	local sweeping = dash.Collide ~= nil and not dash.Collide.Carry and not dash.Teleport
	local destination, collided, carried
	local AriadneLogic = if dash.Swing then championLogic("AriadneLogic") else nil
	if AriadneLogic and AriadneLogic.Swing then
		-- Ariadne's thread swing: the arc's end, resolved the way the server does
		destination = AriadneLogic.Swing(character, definition, origin, direction, aimPoint).Destination
	elseif sweeping then
		destination = ArenaQuery.ResolveDash(definition, origin, direction, aimPoint, Config.Combat.CharacterRadius)
	else
		destination, collided, carried = ArenaQuery.ResolveCollidingDash(
			definition,
			origin,
			direction,
			aimPoint,
			Config.Combat.CharacterRadius,
			Config.Combat.HitboxRadius,
			isLivingEnemy
		)
	end

	token += 1
	local myToken = token
	active = true
	DashController.Started:Fire(definition, origin, destination)

	task.spawn(function()
		task.wait(dash.Startup)
		if myToken ~= token then
			return
		end

		if dash.Teleport then
			if not isStunnedOrDead(character) then
				teleport(root, destination)
			end
			task.wait(dash.Recovery)
			if myToken == token then
				active = false
			end
			return
		end

		local duration = ArenaQuery.DashDuration(definition, origin, destination)
		local planar = Geometry.Flatten(destination - root.Position)
		local velocity = planar / duration
		local attachment = Instance.new("Attachment")
		attachment.Name = "DashAttachment"
		attachment.Parent = root
		local mover = Instance.new("LinearVelocity")
		mover.Name = "DashVelocity"
		mover.Attachment0 = attachment
		mover.RelativeTo = Enum.ActuatorRelativeTo.World
		mover.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		mover.PrimaryTangentAxis = Vector3.xAxis
		mover.SecondaryTangentAxis = Vector3.zAxis
		mover.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
		mover.MaxForce = math.huge
		mover.Parent = root

		-- Carry: when Bront reaches the enemy, push them ahead at the same velocity. The server lends
		-- this client the enemy's physics for the dash, so this is what everyone sees.
		if collided and carried and carried.Travel > 0.3 then
			local enemyRoot = collided:FindFirstChild("HumanoidRootPart") :: BasePart?
			local speed = planar.Magnitude / duration
			task.delay(carried.Contact / math.max(speed, 0.01), function()
				if myToken ~= token or not enemyRoot or not enemyRoot.Parent then
					return
				end
				pushEnemy(enemyRoot, velocity, carried.Travel / math.max(speed, 0.01))
			end)
		end

		local reach = Config.Combat.HitboxRadius + Config.Combat.CharacterRadius * 0.5
		local heading = if planar.Magnitude > 0.01 then planar.Unit else direction
		local last = root.Position
		local elapsed = 0
		while elapsed < duration and myToken == token and not isStunnedOrDead(character) do
			elapsed += RunService.Heartbeat:Wait()
			if sweeping and myToken == token then
				local step = Geometry.Flatten(root.Position - last).Magnitude
				local enemy, at = ArenaQuery.FirstCombatantOnPath(last, heading, step, reach, isLivingEnemy)
				if enemy and at then
					-- stop just short of them; the server strikes and knocks them back (DrivePush)
					local contact = last + heading * math.max(at - 0.2, 0)
					root.CFrame = CFrame.new(contact.X, root.Position.Y, contact.Z) * root.CFrame.Rotation
					DashController.Collided:Fire(definition, enemy, heading)
					break
				end
				last = root.Position
			end
		end
		mover:Destroy()
		attachment:Destroy()
		if root.Parent then
			root.AssemblyLinearVelocity = Vector3.new(0, root.AssemblyLinearVelocity.Y, 0)
		end

		task.wait(dash.Recovery)
		if myToken == token then
			active = false
		end
	end)
end

function DashController.Start()
	player.CharacterAdded:Connect(function()
		token += 1
		active = false
	end)
	CombatEvent.OnClientEvent:Connect(function(kind: string, data)
		if kind ~= "DrivePush" then
			return
		end
		local targetRoot = data.Target and data.Target:FindFirstChild("HumanoidRootPart") :: BasePart?
		if targetRoot then
			pushEnemy(targetRoot, data.Velocity, data.Duration)
		end
	end)
end

return DashController
