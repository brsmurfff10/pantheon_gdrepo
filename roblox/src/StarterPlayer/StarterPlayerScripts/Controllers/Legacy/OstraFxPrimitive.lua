-- Ostra, the Dawnkeeper: her kit rebuilt from Roblox primitives in the house style (the Godot build plays
-- Blender exports, pantheon/scripts/client/fx/champions/ostra_fx.gd; the beats, timings and colours follow it).
-- Dawn light: gold and white-gold for her heals, peach and rose for her burns, rose-pink petals, plum briars.
--   LMB   BeamStarted / BeamTick / BeamEnded: the ray laid from her hand to the target's chest, re-aimed every
--         frame (it turns in place on a retarget), motes flowing down it, a contact bloom on the target and a
--         pop on every tick; the target glows gold (heal) or peach (burn); a taper when it ends
--   RMB   BloomThrown: the seed lobbed on an arc over FlightTime, then the closed bud swelling over Delay (its
--         telegraph ring only for the caster's team); BloomBloomed: petals fling open, a gold wave, each ally
--         healed pops; BloomBurst: a rose burst and briars round every rooted enemy's feet for the root
--   Q     LinkStarted: the thread between two moving bodies (light flowing to the ally) and a sun glyph over
--         the ally; LinkShared: a bead of damage riding the thread back to her and a pop; LinkEnded: it frays
--   E     CastStarted (Daybreak): light gathering at her hand; ConeStrike: the sun breaking across the cone as
--         a wave front (ease-out, reaches the edge 8 frames after the release), rays and a camera shake, each
--         enemy popping as the wave reaches them; StatusApplied Silenced from Ostra: a rose sigil over the head
--   R     SunriseMarked: a sunbeam from her to the ally and a sun rising behind them for the mark;
--         SunriseHeld: the white-gold catch ring; SunriseEnded: the sun sets and, if they live, the payout column
--   SPACE Dash (Sunstep): a ribbon of light along the real dash and a petal flurry riding her; SunstepTouched: a
--         heal pop on each ally passed; Hasted (Sunstep): haste streaks behind the ally while it lasts
-- Not ported: her arm pose (Godot turns the Blender body's shoulder; Roblox bodies are not rigged for it, so the
-- ray leaves from where a raised hand would be).
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).
-- LEGACY: the fallback for Controllers/Champions/OstraFx (the toon-kit port), used only while the Ostra meshes
-- are not imported (ToonEffect.Available("Ostra") is false). Lives outside Controllers/Champions so the
-- EffectsController does not load it as a champion module of its own. (script.Parent.Parent is still Controllers.)

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local OstraFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local TINY = Vector3.one * 0.05
local FPS = 30
local S = 3 -- the Godot kit's units -> studs (its timings below are in kit frames)

-- Where the pieces meet the bodies (studs above the floor / ahead of the body).
local HAND_FORWARD = 1.6
local HAND_UP = 4.0
local CONTACT_BACK = 0.9
local CONTACT_UP = 3.3
local LINK_FROM = Vector2.new(0.78, 3.6) -- forward, up: the thread leaves her chest
local LINK_TO_BACK = 0.84
local GLYPH_UP = 6.4

-- Kit frames (30 fps) from the Godot export's events.
local BEAD_ARRIVE = 9
local WAVE_FRAMES = 8

local GOLD = Color3.new(1, 0.82, 0.45)
local PEACH = Color3.new(1, 0.62, 0.42)
local ROSE = Color3.new(0.93, 0.3, 0.48)
local WHITE_GOLD = Color3.new(1, 0.95, 0.8)
local PINK = Color3.fromRGB(255, 150, 170)
local PINK_LIGHT = Color3.fromRGB(255, 205, 215)
local PLUM = Color3.fromRGB(84, 26, 62)
local PLUM_LIGHT = Color3.fromRGB(140, 52, 96)

-- ----------------------------------------------------------------------- helpers

local function floorY(): number
	return Config.Arena.FloorY
end

local function ground(p: Vector3, lift: number?): Vector3
	return Vector3.new(p.X, floorY() + (lift or 0), p.Z)
end

local function flat(v: Vector3?): Vector3
	if not v then
		return Vector3.new(0, 0, -1)
	end
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.001 then f.Unit else Vector3.new(0, 0, -1)
end

local function isModel(model: any): boolean
	return typeof(model) == "Instance" and model:IsA("Model") and model.Parent ~= nil
end

local function rootOf(model: any): BasePart?
	if not isModel(model) then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function alive(model: any): boolean
	if not rootOf(model) then
		return false
	end
	local health = model:GetAttribute("Health")
	return model:GetAttribute("Dead") ~= true and (typeof(health) ~= "number" or health > 0)
end

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
end

local function part(props: { [string]: any }): Part
	return ToonFx.Part(props)
end

local function tween(instance: Instance, time: number, goals, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

local function fadeOut(p: BasePart, time: number)
	tween(p, time, { Transparency = 1 })
	Debris:AddItem(p, time)
end

local function shrinkAway(p: BasePart, time: number)
	tween(p, time, { Size = TINY, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, time)
end

local function flash(model: any, color: Color3)
	if isModel(model) then
		HighlightController.Flash(model, color)
	end
end

local function glow(model: any, key: string, fill: Color3?, fillTransparency: number?, outline: Color3?)
	if isModel(model) then
		HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
	end
end

local function seesPreview(caster: any): boolean
	local EffectsController = require(Controllers:WaitForChild("EffectsController")) :: any
	return EffectsController.SeesCastPreview(caster)
end

-- A cylinder laid from a to b (a Cylinder part's axis is its X).
local function lay(p: BasePart, a: Vector3, b: Vector3, thick: number)
	local n = (b - a).Magnitude
	if n < 0.01 then
		p.Size = Vector3.new(0.01, thick, thick)
		p.CFrame = CFrame.new(a)
		return
	end
	p.Size = Vector3.new(n, thick, thick)
	p.CFrame = CFrame.lookAt((a + b) / 2, b) * CFrame.Angles(0, math.rad(90), 0)
end

local function cylinder(name: string, color: Color3, transparency: number?): Part
	return part({ Name = name, Shape = Enum.PartType.Cylinder, Color = color, Transparency = transparency or 0, Size = TINY })
end

local function ball(name: string, color: Color3, size: number, at: Vector3?): Part
	return part({ Name = name, Shape = Enum.PartType.Ball, Color = color, Size = Vector3.one * size, CFrame = CFrame.new(at or Vector3.new(0, -500, 0)) })
end

-- A flat disc on the floor.
local function disk(at: Vector3, radius: number, color: Color3, transparency: number): Part
	return part({
		Name = "OstraDisk",
		Shape = Enum.PartType.Cylinder,
		Color = color,
		Transparency = transparency,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
	})
end

local function smooth(u: number): number
	u = math.clamp(u, 0, 1)
	return u * u * (3 - 2 * u)
end

local function arc(from: Vector3, to: Vector3, height: number, u: number): Vector3
	return from:Lerp(to, u) + UP * 4 * height * u * (1 - u)
end

-- ----------------------------------------------------------------------- frame loop + camera shake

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

-- Held status pieces per combatant ("Root", "Silence", "Haste"): each has Stop() and may carry Until.
type Held = { Stop: () -> (), Until: number? }
local statuses: { [Model]: { [string]: Held } } = {}

local function stopStatus(model: Model, key: string)
	local set = statuses[model]
	local held = set and set[key]
	if held then
		set[key] = nil
		held.Stop()
	end
end

local function setStatus(model: Model, key: string, held: Held)
	stopStatus(model, key)
	statuses[model] = statuses[model] or {}
	statuses[model][key] = held
end

-- ----------------------------------------------------------------------- LMB Ray of Dawn

local function handPoint(root: BasePart, toward: Vector3): Vector3
	return ground(root.Position) + flat(toward - root.Position) * HAND_FORWARD + UP * HAND_UP
end

local function contactPoint(target: BasePart, from: Vector3): Vector3
	return ground(target.Position) - flat(target.Position - from) * CONTACT_BACK + UP * CONTACT_UP
end

local function modeColors(mode: string): (Color3, Color3)
	if mode == "Heal" then
		return GOLD, WHITE_GOLD
	end
	return PEACH, Color3.new(1, 0.86, 0.72)
end

type Contact = { Ball: Part, Petals: { Part }, Born: number }
type Ray = {
	Outer: Part,
	Core: Part,
	Motes: { Part },
	Light: PointLight,
	Contact: Contact?,
	Target: Model?,
	Mode: string,
	Seen: number,
	LastEnd: Vector3?,
	Born: number,
}
local rays: { [Model]: Ray } = {}

local function newContact(mode: string): Contact
	local outer, core = modeColors(mode)
	local petals = {}
	for i = 1, 6 do
		petals[i] = part({ Name = "OstraRayPetal", Color = if i % 2 == 0 then outer else (if mode == "Heal" then PINK_LIGHT else ROSE), Size = TINY })
	end
	return { Ball = ball("OstraRayContact", core, 0.1), Petals = petals, Born = os.clock() }
end

local function endContact(ray: Ray)
	local contact = ray.Contact
	ray.Contact = nil
	if contact then
		shrinkAway(contact.Ball, 0.15)
		for _, p in contact.Petals do
			shrinkAway(p, 0.15)
		end
	end
	if ray.Target then
		glow(ray.Target, "OstraRay", nil)
	end
	ray.Target = nil
end

local function rayGlow(target: Model, mode: string)
	if mode == "Heal" then
		glow(target, "OstraRay", GOLD, 0.82, WHITE_GOLD)
	else
		glow(target, "OstraRay", PEACH, 0.8, ROSE)
	end
end

local function paintRay(ray: Ray, mode: string)
	local outer, core = modeColors(mode)
	ray.Outer.Color = outer
	ray.Core.Color = core
	ray.Light.Color = outer
	for _, mote in ray.Motes do
		mote.Color = core
	end
end

local function beamStarted(data)
	local caster, target = data.Caster, data.Target
	local root, targetRoot = rootOf(caster), rootOf(target)
	if not root or not targetRoot then
		return
	end
	local mode = if data.Mode == "Burn" then "Burn" else "Heal"
	local ray = rays[caster]
	if not ray or not ray.Outer.Parent then
		local core = cylinder("OstraRayCore", WHITE_GOLD, 0)
		local light = Instance.new("PointLight")
		light.Range = 9
		light.Brightness = 1.6
		light.Parent = core
		local motes = {}
		for i = 1, 3 do
			motes[i] = ball("OstraRayMote", WHITE_GOLD, 0.45)
		end
		local fresh: Ray = {
			Outer = cylinder("OstraRay", GOLD, 0.35),
			Core = core,
			Motes = motes,
			Light = light,
			Contact = nil,
			Target = nil,
			Mode = mode,
			Seen = os.clock(),
			LastEnd = nil,
			Born = os.clock(),
		}
		ray = fresh
		rays[caster] = fresh
		-- the ray leaves her hand with a little flare
		ToonFx.Core(handPoint(root, targetRoot.Position), WHITE_GOLD, 1.4, 0.18)
	elseif ray.Target ~= target or ray.Mode ~= mode then
		endContact(ray)
	end
	local live = ray :: Ray
	live.Seen = os.clock()
	if live.Target ~= target or live.Mode ~= mode or not live.Contact then
		if live.Contact then
			endContact(live)
		end
		live.Contact = newContact(mode)
	end
	live.Target = target
	live.Mode = mode
	paintRay(live, mode)
	rayGlow(target, mode)
end

local function destroyRay(ray: Ray)
	ray.Outer:Destroy()
	ray.Core:Destroy()
	for _, mote in ray.Motes do
		mote:Destroy()
	end
end

local function beamEnded(caster: any, reason: string?)
	local ray = caster and rays[caster]
	if not ray then
		return
	end
	endContact(ray)
	if reason == "Retarget" then
		return -- BeamStarted follows at once and turns the same ray
	end
	rays[caster] = nil
	-- the taper: the ray thins away on its last segment, riding the caster's hand
	local last = ray.LastEnd
	local born = os.clock()
	local TAPER = 0.22
	ray.Light.Enabled = false
	for _, mote in ray.Motes do
		mote:Destroy()
	end
	table.clear(ray.Motes)
	everyFrame(function()
		local t = (os.clock() - born) / TAPER
		local root = rootOf(caster)
		if t >= 1 or not ray.Outer.Parent or not root or not last then
			destroyRay(ray)
			return false
		end
		local from = handPoint(root, last)
		-- the tail end catches up to the head, thinning as it goes
		local a = from:Lerp(last, t * t)
		lay(ray.Outer, a, last, 0.7 * (1 - t))
		lay(ray.Core, a, last, 0.28 * (1 - t))
		ray.Outer.Transparency = 0.35 + 0.6 * t
		return true
	end)
end

local function beamTick(data)
	local caster, target = data.Caster, data.Target
	local targetRoot = rootOf(target)
	if not targetRoot then
		return
	end
	local ray = caster and rays[caster]
	if ray then
		ray.Seen = os.clock()
	end
	local root = rootOf(caster)
	local from = if root then root.Position else targetRoot.Position + Vector3.xAxis
	local at = contactPoint(targetRoot, from)
	if data.Mode == "Burn" then
		ToonFx.Core(at, PEACH, 1.3, 0.18)
		ToonFx.Sparks(at, ROSE, 3, 1.8, 0.22, flat(targetRoot.Position - from), 45)
	else
		ToonFx.Core(at, GOLD, 1.2, 0.2)
		ToonFx.Sparks(ground(targetRoot.Position, 1), WHITE_GOLD, 3, 2.2, 0.35, UP, 30)
	end
end

-- Every frame: the ray laid from her hand to the target's contact point, the contact bloom turned to her.
local function stepRays()
	if next(rays) == nil then
		return
	end
	local clock = os.clock()
	for caster, ray in rays do
		local root = rootOf(caster)
		local targetRoot = rootOf(ray.Target)
		if not alive(caster) or not ray.Outer.Parent or clock - ray.Seen > 1.2 or (ray.Target ~= nil and not alive(ray.Target)) then
			beamEnded(caster, "Lost")
			continue
		end
		if not root or not targetRoot then
			continue -- retargeting: the ray holds its last segment for the moment between
		end
		local stop = contactPoint(targetRoot, root.Position)
		local start = handPoint(root, targetRoot.Position)
		ray.LastEnd = stop
		local age = clock - ray.Born
		-- it reaches out over its first few frames, then breathes
		local reach = math.clamp(age / 0.08, 0, 1)
		local tip = start:Lerp(stop, reach)
		local pulse = 1 + 0.14 * math.sin(age * 22)
		lay(ray.Outer, start, tip, 0.7 * pulse)
		lay(ray.Core, start, tip, 0.28 * (2 - pulse))
		-- motes of light flowing down the ray (toward the target either way: she pours into them)
		for i, mote in ray.Motes do
			local u = (age * 2.6 + (i - 1) / #ray.Motes) % 1
			mote.CFrame = CFrame.new(start:Lerp(tip, u * reach))
			mote.Size = Vector3.one * (0.45 + 0.2 * math.sin(u * math.pi))
		end
		local contact = ray.Contact
		if contact then
			local grow = math.clamp((clock - contact.Born) / 0.12, 0.1, 1)
			contact.Ball.CFrame = CFrame.new(stop)
			contact.Ball.Size = Vector3.one * (1.1 + 0.25 * math.sin(age * 18)) * grow
			local toward = flat(root.Position - targetRoot.Position)
			local base = CFrame.lookAt(stop, stop + toward)
			for i, petal in contact.Petals do
				local a = age * 3 + (i - 1) / #contact.Petals * math.pi * 2
				-- a ring of petals opened toward her, round the point the ray lands on
				petal.CFrame = base * CFrame.Angles(0, 0, a) * CFrame.new(0, 0.75 * grow, 0) * CFrame.Angles(math.rad(-35), 0, 0)
				petal.Size = Vector3.new(0.38, 0.9, 0.12) * grow
			end
		end
	end
end

-- ----------------------------------------------------------------------- RMB Morning Bloom

type BudFx = { Parts: { BasePart }, Petals: { Part }, Centre: Vector3, Radius: number, Telegraph: { BasePart }, Fill: Part?, Stop: boolean }
local buds: { [any]: BudFx } = {}

-- A petal of the bud, `tilt` radians from upright (positive closes it inward, negative opens it out).
local function petalFrame(centre: Vector3, angle: number, radius: number, tilt: number, height: number): CFrame
	return CFrame.new(centre) * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -radius) * CFrame.Angles(tilt, 0, 0) * CFrame.new(0, height / 2, 0)
end

local PETALS = 6

local function bloomThrown(data)
	local id = data.Id
	local to = ground(data.Position)
	local start: Vector3 = data.From or to
	local d = flat(to - start)
	local from = ground(start) + d * 1.4 + UP * 4.5
	local flight = math.max(data.FlightTime or 0.5, 0.05)
	local delay = math.max(data.Delay or 1.2, 0.05)
	local radius = data.Radius or 5
	local caster = data.Caster
	-- the seed: a pink-gold bud on an arc, trailing light
	local seed = ball("OstraSeed", PINK, 0.7, from)
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.3, 0)
	a0.Parent = seed
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.3, 0)
	a1.Parent = seed
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(GOLD, PINK)
	trail.Transparency = NumberSequence.new(0.2, 1)
	trail.Lifetime = 0.2
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Parent = seed
	local height = 3.9 + (to - from).Magnitude * 0.04
	local born = os.clock()
	everyFrame(function()
		if not seed.Parent then
			return false
		end
		local u = math.clamp((os.clock() - born) / flight, 0, 1)
		seed.CFrame = CFrame.new(arc(from, to, height, u)) * CFrame.Angles(u * 9, u * 5, 0)
		if u >= 1 then
			trail.Enabled = false
			shrinkAway(seed, 0.12)
			return false
		end
		return true
	end)
	local entry: BudFx = { Parts = {}, Petals = {}, Centre = to, Radius = radius, Telegraph = {}, Fill = nil, Stop = false }
	buds[id] = entry
	task.delay(flight, function()
		if buds[id] ~= entry or entry.Stop then
			return -- it already burst or bloomed
		end
		ToonFx.Puffs(ground(to, 0.4), PINK_LIGHT, 3, 0.8, 0.8, 0.35)
		-- the closed bud: rose petals folded round a gold heart, swelling as it readies
		local heart = ball("OstraBudHeart", GOLD, 0.6, ground(to, 0.7))
		table.insert(entry.Parts, heart)
		for i = 1, PETALS do
			local petal = part({
				Name = "OstraBudPetal",
				Material = Enum.Material.SmoothPlastic,
				Color = if i % 2 == 0 then PINK else ROSE,
				Size = Vector3.new(0.55, 1.3, 0.16),
				CFrame = petalFrame(ground(to, 0.15), (i - 1) / PETALS * math.pi * 2, 0.3, 0.38, 1.3),
			})
			table.insert(entry.Petals, petal)
			table.insert(entry.Parts, petal)
		end
		local stem = disk(ground(to, 0.06), 0.9, PLUM, 0.3)
		table.insert(entry.Parts, stem)
		-- its telegraph (the bloom's reach, filling over the delay): the caster's team only
		if seesPreview(caster) then
			local ring = ToonFx.NewRing(math.clamp(math.floor(radius * 4), 16, 36), GOLD, 0.35)
			ToonFx.PlaceRing(ring, ground(to, 0.07), radius, 0.25)
			for _, segment in ring do
				table.insert(entry.Telegraph, segment)
			end
			local fill = disk(ground(to, 0.05), 0.05, GOLD, 0.75)
			tween(fill, delay, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Linear)
			entry.Fill = fill
			table.insert(entry.Telegraph, fill)
		end
		local landed = os.clock()
		everyFrame(function()
			if entry.Stop or not heart.Parent then
				return false
			end
			local u = math.clamp((os.clock() - landed) / delay, 0, 1)
			local swell = 0.65 + 0.35 * u + 0.05 * math.sin(os.clock() * 14)
			heart.Size = Vector3.one * 0.6 * swell
			for i, petal in entry.Petals do
				petal.Size = Vector3.new(0.55, 1.3, 0.16) * swell
				petal.CFrame = petalFrame(ground(to, 0.15), (i - 1) / PETALS * math.pi * 2 + u * 0.6, 0.3 * swell, 0.38 - 0.12 * u, 1.3 * swell)
			end
			return true
		end)
		task.delay(delay + 1.5, function() -- in case the bloom is lost
			if buds[id] == entry then
				buds[id] = nil
				entry.Stop = true
				for _, p in entry.Parts do
					shrinkAway(p, 0.2)
				end
				for _, p in entry.Telegraph do
					fadeOut(p, 0.2)
				end
			end
		end)
	end)
end

-- Takes the bud off the ground; with `open`, its petals fling open as the bloom.
local function takeBud(id: any, open: boolean)
	local entry = buds[id]
	buds[id] = nil
	if not entry then
		return
	end
	entry.Stop = true
	for _, p in entry.Telegraph do
		fadeOut(p, 0.15)
	end
	for _, p in entry.Parts do
		if not table.find(entry.Petals, p :: any) then
			shrinkAway(p, 0.15)
		end
	end
	for i, petal in entry.Petals do
		if open then
			local reach = entry.Radius * 0.35
			tween(petal, 0.16, {
				CFrame = petalFrame(ground(entry.Centre, 0.15), (i - 1) / PETALS * math.pi * 2, reach, -1.25, 2.2),
				Size = Vector3.new(1.1, 2.2, 0.16),
			}, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			task.delay(0.3, function()
				if petal.Parent then
					shrinkAway(petal, 0.4)
				end
			end)
		else
			shrinkAway(petal, 0.2)
		end
	end
end

local function bloomBloomed(data)
	local fizzled = data.Fizzled == true
	takeBud(data.Id, not fizzled)
	if fizzled then
		if data.Position then
			ToonFx.Puffs(ground(data.Position, 0.4), PINK_LIGHT, 3, 0.8, 0.8, 0.4)
		end
		return
	end
	local at = ground(data.Position)
	local radius = data.Radius or 5
	ToonFx.Core(ground(at, 0.8), WHITE_GOLD, 2.4, 0.25)
	ToonFx.Shockwave(ground(at, 0.1), GOLD, radius * 2, 0.5, 0.6)
	task.delay(0.06, ToonFx.Shockwave, ground(at, 0.12), PINK, radius * 1.5, 0.45, 0.4)
	ToonFx.Starburst(ground(at, 0.1), GOLD, radius * 0.8, 0.35, 10)
	ToonFx.Puffs(ground(at, 0.6), PINK_LIGHT, 6, radius * 0.6, 0.9, 0.6)
	GlowFx.Poof(ground(at, 0.8), GOLD, 1.2, PINK_LIGHT)
	for _, ally in data.Targets or {} do
		local root = rootOf(ally)
		if root then
			ToonFx.Core(root.Position + UP * 0.4, GOLD, 1.8, 0.25)
			ToonFx.Sparks(ground(root.Position, 0.8), WHITE_GOLD, 5, 2.8, 0.45, UP, 30)
			flash(ally, GOLD)
		end
	end
end

-- Briars round a rooted enemy's feet: plum thorns with rose tips climbing out of the floor, a vine ring.
local function briars(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local feet = ground(root.Position)
	local pieces: { BasePart } = {}
	local COUNT = 7
	for i = 1, COUNT do
		local a = (i - 1) / COUNT * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local outward = Vector3.new(math.cos(a), 0, math.sin(a))
		local point = feet + outward * 0.95
		local h = rng:NextNumber(1.1, 1.7)
		local final = CFrame.lookAt(point, point + outward) * CFrame.Angles(math.rad(-25), 0, 0) * CFrame.new(0, h / 2, 0)
		local thorn = part({
			Name = "OstraBriar",
			Material = Enum.Material.SmoothPlastic,
			Color = if i % 2 == 0 then PLUM_LIGHT else PLUM,
			Size = Vector3.new(0.26, h, 0.26),
			CFrame = final - UP * h,
		})
		tween(thorn, 0.16, { CFrame = final }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		local tip = part({ Name = "OstraBriarTip", Color = ROSE, Size = Vector3.new(0.3, 0.3, 0.3), CFrame = (final * CFrame.new(0, h / 2, 0)) - UP * h })
		tween(tip, 0.16, { CFrame = final * CFrame.new(0, h / 2, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)) }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		table.insert(pieces, thorn)
		table.insert(pieces, tip)
	end
	local ring = ToonFx.NewRing(10, PLUM_LIGHT)
	ToonFx.PlaceRing(ring, ground(feet, 0.12), 1, 0.3)
	for _, segment in ring do
		table.insert(pieces, segment)
	end
	ToonFx.Puffs(ground(feet, 0.4), PLUM_LIGHT, 3, 1, 1, 0.4)
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		for _, p in pieces do
			if p.Parent then
				tween(p, 0.3, { CFrame = p.CFrame - UP * 1.4, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				Debris:AddItem(p, 0.32)
			end
		end
	end
	local held: Held = { Stop = stop }
	setStatus(target, "Root", held)
	-- they sink back as the root runs out
	task.delay(math.max(duration - 0.3, 0.1), function()
		local set = statuses[target]
		if set and set.Root == held then
			set.Root = nil
		end
		stop()
	end)
end

local function bloomBurst(data)
	takeBud(data.Id, true)
	local at = ground(data.Position)
	ToonFx.Starburst(ground(at, 0.12), ROSE, 4.5, 0.35, 12)
	ToonFx.Shockwave(ground(at, 0.14), ROSE, 7, 0.4, 0.5)
	ToonFx.Sparks(ground(at, 0.8), PINK, 6, 3, 0.35)
	local duration = data.RootDuration or 1.5
	for _, target in data.Targets or {} do
		local root = rootOf(target)
		if root then
			briars(target, duration)
			ToonFx.Core(root.Position, ROSE, 1.6, 0.2)
			flash(target, ROSE)
		end
	end
end

-- ----------------------------------------------------------------------- Q Dawnlink

type LinkFx = { Caster: Model, Target: Model, Outer: Part, Core: Part, Motes: { Part }, Glyph: { BasePart }, Born: number, Stop: () -> () }
local links: { [Model]: LinkFx } = {}

local function linkEnds(casterRoot: BasePart, allyRoot: BasePart): (Vector3, Vector3)
	local d = flat(allyRoot.Position - casterRoot.Position)
	local a = ground(casterRoot.Position) + d * LINK_FROM.X + UP * LINK_FROM.Y
	local b = ground(allyRoot.Position) - d * LINK_TO_BACK + UP * CONTACT_UP
	return a, b
end

local function linkEnded(caster: any)
	local entry = caster and links[caster]
	if entry then
		links[caster] = nil
		entry.Stop()
	end
end

local function linkStarted(data)
	local caster, ally = data.Caster, data.Target
	if not rootOf(caster) or not rootOf(ally) then
		return
	end
	linkEnded(caster)
	local outer = cylinder("OstraLink", GOLD, 0.45)
	local core = cylinder("OstraLinkCore", WHITE_GOLD, 0)
	local motes = {}
	for i = 1, 2 do
		motes[i] = ball("OstraLinkMote", WHITE_GOLD, 0.4)
	end
	-- the sun glyph over the ally: a ring with rays, turning
	local glyph: { BasePart } = {}
	local glyphRing = ToonFx.NewRing(12, GOLD)
	for _, segment in glyphRing do
		table.insert(glyph, segment)
	end
	local glyphCore = ball("OstraGlyphCore", WHITE_GOLD, 0.1)
	table.insert(glyph, glyphCore)
	local glyphRays = {}
	for i = 1, 8 do
		glyphRays[i] = part({ Name = "OstraGlyphRay", Color = if i % 2 == 0 then GOLD else PEACH, Size = TINY })
		table.insert(glyph, glyphRays[i])
	end
	local born = os.clock()
	local stopped = false
	local stoppedAt = 0
	local entry: LinkFx
	local function stop()
		if stopped then
			return
		end
		stopped = true
		stoppedAt = os.clock()
	end
	entry = { Caster = caster, Target = ally, Outer = outer, Core = core, Motes = motes, Glyph = glyph, Born = born, Stop = stop }
	links[caster] = entry
	local function destroyAll()
		outer:Destroy()
		core:Destroy()
		for _, m in motes do
			m:Destroy()
		end
		for _, g in glyph do
			g:Destroy()
		end
	end
	ToonFx.Core(ground((rootOf(ally) :: BasePart).Position, GLYPH_UP), GOLD, 1.8, 0.2)
	everyFrame(function()
		local casterRoot, allyRoot = rootOf(caster), rootOf(ally)
		local clock = os.clock()
		-- fraying: it thins away over 0.2s once ended (or if a body is gone)
		local fade = if stopped then math.clamp((clock - stoppedAt) / 0.2, 0, 1) else 0
		if fade >= 1 or not casterRoot or not allyRoot or not outer.Parent then
			destroyAll()
			if links[caster] == entry then
				links[caster] = nil
			end
			return false
		end
		local a, b = linkEnds(casterRoot, allyRoot)
		local age = clock - born
		local reach = math.clamp(age / 0.15, 0, 1)
		local tip = a:Lerp(b, reach)
		local keep = 1 - fade
		local pulse = 1 + 0.12 * math.sin(age * 9)
		lay(outer, a, tip, 0.42 * pulse * keep)
		lay(core, a, tip, 0.14 * keep)
		for i, mote in motes do
			local u = (age * 0.9 + (i - 1) / #motes) % 1
			mote.CFrame = CFrame.new(a:Lerp(tip, u))
			mote.Size = Vector3.one * 0.4 * keep
		end
		-- the glyph
		local grow = math.clamp(age / 0.15, 0.05, 1) * keep
		local centre = ground(allyRoot.Position, GLYPH_UP)
		local spin = age * 1.6
		ToonFx.PlaceRing(glyphRing, centre, 0.8 * grow, 0.18 * grow, spin)
		glyphCore.CFrame = CFrame.new(centre)
		glyphCore.Size = Vector3.one * 0.7 * grow * pulse
		for i, ray in glyphRays do
			local angle = -spin + (i - 1) / #glyphRays * math.pi * 2
			local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
			local len = (if i % 2 == 0 then 0.9 else 0.6) * grow
			local mid = centre + out * (1.0 * grow + len / 2)
			ray.CFrame = CFrame.lookAt(mid, mid + out)
			ray.Size = Vector3.new(0.18 * grow, 0.1, len)
		end
		return true
	end)
	task.delay((data.Duration or 5) + 0.6, function() -- in case the end is lost
		if links[caster] == entry then
			linkEnded(caster)
		end
	end)
end

local function linkShared(data)
	local caster, ally = data.Caster, data.Target
	if not rootOf(caster) or not rootOf(ally) then
		return
	end
	-- a bead of the blow rides the thread from the ally back to her
	local bead = ball("OstraLinkBead", ROSE, 0.65)
	local travel = (BEAD_ARRIVE - 1) / FPS
	local born = os.clock()
	everyFrame(function()
		local casterRoot, allyRoot = rootOf(caster), rootOf(ally)
		local u = (os.clock() - born) / travel
		if not casterRoot or not allyRoot or not bead.Parent then
			if bead.Parent then
				bead:Destroy()
			end
			return false
		end
		local a, b = linkEnds(casterRoot, allyRoot)
		bead.CFrame = CFrame.new(b:Lerp(a, smooth(u)))
		if u >= 1 then
			bead:Destroy()
			local at = casterRoot.Position + UP * 0.5
			ToonFx.Core(at, PEACH, 1.6, 0.2)
			ToonFx.Sparks(at, ROSE, 4, 2, 0.25, flat(allyRoot.Position - casterRoot.Position), 50)
			return false
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- E Daybreak

local casts: { [Model]: () -> () } = {}

local function endCast(caster: any)
	local stop = caster and casts[caster]
	if stop then
		casts[caster] = nil
		stop()
	end
end

local function daybreakCast(data)
	local caster = data.Caster
	local root = rootOf(caster)
	if not root then
		return
	end
	endCast(caster)
	local duration = math.max(data.Duration or 0.3, 0.05)
	local dir = flat(data.Direction or root.CFrame.LookVector)
	local function handAt(): Vector3
		local r = rootOf(caster)
		local facing = if r then facingOf(r) else dir
		return ground((if r then r else root).Position) + facing * HAND_FORWARD + UP * (HAND_UP - 0.4)
	end
	local gather = GlowFx.NewGather(GOLD, handAt())
	local sun = ball("OstraDaybreakSun", WHITE_GOLD, 0.2, handAt())
	local born = os.clock()
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		GlowFx.Stop(gather, 0.4)
		shrinkAway(sun, 0.12)
	end
	casts[caster] = stop
	everyFrame(function()
		if stopped then
			return false
		end
		local progress = math.clamp((os.clock() - born) / duration, 0, 1)
		local at = handAt()
		GlowFx.UpdateGather(gather, at, progress)
		sun.CFrame = CFrame.new(at)
		sun.Size = Vector3.one * (0.3 + 1.1 * progress)
		return true
	end)
	task.delay(duration + 0.6, function()
		if casts[caster] == stop then
			casts[caster] = nil
			stop()
		end
	end)
end

-- Seconds after the release until the wave reaches `distance` studs of a `range`-stud cone (ostra_fx.gd).
local function waveDelay(distance: number, range: number): number
	local e = math.clamp((distance - 0.25 * S - 0.45 * S) / math.max(range * 1.08 - 0.45 * S, 0.1), 0, 1)
	return (1 - (1 - e) ^ (1 / 2.4)) * WAVE_FRAMES / FPS
end

local function daybreak(data)
	local caster = data.Caster
	endCast(caster)
	local origin = ground(data.Origin or Vector3.zero)
	local d = flat(data.Direction)
	local range = data.Range or 12
	local angle = math.rad(data.Angle or 70)
	-- the sun breaks at her hand
	ToonFx.Core(origin + d * 1.5 + UP * 2.6, WHITE_GOLD, 3, 0.25)
	GlowFx.Slash(ground(origin, 1.2), d, range, data.Angle or 70, GOLD, PINK_LIGHT)
	shake(origin, 0.35, 0.22)
	-- the wave front: a fan of light segments racing out to the cone's edge (ease out, power 2.4), a paler
	-- second front just behind it
	local SEGMENTS = 14
	local fronts = {}
	for f = 1, 2 do
		local segments = {}
		for i = 1, SEGMENTS do
			local edge = math.abs((i - 1) / (SEGMENTS - 1) - 0.5) * 2 -- 0 centre .. 1 edge
			segments[i] = part({
				Name = "OstraDaybreakWave",
				Color = if f == 2 then WHITE_GOLD elseif edge > 0.6 then PEACH else GOLD,
				Transparency = if f == 2 then 0.3 else 0,
				Size = TINY,
			})
		end
		fronts[f] = segments
	end
	-- sun rays: long spikes thrown along the cone
	local RAYS = 5
	for i = 1, RAYS do
		local theta = -angle / 2 + (i - 1) / (RAYS - 1) * angle + rng:NextNumber(-0.06, 0.06)
		local out = CFrame.Angles(0, theta, 0):VectorToWorldSpace(d)
		local start = origin + UP * 1.2 + out * 1.4
		local len = range * (if i % 2 == 1 then 0.95 else 0.7)
		local spike = part({
			Name = "OstraDaybreakRay",
			Color = if i % 2 == 1 then WHITE_GOLD else GOLD,
			Size = Vector3.new(0.35, 0.12, 0.2),
			CFrame = CFrame.lookAt(start, start + out),
		})
		local mid = start + out * len / 2
		tween(spike, WAVE_FRAMES / FPS, { CFrame = CFrame.lookAt(mid, mid + out), Size = Vector3.new(0.35, 0.12, len) }, Enum.EasingStyle.Quart)
		task.delay(WAVE_FRAMES / FPS, function()
			if spike.Parent then
				tween(spike, 0.25, { Size = Vector3.new(0.05, 0.12, len), Transparency = 1 })
				Debris:AddItem(spike, 0.26)
			end
		end)
	end
	local born = os.clock()
	local travel = WAVE_FRAMES / FPS
	local inner = 0.45 * S
	local outerReach = range * 1.08
	everyFrame(function()
		local age = os.clock() - born
		local t = math.clamp(age / travel, 0, 1)
		local fade = math.clamp((age - travel) / 0.25, 0, 1)
		for f, segments in fronts do
			local lag = if f == 2 then 0.82 else 1
			local e = 1 - (1 - t) ^ 2.4
			local r = (inner + (outerReach - inner) * e) * lag
			local step = angle / (SEGMENTS - 1)
			for i, seg in segments do
				local theta = -angle / 2 + (i - 1) * step
				local out = CFrame.Angles(0, theta, 0):VectorToWorldSpace(d)
				local at = origin + UP * 1.2 + out * r
				local tangent = UP:Cross(out)
				seg.CFrame = CFrame.lookAt(at, at + tangent)
				seg.Size = Vector3.new(math.max(1.1 * (1 - 0.6 * t) * (1 - fade), 0.05), 0.3, math.max(r * step * 1.15, 0.1))
				seg.Transparency = (if f == 2 then 0.3 else 0) + 0.7 * fade
			end
		end
		if fade >= 1 then
			for _, segments in fronts do
				for _, seg in segments do
					seg:Destroy()
				end
			end
			return false
		end
		return true
	end)
	for _, target in data.Hits or {} do
		local targetRoot = rootOf(target)
		if targetRoot then
			local off = Vector3.new(targetRoot.Position.X - origin.X, 0, targetRoot.Position.Z - origin.Z)
			task.delay(waveDelay(off.Magnitude, range), function()
				local r = rootOf(target)
				if r then
					ToonFx.Core(r.Position + UP * 0.4, GOLD, 2, 0.22)
					ToonFx.Sparks(r.Position, WHITE_GOLD, 5, 2.6, 0.3, flat(off), 40)
					flash(target, GOLD)
				end
			end)
		end
	end
end

-- The silence sigil: a rose ring struck through, turning over the head while the silence lasts.
local function silenced(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local set = statuses[target]
	local current = set and set.Silence
	local OUT = 0.33
	if current and current.Until then
		current.Until = math.max(current.Until, os.clock() + duration - OUT)
	else
		local ring = ToonFx.NewRing(12, ROSE)
		local bar = part({ Name = "OstraSigilBar", Color = WHITE_GOLD, Size = TINY })
		local dot = ball("OstraSigilDot", ROSE, 0.1)
		local born = os.clock()
		local done = false
		local held: Held
		local function stop()
			if done then
				return
			end
			done = true
			for _, p in ring do
				shrinkAway(p, 0.2)
			end
			shrinkAway(bar, 0.2)
			shrinkAway(dot, 0.2)
		end
		held = { Stop = stop, Until = os.clock() + duration - OUT }
		setStatus(target, "Silence", held)
		everyFrame(function()
			if done then
				return false
			end
			local r = rootOf(target)
			if not r or os.clock() >= (held.Until or 0) then
				local s = statuses[target]
				if s and s.Silence == held then
					s.Silence = nil
				end
				stop()
				return false
			end
			local age = os.clock() - born
			local grow = math.clamp(age / 0.12, 0.1, 1)
			local centre = ground(r.Position, GLYPH_UP - 0.4)
			ToonFx.PlaceRing(ring, centre, 0.75 * grow, 0.2, age * 2)
			local across = CFrame.Angles(0, math.rad(45) + age * 2, 0):VectorToWorldSpace(Vector3.zAxis)
			bar.CFrame = CFrame.lookAt(centre, centre + across)
			bar.Size = Vector3.new(0.2, 0.12, 1.7 * grow)
			dot.CFrame = CFrame.new(centre + UP * 0.05)
			dot.Size = Vector3.one * 0.35 * grow
			return true
		end)
	end
	glow(target, "OstraSilence", ROSE, 0.8, ROSE)
	task.delay(duration, function()
		-- cleared unless a later silence still holds it (that one's own delay clears it)
		local s = statuses[target]
		local live = s and s.Silence
		if not (live and live.Until and live.Until + OUT > os.clock() + 0.05) then
			glow(target, "OstraSilence", nil)
		end
	end)
end

-- ----------------------------------------------------------------------- R Second Sunrise

type Mark = { Stop: (setting: boolean) -> (), Flare: () -> () }
local marks: { [Model]: Mark } = {}

-- The sun behind the ally: a disc turned to the camera, set just behind the body from where we look.
local function sunFrame(root: BasePart, rise: number): CFrame
	local camera = workspace.CurrentCamera
	local base = root.Position + UP * (0.6 + 1.6 * rise)
	if not camera then
		return CFrame.new(base) * CFrame.Angles(0, 0, math.rad(90))
	end
	local eye = camera.CFrame.Position
	-- (the camera looks down from high up: "behind" is the planar part of the view direction, up-screen)
	local away = Vector3.new(base.X - eye.X, 0, base.Z - eye.Z)
	away = if away.Magnitude > 0.01 then away.Unit else Vector3.new(0, 0, -1)
	local at = base + away * 1.4
	return CFrame.lookAt(at, eye) * CFrame.Angles(0, math.rad(90), 0)
end

local function sunriseEnded(target: any)
	local mark = target and marks[target]
	if mark then
		marks[target] = nil
		mark.Stop(true)
	end
	if isModel(target) then
		glow(target, "OstraSunrise", nil)
	end
end

local function sunriseMarked(data)
	local caster, target = data.Caster, data.Target
	local root = rootOf(target)
	if not root then
		return
	end
	local old = marks[target]
	if old then
		marks[target] = nil
		old.Stop(false)
	end
	-- the sunbeam from her to the ally, fading as it lands
	if rootOf(caster) and caster ~= target then
		local outer = cylinder("OstraSunbeam", GOLD, 0.3)
		local core = cylinder("OstraSunbeamCore", WHITE_GOLD, 0)
		local born = os.clock()
		everyFrame(function()
			local a, b = rootOf(caster), rootOf(target)
			local t = (os.clock() - born) / 0.45
			if t >= 1 or not a or not b then
				outer:Destroy()
				core:Destroy()
				return false
			end
			local d = flat(b.Position - a.Position)
			local from = ground(a.Position) + d * 2 + UP * HAND_UP
			local to = ground(b.Position) - d * 0.9 + UP * CONTACT_UP
			local reach = math.clamp(t / 0.25, 0, 1)
			local keep = 1 - math.clamp((t - 0.4) / 0.6, 0, 1)
			lay(outer, from, from:Lerp(to, reach), 0.6 * keep)
			lay(core, from, from:Lerp(to, reach), 0.22 * keep)
			return true
		end)
	end
	-- the mark: a sun rising behind them, its rays turning, for the whole mark
	local disc = cylinder("OstraSun", GOLD, 0.2)
	local heart = cylinder("OstraSunHeart", WHITE_GOLD, 0)
	local sunRays = {}
	for i = 1, 10 do
		sunRays[i] = part({ Name = "OstraSunRay", Color = if i % 2 == 0 then GOLD else PEACH, Size = TINY })
	end
	local ring = ToonFx.NewRing(14, GOLD, 0.3)
	local born = os.clock()
	local flareAt = -10
	local stopped = false
	local setting = false
	local stoppedAt = 0
	local function destroyAll()
		disc:Destroy()
		heart:Destroy()
		for _, r in sunRays do
			r:Destroy()
		end
		for _, r in ring do
			r:Destroy()
		end
	end
	local mark: Mark = {
		Stop = function(sets: boolean)
			if stopped then
				return
			end
			stopped = true
			setting = sets
			stoppedAt = os.clock()
		end,
		Flare = function()
			flareAt = os.clock()
		end,
	}
	marks[target] = mark
	glow(target, "OstraSunrise", GOLD, 0.8, GOLD)
	ToonFx.Shockwave(ground(root.Position, 0.1), GOLD, 5, 0.4, 0.5)
	everyFrame(function()
		local r = rootOf(target)
		local clock = os.clock()
		local out = if stopped then math.clamp((clock - stoppedAt) / (if setting then 0.35 else 0.12), 0, 1) else 0
		if not r or out >= 1 then
			destroyAll()
			return false
		end
		local age = clock - born
		local rise = smooth(age / 0.4) * (1 - (if setting then out else 0))
		local size = (0.3 + 0.7 * smooth(age / 0.3)) * (1 - out)
		local bright = math.clamp(1 - (clock - flareAt) / 0.3, 0, 1)
		local frame = sunFrame(r, rise)
		local breathe = 1 + 0.05 * math.sin(age * 5)
		disc.CFrame = frame
		disc.Size = Vector3.new(0.08, 3 * size * breathe, 3 * size * breathe)
		disc.Transparency = 0.2 - 0.2 * bright
		heart.CFrame = frame * CFrame.new(0.06, 0, 0)
		heart.Size = Vector3.new(0.08, 1.8 * size, 1.8 * size)
		-- rays round the rim, in the disc's plane (its local Y-Z), turning slowly
		for i, ray in ipairs(sunRays) do
			local a = age * 0.8 + (i - 1) / #sunRays * math.pi * 2
			local len = (if i % 2 == 0 then 1 else 0.65) * size * (1 + 0.6 * bright)
			local radial = 1.5 * size * breathe + len / 2
			ray.CFrame = frame * CFrame.Angles(a, 0, 0) * CFrame.new(-0.04, radial, 0)
			ray.Size = Vector3.new(0.06, len, 0.22 * size)
		end
		ToonFx.PlaceRing(ring, ground(r.Position, 0.1), 1.6 + 0.15 * math.sin(age * 4), 0.2 * (1 - out), age * 0.5)
		return true
	end)
	local duration = data.Duration or 4
	task.delay(duration + 0.8, function() -- in case the end is lost
		if marks[target] == mark then
			sunriseEnded(target)
		end
	end)
end

local function sunriseHeld(data)
	local target = data.Target
	local root = rootOf(target)
	if not root then
		return
	end
	local mark = marks[target]
	if mark then
		mark.Flare()
	end
	ToonFx.Shockwave(ground(root.Position, 0.12), WHITE_GOLD, 7, 0.4, 0.8)
	ToonFx.Core(root.Position + UP * 0.5, WHITE_GOLD, 3, 0.3)
	ToonFx.Starburst(ground(root.Position, 0.1), GOLD, 3, 0.3, 10)
	flash(target, WHITE_GOLD)
end

local function sunrisePayout(data)
	local target = data.Target
	sunriseEnded(target)
	local root = rootOf(target)
	if not root or not alive(target) then
		return
	end
	-- the payout: a column of morning light poured down on them
	local foot = ground(root.Position)
	local column = part({
		Name = "OstraPayout",
		Shape = Enum.PartType.Cylinder,
		Color = GOLD,
		Transparency = 0.25,
		Size = Vector3.new(0.2, 2.6, 2.6),
		CFrame = CFrame.new(foot + UP * 0.1) * CFrame.Angles(0, 0, math.rad(90)),
	})
	tween(column, 0.18, { Size = Vector3.new(9, 2.6, 2.6), CFrame = CFrame.new(foot + UP * 4.5) * CFrame.Angles(0, 0, math.rad(90)) }, Enum.EasingStyle.Quart)
	task.delay(0.18, function()
		if column.Parent then
			tween(column, 0.4, { Size = Vector3.new(9, 0.3, 0.3), Transparency = 1 })
			Debris:AddItem(column, 0.42)
		end
	end)
	ToonFx.Core(root.Position + UP * 0.5, GOLD, 2.6, 0.3)
	ToonFx.Shockwave(ground(root.Position, 0.1), GOLD, 5, 0.45, 0.6)
	ToonFx.Sparks(ground(root.Position, 0.8), WHITE_GOLD, 8, 4, 0.5, UP, 25)
	flash(target, GOLD)
end

-- ----------------------------------------------------------------------- SPACE Sunstep

local function sunstep(data)
	local caster = data.Caster
	local from = ground(data.From)
	local to = ground(data.To or data.From)
	local startup = data.Startup or 0.05
	local duration = math.max(data.Duration or 0.25, 0.05)
	task.delay(math.max(startup - 1 / FPS, 0), function()
		local travel = to - from
		ToonFx.Puffs(ground(from, 0.4), PINK_LIGHT, 4, 1.2, 1, 0.4)
		if travel.Magnitude < 0.5 then
			return
		end
		local dir = travel.Unit
		-- the ribbon of light laid along the real dash, drawn as she goes, then thinning away
		local ribbon = part({ Name = "OstraSunstep", Color = PEACH, Transparency = 0.15, Size = TINY })
		local edge = part({ Name = "OstraSunstepCore", Color = WHITE_GOLD, Size = TINY })
		local born = os.clock()
		everyFrame(function()
			local age = os.clock() - born
			local u = math.clamp(age / duration, 0, 1)
			local fade = math.clamp((age - duration) / 0.35, 0, 1)
			if fade >= 1 or not ribbon.Parent then
				ribbon:Destroy()
				edge:Destroy()
				return false
			end
			local tail = from:Lerp(to, smooth(fade) * 0.8)
			local head = from:Lerp(to, u)
			local mid = (tail + head) / 2 + UP * 0.15
			local len = math.max((head - tail).Magnitude, 0.1)
			ribbon.CFrame = CFrame.lookAt(mid, mid + dir)
			ribbon.Size = Vector3.new(1.3 * (1 - fade), 0.08, len)
			edge.CFrame = CFrame.lookAt(mid + UP * 0.02, mid + UP * 0.02 + dir)
			edge.Size = Vector3.new(0.45 * (1 - fade), 0.09, len)
			return true
		end)
		GlowFx.Streak(ground(from, 1), ground(to, 1), PEACH, PINK_LIGHT)
		-- the petal flurry riding her
		local nextPetal = 0
		everyFrame(function()
			local age = os.clock() - born
			local root = rootOf(caster)
			if age >= duration + 0.05 or not root then
				return false
			end
			if os.clock() >= nextPetal then
				nextPetal = os.clock() + 0.035
				local at = ground(root.Position, rng:NextNumber(0.8, 2.6)) + Vector3.new(rng:NextNumber(-0.6, 0.6), 0, rng:NextNumber(-0.6, 0.6))
				ToonFx.Puff(at, if rng:NextNumber() < 0.5 then PINK else GOLD, 0.7, 0.45, -dir * 2 + UP * 1.2)
			end
			return true
		end)
	end)
end

local function sunstepTouched(data)
	local ally = data.Target
	local root = rootOf(ally)
	if not root then
		return
	end
	ToonFx.Core(root.Position + UP * 0.4, GOLD, 1.8, 0.22)
	ToonFx.Sparks(ground(root.Position, 0.8), WHITE_GOLD, 5, 2.6, 0.4, UP, 30)
	ToonFx.Puffs(ground(root.Position, 1), PINK_LIGHT, 3, 1, 0.8, 0.4)
	flash(ally, GOLD)
end

local function sunstepHasted(data)
	local ally = data.Target
	if not rootOf(ally) then
		return
	end
	local duration = math.max(data.Duration or 1.5, 0.1)
	local streaks = {}
	for i = 1, 3 do
		streaks[i] = part({ Name = "OstraHaste", Color = if i == 2 then WHITE_GOLD else PEACH, Transparency = 0.2, Size = TINY })
	end
	local born = os.clock()
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		for _, s in streaks do
			shrinkAway(s, 0.15)
		end
	end
	local held: Held = { Stop = stop }
	setStatus(ally, "Haste", held)
	glow(ally, "OstraHaste", PEACH, 0.85, GOLD)
	everyFrame(function()
		if done then
			return false
		end
		local root = rootOf(ally)
		local age = os.clock() - born
		if not root or age >= duration then
			local s = statuses[ally]
			if s and s.Haste == held then
				s.Haste = nil
			end
			stop()
			return false
		end
		local velocity = root.AssemblyLinearVelocity
		local moving = Vector3.new(velocity.X, 0, velocity.Z)
		local dir = if moving.Magnitude > 2 then moving.Unit else facingOf(root)
		local side = UP:Cross(dir)
		local keep = 1 - math.clamp((age - (duration - 0.25)) / 0.25, 0, 1)
		for i, s in streaks do
			local offset = (i - 2) * 0.7
			local len = (1.6 + 0.6 * math.sin(age * 16 + i * 2)) * keep
			local at = ground(root.Position, 1.6 + (i == 2 and 0.8 or 0)) + side * offset - dir * (1.2 + len / 2)
			s.CFrame = CFrame.lookAt(at, at + dir)
			s.Size = Vector3.new(0.14, 0.14, math.max(len, 0.05))
		end
		return true
	end)
	task.delay(duration, function()
		if isModel(ally) then
			glow(ally, "OstraHaste", nil)
		end
	end)
end

-- ----------------------------------------------------------------------- events

local function clearTarget(model: Model)
	for _, key in { "Root", "Silence", "Haste" } do
		stopStatus(model, key)
	end
	statuses[model] = nil
	for _, key in { "OstraRay", "OstraSilence", "OstraSunrise", "OstraHaste" } do
		glow(model, key, nil)
	end
	local mark = marks[model]
	if mark then
		marks[model] = nil
		mark.Stop(false)
	end
	beamEnded(model, "Died")
	linkEnded(model)
	endCast(model)
end

local function isOstra(model: any): boolean
	return typeof(model) == "Instance" and model:GetAttribute("ChampionId") == "Ostra"
end

-- Draws the event if it is one of Ostra's; returns true when it replaces the generic effect.
function OstraFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	local ability = data.AbilityId
	if kind == "BeamStarted" then
		beamStarted(data)
		return true
	elseif kind == "BeamTick" then
		beamTick(data)
		return true
	elseif kind == "BeamEnded" then
		beamEnded(data.Caster, data.Reason)
		return true
	elseif kind == "BloomThrown" then
		bloomThrown(data)
		return true
	elseif kind == "BloomBloomed" then
		bloomBloomed(data)
		return true
	elseif kind == "BloomBurst" then
		bloomBurst(data)
		return true
	elseif kind == "LinkStarted" then
		linkStarted(data)
		return true
	elseif kind == "LinkShared" then
		linkShared(data)
		return true
	elseif kind == "LinkEnded" then
		linkEnded(data.Caster)
		return true
	elseif kind == "SunriseMarked" then
		sunriseMarked(data)
		return true
	elseif kind == "SunriseHeld" then
		sunriseHeld(data)
		return true
	elseif kind == "SunriseEnded" then
		sunrisePayout(data)
		return true
	elseif kind == "SunstepTouched" then
		sunstepTouched(data)
		return true
	elseif kind == "CastStarted" then
		if ability == "Daybreak" then
			daybreakCast(data)
		end
		return false -- the generic cast bar (and the team's cone preview) still show
	elseif kind == "CastCancelled" or kind == "Interrupted" then
		endCast(data.Target)
		return false
	elseif kind == "ConeStrike" then
		if ability == "Daybreak" then
			daybreak(data)
			return true
		end
	elseif kind == "Dash" then
		if ability == "Sunstep" then
			sunstep(data)
			return true
		end
	elseif kind == "Hasted" then
		if ability == "Sunstep" then
			sunstepHasted(data)
			return true
		end
	elseif kind == "StatusApplied" then
		local target = data.Target
		if data.Status == "Silenced" and isOstra(data.Source) and isModel(target) then
			silenced(target, data.Duration or 1.5)
		end
		return false -- the status label still shows
	elseif kind == "Death" then
		local target = data.Target
		if typeof(target) == "Instance" and target:IsA("Model") then
			clearTarget(target)
		end
		return false
	end
	return false
end

function OstraFx.Start()
	RunService:BindToRenderStep("OstraFx", Enum.RenderPriority.Camera.Value + 6, function(dt: number)
		local ok, err = pcall(stepRays)
		if not ok then
			warn("[OstraFx] ray step failed:", err)
		end
		for i = #jobs, 1, -1 do
			local fine, keep = pcall(jobs[i], dt)
			if not fine then
				warn("[OstraFx] frame job failed:", keep)
			end
			if not fine or not keep then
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

return OstraFx
