-- Pantheon Online elite affixes, client (roblox/ONLINE.md "Elite affixes"; server Services/Online/EliteService, data
-- Shared/Online/EliteAffixes). Purely cosmetic:
--  * Auras: every mob with the EliteAffixes attribute gets a ring per affix under its feet (affix colours, pulsing)
--    and a slow rise of sparks in those colours; a Shielding bubble (ForceField sphere) while EliteBubbleUntil is ahead.
--  * Hazards (RemoteEvent Remotes.EliteEvent): Frozen ice orbs (bob, then shatter), Mortar shells (lobbed arc to their
--    landing), Plagued poison pools (bubbling until they end), Arcane sentries and their rotating beam (same angle
--    formula as the server: Angle0 + Speed x (t - At)), dust where Waller walls rise, blink flashes and detonation
--    bursts. The floor fill itself is TelegraphController's ("Telegraph" TrialEvent, Danger "Elite"); these are the
--    affix's own markers on top, so a hazard reads even without it.
-- 2026-12-18 (ONLINE.md "Deeper combat"): Orbiter orbs wheeling round their elite ("Orbit"), the Reflecting mirror
-- shell (EliteReflectAt / EliteReflectUntil: a faint shimmer while it rises, a glassy shell while it reflects, a spark
-- toward each attacker on "Reflect"), Frostnova's frost bursts. The Linked chain is MobRoleFx's (MobTether).
-- Pooled: aura holders, rings, bubbles and every hazard part come from per-kind pools and go back on release; one
-- Heartbeat pass moves them (no allocation per frame beyond CFrames). Bursts use GlowFx.Impact (EffectsController
-- initialises it).
-- API: EliteFx.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EliteAffixes = require(Shared:WaitForChild("Online"):WaitForChild("EliteAffixes"))

local EliteFx = {}

local SPARK = "rbxassetid://110902944443310" -- GlowFx's spark sprite
local Defs = EliteAffixes.Defs
local FLAT = CFrame.Angles(0, 0, math.pi / 2) -- a Cylinder part's axis is X: this stands it up
local MAX_RINGS = 3

type Aura = {
	Model: Model,
	Root: BasePart,
	Holder: BasePart,
	Emitter: ParticleEmitter,
	Rings: { BasePart },
	Bubble: BasePart?,
	Mirror: BasePart?,
	Radius: number,
	HalfHeight: number,
	Phase: number,
	Connections: { RBXScriptConnection },
}

type Effect = {
	Kind: string,
	Part: BasePart,
	Extra: BasePart?,
	StartAt: number, -- server time
	EndAt: number,
	Data: { [string]: any },
}

local started = false
local folder: Folder? = nil
local glowFx: any = nil
local auras: { [Model]: Aura } = {}
local effects: { Effect } = {}
local beams: { [number]: Effect } = {}
local pools: { [string]: { Instance } } = {}

----------------------------------------------------------------------------------------------------
-- Pools
----------------------------------------------------------------------------------------------------

local function newPart(shape: Enum.PartType, material: Enum.Material): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Shape = shape
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	return part
end

local makers: { [string]: () -> Instance } = {
	Holder = function()
		local part = newPart(Enum.PartType.Block, Enum.Material.SmoothPlastic)
		part.Name = "EliteAura"
		part.Transparency = 1
		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = "Sparks"
		emitter.Texture = SPARK
		emitter.LightEmission = 1
		emitter.Rate = 9
		emitter.Lifetime = NumberRange.new(0.8, 1.3)
		emitter.Speed = NumberRange.new(2, 4.5)
		emitter.SpreadAngle = Vector2.new(12, 12)
		emitter.EmissionDirection = Enum.NormalId.Top
		emitter.Shape = Enum.ParticleEmitterShape.Cylinder
		emitter.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
		emitter.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
		emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
		emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
		emitter.Parent = part
		return part
	end,
	Ring = function()
		local part = newPart(Enum.PartType.Cylinder, Enum.Material.Neon)
		part.Name = "EliteRing"
		return part
	end,
	Bubble = function()
		local part = newPart(Enum.PartType.Ball, Enum.Material.ForceField)
		part.Name = "EliteBubble"
		part.Color = Defs.Shielding.Color
		return part
	end,
	Mirror = function()
		local part = newPart(Enum.PartType.Ball, Enum.Material.Glass)
		part.Name = "EliteMirror"
		part.Color = Defs.Reflecting.Color
		part.Reflectance = 0.6
		return part
	end,
	Ball = function()
		local part = newPart(Enum.PartType.Ball, Enum.Material.Neon)
		part.Name = "EliteOrb"
		return part
	end,
	Disc = function()
		local part = newPart(Enum.PartType.Cylinder, Enum.Material.Neon)
		part.Name = "ElitePool"
		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = "Bubbles"
		emitter.Texture = SPARK
		emitter.LightEmission = 0.6
		emitter.Rate = 0
		emitter.Lifetime = NumberRange.new(0.6, 1)
		emitter.Speed = NumberRange.new(1, 3)
		emitter.EmissionDirection = Enum.NormalId.Right -- the cylinder's axis (stood up: world up)
		emitter.SpreadAngle = Vector2.new(15, 15)
		emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) })
		emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
		emitter.Parent = part
		return part
	end,
	Beam = function()
		local part = newPart(Enum.PartType.Block, Enum.Material.Neon)
		part.Name = "EliteBeam"
		return part
	end,
}

local function take(kind: string): any
	local list = pools[kind]
	local item = list and table.remove(list)
	if not item then
		item = makers[kind]()
	end
	return item
end

local function give(kind: string, item: Instance?)
	if not item then
		return
	end
	item.Parent = nil
	pools[kind] = pools[kind] or {}
	table.insert(pools[kind], item)
end

local function burst(position: Vector3, color: Color3, scale: number)
	if glowFx and type(glowFx.Impact) == "function" then
		pcall(glowFx.Impact, position, color, scale)
	end
end

----------------------------------------------------------------------------------------------------
-- Auras
----------------------------------------------------------------------------------------------------

local function releaseAura(model: Model)
	local aura = auras[model]
	if not aura then
		return
	end
	auras[model] = nil
	for _, connection in aura.Connections do
		connection:Disconnect()
	end
	aura.Emitter.Enabled = false
	give("Holder", aura.Holder)
	for _, ring in aura.Rings do
		give("Ring", ring)
	end
	give("Bubble", aura.Bubble)
	give("Mirror", aura.Mirror)
end

local function colorSequence(list: { string }): ColorSequence
	if #list == 1 then
		return ColorSequence.new(Defs[list[1]].Color)
	end
	local points = {}
	for i, id in list do
		table.insert(points, ColorSequenceKeypoint.new((i - 1) / (#list - 1), Defs[id].Color))
	end
	return ColorSequence.new(points)
end

local function buildAura(model: Model)
	local list = EliteAffixes.Parse(model:GetAttribute("EliteAffixes"))
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if #list == 0 or not root or not root:IsA("BasePart") then
		releaseAura(model)
		return
	end
	local aura = auras[model]
	if not aura then
		local holder = take("Holder") :: BasePart
		aura = {
			Model = model,
			Root = root,
			Holder = holder,
			Emitter = holder:FindFirstChild("Sparks") :: ParticleEmitter,
			Rings = {},
			Bubble = nil,
			Mirror = nil,
			Radius = 0,
			HalfHeight = 0,
			Phase = math.random() * math.pi * 2,
			Connections = {},
		}
		auras[model] = aura
		table.insert(aura.Connections, model.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				releaseAura(model)
			end
		end))
		table.insert(aura.Connections, model:GetAttributeChangedSignal("Dead"):Connect(function()
			if model:GetAttribute("Dead") then
				releaseAura(model)
			end
		end))
	end
	local a = aura :: Aura
	a.Radius = math.max(root.Size.X, root.Size.Z) * 0.5 + 1
	a.HalfHeight = root.Size.Y * 0.5
	a.Holder.Size = Vector3.new(a.Radius * 2, 0.2, a.Radius * 2)
	a.Holder.Parent = folder
	a.Emitter.Color = colorSequence(list)
	a.Emitter.Enabled = true
	for _, ring in a.Rings do
		give("Ring", ring)
	end
	table.clear(a.Rings)
	for i = 1, math.min(#list, MAX_RINGS) do
		local ring = take("Ring") :: BasePart
		local r = a.Radius + 0.9 - (i - 1) * 0.7
		ring.Size = Vector3.new(0.12 + i * 0.01, r * 2, r * 2)
		ring.Color = Defs[list[i]].Color
		ring.Transparency = 0.55
		ring.Parent = folder
		table.insert(a.Rings, ring)
	end
end

local function watchMob(model: Instance)
	if not model:IsA("Model") then
		return
	end
	if model:GetAttribute("EliteAffixes") then
		buildAura(model)
	end
	model:GetAttributeChangedSignal("EliteAffixes"):Connect(function()
		if model.Parent then
			buildAura(model)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Hazards
----------------------------------------------------------------------------------------------------

local function add(kind: string, part: BasePart, startAt: number, endAt: number, data: { [string]: any }, extra: BasePart?): Effect
	local effect: Effect = { Kind = kind, Part = part, Extra = extra, StartAt = startAt, EndAt = endAt, Data = data }
	part.Parent = folder
	if extra then
		extra.Parent = folder
	end
	table.insert(effects, effect)
	return effect
end

local function release(effect: Effect)
	local kind = effect.Kind
	if kind == "Orb" or kind == "Mortar" then
		give("Ball", effect.Part)
	elseif kind == "Pool" then
		local emitter = effect.Part:FindFirstChild("Bubbles") :: ParticleEmitter?
		if emitter then
			emitter.Rate = 0
		end
		give("Disc", effect.Part)
	elseif kind == "Orbit" then
		give("Ball", effect.Part)
		for _, orb in effect.Data.Orbs or {} do
			give("Ball", orb)
		end
		if beams[effect.Data.Id] == effect then
			beams[effect.Data.Id] = nil
		end
	elseif kind == "Beam" then
		give("Beam", effect.Part)
		give("Ball", effect.Extra)
		if beams[effect.Data.Id] == effect then
			beams[effect.Data.Id] = nil
		end
	end
end

local handlers: { [string]: (any) -> () } = {}

handlers.Orb = function(data)
	local part = take("Ball") :: BasePart
	part.Color = Defs.Frozen.Color
	part.Material = Enum.Material.Ice
	part.Transparency = 0.15
	part.Size = Vector3.one * 2.4
	add("Orb", part, data.At, data.At + data.Delay, data)
end

handlers.Mortar = function(data)
	local part = take("Ball") :: BasePart
	part.Color = Defs.Mortar.Color
	part.Material = Enum.Material.Neon
	part.Transparency = 0
	part.Size = Vector3.one * 1.5
	add("Mortar", part, data.At, data.At + data.Delay, data)
end

handlers.Pool = function(data)
	local part = take("Disc") :: BasePart
	part.Color = Defs.Plagued.Color
	part.Transparency = 1
	part.Size = Vector3.new(0.2, data.Radius * 2, data.Radius * 2)
	part.CFrame = CFrame.new(data.Position + Vector3.new(0, 0.12, 0)) * FLAT
	add("Pool", part, data.At + data.Warn, data.At + data.Warn + data.Duration, data)
end

handlers.Beam = function(data)
	local part = take("Beam") :: BasePart
	part.Color = Defs.Arcane.Color
	part.Transparency = 1
	part.Size = Vector3.new(data.Length, 0.7, math.max(data.Width * 0.6, 0.6))
	local sentry = take("Ball") :: BasePart
	sentry.Color = Defs.Arcane.Color
	sentry.Material = Enum.Material.Neon
	sentry.Transparency = 0.1
	sentry.Size = Vector3.one * 1.6
	sentry.CFrame = CFrame.new(data.Center + Vector3.new(0, 2.5, 0))
	beams[data.Id] = add("Beam", part, data.At, data.At + data.Duration, data, sentry)
end

handlers.BeamEnd = function(data)
	local effect = beams[data.Id]
	if effect then
		effect.EndAt = 0 -- released on the next pass
	end
end

handlers.Wall = function(data)
	local at = data.At - workspace:GetServerTimeNow()
	task.delay(math.max(at, 0), function()
		local color = Defs.Waller.Color
		local half = data.Length / 2
		burst(data.Center - data.Along * half * 0.66, color, 1.1)
		burst(data.Center, color, 1.3)
		burst(data.Center + data.Along * half * 0.66, color, 1.1)
	end)
end

handlers.Blink = function(data)
	local color = Defs.Teleporter.Color
	burst(data.From + Vector3.new(0, 2, 0), color, 1.4)
	burst(data.To + Vector3.new(0, 2, 0), color, 1.4)
end

handlers.Burst = function(data)
	if data.Kind == "Frostnova" then
		-- a ring of frost bursts round the wave's band
		local color = Defs.Frostnova.Color
		local radius = data.Radius or 7
		local inner = data.Inner or 0
		local points = if inner > 0 then 8 else 4
		local r = if inner > 0 then (radius + inner) / 2 else radius * 0.5
		for k = 1, points do
			local a = k / points * math.pi * 2
			burst(data.Position + Vector3.new(math.cos(a) * r, 1, math.sin(a) * r), color, 1.1)
		end
		return
	end
	local color = if data.Kind == "Frozen" then Defs.Frozen.Color else Defs.Mortar.Color
	burst(data.Position + Vector3.new(0, 1, 0), color, math.clamp((data.Radius or 4) / 3, 1, 2.5))
end

-- Orbiter: Count arcane orbs (glassy, not neon-bright) round the elite, same angle formula as the server.
handlers.Orbit = function(data)
	if typeof(data.Model) ~= "Instance" then
		return
	end
	local hub = take("Ball") :: BasePart
	hub.Transparency = 1
	hub.Size = Vector3.one * 0.2
	local orbs = {}
	for _ = 1, math.clamp(tonumber(data.Count) or 3, 1, 8) do
		local orb = take("Ball") :: BasePart
		orb.Color = Defs.Orbiter.Color
		orb.Material = Enum.Material.Glass
		orb.Transparency = 0.9
		orb.Size = Vector3.one * 2.6
		orb.Parent = folder
		table.insert(orbs, orb)
	end
	data.Orbs = orbs
	beams[data.Id] = add("Orbit", hub, data.At, data.At + data.Duration, data)
end

handlers.OrbitEnd = function(data)
	local effect = beams[data.Id]
	if effect then
		effect.EndAt = 0
	end
end

handlers.Reflect = function(data)
	local model, target = data.Model, data.Target
	if typeof(model) ~= "Instance" or typeof(target) ~= "Instance" or not model.Parent or not target.Parent then
		return
	end
	local from = model:GetPivot().Position
	local to = target:GetPivot().Position
	burst(from:Lerp(to, 0.35), Defs.Reflecting.Color, 0.9)
end

local function onEvent(kind: any, data: any)
	local handler = type(kind) == "string" and handlers[kind]
	if handler and type(data) == "table" then
		handler(data)
	end
end

----------------------------------------------------------------------------------------------------
-- Per-frame
----------------------------------------------------------------------------------------------------

local function stepEffect(effect: Effect, now: number, clock: number): boolean
	local data = effect.Data
	local kind = effect.Kind
	if kind == "Orb" then
		if now >= effect.EndAt then
			return false
		end
		local t = math.clamp((now - effect.StartAt) / math.max(effect.EndAt - effect.StartAt, 0.05), 0, 1)
		local y = 1.6 + math.sin(clock * 5) * 0.25
		effect.Part.Size = Vector3.one * (1.6 + t * 1.4)
		effect.Part.CFrame = CFrame.new(data.Position + Vector3.new(0, y, 0)) * CFrame.Angles(clock * 1.5, clock * 2, 0)
	elseif kind == "Mortar" then
		if now >= effect.EndAt then
			return false
		end
		local t = math.clamp((now - effect.StartAt) / math.max(effect.EndAt - effect.StartAt, 0.05), 0, 1)
		local from, to = data.From :: Vector3, data.To :: Vector3
		local apex = 10 + (to - from).Magnitude * 0.25
		local position = from:Lerp(to, t) + Vector3.new(0, 4 * apex * t * (1 - t), 0)
		effect.Part.CFrame = CFrame.new(position)
	elseif kind == "Pool" then
		if now >= effect.EndAt then
			return false
		end
		local emitter = effect.Part:FindFirstChild("Bubbles") :: ParticleEmitter?
		if now < effect.StartAt then
			effect.Part.Transparency = 1
			if emitter then
				emitter.Rate = 0
			end
		else
			local fade = math.clamp((effect.EndAt - now) / 0.6, 0, 1)
			effect.Part.Transparency = 1 - (0.45 + math.sin(clock * 4) * 0.08) * fade
			if emitter then
				emitter.Rate = 14 * fade
			end
		end
	elseif kind == "Orbit" then
		if now >= effect.EndAt then
			return false
		end
		local model = data.Model :: Model
		local root = model and model.Parent and (model.PrimaryPart or model:FindFirstChild("HumanoidRootPart"))
		if not root or not root:IsA("BasePart") then
			return false
		end
		local orbs = data.Orbs :: { BasePart }
		local warming = now < effect.StartAt
		local base = data.Angle0 + data.Speed * math.max(now - effect.StartAt, 0)
		local height = 1.6 + math.sin(clock * 4) * 0.2
		local floorY = root.Position.Y - root.Size.Y / 2
		for k, orb in orbs do
			local a = base + (k - 1) * math.pi * 2 / #orbs
			orb.CFrame = CFrame.new(root.Position.X + math.cos(a) * data.Radius, floorY + height, root.Position.Z + math.sin(a) * data.Radius)
			-- they fade in over the warning ring, then hold
			orb.Transparency = if warming then 0.2 + 0.7 * math.clamp(effect.StartAt - now, 0, 1) else 0.2
		end
	elseif kind == "Beam" then
		if now >= effect.EndAt then
			return false
		end
		local center = data.Center :: Vector3
		local sentry = effect.Extra :: BasePart
		sentry.CFrame = CFrame.new(center + Vector3.new(0, 2.5 + math.sin(clock * 3) * 0.3, 0))
		if now < effect.StartAt then
			effect.Part.Transparency = 1
			return true
		end
		local angle = data.Angle0 + data.Speed * (now - effect.StartAt)
		local direction = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local mid = center + direction * (data.Length / 2) + Vector3.new(0, 1.4, 0)
		effect.Part.CFrame = CFrame.fromMatrix(mid, direction, Vector3.yAxis)
		effect.Part.Transparency = 0.15 + math.sin(clock * 20) * 0.08
	end
	return true
end

local function step()
	local now = workspace:GetServerTimeNow()
	local clock = os.clock()
	-- auras
	for model, aura in auras do
		local root = aura.Root
		if not root.Parent or not model.Parent then
			releaseAura(model)
		else
			local foot = root.Position - Vector3.new(0, aura.HalfHeight - 0.1, 0)
			aura.Holder.CFrame = CFrame.new(foot)
			local pulse = 0.5 + math.sin(clock * 3 + aura.Phase) * 0.12
			for i, ring in aura.Rings do
				ring.CFrame = CFrame.new(foot + Vector3.new(0, 0.05 * i, 0)) * FLAT
				ring.Transparency = pulse + i * 0.06
			end
			local bubbleUntil = model:GetAttribute("EliteBubbleUntil")
			local shielded = type(bubbleUntil) == "number" and bubbleUntil > now
			if shielded then
				local bubble = aura.Bubble
				if not bubble then
					bubble = take("Bubble") :: BasePart
					bubble.Parent = folder
					aura.Bubble = bubble
				end
				local size = math.max(root.Size.X, root.Size.Y, root.Size.Z) * 1.35
				;(bubble :: BasePart).Size = Vector3.one * size
				;(bubble :: BasePart).CFrame = root.CFrame
				;(bubble :: BasePart).Transparency = 0.1 + math.sin(clock * 8) * 0.05
			elseif aura.Bubble then
				give("Bubble", aura.Bubble)
				aura.Bubble = nil
			end
			-- Reflecting: a faint shimmer while the mirror rises, a glassy shell while it reflects
			local reflectAt = model:GetAttribute("EliteReflectAt")
			local reflectUntil = model:GetAttribute("EliteReflectUntil")
			if type(reflectAt) == "number" and type(reflectUntil) == "number" and now < reflectUntil and now > reflectAt - 1.2 then
				local mirror = aura.Mirror
				if not mirror then
					mirror = take("Mirror") :: BasePart
					aura.Mirror = mirror
				end
				local m = mirror :: BasePart
				m.Parent = folder
				m.Size = Vector3.one * math.max(root.Size.X, root.Size.Y, root.Size.Z) * 1.45
				m.CFrame = root.CFrame * CFrame.Angles(0, clock * 1.5, 0)
				m.Transparency = if now < reflectAt then 0.85 + math.sin(clock * 14) * 0.08 else 0.45 + math.sin(clock * 6) * 0.05
			elseif aura.Mirror then
				give("Mirror", aura.Mirror)
				aura.Mirror = nil
			end
		end
	end
	-- hazards
	local i = 1
	while i <= #effects do
		local effect = effects[i]
		local ok, keep = pcall(stepEffect, effect, now, clock)
		if not ok or not keep then
			effects[i] = effects[#effects]
			effects[#effects] = nil
			release(effect)
		else
			i += 1
		end
	end
end

----------------------------------------------------------------------------------------------------

local function waitChild(parent: Instance, name: string): Instance
	local found = parent:FindFirstChild(name)
	while not found do
		parent.ChildAdded:Wait()
		found = parent:FindFirstChild(name)
	end
	return found :: Instance
end

function EliteFx.Start()
	if started then
		return
	end
	started = true
	local f = Instance.new("Folder")
	f.Name = "EliteFx"
	f.Parent = workspace
	folder = f
	local controllers = script.Parent.Parent
	local glow = controllers:FindFirstChild("GlowFx")
	if glow then
		local ok, result = pcall(require, glow)
		glowFx = if ok then result else nil
	end
	RunService.Heartbeat:Connect(step)
	task.spawn(function()
		local remote = waitChild(waitChild(ReplicatedStorage, "Remotes"), "EliteEvent")
		;(remote :: RemoteEvent).OnClientEvent:Connect(function(kind, data)
			local ok, err = pcall(onEvent, kind, data)
			if not ok then
				warn("[EliteFx]", err)
			end
		end)
	end)
	task.spawn(function()
		local mobs = waitChild(waitChild(workspace, "Trials"), "Mobs")
		mobs.ChildAdded:Connect(watchMob)
		for _, child in mobs:GetChildren() do
			watchMob(child)
		end
	end)
end

return EliteFx
