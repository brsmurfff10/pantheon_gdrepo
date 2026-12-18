-- Pantheon Online: draws every hero's vanity cosmetics (Shared/Online/Cosmetics; the server's CosmeticService
-- mirrors each player's equipped set to player attributes Cos_Back, Cos_Aura, Cos_Trail, Cos_Steps).
-- Everything is local, procedural and cheap: smooth ellipsoid parts, Beams, Trails and ParticleEmitters with the
-- engine's built-in particle textures, moved once a frame with one BulkMoveTo after ToonBody has posed the bodies.
--   Back    wings (blades fanned from the shoulders, beating slowly at rest and swept back at a run) or a cape (a
--           skinned cloth sheet driven by a small cloth sim; pleated strips if the mesh is missing)
--   Aura    halo (a Beam ring over the head), wisps (orbiting lights with trails), petals / snow (a private
--           fall), embers (rising sparks), storm (flickering arcs)
--   Trail   a Trail along the weapon bone, on only while an attack or cast clip plays
--   Steps   glowing footprints that fade, each with a little burst
-- Hidden with the body (Invisible / Burrowed / Phased statuses, death), past FAR studs from the camera, and on other
-- heroes when the device setting OthersCosmetics is off. Needs a skinned HeroBody (HeroBody.Look).
-- API: CosmeticFx.Start(); CosmeticFx.Preview(slot, id?) shows id on your own hero (the shop's TRY ON; nil
-- clears that slot's preview); CosmeticFx.ClearPreview().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Controllers = script.Parent.Parent
local HeroBody = require(Controllers:WaitForChild("HeroBody"))
local Cosmetics = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Cosmetics"))

local CosmeticFx = {}

local player = Players.LocalPlayer
local FAR = 260
local BACK = 0.42 -- studs behind the chest bone: the back of the torso
local TEX = {
	Spark = "rbxasset://textures/particles/sparkles_main.dds",
	Fire = "rbxasset://textures/particles/fire_main.dds",
	Smoke = "rbxasset://textures/particles/smoke_main.dds",
	Streak = "rbxassetid://84042014325265", -- weapon trails: a bright edge fading towards the hilt (white, tinted)
	Circle = "rbxasset://textures/whiteCircle.png",
	Square = "rbxasset://textures/particles/SquareParticle.png",
	Ring = "rbxassetid://119823072622625", -- Water-Strider: a crisp ring with a faint inner echo (white, tinted)
}

local rootFolder: Folder
local preview: { [string]: string | false } = {}
local othersOn = true
local movers: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local function place(part: BasePart, cf: CFrame)
	table.insert(movers, part)
	table.insert(moveCFrames, cf)
end

----------------------------------------------------------------------------------------------------
-- Building blocks
----------------------------------------------------------------------------------------------------

local function newPart(parent: Instance, props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Massless = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = props.Material or Enum.Material.SmoothPlastic
	p.Color = props.Color or Color3.new(1, 1, 1)
	p.Transparency = props.Transparency or 0
	p.Size = props.Size or Vector3.new(0.2, 0.2, 0.2)
	if props.Ellipsoid then
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	end
	p.Parent = parent
	return p
end

local function anchor(parent: Instance, size: Vector3?): Part
	return newPart(parent, { Size = size or Vector3.new(0.2, 0.2, 0.2), Transparency = 1 })
end

local function colors(a: Color3, b: Color3?): ColorSequence
	return ColorSequence.new(a, b or a)
end

local function nums(...: number): NumberSequence
	local values = { ... }
	if #values == 1 then
		return NumberSequence.new(values[1])
	end
	local keys = {}
	for i, v in values do
		table.insert(keys, NumberSequenceKeypoint.new((i - 1) / (#values - 1), v))
	end
	return NumberSequence.new(keys)
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.LightEmission = 1
	e.LockedToPart = false
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end

local function attachment(parent: Instance, cf: CFrame): Attachment
	local a = Instance.new("Attachment")
	a.CFrame = cf
	a.Parent = parent
	return a
end

-- The particle burst styles (wings, auras, footprints).
local function sparkEmitter(parent: Instance, c: Color3, rate: number, extra: { [string]: any }?): ParticleEmitter
	local props: { [string]: any } = {
		Texture = TEX.Spark,
		Color = colors(c),
		Rate = rate,
		Lifetime = NumberRange.new(0.6, 1.1),
		Speed = NumberRange.new(0.4, 1.2),
		SpreadAngle = Vector2.new(180, 180),
		Size = nums(0.35, 0),
		Transparency = nums(0.1, 1),
	}
	for k, v in extra or {} do
		props[k] = v
	end
	return emitter(parent, props)
end

----------------------------------------------------------------------------------------------------
-- Back: wings
----------------------------------------------------------------------------------------------------

-- A wing is an arm (from the shoulder, Arm degrees above the outward horizontal) with layers of blades rooted along
-- it. Blades: { root distance along the arm, angle from the outward horizontal (deg, in the wing plane), length,
-- width }. Layers further back (Depth) sit over the ones before them (the camera is usually behind the hero).
local PRIMARIES = {
	{ 0.22, -88, 1.65, 0.42 }, { 0.48, -76, 1.95, 0.44 }, { 0.74, -63, 2.25, 0.45 }, { 1.0, -50, 2.5, 0.46 },
	{ 1.26, -36, 2.7, 0.46 }, { 1.52, -22, 2.85, 0.45 }, { 1.78, -7, 2.9, 0.44 }, { 2.04, 9, 2.75, 0.42 },
	{ 2.28, 26, 2.25, 0.38 },
}
local COVERTS = {
	{ 0.2, -78, 0.95, 0.5 }, { 0.5, -64, 1.1, 0.52 }, { 0.8, -50, 1.25, 0.52 }, { 1.1, -36, 1.35, 0.5 },
	{ 1.4, -22, 1.4, 0.48 }, { 1.7, -6, 1.35, 0.46 }, { 1.98, 12, 1.15, 0.42 }, { 2.2, 30, 0.85, 0.36 },
}
-- Erebus Wings: the original seven broad feathers (keep: the look players liked)
local BROAD = {
	{ 0.3, -84, 1.5, 0.62 }, { 0.7, -66, 1.9, 0.66 }, { 1.1, -46, 2.3, 0.7 }, { 1.5, -26, 2.6, 0.7 },
	{ 1.85, -6, 2.75, 0.66 }, { 2.15, 14, 2.55, 0.6 }, { 2.35, 34, 1.95, 0.52 },
}
local SHARDS = {
	{ 0.25, -84, 1.4, 0.3 }, { 0.55, -68, 1.75, 0.32 }, { 0.85, -52, 2.1, 0.34 }, { 1.15, -36, 2.4, 0.34 },
	{ 1.45, -20, 2.6, 0.34 }, { 1.75, -4, 2.6, 0.32 }, { 2.02, 14, 2.3, 0.3 }, { 2.25, 32, 1.8, 0.26 },
}
local SHARD_COVERTS = {
	{ 0.3, -70, 0.9, 0.34 }, { 0.75, -50, 1.05, 0.36 }, { 1.2, -30, 1.1, 0.36 }, { 1.65, -10, 1.05, 0.34 },
	{ 2.05, 14, 0.85, 0.3 },
}
local BONES = { { 0.95, -72, 2.3, 0.17 }, { 1.55, -42, 2.7, 0.17 }, { 2.05, -12, 2.85, 0.17 }, { 2.4, 18, 2.4, 0.17 } }
local MEMBRANES = {
	{ 0.55, -84, 2.3, 1.25 }, { 1.2, -57, 2.6, 1.3 }, { 1.78, -27, 2.75, 1.2 }, { 2.22, 2, 2.55, 1.0 },
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end
local BLACK = Color3.new(0, 0, 0)

local WINGS = {
	Feather = {
		Arm = 30, ArmLen = 2.45, ArmWidth = 0.42, Rate = 0.85, Amp = 10,
		ArmColor = function(c) return c.Main:Lerp(c.Accent, 0.55) end,
		Layers = {
			{ Blades = PRIMARIES, Thick = 0.07, Step = 0.018,
				Color = function(c, i, n) return c.Main:Lerp(rgb(214, 208, 226), (i - 1) / (n - 1) * 0.45) end },
			{ Blades = COVERTS, Thick = 0.08, Depth = 0.06, Step = 0.012,
				Color = function(c) return c.Main:Lerp(c.Accent, 0.4) end },
		},
		Particles = { Kind = "Glint", Layer = 1, At = { 6, 8 } },
	},
	Ember = {
		Arm = 30, ArmLen = 2.45, ArmWidth = 0.42, Rate = 1.05, Amp = 11,
		ArmColor = function() return rgb(120, 24, 12) end,
		Layers = {
			{ Blades = PRIMARIES, Thick = 0.07, Step = 0.018,
				Color = function(c, i, n) return rgb(150, 26, 12):Lerp(c.Main, (i - 1) / (n - 1)) end,
				Tips = { From = 6, Len = 0.14, Neon = true, Color = function(c) return c.Accent:Lerp(c.Main, 0.35) end } },
			{ Blades = COVERTS, Thick = 0.08, Depth = 0.06, Step = 0.012,
				Color = function(c, i, n) return rgb(190, 50, 20):Lerp(c.Main:Lerp(c.Accent, 0.3), (i - 1) / (n - 1)) end },
		},
		Particles = { Kind = "Fire", Layer = 1, At = { 5, 8 } },
	},
	Void = {
		Arm = 36, ArmLen = 2.6, ArmWidth = 0.55, Rate = 0.8, Amp = 9, LengthPad = 0.15,
		ArmColor = function(c) return c.Main:Lerp(c.Accent, 0.15) end,
		Layers = {
			{ Blades = BROAD, Thick = 0.12, Step = 0.025, Color = function(c) return c.Main end,
				Tips = { From = 5, Len = 0.28, Max = 0.7, Neon = true, Color = function(c) return c.Accent end } },
		},
		Particles = { Kind = "Spark", Layer = 1, At = { 4, 6 } },
	},
	Butterfly = {
		Arm = 0, ArmLen = 0, NoArm = true, Rate = 2.2, Amp = 16,
		Layers = {
			-- dark rims (and the swallowtails)
			{ Blades = { { 0.15, 52, 3.25, 1.7 }, { 0.15, -32, 2.35, 1.35 }, { 0.15, -50, 1.3, 0.24, 1.55 } }, Thick = 0.05,
				Depth = -0.03, Color = function(c) return c.Main:Lerp(BLACK, 0.6) end },
			-- the panes
			{ Blades = { { 0.15, 52, 3.0, 1.48 }, { 0.15, -32, 2.1, 1.12 } }, Thick = 0.06,
				Transparency = 0.1, Color = function(c, i) return if i == 1 then c.Accent:Lerp(c.Main, 0.15) else c.Main end },
			-- the rose glow at the base
			{ Blades = { { 0.2, 50, 1.6, 0.9 }, { 0.2, -32, 1.05, 0.62 } }, Thick = 0.07, Depth = 0.03, Neon = true,
				Transparency = 0.55, Color = function(c) return c.Main end },
			-- eye spots near the tips
			{ Blades = { { 0.15, 54, 0.46, 0.46, 2.1 }, { 0.15, -32, 0.32, 0.32, 1.45 } }, Thick = 0.08, Depth = 0.05, Neon = true,
				Color = function(c) return c.Glow end },
		},
		Particles = { Kind = "Glint", Layer = 2, At = { 1 } },
	},
	Crystal = {
		Arm = 30, ArmLen = 2.35, ArmWidth = 0.26, Rate = 0.7, Amp = 6,
		ArmColor = function() return rgb(150, 205, 240) end,
		Layers = {
			-- long icicle shards: a deep-ice core with a pale glass sheath and a glowing point
			{ Blades = SHARDS, Thick = 0.1, Step = 0.02, Color = function(c, i, n) return rgb(60, 120, 190):Lerp(rgb(120, 190, 235), (i - 1) / (n - 1)) end,
				Tips = { From = 1, Len = 0.22, Neon = true, Color = function(c) return c.Glow end } },
			{ Blades = SHARDS, Thick = 0.16, Depth = 0.0, Step = 0.02, Glass = true, Transparency = 0.45, Scale = 1.5,
				Color = function() return rgb(200, 235, 255) end },
			{ Blades = SHARD_COVERTS, Thick = 0.12, Depth = 0.06, Step = 0.012, Glass = true, Transparency = 0.15,
				Color = function() return rgb(170, 220, 250) end },
		},
		Particles = { Kind = "Mist", Layer = 1, At = { 3, 6 } },
	},
	Bone = {
		Arm = 34, ArmLen = 2.55, ArmWidth = 0.2, Rate = 0.9, Amp = 8,
		ArmColor = function(c) return c.Main end,
		Layers = {
			-- ashen leather between the bones, split by smouldering seams
			{ Blades = MEMBRANES, Thick = 0.04, Depth = -0.03,
				Color = function(c, i, n) return rgb(46, 30, 28):Lerp(rgb(78, 40, 30), (i - 1) / (n - 1)) end },
			{ Blades = MEMBRANES, Thick = 0.05, Depth = -0.01, Neon = true, Transparency = 0.25, Scale = 0.12,
				Color = function(c) return c.Accent end },
			{ Blades = BONES, Thick = 0.2, Color = function(c) return c.Main end, Joints = true },
		},
		Particles = { Kind = "Embers", Layer = 1, At = { 2, 3 } },
	},
}

local function wingParticles(part: BasePart, kind: string, c: any)
	if kind == "Fire" then
		emitter(part, {
			Texture = TEX.Fire,
			Color = colors(c.Main, c.Accent),
			Rate = 10,
			Lifetime = NumberRange.new(0.4, 0.8),
			Speed = NumberRange.new(0.3, 1),
			Acceleration = Vector3.new(0, 3, 0),
			Size = nums(0.55, 0),
			Transparency = nums(0.2, 1),
		})
	elseif kind == "Spark" then
		sparkEmitter(part, c.Glow, 5)
	elseif kind == "Glint" then
		sparkEmitter(part, c.Glow, 2, { Size = nums(0.28, 0), Speed = NumberRange.new(0.1, 0.3) })
	elseif kind == "Embers" then
		sparkEmitter(part, c.Accent, 6, { Acceleration = Vector3.new(0, 2, 0), Size = nums(0.25, 0) })
	elseif kind == "Mist" then
		emitter(part, {
			Texture = TEX.Smoke,
			LightEmission = 0.3,
			Color = colors(c.Accent),
			Rate = 3,
			Lifetime = NumberRange.new(1, 1.6),
			Speed = NumberRange.new(0.1, 0.4),
			Acceleration = Vector3.new(0, -0.8, 0),
			Size = nums(0.4, 1.2),
			Transparency = nums(0.6, 1),
		})
	end
end

local function buildWings(folder: Instance, def: any)
	local spec = WINGS[def.Style] or WINGS.Feather
	local c = def.Colors
	local blades = {}
	local arms = {}
	local pad = spec.LengthPad or 0.12
	for _, side in { 1, -1 } do
		if not spec.NoArm then
			local arm = newPart(folder, {
				Ellipsoid = not spec.Block,
				Size = Vector3.new(spec.ArmWidth or 0.5, spec.ArmLen + 0.3, 0.16),
				Color = spec.ArmColor(c),
				Material = if spec.Block then Enum.Material.Glass else Enum.Material.SmoothPlastic,
			})
			table.insert(arms, { Part = arm, Side = side })
		end
		for li, layer in spec.Layers do
			local n = #layer.Blades
			for index, b in layer.Blades do
				local part = newPart(folder, {
					Ellipsoid = not layer.Block,
					Size = Vector3.new(b[4] * (layer.Scale or 1), b[3], layer.Thick),
					Color = layer.Color(c, index, math.max(n, 2)),
					Material = if layer.Neon then Enum.Material.Neon elseif layer.Glass then Enum.Material.Glass else Enum.Material.SmoothPlastic,
					Transparency = layer.Transparency or 0,
				})
				local entry = {
					Part = part, Side = side, Root = b[1], Angle = b[2], Length = b[3], Shift = b[5] or 0,
					Layer = (layer.Depth or 0) + index * (layer.Step or 0), Extra = {},
				}
				local tips = layer.Tips
				if tips and index >= tips.From then
					local tipLen = math.min(tips.Max or 0.6, b[3] * tips.Len)
					local tip = newPart(folder, {
						Ellipsoid = not tips.Block,
						Size = Vector3.new(b[4] * 0.7, tipLen, layer.Thick + 0.03),
						Color = tips.Color(c),
						Material = if tips.Neon then Enum.Material.Neon else Enum.Material.SmoothPlastic,
					})
					table.insert(entry.Extra, { Part = tip, Offset = CFrame.new(0, b[3] / 2 - tipLen / 2 - 0.04, 0) })
				end
				if layer.Joints then
					local joint = newPart(folder, { Ellipsoid = true, Size = Vector3.new(0.3, 0.3, 0.3), Color = c.Main })
					table.insert(entry.Extra, { Part = joint, Offset = CFrame.new(0, -b[3] / 2, 0) })
					local claw = newPart(folder, { Ellipsoid = true, Size = Vector3.new(0.12, 0.42, 0.12), Color = c.Main:Lerp(BLACK, 0.4) })
					table.insert(entry.Extra, { Part = claw, Offset = CFrame.new(0, b[3] / 2 + 0.15, 0) })
				end
				if spec.Particles and spec.Particles.Layer == li and table.find(spec.Particles.At, index) then
					wingParticles(part, spec.Particles.Kind, c)
				end
				table.insert(blades, entry)
			end
		end
	end
	local sweep = 25
	local phase = 0 -- accumulated flap phase (radians): the beat speeds up with the run without jumping
	local run = 0 -- smoothed run blend (the hero's speed is noisy frame to frame)
	local function rotZ(side: number, deg: number): CFrame
		-- the part's +Y onto the direction `deg` above the outward horizontal (in the wing plane)
		return CFrame.Angles(0, 0, side * (math.rad(deg) - math.pi / 2))
	end
	return {
		Update = function(ctx)
			run += (math.clamp(ctx.Speed / 16, 0, 1) - run) * (1 - math.exp(-ctx.Dt * 6))
			phase = (phase + ctx.Dt * math.pi * 2 * spec.Rate * (1 + run * 0.6)) % (math.pi * 2)
			local flap = math.sin(phase)
			local target = 18 + run * 42 + flap * spec.Amp * (1 - run * 0.5)
			sweep += (target - sweep) * (1 - math.exp(-ctx.Dt * 10))
			local lift = flap * spec.Amp * 0.9 * (1 - run * 0.6) -- the arm rises and falls with the beat
			for _, side in { 1, -1 } do
				local w = ctx.F * CFrame.new(side * 0.26, 0.3, BACK) * CFrame.Angles(0, -side * math.rad(sweep), 0)
				local armDir = rotZ(side, spec.Arm + lift)
				for _, arm in arms do
					if arm.Side == side then
						place(arm.Part, w * armDir * CFrame.new(0, spec.ArmLen / 2, 0.02))
					end
				end
				for _, blade in blades do
					if blade.Side == side then
						local root = w * armDir * CFrame.new(0, blade.Root, 0)
						local cf = CFrame.new(root.Position) * w.Rotation
							* rotZ(side, blade.Angle + lift * 0.6)
							* CFrame.new(0, blade.Length / 2 - pad + blade.Shift, blade.Layer)
						place(blade.Part, cf)
						for _, extra in blade.Extra do
							place(extra.Part, cf * extra.Offset)
						end
					end
				end
			end
		end,
	}
end

----------------------------------------------------------------------------------------------------
-- Back: cape
----------------------------------------------------------------------------------------------------

-- Vertical strips of cloth hung from the collar, fanning out towards the hem (so the cape flares without steps),
-- each a chain of rows that drapes and flutters on its own. Alternate strips are pleated (turned and set back a
-- little) so the cloth reads as folds. Every row keeps clear of the body (bodyProfile), however it swings.
local CAPE_STRIPS = 7
local CAPE_HALF = 3
local CAPE_ROWS = 6
local CAPE_ROW = 0.56
local CAPE_TOP_W = 1.2
local CAPE_HEM_W = 2.1
local CAPE_TOP = Vector3.new(0, 0.48, BACK + 0.04)

-- How far behind the chest bone each hero's back reaches, sampled once per body by raycasting its collision hull
-- from behind (every CLEAR_STEP studs below the cape's top). Falls back to a robed figure.
local CLEAR_STEP = 0.3
local CLEAR_SAMPLES = 15
local CLEAR_FALLBACK = { 0.44, 0.45, 0.47, 0.58, 0.7, 0.77, 0.81, 0.83, 0.84, 0.86, 0.87, 0.89, 0.92, 0.95, 0.95 }
local profiles: { [Model]: { number } } = setmetatable({}, { __mode = "k" }) :: any

local function bodyProfile(model: Model?, F: CFrame): { number }
	if not model then
		return CLEAR_FALLBACK
	end
	local cached = profiles[model]
	if cached then
		return cached
	end
	local body = model:FindFirstChild("HeroBody")
	if not body then
		return CLEAR_FALLBACK
	end
	local parts = {}
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			table.insert(parts, d)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = parts
	for _, part in parts do
		part.CanQuery = true
	end
	local out = {}
	for i = 1, CLEAR_SAMPLES do
		local y = CAPE_TOP.Y - (i - 1) * CLEAR_STEP
		local deepest = -math.huge
		for _, x in { -0.25, 0, 0.25 } do
			local hit = workspace:Raycast(F * Vector3.new(x, y, 5), F:VectorToWorldSpace(Vector3.new(0, 0, -10)), params)
			if hit then
				deepest = math.max(deepest, F:PointToObjectSpace(hit.Position).Z)
			end
		end
		out[i] = if deepest > -math.huge then deepest else (out[i - 1] or CLEAR_FALLBACK[i])
	end
	for _, part in parts do
		part.CanQuery = false
	end
	-- a cape never tucks back in under a bulge it already cleared
	for i = 2, CLEAR_SAMPLES do
		out[i] = math.max(out[i], out[i - 1] - 0.05)
	end
	profiles[model] = out
	return out
end

local function capeClear(profile: { number }, drop: number): number
	local f = math.clamp(drop / CLEAR_STEP, 0, CLEAR_SAMPLES - 1) + 1
	local i = math.floor(f)
	local z = profile[math.min(i + 1, CLEAR_SAMPLES)] or profile[i]
	return math.max(profile[i], z) + 0.07 -- the larger of the two samples around it, plus the cloth's thickness
end

local function buildCape(folder: Instance, def: any)
	local c = def.Colors
	local hemNeon = def.Fx == "Glow" or def.Fx == "Embers" or def.Fx == "Stars"
	local trimMaterial = if hemNeon then Enum.Material.Neon elseif def.Fx == "Gold" then Enum.Material.Metal else Enum.Material.Fabric
	local fold = c.Main:Lerp(BLACK, 0.22)
	local strips = {}
	for k = -CAPE_HALF, CAPE_HALF do
		local strip = { K = k, Segs = {}, Angles = {}, Yaw = if k % 2 == 0 then 0.14 else -0.14, Back = if k % 2 == 0 then 0.04 else 0 }
		for i = 1, CAPE_ROWS do
			local t = (i - 0.5) / CAPE_ROWS
			local width = (CAPE_TOP_W + (CAPE_HEM_W - CAPE_TOP_W) * t) / CAPE_STRIPS + 0.05
			local seg = newPart(folder, {
				Size = Vector3.new(width, CAPE_ROW + 0.07, 0.05),
				Color = if k % 2 == 0 then c.Main else fold:Lerp(c.Main, 0.4),
				Material = Enum.Material.Fabric,
			})
			strip.Segs[i] = seg
			strip.Angles[i] = 0.12
			if def.Fx == "Stars" and i >= 2 then
				sparkEmitter(seg, c.Glow, 1.2, { Size = nums(0.22, 0), Speed = NumberRange.new(0.1, 0.4), Lifetime = NumberRange.new(1, 1.6) })
			end
		end
		strip.Hem = newPart(folder, {
			Size = Vector3.new(CAPE_HEM_W / CAPE_STRIPS + 0.07, 0.14, 0.1),
			Color = c.Accent,
			Material = trimMaterial,
		})
		if def.Fx == "Embers" and k % 2 == 0 then
			sparkEmitter(strip.Hem, c.Glow, 6, { Acceleration = Vector3.new(0, 2.5, 0), Size = nums(0.22, 0), Speed = NumberRange.new(0.2, 0.8) })
		end
		if math.abs(k) == CAPE_HALF then
			strip.Trim = {}
			for i = 1, CAPE_ROWS do
				strip.Trim[i] = newPart(folder, {
					Size = Vector3.new(0.09, CAPE_ROW + 0.07, 0.08),
					Color = c.Accent,
					Material = trimMaterial,
				})
			end
		end
		table.insert(strips, strip)
	end
	local clasps = {}
	for _, side in { 1, -1 } do
		local clasp = newPart(folder, {
			Ellipsoid = true,
			Size = Vector3.new(0.3, 0.3, 0.2),
			Color = if def.Fx == "Gold" or def.Fx == nil then Color3.fromRGB(240, 196, 92) else c.Accent,
			Material = if hemNeon then Enum.Material.Neon else Enum.Material.Metal,
		})
		table.insert(clasps, { Part = clasp, X = side * 0.42 })
	end
	local spread = (CAPE_HEM_W - CAPE_TOP_W) / CAPE_STRIPS / (CAPE_ROWS * CAPE_ROW) -- sideways drift per stud of length
	local wave = 0 -- accumulated ripple phase
	return {
		Update = function(ctx)
			local run = math.clamp(ctx.Speed / 18, 0, 1)
			wave += ctx.Dt * (2 + run * 4)
			local k = 1 - math.exp(-ctx.Dt * 7)
			local profile = bodyProfile(ctx.Model, ctx.F)
			for _, strip in strips do
				local p = CAPE_TOP + Vector3.new(strip.K * CAPE_TOP_W / CAPE_STRIPS, 0, strip.Back)
				local prev = -math.huge
				local dx = strip.K * spread
				for i, seg in strip.Segs do
					local target = 0.08 + i * 0.025 + run * (0.22 + 0.13 * i)
						+ math.sin(wave + i * 0.9 + strip.K * 0.45) * (0.015 + 0.04 * run) * i
					local angle = strip.Angles[i] + (target - strip.Angles[i]) * k
					-- keep clear of the body
					local endDrop = CAPE_TOP.Y - (p.Y - math.cos(angle) * CAPE_ROW)
					local need = capeClear(profile, endDrop) + strip.Back
					if p.Z + math.sin(angle) * CAPE_ROW < need then
						angle = math.asin(math.clamp((need - p.Z) / CAPE_ROW, -1, 1))
					end
					-- cloth flares out as it falls: never fold back in under the row above
					angle = math.max(angle, prev - 0.02)
					prev = angle
					strip.Angles[i] = angle
					local dir = Vector3.new(dx, -math.cos(angle), math.sin(angle)).Unit
					local up = -dir
					local right = (Vector3.xAxis - up * Vector3.xAxis:Dot(up)).Unit
					local cf = ctx.F * CFrame.fromMatrix(p + dir * (CAPE_ROW / 2), right, up) * CFrame.Angles(0, strip.Yaw, 0)
					place(seg, cf)
					if strip.Trim then
						local side = if strip.K > 0 then 1 else -1
						place(strip.Trim[i], cf * CFrame.new(side * (seg.Size.X / 2 - 0.03), 0, 0.02))
					end
					p += dir * CAPE_ROW
					if i == #strip.Segs then
						place(strip.Hem, cf * CFrame.new(0, -CAPE_ROW / 2, 0.01))
					end
				end
			end
			for _, clasp in clasps do
				place(clasp.Part, ctx.F * CFrame.new(clasp.X, CAPE_TOP.Y, CAPE_TOP.Z - 0.08))
			end
		end,
	}
end

-- Cloth capes: a skinned sheet (assets/cape/build_cape.py: ~1k triangles, two-sided, trim as its own mesh) hung on
-- a 7 x 9 grid of bones that a small Verlet cloth moves every frame. The top row rides the shoulders; the rest falls
-- under gravity, drags in the air (so it streams back at a run), flutters, holds together through stretch, shear and
-- bend links, and is pushed out of the body (bodyProfile) and above the ground. Each bone takes the frame of the
-- cloth around its particle, so the folds baked into the mesh turn with the cloth and the shading follows.
-- Needs ReplicatedStorage.CosmeticMeshes.ClothCape (falls back to the strip cape above without it).
local CLOTH_GRAVITY = Vector3.new(0, -38, 0)
local CLOTH_AIR = 2.6 -- drag per second on the cloth's own velocity
local CLOTH_DAMP = 0.012
local CLOTH_ITER = 6
local CLOTH_STEP = 1 / 60
local CLOTH_HALF_W = 0.95 -- body half-width that the back profile applies across at the shoulders ...
local CLOTH_HALF_FLARE = 0.2 -- ... widening per stud of drop (robes and legs spread)

local function clothTemplate(): Model?
	local folder = ReplicatedStorage:FindFirstChild("CosmeticMeshes")
	local t = folder and folder:FindFirstChild("ClothCape")
	return if t and t:IsA("Model") then t else nil
end

local function buildClothCape(folder: Instance, def: any, template: Model)
	local c = def.Colors
	local hemNeon = def.Fx == "Glow" or def.Fx == "Embers" or def.Fx == "Stars"
	local model = template:Clone()
	local parts: { BasePart } = {}
	local cloth: MeshPart? = nil
	for _, d in model:GetDescendants() do
		if d:IsA("PackageLink") or d:IsA("AnimationController") then
			d:Destroy()
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			-- only the rig's root (which holds the bones) is anchored; the meshes hang off it on their import joints,
			-- which skinning needs to find the bones
			d.Anchored = not d:IsA("MeshPart")
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			d.Massless = true
			table.insert(parts, d)
		end
		if d:IsA("MeshPart") then
			if string.find(d.Name, "Trim") then
				d.Color = c.Accent
				d.Material = if hemNeon then Enum.Material.Neon elseif def.Fx == "Gold" then Enum.Material.Metal else Enum.Material.Fabric
			else
				d.Color = c.Main
				d.Material = Enum.Material.Fabric
				cloth = d
			end
		elseif d:IsA("BasePart") then
			d.Transparency = 1 -- the rig's root part, which holds the bones
		end
	end
	assert(cloth, "ClothCape has no cloth mesh")
	local rel: { [BasePart]: CFrame } = {}
	for _, part in parts do
		rel[part] = cloth.CFrame:ToObjectSpace(part.CFrame)
	end
	-- the bone grid (every mesh's own copy of a bone moves with it)
	local grid: { { { Bone } } } = {}
	local rows, cols = 0, 0
	for _, d in model:GetDescendants() do
		if d:IsA("Bone") then
			local r, k = string.match(d.Name, "^B_(%d+)_(%d+)$")
			if r then
				local ri, ci = tonumber(r) :: number + 1, tonumber(k) :: number + 1
				grid[ri] = grid[ri] or {}
				grid[ri][ci] = grid[ri][ci] or {}
				table.insert(grid[ri][ci], d)
				rows, cols = math.max(rows, ri), math.max(cols, ci)
			end
		end
	end
	assert(rows >= 3 and cols >= 3, "ClothCape has no bone grid")
	-- rest layout, measured from the bones in the cloth part's space
	local base = cloth.CFrame
	local function restOf(r: number, k: number): Vector3
		return base:PointToObjectSpace(grid[r][k][1].WorldPosition)
	end
	local mid = (cols + 1) // 2
	local top = restOf(1, mid)
	local across = (restOf(1, cols) - restOf(1, 1)).Unit
	local down = (restOf(rows, mid) - top).Unit
	down = (down - across * down:Dot(across)).Unit
	local sheetTop = CFrame.fromMatrix(top, across, -down)
	local P, Prev, Rest = {}, {}, {}
	local offsets: { [Bone]: CFrame } = {}
	for r = 1, rows do
		P[r], Prev[r], Rest[r] = {}, {}, {}
		for k = 1, cols do
			local q = restOf(r, k) - top
			Rest[r][k] = Vector3.new(q:Dot(across), -q:Dot(down), 0) -- in the sheet's frame: x across, y up
			local sheetRest = CFrame.fromMatrix(restOf(r, k), across, -down)
			for _, bone in grid[r][k] do
				offsets[bone] = sheetRest:Inverse() * base:ToObjectSpace(bone.WorldCFrame)
			end
		end
	end
	local links: { { any } } = {}
	local function link(r1, k1, r2, k2, stiff)
		if r2 >= 1 and r2 <= rows and k2 >= 1 and k2 <= cols then
			table.insert(links, { r1, k1, r2, k2, (Rest[r1][k1] - Rest[r2][k2]).Magnitude, stiff })
		end
	end
	for r = 1, rows do
		for k = 1, cols do
			link(r, k, r, k + 1, 1)
			link(r, k, r + 1, k, 1)
			link(r, k, r + 1, k + 1, 0.5)
			link(r, k, r + 1, k - 1, 0.5)
			link(r, k, r + 2, k, 0.35)
			link(r, k, r, k + 2, 0.6)
			link(r, k, r, k + 3, 0.35)
		end
	end
	-- trim, sparkle and clasps
	if def.Fx == "Stars" then
		for r = 3, rows, 2 do
			for k = 2, cols - 1, 2 do
				sparkEmitter(grid[r][k][1], c.Glow, 0.5, { Size = nums(0.22, 0), Speed = NumberRange.new(0.1, 0.4), Lifetime = NumberRange.new(1, 1.6) })
			end
		end
	elseif def.Fx == "Embers" then
		for k = 1, cols, 2 do
			sparkEmitter(grid[rows][k][1], c.Glow, 5, { Acceleration = Vector3.new(0, 2.5, 0), Size = nums(0.22, 0), Speed = NumberRange.new(0.2, 0.8) })
		end
	end
	local clasps = {}
	for _, side in { 1, -1 } do
		local clasp = newPart(folder, {
			Ellipsoid = true,
			Size = Vector3.new(0.3, 0.3, 0.2),
			Color = if def.Fx == "Gold" or def.Fx == nil then Color3.fromRGB(240, 196, 92) else c.Accent,
			Material = if hemNeon then Enum.Material.Neon else Enum.Material.Metal,
		})
		table.insert(clasps, { Part = clasp, X = side * 0.42 })
	end
	model.Parent = folder

	local started = false
	local lastTop = Vector3.zero
	local acc = 0
	local function anchorAt(F: CFrame, r: number, k: number): Vector3
		local q = Rest[r][k]
		return F * (CAPE_TOP + Vector3.new(q.X, q.Y, 0))
	end
	local function reset(F: CFrame)
		for r = 1, rows do
			for k = 1, cols do
				local q = Rest[r][k]
				local p = F * (CAPE_TOP + Vector3.new(q.X, q.Y, 0.05 + 0.08 * (r - 1) / (rows - 1)))
				P[r][k], Prev[r][k] = p, p
			end
		end
	end
	local flutterT = 0 -- accumulated flutter time (scaled by the run, so a speed change can't jump it)
	local function simulate(ctx, h: number)
		local F = ctx.F
		local profile = bodyProfile(ctx.Model, F)
		local back = F.LookVector * -1
		local run = math.clamp(ctx.Speed / 18, 0, 1)
		flutterT += h * (1.2 + run * 2.5)
		local h2 = h * h
		for r = 2, rows do
			for k = 1, cols do
				local p, q = P[r][k], Prev[r][k]
				local vel = (p - q) / h
				local flutter = back * (math.noise(k * 0.37, r * 0.29, flutterT) * (2 + 10 * run) * (r / rows))
				local a = CLOTH_GRAVITY - vel * CLOTH_AIR + flutter
				Prev[r][k] = p
				P[r][k] = p + (p - q) * (1 - CLOTH_DAMP) + a * h2
			end
		end
		for k = 1, cols do
			local p = anchorAt(F, 1, k)
			P[1][k], Prev[1][k] = p, p
		end
		local floor = ctx.Feet.Y + 0.08
		for _ = 1, CLOTH_ITER do
			for _, l in links do
				local r1, k1, r2, k2 = l[1], l[2], l[3], l[4]
				local a, b = P[r1][k1], P[r2][k2]
				local d = b - a
				local len = d.Magnitude
				if len > 1e-6 then
					local diff = (len - l[5]) / len * l[6]
					if r1 == 1 then
						P[r2][k2] = b - d * diff
					elseif r2 == 1 then
						P[r1][k1] = a + d * diff
					else
						P[r1][k1] = a + d * (diff * 0.5)
						P[r2][k2] = b - d * (diff * 0.5)
					end
				end
			end
			-- out of the body, above the ground
			for r = 2, rows do
				for k = 1, cols do
					local p = P[r][k]
					local lp = F:PointToObjectSpace(p)
					local drop = CAPE_TOP.Y - lp.Y
					if math.abs(lp.X) < CLOTH_HALF_W + CLOTH_HALF_FLARE * math.max(drop, 0) and drop > -0.3 then
						-- extra room toward the hem: robes flare and swing past their collision hull there
						local need = capeClear(profile, math.max(drop, 0)) + 0.04 + 0.06 * math.max(drop, 0)
						if lp.Z < need then
							p = F * Vector3.new(lp.X, lp.Y, need)
						end
					end
					if p.Y < floor then
						p = Vector3.new(p.X, floor, p.Z)
					end
					P[r][k] = p
				end
			end
		end
	end
	return {
		Update = function(ctx)
			local F = ctx.F
			local topNow = F * CAPE_TOP
			if not started or (topNow - lastTop).Magnitude > 6 then
				started = true
				reset(F)
				acc = 0
			end
			lastTop = topNow
			acc = math.min(acc + ctx.Dt, CLOTH_STEP * 3)
			while acc >= CLOTH_STEP do
				simulate(ctx, CLOTH_STEP)
				acc -= CLOTH_STEP
			end
			-- the parts follow the shoulders first (bones are set relative to them)
			local partCF = F * CFrame.new(CAPE_TOP) * sheetTop:Inverse()
			for _, part in parts do
				if part.Anchored then
					part.CFrame = partCF * rel[part]
				end
			end
			for r = 1, rows do
				for k = 1, cols do
					local p = P[r][k]
					local ka, kb = math.max(k - 1, 1), math.min(k + 1, cols)
					local ra, rb = math.max(r - 1, 1), math.min(r + 1, rows)
					local up = (P[ra][k] - P[rb][k])
					up = if up.Magnitude > 1e-4 then up.Unit else Vector3.yAxis
					local right = P[r][kb] - P[r][ka]
					right -= up * right:Dot(up)
					right = if right.Magnitude > 1e-4 then right.Unit else F.RightVector
					local frame = CFrame.fromMatrix(p, right, up)
					for _, bone in grid[r][k] do
						bone.WorldCFrame = frame * offsets[bone]
					end
				end
			end
			for _, clasp in clasps do
				place(clasp.Part, F * CFrame.new(clasp.X, CAPE_TOP.Y, CAPE_TOP.Z - 0.08))
			end
		end,
	}
end

----------------------------------------------------------------------------------------------------
-- Auras
----------------------------------------------------------------------------------------------------

local function ringBeams(part: BasePart, radius: number, color: Color3, width: number): { Beam }
	local axis = CFrame.fromMatrix(Vector3.zero, Vector3.zAxis, Vector3.yAxis) -- Attachment.Axis (its X) along +Z
	local a0 = attachment(part, CFrame.new(-radius, 0, 0) * axis)
	local a1 = attachment(part, CFrame.new(radius, 0, 0) * axis)
	local k = radius * 4 / 3
	local beams = {}
	for _, sign in { 1, -1 } do
		local beam = Instance.new("Beam")
		beam.Attachment0 = a0
		beam.Attachment1 = a1
		beam.CurveSize0 = sign * k
		beam.CurveSize1 = -sign * k
		beam.Segments = 24
		beam.Width0 = width
		beam.Width1 = width
		beam.FaceCamera = true
		beam.LightEmission = 1
		beam.Brightness = 2
		beam.Color = colors(color)
		beam.Transparency = nums(0.05)
		beam.Parent = part
		table.insert(beams, beam)
	end
	return beams
end

local function buildAura(folder: Instance, def: any)
	local c = def.Colors
	local style = def.Style
	if style == "Halo" then
		local holder = anchor(folder)
		ringBeams(holder, 0.62, c.Main, 0.2)
		ringBeams(holder, 0.62, c.Accent, 0.07)
		local light = Instance.new("PointLight")
		light.Color = c.Glow
		light.Range = 7
		light.Brightness = 0.8
		light.Parent = holder
		sparkEmitter(holder, c.Accent, 2, { Size = nums(0.25, 0), Speed = NumberRange.new(0.1, 0.3) })
		return {
			Update = function(ctx)
				local pos = ctx.Head + Vector3.new(0, 1.05 + math.sin(ctx.T * 1.6) * 0.06, 0)
				place(holder, CFrame.new(pos) * ctx.F.Rotation * CFrame.Angles(math.rad(-14), 0, 0))
			end,
		}
	elseif style == "Wisps" then
		local wisps = {}
		for i = 1, 3 do
			local orb = newPart(folder, { Ellipsoid = true, Size = Vector3.new(0.42, 0.42, 0.42), Color = c.Main, Material = Enum.Material.Neon })
			local a0 = attachment(orb, CFrame.new(0, 0.12, 0))
			local a1 = attachment(orb, CFrame.new(0, -0.12, 0))
			local trail = Instance.new("Trail")
			trail.Attachment0 = a0
			trail.Attachment1 = a1
			trail.Lifetime = 0.55
			trail.LightEmission = 1
			trail.Color = colors(c.Main, c.Accent)
			trail.Transparency = nums(0.2, 1)
			trail.WidthScale = nums(1, 0)
			trail.FaceCamera = true
			trail.Parent = orb
			table.insert(wisps, orb)
		end
		return {
			Update = function(ctx)
				for i, orb in wisps do
					local a = ctx.T * 1.5 + i * (math.pi * 2 / 3)
					local pos = ctx.Chest + Vector3.new(math.cos(a) * 1.9, 0.2 + math.sin(ctx.T * 2.2 + i * 2) * 0.45, math.sin(a) * 1.9)
					place(orb, CFrame.new(pos))
				end
			end,
		}
	elseif style == "Petals" or style == "Snow" then
		local snow = style == "Snow"
		local holder = anchor(folder, Vector3.new(4.2, 0.2, 4.2))
		emitter(holder, {
			Texture = TEX.Circle,
			LightEmission = if snow then 0.4 else 0.3,
			Color = colors(c.Main, c.Accent),
			Rate = if snow then 22 else 16,
			Lifetime = NumberRange.new(2.4, 3.2),
			Speed = NumberRange.new(0.5, 1),
			EmissionDirection = Enum.NormalId.Bottom,
			Acceleration = if snow then Vector3.new(0.3, -2.2, 0) else Vector3.new(0.6, -2, 0.3),
			Drag = 0.6,
			Rotation = NumberRange.new(0, 360),
			RotSpeed = NumberRange.new(-200, 200),
			Squash = if snow then nums(0) else nums(0.45),
			Size = if snow then nums(0.085) else nums(0.11),
			Transparency = nums(0, 0, 1),
		})
		if not snow then
			-- a few glinting motes among the petals
			sparkEmitter(holder, c.Accent, 3, { Lifetime = NumberRange.new(2, 3), Speed = NumberRange.new(0.2, 0.5), EmissionDirection = Enum.NormalId.Bottom, Acceleration = Vector3.new(0.3, -0.6, 0), Size = nums(0.2, 0) })
		end
		return {
			Update = function(ctx)
				place(holder, CFrame.new(ctx.Head + Vector3.new(0, 2.2, 0)))
			end,
		}
	elseif style == "Embers" then
		local holder = anchor(folder, Vector3.new(2.4, 0.3, 2.4))
		sparkEmitter(holder, c.Main, 30, {
			Lifetime = NumberRange.new(1.2, 2),
			Speed = NumberRange.new(1.5, 3.4),
			SpreadAngle = Vector2.new(22, 22),
			EmissionDirection = Enum.NormalId.Top,
			Size = nums(0.36, 0),
			Color = colors(c.Accent, c.Main),
		})
		emitter(holder, {
			Texture = TEX.Fire,
			Color = colors(c.Accent, c.Main),
			Rate = 12,
			Lifetime = NumberRange.new(0.5, 0.9),
			Speed = NumberRange.new(0.8, 1.6),
			EmissionDirection = Enum.NormalId.Top,
			Size = nums(0.9, 0),
			Transparency = nums(0.35, 1),
		})
		-- a smouldering ring on the ground
		local ring = anchor(folder, Vector3.new(3, 0.2, 3))
		ringBeams(ring, 1.35, c.Main, 0.3)
		ringBeams(ring, 1.35, c.Accent, 0.08)
		local light = Instance.new("PointLight")
		light.Color = c.Glow
		light.Range = 8
		light.Brightness = 1
		light.Parent = ring
		return {
			Update = function(ctx)
				place(holder, CFrame.new(ctx.Feet + Vector3.new(0, 0.6, 0)))
				place(ring, CFrame.new(ctx.Feet + Vector3.new(0, 0.12, 0)))
				light.Brightness = 0.8 + math.sin(ctx.T * 7) * 0.15 + math.sin(ctx.T * 13) * 0.1
			end,
		}
	elseif style == "Storm" then
		local holder = anchor(folder, Vector3.new(2.2, 2.6, 2.2))
		sparkEmitter(holder, c.Main, 12, {
			Lifetime = NumberRange.new(0.1, 0.25),
			Speed = NumberRange.new(0, 0.2),
			Size = nums(0.7, 0),
			Color = colors(c.Accent, c.Main),
		})
		local points = {}
		for _ = 1, 4 do
			table.insert(points, attachment(holder, CFrame.new()))
		end
		local arcs = {}
		for i = 1, 2 do
			local beam = Instance.new("Beam")
			beam.Attachment0 = points[i * 2 - 1]
			beam.Attachment1 = points[i * 2]
			beam.Segments = 6
			beam.Width0 = 0.18
			beam.Width1 = 0.06
			beam.FaceCamera = true
			beam.LightEmission = 1
			beam.Brightness = 4
			beam.Color = colors(c.Accent, c.Main)
			beam.Transparency = nums(0)
			beam.Parent = holder
			table.insert(arcs, beam)
		end
		local light = Instance.new("PointLight")
		light.Color = c.Glow
		light.Range = 8
		light.Brightness = 0
		light.Parent = holder
		-- the crown: a crackling ring over the head, never quite still
		local crown = anchor(folder, Vector3.new(1.2, 0.2, 1.2))
		local crownBeams = ringBeams(crown, 0.48, c.Main, 0.06)
		local spikes = {}
		for i = 1, 9 do
			local tall = if i % 2 == 0 then 0.5 else 0.32
			local spike = newPart(folder, { Ellipsoid = true, Size = Vector3.new(0.1, tall, 0.1), Color = if i % 2 == 0 then c.Accent else c.Main, Material = Enum.Material.Neon })
			table.insert(spikes, { Part = spike, Angle = (i - 1) / 9 * math.pi * 2, Tall = tall })
		end
		sparkEmitter(crown, c.Accent, 16, {
			Lifetime = NumberRange.new(0.15, 0.35),
			Speed = NumberRange.new(0.5, 1.6),
			Size = nums(0.3, 0),
			Color = colors(c.Accent, c.Main),
		})
		local nextFlicker = 0
		local rng = Random.new()
		return {
			Update = function(ctx)
				place(holder, CFrame.new(ctx.Chest))
				local crownCf = CFrame.new(ctx.Head + Vector3.new(0, 0.9, 0)) * ctx.F.Rotation * CFrame.Angles(math.rad(-10), ctx.T * 0.8, 0)
				place(crown, crownCf)
				for _, spike in spikes do
					local jitter = math.sin(ctx.T * 31 + spike.Angle * 5) * 0.03
					place(spike.Part, crownCf * CFrame.Angles(0, spike.Angle, 0) * CFrame.new(0.48, spike.Tall / 2 - 0.05 + jitter, 0) * CFrame.Angles(0, 0, math.rad(-14)))
				end
				if ctx.T >= nextFlicker then
					for _, beam in crownBeams do
						beam.Transparency = nums(rng:NextNumber(0, 0.35))
					end
					nextFlicker = ctx.T + rng:NextNumber(0.06, 0.14)
					local on = rng:NextNumber() < 0.75
					for _, a in points do
						local ang = rng:NextNumber(0, math.pi * 2)
						a.Position = Vector3.new(math.cos(ang) * 1.1, rng:NextNumber(-0.6, 1.4), math.sin(ang) * 1.1)
					end
					for _, beam in arcs do
						beam.Enabled = on and rng:NextNumber() < 0.8
						beam.CurveSize0 = rng:NextNumber(-1.2, 1.2)
						beam.CurveSize1 = rng:NextNumber(-1.2, 1.2)
					end
					light.Brightness = if on then 1.2 else 0
				end
			end,
		}
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Weapon trails
----------------------------------------------------------------------------------------------------

local RAINBOW = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 110)),
	ColorSequenceKeypoint.new(0.2, Color3.fromRGB(255, 170, 60)),
	ColorSequenceKeypoint.new(0.4, Color3.fromRGB(255, 240, 90)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(90, 240, 140)),
	ColorSequenceKeypoint.new(0.8, Color3.fromRGB(80, 170, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 110, 255)),
})

-- Each hero's weapon in its Weapon bone's space (studs), measured from the vertices skinned to that bone in
-- vfx/Roblox/HeroBodies*.glb (x and z negated: those glbs are written turned half round, see mob_to_roblox.py): a Line (blade, haft or staff: A near the grip -> B the tip) or a Ring (chakram,
-- fan: centre C, plane normal N, an in-plane axis U, radius R). Trails follow this shape; heroes not listed get a
-- generic blade.
local V = Vector3.new
local WEAPON_SHAPES: { [string]: any } = {
	Ariadne = { Kind = "Ring", C = V(0.261, 0.495, -0.112), N = V(0.034, 0.18, 0.983), U = V(-0.695, -0.702, 0.152), R = 0.573 },
	Bront = { Kind = "Line", A = V(0.062, 0.187, 0), B = V(0.242, 2.415, 0) },
	Khepri = { Kind = "Line", A = V(0, 0.364, 0), B = V(0, 3.365, 0) },
	Liora = { Kind = "Line", A = V(0, 0.06, 0.309), B = V(0, 0.06, 0.712) },
	Maren = { Kind = "Line", A = V(0, 0.024, 0.248), B = V(0, 0.149, 0.745) },
	Nyx = { Kind = "Line", A = V(0.006, 0.163, 0), B = V(0.041, 1.197, 0) },
	Oren = { Kind = "Line", A = V(0.028, 0.599, 0), B = V(0.146, 2.64, 0) },
	Ostra = { Kind = "Line", A = V(0.09, 0.173, -0.041), B = V(0.704, 1.349, -0.322) },
	Plutus = { Kind = "Line", A = V(0.061, 0.117, -0.028), B = V(1.969, 3.774, -0.9) },
	Skadi = { Kind = "Line", A = V(-0.177, -0.447, 0.031), B = V(1.442, 3.648, -0.25) },
	Tamamo = { Kind = "Ring", C = V(0, 0.322, 0), N = V(0, 0, 1), U = V(1, 0, 0), R = 0.379 },
	Thessa = { Kind = "Line", A = V(-0.014, -0.026, 0.006), B = V(1.72, 3.297, -0.786) },
	Vex = { Kind = "Line", A = V(0.05, 0.099, 0.01), B = V(0.077, 1.314, 0.054) },
}
local DEFAULT_WEAPON = { Kind = "Line", A = V(0, 0.35, 0), B = V(0, 1.9, 0) }

local function buildTrail(folder: Instance, def: any)
	local c = def.Colors
	local style = def.Style
	local holder = anchor(folder)
	local dark = style == "Ribbon" and c.Main.R + c.Main.G + c.Main.B < 0.9 -- Umbral: a smear, not a light
	local life = if style == "Spark" then 0.16 else 0.22
	local core = if style == "Prism" then RAINBOW else colors(c.Accent, c.Main)
	-- points the swing effects hang from (moved to fit the weapon)
	local mid = attachment(holder, CFrame.new(0, 1.1, 0))
	local tip = attachment(holder, CFrame.new(0, 1.9, 0))

	local trails: { Trail } = {}
	local built: { Instance } = {}
	local trailsOn = false
	local function addTrail(a0: Attachment, a1: Attachment, props)
		local trail = Instance.new("Trail")
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.MinLength = 0
		trail.FaceCamera = false
		trail.Enabled = trailsOn
		for key, value in props do
			(trail :: any)[key] = value
		end
		trail.Parent = holder
		table.insert(trails, trail)
		table.insert(built, trail)
		return trail
	end
	local function point(cf: CFrame): Attachment
		local a = attachment(holder, cf)
		table.insert(built, a)
		return a
	end
	-- one swept band between two points: the bright edge, and the same streak wider and longer-lived as afterglow
	local function band(a0: Attachment, a1: Attachment, scale: number)
		addTrail(a0, a1, {
			Texture = TEX.Streak, TextureMode = Enum.TextureMode.Stretch, TextureLength = 1,
			Lifetime = life * scale,
			LightEmission = if dark then 0.15 else 0.85,
			Brightness = if dark then 1 else 2,
			Color = core,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.15),
				NumberSequenceKeypoint.new(0.3, 0.55),
				NumberSequenceKeypoint.new(1, 1),
			}),
			WidthScale = nums(1, 0.15),
		})
		addTrail(a0, a1, {
			Texture = TEX.Streak, TextureMode = Enum.TextureMode.Stretch, TextureLength = 1,
			Lifetime = life * 1.8 * scale,
			LightEmission = if dark then 0 else 0.6,
			Brightness = 1.2,
			Color = if style == "Prism" then RAINBOW else colors(c.Glow, c.Main),
			Transparency = nums(0.45, 1),
			WidthScale = nums(1, 0.4),
		})
	end
	local function edgeLine(a0: Attachment, a1: Attachment)
		addTrail(a0, a1, {
			Lifetime = life * 0.7, LightEmission = 1, Brightness = 2,
			Color = colors(c.Accent), Transparency = nums(0, 1),
		})
	end
	-- lays the trail out along this hero's weapon
	local function layout(shape: any)
		for _, inst in built do
			inst:Destroy()
		end
		table.clear(built)
		table.clear(trails)
		if shape.Kind == "Ring" then
			-- the rim sweeps: three bands around the ring, so a swing leaves curved arcs, not a blade's slash
			local n, u = shape.N.Unit, shape.U.Unit
			local w = n:Cross(u).Unit
			for i = 0, 2 do
				local t = i * math.pi * 2 / 3
				local dir = u * math.cos(t) + w * math.sin(t)
				local inner = point(CFrame.new(shape.C + dir * shape.R * 0.5))
				local outer = point(CFrame.new(shape.C + dir * shape.R * 1.04))
				band(inner, outer, 1.15)
				if i == 0 then
					edgeLine(outer, point(CFrame.new(shape.C + dir * shape.R * 1.12)))
					tip.CFrame = CFrame.new(shape.C + dir * shape.R)
				end
			end
			mid.CFrame = CFrame.new(shape.C)
		else
			local a, b = shape.A, shape.B
			local along = (b - a).Unit
			local base = point(CFrame.new(a))
			local top = point(CFrame.new(b))
			band(base, top, 1)
			edgeLine(top, point(CFrame.new(b + along * 0.12)))
			mid.CFrame = CFrame.new(a:Lerp(b, 0.5))
			tip.CFrame = CFrame.new(b)
		end
	end
	-- swing effects
	local swingFx: { ParticleEmitter } = {}
	if style == "Fire" then
		table.insert(swingFx, emitter(mid, {
			Texture = TEX.Fire,
			Color = colors(c.Accent, c.Main),
			Rate = 60,
			Lifetime = NumberRange.new(0.25, 0.5),
			Speed = NumberRange.new(0.5, 1.5),
			Acceleration = Vector3.new(0, 4, 0),
			Size = nums(1.1, 0),
			Transparency = nums(0.1, 1),
			Enabled = false,
		}))
		table.insert(swingFx, sparkEmitter(tip, c.Accent, 35, { Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(2, 5), Acceleration = Vector3.new(0, 3, 0), Enabled = false }))
	elseif style == "Spark" then
		table.insert(swingFx, sparkEmitter(tip, c.Accent, 60, { Lifetime = NumberRange.new(0.1, 0.25), Speed = NumberRange.new(3, 7), Size = nums(0.35, 0), Enabled = false }))
		table.insert(swingFx, sparkEmitter(mid, c.Glow, 30, { Lifetime = NumberRange.new(0.1, 0.2), Speed = NumberRange.new(2, 4), Enabled = false }))
	elseif style == "Prism" then
		local fx = sparkEmitter(tip, c.Glow, 40, { Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(1, 3), Size = nums(0.4, 0), Enabled = false })
		fx.Color = RAINBOW
		table.insert(swingFx, fx)
	elseif dark then
		table.insert(swingFx, emitter(mid, {
			Texture = TEX.Smoke,
			Color = colors(c.Main, Color3.new(0, 0, 0)),
			Rate = 40,
			Lifetime = NumberRange.new(0.5, 0.9),
			Speed = NumberRange.new(0.2, 0.6),
			Size = nums(1.2, 2),
			Transparency = nums(0.35, 1),
			Enabled = false,
		}))
	else
		-- Solar, Frost: a dusting of glints in the wake
		table.insert(swingFx, sparkEmitter(tip, c.Glow, 30, { Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(0.3, 1.2), Size = nums(0.3, 0), Enabled = false }))
	end
	-- a faint shimmer on the weapon at rest, so the trail is seen as worn
	local idle = sparkEmitter(tip, c.Glow, 3, { Lifetime = NumberRange.new(0.5, 0.9), Speed = NumberRange.new(0.1, 0.4), Size = nums(0.22, 0) })
	if style == "Prism" then
		idle.Color = RAINBOW
	end

	local linger = 0
	local shown = false
	local shapeFor: string? = nil
	return {
		Update = function(ctx)
			local champ = ctx.Champ or ""
			if champ ~= shapeFor then
				shapeFor = champ
				layout(WEAPON_SHAPES[champ] or DEFAULT_WEAPON)
			end
			local bone = ctx.Weapon
			if bone then
				place(holder, bone.WorldCFrame)
			end
			if ctx.Acting and bone ~= nil then
				linger = 0.18
			else
				linger = math.max(linger - ctx.Dt, 0)
			end
			local on = linger > 0
			if on ~= shown then
				shown = on
				trailsOn = on
				for _, trail in trails do
					trail.Enabled = on
				end
				for _, fx in swingFx do
					fx.Enabled = on
				end
			end
			idle.Enabled = bone ~= nil and not on
		end,
	}
end

----------------------------------------------------------------------------------------------------
-- Footsteps
----------------------------------------------------------------------------------------------------

local STRIDE = 1.9
local PRINT_LIFE = 1.7
local prints: { { Part: BasePart, Born: number, Base: number } } = {}
local printPool: { BasePart } = {}

local function burstEmitter(parent: Instance, def: any): (ParticleEmitter, number)
	local c = def.Colors
	local burst = def.Burst
	if burst == "Petals" then
		return emitter(parent, {
			Texture = TEX.Circle, LightEmission = 0.2, Color = colors(c.Main, c.Accent), Rate = 0,
			Lifetime = NumberRange.new(0.6, 0.9), Speed = NumberRange.new(2, 3.2), SpreadAngle = Vector2.new(50, 50),
			EmissionDirection = Enum.NormalId.Top, Acceleration = Vector3.new(0, -7, 0), Squash = nums(0.9),
			Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-200, 200), Size = nums(0.18),
			Transparency = nums(0, 0, 1),
		}), 3
	elseif burst == "Embers" then
		return sparkEmitter(parent, c.Main, 0, {
			Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(2, 4), SpreadAngle = Vector2.new(35, 35),
			EmissionDirection = Enum.NormalId.Top, Acceleration = Vector3.new(0, 1, 0), Size = nums(0.3, 0),
			Color = colors(c.Accent, c.Main),
		}), 4
	elseif burst == "Frost" then
		return emitter(parent, {
			Texture = TEX.Square, LightEmission = 0.6, Color = colors(c.Accent, c.Main), Rate = 0,
			Lifetime = NumberRange.new(0.4, 0.7), Speed = NumberRange.new(1, 2), SpreadAngle = Vector2.new(80, 80),
			EmissionDirection = Enum.NormalId.Top, Acceleration = Vector3.new(0, -3, 0), Rotation = NumberRange.new(45, 45),
			Size = nums(0.22, 0), Transparency = nums(0, 1),
		}), 4
	elseif burst == "Stars" then
		return sparkEmitter(parent, c.Main, 0, {
			Lifetime = NumberRange.new(0.5, 0.9), Speed = NumberRange.new(0.6, 1.4), SpreadAngle = Vector2.new(60, 60),
			EmissionDirection = Enum.NormalId.Top, Size = nums(0.45, 0), Color = colors(c.Accent, c.Main),
		}), 3
	elseif burst == "Coins" then
		return emitter(parent, {
			Texture = TEX.Circle, LightEmission = 0.5, Color = colors(c.Main, c.Accent), Rate = 0,
			Lifetime = NumberRange.new(0.5, 0.7), Speed = NumberRange.new(3, 4.5), SpreadAngle = Vector2.new(30, 30),
			EmissionDirection = Enum.NormalId.Top, Acceleration = Vector3.new(0, -22, 0), Squash = nums(-0.6, 0.6, -0.6),
			Size = nums(0.22), Transparency = nums(0, 0, 1),
		}), 2
	end
	return sparkEmitter(parent, c.Main, 0), 2
end

-- Water-Strider: every step sends rings across the ground as if it were a pond (a fast tight ring, then a wide slow
-- one), flicks up a few droplets and a glint; standing still, slow rings keep spreading from the feet.
local function rippleKit(parent: Instance, c: any)
	local function ring(size: number, life: number, alpha: number): ParticleEmitter
		return emitter(parent, {
			Texture = TEX.Ring, LightEmission = 0.1, LightInfluence = 0, Brightness = 1.6, Rate = 0,
			Color = colors(Color3.fromRGB(70, 200, 255), Color3.fromRGB(25, 115, 235)),
			Orientation = Enum.ParticleOrientation.VelocityPerpendicular, EmissionDirection = Enum.NormalId.Top,
			Lifetime = NumberRange.new(life), Speed = NumberRange.new(0.01), SpreadAngle = Vector2.new(0, 0),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.35, size * 0.65),
				NumberSequenceKeypoint.new(1, size) }),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, alpha), NumberSequenceKeypoint.new(0.6, 0.55 + alpha * 0.4),
				NumberSequenceKeypoint.new(1, 1) }),
			ZOffset = 0.05,
		})
	end
	local kit = {
		Tight = ring(1.9, 0.55, 0.05),
		Wide = ring(3.6, 1.15, 0.3),
		Drops = emitter(parent, {
			Texture = TEX.Circle, LightEmission = 0.7, Color = colors(c.Accent, c.Main), Rate = 0,
			Lifetime = NumberRange.new(0.35, 0.55), Speed = NumberRange.new(3, 5), SpreadAngle = Vector2.new(28, 28),
			EmissionDirection = Enum.NormalId.Top, Acceleration = Vector3.new(0, -32, 0),
			Size = nums(0.11, 0.06), Transparency = nums(0, 0.2, 1), Squash = nums(-0.5),
		}),
		Glint = sparkEmitter(parent, c.Accent, 0, {
			Lifetime = NumberRange.new(0.25, 0.35), Speed = NumberRange.new(0), Size = nums(0, 0.7, 0),
		}),
	}
	return kit
end

local function buildSteps(folder: Instance, def: any)
	local c = def.Colors
	local holder = anchor(folder, Vector3.new(0.4, 0.1, 0.4))
	local ripple = def.Burst == "Ripple"
	local kit = if ripple then rippleKit(holder, c) else nil
	local burst, count
	if not ripple then
		burst, count = burstEmitter(holder, def)
	end
	local last: Vector3? = nil
	local travelled = 0
	local left = false
	local idle = 0
	return {
		Update = function(ctx)
			local feet = ctx.Feet
			if ctx.Mounted or ctx.Speed < 2 then
				last = feet
				travelled = 0
				if kit and not ctx.Mounted then
					idle -= ctx.Dt
					if idle <= 0 then
						idle = 1.3
						holder.CFrame = CFrame.new(feet + Vector3.new(0, 0.07, 0))
						kit.Wide:Emit(1)
					end
				end
				return
			end
			idle = 0.6
			if last then
				local d = Vector3.new(feet.X - last.X, 0, feet.Z - last.Z).Magnitude
				if d > 8 then
					travelled = 0 -- teleported
				else
					travelled += d
				end
			end
			last = feet
			if travelled < STRIDE then
				return
			end
			travelled = 0
			left = not left
			local fwd = ctx.F.LookVector
			local right = ctx.F.RightVector
			local pos = feet + right * (if left then -0.38 else 0.38) + Vector3.new(0, 0.06, 0)
			local part = table.remove(printPool)
			if not part then
				part = newPart(rootFolder, { Ellipsoid = true, Material = Enum.Material.Neon })
			end
			part.Size = if ripple then Vector3.new(0.34, 0.04, 0.34) else Vector3.new(0.5, 0.05, 0.85)
			part.Color = if ripple then c.Accent else c.Main
			part.Transparency = if ripple then 0.15 else 0.2
			part.CFrame = CFrame.lookAt(pos, pos + fwd)
			part.Parent = rootFolder
			table.insert(prints, { Part = part, Born = ctx.T, Base = part.Transparency })
			holder.CFrame = CFrame.new(pos)
			if kit then
				kit.Tight:Emit(1)
				kit.Drops:Emit(5)
				kit.Glint:Emit(1)
				task.delay(0.16, function()
					if kit.Wide.Parent then
						kit.Wide:Emit(1)
					end
				end)
			else
				burst:Emit(count)
			end
		end,
	}
end

local function fadePrints(now: number)
	for i = #prints, 1, -1 do
		local p = prints[i]
		local age = (now - p.Born) / PRINT_LIFE
		if age >= 1 then
			p.Part.Parent = nil
			table.insert(printPool, p.Part)
			table.remove(prints, i)
		elseif age > 0.4 then
			p.Part.Transparency = p.Base + (1 - p.Base) * ((age - 0.4) / 0.6)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Heroes
----------------------------------------------------------------------------------------------------

type SlotObj = { Id: string, Folder: Folder, Obj: any }
type Hero = { Folder: Folder, Slots: { [string]: SlotObj }, Shown: boolean }

local heroes: { [Player]: Hero } = {}
local ctx: any = {}

local function build(slot: string, def: any, folder: Folder): any
	if slot == "Back" then
		if def.Style == "Cape" then
			local template = clothTemplate()
			return if template then buildClothCape(folder, def, template) else buildCape(folder, def)
		end
		return buildWings(folder, def)
	elseif slot == "Aura" then
		return buildAura(folder, def)
	elseif slot == "Trail" then
		return buildTrail(folder, def)
	elseif slot == "Steps" then
		return buildSteps(folder, def)
	end
	return nil
end

local slotAttribute: { [string]: string } = {} -- slot -> "Cos_<slot>" (asked per player per frame: no string building)

local function wanted(p: Player, slot: string): string?
	if p == player then
		local over = preview[slot]
		if over == false then
			return nil
		elseif over then
			return over
		end
	end
	local attribute = slotAttribute[slot]
	if not attribute then
		attribute = "Cos_" .. slot
		slotAttribute[slot] = attribute
	end
	local id = p:GetAttribute(attribute)
	return if typeof(id) == "string" and Cosmetics.Get(id) then id else nil
end

local function release(p: Player)
	local hero = heroes[p]
	if hero then
		heroes[p] = nil
		hero.Folder:Destroy()
	end
end

local function setShown(hero: Hero, shown: boolean)
	if hero.Shown ~= shown then
		hero.Shown = shown
		hero.Folder.Parent = if shown then rootFolder else nil
	end
end

local lastClock = os.clock()

local function step()
	local now = os.clock()
	local dt = math.clamp(now - lastClock, 0, 0.1)
	lastClock = now
	local camera = workspace.CurrentCamera
	local camPos = camera and camera.CFrame.Position or Vector3.zero
	for _, p in Players:GetPlayers() do
		local model = p.Character
		local hero = heroes[p]
		local any = false
		for _, slot in Cosmetics.Slots do
			if wanted(p, slot) then
				any = true
				break
			end
		end
		-- no cosmetics worn (the usual case): skip reading the body's look at all
		local look = if any and model then HeroBody.Look(model) else nil
		if not any or not look then
			if hero then
				setShown(hero, false)
				if not any then
					release(p)
				end
			end
			continue
		end
		if not hero then
			local folder = Instance.new("Folder")
			folder.Name = p.Name
			hero = { Folder = folder, Slots = {}, Shown = false }
			heroes[p] = hero
		end
		local h = hero :: Hero
		-- (re)build changed slots
		for _, slot in Cosmetics.Slots do
			local id = wanted(p, slot)
			local current = h.Slots[slot]
			if current and current.Id ~= id then
				current.Folder:Destroy()
				h.Slots[slot] = nil
				current = nil
			end
			if id and not current then
				local folder = Instance.new("Folder")
				folder.Name = slot
				local ok, obj = pcall(build, slot, Cosmetics.Get(id), folder)
				if not ok then
					warn(`[CosmeticFx] {id}: {obj}`)
					obj = nil
				end
				folder.Parent = h.Folder
				h.Slots[slot] = { Id = id, Folder = folder, Obj = obj }
			end
		end
		local visible = look.Opacity >= 0.6 and not look.Dead
			and (p == player or othersOn)
			and (look.Feet - camPos).Magnitude < FAR
		setShown(h, visible)
		if not visible then
			continue
		end
		local chestBone = HeroBody.GetBone(model, "Chest")
		local headBone = HeroBody.GetBone(model, "Head")
		local main = look.Main
		if not chestBone or not main then
			setShown(h, false)
			continue
		end
		local chest = chestBone.WorldPosition
		local fwd = -main.CFrame.LookVector -- the body mesh is authored facing its -LookVector
		fwd = Vector3.new(fwd.X, 0, fwd.Z)
		if fwd.Magnitude < 1e-3 then
			fwd = Vector3.new(0, 0, -1)
		end
		ctx.F = CFrame.lookAt(chest, chest + fwd.Unit)
		ctx.Chest = chest
		ctx.Head = if headBone then headBone.WorldPosition else chest + Vector3.new(0, 0.8, 0)
		ctx.Feet = look.Feet
		ctx.Speed = look.Speed
		ctx.Acting = look.Acting
		ctx.T = now
		ctx.Dt = dt
		ctx.Weapon = HeroBody.GetBone(model, "Weapon") or HeroBody.GetBone(model, "Right")
		ctx.Mounted = p:GetAttribute("Mounted") == true
		ctx.Model = model
		ctx.Champ = main.Name
		for _, entry in h.Slots do
			if entry.Obj then
				local ok, err = pcall(entry.Obj.Update, ctx)
				if not ok then
					warn(`[CosmeticFx] {entry.Id}: {err}`)
					entry.Obj = nil
				end
			end
		end
	end
	fadePrints(now)
	if #movers > 0 then
		workspace:BulkMoveTo(movers, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
		table.clear(movers)
		table.clear(moveCFrames)
	end
end

-- Studio tooling (shop icons): builds a cosmetic into `folder` and drives it with a hand-made ctx, moving its parts
-- at once. Footprints go into `folder` too.
function CosmeticFx.BoothBuild(slot: string, id: string, folder: Instance): any
	rootFolder = rootFolder or (folder :: any)
	return build(slot, Cosmetics.Get(id), folder :: any)
end

function CosmeticFx.BoothDrive(obj: any, booth: any)
	obj.Update(booth)
	if #movers > 0 then
		workspace:BulkMoveTo(movers, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
		table.clear(movers)
		table.clear(moveCFrames)
	end
end

function CosmeticFx.Preview(slot: string, id: string?)
	if id == nil then
		preview[slot] = nil
	elseif id == "" then
		preview[slot] = false -- preview "nothing" in this slot
	else
		preview[slot] = id
	end
end

function CosmeticFx.ClearPreview()
	table.clear(preview)
end

function CosmeticFx.Start()
	rootFolder = Instance.new("Folder")
	rootFolder.Name = "CosmeticFx"
	rootFolder.Parent = workspace
	local settings = Controllers:FindFirstChild("GraphicsSettings")
	if settings then
		local ok, GraphicsSettings = pcall(require, settings)
		if ok and type(GraphicsSettings) == "table" and GraphicsSettings.Watch then
			pcall(GraphicsSettings.Watch, "OthersCosmetics", function(value)
				othersOn = value ~= false
			end)
		end
	end
	Players.PlayerRemoving:Connect(release)
	RunService:BindToRenderStep("CosmeticFx", Enum.RenderPriority.Camera.Value + 3, function()
		local ok, err = pcall(step)
		if not ok then
			table.clear(movers)
			table.clear(moveCFrames)
			warn(`[CosmeticFx] {err}`)
		end
	end)
end

return CosmeticFx
