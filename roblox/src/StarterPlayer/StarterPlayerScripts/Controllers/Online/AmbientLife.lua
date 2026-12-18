-- Pantheon Online ambient life (client only, cosmetic; ONLINE.md "Wave 3: the Living World", stream B). Everything
-- lives in a local Workspace folder near the camera focus (Weather.Focus) while Weather.Active() (InWorld, not in an
-- Online dungeon run), and is torn down on leaving or changing zone.
--   * Flocks: birds by day / bats at night over the Outskirts, crows over Asphodel (plus a few circling one spot),
--     crossing high enough to cast moving shadows on the ground. Part-built: a body and two flapping wings.
--   * Critters on the ground round the hero: scarabs skittering (Outskirts), butterflies by day (Yomi), soul wisps
--     (Asphodel, more at night).
--   * Fish: silver fish in the oasis and the spring channel (Outskirts), koi in the Lantern Road's ponds and stream,
--     from the zone data's Water terrain fills near the camera.
--   * Water shimmer: glints on those same water surfaces (warm by day, silver at night, teal in Asphodel).
--   * Sway: palm fronds, grass blades, ferns, bamboo leaves and tree crowns of the built zone (WorldService's part
--     names) near the camera move with the wind (Weather.Wind), gusts rolling across the ground.
--   * Footstep dust: puffs under moving heroes and world mobs (not while the player attribute Mounted is true).
-- Budgets: flocks <= 2 at once, critters <= 8, fish <= 14, swaying parts <= SWAY_MAX, all updated in one
-- RenderStepped (BulkMoveTo for the sway).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local AmbientLife = {}

local player = Players.LocalPlayer

local Weather: any = nil
local MapKit: any = nil

local SWAY_RADIUS = 110
local SWAY_MAX = 320
local FISH_RADIUS = 170
local FISH_MAX = 14
local SHIMMER_RADIUS = 190
local DUST_RADIUS = 120
local DUST_GAP = 0.24 -- s between puffs per walker
local DUST_SPEED = 5 -- studs/s before a walker kicks dust

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local TEX_GLINT = "rbxassetid://110902944443310" -- GlowFx spark
local TEX_SMOKE = "rbxassetid://85978123583046" -- GlowFx 4x4 smoke flipbook
local TEX_DOT = "rbxasset://textures/whiteCircle.png"

-- Per zone: what lives there.
local ZONES = {
	Outskirts = {
		Flock = { Day = { Color = rgb(78, 62, 50), Size = 1, Speed = 26, Flap = 9 }, Night = { Color = rgb(34, 28, 34), Size = 0.7, Speed = 30, Flap = 16, Wobble = 3 } },
		Critter = "Scarab",
		CritterCount = 6,
		Fish = { rgb(176, 188, 196), rgb(150, 164, 172), rgb(196, 170, 120) },
		Glint = { Day = rgb(255, 240, 200), Night = rgb(190, 210, 255) },
		Dust = rgb(214, 184, 140),
	},
	Yomi = {
		Flock = nil,
		Critter = "Butterfly",
		CritterCount = 7,
		Fish = { rgb(236, 120, 40), rgb(244, 240, 232), rgb(220, 70, 40), rgb(240, 180, 60) },
		Glint = { Day = rgb(255, 236, 214), Night = rgb(196, 206, 255) },
		Dust = rgb(150, 140, 120),
	},
	Asphodel = {
		Flock = { Day = { Color = rgb(24, 24, 30), Size = 1.1, Speed = 20, Flap = 6 }, Night = { Color = rgb(24, 24, 30), Size = 1.1, Speed = 20, Flap = 6 } },
		Circlers = 3,
		Critter = "Wisp",
		CritterCount = 5,
		Fish = nil,
		Glint = { Day = rgb(150, 255, 230), Night = rgb(130, 230, 255) },
		Dust = rgb(196, 204, 204),
	},
	-- the wave 5 worlds (Zones stream); WispColor tints the Wisp critters (default soul-teal)
	Labyrinth = {
		Flock = { Day = { Color = rgb(236, 236, 228), Size = 1, Speed = 24, Flap = 7 }, Night = { Color = rgb(30, 34, 44), Size = 0.7, Speed = 30, Flap = 16, Wobble = 3 } },
		Critter = "Butterfly",
		CritterCount = 5,
		Fish = { rgb(70, 150, 170), rgb(220, 200, 120), rgb(200, 210, 214) },
		Glint = { Day = rgb(220, 255, 246), Night = rgb(150, 220, 240) },
		Dust = rgb(206, 190, 160),
	},
	Gehenna = {
		Flock = { Day = { Color = rgb(30, 20, 20), Size = 1.2, Speed = 22, Flap = 5 }, Night = { Color = rgb(30, 20, 20), Size = 1.2, Speed = 22, Flap = 5 } },
		Circlers = 3,
		Critter = "Wisp",
		CritterCount = 4,
		WispColor = rgb(255, 150, 60),
		Fish = nil,
		Glint = { Day = rgb(255, 190, 110), Night = rgb(255, 140, 80) },
		Dust = rgb(110, 90, 80),
	},
	Pandemonium = {
		Flock = { Day = { Color = rgb(24, 20, 30), Size = 1.1, Speed = 20, Flap = 6 }, Night = { Color = rgb(24, 20, 30), Size = 1.1, Speed = 20, Flap = 6 } },
		Circlers = 4,
		Critter = "Wisp",
		CritterCount = 6,
		WispColor = rgb(210, 180, 255),
		Fish = nil,
		Glint = { Day = rgb(220, 200, 255), Night = rgb(190, 170, 255) },
		Dust = rgb(110, 100, 116),
	},
	Sundered = { -- the Faction War's field: carrion birds over the battle, soul-wisps off the Rift
		Flock = { Day = { Color = rgb(30, 26, 30), Size = 1.1, Speed = 20, Flap = 6 }, Night = { Color = rgb(30, 26, 30), Size = 1.1, Speed = 20, Flap = 6 } },
		Circlers = 4,
		Critter = "Wisp",
		CritterCount = 5,
		WispColor = rgb(200, 170, 255),
		Fish = nil,
		Glint = { Day = rgb(255, 220, 160), Night = rgb(200, 180, 255) },
		Dust = rgb(150, 130, 120),
	},
}

-- Sway: part name -> { amplitude (radians), pivot ("Base" = the part's bottom, "Inner" = its +Z end, "Center", "Below"
-- = a point a crown's height under it) }
local SWAY = {
	PalmFrond = { 0.07, "Inner" },
	Blade = { 0.16, "Base" },
	Frond = { 0.1, "Center" },
	BambooLeaves = { 0.1, "Center" },
	MapleCrown = { 0.018, "Below" },
	CedarCrown = { 0.012, "Below" },
	CedarTip = { 0.02, "Below" },
	CypressCrown = { 0.015, "Below" },
}

local state = {
	Zone = nil :: string?,
	Folder = nil :: Folder?,
	Info = nil :: any,
	FloorY = 0,
	Origin = Vector3.zero,
	Flocks = {} :: { any },
	NextFlock = 0,
	Circlers = {} :: { any },
	CircleCenter = nil :: Vector3?,
	Critters = {} :: { any },
	Waters = {} :: { any },
	Fish = {} :: { any },
	Glints = {} :: { [any]: { Part: BasePart, Emitter: ParticleEmitter } },
	Sway = {} :: { [BasePart]: { Base: CFrame, Amp: number, Pivot: string } },
	SwayActive = {} :: { BasePart },
	SwayConns = {} :: { RBXScriptConnection },
	SwayWatched = false,
	Walkers = {} :: { [Model]: { Last: Vector3, Next: number } },
	DustPart = nil :: BasePart?,
	DustEmitter = nil :: ParticleEmitter?,
	LastSlow = 0,
	LastDust = 0,
	Night = 0,
}

local rng = Random.new()

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }, parent: Instance?): BasePart
	local p = Instance.new(props.ClassName or "Part")
	props.ClassName = nil
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = parent or state.Folder
	return p :: BasePart
end

local function seq(...: number): NumberSequence
	local points = {}
	local values = { ... }
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local terrainParams = RaycastParams.new()
terrainParams.FilterType = Enum.RaycastFilterType.Include

-- Open ground at (x, z)? -> the floor height there, or nil over water / cliffs / nothing.
local function groundAt(x: number, z: number): number?
	terrainParams.FilterDescendantsInstances = { workspace.Terrain }
	local top = state.FloorY + 40
	local hit = workspace:Raycast(Vector3.new(x, top, z), Vector3.new(0, -80, 0), terrainParams)
	if not hit or hit.Material == Enum.Material.Water then
		return nil
	end
	if math.abs(hit.Position.Y - state.FloorY) > 2.5 then
		return nil
	end
	return state.FloorY
end

local function horizontal(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

----------------------------------------------------------------------------------------------------
-- Flocks
----------------------------------------------------------------------------------------------------

local function makeBird(style: any): any
	local s = style.Size
	local body = part({ Name = "Bird", Size = Vector3.new(0.5, 0.35, 1.3) * s, Color = style.Color, CastShadow = true })
	local left = part({ Name = "Wing", Size = Vector3.new(1.8, 0.1, 0.8) * s, Color = style.Color, CastShadow = true })
	local right = part({ Name = "Wing", Size = Vector3.new(1.8, 0.1, 0.8) * s, Color = style.Color, CastShadow = true })
	return { Body = body, Left = left, Right = right, Size = s, Phase = rng:NextNumber(0, math.pi * 2) }
end

local function birdFrame(bird: any, cf: CFrame, flap: number): (CFrame, CFrame, CFrame)
	local s = bird.Size
	local left = cf * CFrame.new(-0.25 * s, 0, 0) * CFrame.Angles(0, 0, -flap) * CFrame.new(-0.9 * s, 0, 0)
	local right = cf * CFrame.new(0.25 * s, 0, 0) * CFrame.Angles(0, 0, flap) * CFrame.new(0.9 * s, 0, 0)
	return cf, left, right
end

local function spawnFlock(focus: Vector3, style: any, count: number)
	local angle = rng:NextNumber(0, math.pi * 2)
	local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local height = state.FloorY + rng:NextNumber(32, 44)
	local start = Vector3.new(focus.X, height, focus.Z) - dir * 150 + side * rng:NextNumber(-35, 35)
	local birds = {}
	for i = 1, count do
		local rank = math.ceil((i - 1) / 2)
		local wing = if i % 2 == 0 then 1 else -1
		local offset = -dir * rank * 3.2 + side * wing * rank * 2.6 + Vector3.new(0, rng:NextNumber(-1.2, 1.2), 0)
		local bird = makeBird(style)
		bird.Offset = if i == 1 then Vector3.zero else offset
		table.insert(birds, bird)
	end
	table.insert(state.Flocks, { Birds = birds, Start = start, Dir = dir, Speed = style.Speed, Flap = style.Flap, Wobble = style.Wobble or 0, Born = os.clock() })
end

local function updateFlocks(focus: Vector3, now: number, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	if info.Flock and now >= state.NextFlock and #state.Flocks < 2 then
		local style = if state.Night > 0.55 then info.Flock.Night else info.Flock.Day
		spawnFlock(focus, style, rng:NextInteger(4, 8))
		state.NextFlock = now + rng:NextNumber(16, 34)
	end
	for i = #state.Flocks, 1, -1 do
		local flock = state.Flocks[i]
		local t = now - flock.Born
		local travelled = flock.Speed * t
		if travelled > 320 then
			for _, bird in flock.Birds do
				bird.Body:Destroy()
				bird.Left:Destroy()
				bird.Right:Destroy()
			end
			table.remove(state.Flocks, i)
			continue
		end
		for _, bird in flock.Birds do
			local wobble = if flock.Wobble > 0 then Vector3.new(math.sin(t * 3 + bird.Phase) * flock.Wobble, math.sin(t * 5 + bird.Phase) * 0.8, 0) else Vector3.zero
			local pos = flock.Start + flock.Dir * travelled + bird.Offset + wobble + Vector3.new(0, math.sin(t * 0.8 + bird.Phase) * 0.6, 0)
			-- flap, then glide a little
			local cycle = (t * flock.Flap / (math.pi * 2) + bird.Phase) % 3
			local flap = if cycle < 2 then math.sin(t * flock.Flap + bird.Phase) * 0.8 else 0.12
			local body, left, right = birdFrame(bird, CFrame.lookAt(pos, pos + flock.Dir), flap)
			table.insert(parts, bird.Body)
			table.insert(frames, body)
			table.insert(parts, bird.Left)
			table.insert(frames, left)
			table.insert(parts, bird.Right)
			table.insert(frames, right)
		end
	end
	-- crows gyring over one spot near the hero (Asphodel)
	if info.Circlers then
		if #state.Circlers == 0 then
			for _ = 1, info.Circlers do
				local bird = makeBird(info.Flock.Day)
				bird.Radius = rng:NextNumber(12, 22)
				bird.Height = rng:NextNumber(26, 34)
				bird.Speed = rng:NextNumber(0.25, 0.4)
				table.insert(state.Circlers, bird)
			end
		end
		local center = state.CircleCenter
		if not center or (horizontal(center - focus)).Magnitude > 90 then
			local a = rng:NextNumber(0, math.pi * 2)
			center = Vector3.new(focus.X + math.cos(a) * 30, state.FloorY, focus.Z + math.sin(a) * 30)
			state.CircleCenter = center
		end
		for _, bird in state.Circlers do
			local a = now * bird.Speed + bird.Phase
			local pos = (center :: Vector3) + Vector3.new(math.cos(a) * bird.Radius, bird.Height + math.sin(now * 0.5 + bird.Phase) * 1.5, math.sin(a) * bird.Radius)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			local cf = CFrame.lookAt(pos, pos + tangent) * CFrame.Angles(0, 0, -0.35) -- banked into the turn
			local flap = if math.sin(now * 0.7 + bird.Phase) > 0.6 then math.sin(now * 7 + bird.Phase) * 0.7 else 0.1
			local body, left, right = birdFrame(bird, cf, flap)
			table.insert(parts, bird.Body)
			table.insert(frames, body)
			table.insert(parts, bird.Left)
			table.insert(frames, left)
			table.insert(parts, bird.Right)
			table.insert(frames, right)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Critters
----------------------------------------------------------------------------------------------------

local BUTTERFLY_COLORS = { rgb(255, 250, 240), rgb(255, 214, 90), rgb(120, 170, 255), rgb(255, 150, 60), rgb(240, 170, 220) }

local function destroyCritter(critter: any)
	for _, p in critter.Parts do
		p:Destroy()
	end
end

local function makeCritter(kind: string, at: Vector3, wispColor: Color3?): any
	local critter = { Kind = kind, Pos = at, Heading = rng:NextNumber(0, math.pi * 2), Timer = 0, Moving = false, Phase = rng:NextNumber(0, 10), Parts = {} }
	if kind == "Scarab" then
		critter.Parts = {
			part({ Name = "Scarab", Size = Vector3.new(0.5, 0.28, 0.7), Color = rgb(30, 46, 84), Material = Enum.Material.Metal, Reflectance = 0.25 }),
			part({ Name = "ScarabHead", Size = Vector3.new(0.3, 0.18, 0.22), Color = rgb(20, 22, 30) }),
		}
	elseif kind == "Butterfly" then
		local color = BUTTERFLY_COLORS[rng:NextInteger(1, #BUTTERFLY_COLORS)]
		critter.Parts = {
			part({ Name = "Wing", Size = Vector3.new(0.45, 0.04, 0.38), Color = color }),
			part({ Name = "Wing", Size = Vector3.new(0.45, 0.04, 0.38), Color = color }),
		}
		critter.Height = rng:NextNumber(1.5, 4)
	elseif kind == "Wisp" then
		local orb = part({ Name = "Wisp", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.6, Color = wispColor or rgb(170, 255, 236), Material = Enum.Material.Neon, Transparency = 0.15 })
		local tail = Instance.new("ParticleEmitter")
		tail.Texture = TEX_DOT
		tail.Color = ColorSequence.new(wispColor or rgb(150, 255, 230))
		tail.LightEmission = 1
		tail.LightInfluence = 0
		tail.Size = seq(0, 0.25, 1, 0)
		tail.Transparency = seq(0, 0.2, 1, 1)
		tail.Lifetime = NumberRange.new(0.6, 1)
		tail.Speed = NumberRange.new(0)
		tail.Rate = 10
		tail.Parent = orb
		critter.Parts = { orb }
		critter.Height = rng:NextNumber(2, 5)
	end
	return critter
end

local function placeCritter(focus: Vector3): Vector3?
	for _ = 1, 6 do
		local a = rng:NextNumber(0, math.pi * 2)
		local d = rng:NextNumber(18, 60)
		local x, z = focus.X + math.cos(a) * d, focus.Z + math.sin(a) * d
		local y = groundAt(x, z)
		if y then
			return Vector3.new(x, y, z)
		end
	end
	return nil
end

local function updateCritters(focus: Vector3, now: number, dt: number, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	local kind = info.Critter
	local density = player:GetAttribute("Gfx_Foliage") -- settings window: Foliage Density thins critters too
	local want = math.floor((info.CritterCount or 0) * (if typeof(density) == "number" then math.clamp(density, 0.25, 1) else 1) + 0.5)
	if kind == "Butterfly" then
		want = math.floor(want * (1 - state.Night) + 0.5)
	elseif kind == "Wisp" then
		want = math.floor(want * (1 + state.Night * 0.8) + 0.5)
	end
	-- recycle the far ones, top up near the hero
	for i = #state.Critters, 1, -1 do
		local critter = state.Critters[i]
		if (horizontal(critter.Pos - focus)).Magnitude > 95 or i > want then
			destroyCritter(critter)
			table.remove(state.Critters, i)
		end
	end
	if #state.Critters < want and kind then
		local at = placeCritter(focus)
		if at then
			table.insert(state.Critters, makeCritter(kind, at, info.WispColor))
		end
	end
	for _, critter in state.Critters do
		critter.Timer -= dt
		if critter.Kind == "Scarab" then
			if critter.Timer <= 0 then
				critter.Moving = not critter.Moving
				critter.Timer = if critter.Moving then rng:NextNumber(0.4, 1.3) else rng:NextNumber(0.6, 2.4)
				if critter.Moving then
					critter.Heading += rng:NextNumber(-1.6, 1.6)
				end
			end
			if critter.Moving then
				local step = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading)) * 6 * dt
				local nextPos = critter.Pos + step
				if groundAt(nextPos.X, nextPos.Z) then
					critter.Pos = nextPos
				else
					critter.Heading += math.pi
				end
			end
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			local jiggle = if critter.Moving then math.sin(now * 40 + critter.Phase) * 0.03 else 0
			local cf = CFrame.lookAt(critter.Pos + Vector3.new(0, 0.16 + jiggle, 0), critter.Pos + Vector3.new(0, 0.16, 0) + look)
			table.insert(parts, critter.Parts[1])
			table.insert(frames, cf)
			table.insert(parts, critter.Parts[2])
			table.insert(frames, cf * CFrame.new(0, -0.02, -0.42))
		else
			-- fliers wander: a smooth turn, a bob
			critter.Heading += math.sin(now * 0.7 + critter.Phase) * dt * 1.4
			local speed = if critter.Kind == "Butterfly" then 4 else 2.4
			critter.Pos += Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading)) * speed * dt
			local bob = math.sin(now * (if critter.Kind == "Butterfly" then 3 else 1.3) + critter.Phase) * 0.6
			local pos = critter.Pos + Vector3.new(0, critter.Height + bob, 0)
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			local cf = CFrame.lookAt(pos, pos + look)
			if critter.Kind == "Butterfly" then
				local flap = math.sin(now * 22 + critter.Phase) * 1.1
				table.insert(parts, critter.Parts[1])
				table.insert(frames, cf * CFrame.Angles(0, 0, flap) * CFrame.new(-0.24, 0, 0))
				table.insert(parts, critter.Parts[2])
				table.insert(frames, cf * CFrame.Angles(0, 0, -flap) * CFrame.new(0.24, 0, 0))
			else
				table.insert(parts, critter.Parts[1])
				table.insert(frames, cf)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Water: fish and shimmer
----------------------------------------------------------------------------------------------------

-- The zone's water surfaces (Water fills below the floor; waterfall sheets are skipped), world space.
local function collectWaters(data: any): { any }
	local out = {}
	local origin = state.Origin
	for _, fill in (if type(data.Terrain) == "table" then data.Terrain else {}) do
		if type(fill) == "table" and fill.Material == "Water" and typeof(fill.Center) == "Vector3" and fill.Center.Y < (tonumber(data.FloorY) or 0) - 2 then
			local center = origin + fill.Center
			if fill.Shape == "Cylinder" and tonumber(fill.Radius) then
				local h = tonumber(fill.Height) or 4
				table.insert(out, { Kind = "Disc", Center = center, Top = center.Y + h / 2, Radius = fill.Radius })
			elseif fill.Shape == "Block" and typeof(fill.Size) == "Vector3" then
				table.insert(out, { Kind = "Strip", Center = center, Top = center.Y + fill.Size.Y / 2, Size = fill.Size, Yaw = math.rad(tonumber(fill.Yaw) or 0) })
			end
		end
	end
	return out
end

local function makeFish(water: any, colors: { Color3 }): any
	local color = colors[rng:NextInteger(1, #colors)]
	local s = rng:NextNumber(0.8, 1.2)
	local body = part({ Name = "Fish", Size = Vector3.new(0.45, 0.3, 1.4) * s, Color = color, Transparency = 0.1 })
	local tail = part({ Name = "FishTail", Size = Vector3.new(0.05, 0.4, 0.5) * s, Color = color:Lerp(rgb(0, 0, 0), 0.15), Transparency = 0.1 })
	local fish = { Water = water, Body = body, Tail = tail, Size = s, Phase = rng:NextNumber(0, math.pi * 2), Speed = rng:NextNumber(0.25, 0.55) }
	if water.Kind == "Disc" then
		fish.Orbit = water.Radius * rng:NextNumber(0.3, 0.7)
		fish.Dir = if rng:NextNumber() < 0.5 then 1 else -1
	else
		fish.Lane = rng:NextNumber(-0.25, 0.25) * water.Size.X
	end
	return fish
end

local function updateWater(focus: Vector3, now: number, slow: boolean, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	if slow then
		-- which waters are near: fish for them (up to FISH_MAX), a glint plate each
		for _, water in state.Waters do
			local d = (horizontal(water.Center - focus)).Magnitude
			local nearFish = info.Fish and d < FISH_RADIUS
			if nearFish and not water.Fished then
				water.Fished = true
				local count = if water.Kind == "Disc" then math.clamp(math.floor(water.Radius / 5), 2, 5) else 2
				for _ = 1, count do
					if #state.Fish < FISH_MAX then
						table.insert(state.Fish, makeFish(water, info.Fish))
					end
				end
			elseif not nearFish and water.Fished then
				water.Fished = false
				for i = #state.Fish, 1, -1 do
					local fish = state.Fish[i]
					if fish.Water == water then
						fish.Body:Destroy()
						fish.Tail:Destroy()
						table.remove(state.Fish, i)
					end
				end
			end
			local glint = state.Glints[water]
			if d < SHIMMER_RADIUS and not glint then
				local plate: BasePart
				local area: number
				if water.Kind == "Disc" then
					plate = part({ Name = "WaterGlint", Size = Vector3.new(water.Radius * 1.6, 0.2, water.Radius * 1.6), Transparency = 1, CFrame = CFrame.new(water.Center.X, water.Top + 0.15, water.Center.Z) })
					area = math.pi * water.Radius * water.Radius
				else
					plate = part({ Name = "WaterGlint", Size = Vector3.new(water.Size.X * 0.8, 0.2, water.Size.Z * 0.9), Transparency = 1, CFrame = CFrame.new(water.Center.X, water.Top + 0.15, water.Center.Z) * CFrame.Angles(0, water.Yaw, 0) })
					area = water.Size.X * water.Size.Z
				end
				local emitter = Instance.new("ParticleEmitter")
				emitter.Texture = TEX_GLINT
				emitter.LightEmission = 1
				emitter.LightInfluence = 0
				emitter.Brightness = 1.6
				emitter.Size = seq(0, 0, 0.5, 0.55, 1, 0)
				emitter.Transparency = seq(0, 0.1, 1, 0.3)
				emitter.Lifetime = NumberRange.new(0.5, 1.1)
				emitter.Speed = NumberRange.new(0)
				emitter.Rotation = NumberRange.new(0, 360)
				emitter:SetAttribute("BaseRate", math.clamp(area / 70, 2, 26))
				emitter.Parent = plate
				glint = { Part = plate, Emitter = emitter }
				state.Glints[water] = glint
			elseif d >= SHIMMER_RADIUS + 20 and glint then
				glint.Part:Destroy()
				state.Glints[water] = nil
				glint = nil
			end
			if glint then
				local night = state.Night
				glint.Emitter.Rate = (glint.Emitter:GetAttribute("BaseRate") or 4) * (1 - 0.5 * night)
				glint.Emitter.Color = ColorSequence.new(info.Glint.Day:Lerp(info.Glint.Night, night))
			end
		end
	end
	for _, fish in state.Fish do
		local water = fish.Water
		local y = water.Top - 0.9
		local pos: Vector3
		local look: Vector3
		if water.Kind == "Disc" then
			local a = now * fish.Speed * fish.Dir + fish.Phase
			local r = fish.Orbit + math.sin(now * 0.3 + fish.Phase) * 1.5
			pos = Vector3.new(water.Center.X + math.cos(a) * r, y, water.Center.Z + math.sin(a) * r)
			look = Vector3.new(-math.sin(a), 0, math.cos(a)) * fish.Dir
		else
			local half = water.Size.Z * 0.42
			local u = math.sin(now * fish.Speed * 0.35 + fish.Phase) -- back and forth along the channel
			local along = Vector3.new(math.sin(water.Yaw), 0, math.cos(water.Yaw))
			local across = Vector3.new(along.Z, 0, -along.X)
			pos = Vector3.new(water.Center.X, y, water.Center.Z) + along * u * half + across * fish.Lane
			look = along * (if math.cos(now * fish.Speed * 0.35 + fish.Phase) >= 0 then 1 else -1)
		end
		local wiggle = math.sin(now * 9 + fish.Phase) * 0.25
		local cf = CFrame.lookAt(pos, pos + look) * CFrame.Angles(0, wiggle * 0.3, 0)
		table.insert(parts, fish.Body)
		table.insert(frames, cf)
		table.insert(parts, fish.Tail)
		table.insert(frames, cf * CFrame.new(0, 0, 0.8 * fish.Size) * CFrame.Angles(0, wiggle, 0) * CFrame.new(0, 0, 0.2 * fish.Size))
	end
end

----------------------------------------------------------------------------------------------------
-- Sway
----------------------------------------------------------------------------------------------------

local function indexSway(instance: Instance)
	if instance:IsA("BasePart") then
		local rule = SWAY[instance.Name]
		if rule and not state.Sway[instance] then
			state.Sway[instance] = { Base = instance.CFrame, Amp = rule[1], Pivot = rule[2] }
		end
	end
end

local function unindexSway()
	for p, entry in state.Sway do
		if p.Parent then
			p.CFrame = entry.Base
		end
	end
	table.clear(state.Sway)
	table.clear(state.SwayActive)
	for _, conn in state.SwayConns do
		conn:Disconnect()
	end
	table.clear(state.SwayConns)
end

local function watchZoneFolder(zone: string)
	local world = workspace:FindFirstChild("World")
	local folder = world and world:FindFirstChild(zone)
	if not folder then
		return false
	end
	for _, name in { "Decor", "Tall" } do
		local sub = folder:FindFirstChild(name)
		if sub then
			for _, d in sub:GetDescendants() do
				indexSway(d)
			end
			table.insert(state.SwayConns, sub.DescendantAdded:Connect(indexSway))
			table.insert(state.SwayConns, sub.DescendantRemoving:Connect(function(d)
				state.Sway[d :: any] = nil
			end))
		end
	end
	return true
end

local function pickSway(focus: Vector3)
	local active = state.SwayActive
	local keep = {}
	for p, entry in state.Sway do
		if p.Parent then
			local d = (horizontal(entry.Base.Position - focus)).Magnitude
			if d < SWAY_RADIUS then
				table.insert(keep, { p, d })
			end
		end
	end
	local foliage = player:GetAttribute("Gfx_Foliage") -- settings window: Foliage Density scales the sway budget
	local swayMax = math.floor(SWAY_MAX * (if typeof(foliage) == "number" then math.clamp(foliage, 0, 1) else 1))
	if #keep > swayMax then
		table.sort(keep, function(a, b)
			return a[2] < b[2]
		end)
	end
	local chosen = {}
	for i = 1, math.min(#keep, swayMax) do
		chosen[keep[i][1]] = true
	end
	-- the ones that leave the set go back to rest
	for _, p in active do
		if not chosen[p] and p.Parent and state.Sway[p] then
			p.CFrame = state.Sway[p].Base
		end
	end
	table.clear(active)
	for p in chosen do
		table.insert(active, p)
	end
end

local function updateSway(now: number, parts: { BasePart }, frames: { CFrame })
	local wind = Weather.Wind()
	local strength = 0.5 + wind.Magnitude * 1.1
	local dir = if wind.Magnitude > 1e-3 then wind.Unit else Vector3.new(1, 0, 0)
	local axis = Vector3.new(dir.Z, 0, -dir.X) -- tips lean downwind
	for _, p in state.SwayActive do
		local entry = state.Sway[p]
		if entry and p.Parent then
			local base = entry.Base
			local phase = base.Position:Dot(dir) * 0.08
			local gust = math.sin(now * 1.7 - phase) * 0.7 + math.sin(now * 2.9 - phase * 1.3 + 1.1) * 0.3
			local angle = entry.Amp * strength * (0.35 + 0.65 * gust)
			local pivot: Vector3
			if entry.Pivot == "Base" then
				pivot = (base * CFrame.new(0, -p.Size.Y / 2, 0)).Position
			elseif entry.Pivot == "Inner" then
				pivot = (base * CFrame.new(0, 0, p.Size.Z / 2)).Position
			elseif entry.Pivot == "Below" then
				pivot = base.Position - Vector3.new(0, p.Size.Y * 1.2, 0)
			else
				pivot = base.Position
			end
			table.insert(parts, p)
			table.insert(frames, CFrame.new(pivot) * CFrame.fromAxisAngle(axis, angle) * CFrame.new(-pivot) * base)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Footstep dust
----------------------------------------------------------------------------------------------------

local function dustEmitter(): ParticleEmitter?
	if state.DustEmitter and state.DustEmitter.Parent then
		return state.DustEmitter
	end
	local plate = part({ Name = "FootDust", Size = Vector3.new(1.2, 0.2, 1.2), Transparency = 1 })
	local e = Instance.new("ParticleEmitter")
	e.Texture = TEX_SMOKE
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	e.Rate = 0
	e.LightEmission = 0
	e.LightInfluence = 1
	e.Size = seq(0, 0.8, 1, 2.4)
	e.Transparency = seq(0, 0.45, 1, 1)
	e.Lifetime = NumberRange.new(0.5, 0.8)
	e.Speed = NumberRange.new(1, 2.5)
	e.SpreadAngle = Vector2.new(70, 70)
	e.EmissionDirection = Enum.NormalId.Top
	e.Acceleration = Vector3.new(0, -1, 0)
	e.Drag = 3
	e.Rotation = NumberRange.new(0, 360)
	e.Color = ColorSequence.new(state.Info.Dust)
	e.Parent = plate
	state.DustPart = plate
	state.DustEmitter = e
	return e
end

local function updateDust(focus: Vector3, now: number)
	local dt = now - state.LastDust
	if dt < 0.1 then
		return
	end
	state.LastDust = now
	local emitter = dustEmitter()
	local plate = state.DustPart
	if not emitter or not plate then
		return
	end
	local seen = {}
	local function consider(model: Model, owner: Player?)
		local root = model:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			return
		end
		seen[model] = true
		local pos = root.Position
		if (horizontal(pos - focus)).Magnitude > DUST_RADIUS then
			state.Walkers[model] = nil
			return
		end
		local walker = state.Walkers[model]
		if not walker then
			state.Walkers[model] = { Last = pos, Next = now }
			return
		end
		local speed = (horizontal(pos - walker.Last)).Magnitude / dt
		walker.Last = pos
		if speed < DUST_SPEED or now < walker.Next then
			return
		end
		if owner and owner:GetAttribute("Mounted") == true then
			return
		end
		if model:GetAttribute("Dead") == true then
			return
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.FloorMaterial == Enum.Material.Air then
			return
		end
		if humanoid and humanoid.FloorMaterial == Enum.Material.Water then
			return
		end
		walker.Next = now + DUST_GAP
		local feet = Vector3.new(pos.X, state.FloorY + 0.3, pos.Z)
		plate.CFrame = CFrame.new(feet)
		emitter:Emit(if speed > 14 then 3 else 2)
	end
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character then
			consider(character, other)
		end
	end
	local trials = workspace:FindFirstChild("Trials")
	local mobs = trials and trials:FindFirstChild("Mobs")
	if mobs then
		for _, mob in mobs:GetChildren() do
			if mob:IsA("Model") and mob:GetAttribute("World") then
				consider(mob, nil)
			end
		end
	end
	for model in state.Walkers do
		if not seen[model] then
			state.Walkers[model] = nil
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------------

local function teardown()
	unindexSway()
	state.SwayWatched = false
	if state.Folder then
		state.Folder:Destroy()
	end
	state.Folder = nil
	state.Zone = nil
	state.Info = nil
	table.clear(state.Flocks)
	table.clear(state.Circlers)
	state.CircleCenter = nil
	table.clear(state.Critters)
	table.clear(state.Waters)
	table.clear(state.Fish)
	table.clear(state.Glints)
	table.clear(state.Walkers)
	state.DustPart = nil
	state.DustEmitter = nil
end

local function build(zone: string)
	teardown()
	local info = ZONES[zone]
	if not info then
		return
	end
	local data = MapKit and MapKit.ZoneData(zone)
	if type(data) ~= "table" then
		return
	end
	state.Zone = zone
	state.Info = info
	state.Origin = MapKit.Origin(zone)
	state.FloorY = state.Origin.Y + (tonumber(data.FloorY) or 0)
	state.NextFlock = os.clock() + rng:NextNumber(4, 12)
	local folder = Instance.new("Folder")
	folder.Name = "PantheonAmbientLife"
	folder.Parent = workspace
	state.Folder = folder
	state.Waters = collectWaters(data)
	state.SwayWatched = watchZoneFolder(zone)
end

local function step(dt: number)
	-- settings window: Ambient Life off (GraphicsSettings attribute Gfx_AmbientLife) tears it all down
	local zone = if Weather.Active() and player:GetAttribute("Gfx_AmbientLife") ~= false then player:GetAttribute("OnlineZone") else nil
	if typeof(zone) ~= "string" then
		zone = nil
	end
	if zone ~= state.Zone then
		if zone then
			build(zone :: string)
		else
			teardown()
		end
	end
	if not state.Zone or not state.Info then
		return
	end
	local focus = Weather.Focus()
	if not focus then
		return
	end
	local now = os.clock()
	local slow = now - state.LastSlow > 1
	if slow then
		state.LastSlow = now
		state.Night = Weather.Clock().Night or 0
		if not state.SwayWatched then
			state.SwayWatched = watchZoneFolder(state.Zone)
		end
		pickSway(focus)
	end
	local parts: { BasePart } = {}
	local frames: { CFrame } = {}
	updateFlocks(focus, now, parts, frames)
	updateCritters(focus, now, math.min(dt, 0.1), parts, frames)
	updateWater(focus, now, slow, parts, frames)
	updateSway(now, parts, frames)
	if #parts > 0 then
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	updateDust(focus, now)
end

local started = false

function AmbientLife.Start()
	if started then
		return
	end
	started = true
	local okW, weather = pcall(require, script.Parent:WaitForChild("Weather"))
	local okM, mapKit = pcall(require, script.Parent:WaitForChild("MapKit"))
	if not okW or type(weather) ~= "table" or not okM or type(mapKit) ~= "table" then
		warn("[AmbientLife] needs Weather and MapKit:", weather, mapKit)
		return
	end
	Weather = weather
	MapKit = mapKit
	local failures = 0
	RunService.RenderStepped:Connect(function(dt)
		if failures > 5 then
			return
		end
		local ok, err = pcall(step, dt)
		if not ok then
			failures += 1
			warn("[AmbientLife] step:", err)
			if failures > 5 then
				warn("[AmbientLife] stopped after repeated errors")
				pcall(teardown)
			end
		end
	end)
end

return AmbientLife
