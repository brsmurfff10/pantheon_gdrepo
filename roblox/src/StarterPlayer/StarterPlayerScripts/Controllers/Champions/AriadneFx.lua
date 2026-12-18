-- Ariadne, the Threadspinner: her kit rebuilt from Roblox primitives in the house style (the Godot build plays
-- Blender exports, pantheon/scripts/client/fx/champions/ariadne_fx.gd; the beats, timings, colours and the
-- thread motion follow it, the thread maths is ported as is).
-- Crimson silk with a white-hot core, silver needles and spindles.
--   Threads are SilkLines: chains of camera-facing Beams between Terrain attachments, re-posed every frame
--   through a polyline (resampled), so they shoot in, twang, shiver, kink round an enemy and recoil.
--   RMB  SpindleThrown: the spindle tumbles in an arc to its spot and plants (a burst). Planted spindles and
--        the threads between them are drawn from the caster's replicated "Spindles" attribute
--        (AriadneLogic.SpindlesOf / Threads, as the server strings them), seen by everyone.
--        ThreadCrossed: the thread kinks round the enemy, then twangs; clinging fibres + a glow for the slow.
--   Q    Snapped: every thread breaks at its victim (or its middle) into two jagged recoils; each spindle bursts.
--   LMB  ProjectileSpawned / Ended (AriadneNeedle): a silver needle with a whipping crimson tail; MarkStacks:
--        a flash per stack, the stitch helix on the third.
--   E    ProjectileSpawned / Ended (Reel): the hook lashes out on a sinuous line; on a hit the line holds,
--        tensing, brightening and shivering until ReelPulled yanks (a streak + landing burst), then lets go.
--   R    LabyrinthRaised: a ring of silver posts rising with crimson thread woven round it; LabyrinthCaught: a
--        burst where they crossed; LabyrinthEnded (or its time running out): it unravels.
--   SPACE SwingAnchored + Dash (SilkSwing): a line from her hand to the anchor while she zips, a catch burst on a
--        spindle, a crimson streak and trail.
--   Her roots (StatusApplied Rooted from an Ariadne): thread bands binding the body.
-- Not ported: her arm poses (Godot turns the toon body's shoulder bone; Roblox characters have none to drive).
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local AriadneLogic = require(Shared:WaitForChild("Champions"):WaitForChild("AriadneLogic"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local AriadneFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local FPS = 30
local THREAD_UP = 1.22 -- a planted spindle's thread height
local THICK = 0.42 -- a thread's width (studs)
local HAND = Vector3.new(1.7, 4.1, 0.6) -- forward, up, right of her feet (her raised hand)
local CRIMSON = Color3.new(0.86, 0.06, 0.14)
local SCARLET = Color3.new(1.0, 0.25, 0.22)
local SILVER = Color3.new(0.86, 0.88, 0.95)
local CORE = Color3.fromRGB(255, 220, 226) -- the thread's white-hot core
local CRIMSON_DARK = Color3.fromRGB(110, 14, 30)
local WHITE = Color3.new(1, 1, 1)
local TINY = Vector3.one * 0.05

local LINK = (AbilityDefinitions.Spindle and AbilityDefinitions.Spindle.Spindle and AbilityDefinitions.Spindle.Spindle.Link) or 18

local function now(): number
	return os.clock()
end

local function floorY(): number
	return Config.Arena.FloorY
end

local function ground(p: Vector3, lift: number?): Vector3
	return Vector3.new(p.X, floorY() + (lift or 0), p.Z)
end

local function flat(v: Vector3?): Vector3
	if typeof(v) ~= "Vector3" then
		return Vector3.new(0, 0, -1)
	end
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.001 then f.Unit else Vector3.new(0, 0, -1)
end

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model.Parent then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function part(props: { [string]: any }): Part
	return ToonFx.Part(props)
end

local function tween(instance: Instance, time: number, goals, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

-- Shrinks and fades parts away over `time`, then removes them (nothing pops out of existence).
local function fadeParts(parts: { BasePart }, time: number)
	for _, p in parts do
		if p.Parent then
			tween(p, time, { Transparency = 1, Size = p.Size * 0.3 })
			Debris:AddItem(p, time)
		end
	end
end

local function destroyParts(parts: { Instance })
	for _, p in parts do
		p:Destroy()
	end
end

local function flash(model: any, color: Color3)
	if typeof(model) == "Instance" and model:IsA("Model") and model.Parent then
		HighlightController.Flash(model, color)
	end
end

-- A status glow held for `seconds` (a later glow under the same key extends it).
local glowUntil: { [Model]: { [string]: number } } = {}
local function glow(model: any, key: string, fill: Color3, fillTransparency: number, outline: Color3, seconds: number)
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not model.Parent then
		return
	end
	HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
	local byKey = glowUntil[model] or {}
	glowUntil[model] = byKey
	local untilAt = now() + seconds
	byKey[key] = math.max(byKey[key] or 0, untilAt)
	task.delay(seconds, function()
		local current = glowUntil[model]
		if current and now() >= (current[key] or 0) - 0.02 then
			current[key] = nil
			if model.Parent then
				HighlightController.SetGlow(model, key, nil)
			end
		end
	end)
end

local function clearGlows(model: any)
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return
	end
	glowUntil[model] = nil
	for _, key in { "AriadneSlow", "AriadneStitch", "AriadneRoot" } do
		HighlightController.SetGlow(model, key, nil)
	end
end

local function disk(at: Vector3, radius: number, color: Color3, transparency: number): Part
	return part({
		Name = "AriadneDisk",
		Shape = Enum.PartType.Cylinder,
		Color = color,
		Transparency = transparency,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
	})
end

-- Her raised hand (forward, up, right of her feet), turned toward `toward` (else her facing).
local function handOf(model: any, toward: Vector3?): Vector3?
	local root = rootOf(model)
	if not root then
		return nil
	end
	local d = flat(if toward then toward - root.Position else root.CFrame.LookVector)
	return ground(root.Position) + d * HAND.X + UP * HAND.Y + d:Cross(UP) * HAND.Z
end

local function chestOf(root: BasePart, from: Vector3): Vector3
	local d = flat(root.Position - from)
	return ground(root.Position) - d * 0.8 + UP * 3.4
end

-- ----------------------------------------------------------------------- frame loop + camera shake

-- Per-frame jobs: each returns false when done.
local jobs: { (dt: number) -> boolean } = {}
local function everyFrame(job: (dt: number) -> boolean)
	table.insert(jobs, job)
end

local shakes: { { Born: number, Life: number, Strength: number } } = {}
local function shake(at: Vector3, strength: number, life: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local focus = camera.CFrame.Position + camera.CFrame.LookVector * 60
	local felt = strength * math.clamp(1 - Vector3.new(at.X - focus.X, 0, at.Z - focus.Z).Magnitude / 60, 0, 1)
	if felt > 0.01 then
		table.insert(shakes, { Born = os.clock(), Life = life, Strength = felt })
	end
end

-- ----------------------------------------------------------------------- thread lines

-- The sideways shiver axis of a line along `d` (a little up, so it reads from the top-down camera).
local function sideOf(d: Vector3): Vector3
	local h = Vector3.new(-d.Z, 0, d.X)
	h = if h.Magnitude > 1e-4 then h.Unit else Vector3.xAxis
	return (h * 0.75 + UP * 0.66).Unit
end

-- `n` + 1 points evenly spaced along the polyline `pts`.
local function resample(pts: { Vector3 }, n: number): { Vector3 }
	local count = #pts
	if count < 2 then
		return table.create(n + 1, pts[1] or Vector3.zero)
	end
	local acc = { 0 }
	for i = 2, count do
		acc[i] = acc[i - 1] + (pts[i] - pts[i - 1]).Magnitude
	end
	local total = acc[count]
	local out = table.create(n + 1)
	local j = 2
	for k = 0, n do
		local s = total * k / n
		while j < count and acc[j] < s do
			j += 1
		end
		local span = acc[j] - acc[j - 1]
		local t = if span < 1e-6 then 0 else (s - acc[j - 1]) / span
		out[k + 1] = pts[j - 1]:Lerp(pts[j], math.clamp(t, 0, 1))
	end
	return out
end

-- A taut line a -> b with a standing-wave shiver (amp1: the middle, amp3: three humps) and a sag.
local function vibrate(a: Vector3, b: Vector3, n: number, amp1: number?, amp3: number?, sag: number?): { Vector3 }
	local d = b - a
	local side = sideOf(d)
	local m1, m3, sg = amp1 or 0, amp3 or 0, sag or 0
	local pts = table.create(n + 1)
	for i = 0, n do
		local s = i / n
		pts[i + 1] = a + d * s + side * (m1 * math.sin(math.pi * s) + m3 * math.sin(3 * math.pi * s)) - UP * sg * 4 * s * (1 - s)
	end
	return pts
end

-- A plucked string's decaying wobble at `t` frames: (middle amplitude, three-hump amplitude).
local function twang(t: number, a: number?, tau: number?, w: number?): (number, number)
	if t < 0 then
		return 0, 0
	end
	local amp, decay, freq = a or 0.33, tau or 5, w or 2.3
	local e = math.exp(-t / decay)
	return amp * e * math.cos(freq * t), amp * 0.45 * e * math.cos(freq * 2.3 * t + 1)
end

type Silk = {
	Atts: { Attachment },
	Outer: { Beam },
	Core: { Beam },
	Width: number,
	Boost: number,
	Dead: boolean,
}

local function newBeam(a0: Attachment, a1: Attachment, color: Color3, width: number, transparency: number, emission: number): Beam
	local b = Instance.new("Beam")
	b.Attachment0 = a0
	b.Attachment1 = a1
	b.FaceCamera = true
	b.Segments = 1
	b.LightInfluence = 0
	b.LightEmission = emission
	b.Color = ColorSequence.new(color)
	b.Transparency = NumberSequence.new(transparency)
	b.Width0 = width
	b.Width1 = width
	b.Parent = a0
	return b
end

local function newAttachment(at: Vector3?): Attachment
	local a = Instance.new("Attachment")
	a.Name = "AriadneSilk"
	-- Terrain sits at the origin: an attachment's Position there is a world position
	a.Position = at or Vector3.zero
	a.Parent = workspace.Terrain
	return a
end

-- A thread of `n` links, `width` studs wide: a crimson ply round a white-hot core.
local function newSilk(n: number, width: number): Silk
	local atts, outer, core = {}, {}, {}
	for i = 1, n + 1 do
		atts[i] = newAttachment()
	end
	for i = 1, n do
		outer[i] = newBeam(atts[i], atts[i + 1], CRIMSON, 0, 0.12, 0.25)
		core[i] = newBeam(atts[i], atts[i + 1], CORE, 0, 0.05, 1)
	end
	return { Atts = atts, Outer = outer, Core = core, Width = width, Boost = -1, Dead = false }
end

local function destroySilk(silk: Silk)
	silk.Dead = true
	for _, a in silk.Atts do
		a:Destroy()
	end
	table.clear(silk.Atts)
end

-- Poses the thread through the polyline `pts`; boost brightens it, thin (0..1) narrows it.
local function poseSilk(silk: Silk, pts: { Vector3 }, boost: number?, thin: number?)
	if silk.Dead then
		return
	end
	local b = boost or 0
	local k = thin or 1
	local n = #silk.Outer
	local path = resample(pts, n)
	for i = 1, n + 1 do
		silk.Atts[i].Position = path[i]
	end
	local w = if k <= 0.01 then 0 else silk.Width * k
	local wc = w * 0.38 * (1 + b * 1.5)
	local recolour = math.abs(b - silk.Boost) > 0.02
	local colour = if recolour then ColorSequence.new(CRIMSON:Lerp(SCARLET, math.clamp(b * 2.5, 0, 1))) else nil
	if recolour then
		silk.Boost = b
	end
	for i = 1, n do
		local o, c = silk.Outer[i], silk.Core[i]
		o.Width0, o.Width1 = w, w
		c.Width0, c.Width1 = wc, wc
		if colour then
			o.Color = colour
		end
	end
end

-- Fades the thread away (thinning and clearing) over `seconds`, then removes it.
local function fadeSilk(silk: Silk, seconds: number)
	if silk.Dead then
		return
	end
	silk.Dead = true
	local born = now()
	local life = math.max(seconds, 0.02)
	local widths = {}
	for i, o in silk.Outer do
		widths[i] = o.Width0
	end
	everyFrame(function()
		local u = math.clamp((now() - born) / life, 0, 1)
		if u >= 1 or #silk.Atts == 0 then
			destroySilk(silk)
			return false
		end
		local outerT = NumberSequence.new(0.12 + 0.88 * u)
		local coreT = NumberSequence.new(0.05 + 0.95 * u)
		local shrink = 1 - 0.6 * u
		for i, o in silk.Outer do
			local c = silk.Core[i]
			o.Transparency = outerT
			c.Transparency = coreT
			o.Width0, o.Width1 = widths[i] * shrink, widths[i] * shrink
			c.Width0, c.Width1 = widths[i] * 0.38 * shrink, widths[i] * 0.38 * shrink
		end
		return true
	end)
end

-- Runs a free thread animation: step(t seconds) -> false when done (then the thread fades over `fade`).
local function animate(silk: Silk, step: (t: number) -> boolean, fade: number)
	local start = now()
	everyFrame(function()
		if silk.Dead then
			return false
		end
		if not step(now() - start) then
			fadeSilk(silk, fade)
			return false
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- spindles + threads (RMB)

-- A spindle: a silver shaft, a crimson thread-wound diamond at thread height, a whorl at its foot.
local function newSpindleParts(): { BasePart }
	return {
		part({ Name = "AriSpindleShaft", Material = Enum.Material.SmoothPlastic, Color = SILVER, Shape = Enum.PartType.Cylinder, Size = Vector3.new(2.6, 0.2, 0.2) }),
		part({ Name = "AriSpindleWound", Color = CRIMSON, Size = Vector3.new(0.72, 1.1, 0.72) }),
		part({ Name = "AriSpindleBand", Material = Enum.Material.SmoothPlastic, Color = CRIMSON_DARK, Size = Vector3.new(0.8, 0.22, 0.8) }),
		part({ Name = "AriSpindleKnob", Color = SILVER, Shape = Enum.PartType.Ball, Size = Vector3.one * 0.38 }),
		part({ Name = "AriSpindleWhorl", Material = Enum.Material.SmoothPlastic, Color = CRIMSON_DARK, Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.16, 0.9, 0.9) }),
	}
end

-- Places a spindle whose foot frame is `base` (its Y the spindle's axis), turned `spin` about that axis.
local function placeSpindle(parts: { BasePart }, base: CFrame, spin: number)
	local frame = base * CFrame.Angles(0, spin, 0)
	parts[1].CFrame = frame * CFrame.new(0, 1.3, 0) * CFrame.Angles(0, 0, math.pi / 2)
	parts[2].CFrame = frame * CFrame.new(0, THREAD_UP, 0) * CFrame.Angles(0, math.pi / 4, 0)
	parts[3].CFrame = frame * CFrame.new(0, THREAD_UP, 0) * CFrame.Angles(0, math.pi / 4, 0)
	parts[4].CFrame = frame * CFrame.new(0, 2.6, 0)
	parts[5].CFrame = frame * CFrame.new(0, 0.4, 0) * CFrame.Angles(0, 0, math.pi / 2)
end

type Drawn = { Parts: { BasePart }, Ring: { BasePart }, Position: Vector3, Fresh: number, Spin: number, Phase: number }
local drawnSpindles: { [Model]: { [number]: Drawn } } = {}
local gone: { [number]: boolean } = {} -- spindle ids snapped / removed (not redrawn from a late attribute)

type ThreadDraw = {
	Line: Silk,
	A: Vector3,
	B: Vector3,
	Born: number,
	TwangAt: number,
	KinkUntil: number,
	KinkAt: Vector3?,
	KinkTarget: Model?,
	KinkDir: Vector3?,
	Snapped: boolean?,
}
local drawnThreads: { [Model]: { [string]: ThreadDraw } } = {}
local threadCache: { [Model]: { Raw: any, Until: number, Threads: { AriadneLogic.Thread } } } = {}

-- An Ariadne body, or any body whose loadout holds one of Ariadne's abilities (Pantheon Online heroes borrow kits).
local ARIADNE_KIT: { [string]: boolean } = {}
do
	local ok, defs = pcall(function()
		return require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("ChampionDefinitions")) :: any
	end)
	local kit = ok and defs and defs.Ariadne and defs.Ariadne.Abilities
	if kit then
		for _, id in kit do
			ARIADNE_KIT[id] = true
		end
	end
end
local function usesAriadneKit(model: Instance): boolean
	if model:GetAttribute("ChampionId") == "Ariadne" then
		return true
	end
	for _, slot in { "Primary", "Secondary", "Q", "E", "R", "Space" } do
		local id = model:GetAttribute("Ability_" .. slot)
		if typeof(id) == "string" and ARIADNE_KIT[id] then
			return true
		end
	end
	return false
end

-- Every Ariadne in the world (players and bots), by the server's Combatant tag.
local function ariadnes(): { Model }
	local out = {}
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:IsA("Model") and model.Parent and usesAriadneKit(model) then
			table.insert(out, model)
		end
	end
	return out
end

local function liveSpindles(model: Model): { AriadneLogic.Spindle }
	local out = {}
	for _, s in AriadneLogic.SpindlesOf(model) do
		if not gone[s.Id] then
			table.insert(out, s)
		end
	end
	return out
end

-- Her threads (re-derived when her spindles change, and a few times a second for walls coming and going).
local function threadsFor(model: Model): { AriadneLogic.Thread }
	local raw = model:GetAttribute("Spindles")
	local cache = threadCache[model]
	if cache and cache.Raw == raw and now() < cache.Until then
		return cache.Threads
	end
	local threads = AriadneLogic.Threads(liveSpindles(model), LINK)
	threadCache[model] = { Raw = raw, Until = now() + 0.3, Threads = threads }
	return threads
end

local function planted(model: Model, id: number, at: Vector3): Drawn
	local byId = drawnSpindles[model]
	if not byId then
		byId = {}
		drawnSpindles[model] = byId
	end
	local d = byId[id]
	if not d then
		local ring = ToonFx.NewRing(10, CRIMSON, 0.35)
		ToonFx.PlaceRing(ring, ground(at, 0.05), 0.85, 0.18)
		d = { Parts = newSpindleParts(), Ring = ring, Position = ground(at), Fresh = 0, Spin = 1.2 + rng:NextNumber() * 0.4, Phase = rng:NextNumber() * 6 }
		byId[id] = d
	end
	return d
end

local function fadeSpindle(d: Drawn, seconds: number)
	fadeParts(d.Parts, seconds)
	fadeParts(d.Ring, seconds)
end

local function stepSpindles()
	local t = now()
	local seen = {}
	for _, model in ariadnes() do
		seen[model] = true
		local live = {}
		for _, s in liveSpindles(model) do
			live[s.Id] = true
			planted(model, s.Id, s.Position)
		end
		local byId = drawnSpindles[model]
		if byId then
			for id, d in byId do
				if not live[id] and t >= d.Fresh then
					fadeSpindle(d, 0.35)
					byId[id] = nil
				end
			end
		end
	end
	for model, byId in drawnSpindles do
		if not seen[model] then
			for _, d in byId do
				fadeSpindle(d, 0.35)
			end
			drawnSpindles[model] = nil
		else
			for _, d in byId do
				-- the wound diamond turns slowly and breathes
				placeSpindle(d.Parts, CFrame.new(d.Position + UP * 0.04 * math.sin(t * 3 + d.Phase)), t * d.Spin + d.Phase)
			end
		end
	end
end

-- The spindle lands: dust and a crimson burst where it bites the floor.
local function plantBurst(at: Vector3)
	ToonFx.Starburst(ground(at, 0.08), CRIMSON, 1.6, 0.25, 8)
	ToonFx.Shockwave(ground(at, 0.06), SCARLET, 3, 0.3, 0.3)
	ToonFx.Puffs(ground(at, 0.4), CRIMSON_DARK, 3, 1, 0.8, 0.4)
	ToonFx.Core(ground(at, THREAD_UP), SCARLET, 1, 0.12)
end

local function spindleThrown(data)
	local caster = data.Caster
	local id = data.Id or 0
	if typeof(data.Position) ~= "Vector3" then
		return
	end
	local to = ground(data.Position)
	local from = handOf(caster, to) or (to + UP * 4)
	local flight = math.max(data.FlightTime or 0.3, 0.05)
	local parts = newSpindleParts()
	local side = flat(to - from):Cross(UP)
	if side.Magnitude < 0.01 then
		side = Vector3.xAxis
	end
	local start = now()
	everyFrame(function()
		local u = math.clamp((now() - start) / flight, 0, 1)
		if not parts[1].Parent then
			return false
		end
		local p = from:Lerp(to, u) + UP * 4 * 2.7 * u * (1 - u) + UP * 1.4 * (1 - u)
		local tumble = -3.5 * math.pi * (1 - u) ^ 1.3
		placeSpindle(parts, CFrame.new(p - UP * 1.4 * u) * CFrame.fromAxisAngle(side.Unit, tumble), 0)
		if u >= 1 then
			destroyParts(parts)
			plantBurst(to)
			if typeof(caster) == "Instance" and caster:IsA("Model") and not gone[id] then
				planted(caster, id, to).Fresh = now() + 0.5
			end
			return false
		end
		return true
	end)
end

local function poseThread(th: ThreadDraw, t: number)
	local a, b = th.A, th.B
	local grow = math.clamp((t - th.Born) / 0.1, 0, 1)
	if grow < 1 then
		poseSilk(th.Line, { a, a:Lerp(b, grow) }, 0.25)
		return
	end
	if t < th.KinkUntil and th.KinkAt then
		local at = th.KinkAt :: Vector3
		local root = rootOf(th.KinkTarget)
		if root then
			at = ground(root.Position)
		end
		local along = b - a
		local dir = if along.Magnitude > 1e-4 then along.Unit else Vector3.xAxis
		local foot = a + dir * (at - a):Dot(dir)
		foot = Vector3.new(foot.X, a.Y, foot.Z)
		local push = th.KinkDir or Vector3.zero
		local w = 1
		poseSilk(th.Line, {
			a,
			foot - dir * w + push * 0.5,
			foot - dir * w * 0.35 + push * 0.95,
			foot + dir * w * 0.35 + push * 0.95,
			foot + dir * w + push * 0.5,
			b,
		}, 0.22)
		return
	end
	local tx, ty = twang((t - th.TwangAt) * FPS)
	local hum = 0.03 * math.sin(t * 27 + th.Born)
	local boost = 0.18 * math.exp(-math.max(t - th.TwangAt, 0) * 10)
	poseSilk(th.Line, vibrate(a, b, 14, tx + hum, ty), boost)
end

local function stepThreads()
	local t = now()
	local alive: { [Model]: { [string]: boolean } } = {}
	for _, model in ariadnes() do
		local byKey = drawnThreads[model]
		if not byKey then
			byKey = {}
			drawnThreads[model] = byKey
		end
		local keys = {}
		alive[model] = keys
		for _, thread in threadsFor(model) do
			keys[thread.Key] = true
			local th = byKey[thread.Key]
			if not th then
				th = { Line = newSilk(8, THICK), A = thread.PA, B = thread.PB, Born = t, TwangAt = t + 0.1, KinkUntil = -1 }
				byKey[thread.Key] = th
			end
			th.A = thread.PA + UP * THREAD_UP
			th.B = thread.PB + UP * THREAD_UP
			poseThread(th, t)
		end
	end
	for model, byKey in drawnThreads do
		local keys = alive[model]
		for key, th in byKey do
			if not keys or not keys[key] then
				if not th.Snapped then
					fadeSilk(th.Line, 0.3)
				end
				byKey[key] = nil
			end
		end
		if not keys then
			drawnThreads[model] = nil
			threadCache[model] = nil
		end
	end
end

-- Clinging fibres on a slowed body: short crimson strands round the legs, falling away as the slow ends.
local function cling(target: Model, seconds: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local fibres = {}
	for i = 1, 7 do
		fibres[i] = {
			Part = part({ Name = "AriCling", Color = if i % 3 == 0 then SCARLET else CRIMSON, Size = Vector3.new(0.09, 0.09, rng:NextNumber(0.8, 1.3)) }),
			Angle = (i - 1) / 7 * math.pi * 2 + rng:NextNumber(-0.3, 0.3),
			Height = rng:NextNumber(0.5, 2.3),
			Tilt = rng:NextNumber(-0.9, 0.9),
		}
	end
	local born = now()
	local hold = math.max(seconds, 0.2)
	local OUT = 0.3
	everyFrame(function()
		local age = now() - born
		if not root.Parent or age >= hold + OUT then
			for _, f in fibres do
				f.Part:Destroy()
			end
			return false
		end
		local out = math.clamp((age - hold) / OUT, 0, 1)
		local grow = math.clamp(age / 0.1, 0, 1)
		local base = ground(root.Position)
		for _, f in fibres do
			local a = f.Angle + 0.15 * math.sin(age * 5 + f.Angle)
			local r = 0.95 + 0.6 * (1 - grow)
			local p = base + Vector3.new(math.cos(a) * r, f.Height - out * 1.2, math.sin(a) * r)
			local tangent = Vector3.new(-math.sin(a), f.Tilt, math.cos(a))
			f.Part.CFrame = CFrame.lookAt(p, p + tangent)
			f.Part.Transparency = out
		end
		return true
	end)
end

local function threadCrossed(data)
	local caster = data.Caster
	local key = `{data.A}:{data.B}`
	local byKey = typeof(caster) == "Instance" and drawnThreads[caster] or nil
	local th = byKey and byKey[key]
	local dir = flat(data.Direction or Vector3.xAxis)
	if th and typeof(data.Position) == "Vector3" then
		th.KinkUntil = now() + 0.2
		th.KinkAt = ground(data.Position)
		th.KinkTarget = data.Target
		th.KinkDir = dir
		th.TwangAt = now() + 0.2
	end
	local target = data.Target
	local root = rootOf(target)
	if root then
		local at = ground(root.Position, 1.6)
		ToonFx.Core(at, SCARLET, 1.4, 0.14)
		ToonFx.Sparks(at, CRIMSON, 6, 2.6, 0.28, dir, 50)
		ToonFx.Puffs(ground(root.Position, 0.5), CRIMSON_DARK, 2, 0.8, 0.8, 0.35)
		local slow = data.SlowDuration or 1.5
		cling(target, slow)
		flash(target, SCARLET)
		glow(target, "AriadneSlow", CRIMSON, 0.85, SCARLET, slow)
	end
end

-- ----------------------------------------------------------------------- Snap (Q)

-- One half of a snapped thread whipping back from the break to its spindle: jagged, curling, thinning.
local function recoil(from: Vector3, anchor: Vector3)
	local line = newSilk(6, THICK)
	animate(line, function(t: number): boolean
		local u = math.clamp(t / 0.4, 0, 1)
		local reach = 1 - (1 - math.min(1, u * 1.4)) ^ 2.6
		local e = from + (anchor - from) * 0.88 * reach + UP * 1.05 * math.sin(math.pi * math.min(1, u * 1.2))
		local d = e - anchor
		local side = sideOf(d)
		local amp = 0.6 * (1 - u) ^ 1.2
		local pts = table.create(11)
		for q = 0, 10 do
			local s = q / 10
			local zig = if q > 0 and q < 10 then amp * (if (q // 2) % 2 == 1 then 1 else -1) * s else 0
			pts[q + 1] = anchor + d * s + side * zig + UP * 0.54 * u * s * s
		end
		poseSilk(line, pts, if t < 0.05 then 0.16 else 0, if u < 0.5 then 1 else math.max(0.2, 1 - (u - 0.5) * 1.6))
		return u < 1
	end, 0.12)
end

local function snapped(data)
	local caster = data.Caster
	local breaks: { [string]: any } = {}
	for _, pair in data.On or {} do
		if type(pair) == "table" and pair.Key then
			breaks[pair.Key] = pair.Target
		end
	end
	local byKey = typeof(caster) == "Instance" and drawnThreads[caster] or nil
	for _, line in data.Threads or {} do
		local a = ground(Vector3.new(line[2], 0, line[3]), THREAD_UP)
		local b = ground(Vector3.new(line[5], 0, line[6]), THREAD_UP)
		local key = `{line[1]}:{line[4]}`
		local th = byKey and byKey[key]
		if th then
			th.Snapped = true
			destroySilk(th.Line)
		end
		local at = a:Lerp(b, 0.5)
		local victim = rootOf(breaks[key])
		local along = b - a
		if victim and along.Magnitude > 1e-3 then
			local dir = along.Unit
			at = a + dir * math.clamp((ground(victim.Position, THREAD_UP) - a):Dot(dir), 0, along.Magnitude)
		end
		-- the break: a white-hot pop and a spray of scarlet fibres across the line
		ToonFx.Core(at, WHITE, 1.6, 0.14)
		ToonFx.Sparks(at, SCARLET, 8, 3, 0.3, sideOf(along), 70)
		GlowFx.Impact(at, CRIMSON, 0.55, CRIMSON_DARK)
		recoil(at, a)
		recoil(at, b)
	end
	for _, s in data.Spindles or {} do
		local id = s[1]
		gone[id] = true
		local at = ground(Vector3.new(s[2], 0, s[3]))
		local byId = typeof(caster) == "Instance" and drawnSpindles[caster] or nil
		local drawn = byId and byId[id]
		if drawn then
			destroyParts(drawn.Parts)
			fadeParts(drawn.Ring, 0.2)
			byId[id] = nil
		end
		-- the spindle bursts apart
		ToonFx.Shockwave(ground(at, 0.08), CRIMSON, 4.5, 0.35, 0.45)
		ToonFx.Sparks(ground(at, THREAD_UP), SILVER, 6, 2.5, 0.3, UP, 70)
		ToonFx.Core(ground(at, THREAD_UP), SCARLET, 1.3, 0.14)
		ToonFx.Puffs(ground(at, 0.5), CRIMSON_DARK, 3, 1, 0.9, 0.4)
	end
	if typeof(caster) == "Instance" then
		threadCache[caster] = nil
	end
	local root = rootOf(caster)
	shake(if root then ground(root.Position) else Vector3.zero, 0.35, 0.25)
	for _, target in data.Hits or {} do
		flash(target, WHITE)
	end
end

-- ----------------------------------------------------------------------- the needle (LMB) + the hook (E)

-- The needle: a silver shaft with a white-hot point and a crimson eye.
local function newNeedle(): { BasePart }
	return {
		part({ Name = "AriNeedle", Material = Enum.Material.SmoothPlastic, Color = SILVER, Size = Vector3.new(0.14, 0.14, 1.7) }),
		part({ Name = "AriNeedlePoint", Color = WHITE, Size = Vector3.new(0.1, 0.1, 0.4) }),
		part({ Name = "AriNeedleEye", Color = CRIMSON, Size = Vector3.new(0.22, 0.22, 0.3) }),
	}
end

local function placeNeedle(parts: { BasePart }, head: Vector3, dir: Vector3)
	local frame = CFrame.lookAt(head, head + dir)
	parts[1].CFrame = frame * CFrame.new(0, 0, 0.9)
	parts[2].CFrame = frame * CFrame.new(0, 0, 0.1)
	parts[3].CFrame = frame * CFrame.new(0, 0, 1.65)
end

-- The barbed hook: a silver shank with two crimson barbs swept back from the point.
local function newHook(): { BasePart }
	return {
		part({ Name = "AriHook", Material = Enum.Material.SmoothPlastic, Color = SILVER, Size = Vector3.new(0.17, 0.17, 1.1) }),
		part({ Name = "AriHookBarb", Color = CRIMSON, Size = Vector3.new(0.14, 0.14, 0.65) }),
		part({ Name = "AriHookBarb", Color = CRIMSON, Size = Vector3.new(0.14, 0.14, 0.65) }),
		part({ Name = "AriHookPoint", Color = WHITE, Size = Vector3.new(0.12, 0.12, 0.3) }),
	}
end

local function placeHook(parts: { BasePart }, at: Vector3, dir: Vector3)
	local frame = CFrame.lookAt(at, at + flat(dir))
	parts[1].CFrame = frame * CFrame.new(0, 0, 0.55)
	parts[2].CFrame = frame * CFrame.Angles(0, math.rad(35), 0) * CFrame.new(0, 0, 0.3)
	parts[3].CFrame = frame * CFrame.Angles(0, math.rad(-35), 0) * CFrame.new(0, 0, 0.3)
	parts[4].CFrame = frame * CFrame.new(0, 0, -0.1)
end

type Flight = {
	Parts: { BasePart },
	Line: Silk,
	Origin: Vector3,
	Direction: Vector3,
	Speed: number,
	Range: number,
	Start: number, -- server time
	Born: number,
	Caster: any,
	Ended: boolean,
	EndedAt: number,
	EndAt: Vector3?,
	Coast: boolean?, -- ended on a miss: glides on while fading
	Target: any,
	HookedAt: number,
	PulledAt: number?,
}
local NEEDLE_COAST = 0.3 -- seconds a missed needle glides on while it fades
local needles: { [any]: Flight } = {}
local hooks: { [any]: Flight } = {} -- by projectile id while flying
local reels: { [any]: Flight } = {} -- by caster once hooked

local function headOf(f: Flight): Vector3
	local travelled = math.clamp((workspace:GetServerTimeNow() - f.Start) * f.Speed, 0, f.Range)
	return f.Origin + f.Direction * travelled
end

local function projectile(data): boolean
	local ability = data.AbilityId
	if ability ~= "AriadneNeedle" and ability ~= "Reel" then
		return false
	end
	if typeof(data.Origin) ~= "Vector3" then
		return false
	end
	local f: Flight = {
		Parts = if ability == "AriadneNeedle" then newNeedle() else newHook(),
		Line = if ability == "AriadneNeedle" then newSilk(6, 0.24) else newSilk(12, THICK),
		Origin = ground(data.Origin, Config.Combat.ProjectileHeight),
		Direction = flat(data.Direction),
		Speed = data.Speed or 50,
		Range = data.Range or 30,
		Start = data.StartTime or workspace:GetServerTimeNow(),
		Born = now(),
		Caster = data.Owner,
		Ended = false,
		EndedAt = 0,
		HookedAt = 0,
	}
	if ability == "AriadneNeedle" then
		placeNeedle(f.Parts, f.Origin, f.Direction)
		needles[data.Id] = f
	else
		placeHook(f.Parts, f.Origin, f.Direction)
		hooks[data.Id] = f
	end
	return true
end

local function stepNeedles()
	local t = now()
	for id, n in needles do
		local dir = n.Direction
		local age = t - n.Born
		local after = if n.Ended then t - n.EndedAt else 0
		local head = if n.Ended then (n.EndAt or headOf(n)) else headOf(n)
		if n.Coast then
			-- glide on at flight speed, easing to a stop over NEEDLE_COAST seconds
			local u = math.clamp(after / NEEDLE_COAST, 0, 1)
			head += dir * (n.Speed * NEEDLE_COAST * 0.5 * (1 - (1 - u) ^ 2))
		end
		local side = dir:Cross(UP)
		if n.Parts[1].Parent then
			placeNeedle(n.Parts, head, dir)
		end
		-- the whipping thread tail, drooping once it stops
		local grow = math.clamp(age / 0.06, 0, 1)
		local pts = table.create(7)
		for i = 0, 6 do
			local s = i / 6
			local w = 0.4 * s ^ 1.2 * math.sin(age * 57 - s * 5.5) * math.exp(-after * (if n.Coast then 2 else 6))
			local droop = if n.Coast then 0 else 0.66 * s * s * (1 - math.exp(-after * 7.5))
			pts[i + 1] = head - dir * (1.86 + 2.85 * s * grow) + side * w + UP * (w * 0.35 - droop)
		end
		local strength = if n.Coast then math.max(0, 1 - after / NEEDLE_COAST)
			elseif after < 0.18 then 1
			else math.max(0.15, 1 - (after - 0.18) * 5)
		poseSilk(n.Line, pts, 0, strength)
		if n.Ended and after > (if n.Coast then NEEDLE_COAST else 0.35) then
			destroySilk(n.Line)
			destroyParts(n.Parts)
			needles[id] = nil
		elseif not n.Ended and workspace:GetServerTimeNow() - n.Start > n.Range / math.max(n.Speed, 0.01) + 2 then
			-- its end event was lost
			n.Ended = true
			n.EndedAt = t
			n.EndAt = head
			fadeParts(n.Parts, 0.25)
		end
	end
end

-- The line lets go: the hook whips back into her hand and the line slackens away.
local function reelRelease(h: Flight, seconds: number)
	local caster = h.Caster
	local line = h.Line
	local hook = h.Parts
	local from = if hook[1].Parent then hook[4].Position else (h.EndAt or h.Origin)
	animate(line, function(t: number): boolean
		local u = math.clamp(t / seconds, 0, 1)
		local hand = handOf(caster, from) or h.Origin
		local tip = from:Lerp(hand, 1 - (1 - u) ^ 1.8) + UP * 0.9 * math.sin(math.pi * u)
		if hook[1].Parent then
			placeHook(hook, tip, from - hand)
			for _, p in hook do
				p.Transparency = u * 0.8
			end
		end
		local d = tip - hand
		local side = sideOf(d)
		local pts = table.create(17)
		for i = 0, 16 do
			local s = i / 16
			pts[i + 1] = hand + d * s + side * 0.54 * (1 - u) * math.sin(math.pi * s) * math.sin(s * 6 + t * 54)
		end
		poseSilk(line, pts, 0, math.max(0.3, 1 - u * 0.7))
		if u >= 1 then
			destroyParts(hook)
		end
		return u < 1
	end, 0.12)
end

local function stepReels()
	local t = now()
	for id, h in hooks do
		local head = headOf(h)
		local hand = handOf(h.Caster, head) or h.Origin
		if h.Parts[1].Parent then
			placeHook(h.Parts, head, h.Direction)
		end
		local d = head - hand
		local side = sideOf(d)
		local age = t - h.Born
		local pts = table.create(17)
		for i = 0, 16 do
			local s = i / 16
			pts[i + 1] = hand + d * s + side * 0.6 * math.max(0.2, 1 - age * 2) * math.sin(math.pi * s) * math.sin(s * 7 - age * 66)
		end
		poseSilk(h.Line, pts, 0.1)
		if workspace:GetServerTimeNow() - h.Start > h.Range / math.max(h.Speed, 0.01) + 2 then
			-- its end event was lost
			hooks[id] = nil
			h.EndAt = head
			reelRelease(h, 0.3)
		end
	end
	for caster, h in reels do
		local casterRoot = rootOf(caster)
		local targetRoot = rootOf(h.Target)
		if not casterRoot or not targetRoot then
			reels[caster] = nil
			reelRelease(h, 0.2)
			continue
		end
		local tip = chestOf(targetRoot, casterRoot.Position)
		local hand = handOf(caster, targetRoot.Position) :: Vector3
		if h.Parts[1].Parent then
			placeHook(h.Parts, tip, targetRoot.Position - casterRoot.Position)
		end
		local age = t - h.HookedAt
		local pts
		local boost = 0
		if h.PulledAt then
			-- the yank: the line snaps taut and buzzes
			local p = t - h.PulledAt
			pts = vibrate(hand, tip, 16, 0.06 * (if math.floor(p * 60) % 2 == 0 then 1 else -1))
			boost = if p < 0.05 then 0.5 else 0.3
		elseif age < 0.2 then
			-- the catch: the slack line straightens
			pts = vibrate(hand, tip, 16, 0, 0, 1.05 * (1 - age / 0.2) ^ 1.5)
		else
			-- holding: tensing, shivering faster and brighter toward the pull
			local prog = math.clamp((age - 0.2) / 0.6, 0, 1)
			local w = 1.6 + 1.4 * prog
			local amp = 0.036 + 0.09 * prog
			pts = vibrate(hand, tip, 16, amp * math.cos(age * FPS * w), amp * 0.6 * math.cos(age * FPS * w * 2.1 + 1))
			boost = 0.24 * prog
		end
		poseSilk(h.Line, pts, boost)
		if age > 2 then
			reels[caster] = nil
			reelRelease(h, 0.2)
		end
	end
end

local function projectileEnded(data): boolean
	local id = data.Id
	local n = needles[id]
	if n then
		n.Ended = true
		n.EndedAt = now()
		n.EndAt = if typeof(data.Position) == "Vector3" then ground(data.Position, Config.Combat.ProjectileHeight) else headOf(n)
		-- a miss (out of range) doesn't stop dead: the needle glides on, slowing, while it and its thread fade
		n.Coast = data.Reason == "Expired" or data.Reason == "Cancelled"
		if n.Coast then
			for _, p in n.Parts do
				if p.Parent then
					tween(p, NEEDLE_COAST, { Transparency = 1 })
					Debris:AddItem(p, NEEDLE_COAST)
				end
			end
			return true
		end
		local root = rootOf(data.Target)
		if data.Reason == "Hit" and root then
			local at = root.Position + UP * 0.4
			ToonFx.Core(at, SCARLET, 1.2, 0.12)
			ToonFx.Sparks(at, CRIMSON, 5, 2.2, 0.25, n.Direction, 40)
			ToonFx.Sparks(at, SILVER, 2, 1.6, 0.2, n.Direction, 25)
		end
		fadeParts(n.Parts, 0.25)
		return true
	end
	local h = hooks[id]
	if h then
		hooks[id] = nil
		h.EndAt = if typeof(data.Position) == "Vector3" then ground(data.Position, Config.Combat.ProjectileHeight) else headOf(h)
		local root = rootOf(data.Target)
		if data.Reason == "Hit" and root and h.Caster ~= nil then
			local old = reels[h.Caster]
			if old then
				reels[h.Caster] = nil
				reelRelease(old, 0.15)
			end
			h.Target = data.Target
			h.HookedAt = now()
			reels[h.Caster] = h
			-- the catch: the barbs bite
			local at = root.Position + UP * 0.4
			ToonFx.Core(at, WHITE, 1.4, 0.12)
			ToonFx.Starburst(ground(root.Position, 0.1), CRIMSON, 1.8, 0.25, 8)
			ToonFx.Sparks(at, SCARLET, 6, 2.4, 0.25, h.Direction, 45)
			flash(data.Target, SCARLET)
		else
			reelRelease(h, 0.3)
		end
		return true
	end
	return false
end

local function reelPulled(data)
	local caster = data.Caster
	if typeof(data.From) ~= "Vector3" then
		return
	end
	local h = reels[caster]
	local from = ground(data.From)
	local to = from + flat(data.Direction) * (data.Distance or 6)
	local duration = math.max(data.Duration or 0.25, 0.05)
	if h then
		h.PulledAt = now()
	end
	-- the yank: a scarlet streak along the drag and fibres flung off the start
	GlowFx.Streak(ground(from, 1.8), ground(to, 1.8), SCARLET, CRIMSON_DARK)
	ToonFx.Sparks(ground(from, 1.8), CRIMSON, 6, 2.5, 0.25, -(to - from), 45)
	local target = data.Target
	task.delay(duration, function()
		-- the landing
		ToonFx.Core(ground(to, 1.6), SCARLET, 1.5, 0.14)
		ToonFx.Puffs(ground(to, 0.4), CRIMSON_DARK, 3, 1.2, 0.9, 0.4)
		ToonFx.Starburst(ground(to, 0.08), CRIMSON, 2, 0.25, 8)
		flash(target, WHITE)
		local held = reels[caster]
		if held then
			reels[caster] = nil
			reelRelease(held, 0.3)
		end
	end)
end

-- ----------------------------------------------------------------------- Labyrinth (R)

type Lab = { OutAt: number }
local labs: { [any]: Lab } = {}

local LAB_HEIGHTS = { 0.55, 1.55, 2.55 }
local LAB_OUT = 1.0 -- the unravel

local function labyrinth(data)
	if typeof(data.Position) ~= "Vector3" then
		return
	end
	local center = ground(data.Position)
	local radius = data.Radius or 8
	local duration = data.Duration or 5
	local count = math.clamp(math.floor(radius * 2.5), 14, 28)
	local spots, posts, knobs, atts = {}, {}, {}, {}
	for i = 1, count do
		local a = (i - 1) / count * math.pi * 2
		local p = center + Vector3.new(math.cos(a), 0, math.sin(a)) * radius
		spots[i] = p
		posts[i] = part({ Name = "AriLabPost", Material = Enum.Material.SmoothPlastic, Color = SILVER, Size = Vector3.new(0.22, 3, 0.22), CFrame = CFrame.new(p - UP * 1.6) })
		knobs[i] = part({ Name = "AriLabKnob", Color = CRIMSON, Shape = Enum.PartType.Ball, Size = Vector3.one * 0.42, CFrame = CFrame.new(p - UP * 0.2) })
		atts[i] = {}
		for h = 1, #LAB_HEIGHTS do
			atts[i][h] = newAttachment(p)
		end
	end
	-- three crimson rings with white-hot cores, and a scarlet cross-weave between them
	local strands: { { Beam: Beam, Width: number, Delay: number, Core: boolean } } = {}
	for i = 1, count do
		local j = i % count + 1
		local delay = 0.15 + 0.45 * (i - 1) / count
		for h = 1, #LAB_HEIGHTS do
			table.insert(strands, { Beam = newBeam(atts[i][h], atts[j][h], CRIMSON, 0, 0.1, 0.25), Width = 0.34, Delay = delay, Core = false })
			table.insert(strands, { Beam = newBeam(atts[i][h], atts[j][h], CORE, 0, 0.05, 1), Width = 0.12, Delay = delay, Core = true })
		end
		table.insert(strands, { Beam = newBeam(atts[i][1], atts[j][3], SCARLET, 0, 0.2, 0.4), Width = 0.18, Delay = delay + 0.05, Core = false })
		table.insert(strands, { Beam = newBeam(atts[i][3], atts[j][1], SCARLET, 0, 0.2, 0.4), Width = 0.18, Delay = delay + 0.05, Core = false })
	end
	local floorDisk = disk(ground(center, 0.03), radius, CRIMSON, 0.9)
	local rim = ToonFx.NewRing(math.clamp(count * 2, 24, 48), CRIMSON, 0.3)
	ToonFx.PlaceRing(rim, ground(center, 0.06), radius, 0.3)
	local lab: Lab = { OutAt = now() + math.max(duration - LAB_OUT, 0.2) }
	labs[data.Id or 0] = lab
	-- the raise
	ToonFx.Shockwave(ground(center, 0.1), CRIMSON, radius * 2, 0.5, 0.6)
	ToonFx.Puffs(ground(center, 0.5), CRIMSON_DARK, 5, radius * 0.4, 1.2, 0.5)
	shake(center, 0.3, 0.3)
	local born = now()
	local outStarted = false
	everyFrame(function()
		local t = now()
		local age = t - born
		local out = math.clamp((t - lab.OutAt) / LAB_OUT, 0, 1)
		if out >= 1 then
			for _, p in posts do
				p:Destroy()
			end
			for _, k in knobs do
				k:Destroy()
			end
			for _, column in atts do
				for _, a in column do
					a:Destroy()
				end
			end
			floorDisk:Destroy()
			destroyParts(rim)
			if labs[data.Id or 0] == lab then
				labs[data.Id or 0] = nil
			end
			return false
		end
		local rise = 1 - (1 - math.clamp(age / 0.35, 0, 1)) ^ 3
		local height = rise * (1 - out * out)
		for i = 1, count do
			local p = spots[i]
			posts[i].CFrame = CFrame.new(p + UP * (-1.6 + 3.1 * height))
			knobs[i].CFrame = CFrame.new(p + UP * (-0.2 + 3.25 * height))
			for h, y in LAB_HEIGHTS do
				-- unravelling, the strands slump as they loosen
				atts[i][h].Position = p + UP * (y * height - out * 0.3 * h)
			end
		end
		if out > 0 and not outStarted then
			outStarted = true
			fadeParts(posts, LAB_OUT)
			fadeParts(knobs, LAB_OUT)
			tween(floorDisk, LAB_OUT, { Transparency = 1 })
			fadeParts(rim, LAB_OUT * 0.8)
		end
		local outT = if out > 0 then NumberSequence.new(0.1 + 0.9 * out) else nil
		for k, s in strands do
			local weave = math.clamp((age - s.Delay) / 0.12, 0, 1)
			local shimmer = if s.Core then 1 + 0.3 * math.sin(t * 14 + k) else 1
			local w = s.Width * weave * shimmer * (1 - out * 0.5)
			s.Beam.Width0, s.Beam.Width1 = w, w
			if outT then
				s.Beam.Transparency = outT
			end
		end
		return true
	end)
end

local function labyrinthEnded(data)
	local lab = labs[data.Id or 0]
	if lab then
		lab.OutAt = math.min(lab.OutAt, now())
	end
end

local function labyrinthCaught(data)
	local target = data.Target
	local root = rootOf(target)
	local at = if typeof(data.Position) == "Vector3" then ground(data.Position) else (if root then ground(root.Position) else nil)
	if not at then
		return
	end
	local dir = if root then flat(at - ground(root.Position)) else Vector3.xAxis
	if data.Inward then
		dir = -dir
	end
	-- the ring line flares where they crossed, and the threads lash round them
	ToonFx.Core(ground(at, 1.5), WHITE, 1.8, 0.15)
	ToonFx.Starburst(ground(at, 0.08), SCARLET, 2.2, 0.3, 10)
	if root then
		ToonFx.Sparks(root.Position + UP * 0.3, CRIMSON, 8, 3, 0.3, dir, 50)
		GlowFx.Impact(root.Position, CRIMSON, 0.7, CRIMSON_DARK)
	end
	flash(target, WHITE)
	shake(at, 0.2, 0.15)
end

-- ----------------------------------------------------------------------- Silk Swing (SPACE)

local swings: { [any]: { Anchor: Vector3, SpindleId: number } } = {}

local function swing(data)
	local caster = data.Caster
	if typeof(data.From) ~= "Vector3" then
		return
	end
	local from = ground(data.From)
	local to = ground(if typeof(data.To) == "Vector3" then data.To else data.From)
	local info = swings[caster]
	local anchor = if info then info.Anchor else to
	local spindle = info ~= nil and info.SpindleId > 0
	local lift = if spindle then THREAD_UP + 1.4 else 0.6
	local startup = data.Startup or 0.08
	local duration = math.max(data.Duration or 0.22, 0.05)
	task.delay(math.max(startup - 1 / FPS, 0), function()
		-- the zip: a crimson streak along the path, fibres flung back off the start
		if (to - from).Magnitude > 0.5 then
			GlowFx.Streak(ground(from, 2.4), ground(to, 2.4), SCARLET, CRIMSON_DARK)
		end
		ToonFx.Sparks(ground(from, 2), SCARLET, 5, 2.5, 0.25, -flat(to - from), 40)
	end)
	if spindle then
		task.delay(startup * 0.5, function()
			-- the line catches on the spindle
			ToonFx.Core(ground(anchor, lift), WHITE, 1.4, 0.12)
			ToonFx.Starburst(ground(anchor, 0.08), SCARLET, 1.8, 0.25, 8)
			ToonFx.Sparks(ground(anchor, lift), CRIMSON, 5, 2, 0.25)
		end)
	end
	-- a crimson trail riding her body for the zip
	local root = rootOf(caster)
	if root then
		local a0 = Instance.new("Attachment")
		a0.Name = "AriSwingTrail"
		a0.Position = Vector3.new(0, 1.2, 0)
		a0.Parent = root
		local a1 = Instance.new("Attachment")
		a1.Name = "AriSwingTrail"
		a1.Position = Vector3.new(0, -0.6, 0)
		a1.Parent = root
		local trail = Instance.new("Trail")
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Color = ColorSequence.new(SCARLET, CRIMSON)
		trail.Transparency = NumberSequence.new(0.25, 1)
		trail.Lifetime = 0.2
		trail.LightEmission = 0.6
		trail.FaceCamera = true
		trail.Parent = a0
		Debris:AddItem(a0, startup + duration + 0.35)
		Debris:AddItem(a1, startup + duration + 0.35)
	end
	local line = newSilk(12, THICK)
	local shot = 0.06
	local finish = startup + duration + 0.25
	animate(line, function(t: number): boolean
		local hand = handOf(caster, anchor)
		if not hand then
			return false
		end
		local tip = ground(anchor, lift)
		if t < shot then
			-- the line shoots out to the anchor
			local u = t / shot
			poseSilk(line, vibrate(hand, hand:Lerp(tip, u), 12, 0.3 * (1 - u)), 0.15)
		elseif t < startup + duration then
			-- taut while she zips (a quick buzz as it catches)
			poseSilk(line, vibrate(hand, tip, 12, if t < shot + 0.07 then 0.06 * math.cos(t * 72) else 0), 0.12)
		else
			-- arrived: it slackens and fades
			local u = math.clamp((t - startup - duration) / 0.25, 0, 1)
			poseSilk(line, vibrate(hand, tip, 12, 0, 0, 0.9 * u), 0, math.max(0.3, 1 - u * 0.7))
		end
		return t < finish
	end, 0.15)
end

-- ----------------------------------------------------------------------- statuses on the real bodies

-- The stitch (the needle's third hit): a crimson helix spun up round the body, then cinched away.
local function stitched(target: Model)
	local root = rootOf(target)
	if not root then
		return
	end
	local N = 12
	local segments = {}
	for i = 1, N do
		segments[i] = part({ Name = "AriStitch", Color = if i % 2 == 0 then SCARLET else CRIMSON, Size = Vector3.new(0.14, 0.14, 0.75) })
	end
	local born = now()
	local LIFE, OUT = 0.55, 0.25
	everyFrame(function()
		local age = now() - born
		if not root.Parent or age >= LIFE + OUT then
			destroyParts(segments)
			return false
		end
		local grow = math.clamp(age / 0.12, 0, 1)
		local out = math.clamp((age - LIFE) / OUT, 0, 1)
		local base = ground(root.Position)
		for i, s in segments do
			local k = (i - 1) / (N - 1)
			local a = k * 2.5 * math.pi * 2 + age * 9
			local r = 1.45 - 0.35 * out
			local p = base + Vector3.new(math.cos(a) * r, 0.5 + k * 3.3 * grow, math.sin(a) * r)
			local tangent = Vector3.new(-math.sin(a), 0.35, math.cos(a))
			s.CFrame = CFrame.lookAt(p, p + tangent)
			s.Transparency = out
		end
		return true
	end)
	flash(target, SCARLET)
	glow(target, "AriadneStitch", CRIMSON, 0.85, SCARLET, 1)
end

-- Her roots: three thread bands cinched round the body, loosening and falling away at the end.
type Bind = { Kill: () -> () }
local binds: { [Model]: Bind } = {}

local function rooted(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local old = binds[target]
	if old then
		old.Kill()
	end
	local HEIGHTS = { 0.9, 2.0, 3.1 }
	local rings = {}
	for h = 1, #HEIGHTS do
		rings[h] = ToonFx.NewRing(14, if h == 2 then SILVER else CRIMSON, 0)
	end
	local strands = {}
	for i = 1, 4 do
		strands[i] = part({ Name = "AriBindStrand", Color = SCARLET, Size = Vector3.new(0.1, 2.4, 0.1) })
	end
	local born = now()
	local OUT = 0.35
	local hold = math.max(duration - OUT, 0.1)
	local killed = false
	local bind: Bind = {
		Kill = function()
			killed = true
		end,
	}
	binds[target] = bind
	local function cleanup()
		for _, ring in rings do
			destroyParts(ring)
		end
		destroyParts(strands)
		if binds[target] == bind then
			binds[target] = nil
		end
	end
	everyFrame(function()
		local age = now() - born
		if killed or not root.Parent or age >= hold + OUT then
			cleanup()
			return false
		end
		local cinch = 1 - (1 - math.clamp(age / 0.15, 0, 1)) ^ 3
		local out = math.clamp((age - hold) / OUT, 0, 1)
		local radius = 2.3 - 1.0 * cinch + 0.7 * out
		local base = ground(root.Position)
		for h, y in HEIGHTS do
			local spin = (if h % 2 == 0 then -1 else 1) * age * 2 + h
			ToonFx.PlaceRing(rings[h], base + UP * (y - out * 0.8), radius, 0.22, spin)
			for _, p in rings[h] do
				p.Transparency = out
			end
		end
		for i, s in strands do
			local a = (i - 1) / 4 * math.pi * 2 + age * 1.5
			local p = base + Vector3.new(math.cos(a) * radius, 2 - out * 0.8, math.sin(a) * radius)
			s.CFrame = CFrame.new(p) * CFrame.Angles(0.35 * math.sin(a), 0, 0.35 * math.cos(a))
			s.Transparency = out
		end
		return true
	end)
	glow(target, "AriadneRoot", CRIMSON, 0.8, SILVER, duration)
end

-- ----------------------------------------------------------------------- events

local function isAriadne(model: any): boolean
	return typeof(model) == "Instance" and usesAriadneKit(model)
end

function AriadneFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if kind == "SpindleThrown" then
		spindleThrown(data)
		return true
	elseif kind == "SpindleRemoved" then
		if data.Id then
			gone[data.Id] = true
		end
		return true -- drawn from the replicated Spindles attribute
	elseif kind == "SpindlePlanted" or kind == "SnapFizzled" then
		return true
	elseif kind == "ThreadCrossed" then
		threadCrossed(data)
		return true
	elseif kind == "Snapped" then
		snapped(data)
		return true
	elseif kind == "ReelHooked" or kind == "ReelBroken" then
		return true
	elseif kind == "ReelPulled" then
		reelPulled(data)
		return true
	elseif kind == "LabyrinthRaised" then
		labyrinth(data)
		return true
	elseif kind == "LabyrinthCaught" then
		labyrinthCaught(data)
		return true
	elseif kind == "LabyrinthEnded" then
		labyrinthEnded(data)
		return true
	elseif kind == "SwingAnchored" then
		if data.Caster ~= nil and typeof(data.Anchor) == "Vector3" then
			swings[data.Caster] = { Anchor = data.Anchor, SpindleId = data.SpindleId or 0 }
		end
		return true
	elseif kind == "Dash" then
		if data.AbilityId == "SilkSwing" then
			swing(data)
			return true
		end
	elseif kind == "ProjectileSpawned" then
		return projectile(data)
	elseif kind == "ProjectileEnded" then
		return projectileEnded(data)
	elseif kind == "MarkStacks" then
		if data.AbilityId == "AriadneNeedle" then
			local target = data.Target
			if rootOf(target) and data.Proc == true then
				stitched(target)
			elseif rootOf(target) and (data.Stacks or 0) > 0 then
				flash(target, SCARLET)
			end
			return true
		end
	elseif kind == "StatusApplied" then
		local target = data.Target
		if data.Status == "Rooted" and isAriadne(data.Source) and typeof(target) == "Instance" and target:IsA("Model") and rootOf(target) then
			rooted(target, data.Duration or 1)
		end
		return false -- the status label still shows
	elseif kind == "Death" then
		local target = data.Target
		if typeof(target) == "Instance" then
			clearGlows(target)
			local bind = binds[target]
			if bind then
				bind.Kill()
			end
		end
		return false
	end
	return false
end

function AriadneFx.Start()
	RunService:BindToRenderStep("AriadneFx", Enum.RenderPriority.Camera.Value + 6, function(dt: number)
		for _, step in { stepSpindles, stepThreads, stepNeedles, stepReels } do
			local ok, err = pcall(step)
			if not ok then
				warn("[AriadneFx]", err)
			end
		end
		for i = #jobs, 1, -1 do
			local ok, keep = pcall(jobs[i], dt)
			if not ok or not keep then
				table.remove(jobs, i)
			end
		end
		-- camera shake (after the camera has placed itself this frame)
		local camera = workspace.CurrentCamera
		if #shakes == 0 or not camera then
			return
		end
		local at = os.clock()
		local amount = 0
		for i = #shakes, 1, -1 do
			local t = (at - shakes[i].Born) / shakes[i].Life
			if t >= 1 then
				table.remove(shakes, i)
			else
				amount = math.max(amount, shakes[i].Strength * (1 - t) ^ 2)
			end
		end
		if amount > 0 then
			local x = math.noise(at * 28, 0.5) * 2
			local y = math.noise(0.5, at * 28) * 2
			camera.CFrame *= CFrame.new(x * amount, y * amount, 0)
		end
	end)
end

return AriadneFx
