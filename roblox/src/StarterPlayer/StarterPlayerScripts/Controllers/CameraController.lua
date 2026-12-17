--!strict
-- Fixed-yaw elevated camera that follows the local character with exponential smoothing.
-- Locked (default) it stays centred on the character; with the "Free Look Camera" setting on (player attribute
-- FreeLookCamera) it pans toward the cursor by the cursor's offset from the screen centre. The CameraLock key flips
-- that setting (and saves it). Narrow aspect ratios
-- pull the camera back so the horizontal field of view never shrinks below the 16:9 reference.
-- While the local character is dead in a match, the camera spectates a living teammate.
-- SetOverride hands the camera to another shot (the main menu backdrop) until cleared.
-- Config.Camera.Zoom scales the follow offset (0.9 = the in-game view 10% closer than the old one).
-- Shake(intensity, duration, direction?) adds a decaying screen shake on top of the follow view (never on an
-- override shot), scaled by the local player's "ScreenShake" attribute (0..1, false = off; default 1).
-- Yaw by context (ONLINE.md "Camera and controls"): while the local player's "InWorld" attribute is true the follow
-- view turns Config.Camera.WorldYaw degrees about the focus and narrows to WorldFieldOfView (pulled back so the
-- framing at the focus is unchanged); elsewhere it is yaw 0 and FieldOfView, bit-for-bit the old arena view. Changes
-- ease over ContextEaseTime. The cursor look-ahead and directional shakes are turned by the yaw, so they still
-- follow the screen. GetYaw() is the current (eased) yaw in degrees, for camera-relative controls.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))

local CameraController = {}

local settings = Config.Camera
local player = Players.LocalPlayer
local focus: Vector3? = nil
local followedRoot: BasePart? = nil
local unlocked = settings.UnlockedByDefault
local override: ((dt: number) -> (CFrame, number))? = nil

-- Context easing: the view eases from `easeFrom` to the context's yaw / FOV over ContextEaseTime (smoothstep).
-- At rest it holds the target values exactly, so the arena (yaw 0, FieldOfView) is the unchanged old view.
local EASE_TIME = (settings :: any).ContextEaseTime or 0.4
local currentYaw = 0 -- degrees
local currentFov = settings.FieldOfView
local easeFrom = { Yaw = 0, Fov = settings.FieldOfView }
local easeTarget = { Yaw = 0, Fov = settings.FieldOfView }
local easeStartedAt = -math.huge
local orthographicOn = false -- whether we switched the camera to the (Studio beta) orthographic projection
local orthographicBroken = false -- the API isn't there (or refused): stay perspective

-- Screen shake: each shake decays (quadratically) over its duration; the offsets are summed, in screen space.
type Shake = { Intensity: number, Duration: number, StartedAt: number, Seed: number, Direction: Vector3? }
local shakes: { Shake } = {}
local MAX_SHAKES = 8
local MAX_OFFSET = 2.5 -- studs
local SHAKE_FREQUENCY = 22 -- noise samples per second

-- Cursor offset from the screen centre as -1..1 per axis, with a small dead zone.
local function cursorOffset(camera: Camera): Vector2
	local viewport = camera.ViewportSize
	local half = viewport / 2
	if half.X < 1 or half.Y < 1 then
		return Vector2.zero
	end
	local mouse = UserInputService:GetMouseLocation()
	local function axis(value: number): number
		local magnitude = math.clamp(math.abs(value), 0, 1)
		local scaled = math.max(magnitude - settings.LookAheadDeadzone, 0) / (1 - settings.LookAheadDeadzone)
		return math.sign(value) * scaled
	end
	return Vector2.new(axis((mouse.X - half.X) / half.X), axis((mouse.Y - half.Y) / half.Y))
end

function CameraController.IsUnlocked(): boolean
	return unlocked
end

-- The "Free Look Camera" setting (GraphicsSettings mirrors it to this local attribute); Config default until loaded.
local function syncUnlocked()
	local setting = player:GetAttribute("FreeLookCamera")
	unlocked = if typeof(setting) == "boolean" then setting else settings.UnlockedByDefault
end

local function isDead(model: Model): boolean
	local health = model:GetAttribute("Health")
	return typeof(health) == "number" and health <= 0
end

-- Root to follow, and whether it is our own character (only our own leans toward the cursor).
local function getSubject(): (BasePart?, boolean)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and not isDead(character :: Model) then
		return root, true
	end
	local team = player:GetAttribute("MatchTeam")
	if team then
		for _, model in CollectionService:GetTagged("Combatant") do
			local allyRoot = model:FindFirstChild("HumanoidRootPart")
			if model ~= character and model:GetAttribute("TeamId") == team and not isDead(model) and allyRoot then
				return allyRoot :: BasePart, false
			end
		end
	end
	return root, true
end

local function shakeScale(): number
	local setting = player:GetAttribute("ScreenShake")
	if setting == false then
		return 0
	elseif typeof(setting) == "number" then
		return math.clamp(setting, 0, 1)
	end
	return 1
end

-- The summed screen-space offset (x right, y up, in studs) of the running shakes.
local function shakeOffset(): Vector2
	if #shakes == 0 then
		return Vector2.zero
	end
	local now = os.clock()
	local x, y = 0, 0
	for i = #shakes, 1, -1 do
		local shake = shakes[i]
		local t = (now - shake.StartedAt) / shake.Duration
		if t >= 1 then
			table.remove(shakes, i)
		else
			local strength = shake.Intensity * (1 - t) * (1 - t)
			local direction = shake.Direction
			if direction then
				-- a directional nudge: a quick push along the hit, springing back (world X/Z -> screen x/y,
				-- turned back by the camera yaw so it pushes the way the hit went on screen)
				local push = strength * math.sin(math.min(t * 3, 1) * math.pi) * 1.4
				local dx, dz = direction.X, direction.Z
				if currentYaw ~= 0 then
					local local3 = CFrame.Angles(0, math.rad(currentYaw), 0):VectorToObjectSpace(direction)
					dx, dz = local3.X, local3.Z
				end
				x += dx * push
				y -= dz * push
			end
			local phase = (now - shake.StartedAt) * SHAKE_FREQUENCY
			x += math.noise(phase, shake.Seed, 0) * 2 * strength
			y += math.noise(shake.Seed, phase, 0) * 2 * strength
		end
	end
	local offset = Vector2.new(x, y) * shakeScale()
	if offset.Magnitude > MAX_OFFSET then
		offset = offset.Unit * MAX_OFFSET
	end
	return offset
end

-- Shakes the camera: intensity in studs of offset (0.2 small, 0.6 a big hit, 1+ a boss slam), duration in
-- seconds. With a direction (world, flattened) the shake also pushes the view along it once (hit-stop nudge).
function CameraController.Shake(intensity: number, duration: number, direction: Vector3?)
	if typeof(intensity) ~= "number" or typeof(duration) ~= "number" or intensity <= 0 or duration <= 0 then
		return
	end
	if shakeScale() <= 0 then
		return
	end
	local flat: Vector3? = nil
	if typeof(direction) == "Vector3" then
		local d = Vector3.new(direction.X, 0, direction.Z)
		if d.Magnitude > 1e-3 then
			flat = d.Unit
		end
	end
	if #shakes >= MAX_SHAKES then
		table.remove(shakes, 1)
	end
	table.insert(shakes, {
		Intensity = math.min(intensity, MAX_OFFSET),
		Duration = math.min(duration, 2),
		StartedAt = os.clock(),
		Seed = math.random() * 100,
		Direction = flat,
	})
end

-- The context's yaw and FOV: the world's while the local player is InWorld, the arena's everywhere else.
local function contextTarget(): (number, number)
	if player:GetAttribute("InWorld") == true then
		local yaw = (settings :: any).WorldYaw
		local fov = (settings :: any).WorldFieldOfView
		return (if typeof(yaw) == "number" then yaw else 0), (if typeof(fov) == "number" then fov else settings.FieldOfView)
	end
	return 0, settings.FieldOfView
end

local function updateContext()
	local yaw, fov = contextTarget()
	if yaw ~= easeTarget.Yaw or fov ~= easeTarget.Fov then
		easeFrom = { Yaw = currentYaw, Fov = currentFov }
		easeTarget = { Yaw = yaw, Fov = fov }
		easeStartedAt = os.clock()
	end
	local t = if EASE_TIME > 0 then math.clamp((os.clock() - easeStartedAt) / EASE_TIME, 0, 1) else 1
	if t >= 1 then
		currentYaw, currentFov = easeTarget.Yaw, easeTarget.Fov
	else
		local s = t * t * (3 - 2 * t)
		currentYaw = easeFrom.Yaw + (easeTarget.Yaw - easeFrom.Yaw) * s
		currentFov = easeFrom.Fov + (easeTarget.Fov - easeFrom.Fov) * s
	end
end

-- Switches the projection; the orthographic one only behind Config.Camera.WorldOrthographic (a Studio beta).
local function setOrthographic(camera: Camera, on: boolean, size: number?)
	if orthographicBroken or (not on and not orthographicOn) then
		return
	end
	local ok = pcall(function()
		local enum = (Enum :: any).ProjectionType
		;(camera :: any).ProjectionType = if on then enum.Orthographic else enum.Perspective
		if on and size then
			(camera :: any).OrthographicSize = size
		end
	end)
	if ok then
		orthographicOn = on
	else
		orthographicBroken = true
		orthographicOn = false
	end
end

local function update(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	updateContext()
	if override then
		table.clear(shakes)
		setOrthographic(camera, false)
		camera.CFrame, camera.FieldOfView = override(dt)
		return
	end
	camera.FieldOfView = currentFov

	local root, isOwn = getSubject()
	local target: Vector3
	if root then
		target = Vector3.new(root.Position.X, Config.Arena.FloorY, root.Position.Z)
		if isOwn and unlocked then
			-- At yaw 0 screen right is world +X and screen down is world +Z; other yaws turn that about Y.
			local offset = cursorOffset(camera)
			local pan = Vector3.new(offset.X * settings.LookAheadX, 0, offset.Y * settings.LookAheadZ)
			if currentYaw ~= 0 then
				pan = CFrame.Angles(0, math.rad(currentYaw), 0):VectorToWorldSpace(pan)
			end
			target += pan
		end
	else
		target = focus or Vector3.new(0, Config.Arena.FloorY, 0)
	end

	-- Snap on (re)spawn instead of sweeping across the map.
	if root ~= followedRoot or focus == nil then
		followedRoot = root
		focus = target
	else
		focus = (focus :: Vector3):Lerp(target, 1 - math.exp(-settings.FollowStiffness * dt))
	end

	local viewport = camera.ViewportSize
	local aspect = viewport.X / math.max(viewport.Y, 1)
	local distanceScale = math.max(1, settings.ReferenceAspect / aspect)
	local zoom = (settings :: any).Zoom
	local playerZoom = player:GetAttribute("CameraZoom") -- settings window: Camera Distance (0.8..1.5)
	local offset = Vector3.new(0, settings.Height, settings.BackOffset) * distanceScale * (if typeof(zoom) == "number" then zoom else 0.9)
		* (if typeof(playerZoom) == "number" then math.clamp(playerZoom, 0.6, 1.5) else 1)
	local worldZoom = (settings :: any).WorldZoom
	if typeof(worldZoom) == "number" and player:GetAttribute("InWorld") == true then
		offset *= worldZoom
	end
	-- the visible height at the focus, as the arena camera frames it (for the orthographic size)
	local frameHeight = 2 * offset.Magnitude * math.tan(math.rad(settings.FieldOfView) / 2)
	if currentFov ~= settings.FieldOfView then
		-- a narrower FOV pulls back so the framing at the focus stays the same
		offset *= math.tan(math.rad(settings.FieldOfView) / 2) / math.tan(math.rad(currentFov) / 2)
	end
	if currentYaw ~= 0 then
		offset = CFrame.Angles(0, math.rad(currentYaw), 0):VectorToWorldSpace(offset)
	end
	local wantOrthographic = (settings :: any).WorldOrthographic == true and player:GetAttribute("InWorld") == true
	setOrthographic(camera, wantOrthographic, frameHeight)
	local f = focus :: Vector3
	local frame = CFrame.lookAt(f + offset, f)
	local shake = shakeOffset()
	if shake ~= Vector2.zero then
		frame += frame.RightVector * shake.X + frame.UpVector * shake.Y
	end
	camera.CFrame = frame
end

-- `shot(dt)` returns the camera CFrame and field of view each frame; nil goes back to following the
-- character (snapping, not sweeping, onto it).
function CameraController.SetOverride(shot: ((dt: number) -> (CFrame, number))?)
	override = shot
	focus = nil
end

-- The follow camera's current yaw in degrees (0 = looking toward -Z; eased while the context changes). Screen-up
-- on the floor is CFrame.Angles(0, rad(yaw), 0) * -Z.
function CameraController.GetYaw(): number
	return currentYaw
end

function CameraController.Start()
	syncUnlocked()
	player:GetAttributeChangedSignal("FreeLookCamera"):Connect(syncUnlocked)
	RunService:BindToRenderStep("ArenaCamera", Enum.RenderPriority.Camera.Value + 1, update)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and Keybinds.Matches(player, "CameraLock", input.KeyCode) then -- Shared/Keybinds (default Y)
			local ok, gfx = pcall(function()
				return require(script.Parent:WaitForChild("GraphicsSettings")) :: any
			end)
			if ok and gfx and gfx.Set then
				gfx.Set("FreeLookCamera", not unlocked) -- saved; the attribute mirror updates `unlocked`
			end
			unlocked = not unlocked
		end
	end)
end

return CameraController
