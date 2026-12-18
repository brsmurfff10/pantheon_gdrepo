-- Pantheon Online patron and look effects (ONLINE.md "Patrons" / "Look"), every client:
--  * Champion Form (CombatEvent "PatronForm" { Caster, Champion, Phase, Duration?, Quiet? }, Online/PatronService):
--    "Begin": a golden flash in the god's colour, a shockwave ring on the ground, a pillar of light and sparks, then an
--    aura on the body (motes + light, strong for the first seconds, then calm) until the form ends. The body itself
--    swaps through the FormBody attribute (ToonBody), hidden by the flash. "Extend": a pulse, the aura refreshed.
--    "End": the reverse: a void implosion (a dark violet sphere collapsing, an inward ring) and the aura goes; Quiet
--    (death) only drops the aura. "Pledge": a column of the god's light on the hero (the pledge itself).
--  * Patron passive procs (CombatEvent "PatronProc" { Kind, Caster?, Target?, Position?, Targets?, Stacks? },
--    Online/PatronPassives): Plutus coins + gold bubble, Bront / Thessa lightning, Korrin embers, Oren an ink slash,
--    Mammon coins, Nyx void slashes, Ariadne a golden thread that snaps, Vex arcane runes, Liora a light bubble,
--    Maren a splash, Ostra a sunburst ring. Cheap: a few Debris'd parts or one emitter burst each.
--  * The look's glow (character attribute LookGlow, Shared/Online/HeroLook): a soft light and faint motes on every
--    player character that has one.
-- Effects are anchored, non-colliding parts in workspace.PatronFx and emitters on the character's root; all cosmetic.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions")) :: any
local HeroLook = require(Shared:WaitForChild("Online"):WaitForChild("HeroLook")) :: any
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))

local PatronFx = {}

local GOLD = Color3.fromRGB(255, 214, 120)
local WHITE = Color3.fromRGB(255, 250, 236)
local VOID = Color3.fromRGB(110, 50, 210)
local VOID_DARK = Color3.fromRGB(30, 12, 60)
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local AURA_STRONG = 2.5 -- s of the strong aura after the burst

local folder: Folder? = nil
local auras: { [Model]: { Emitter: ParticleEmitter, Light: PointLight, Attachment: Attachment, Token: number } } = {}
local auraToken = 0

local function fxFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = workspace:FindFirstChild("PatronFx")
	if not f then
		f = Instance.new("Folder")
		f.Name = "PatronFx"
		f.Parent = workspace
	end
	folder = f :: Folder
	return folder :: Folder
end

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not model.Parent then
		return nil
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function feetOf(model: Model, root: BasePart): Vector3
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local drop = if humanoid then humanoid.HipHeight + root.Size.Y / 2 else 3
	return root.Position - Vector3.new(0, drop, 0)
end

local function accentOf(championId: any): Color3
	local def = type(championId) == "string" and ChampionDefinitions[championId]
	return def and def.Appearance and def.Appearance.Accent or GOLD
end

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = fxFolder()
	return p
end

local function tween(instance: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?)
	local t = TweenService:Create(instance, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

-- A flat ring on the ground (a thin cylinder), from `from` to `to` studs across.
local function ring(at: Vector3, color: Color3, from: number, to: number, seconds: number, inward: boolean?)
	local start, finish = if inward then to else from, if inward then from else to
	local p = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.25, start, start),
		CFrame = CFrame.new(at + Vector3.new(0, 0.15, 0)) * CFrame.Angles(0, 0, math.pi / 2),
		Color = color,
		Transparency = if inward then 0.7 else 0.15,
	})
	tween(p, seconds, { Size = Vector3.new(0.1, finish, finish), Transparency = if inward then 0.1 else 1 }, Enum.EasingStyle.Quart)
	if inward then
		task.delay(seconds, function()
			tween(p, 0.15, { Transparency = 1 })
		end)
	end
	Debris:AddItem(p, seconds + 0.3)
end

local function sparks(at: Vector3, color: Color3, count: number, speed: number)
	local holder = part({ Size = Vector3.one * 0.2, Transparency = 1, Position = at })
	local attachment = Instance.new("Attachment")
	attachment.Parent = holder
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = SPARKLE
	emitter.Color = ColorSequence.new(WHITE, color)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new(0, 1)
	emitter.Lifetime = NumberRange.new(0.5, 1.1)
	emitter.Speed = NumberRange.new(speed * 0.5, speed)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 3
	emitter.Rate = 0
	emitter.Parent = attachment
	emitter:Emit(count)
	Debris:AddItem(holder, 1.6)
end

local function flash(at: Vector3, color: Color3, size: number, seconds: number, brightness: number)
	local ball = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 1.5, Position = at, Color = color, Transparency = 0.05 })
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = size * 1.6
	light.Brightness = brightness
	light.Parent = ball
	tween(ball, seconds, { Size = Vector3.one * size, Transparency = 1 }, Enum.EasingStyle.Quart)
	tween(light, seconds * 1.4, { Brightness = 0 })
	Debris:AddItem(ball, seconds * 1.5)
end

local function pillar(at: Vector3, color: Color3, height: number, seconds: number)
	local p = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, 0.6, 0.6),
		CFrame = CFrame.new(at + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.pi / 2),
		Color = color,
		Transparency = 0.1,
	})
	tween(p, seconds * 0.3, { Size = Vector3.new(height, 4.5, 4.5) }, Enum.EasingStyle.Back)
	task.delay(seconds * 0.3, function()
		tween(p, seconds * 0.7, { Size = Vector3.new(height, 0.2, 0.2), Transparency = 1 })
	end)
	Debris:AddItem(p, seconds + 0.2)
end

-- Aura --------------------------------------------------------------------------------------------------------------

local function dropAura(model: Model)
	local aura = auras[model]
	if not aura then
		return
	end
	auras[model] = nil
	aura.Emitter.Enabled = false
	tween(aura.Light, 0.4, { Brightness = 0 })
	Debris:AddItem(aura.Attachment, 1.5)
end

local function startAura(model: Model, root: BasePart, color: Color3, duration: number)
	dropAura(model)
	auraToken += 1
	local token = auraToken
	local attachment = Instance.new("Attachment")
	attachment.Name = "PatronFormAura"
	attachment.Parent = root
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = SPARKLE
	emitter.Color = ColorSequence.new(color, GOLD)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new(0.1, 1)
	emitter.Lifetime = NumberRange.new(0.7, 1.3)
	emitter.Speed = NumberRange.new(1.5, 3.5)
	emitter.Acceleration = Vector3.new(0, 4, 0)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 45
	emitter.Parent = attachment
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 14
	light.Brightness = 3
	light.Parent = attachment
	auras[model] = { Emitter = emitter, Light = light, Attachment = attachment, Token = token }
	-- strong for the first seconds, then a calm glow until the form ends
	task.delay(AURA_STRONG, function()
		local aura = auras[model]
		if aura and aura.Token == token then
			emitter.Rate = 10
			tween(light, 0.8, { Brightness = 1.1, Range = 9 })
		end
	end)
	task.delay(duration + 0.5, function()
		local aura = auras[model]
		if aura and aura.Token == token then
			dropAura(model) -- the End event normally does it; this is the safety net
		end
	end)
end

-- Events ------------------------------------------------------------------------------------------------------------

local function onForm(data: any)
	if type(data) ~= "table" then
		return
	end
	local model = data.Caster
	local root = rootOf(model)
	if not root then
		return
	end
	local color = accentOf(data.Champion)
	local feet = feetOf(model, root)
	local chest = root.Position + Vector3.new(0, 0.8, 0)
	local phase = data.Phase
	local mine = model == Players.LocalPlayer.Character
	if phase == "Begin" then
		flash(chest, WHITE, 16, 0.4, 8)
		flash(chest, color, 11, 0.6, 3)
		ring(feet, GOLD, 3, 30, 0.55)
		ring(feet, color, 2, 18, 0.8)
		pillar(feet, GOLD, 26, 0.9)
		sparks(chest, color, 60, 22)
		startAura(model, root, color, tonumber(data.Duration) or 8)
		if mine then
			OnlineUi.Sound("ui_aspect")
		end
	elseif phase == "Extend" then
		flash(chest, color, 7, 0.35, 2)
		ring(feet, color, 2, 12, 0.45)
		startAura(model, root, color, tonumber(data.Duration) or 8)
	elseif phase == "End" then
		dropAura(model)
		if data.Quiet then
			return
		end
		-- the reverse: the light falls back in on itself, through the void
		local implode = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 13, Position = chest, Color = VOID, Transparency = 0.75 })
		tween(implode, 0.45, { Size = Vector3.one * 0.6, Transparency = 0.05 }, Enum.EasingStyle.Quart, Enum.EasingDirection.In)
		task.delay(0.45, function()
			flash(chest, VOID_DARK, 6, 0.35, 0)
			flash(chest, VOID, 9, 0.45, 2.5)
			sparks(chest, VOID, 35, 14)
			implode:Destroy()
		end)
		ring(feet, VOID, 1.5, 18, 0.45, true)
	elseif phase == "Pledge" then
		pillar(feet, color, 40, 1.6)
		pillar(feet, GOLD, 34, 1.2)
		ring(feet, GOLD, 2, 22, 0.9)
		flash(chest, color, 9, 0.8, 4)
		sparks(chest, GOLD, 80, 16)
	end
end

-- Patron passive procs ------------------------------------------------------------------------------------------------
-- CombatEvent "PatronProc" { Kind, Caster?, Target?, Position?, Targets?, Stacks? } (Online/PatronPassives). Each is a
-- few parts and at most one emitter burst, all Debris'd: readable from the high isometric camera, cheap in a crowd.

local SKY_BLUE = Color3.fromRGB(150, 205, 255)
local EMBER = Color3.fromRGB(255, 120, 40)
local INK = Color3.fromRGB(18, 16, 24)
local ARCANE = Color3.fromRGB(170, 110, 255)
local WATER = Color3.fromRGB(80, 190, 255)
local DAWN = Color3.fromRGB(255, 200, 90)

local toonFx: any = nil
local function toon(): any
	if toonFx == nil then
		local module = script.Parent.Parent:FindFirstChild("ToonFx")
		local ok, result = false, nil
		if module and module:IsA("ModuleScript") then
			ok, result = pcall(require, module)
		end
		toonFx = if ok and type(result) == "table" then result else false
	end
	return toonFx or nil
end

local function chestOf(model: any, fallback: any): Vector3?
	local root = rootOf(model)
	if root then
		return root.Position + Vector3.new(0, 0.8, 0)
	end
	return if typeof(fallback) == "Vector3" then fallback else nil
end

local function groundOf(model: any, fallback: any): Vector3?
	local root = rootOf(model)
	if root then
		return feetOf(model, root)
	end
	return if typeof(fallback) == "Vector3" then fallback - Vector3.new(0, 2.5, 0) else nil
end

-- A jagged lightning bolt from a to b (a few segments that flash and fade).
local function bolt(a: Vector3, b: Vector3, color: Color3, width: number)
	local segments = 5
	local points = { a }
	local offset = b - a
	local side = offset:Cross(Vector3.yAxis)
	side = if side.Magnitude > 0.01 then side.Unit else Vector3.xAxis
	local amp = math.min(offset.Magnitude * 0.12, 2)
	for i = 1, segments - 1 do
		local jitter = side * (math.random() * 2 - 1) * amp + Vector3.new(0, (math.random() * 2 - 1) * amp * 0.5, 0)
		table.insert(points, a + offset * (i / segments) + jitter)
	end
	table.insert(points, b)
	for i = 1, #points - 1 do
		local p0, p1 = points[i], points[i + 1]
		local length = (p1 - p0).Magnitude
		if length > 0.01 then
			local p = part({
				Size = Vector3.new(width, width, length),
				CFrame = CFrame.lookAt((p0 + p1) / 2, p1),
				Color = if i % 2 == 0 then WHITE else color,
			})
			tween(p, 0.28, { Transparency = 1, Size = Vector3.new(width * 0.2, width * 0.2, length) })
			Debris:AddItem(p, 0.35)
		end
	end
end

-- Gold coins tossed out of `at` (flat discs that arc and drop).
local function coins(at: Vector3, count: number, spread: number)
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + math.random() * 0.6
		local out = Vector3.new(math.cos(angle), 0, math.sin(angle)) * spread * (0.6 + math.random() * 0.4)
		local coin = part({
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.12, 0.7, 0.7),
			CFrame = CFrame.new(at) * CFrame.Angles(math.random() * 3, math.random() * 3, 0),
			Color = GOLD,
			Material = Enum.Material.Metal,
			Reflectance = 0.3,
		})
		tween(coin, 0.3, { CFrame = CFrame.new(at + out * 0.6 + Vector3.new(0, 2.2, 0)) * CFrame.Angles(math.random() * 6, math.random() * 6, 0) }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		task.delay(0.3, function()
			if coin.Parent then
				tween(coin, 0.35, { CFrame = CFrame.new(at + out - Vector3.new(0, 1.5, 0)), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			end
		end)
		Debris:AddItem(coin, 0.7)
	end
end

-- A see-through bubble on a body that swells and fades (shield gained).
local function bubble(at: Vector3, color: Color3, size: number, seconds: number)
	local ball = part({
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * size * 0.7,
		Position = at,
		Color = color,
		Material = Enum.Material.ForceField,
		Transparency = 0.1,
	})
	tween(ball, seconds, { Size = Vector3.one * size, Transparency = 1 })
	Debris:AddItem(ball, seconds + 0.1)
end

local function slash(from: Vector3, at: Vector3, color: Color3, range: number)
	local fx = toon()
	local direction = at - from
	if fx and Vector3.new(direction.X, 0, direction.Z).Magnitude > 0.05 then
		pcall(fx.Slash, at - Vector3.new(direction.X, 0, direction.Z).Unit * range * 0.5, direction, range, 110, color, 0.32)
	else
		flash(at, color, range * 0.6, 0.25, 1)
	end
end

local PROCS: { [string]: (any) -> () } = {}

PROCS.Hoard = function(data)
	local chest = chestOf(data.Caster, data.Position)
	if chest then
		coins(chest + Vector3.new(0, 1, 0), 3, 1.5)
		sparks(chest, GOLD, 8, 6)
	end
end

PROCS.HoardShield = function(data)
	local chest = chestOf(data.Caster, data.Position)
	local feet = groundOf(data.Caster, data.Position)
	if not chest or not feet then
		return
	end
	coins(chest, math.clamp(tonumber(data.Stacks) or 5, 4, 10), 4)
	bubble(chest, GOLD, 8, 0.7)
	flash(chest, GOLD, 6, 0.35, 3)
	ring(feet, GOLD, 2, 11, 0.4)
end

PROCS.Thunder = function(data)
	local at = chestOf(data.Target, data.Position)
	local feet = groundOf(data.Target, data.Position)
	if not at or not feet then
		return
	end
	bolt(feet + Vector3.new(math.random() * 4 - 2, 26, math.random() * 4 - 2), feet, SKY_BLUE, 0.45)
	flash(at, SKY_BLUE, 7, 0.3, 4)
	ring(feet, SKY_BLUE, 1, 12, 0.35)
end

PROCS.Warpath = function(data)
	local chest = chestOf(data.Caster, data.Position)
	local feet = groundOf(data.Caster, data.Position)
	if not chest or not feet then
		return
	end
	local stacks = math.clamp(tonumber(data.Stacks) or 1, 1, 3)
	flash(chest, EMBER, 4 + stacks * 1.5, 0.35, 2)
	sparks(chest, EMBER, 10 + stacks * 6, 10)
	ring(feet, EMBER, 1.5, 5 + stacks * 2, 0.35)
end

PROCS.Brush = function(data)
	local at = chestOf(data.Target, data.Position)
	local from = chestOf(data.Caster, nil) or at
	if not at or not from then
		return
	end
	slash(from, at, INK, 7)
	flash(at, WHITE, 4, 0.2, 3)
end

PROCS.Greed = function(data)
	local at = chestOf(data.Target, data.Position)
	if at then
		coins(at, 5, 2.5)
		sparks(at, GOLD, 14, 7)
	end
end

PROCS.Backstab = function(data)
	local at = chestOf(data.Target, data.Position)
	local from = chestOf(data.Caster, nil) or at
	if at and from then
		slash(from, at, VOID, 5)
	end
end

PROCS.NightReady = function(data)
	local chest = chestOf(data.Caster, data.Position)
	local feet = groundOf(data.Caster, data.Position)
	if chest and feet then
		sparks(chest, VOID, 14, 6)
		ring(feet, VOID, 1, 6, 0.3)
	end
end

PROCS.NightCrit = function(data)
	local at = chestOf(data.Target, data.Position)
	local from = chestOf(data.Caster, nil) or at
	if at and from then
		slash(from, at, VOID, 8)
		flash(at, VOID_DARK, 5, 0.3, 0)
		flash(at, VOID, 6, 0.35, 2)
	end
end

PROCS.ThreadSnap = function(data)
	local a = chestOf(data.Caster, nil)
	local b = chestOf(data.Target, data.Position)
	if not a or not b then
		return
	end
	local length = (b - a).Magnitude
	if length < 0.1 then
		return
	end
	local mid = (a + b) / 2
	local thread = part({ Size = Vector3.new(0.12, 0.12, length), CFrame = CFrame.lookAt(mid, b), Color = GOLD })
	-- taut for a beat, then it snaps: each half whips back to its end
	task.delay(0.12, function()
		if not thread.Parent then
			return
		end
		thread:Destroy()
		for _, ends in { { a, mid }, { b, mid } } do
			local anchor, cut = ends[1], ends[2]
			local half = part({ Size = Vector3.new(0.12, 0.12, length / 2), CFrame = CFrame.lookAt((anchor + cut) / 2, cut), Color = GOLD })
			tween(half, 0.25, { Size = Vector3.new(0.05, 0.05, 0.1), CFrame = CFrame.lookAt(anchor, cut), Transparency = 1 }, Enum.EasingStyle.Quart)
			Debris:AddItem(half, 0.3)
		end
		sparks(mid, GOLD, 12, 8)
	end)
	Debris:AddItem(thread, 0.5)
end

PROCS.Hunger = function(data)
	local chest = chestOf(data.Caster, data.Position)
	if not chest then
		return
	end
	local stacks = math.clamp(tonumber(data.Stacks) or 1, 1, 5)
	local spin = math.random() * math.pi
	for i = 1, stacks do
		local angle = spin + (i / stacks) * math.pi * 2
		local at = chest + Vector3.new(math.cos(angle), 0.2, math.sin(angle)) * 2.4
		local rune = part({ Size = Vector3.new(0.5, 0.5, 0.5), CFrame = CFrame.new(at) * CFrame.Angles(0, angle, math.rad(45)), Color = ARCANE })
		tween(rune, 0.6, { CFrame = CFrame.new(at + Vector3.new(0, 1.5, 0)) * CFrame.Angles(0, angle + 2, math.rad(45)), Size = Vector3.one * 0.1, Transparency = 1 })
		Debris:AddItem(rune, 0.65)
	end
	flash(chest, ARCANE, 3 + stacks, 0.3, 1.5)
end

PROCS.Static = function(data)
	local from = chestOf(data.Target, data.Position)
	if not from then
		return
	end
	flash(from, SKY_BLUE, 4, 0.25, 2)
	if type(data.Targets) == "table" then
		for _, other in data.Targets do
			local to = chestOf(other, nil)
			if to then
				bolt(from, to, SKY_BLUE, 0.25)
				sparks(to, SKY_BLUE, 6, 6)
			end
		end
	end
end

PROCS.Radiance = function(data)
	local chest = chestOf(data.Target, data.Position)
	if chest then
		bubble(chest, Color3.fromRGB(255, 240, 190), 7, 0.6)
		sparks(chest, GOLD, 8, 5)
	end
end

PROCS.Tidewell = function(data)
	local chest = chestOf(data.Target, data.Position)
	local feet = groundOf(data.Target, data.Position)
	if not chest or not feet then
		return
	end
	ring(feet, WATER, 1, 8, 0.4)
	flash(chest, WATER, 4, 0.3, 1.5)
	local fx = toon()
	if fx then
		pcall(fx.Sparks, feet + Vector3.new(0, 0.5, 0), WATER, 8, 3, 0.45)
	else
		sparks(chest, WATER, 10, 6)
	end
end

PROCS.Dawnlight = function(data)
	local feet = groundOf(data.Target, data.Position)
	if not feet then
		return
	end
	ring(feet, DAWN, 2, 16, 0.5)
	local fx = toon()
	if fx then
		pcall(fx.Starburst, feet + Vector3.new(0, 0.3, 0), DAWN, 8, 0.45, 10)
	end
	if type(data.Targets) == "table" then
		for _, ally in data.Targets do
			local chest = chestOf(ally, nil)
			if chest then
				flash(chest, DAWN, 3.5, 0.35, 1.5)
			end
		end
	end
end

local function onProc(data: any)
	if type(data) ~= "table" or type(data.Kind) ~= "string" then
		return
	end
	local draw = PROCS[data.Kind]
	if draw then
		draw(data)
	end
end

-- Look glow ---------------------------------------------------------------------------------------------------------

local function applyGlow(character: Model)
	local root = rootOf(character)
	if not root then
		return
	end
	local existing = root:FindFirstChild("LookGlow")
	local color = HeroLook.GlowColor(character:GetAttribute("LookGlow"))
	if not color then
		if existing then
			existing:Destroy()
		end
		return
	end
	local attachment = existing :: Attachment?
	if not attachment then
		local a = Instance.new("Attachment")
		a.Name = "LookGlow"
		a.Position = Vector3.new(0, 0.6, 0)
		local light = Instance.new("PointLight")
		light.Name = "Light"
		light.Range = 9
		light.Brightness = 0.9
		light.Shadows = false
		light.Parent = a
		local motes = Instance.new("ParticleEmitter")
		motes.Name = "Motes"
		motes.Texture = SPARKLE
		motes.LightEmission = 1
		motes.LightInfluence = 0
		motes.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.28), NumberSequenceKeypoint.new(1, 0) })
		motes.Transparency = NumberSequence.new(0.3, 1)
		motes.Lifetime = NumberRange.new(1, 1.8)
		motes.Speed = NumberRange.new(0.4, 1)
		motes.Acceleration = Vector3.new(0, 1.5, 0)
		motes.SpreadAngle = Vector2.new(180, 180)
		motes.Rate = 5
		motes.Parent = a
		a.Parent = root
		attachment = a
	end
	local light = (attachment :: Attachment):FindFirstChild("Light") :: PointLight?
	local motes = (attachment :: Attachment):FindFirstChild("Motes") :: ParticleEmitter?
	if light then
		light.Color = color
	end
	if motes then
		motes.Color = ColorSequence.new(color)
	end
end

local function watchCharacter(character: Model)
	character:GetAttributeChangedSignal("LookGlow"):Connect(function()
		applyGlow(character)
	end)
	task.defer(applyGlow, character)
	character.Destroying:Connect(function()
		auras[character] = nil
	end)
end

local function watchPlayer(p: Player)
	p.CharacterAdded:Connect(watchCharacter)
	if p.Character then
		watchCharacter(p.Character)
	end
end

function PatronFx.Start()
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
		local combatEvent = remotes and remotes:WaitForChild("CombatEvent", 30)
		if combatEvent and combatEvent:IsA("RemoteEvent") then
			combatEvent.OnClientEvent:Connect(function(kind: string, data: any)
				if kind == "PatronForm" then
					local ok, err = pcall(onForm, data)
					if not ok then
						warn(`[PatronFx] {err}`)
					end
				elseif kind == "PatronProc" then
					local ok, err = pcall(onProc, data)
					if not ok then
						warn(`[PatronFx] proc: {err}`)
					end
				end
			end)
		end
	end)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, p in Players:GetPlayers() do
		watchPlayer(p)
	end
end

return PatronFx
