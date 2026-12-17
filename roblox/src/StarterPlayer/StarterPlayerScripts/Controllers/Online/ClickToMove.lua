-- Click-to-move: the "Click" control scheme (ONLINE.md "Camera and controls"; the player attribute ControlScheme,
-- saved by SettingsService and toggled in Settings). In the default "Action" scheme this module does nothing at all:
-- it claims no input and installs hooks that always fall through.
--
-- In Click mode, with a mouse:
--   * hold LMB on the ground: walk toward the cursor (the goal follows it while held; releasing finishes the walk).
--     A straight line when nothing collidable is in the way, else PathfindingService waypoints;
--   * LMB on an enemy combatant (tag Combatant, another TeamId, alive, not invisible): walk into the Primary's
--     reach, then cast Primary at it (and keep attacking while the button is held; once after a click);
--   * WASD still moves and cancels the click goal; RMB stays Secondary, abilities stay on Q / E / R / Space.
-- A ring marks the goal on the ground (red under an attacked enemy).
--
-- It plugs into the engine through three small hooks instead of driving the Humanoid itself, so dashes, roots,
-- Skadi's ice and the server's speed checks all apply as for the keys:
--   MovementController.SetMoveOverride (the direction to walk while no key is held),
--   AbilityController.SetMouseClaim (LMB is ours, not the Primary, in Click mode),
--   AimController.SetAimOverride (aim at the attacked enemy).
-- Touch devices keep MobileControls (taps are not mouse clicks; the claim is off while the touch controls are up).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Geometry = require(Shared:WaitForChild("Util"):WaitForChild("Geometry"))

local Controllers = script.Parent.Parent
local MovementController = require(Controllers:WaitForChild("MovementController"))
local AbilityController = require(Controllers:WaitForChild("AbilityController"))
local AimController = require(Controllers:WaitForChild("AimController"))
local InputController = require(Controllers:WaitForChild("InputController"))

local ClickToMove = {}

local player = Players.LocalPlayer

local ARRIVE_DISTANCE = 1.2 -- studs (planar) from the goal or a waypoint that counts as there
local WAYPOINT_DISTANCE = 2
local AGENT_RADIUS = 1.6 -- the clear-line sweep and the path agent
local CLEAR_CHECK_INTERVAL = 0.1 -- s between straight-line checks
local REPATH_INTERVAL = 0.35 -- s between path computations at least
local REPATH_MOVE = 3 -- studs the goal must move before a new path
local STUCK_TIME = 0.8 -- s without progress before trying a path (or giving up on one)
local PICK_RADIUS = 3.5 -- studs round the clicked floor point that still pick an enemy
local MAX_ATTACK_REACH = 40 -- projectile Primaries walk at least this close
local DEFAULT_REACH = 7

local MARKER_GROUND = Color3.fromRGB(235, 235, 255)
local MARKER_ENEMY = Color3.fromRGB(255, 80, 70)

local goal: Vector3? = nil -- ground goal (planar use; Y is the floor under it)
local target: Model? = nil -- enemy being attacked
local holding = false -- LMB is held on the ground / enemy press
local holdKind: string? = nil -- "Ground" | "Enemy" for the current hold
local attackOnce = false -- a released click on an enemy: one attack, then done

-- straight line or path toward the current destination
local straightClear = true
local lastClearCheck = 0
local waypoints: { Vector3 }? = nil
local waypointIndex = 1
local pathGoal: Vector3? = nil
local lastPathAt = -math.huge
local pathSerial = 0
local computing = false
local progressFrom: Vector3? = nil
local progressAt = 0

local marker: Part? = nil

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function planarDistance(a: Vector3, b: Vector3): number
	return flat(a - b).Magnitude
end

local mobileControls: any = nil
local function touchControlsUp(): boolean
	if mobileControls == nil then
		local module = Controllers:FindFirstChild("MobileControls")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		mobileControls = if ok then result else false
	end
	if mobileControls and type(mobileControls.IsActive) == "function" then
		local ok, up = pcall(mobileControls.IsActive)
		return ok and up == true
	end
	return false
end

-- Click mode is on (and usable with a mouse). Only in the world (InWorld): arena PvP, the lobby and Trials keep
-- the Action scheme, so ranked play never mixes control schemes.
local function clickMode(): boolean
	return player:GetAttribute("ControlScheme") == "Click" and player:GetAttribute("InWorld") == true and not touchControlsUp()
end

local function statusActive(model: Model, status: string): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow()
end

local function myRoot(): (Model?, BasePart?)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not root or not root:IsA("BasePart") then
		return nil, nil
	end
	local health = character:GetAttribute("Health")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if (typeof(health) == "number" and health <= 0) or (humanoid and humanoid.Health <= 0) then
		return nil, nil
	end
	return character, root
end

-- The floor height under the character (walkable ground is flat; the root rides HipHeight + half its size above it).
local function floorY(character: Model, root: BasePart): number
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local hip = if humanoid then humanoid.HipHeight else 2
	return root.Position.Y - hip - root.Size.Y / 2
end

local function isEnemy(model: Instance?): boolean
	if not model or not model:IsA("Model") or not CollectionService:HasTag(model, "Combatant") then
		return false
	end
	local character = player.Character
	if model == character then
		return false
	end
	local myTeam = character and character:GetAttribute("TeamId")
	if myTeam ~= nil and model:GetAttribute("TeamId") == myTeam then
		return false
	end
	local health = model:GetAttribute("Health")
	if typeof(health) == "number" and health <= 0 then
		return false
	end
	return not statusActive(model, "Invisible")
end

local function combatantOf(instance: Instance?): Model?
	local node = instance
	while node and node ~= workspace do
		if node:IsA("Model") and CollectionService:HasTag(node, "Combatant") then
			return node
		end
		node = node.Parent
	end
	return nil
end

local function rootPosition(model: Model): Vector3
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else model:GetPivot().Position
end

-- Raycast params that see only collidable world geometry (no combatants, no own effects).
local function worldParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	for _, model in CollectionService:GetTagged("Combatant") do
		table.insert(exclude, model)
	end
	if player.Character then
		table.insert(exclude, player.Character)
	end
	if marker then
		table.insert(exclude, marker)
	end
	params.FilterDescendantsInstances = exclude
	params.RespectCanCollide = true
	return params
end

-- What is under the cursor: an enemy combatant, and the floor point (on the plane at the character's floor height).
local function pick(character: Model, root: BasePart): (Model?, Vector3?)
	local camera = workspace.CurrentCamera
	if not camera then
		return nil, nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	local y = floorY(character, root)
	local ground = Geometry.IntersectRayWithPlaneY(ray.Origin, ray.Direction, y)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
	local model = hit and combatantOf(hit.Instance)
	if model and isEnemy(model) then
		return model, ground
	end
	-- forgiving: the nearest enemy round the clicked floor point
	if ground then
		local best, bestDistance = nil, PICK_RADIUS
		for _, other in CollectionService:GetTagged("Combatant") do
			if isEnemy(other) then
				local d = planarDistance(rootPosition(other), ground)
				if d < bestDistance then
					best, bestDistance = other, d
				end
			end
		end
		if best then
			return best, ground
		end
	end
	return nil, ground
end

-- How close (root to root, planar) the Primary needs us to be.
local function attackReach(): number
	-- the Primary in the hero's loadout (Shared/Loadout through AbilityController)
	local definition = AbilityController.SlotDefinition("Primary")
	if not definition then
		return DEFAULT_REACH
	end
	local range: number? = nil
	local combo = definition.Combo
	local first = combo and combo.Steps and combo.Steps[1]
	if definition.Cone then
		range = definition.Cone.Range
	elseif first and first.Cone then
		range = first.Cone.Range
	elseif definition.Projectile then
		range = definition.Projectile.Range
	elseif typeof(definition.Range) == "number" then
		range = definition.Range
	elseif definition.Dash then
		range = definition.Dash.Distance
	end
	if typeof(range) ~= "number" then
		return DEFAULT_REACH
	end
	return math.clamp(range * 0.85, 2.5, MAX_ATTACK_REACH)
end

----------------------------------------------------------------------------------------------------
-- Marker
----------------------------------------------------------------------------------------------------

local function getMarker(): Part
	if marker and marker.Parent then
		return marker
	end
	local part = Instance.new("Part")
	part.Name = "ClickMoveMarker"
	part.Shape = Enum.PartType.Cylinder
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Size = Vector3.new(0.06, 2.2, 2.2)
	part.Transparency = 1
	part.Parent = workspace
	marker = part
	return part
end

local function showMarker(point: Vector3?, color: Color3)
	if not point then
		if marker then
			marker.Transparency = 1
		end
		return
	end
	local part = getMarker()
	-- a soft pulse so it reads as a goal, not decor
	local pulse = 0.5 + 0.5 * math.sin(os.clock() * 8)
	local size = 2 + 0.35 * pulse
	part.Size = Vector3.new(0.06, size, size)
	part.Color = color
	part.Transparency = 0.35 + 0.2 * pulse
	part.CFrame = CFrame.new(point + Vector3.new(0, 0.08, 0)) * CFrame.Angles(0, 0, math.rad(90))
end

----------------------------------------------------------------------------------------------------
-- Steering
----------------------------------------------------------------------------------------------------

local function clearRoute()
	waypoints = nil
	waypointIndex = 1
	pathGoal = nil
	pathSerial += 1
	computing = false
	straightClear = true
	lastClearCheck = 0
	progressFrom = nil
end

local function stop()
	goal = nil
	target = nil
	holding = false
	holdKind = nil
	attackOnce = false
	clearRoute()
	AimController.SetAimOverride(nil)
end

-- Whether a body of AGENT_RADIUS can walk straight from `from` to `to` (collidable geometry only).
local function lineClear(root: BasePart, to: Vector3): boolean
	local from = root.Position
	local offset = flat(to - from)
	local length = offset.Magnitude - AGENT_RADIUS
	if length <= 0.1 then
		return true
	end
	return workspace:Spherecast(from, AGENT_RADIUS, offset.Unit * length, worldParams()) == nil
end

local function computePath(root: BasePart, to: Vector3)
	if computing then
		return
	end
	computing = true
	lastPathAt = os.clock()
	pathSerial += 1
	local serial = pathSerial
	local from = root.Position
	task.spawn(function()
		local path = PathfindingService:CreatePath({
			AgentRadius = AGENT_RADIUS,
			AgentHeight = 5,
			AgentCanJump = false,
			AgentCanClimb = false,
			WaypointSpacing = 4,
		})
		local ok = pcall(function()
			path:ComputeAsync(from, to)
		end)
		if serial ~= pathSerial then
			return -- superseded (a new goal, or stopped)
		end
		computing = false
		if ok and path.Status == Enum.PathStatus.Success then
			local points = {}
			for _, waypoint in path:GetWaypoints() do
				table.insert(points, waypoint.Position)
			end
			waypoints = points
			waypointIndex = 1
			pathGoal = to
		else
			-- no way round: walk straight at it (we slide along whatever is in the way)
			waypoints = nil
			pathGoal = to
		end
	end)
end

-- The planar direction to walk toward `destination` this frame (zero once within `stopAt`).
local function steer(root: BasePart, destination: Vector3, stopAt: number): Vector3
	local position = root.Position
	if planarDistance(position, destination) <= stopAt then
		clearRoute()
		return Vector3.zero
	end
	local clock = os.clock()

	-- stuck: no progress for a while (a wall the line check missed, or a bad path)
	if not progressFrom or planarDistance(position, progressFrom) > 0.75 then
		progressFrom = position
		progressAt = clock
	elseif clock - progressAt > STUCK_TIME then
		progressFrom = position
		progressAt = clock
		if waypoints then
			waypoints = nil -- the path didn't get us anywhere either: go straight and let it slide
			straightClear = true
		else
			straightClear = false
			computePath(root, destination)
		end
	end

	if clock - lastClearCheck >= CLEAR_CHECK_INTERVAL then
		lastClearCheck = clock
		local clear = lineClear(root, destination)
		if clear then
			straightClear = true
			waypoints = nil
		elseif straightClear then
			straightClear = false
		end
	end

	if not straightClear then
		local stale = pathGoal == nil or planarDistance(pathGoal :: Vector3, destination) > REPATH_MOVE
		local spent = waypoints ~= nil and waypointIndex > #(waypoints :: { Vector3 })
		if (stale or spent) and clock - lastPathAt >= REPATH_INTERVAL then
			computePath(root, destination)
		end
		local points = waypoints
		if points then
			while waypointIndex <= #points and planarDistance(position, points[waypointIndex]) <= WAYPOINT_DISTANCE do
				waypointIndex += 1
			end
			local next = points[waypointIndex]
			if next then
				local direction = flat(next - position)
				if direction.Magnitude > 1e-3 then
					return direction.Unit
				end
			end
		end
	end
	local direction = flat(destination - position)
	return if direction.Magnitude > 1e-3 then direction.Unit else Vector3.zero
end

----------------------------------------------------------------------------------------------------
-- Frame
----------------------------------------------------------------------------------------------------

local wantDirection = Vector3.zero -- what the move override hands MovementController this frame

local function update()
	wantDirection = Vector3.zero
	if not clickMode() then
		if goal or target then
			stop()
		end
		showMarker(nil, MARKER_GROUND)
		return
	end
	local character, root = myRoot()
	if not character or not root then
		if goal or target then
			stop()
		end
		showMarker(nil, MARKER_GROUND)
		return
	end
	-- keys win, and cancel the click goal so it doesn't resume when they're released
	if InputController.GetMoveVector() ~= Vector3.zero then
		if goal or target then
			stop()
		end
		showMarker(nil, MARKER_GROUND)
		return
	end

	if holding and holdKind == "Ground" then
		local _, ground = pick(character, root)
		if ground then
			goal = ground
		end
	end

	if target then
		if not target.Parent or not isEnemy(target) then
			stop()
			showMarker(nil, MARKER_GROUND)
			return
		end
		local enemyAt = rootPosition(target)
		local reach = attackReach()
		local floor = floorY(character, root)
		showMarker(Vector3.new(enemyAt.X, floor, enemyAt.Z), MARKER_ENEMY)
		if planarDistance(root.Position, enemyAt) > reach then
			wantDirection = steer(root, Vector3.new(enemyAt.X, floor, enemyAt.Z), reach)
		else
			clearRoute()
			AimController.Refresh()
			local fired = AbilityController.TryCast("Primary")
			if fired and attackOnce and not holding then
				stop()
			end
		end
		return
	end

	if goal then
		local destination = goal :: Vector3
		showMarker(destination, MARKER_GROUND)
		wantDirection = steer(root, destination, ARRIVE_DISTANCE)
		if wantDirection == Vector3.zero and not holding then
			stop()
			showMarker(nil, MARKER_GROUND)
		end
		return
	end
	showMarker(nil, MARKER_GROUND)
end

local function onPress()
	local character, root = myRoot()
	if not character or not root then
		return
	end
	local enemy, ground = pick(character, root)
	clearRoute()
	holding = true
	if enemy then
		holdKind = "Enemy"
		goal = nil
		target = enemy
		attackOnce = false
		AimController.SetAimOverride(function()
			local current = target
			return if current and current.Parent then rootPosition(current) else nil
		end)
	elseif ground then
		holdKind = "Ground"
		target = nil
		goal = ground
		AimController.SetAimOverride(nil)
	end
end

local function onRelease()
	holding = false
	if holdKind == "Enemy" and target then
		attackOnce = true -- finish walking in and swing once
	end
	holdKind = nil
end

function ClickToMove.Start()
	MovementController.SetMoveOverride(function(): Vector3?
		return if wantDirection ~= Vector3.zero then wantDirection else nil
	end)
	AbilityController.SetMouseClaim(clickMode)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or input.UserInputType ~= Enum.UserInputType.MouseButton1 or not clickMode() then
			return
		end
		onPress()
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			onRelease()
		end
	end)
	player.CharacterAdded:Connect(stop)
	for _, attribute in { "ControlScheme", "InWorld" } do
		player:GetAttributeChangedSignal(attribute):Connect(function()
			if not clickMode() then
				stop()
			end
		end)
	end
	-- before MovementController reads the override (Input + 1), after the camera's last frame
	RunService:BindToRenderStep("ClickToMove", Enum.RenderPriority.Input.Value, update)
end

return ClickToMove
