-- Skadi's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/skadi_fx.gd; the beats, timings and colours follow it).
-- Frost white (dominant), glacier cyan accent, navy dark band; glow only on the white-hot edges. Ice is
-- Glass/Ice-material crystal with Neon cores and edges.
--   LMB  ChargeStarted: a glacier javelin held cocked by her shoulder, its frost sleeve growing facet by facet
--        with the charge, a gather of frost at the tip and a flash when full; ChargeEnded (not a release) melts
--        it away. ProjectileSpawned: the javelin flies (bigger and frostier with the charge, a frost trail),
--        a release burst when over half charged; ProjectileEnded: misses shatter on the floor. Damage: hit burst
--        (a big one + shake for a charged hit).
--   RMB  ShardThrown: a spinning crystal lobbed on an arc + its landing ring; ShardLanded: the shatter and the
--        ice patch (lasts its Duration, then melts).
--   Q    SentinelSummoned: an ice owl built from parts flies in and perches on a crystal pillar; SentinelPeck:
--        it leans in and spits an ice bolt; Damage on it: chips, crack seams, a jolt; SentinelEnded: it shatters.
--   E    IceTrail: the ice ribbon along the step + the skate wake; JavelinPrimed: her javelin re-forms fully
--        sleeved and glints until thrown or the window ends.
--   R    CastStarted Fimbulwinter: javelin raised, frost gathering at the tip, a snow vortex closing in on her
--        (broken: it scatters); BlizzardStarted: a comet onto the target, then the blizzard (ice floor, turning
--        rim, snow vortex, wind streaks) for its Duration; Damage: frost on each enemy every tick.
--   SPACE Dash (Glide): skate lines + streak (a longer, brighter one from ice); GlideRefresh: a frost ring at her.
--   Chill: a frost ring at the feet and ice crystals circling the body, 2 per stack, plus a frost tint; Frozen:
--        an ice block that pops round the body and shatters when it ends (the StatusApplied label is skipped).
-- Not ported: posing her model's own arm / javelin / cloak (Godot animates nodes of her toon model; the Roblox
-- figure has none), so the held javelin floats by her shoulder instead.
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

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

local SkadiFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local FROST = Color3.new(0.85, 0.95, 1)
local CYAN = Color3.new(0.4, 0.85, 1)
local GLACIER = Color3.fromRGB(105, 195, 245)
local ICE = Color3.fromRGB(170, 225, 250)
local NAVY = Color3.fromRGB(22, 44, 100)
local WHITE = Color3.new(1, 1, 1)
local TINY = Vector3.one * 0.05
local TRAIL_EVERY = 0.045 -- seconds between frost puffs behind a javelin
local OWL_LIFT = 1.26 -- the perch top above the floor
local PROJECTILE_H = Config.Combat.ProjectileHeight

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

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
end

local function part(props: { [string]: any }): Part
	return ToonFx.Part(props)
end

-- A crystal piece: glassy ice unless the props say otherwise.
local function crystal(props: { [string]: any }): Part
	if props.Material == nil then
		props.Material = Enum.Material.Glass
	end
	if props.Transparency == nil then
		props.Transparency = 0.25
	end
	return ToonFx.Part(props)
end

local function tween(instance: Instance, time: number, goals, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

-- Fades a part out over `time` and removes it.
local function fadeOut(p: BasePart, time: number)
	if not p.Parent then
		return
	end
	tween(p, time, { Transparency = 1 })
	Debris:AddItem(p, time)
end

-- Shrinks a part to nothing over `time` and removes it.
local function shrinkOut(p: BasePart, time: number)
	if not p.Parent then
		return
	end
	tween(p, time, { Size = TINY }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, time)
end

local function flash(model: any, color: Color3)
	if typeof(model) == "Instance" and model:IsA("Model") and model.Parent then
		HighlightController.Flash(model, color)
	end
end

local function setGlow(model: any, key: string, fill: Color3?, transparency: number?, outline: Color3?)
	if typeof(model) == "Instance" and model:IsA("Model") then
		HighlightController.SetGlow(model, key, fill, transparency, outline)
	end
end

-- A flat disc on the floor.
local function disk(at: Vector3, radius: number, color: Color3, transparency: number, material: Enum.Material?): Part
	return part({
		Name = "SkadiDisk",
		Shape = Enum.PartType.Cylinder,
		Material = material or Enum.Material.Neon,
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

-- A diamond-section ice spike (a box turned 45 degrees about its length), length along -Z of `frame`.
local function spikeFrame(frame: CFrame): CFrame
	return frame * CFrame.Angles(0, 0, math.rad(45))
end

-- Ice shards shooting out of the floor round a point, then sinking back: the patch / blizzard rim crystals.
local function floorCrystals(at: Vector3, radius: number, count: number, hold: number, inner: number?): { BasePart }
	local list = {}
	for i = 1, count do
		local a = (i - 1) / count * math.pi * 2 + rng:NextNumber(-0.25, 0.25)
		local r = radius * rng:NextNumber(inner or 0.55, 0.95)
		local point = ground(at) + Vector3.new(math.cos(a), 0, math.sin(a)) * r
		local height = rng:NextNumber(0.6, 1.4)
		local tilt = CFrame.Angles(rng:NextNumber(-0.35, 0.35), rng:NextNumber(0, math.pi), rng:NextNumber(-0.35, 0.35))
		local up = CFrame.new(point + UP * height * 0.35) * tilt * CFrame.Angles(math.rad(90), 0, 0)
		local p = crystal({
			Name = "SkadiFloorCrystal",
			Color = if i % 2 == 0 then ICE else GLACIER,
			Size = Vector3.new(0.35, 0.35, height),
			CFrame = up - UP * height,
		})
		tween(p, 0.22, { CFrame = up }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		task.delay(hold, function()
			if p.Parent then
				tween(p, 0.45, { CFrame = up - UP * height, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				Debris:AddItem(p, 0.46)
			end
		end)
		table.insert(list, p)
	end
	return list
end

-- An ice patch on the floor (Glacial Shard): an ice disc, a frost sheen, a cyan rim and crystals. It lasts
-- `duration` seconds, the last 0.55 melting away.
local function icePatch(at: Vector3, radius: number, duration: number)
	local hold = math.max(duration - 0.55, 0.2)
	local base = disk(ground(at, 0.04), 0.3, ICE, 0.2, Enum.Material.Ice)
	local sheen = disk(ground(at, 0.06), 0.3, FROST, 0.7)
	tween(base, 0.25, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Back)
	tween(sheen, 0.3, { Size = Vector3.new(0.05, radius * 1.6, radius * 1.6) }, Enum.EasingStyle.Back)
	local ring = ToonFx.NewRing(math.clamp(math.floor(radius * 5), 16, 40), CYAN, 0.35)
	ToonFx.PlaceRing(ring, ground(at, 0.08), radius, 0.25)
	floorCrystals(at, radius, math.clamp(math.floor(radius * 1.5), 4, 10), hold)
	task.delay(hold, function()
		fadeOut(base, 0.55)
		fadeOut(sheen, 0.4)
		for _, segment in ring do
			fadeOut(segment, 0.45)
		end
	end)
end

-- ----------------------------------------------------------------------- the held javelin (charge / primed / raise)

type Held = {
	Shaft: BasePart,
	Tip: BasePart,
	Butt: BasePart,
	Facets: { BasePart },
	Gather: any?,
	Charging: boolean,
	Start: number,
	Time: number,
	PrimedUntil: number,
	RaiseUntil: number,
	Full: boolean,
	NextGlint: number,
	Grow: number, -- re-forming (0..1)
}
local held: { [Model]: Held } = {}

local FACET_Z = { 1.0, 0.35, -0.3, -0.95 } -- facet groups 0..3 along the shaft (back to front)

local function newHeld(): Held
	local h: Held = {
		Shaft = crystal({ Name = "SkadiJavShaft", Material = Enum.Material.Ice, Color = ICE, Transparency = 0, Size = Vector3.new(0.2, 0.2, 4) }),
		Tip = part({ Name = "SkadiJavTip", Color = FROST, Size = Vector3.new(0.34, 0.34, 0.95) }),
		Butt = part({ Name = "SkadiJavButt", Color = NAVY, Material = Enum.Material.SmoothPlastic, Size = Vector3.new(0.26, 0.26, 0.4) }),
		Facets = {},
		Gather = nil,
		Charging = false,
		Start = os.clock(),
		Time = 1,
		PrimedUntil = 0,
		RaiseUntil = 0,
		Full = false,
		NextGlint = 0,
		Grow = 0,
	}
	for i = 1, 4 do
		h.Facets[i] = crystal({ Name = "SkadiJavFacet", Color = if i % 2 == 0 then GLACIER else CYAN, Transparency = 1, Size = TINY })
	end
	return h
end

local function heldParts(h: Held): { BasePart }
	local list = { h.Shaft, h.Tip, h.Butt }
	for _, f in h.Facets do
		table.insert(list, f)
	end
	return list
end

local function dropHeld(caster: Model, instant: boolean)
	local h = held[caster]
	if not h then
		return
	end
	held[caster] = nil
	if h.Gather then
		GlowFx.Stop(h.Gather, 0.4)
		h.Gather = nil
	end
	for _, p in heldParts(h) do
		if instant then
			p:Destroy()
		else
			shrinkOut(p, 0.15)
		end
	end
end

local function showHeld(caster: Model): Held
	local h = held[caster]
	if not h then
		h = newHeld()
		held[caster] = h
	end
	return h
end

local function heldCharge(h: Held, clock: number): number
	if clock < h.PrimedUntil then
		return 1
	end
	if h.Charging then
		return math.clamp((clock - h.Start) / math.max(h.Time, 0.05), 0, 1)
	end
	return 0
end

-- Where the javelin sits: cocked by her right shoulder pointing ahead (raised straight up while she channels
-- Fimbulwinter). Returns the frame (-Z = the tip end) and the tip's position.
local function heldFrame(h: Held, root: BasePart, clock: number): (CFrame, Vector3)
	local look = facingOf(root)
	local right = look:Cross(UP)
	local frame
	if clock < h.RaiseUntil then
		local at = root.Position + right * 0.9 + UP * 2.6
		frame = CFrame.lookAt(at, at + UP, -look)
	else
		local at = root.Position + right * 1.1 + UP * 1.7 - look * 0.4
		frame = CFrame.lookAt(at, at + look + UP * 0.22)
	end
	return frame, (frame * CFrame.new(0, 0, -2.4)).Position
end

local function stepHeld(clock: number)
	for caster, h in held do
		local root = rootOf(caster)
		if not root then
			dropHeld(caster, true)
			continue
		end
		if not h.Charging and clock >= h.PrimedUntil and clock >= h.RaiseUntil then
			dropHeld(caster, false)
			continue
		end
		h.Grow = math.min(h.Grow + 1 / 0.15 * (1 / 60), 1)
		local g = 0.3 + 0.7 * h.Grow
		local charge = heldCharge(h, clock)
		local frame, tip = heldFrame(h, root, clock)
		h.Shaft.CFrame = frame
		h.Shaft.Size = Vector3.new(0.2, 0.2, 4 * g)
		h.Tip.CFrame = spikeFrame(frame * CFrame.new(0, 0, -2.2 * g))
		h.Butt.CFrame = frame * CFrame.new(0, 0, 2.05 * g)
		-- the frost sleeve: facet group k (0..3) grows in at charge (k + 1) / 4, turning slowly
		for i, f in h.Facets do
			local grow = math.clamp((charge - (i - 1) * 0.25) / 0.2, 0, 1)
			if grow <= 0.02 then
				f.Transparency = 1
			else
				f.Transparency = 0.2
				f.Size = Vector3.new(0.55, 0.55, 1.1) * grow * g
				f.CFrame = frame * CFrame.new(0, 0, FACET_Z[i] * g) * CFrame.Angles(0, 0, math.rad(45) + clock * 2 + i)
			end
		end
		-- white-hot tip once fully charged
		h.Tip.Color = if charge >= 0.95 then WHITE else FROST
		h.Tip.Size = Vector3.new(0.34, 0.34, 0.95) * (if charge >= 0.95 then 1.25 else 1)
		if h.Gather then
			GlowFx.UpdateGather(h.Gather, tip, charge)
		end
		if h.Charging and charge >= 1 and not h.Full then
			h.Full = true
			ToonFx.Core(tip, FROST, 1.8, 0.2)
			ToonFx.Sparks(tip, CYAN, 7, 2.2, 0.3)
		end
		-- the primed glint
		if clock < h.PrimedUntil and clock >= h.NextGlint then
			h.NextGlint = clock + 0.35
			ToonFx.Core(tip, WHITE, 0.9, 0.16)
		end
	end
end

-- ----------------------------------------------------------------------- LMB Frost Javelin

local function chargeStarted(data)
	local caster = data.Caster
	local root = rootOf(caster)
	if not root then
		return
	end
	local h = showHeld(caster)
	if h.Gather then
		GlowFx.Stop(h.Gather, 0.2)
	end
	h.Charging = true
	h.Start = os.clock()
	h.Time = data.ChargeTime or 1
	h.Full = false
	if data.Primed == true then
		h.PrimedUntil = math.max(h.PrimedUntil, os.clock() + 0.5)
	end
	local _, tip = heldFrame(h, root, os.clock())
	h.Gather = GlowFx.NewGather(CYAN, tip)
end

local function chargeEnded(data)
	local caster = data.Caster
	local h = typeof(caster) == "Instance" and held[caster] or nil
	if not h then
		return
	end
	h.Charging = false
	if h.Gather then
		GlowFx.Stop(h.Gather, 0.3)
		h.Gather = nil
	end
	if data.Reason == "Released" then
		-- the throw: the flying javelin replaces it (ProjectileSpawned follows at once)
		dropHeld(caster, true)
	elseif os.clock() >= h.PrimedUntil then
		dropHeld(caster, false)
	end
end

type Flight = {
	Parts: { BasePart },
	Shaft: BasePart,
	Tip: BasePart,
	Facets: { BasePart },
	Trail: Trail,
	Origin: Vector3,
	Direction: Vector3,
	Speed: number,
	Range: number,
	Start: number,
	Charge: number,
	Scale: number,
	NextTrail: number,
}
local flights: { [any]: Flight } = {}

local function placeFlight(f: Flight, head: Vector3, clock: number)
	local s = f.Scale
	local frame = CFrame.lookAt(head, head + f.Direction)
	f.Tip.CFrame = spikeFrame(frame * CFrame.new(0, 0, 0.1 * s))
	f.Shaft.CFrame = frame * CFrame.new(0, 0, 1.9 * s)
	for i, facet in f.Facets do
		facet.CFrame = frame * CFrame.new(0, 0, (0.8 + 0.65 * (i - 1)) * s) * CFrame.Angles(0, 0, math.rad(45) + clock * 9 + i)
	end
end

local function javelinSpawned(data): boolean
	if data.AbilityId ~= "FrostJavelin" then
		return false
	end
	local style = if type(data.Style) == "string" then data.Style else ""
	local charge = math.clamp((if string.sub(style, 1, 7) == "Javelin" then tonumber(string.sub(style, 8)) else 0) or 0, 0, 1)
	local dir = flat(data.Direction)
	local origin = ground(data.Origin or Vector3.zero, PROJECTILE_H)
	local s = 1 + 0.3 * charge
	local shaft = crystal({ Name = "SkadiJavFlight", Material = Enum.Material.Ice, Color = ICE, Transparency = 0, Size = Vector3.new(0.24, 0.24, 3.6) * s })
	local tip = part({ Name = "SkadiJavFlightTip", Color = if charge >= 0.95 then WHITE else FROST, Size = Vector3.new(0.4, 0.4, 1.1) * s })
	local parts = { shaft, tip }
	local facets = {}
	if charge > 0.05 then
		for i = 1, 4 do
			local grow = math.clamp((charge - (i - 1) * 0.25) / 0.2, 0, 1)
			if grow > 0.02 then
				local facet = crystal({ Name = "SkadiJavFlightFacet", Color = if i % 2 == 0 then GLACIER else CYAN, Transparency = 0.2, Size = Vector3.new(0.6, 0.6, 1.1) * grow * s })
				table.insert(facets, facet)
				table.insert(parts, facet)
			end
		end
	end
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.18 * s, 1.6 * s)
	a0.Parent = shaft
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.18 * s, 1.6 * s)
	a1.Parent = shaft
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(FROST, CYAN)
	trail.Transparency = NumberSequence.new(0.15, 1)
	trail.Lifetime = 0.18 + 0.15 * charge
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Parent = shaft
	local f: Flight = {
		Parts = parts,
		Shaft = shaft,
		Tip = tip,
		Facets = facets,
		Trail = trail,
		Origin = origin,
		Direction = dir,
		Speed = data.Speed or 56,
		Range = data.Range or 44,
		Start = data.StartTime or workspace:GetServerTimeNow(),
		Charge = charge,
		Scale = s,
		NextTrail = 0,
	}
	flights[data.Id] = f
	placeFlight(f, origin, os.clock())
	local owner = data.Owner
	if typeof(owner) == "Instance" then
		dropHeld(owner, true)
		local root = rootOf(owner)
		if root and charge > 0.5 then
			-- the release: a frost burst off her hand along the throw
			local hand = root.Position + UP * 1.2 + dir * 1.2
			ToonFx.Core(hand, FROST, 1.4 + charge, 0.18)
			ToonFx.Sparks(hand, CYAN, 8, 3.5, 0.3, dir, 30)
			ToonFx.Puffs(hand, FROST, 3, 1.2, 1, 0.35)
		end
	end
	return true
end

local function finishFlight(id: any, at: Vector3, reason: string?)
	local f = flights[id]
	flights[id] = nil
	if not f then
		return
	end
	f.Trail.Enabled = false
	for _, p in f.Parts do
		if p == f.Shaft then
			-- the trail finishes drawing before the shaft goes
			p.Transparency = 1
			Debris:AddItem(p, 0.4)
		else
			p:Destroy()
		end
	end
	if reason ~= "Hit" and reason ~= "Cancelled" then
		-- a miss shatters where it ends
		local spot = ground(at, 0.5)
		ToonFx.Starburst(ground(at, 0.08), CYAN, 1.8, 0.3, 8)
		ToonFx.Sparks(spot, FROST, 7, 2.5, 0.3, f.Direction, 60)
		ToonFx.Rocks(spot, ICE, 3, 1.5, 0.5, floorY())
		ToonFx.Puffs(spot, FROST, 3, 1, 1, 0.4)
	end
end

local function stepFlights(clock: number)
	if next(flights) == nil then
		return
	end
	local now = workspace:GetServerTimeNow()
	for id, f in flights do
		local elapsed = now - f.Start
		local travelled = math.clamp(elapsed * f.Speed, 0, f.Range)
		local head = f.Origin + f.Direction * travelled
		placeFlight(f, head, clock)
		if clock >= f.NextTrail then
			f.NextTrail = clock + TRAIL_EVERY * (if f.Charge > 0.5 then 1 else 1.6)
			local drift = -f.Direction * 1.2 + Vector3.new(rng:NextNumber(-0.4, 0.4), rng:NextNumber(-0.2, 0.5), rng:NextNumber(-0.4, 0.4))
			ToonFx.Puff(head - f.Direction * 1.2 * f.Scale, FROST, 0.6 + 0.5 * f.Charge, 0.35, drift)
		end
		if elapsed > f.Range / math.max(f.Speed, 0.01) + 2 then -- an end event lost
			finishFlight(id, head, "Expired")
		end
	end
end

local function javelinEnded(data): boolean
	local f = flights[data.Id]
	if not f then
		return false
	end
	finishFlight(data.Id, data.Position or f.Origin, data.Reason)
	return true
end

-- ----------------------------------------------------------------------- Chill / Frozen

type Coat = { Stacks: number, Crystals: { BasePart }, Ring: { BasePart }, Born: number, Stop: () -> () }
local coats: { [Model]: Coat } = {}

local function stopCoat(target: any)
	local coat = coats[target]
	if coat then
		coat.Stop()
	end
end

local function chillStacks(data)
	local target = data.Target
	local root = rootOf(target)
	local stacks = math.clamp(math.floor(tonumber(data.Stacks) or 0), 0, 3)
	if stacks <= 0 or not root then
		if typeof(target) == "Instance" then
			stopCoat(target)
		end
		return
	end
	local coat = coats[target]
	local previous = if coat then coat.Stacks else 0
	if not coat then
		local crystals = {}
		for i = 1, 6 do
			crystals[i] = crystal({ Name = "SkadiChillCrystal", Color = if i % 2 == 0 then GLACIER else ICE, Transparency = 1, Size = TINY })
		end
		local ring = ToonFx.NewRing(16, ICE, 0.3)
		local stopped = false
		local newCoat: Coat
		newCoat = {
			Stacks = stacks,
			Crystals = crystals,
			Ring = ring,
			Born = os.clock(),
			Stop = function()
				if stopped then
					return
				end
				stopped = true
				if coats[target] == newCoat then
					coats[target] = nil
				end
				setGlow(target, "SkadiChill", nil)
				for _, c in crystals do
					shrinkOut(c, 0.2)
				end
				for _, segment in ring do
					fadeOut(segment, 0.25)
				end
			end,
		}
		coat = newCoat
		coats[target] = newCoat
		everyFrame(function()
			if stopped then
				return false
			end
			if not root.Parent then
				newCoat.Stop()
				return false
			end
			local age = os.clock() - newCoat.Born
			local n = newCoat.Stacks
			-- the frost ring at the feet, thicker per stack
			ToonFx.PlaceRing(ring, ground(root.Position, 0.06), 1.7, 0.12 + 0.13 * n, age * 0.8)
			-- ice crystals circling the body, 2 per stack, bigger at 3
			for i, c in crystals do
				if i > n * 2 then
					c.Transparency = 1
				else
					local a = age * 2.2 + (i - 1) / 6 * math.pi * 2
					local h = 0.6 + ((i - 1) % 3) * 0.9 + 0.12 * math.sin(age * 4 + i)
					local p = ground(root.Position, h) + Vector3.new(math.cos(a), 0, math.sin(a)) * 1.5
					c.Transparency = 0.2
					c.Size = Vector3.new(0.3, 0.3, 0.7) * (if n >= 3 then 1.35 else 1)
					c.CFrame = CFrame.new(p) * CFrame.Angles(math.rad(90), a, math.rad(45))
				end
			end
			return true
		end)
	end
	coat.Stacks = stacks
	setGlow(target, "SkadiChill", CYAN, 0.92 - 0.12 * stacks, FROST)
	if stacks > previous then
		ToonFx.Puffs(root.Position, FROST, 2 + stacks, 1, 0.8, 0.35)
		ToonFx.Sparks(root.Position + UP * 0.5, CYAN, 3 + stacks, 1.6, 0.25)
	end
end

local blocks: { [Model]: { Stop: (shatter: boolean) -> () } } = {}

-- Frozen: an ice block pops round the body, holds, then shatters.
local function frozen(data)
	local target = data.Target
	local root = rootOf(target)
	if not root then
		return
	end
	local old = blocks[target]
	if old then
		old.Stop(false)
	end
	local duration = data.Duration or 1
	local size = Vector3.new(4.2, 6, 4.2)
	local block = crystal({ Name = "SkadiFrozenBlock", Color = ICE, Transparency = 0.35, Size = size * 0.3 })
	local edges = {}
	for i = 1, 4 do
		edges[i] = part({ Name = "SkadiFrozenEdge", Color = CYAN, Transparency = 0.15, Size = TINY })
	end
	local spikes = {}
	for i = 1, 5 do
		spikes[i] = crystal({ Name = "SkadiFrozenSpike", Color = if i % 2 == 0 then GLACIER else ICE, Size = TINY })
	end
	local spikeAngles = {}
	for i = 1, 5 do
		spikeAngles[i] = { A = (i - 1) / 5 * math.pi * 2 + rng:NextNumber(-0.3, 0.3), Tilt = rng:NextNumber(0.4, 0.8), Len = rng:NextNumber(1.4, 2.2) }
	end
	local frost = disk(ground(root.Position, 0.05), 2.6, FROST, 0.5)
	tween(block, 0.12, { Size = size }, Enum.EasingStyle.Back)
	setGlow(target, "SkadiFrozen", CYAN, 0.8, FROST)
	ToonFx.Core(root.Position, FROST, 3, 0.18)
	ToonFx.Puffs(ground(root.Position, 0.5), FROST, 4, 1.6, 1.2, 0.4)
	shake(ground(root.Position), 0.2, 0.15)
	local born = os.clock()
	local done = false
	local entry
	local function stop(shatter: boolean)
		if done then
			return
		end
		done = true
		if blocks[target] == entry then
			blocks[target] = nil
		end
		setGlow(target, "SkadiFrozen", nil)
		local centre = block.Position
		if shatter then
			ToonFx.Rocks(centre, ICE, 8, 3, 0.6, floorY())
			ToonFx.Sparks(centre, FROST, 10, 4, 0.35)
			ToonFx.Puffs(centre, FROST, 5, 2, 1.4, 0.5)
			ToonFx.Core(centre, WHITE, 2.4, 0.15)
		end
		shrinkOut(block, 0.1)
		for _, p in edges do
			shrinkOut(p, 0.1)
		end
		for _, p in spikes do
			shrinkOut(p, 0.12)
		end
		fadeOut(frost, 0.3)
	end
	entry = { Stop = stop }
	blocks[target] = entry
	local hold = math.max(duration - 0.14, 0.1)
	everyFrame(function()
		if done then
			return false
		end
		if not root.Parent then
			stop(false)
			return false
		end
		local age = os.clock() - born
		if age >= hold then
			stop(true)
			return false
		end
		local g = math.clamp(age / 0.12, 0.3, 1)
		local centre = ground(root.Position, size.Y / 2)
		local frame = CFrame.new(centre) * CFrame.Angles(0, math.rad(20), 0)
		block.CFrame = frame
		for i, e in edges do
			local corner = Vector3.new(if i <= 2 then 1 else -1, 0, if i % 2 == 0 then 1 else -1)
			e.CFrame = frame * CFrame.new(corner.X * size.X / 2 * g, 0, corner.Z * size.Z / 2 * g)
			e.Size = Vector3.new(0.14, size.Y * g, 0.14)
		end
		for i, sp in spikes do
			local s = spikeAngles[i]
			local base = ground(root.Position, 0.4) + Vector3.new(math.cos(s.A), 0, math.sin(s.A)) * size.X * 0.45
			local out = Vector3.new(math.cos(s.A), 0, math.sin(s.A))
			local dir = (out * math.sin(s.Tilt) + UP * math.cos(s.Tilt)).Unit
			sp.Size = Vector3.new(0.5, 0.5, s.Len) * g
			sp.CFrame = spikeFrame(CFrame.lookAt(base + dir * s.Len * 0.5 * g, base + dir * s.Len * g))
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- RMB Glacial Shard

local function shardThrown(data)
	local from = ground(data.From or Vector3.zero, 4.5)
	local target = data.Position or data.From or Vector3.zero
	local to = ground(target, 0.4)
	local flight = math.max(data.FlightTime or 0.55, 0.05)
	local body = crystal({ Name = "SkadiShard", Color = ICE, Transparency = 0.2, Size = Vector3.new(1.1, 1.1, 2.2) })
	local core = part({ Name = "SkadiShardCore", Color = FROST, Size = Vector3.new(0.45, 0.45, 1.5) })
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0, 0.6)
	a0.Parent = core
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, 0, -0.6)
	a1.Parent = core
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(FROST, CYAN)
	trail.Transparency = NumberSequence.new(0.3, 1)
	trail.Lifetime = 0.2
	trail.LightEmission = 1
	trail.Parent = core
	-- where it will land, for everyone (a faint ring closing in over the flight)
	local radius = data.Radius or 4
	local ring = ToonFx.NewRing(24, CYAN, 0.45)
	ToonFx.PlaceRing(ring, ground(target, 0.07), radius, 0.16)
	local start = os.clock()
	everyFrame(function()
		local u = (os.clock() - start) / flight
		if u >= 1 or not body.Parent then
			body:Destroy()
			core.Transparency = 1
			Debris:AddItem(core, 0.25)
			for _, segment in ring do
				segment:Destroy()
			end
			return false
		end
		local p = from:Lerp(to, u) + UP * 6 * 4 * u * (1 - u)
		local frame = CFrame.new(p) * CFrame.Angles(u * 7, 0, u * 4)
		body.CFrame = frame * CFrame.Angles(0, 0, math.rad(45))
		core.CFrame = frame
		ToonFx.PlaceRing(ring, ground(target, 0.07), radius * (1 - 0.15 * u), 0.16 + 0.12 * u)
		return true
	end)
end

local function shardLanded(data)
	local at = ground(data.Position or Vector3.zero)
	local radius = data.Radius or 4
	ToonFx.Core(at + UP * 0.8, FROST, 3, 0.2)
	ToonFx.Starburst(ground(at, 0.08), CYAN, radius * 0.9, 0.35, 10)
	ToonFx.Shockwave(ground(at, 0.1), CYAN, radius * 2, 0.45, 0.7)
	ToonFx.Rocks(at + UP * 0.6, ICE, 7, radius * 0.7, 0.7, floorY())
	ToonFx.Sparks(at + UP * 0.5, FROST, 10, radius * 0.8, 0.35, UP, 70)
	ToonFx.Puffs(at + UP * 0.5, FROST, 5, radius * 0.4, 1.6, 0.6)
	shake(at, 0.22, 0.18)
	icePatch(at, data.PatchRadius or 4, data.Duration or 4)
end

-- ----------------------------------------------------------------------- Q Frost Sentinel (the owl)

type OwlPiece = { Part: BasePart, Offset: CFrame, Wing: number? }
type Owl = {
	Model: Model?,
	Pieces: { OwlPiece },
	Perch: { BasePart },
	From: Vector3,
	To: Vector3,
	Start: number,
	Len: number,
	Facing: Vector3,
	Lean: number,
	Jolt: number,
	Cracked: boolean,
	Perched: boolean,
	NextPuff: number,
	Missing: number?,
}
local owls: { [any]: Owl } = {}

-- The owl, built at the origin facing -Z with its feet at y = 0: an ice-glass body and head, a glowing
-- belly, cyan eyes, a navy beak, ear tufts, crystal wings (hinged at the shoulders) and a tail.
local function buildOwl(): { OwlPiece }
	local pieces: { OwlPiece } = {}
	local function add(p: BasePart, offset: CFrame, wing: number?)
		table.insert(pieces, { Part = p, Offset = offset, Wing = wing })
	end
	add(crystal({ Name = "OwlBody", Shape = Enum.PartType.Ball, Color = ICE, Transparency = 0.15, Size = Vector3.one * 1.35 }), CFrame.new(0, 0.7, 0))
	add(part({ Name = "OwlBelly", Shape = Enum.PartType.Ball, Color = FROST, Transparency = 0.35, Size = Vector3.one * 0.95 }), CFrame.new(0, 0.62, -0.28))
	add(crystal({ Name = "OwlHead", Shape = Enum.PartType.Ball, Color = FROST, Transparency = 0.1, Size = Vector3.one * 1.05 }), CFrame.new(0, 1.6, -0.05))
	for _, side in { -1, 1 } do
		add(part({ Name = "OwlEye", Shape = Enum.PartType.Ball, Color = CYAN, Size = Vector3.one * 0.3 }), CFrame.new(side * 0.22, 1.68, -0.47))
		add(
			crystal({ Name = "OwlTuft", Color = GLACIER, Transparency = 0.1, Size = Vector3.new(0.18, 0.5, 0.18) }),
			CFrame.new(side * 0.3, 2.12, 0) * CFrame.Angles(0, 0, -side * math.rad(22))
		)
		-- a wing: hinged at the shoulder, the piece hangs from the hinge (offset applied after the hinge turn)
		add(crystal({ Name = "OwlWing", Color = CYAN, Transparency = 0.15, Size = Vector3.new(0.12, 1.15, 0.8) }), CFrame.new(0.06 * side, -0.5, 0.05), side)
		add(part({ Name = "OwlWingEdge", Color = FROST, Transparency = 0.1, Size = Vector3.new(0.14, 1.1, 0.12) }), CFrame.new(0.07 * side, -0.5, 0.45), side)
	end
	add(part({ Name = "OwlBeak", Material = Enum.Material.SmoothPlastic, Color = NAVY, Size = Vector3.new(0.16, 0.22, 0.3) }), CFrame.new(0, 1.47, -0.55) * CFrame.Angles(math.rad(-30), 0, 0))
	add(crystal({ Name = "OwlTail", Color = GLACIER, Transparency = 0.15, Size = Vector3.new(0.55, 0.12, 0.65) }), CFrame.new(0, 0.3, 0.62) * CFrame.Angles(math.rad(25), 0, 0))
	for _, side in { -1, 1 } do
		add(part({ Name = "OwlTalon", Material = Enum.Material.SmoothPlastic, Color = NAVY, Size = Vector3.new(0.18, 0.12, 0.3) }), CFrame.new(side * 0.25, 0.05, -0.15))
	end
	return pieces
end

-- Places the owl: `base` is its feet, facing -Z; `flap` (0..1, nil = folded) opens the wings.
local function placeOwl(o: Owl, base: CFrame, flap: number?)
	for _, piece in o.Pieces do
		local side = piece.Wing
		if side then
			local open = if flap then 0.25 + 1.25 * flap else 0.12
			local hinge = base * CFrame.new(side * 0.62, 1.15, 0) * CFrame.Angles(0, 0, side * open)
			piece.Part.CFrame = hinge * piece.Offset
		else
			piece.Part.CFrame = base * piece.Offset
		end
	end
end

local function buildPerch(at: Vector3): { BasePart }
	local pillar = crystal({
		Name = "OwlPerch",
		Color = ICE,
		Transparency = 0.15,
		Size = Vector3.new(0.9, 0.05, 0.9),
		CFrame = CFrame.new(ground(at, 0)) * CFrame.Angles(0, math.rad(45), 0),
	})
	tween(pillar, 0.2, { Size = Vector3.new(0.9, OWL_LIFT, 0.9), CFrame = CFrame.new(ground(at, OWL_LIFT / 2)) * CFrame.Angles(0, math.rad(45), 0) }, Enum.EasingStyle.Back)
	local cap = part({ Name = "OwlPerchCap", Color = CYAN, Transparency = 0.2, Size = Vector3.new(1.0, 0.12, 1.0), CFrame = CFrame.new(ground(at, OWL_LIFT)) * CFrame.Angles(0, math.rad(45), 0) })
	local list = { pillar, cap }
	for i = 1, 3 do
		local a = (i - 1) / 3 * math.pi * 2 + 0.4
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		local base = ground(at, 0.1) + out * 0.55
		local tip = base + (out * 0.5 + UP).Unit * 0.8
		table.insert(list, crystal({ Name = "OwlPerchSpike", Color = GLACIER, Size = Vector3.new(0.3, 0.3, 0.8), CFrame = spikeFrame(CFrame.lookAt((base + tip) / 2, tip)) }))
	end
	table.insert(list, disk(ground(at, 0.05), 1.4, FROST, 0.55))
	return list
end

local function endOwl(key: any, at: Vector3?)
	local o = owls[key]
	owls[key] = nil
	local spot = at or (if o then o.To else Vector3.zero)
	if o then
		spot = o.To
		local centre = spot + UP * (OWL_LIFT + 1)
		for _, piece in o.Pieces do
			local p = piece.Part
			if p.Parent then
				local away = (p.Position - centre)
				local dir = if away.Magnitude > 0.01 then away.Unit else UP
				tween(p, 0.35, { CFrame = p.CFrame + dir * rng:NextNumber(1.5, 3) - UP * 0.8, Size = p.Size * 0.3, Transparency = 1 })
				Debris:AddItem(p, 0.36)
			end
		end
		for _, p in o.Perch do
			shrinkOut(p, 0.3)
		end
	end
	local burst = ground(spot, OWL_LIFT + 1)
	ToonFx.Core(burst, FROST, 2.4, 0.18)
	ToonFx.Sparks(burst, FROST, 10, 3.5, 0.35)
	ToonFx.Rocks(burst, ICE, 6, 2.5, 0.6, floorY())
	ToonFx.Puffs(burst, FROST, 4, 1.4, 1.2, 0.5)
	shake(spot, 0.15, 0.12)
end

local function sentinelSummoned(data)
	local key = data.Owl or data.Position
	if owls[key] then
		endOwl(key)
	end
	local caster = data.Caster
	local casterRoot = rootOf(caster)
	local to = ground(data.Position or Vector3.zero)
	local from = if casterRoot then casterRoot.Position + UP * 5 - facingOf(casterRoot) * 1 else to + UP * 6
	local o: Owl = {
		Model = if typeof(data.Owl) == "Instance" then data.Owl else nil,
		Pieces = buildOwl(),
		Perch = {},
		From = from,
		To = to,
		Start = os.clock(),
		Len = math.max(data.FlightTime or 0.4, 0.05),
		Facing = flat(to - (if casterRoot then casterRoot.Position else to - Vector3.xAxis)),
		Lean = -10,
		Jolt = -10,
		Cracked = false,
		Perched = false,
		NextPuff = 0,
		Missing = nil,
	}
	owls[key] = o
	placeOwl(o, CFrame.lookAt(from, from + flat(to - from)), 0.5)
	if casterRoot then
		-- her pointing hand: a little frost flick
		ToonFx.Sparks(casterRoot.Position + UP * 1.4 + facingOf(casterRoot) * 1.2, CYAN, 4, 2, 0.25, facingOf(casterRoot), 30)
	end
end

local function stepOwls(clock: number)
	for key, o in owls do
		-- its body is gone with no end event (a lost message): let it go
		if o.Model and not o.Model.Parent then
			o.Missing = o.Missing or clock
			if clock - (o.Missing :: number) > 0.5 then
				endOwl(key)
				continue
			end
		end
		local u = (clock - o.Start) / o.Len
		local perchTop = o.To + UP * OWL_LIFT
		if u < 1 then
			local p = o.From:Lerp(perchTop, smooth(u)) + UP * 1.5 * math.sin(math.pi * u)
			local heading = flat(perchTop - o.From)
			placeOwl(o, CFrame.lookAt(p, p + heading), 0.5 + 0.5 * math.sin(clock * 24))
			if clock >= o.NextPuff then
				o.NextPuff = clock + 0.04
				ToonFx.Puff(p + UP * 0.8, FROST, 0.5, 0.3, -heading + UP * 0.3)
			end
			continue
		end
		if not o.Perched then
			o.Perched = true
			o.Perch = buildPerch(o.To)
			ToonFx.Puffs(o.To + UP * 0.5, FROST, 4, 1.4, 1.1, 0.4)
			ToonFx.Shockwave(ground(o.To, 0.1), CYAN, 3.5, 0.35, 0.4)
		end
		-- the peck: a lean in (0.07 s) and back (0.17 s); a hit jolts it back
		local lean = 0
		local sinceLean = clock - o.Lean
		if sinceLean < 0.24 then
			lean = 0.45 * (if sinceLean < 0.07 then sinceLean / 0.07 else 1 - (sinceLean - 0.07) / 0.17)
		end
		local shove = Vector3.zero
		local sinceJolt = clock - o.Jolt
		if sinceJolt < 0.12 then
			shove = -o.Facing * 0.25 * (1 - sinceJolt / 0.12)
		end
		local bob = UP * 0.05 * math.sin(clock * 2.2)
		local at = perchTop + shove + bob
		local base = CFrame.lookAt(at, at + o.Facing) * CFrame.Angles(-lean, 0, 0)
		-- a little wing ruffle now and then
		local ruffle = math.max(math.sin(clock * 1.3) - 0.85, 0) / 0.15
		placeOwl(o, base, if ruffle > 0 then ruffle * 0.4 else nil)
	end
end

local function sentinelPeck(data)
	local key = data.Owl or data.Position
	local o = owls[key]
	if not o then
		return
	end
	local targetRoot = rootOf(data.Target)
	local to = if targetRoot then targetRoot.Position else (data.Position or o.To)
	o.Facing = flat(to - o.To)
	o.Lean = os.clock()
	local beak = o.To + UP * (OWL_LIFT + 1.47) + o.Facing * 0.6
	local stop = ground(to, 3)
	local bolt = part({ Name = "OwlBolt", Color = FROST, Size = Vector3.new(0.26, 0.26, 1.1), Transparency = 1 })
	local start = os.clock() + 0.05
	local length = 0.12
	everyFrame(function()
		local u = (os.clock() - start) / length
		if not bolt.Parent then
			return false
		end
		if u >= 1 then
			bolt:Destroy()
			ToonFx.Core(stop, CYAN, 1.1, 0.12)
			ToonFx.Sparks(stop, FROST, 4, 1.4, 0.2, flat(stop - beak), 50)
			return false
		end
		if u >= 0 then
			bolt.Transparency = 0
			local p = beak:Lerp(stop, u)
			bolt.CFrame = spikeFrame(CFrame.lookAt(p, p + (stop - beak)))
			if u < 0.2 then
				ToonFx.Core(beak, CYAN, 0.7, 0.1)
			end
		end
		return true
	end)
end

local function owlHit(target: any, from: Vector3)
	local o = owls[target]
	if not o then
		return
	end
	local at = o.To + UP * (OWL_LIFT + 1) + from * 0.4
	ToonFx.Sparks(at, ICE, 5, 2, 0.25, from, 60)
	ToonFx.Core(at, FROST, 0.9, 0.12)
	o.Jolt = os.clock()
	if not o.Cracked then
		o.Cracked = true
		-- crack seams over the body and head
		local seams = {
			CFrame.new(0.3, 0.9, -0.5) * CFrame.Angles(0, 0, math.rad(35)),
			CFrame.new(-0.35, 0.6, -0.48) * CFrame.Angles(0, 0, math.rad(-50)),
			CFrame.new(0.1, 1.85, -0.42) * CFrame.Angles(0, 0, math.rad(70)),
		}
		for _, offset in seams do
			table.insert(o.Pieces, { Part = part({ Name = "OwlCrack", Material = Enum.Material.SmoothPlastic, Color = NAVY, Size = Vector3.new(0.06, 0.55, 0.06) }), Offset = offset })
		end
	end
end

-- ----------------------------------------------------------------------- E Avalanche Step

-- The ice trail: a ribbon of ice along the step with rounded ends, a frost stripe and crystals at its edges.
local function iceRibbon(from: Vector3, to: Vector3, radius: number, duration: number, grow: number)
	local a, b = ground(from, 0.04), ground(to, 0.04)
	local travel = b - a
	local length = math.max(travel.Magnitude, 0.1)
	local dir = flat(travel)
	local width = radius * 1.8
	local function at(t: number): CFrame
		local len = math.max(length * t, 0.05)
		local mid = a + dir * len / 2
		return CFrame.lookAt(mid, mid + dir)
	end
	local ribbon = part({ Name = "SkadiIceTrail", Material = Enum.Material.Ice, Color = ICE, Transparency = 0.2, Size = Vector3.new(width, 0.06, 0.05), CFrame = at(0) })
	local stripe = part({ Name = "SkadiIceStripe", Color = FROST, Transparency = 0.55, Size = Vector3.new(0.25, 0.07, 0.05), CFrame = at(0) + UP * 0.01 })
	local startCap = disk(a, radius * 0.9, ICE, 0.2, Enum.Material.Ice)
	local endCap = disk(a, radius * 0.9, ICE, 0.2, Enum.Material.Ice)
	tween(ribbon, grow, { Size = Vector3.new(width, 0.06, length), CFrame = at(1) }, Enum.EasingStyle.Linear)
	tween(stripe, grow, { Size = Vector3.new(0.25, 0.07, length), CFrame = at(1) + UP * 0.01 }, Enum.EasingStyle.Linear)
	tween(endCap, grow, { CFrame = CFrame.new(b) * CFrame.Angles(0, 0, math.rad(90)) }, Enum.EasingStyle.Linear)
	local hold = math.max(duration - 0.4, 0.2)
	-- crystals along the edges
	local count = math.clamp(math.floor(length / 2), 2, 6)
	for i = 1, count do
		task.delay(grow * i / count, function()
			local side = if i % 2 == 0 then 1 else -1
			local right = dir:Cross(UP)
			local point = a:Lerp(b, (i - 0.5) / count) + right * side * radius * 0.8
			local height = rng:NextNumber(0.5, 1.1)
			local up = CFrame.new(point + UP * height * 0.35) * CFrame.Angles(rng:NextNumber(-0.3, 0.3), rng:NextNumber(0, 3), side * 0.4) * CFrame.Angles(math.rad(90), 0, 0)
			local p = crystal({ Name = "SkadiTrailCrystal", Color = GLACIER, Size = Vector3.new(0.3, 0.3, height), CFrame = up - UP * height })
			tween(p, 0.18, { CFrame = up }, Enum.EasingStyle.Back)
			task.delay(math.max(hold - grow * i / count, 0.1), function()
				if p.Parent then
					tween(p, 0.4, { CFrame = up - UP * height, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
					Debris:AddItem(p, 0.41)
				end
			end)
		end)
	end
	task.delay(hold, function()
		fadeOut(ribbon, 0.4)
		fadeOut(stripe, 0.3)
		fadeOut(startCap, 0.4)
		fadeOut(endCap, 0.4)
	end)
end

local function iceTrail(data)
	local from: Vector3 = data.From or Vector3.zero
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.03
	local dashDuration = math.max(data.DashDuration or 0.25, 0.05)
	local duration = data.Duration or 3
	local radius = data.Radius or 2
	local dir = flat(to - from)
	task.delay(startup, function()
		iceRibbon(from, to, radius, duration, dashDuration)
		GlowFx.Streak(ground(from, 0.8), ground(to, 0.8), CYAN, FROST)
		-- the kick-off: snow thrown forward (toward the cursor she skates away from)
		ToonFx.Sparks(ground(from, 0.5), FROST, 6, 2.5, 0.3, -dir, 40)
		ToonFx.Puffs(ground(from, 0.4), FROST, 4, 1.4, 1.2, 0.45)
		for i = 1, 4 do
			task.delay(dashDuration * i / 4, function()
				ToonFx.Puffs(ground(from:Lerp(to, i / 4), 0.4), FROST, 2, 1, 1, 0.4)
			end)
		end
	end)
end

local function javelinPrimed(data)
	local caster = data.Caster
	if typeof(caster) ~= "Instance" then
		return
	end
	local untilAt = os.clock() + (data.Until or 2)
	task.delay(0.28, function()
		if not rootOf(caster) or os.clock() >= untilAt then
			return
		end
		local h = showHeld(caster)
		h.PrimedUntil = untilAt
		h.Grow = 0
		local root = rootOf(caster)
		if root then
			local _, tip = heldFrame(h, root, os.clock())
			ToonFx.Core(tip, FROST, 1.6, 0.2)
			ToonFx.Sparks(tip, CYAN, 5, 1.8, 0.25)
		end
	end)
end

-- ----------------------------------------------------------------------- R Fimbulwinter

local channels: { [Model]: (broken: boolean) -> () } = {}

local function fimbulChannel(data)
	local caster = data.Caster
	local root = rootOf(caster)
	if not root then
		return
	end
	local old = channels[caster]
	if old then
		old(false)
	end
	local duration = math.max(data.Duration or 1, 0.1)
	local h = showHeld(caster)
	h.RaiseUntil = os.clock() + duration + 0.25
	local _, tip = heldFrame(h, root, os.clock())
	local gather = GlowFx.NewGather(CYAN, tip)
	local motes = {}
	for i = 1, 10 do
		motes[i] = part({ Name = "FimbulMote", Color = if i % 3 == 0 then CYAN else FROST, Size = Vector3.one * 0.22 })
	end
	local floor = disk(ground(root.Position, 0.05), 0.2, ICE, 0.4, Enum.Material.Ice)
	local rim = ToonFx.NewRing(20, CYAN, 0.3)
	local born = os.clock()
	local done = false
	local function stop(broken: boolean)
		if done then
			return
		end
		done = true
		if channels[caster] == stop then
			channels[caster] = nil
		end
		GlowFx.Stop(gather, 0.3)
		if broken then
			-- the channel breaks: the snow scatters and the raised javelin drops
			local h2 = held[caster]
			if h2 then
				h2.RaiseUntil = 0
			end
			for _, m in motes do
				local out = flat(m.Position - root.Position)
				tween(m, 0.25, { CFrame = m.CFrame + out * 2.5, Size = TINY })
				Debris:AddItem(m, 0.26)
			end
			ToonFx.Puffs(root.Position + UP, FROST, 5, 2, 1.2, 0.4)
		else
			for _, m in motes do
				shrinkOut(m, 0.15)
			end
		end
		fadeOut(floor, 0.3)
		for _, segment in rim do
			fadeOut(segment, 0.25)
		end
	end
	channels[caster] = stop
	everyFrame(function()
		if done then
			return false
		end
		if not root.Parent then
			stop(true)
			return false
		end
		local t = os.clock() - born
		local u = math.clamp(t / duration, 0, 1)
		if t >= duration + 0.2 then
			stop(false)
			return false
		end
		local hNow = held[caster]
		if hNow then
			local _, tipNow = heldFrame(hNow, root, os.clock())
			GlowFx.UpdateGather(gather, tipNow, u)
		end
		-- the snow vortex: motes spiralling up and in round her as the channel builds
		for i, m in motes do
			local phase = (i - 1) / #motes
			local a = t * (3 + 3 * u) + phase * math.pi * 2
			local r = 2.8 - 1.8 * u + 0.3 * math.sin(t * 5 + i)
			local hgt = ((t * 1.6 + phase) % 1) * 3.6
			m.CFrame = CFrame.new(ground(root.Position, hgt) + Vector3.new(math.cos(a), 0, math.sin(a)) * r) * CFrame.Angles(a, a, 0)
		end
		local radius = 0.2 + 2.8 * smooth(u)
		floor.CFrame = CFrame.new(ground(root.Position, 0.05)) * CFrame.Angles(0, 0, math.rad(90))
		floor.Size = Vector3.new(0.05, radius * 2, radius * 2)
		ToonFx.PlaceRing(rim, ground(root.Position, 0.08), radius, 0.2, t * 2)
		return true
	end)
end

type Blizzard = { Stop: () -> () }
local blizzards: { [any]: Blizzard } = {}

local function blizzardStarted(data)
	local caster = data.Caster
	local at = ground(data.Position or Vector3.zero)
	local radius = data.Radius or 7
	local duration = data.Duration or 4
	if typeof(caster) == "Instance" then
		local channel = channels[caster]
		if channel then
			channel(false)
		end
		local h = held[caster]
		if h then
			h.RaiseUntil = os.clock() + 0.25
		end
	end
	local casterRoot = rootOf(caster)
	-- the comet: from her raised javelin onto the target
	local cometFrom = if casterRoot then casterRoot.Position + UP * 5 else at + UP * 10
	GlowFx.Comet(cometFrom, at + UP * 0.8, 0.2, CYAN)
	task.delay(0.2, function()
		ToonFx.Core(at + UP * 1, WHITE, 3.5, 0.22)
		ToonFx.Shockwave(ground(at, 0.1), CYAN, radius * 2, 0.5, 0.9)
		task.delay(0.08, ToonFx.Shockwave, ground(at, 0.12), FROST, radius * 1.5, 0.45, 0.6)
		GlowFx.Nova(ground(at, 0.8), CYAN, radius * 0.5, FROST)
		ToonFx.Puffs(at + UP * 0.6, FROST, 6, radius * 0.5, 1.8, 0.7)
		shake(at, 0.35, 0.3)
	end)
	-- the blizzard
	local floor = disk(ground(at, 0.04), 0.3, ICE, 0.2, Enum.Material.Ice)
	tween(floor, 0.3, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Back)
	local sheen = disk(ground(at, 0.06), radius * 0.75, FROST, 0.8)
	local rim = ToonFx.NewRing(math.clamp(math.floor(radius * 5), 20, 44), CYAN, 0.3)
	local inner = ToonFx.NewRing(math.clamp(math.floor(radius * 3), 14, 30), FROST, 0.6)
	local aura = GlowFx.NewAura(ground(at, 0.3), radius, CYAN, FROST)
	local hold = math.max(duration - 0.15, 0.3)
	floorCrystals(at, radius, math.clamp(math.floor(radius * 1.2), 6, 12), hold, 0.8)
	local flakes = {}
	for i = 1, 28 do
		flakes[i] = {
			Part = part({ Name = "BlizzardFlake", Color = if i % 4 == 0 then CYAN else FROST, Size = Vector3.one * rng:NextNumber(0.15, 0.28) }),
			Angle = rng:NextNumber(0, math.pi * 2),
			Radius = radius * rng:NextNumber(0.12, 0.95),
			Phase = rng:NextNumber(0, 1),
			Fall = rng:NextNumber(0.6, 1.1),
		}
	end
	local streaks = {}
	for i = 1, 6 do
		streaks[i] = {
			Part = part({ Name = "BlizzardWind", Color = WHITE, Transparency = 0.45, Size = Vector3.new(0.08, 0.08, 2.6) }),
			Angle = (i - 1) / 6 * math.pi * 2,
			Radius = radius * rng:NextNumber(0.45, 0.9),
			Height = rng:NextNumber(0.8, 4),
		}
	end
	local born = os.clock()
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		GlowFx.Stop(aura, 1.5)
		fadeOut(floor, 0.45)
		fadeOut(sheen, 0.3)
		for _, segment in rim do
			fadeOut(segment, 0.4)
		end
		for _, segment in inner do
			fadeOut(segment, 0.3)
		end
		for _, f in flakes do
			shrinkOut(f.Part, 0.3)
		end
		for _, s in streaks do
			fadeOut(s.Part, 0.25)
		end
	end
	local id = if data.Id ~= nil then data.Id else {}
	blizzards[id] = { Stop = stop }
	everyFrame(function()
		if done then
			return false
		end
		local t = os.clock() - born
		if t >= hold then
			if blizzards[id] and blizzards[id].Stop == stop then
				blizzards[id] = nil
			end
			stop()
			return false
		end
		ToonFx.PlaceRing(rim, ground(at, 0.08), radius, 0.35, t * 0.6)
		ToonFx.PlaceRing(inner, ground(at, 0.09), radius * 0.6, 0.18, -t * 1.1)
		-- snow swirling down in a vortex (the inner flakes turn faster)
		for _, f in flakes do
			local a = f.Angle + t * (2.4 - 1.4 * f.Radius / radius)
			local hgt = 6.5 - ((t * 3.2 * f.Fall + f.Phase * 6.5) % 6.5)
			f.Part.CFrame = CFrame.new(ground(at, hgt) + Vector3.new(math.cos(a), 0, math.sin(a)) * f.Radius) * CFrame.Angles(t * 3, a, t * 2)
		end
		-- wind streaks racing round the storm
		for _, s in streaks do
			local a = s.Angle + t * 3
			local p = ground(at, s.Height + 0.3 * math.sin(t * 2 + s.Angle)) + Vector3.new(math.cos(a), 0, math.sin(a)) * s.Radius
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			s.Part.CFrame = CFrame.lookAt(p, p + tangent)
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- SPACE Glide

local function glide(data)
	local caster = data.Caster
	local from: Vector3 = data.From or Vector3.zero
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.03
	local duration = math.max(data.Duration or 0.22, 0.05)
	local travel = flat(to - from)
	local length = Vector3.new(to.X - from.X, 0, to.Z - from.Z).Magnitude
	local long = length > 13
	task.delay(math.max(startup - 1 / 30, 0), function()
		if length < 0.5 then
			return
		end
		GlowFx.Streak(ground(from, 0.7), ground(to, 0.7), CYAN, FROST)
		ToonFx.Sparks(ground(from, 0.4), FROST, if long then 8 else 5, 2.5, 0.3, -travel, 40)
		ToonFx.Puffs(ground(from, 0.4), FROST, if long then 5 else 3, 1.2, 1.1, 0.4)
		-- the skate lines, cut into the floor as she passes
		local right = travel:Cross(UP)
		for _, side in { -1, 1 } do
			local a = ground(from, 0.06) + right * side * 0.4
			local line = part({ Name = "SkadiSkateLine", Color = if long then WHITE else FROST, Transparency = 0.1, Size = Vector3.new(0.14, 0.05, 0.05), CFrame = CFrame.lookAt(a, a + travel) })
			tween(line, duration, { Size = Vector3.new(0.14, 0.05, length), CFrame = CFrame.lookAt(a + travel * length / 2, a + travel * (length / 2 + 1)) }, Enum.EasingStyle.Linear)
			task.delay(duration + (if long then 0.8 else 0.4), fadeOut, line, 0.4)
		end
		if long then
			task.delay(duration, function()
				ToonFx.Starburst(ground(to, 0.08), CYAN, 2, 0.3, 8)
				ToonFx.Puffs(ground(to, 0.4), FROST, 3, 1.2, 1, 0.4)
			end)
		end
		-- the spray off her heels while she skates
		local root = rootOf(caster)
		if root then
			local born = os.clock()
			local nextPuff = 0
			everyFrame(function()
				local t = os.clock() - born
				if t >= duration or not root.Parent then
					return false
				end
				if os.clock() >= nextPuff then
					nextPuff = os.clock() + 0.03
					ToonFx.Puff(ground(root.Position, 0.4) - travel * 0.6, FROST, if long then 0.9 else 0.7, 0.3, -travel * 1.5 + UP * 0.6)
				end
				return true
			end)
		end
	end)
end

local function glideRefresh(data)
	local caster = data.Caster
	task.delay(0.3, function()
		local root = rootOf(caster)
		if not root then
			return
		end
		ToonFx.Shockwave(ground(root.Position, 0.1), CYAN, 5, 0.4, 0.5)
		ToonFx.Core(root.Position, FROST, 2, 0.2)
		ToonFx.Sparks(root.Position, CYAN, 6, 2.5, 0.3, UP, 50)
		flash(caster, CYAN)
	end)
end

-- ----------------------------------------------------------------------- Damage

local function damage(data)
	local target = data.Target
	local root = rootOf(target)
	if not root then
		return
	end
	local sourceRoot = rootOf(data.Source)
	local from = flat(if sourceRoot then sourceRoot.Position - root.Position else -root.CFrame.LookVector)
	local ability = data.AbilityId
	local amount = tonumber(data.Amount) or 0
	if ability == "FrostJavelin" then
		local big = amount >= 13
		local at = root.Position + from * 0.7
		ToonFx.Core(at, FROST, if big then 2.6 else 1.8, 0.18)
		ToonFx.Sparks(at, if big then WHITE else ICE, if big then 9 else 6, if big then 4.5 else 3, 0.3, -from, 45)
		flash(target, FROST)
		if big then
			GlowFx.Impact(at, CYAN, 0.9, FROST)
			shake(ground(root.Position), 0.18, 0.15)
		end
	elseif ability == "FrostSentinel" then
		local at = root.Position + from * 0.6
		ToonFx.Core(at, FROST, 1.2, 0.14)
		ToonFx.Sparks(at, ICE, 4, 2, 0.25, -from, 45)
	elseif ability == "Fimbulwinter" then
		ToonFx.Puffs(root.Position, FROST, 3, 1.2, 1, 0.4)
		ToonFx.Sparks(root.Position + UP * 1.2, ICE, 4, 1.5, 0.3, -UP, 50)
	end
	-- the owl takes a hit: chips + crack seams + a jolt
	if owls[target] and amount > 0 then
		owlHit(target, from)
	end
end

-- ----------------------------------------------------------------------- events

function SkadiFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if kind == "CastStarted" then
		local caster = data.Caster
		if typeof(caster) == "Instance" and caster:GetAttribute("ChampionId") == "Skadi" and data.AbilityId == "Fimbulwinter" then
			fimbulChannel(data)
		end
		return false
	elseif kind == "ChargeStarted" then
		chargeStarted(data)
		return true
	elseif kind == "ChargeEnded" then
		chargeEnded(data)
		return true
	elseif kind == "ProjectileSpawned" then
		return javelinSpawned(data)
	elseif kind == "ProjectileEnded" then
		return javelinEnded(data)
	elseif kind == "Damage" then
		damage(data)
		return false -- the damage numbers still show
	elseif kind == "Chill" then
		chillStacks(data)
		return true
	elseif kind == "Frozen" then
		frozen(data)
		return true
	elseif kind == "ShardThrown" then
		shardThrown(data)
		return true
	elseif kind == "ShardLanded" then
		shardLanded(data)
		return true
	elseif kind == "SentinelSummoned" then
		sentinelSummoned(data)
		return true
	elseif kind == "SentinelPeck" then
		sentinelPeck(data)
		return true
	elseif kind == "SentinelEnded" then
		local key = data.Owl or data.Position
		endOwl(key, if typeof(data.Position) == "Vector3" then ground(data.Position) else nil)
		return true
	elseif kind == "IceTrail" then
		iceTrail(data)
		return true
	elseif kind == "JavelinPrimed" then
		javelinPrimed(data)
		return true
	elseif kind == "BlizzardStarted" then
		blizzardStarted(data)
		return true
	elseif kind == "BlizzardTick" then
		return true
	elseif kind == "BlizzardEnded" then
		return true -- the blizzard ends on its own timer (Duration)
	elseif kind == "GlideRefresh" then
		glideRefresh(data)
		return true
	elseif kind == "Dash" then
		if data.AbilityId == "Glide" then
			glide(data)
			return true
		elseif data.AbilityId == "AvalancheStep" then
			return true -- IceTrail draws it
		end
		return false
	elseif kind == "Interrupted" or kind == "CastCancelled" then
		local target = data.Target
		if typeof(target) == "Instance" and channels[target] then
			channels[target](true)
		end
		return false
	elseif kind == "StatusApplied" then
		-- her Frozen draws the ice block (the plain Stunned under it has no event)
		return data.Status == "Frozen"
	elseif kind == "Death" then
		local target = data.Target
		if typeof(target) == "Instance" then
			setGlow(target, "SkadiFrozen", nil)
			local block = blocks[target]
			if block then
				block.Stop(false)
			end
			stopCoat(target)
			dropHeld(target, false)
			local channel = channels[target]
			if channel then
				channel(true)
			end
			if owls[target] then
				return true -- the owl's end is SentinelEnded
			end
		end
		return false
	end
	return false
end

function SkadiFx.Start()
	RunService:BindToRenderStep("SkadiFx", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
		local clock = os.clock()
		stepFlights(clock)
		stepHeld(clock)
		stepOwls(clock)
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
		local amount = 0
		for i = #shakes, 1, -1 do
			local t = (clock - shakes[i].Born) / shakes[i].Life
			if t >= 1 then
				table.remove(shakes, i)
			else
				amount = math.max(amount, shakes[i].Strength * (1 - t) ^ 2)
			end
		end
		if amount > 0 then
			local x = math.noise(clock * 28, 0.5) * 2
			local y = math.noise(0.5, clock * 28) * 2
			camera.CFrame *= CFrame.new(x * amount, y * amount, 0)
		end
	end)
end

return SkadiFx
