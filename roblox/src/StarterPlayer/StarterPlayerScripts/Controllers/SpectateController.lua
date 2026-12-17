-- Spectating in a VS AI match (the Godot build's spectate_ctl.gd), in two modes, driven by MatchController's
-- VS AI MatchState:
--   "Death"  the local player is down mid-match: the camera follows a living teammate (then enemies once the
--            whole team is down) until the next round's spawn brings it home.
--   "Match"  a Spectate AI match (MatchState.Spectators has us): no body; the camera follows a fighter, or
--            roams free (F: WASD pan, mouse wheel zoom).
-- Controls: LMB / E / Right arrow = next fighter, RMB / Q / Left arrow = previous, F = free camera (Match only),
-- mouse wheel = zoom (closer only; the default view is the furthest out), Tab = the scoreboard. A small
-- SPECTATING banner at the bottom centre names the fighter followed and lists the controls.
-- The camera is CameraController's override (SetOverride), re-asserted every frame while spectating, with
-- the same fixed-yaw follow shot; when spectating ends it goes back to the game's (or the menu's) camera.
-- The ranked match keeps CameraController's own follow-a-teammate on death.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local MatchController = require(script.Parent.MatchController)
local CameraController = require(script.Parent.CameraController)
local MenuController = require(script.Parent.MenuController)
local InputController = require(script.Parent.InputController)
local Scoreboard = require(script.Parent.Scoreboard)

local Theme = UiKit.Theme
local SpectateController = {}

local FREE_SPEED = 60 -- studs a second, at zoom 1
local ALLY = Color3.fromRGB(90, 170, 255)
local ENEMY = Color3.fromRGB(240, 80, 70)

local player = Players.LocalPlayer
local mode = "" -- "", "Death" or "Match"
local target: Model? = nil
local freeCam = false
local freeFocus = Vector3.zero
local zoom = 1
local focus: Vector3? = nil
local banner: Frame
local titleLabel: TextLabel
local nameLabel: TextLabel
local hintLabel: TextLabel

local function isDead(model: Model): boolean
	local health = model:GetAttribute("Health")
	return model:GetAttribute("Dead") == true or (typeof(health) == "number" and health <= 0)
end

local function flat(position: Vector3): Vector3
	return Vector3.new(position.X, Config.Arena.FloorY, position.Z)
end

function SpectateController.IsActive(): boolean
	return mode ~= ""
end

function SpectateController.GetMode(): string
	return mode
end

-- The body the camera follows while spectating (nil in free camera or when nobody is left).
function SpectateController.GetSubject(): Model?
	if mode == "" or freeCam then
		return nil
	end
	return target
end

local function reset()
	mode = ""
	target = nil
	freeCam = false
	zoom = 1
	focus = nil
end

-- Living fighters to follow, in roster order. Death mode: living teammates, or enemies once none are left.
local function candidates(): { any }
	local state = MatchController.GetVsState()
	local list = {}
	local me = player.Character
	for _, p in (state and state.Participants) or {} do
		local model = p.Model
		if model and model.Parent and model ~= me and p.Alive and not isDead(model) then
			table.insert(list, p)
		end
	end
	if mode == "Death" then
		local myTeam = MatchController.GetVsTeam()
		local mates = {}
		for _, p in list do
			if p.TeamId == myTeam then
				table.insert(mates, p)
			end
		end
		if #mates > 0 then
			return mates
		end
	end
	return list
end

local function participantOf(model: Model?): any
	local state = MatchController.GetVsState()
	for _, p in (state and state.Participants) or {} do
		if model ~= nil and p.Model == model then
			return p
		end
	end
	return nil
end

local function cycle(direction: number)
	local list = candidates()
	if #list == 0 then
		target = nil
		return
	end
	local at = nil
	for i, p in list do
		if p.Model == target then
			at = i
		end
	end
	if at then
		target = list[(at - 1 + direction) % #list + 1].Model
	else
		target = if direction > 0 then list[1].Model else list[#list].Model
	end
	freeCam = false
end

-- The follow shot (CameraController's math, without the cursor look-ahead), or the free camera's roam.
local function shot(dt: number): (CFrame, number)
	local camera = workspace.CurrentCamera
	local settings = Config.Camera
	local subject = SpectateController.GetSubject()
	local root = subject and subject:FindFirstChild("HumanoidRootPart") :: BasePart?
	local goal: Vector3
	if root then
		goal = flat(root.Position)
	elseif freeCam then
		goal = freeFocus
	else
		goal = focus or flat(Config.Arena.Center)
	end
	if focus == nil or freeCam then
		focus = goal
	else
		focus = (focus :: Vector3):Lerp(goal, 1 - math.exp(-settings.FollowStiffness * dt))
	end
	local viewport = if camera then camera.ViewportSize else Vector2.new(16, 9)
	local aspect = viewport.X / math.max(viewport.Y, 1)
	local distanceScale = math.max(1, settings.ReferenceAspect / aspect)
	local baseZoom = (settings :: any).Zoom
	local offset = Vector3.new(0, settings.Height, settings.BackOffset) * distanceScale * (if typeof(baseZoom) == "number" then baseZoom else 0.9) * zoom
	local f = focus :: Vector3
	return CFrame.lookAt(f + offset, f), settings.FieldOfView
end

local function updateBanner()
	local state = MatchController.GetVsState()
	banner.Visible = state ~= nil and state.Phase ~= "MatchEnd"
	if freeCam then
		titleLabel.Text = "SPECTATING"
		nameLabel.Text = "FREE CAMERA"
		nameLabel.TextColor3 = Theme.Accent
		hintLabel.Text = "WASD  pan   ·   Wheel  zoom   ·   F / click  follow a fighter   ·   Tab  scoreboard"
		return
	end
	local p = participantOf(target)
	local color = Theme.Text
	if p then
		color = if p.TeamId == MatchController.GetVsTeam() then ALLY else ENEMY
	end
	local champion = p and ChampionDefinitions[p.ChampionId]
	titleLabel.Text = if mode == "Death" then "YOU ARE DOWN  ·  SPECTATING" else "SPECTATING"
	nameLabel.Text = if p then string.format("%s  ·  %s", string.upper(tostring(p.Name)), string.upper(champion and champion.Lane or "")) else "NOBODY LEFT STANDING"
	nameLabel.TextColor3 = color
	hintLabel.Text = if mode == "Death"
		then "Q / E  ·  ARROWS  ·  CLICK   switch fighter   ·   Tab  scoreboard"
		else "Q / E  ·  ARROWS  ·  CLICK   switch   ·   F  free camera   ·   Wheel  zoom   ·   Tab  scoreboard"
end

local function update(dt: number)
	local state = MatchController.GetVsState()
	local character = player.Character
	local want = ""
	if state and MatchController.IsSpectating() then
		want = "Match"
	elseif state and character and isDead(character) and (state.Phase == "Fighting" or state.Phase == "RoundEnd" or state.Phase == "MatchEnd") then
		want = "Death"
	end
	if want ~= mode then
		local was = mode
		reset()
		mode = want
		if was ~= "" and want == "" then
			-- hand the camera back (to the game, or to the menu backdrop if the match just closed)
			CameraController.SetOverride(nil)
			local menu = script.Parent:FindFirstChild("MainMenuController")
			if menu then
				local ok, module = pcall(require, menu)
				if ok and type((module :: any).RefreshCamera) == "function" then
					(module :: any).RefreshCamera()
				end
			end
		end
	end
	if mode == "" then
		banner.Visible = false
		return
	end
	-- keep following someone alive (a fighter who falls hands the camera on)
	local valid = false
	for _, p in candidates() do
		valid = valid or p.Model == target
	end
	if not valid then
		target = nil
		cycle(1)
	end
	if freeCam then
		local centre = Config.Arena.Center
		local moved = freeFocus + InputController.GetMoveVector() * FREE_SPEED * zoom * dt
		freeFocus = Vector3.new(math.clamp(moved.X, centre.X - 120, centre.X + 120), Config.Arena.FloorY, math.clamp(moved.Z, centre.Z - 120, centre.Z + 120))
	end
	CameraController.SetOverride(shot)
	updateBanner()
end

function SpectateController.Start()
	local screen = UiKit.Create("ScreenGui", {
		Name = "Spectate",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 9,
		Parent = player:WaitForChild("PlayerGui"),
	})
	banner = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(560, 70),
		Visible = false,
		Parent = screen,
	})
	UiKit.AutoScale(banner, 820)
	titleLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "SPECTATING",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = banner,
	})
	nameLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 21),
		Size = UDim2.new(1, 0, 0, 26),
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		Parent = banner,
	})
	hintLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 48),
		Size = UDim2.new(1, 0, 0, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = banner,
	})

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if mode == "" or gameProcessed or MenuController.IsCapturingInput(input) or MenuController.IsOpen() then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.E or key == Enum.KeyCode.Right then
			if not Scoreboard.IsOpen() then
				cycle(1)
			end
		elseif key == Enum.KeyCode.Q or key == Enum.KeyCode.Left then
			if not Scoreboard.IsOpen() then
				cycle(-1)
			end
		elseif key == Enum.KeyCode.F then
			if mode == "Match" then
				freeCam = not freeCam
				if freeCam then
					freeFocus = focus or Vector3.new(Config.Arena.Center.X, Config.Arena.FloorY, Config.Arena.Center.Z)
				end
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			cycle(1)
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			cycle(-1)
		end
	end)
	UserInputService.InputChanged:Connect(function(input, gameProcessed)
		if mode == "" or gameProcessed or Scoreboard.IsOpen() or input.UserInputType ~= Enum.UserInputType.MouseWheel then
			return
		end
		-- wheel up: closer; 1 is the default view, the furthest out
		zoom = math.clamp(zoom + (if input.Position.Z > 0 then -0.1 else 0.1), 0.5, 1)
	end)
	RunService.RenderStepped:Connect(update)
end

return SpectateController
