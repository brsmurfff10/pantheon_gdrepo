-- Pantheon Online class-only ability effects (ONLINE.md "Class-only abilities"; server: Services/Online/
-- ClassAbilities). Draws CombatEvent "ClassAbility" { Kind, ... } for everyone nearby with the shared ToonFx / GlowFx
-- primitives (EffectsController has initialised both; their parts are short-lived and Debris-collected):
--   Taunt          a gold war-cry shockwave and a "!" over every enemy forced onto the Guardian
--   Execute        a heavy red overhead cleave; ExecuteReset a gold flare on the Slayer (cooldown back)
--   Backstab       violet smoke where the Shadow left and arrived, a streak between, a crossing slash
--   Vent           a blue-white nova sized by the Overload spent
--   Soul / SoulCleared   a ghostly wisp where a world player fell (name + countdown) until raised or gone;
--                        markers are pooled and reused
--   Resurrect      a pillar of light on the soul; Revived a green burst on the raised body; ResurrectHeal a ring
-- Purely cosmetic and client-only.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Controllers = script.Parent.Parent

local ClassAbilityFx = {}

local GUARDIAN = Color3.fromRGB(226, 178, 92)
local SLAYER = Color3.fromRGB(240, 96, 70)
local SHADOW = Color3.fromRGB(170, 110, 255)
local ARCANIST = Color3.fromRGB(90, 170, 255)
local ORACLE = Color3.fromRGB(110, 230, 170)
local SMOKE = Color3.fromRGB(40, 30, 60)
local SOUL_COLOR = Color3.fromRGB(200, 240, 255)
local DRAW_RANGE = 220 -- studs from the camera: farther effects are skipped

local toonFx: any = nil
local glowFx: any = nil

local function load(name: string): any
	local module = Controllers:FindFirstChild(name)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			return result
		end
	end
	return nil
end

local function toon(): any
	if toonFx == nil then
		toonFx = load("ToonFx") or false
	end
	return toonFx or nil
end

local function glow(): any
	if glowFx == nil then
		glowFx = load("GlowFx") or false
	end
	return glowFx or nil
end

-- Calls fx[method](...) if the module and method exist; never throws.
local function call(fx: any, method: string, ...: any)
	if fx and type(fx[method]) == "function" then
		local ok, err = pcall(fx[method], ...)
		if not ok then
			warn(`[ClassAbilityFx] {method}: {err}`)
		end
	end
end

local function near(position: any): boolean
	if typeof(position) ~= "Vector3" then
		return false
	end
	local camera = workspace.CurrentCamera
	return camera == nil or (camera.CFrame.Position - position).Magnitude <= DRAW_RANGE
end

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function floorOf(position: Vector3): Vector3
	return position - Vector3.new(0, 2.6, 0)
end

-- A "!" over a taunted enemy's head for `duration`.
local function exclaim(model: any, duration: number)
	local root = rootOf(model)
	if not root then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "TauntMark"
	gui.Size = UDim2.fromOffset(34, 34)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 4.2, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Adornee = root
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.Text = "!"
	label.TextScaled = true
	label.TextColor3 = GUARDIAN
	label.TextStrokeTransparency = 0
	label.TextStrokeColor3 = Color3.fromRGB(40, 24, 8)
	label.Parent = gui
	gui.Parent = root
	TweenService:Create(gui, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		StudsOffsetWorldSpace = Vector3.new(0, 3.6, 0),
	}):Play()
	Debris:AddItem(gui, math.clamp(duration, 0.5, 6))
end

-- Souls (pooled markers) ---------------------------------------------------------------------------------------------

type Marker = { Part: BasePart, Gui: BillboardGui, Label: TextLabel, Id: number, Until: number, Base: Vector3, Name: string }

local soulPool: { Marker } = {}
local soulsById: { [number]: Marker } = {}
local soulFolder: Folder? = nil

local function newMarker(): Marker
	if not soulFolder then
		local folder = Instance.new("Folder")
		folder.Name = "ClassSouls"
		folder.Parent = workspace
		soulFolder = folder
	end
	local part = Instance.new("Part")
	part.Name = "Soul"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.one * 1.6
	part.Material = Enum.Material.Neon
	part.Color = SOUL_COLOR
	part.Transparency = 0.25
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	local light = Instance.new("PointLight")
	light.Color = SOUL_COLOR
	light.Range = 10
	light.Brightness = 1.5
	light.Parent = part
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(160, 36)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 2.2, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 120
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 14
	label.TextColor3 = SOUL_COLOR
	label.TextStrokeTransparency = 0.2
	label.Parent = gui
	gui.Adornee = part
	gui.Parent = part
	return { Part = part, Gui = gui, Label = label, Id = 0, Until = 0, Base = Vector3.zero, Name = "" }
end

local function releaseSoul(id: any)
	local marker = type(id) == "number" and soulsById[id]
	if not marker then
		return
	end
	soulsById[id] = nil
	marker.Part.Parent = nil
	table.insert(soulPool, marker)
end

local function showSoul(data: any)
	if type(data.Id) ~= "number" or typeof(data.Position) ~= "Vector3" then
		return
	end
	releaseSoul(data.Id)
	local marker = table.remove(soulPool) or newMarker()
	marker.Id = data.Id
	marker.Until = os.clock() + (tonumber(data.Duration) or 20)
	marker.Base = data.Position + Vector3.new(0, 0.4, 0)
	marker.Name = if type(data.Name) == "string" then data.Name else "Ally"
	marker.Part.CFrame = CFrame.new(marker.Base)
	marker.Part.Parent = soulFolder
	soulsById[data.Id] = marker
	call(toon(), "Puffs", data.Position, SOUL_COLOR, 6, 2.5, 1.2, 0.6)
end

local function updateSouls()
	if next(soulsById) == nil then
		return
	end
	local t = os.clock()
	for id, marker in soulsById do
		local left = marker.Until - t
		if left <= 0 then
			releaseSoul(id)
		else
			marker.Part.CFrame = CFrame.new(marker.Base + Vector3.new(0, math.sin(t * 2.4 + id) * 0.35, 0))
			marker.Label.Text = `✚ {marker.Name} ({math.ceil(left)}s)`
		end
	end
end

-- Effects ------------------------------------------------------------------------------------------------------------

local function pillar(position: Vector3, color: Color3, height: number, lifetime: number)
	local part = Instance.new("Part")
	part.Name = "ResurrectPillar"
	part.Shape = Enum.PartType.Cylinder
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = 0.35
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Size = Vector3.new(height, 0.4, 0.4)
	part.CFrame = CFrame.new(position + Vector3.new(0, height / 2 - 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	part.Parent = soulFolder or workspace
	TweenService:Create(part, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Size = Vector3.new(height, 3.2, 3.2),
	}):Play()
	task.delay(math.max(lifetime - 0.35, 0), function()
		TweenService:Create(part, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Size = Vector3.new(height, 0.05, 0.05),
			Transparency = 1,
		}):Play()
	end)
	Debris:AddItem(part, lifetime + 0.1)
end

local KINDS: { [string]: (any) -> () } = {}

KINDS.Taunt = function(data)
	local at = data.Position
	if not near(at) then
		return
	end
	local radius = tonumber(data.Radius) or 10
	call(toon(), "Shockwave", floorOf(at), GUARDIAN, radius * 2, 0.45, 0.9)
	call(toon(), "Starburst", floorOf(at) + Vector3.new(0, 0.2, 0), GUARDIAN, radius * 0.6, 0.35, 12)
	call(toon(), "Core", at + Vector3.new(0, 1.5, 0), GUARDIAN, 3, 0.25)
	if type(data.Targets) == "table" then
		for _, model in data.Targets do
			exclaim(model, tonumber(data.Duration) or 3)
		end
	end
end

KINDS.Execute = function(data)
	local origin, direction = data.Origin, data.Direction
	if not near(origin) or typeof(direction) ~= "Vector3" then
		return
	end
	local range = tonumber(data.Range) or 7
	call(glow(), "Slash", origin, direction, range, 80, SLAYER, SMOKE)
	call(toon(), "Slash", origin, direction, range, 70, SLAYER, 0.3)
	local impact = origin + direction * range * 0.7
	call(toon(), "Core", impact, SLAYER, 2.6, 0.2)
	call(toon(), "Sparks", impact, SLAYER, 8, 4, 0.35, direction, 40)
end

KINDS.ExecuteReset = function(data)
	local root = rootOf(data.Caster)
	local at = if root then root.Position else data.Position
	if not near(at) then
		return
	end
	call(toon(), "Starburst", at + Vector3.new(0, 1, 0), Color3.fromRGB(255, 210, 90), 3.5, 0.35, 10)
	call(toon(), "Core", at + Vector3.new(0, 2, 0), Color3.fromRGB(255, 230, 150), 2.2, 0.25)
end

KINDS.Backstab = function(data)
	local from, to = data.From, data.To
	if not near(to) then
		return
	end
	if typeof(from) == "Vector3" then
		call(glow(), "Poof", from, SHADOW, 1, SMOKE)
		call(glow(), "Streak", from, to, SHADOW, SMOKE)
	end
	call(glow(), "Poof", to, SHADOW, 0.8, SMOKE)
	local target = rootOf(data.Target)
	if target then
		local direction = target.Position - to
		direction = Vector3.new(direction.X, 0, direction.Z)
		if direction.Magnitude > 0.01 then
			call(toon(), "Slash", to, direction.Unit, 4.5, 90, SHADOW, 0.25)
		end
		call(toon(), "Core", target.Position, if data.Behind then Color3.fromRGB(255, 120, 200) else SHADOW, 2.2, 0.2)
	end
end

KINDS.Vent = function(data)
	local at = data.Position
	if not near(at) then
		return
	end
	local radius = tonumber(data.Radius) or 7
	local heat = math.clamp((tonumber(data.Overload) or 0) / 100, 0, 1)
	local hot = ARCANIST:Lerp(Color3.fromRGB(230, 245, 255), heat * 0.6)
	call(toon(), "Core", at + Vector3.new(0, 1.2, 0), hot, 2.5 + heat * 2.5, 0.28)
	call(toon(), "Shockwave", floorOf(at), ARCANIST, radius * 2, 0.45, 0.6 + heat * 0.6)
	call(toon(), "Starburst", floorOf(at) + Vector3.new(0, 0.2, 0), hot, radius * 0.75, 0.32, 10 + math.floor(heat * 8))
	if heat >= 0.5 then
		call(glow(), "Nova", floorOf(at), ARCANIST, radius, Color3.fromRGB(30, 40, 70))
	end
end

KINDS.Soul = showSoul

KINDS.SoulCleared = function(data)
	local marker = type(data.Id) == "number" and soulsById[data.Id]
	if marker and data.Raised then
		call(toon(), "Core", marker.Part.Position, SOUL_COLOR, 2.4, 0.3)
	end
	releaseSoul(data.Id)
end

KINDS.Resurrect = function(data)
	local at = data.Position
	if not near(at) then
		return
	end
	pillar(at, ORACLE:Lerp(Color3.new(1, 1, 1), 0.4), 22, 1.4)
	call(toon(), "Shockwave", floorOf(at), ORACLE, 9, 0.5, 0.8)
	call(toon(), "Puffs", at, Color3.fromRGB(230, 255, 240), 8, 3, 1.1, 0.8)
end

KINDS.Revived = function(data)
	local root = rootOf(data.Target)
	local at = if root then root.Position else data.Position
	if not near(at) then
		return
	end
	call(toon(), "Core", at + Vector3.new(0, 1, 0), ORACLE, 3.2, 0.3)
	call(toon(), "Shockwave", floorOf(at), ORACLE, 10, 0.45, 0.8)
	call(toon(), "Sparks", at, Color3.fromRGB(230, 255, 240), 12, 5, 0.5, Vector3.yAxis, 50)
end

KINDS.ResurrectHeal = function(data)
	local at = data.Position
	if not near(at) then
		return
	end
	local radius = tonumber(data.Radius) or 14
	call(toon(), "Shockwave", floorOf(at), ORACLE, radius * 2, 0.55, 0.8)
	call(toon(), "Core", at + Vector3.new(0, 1.5, 0), ORACLE, 3, 0.3)
	if type(data.Targets) == "table" then
		for _, model in data.Targets do
			local root = rootOf(model)
			if root then
				call(toon(), "Puffs", root.Position, Color3.fromRGB(190, 255, 215), 4, 2, 0.9, 0.6)
			end
		end
	end
end

function ClassAbilityFx.Start()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
	local event = remotes and remotes:FindFirstChild("CombatEvent")
	if not event or not event:IsA("RemoteEvent") then
		warn("[ClassAbilityFx] no CombatEvent")
		return
	end
	event.OnClientEvent:Connect(function(kind: string, data: any)
		if kind ~= "ClassAbility" or type(data) ~= "table" then
			return
		end
		local fn = KINDS[data.Kind]
		if fn then
			local ok, err = pcall(fn, data)
			if not ok then
				warn(`[ClassAbilityFx] {data.Kind}: {err}`)
			end
		end
	end)
	RunService.Heartbeat:Connect(updateSouls)
	Players.LocalPlayer:GetAttributeChangedSignal("InWorld"):Connect(function()
		if Players.LocalPlayer:GetAttribute("InWorld") ~= true then
			for id in soulsById do
				releaseSoul(id)
			end
		end
	end)
end

return ClassAbilityFx
