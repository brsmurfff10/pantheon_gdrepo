-- World 5 of Pantheon Online's Waygates (roblox/ONLINE.md "Wave 5: One World, One Style", Zones stream): Pandemonium,
-- the Throne of Sin, level 75-80, the endgame. The capital of Hell: a city of black spires on the far side of the
-- Burning Marches. The Acheron, a river of souls, runs through it west to east under three bridges. South of it: the
-- walled sanctuary of Penitent's Haven (south-west, the endgame hub: bounty ledger, merchant, stash) and the plazas
-- of Sloth, Gluttony and Greed. North of it: the plazas of Envy, Lust, Wrath and Pride, each round a burning
-- sin-sigil, and at the head of the city the great stair to the Throne of Sin, where Lucifer, the Morning Star, waits
-- (zone boss, level 80). In the middle lies the Court of the Fallen, open ground where the Bosses stream's world bosses
-- and raids rise (see BossArenas).
--
-- Reached through the Waygates only (Kind = "World"; Services/Online/PortalService). Same data format and frame as
-- Frostveil.lua: positions LOCAL to the zone origin (WorldOrigin + Zones/Index Offsets.Pandemonium), +Y up, -Z north,
-- walkable ground flat at FloorY, height only in impassable shapes. The camera looks from the south-east: spires,
-- halls and the throne stair stand north and west of the streets; south of the river the buildings stay low.

local FLOOR = 0
local rng = Random.new(20270331) -- deterministic: client and server get the same zone

local terrain = {}
local props = {}
local collision = {}

local function v(x: number, z: number, y: number?): Vector3
	return Vector3.new(x, y or 0, z)
end

local function yawOf(dx: number, dz: number): number
	return math.deg(math.atan2(dx, dz))
end

----------------------------------------------------------------------------------------------------
-- Terrain and prop helpers (as Frostveil)
----------------------------------------------------------------------------------------------------

local function block(material: string, x: number, y: number, z: number, sx: number, sy: number, sz: number, yaw: number?, solid: boolean?)
	table.insert(terrain, { Shape = "Block", Material = material, Center = Vector3.new(x, y, z), Size = Vector3.new(sx, sy, sz), Yaw = yaw or 0, Solid = solid })
end

local function ball(material: string, x: number, y: number, z: number, radius: number, solid: boolean?)
	table.insert(terrain, { Shape = "Ball", Material = material, Center = Vector3.new(x, y, z), Radius = radius, Solid = solid })
end

local function cylinder(material: string, x: number, y: number, z: number, height: number, radius: number, solid: boolean?)
	table.insert(terrain, { Shape = "Cylinder", Material = material, Center = Vector3.new(x, y, z), Height = height, Radius = radius, Solid = solid })
end

local function patch(material: string, x: number, z: number, radius: number)
	cylinder(material, x, FLOOR - 2, z, 4, radius, false)
end

local function strip(material: string, x1: number, z1: number, x2: number, z2: number, width: number)
	local dx, dz = x2 - x1, z2 - z1
	local length = math.sqrt(dx * dx + dz * dz)
	block(material, (x1 + x2) / 2, FLOOR - 2, (z1 + z2) / 2, width, 4, length + 1, yawOf(dx, dz), false)
end

local roads = {} -- { Name, Material, Width, Points } (exported as Roads)

local function road(name: string, material: string, width: number, points: { { number } })
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		strip(material, a[1], a[2], b[1], b[2], width)
	end
	for _, p in points do
		patch(material, p[1], p[2], width / 2)
	end
	table.insert(roads, { Name = name, Material = material, Width = width, Points = points })
end

local function prop(id: string, x: number, z: number, yaw: number?, scale: number?, y: number?, options: { [string]: any }?)
	table.insert(props, { id, x, z, yaw or 0, scale or 1, y or 0, options })
end

-- A run of `piece` props from (x1, z1) to (x2, z2) (the piece's local X along the run) with collision runs; gaps =
-- { { from, to } } in studs along it.
local function wall(piece: string, x1: number, z1: number, x2: number, z2: number, gaps: { { number } }?, height: number, options: { [string]: any }?)
	local dx, dz = x2 - x1, z2 - z1
	local length = math.sqrt(dx * dx + dz * dz)
	local ux, uz = dx / length, dz / length
	local yaw = math.deg(math.atan2(-dz, dx))
	local count = math.max(math.floor(length / 9 + 0.5), 1)
	local step = length / count
	local function open(s: number): boolean
		for _, g in gaps or {} do
			if s > g[1] and s < g[2] then
				return true
			end
		end
		return false
	end
	local runStart: number? = nil
	local function closeRun(s: number)
		if runStart then
			local mid = (runStart + s) / 2
			table.insert(collision, { x1 + ux * mid, FLOOR + height / 2, z1 + uz * mid, 3, height, s - runStart, yawOf(dx, dz) })
			runStart = nil
		end
	end
	for i = 1, count do
		local s = (i - 0.5) * step
		if open(s) then
			closeRun((i - 1) * step)
		else
			runStart = runStart or (i - 1) * step
			local o = { Length = step }
			for k, value in options or {} do
				o[k] = value
			end
			prop(piece, x1 + ux * s, z1 + uz * s, yaw, 1, 0, o)
		end
	end
	closeRun(length)
end

local function polyDistance(px: number, pz: number, points: { { number } }): number
	local best = math.huge
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local l2 = dx * dx + dz * dz
		local t = if l2 > 0 then math.clamp(((px - a[1]) * dx + (pz - a[2]) * dz) / l2, 0, 1) else 0
		local qx, qz = a[1] + dx * t - px, a[2] + dz * t - pz
		best = math.min(best, math.sqrt(qx * qx + qz * qz))
	end
	return best
end

local function nearAny(x: number, z: number, spots: { { number } }): boolean
	for _, s in spots do
		local dx, dz = x - s[1], z - s[2]
		if dx * dx + dz * dz < s[3] * s[3] then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- The layout
----------------------------------------------------------------------------------------------------

local TOWN = v(-330, 250) -- Penitent's Haven: black walls x -430..-230, z 170..330
local TOWN_WP = v(-295, 255)
local WAYGATE = v(-330, 302)
local STASH = v(-262, 222)
local ACHERON_WP = v(0, 132)
local SPIRES_WP = v(300, -50)
local STAIR_WP = v(-140, -296)
local BOSS = v(0, -312)
local COURT = v(0, 0) -- the Court of the Fallen: the world-boss / raid arena (open floor, radius 115)

-- the seven sin plazas (centre, sigil colour name for the SinSigil prop)
local PLAZAS = {
	Sloth = v(-110, 292),
	Gluttony = v(172, 300),
	Greed = v(400, 254),
	Envy = v(-380, -60),
	Lust = v(360, -150),
	Wrath = v(-310, -300),
	Pride = v(232, -318),
}

-- the Acheron, west to east; bridges on segments 2, 5 and 8 at t
local RIVER = { { -560, 110 }, { -420, 100 }, { -300, 95 }, { -180, 140 }, { -60, 175 }, { 60, 180 }, { 180, 150 }, { 300, 120 }, { 420, 130 }, { 560, 120 } }
local RIVER_WIDTH = 38
local CROSSINGS = { [2] = 0.75, [5] = 0.5, [8] = 0.5 }
local CROSSING_GAP = 36
local function onRiver(segment: number, t: number): (number, number, number)
	local a, b = RIVER[segment], RIVER[segment + 1]
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, yawOf(b[1] - a[1], b[2] - a[2])
end
local WEST_X, WEST_Z = onRiver(2, 0.75) -- (-330, 96)
local MID_X, MID_Z = onRiver(5, 0.5) -- (0, 178)
local EAST_X, EAST_Z = onRiver(8, 0.5) -- (360, 125)

----------------------------------------------------------------------------------------------------
-- The ground: black flagstones, slate streets, ash, the river of souls
----------------------------------------------------------------------------------------------------

block("Slate", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
for _ = 1, 56 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-390, 390)
	local roll = rng:NextNumber()
	patch(if roll < 0.4 then "Basalt" elseif roll < 0.7 then "Pavement" elseif roll < 0.88 then "Ground" else "CrackedLava", x, z, rng:NextNumber(8, 24))
end

-- Penitent's Haven: pale flagstones round a fire of white candles
block("Pavement", TOWN.X, FLOOR - 2, TOWN.Z, 196, 4, 156, 0, false)
patch("Cobblestone", -330, 248, 20)
patch("Marble", TOWN_WP.X, TOWN_WP.Z, 14)
patch("Marble", WAYGATE.X, WAYGATE.Z, 18)
strip("Cobblestone", -330, 172, -330, 232, 10)
strip("Cobblestone", -232, 250, -310, 250, 10)

-- the Acheron: black quays, the soul-water (solid), bridges of black stone
local rivers = {}
do
	for i = 1, #RIVER - 1 do
		local a, b = RIVER[i], RIVER[i + 1]
		strip("Basalt", a[1], a[2], b[1], b[2], RIVER_WIDTH + 14)
	end
	for _, p in RIVER do
		patch("Basalt", p[1], p[2], (RIVER_WIDTH + 14) / 2)
	end
	local function water(x1: number, z1: number, x2: number, z2: number)
		local dx, dz = x2 - x1, z2 - z1
		local length = math.sqrt(dx * dx + dz * dz)
		if length < 0.5 then
			return
		end
		local yaw = yawOf(dx, dz)
		block("Air", (x1 + x2) / 2, FLOOR - 4, (z1 + z2) / 2, RIVER_WIDTH, 8, length, yaw, false)
		block("Water", (x1 + x2) / 2, FLOOR - 5.5, (z1 + z2) / 2, RIVER_WIDTH, 5, length, yaw, true)
		prop("SoulStream", (x1 + x2) / 2, (z1 + z2) / 2, yaw, 1, -3.2, { Length = length, Width = RIVER_WIDTH - 6 })
	end
	for i = 1, #RIVER - 1 do
		local a, b = RIVER[i], RIVER[i + 1]
		local t = CROSSINGS[i]
		if t then
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local length = math.sqrt(dx * dx + dz * dz)
			local t0, t1 = t - CROSSING_GAP / 2 / length, t + CROSSING_GAP / 2 / length
			water(a[1], a[2], a[1] + dx * t0, a[2] + dz * t0)
			water(a[1] + dx * t1, a[2] + dz * t1, b[1], b[2])
		else
			water(a[1], a[2], b[1], b[2])
		end
	end
	for i = 2, #RIVER - 1 do
		local p = RIVER[i]
		cylinder("Air", p[1], FLOOR - 4, p[2], 8, RIVER_WIDTH / 2, false)
		cylinder("Water", p[1], FLOOR - 5.5, p[2], 5, RIVER_WIDTH / 2, true)
	end
	for i, t in CROSSINGS do
		local x, z, yaw = onRiver(i, t)
		block("Pavement", x, FLOOR - 2, z, RIVER_WIDTH + 12, 4, CROSSING_GAP, yaw, false)
		local r = math.rad(yaw)
		local fx, fz = math.sin(r), math.cos(r)
		local sx, sz = fz, -fx
		for _, along in { -1, 1 } do
			for _, across in { -1, 1 } do
				prop("HellLantern", x + fx * along * (CROSSING_GAP / 2 - 3) + sx * across * (RIVER_WIDTH / 2 + 5), z + fz * along * (CROSSING_GAP / 2 - 3) + sz * across * (RIVER_WIDTH / 2 + 5), 0, 0.9, 0, { Souls = true, Light = along == 1 and across == 1 })
			end
		end
	end
	table.insert(rivers, { Points = RIVER, Width = RIVER_WIDTH })
end

-- streets (black flagstone avenues)
local NORTH_ROAD = { { -330, 170 }, { -330, 140 }, { WEST_X, WEST_Z + 30 }, { WEST_X, WEST_Z - 30 }, { -336, 10 }, { -320, -100 }, { -280, -200 }, { -230, -270 }, { STAIR_WP.X, STAIR_WP.Z } }
local EAST_ROAD = { { -230, 250 }, { -160, 258 }, { -60, 250 }, { 0, 252 }, { 90, 262 }, { 230, 254 }, { 320, 230 }, { 360, 190 }, { EAST_X, EAST_Z + 30 }, { EAST_X, EAST_Z - 30 }, { 340, 40 }, { SPIRES_WP.X, SPIRES_WP.Z } }
local MID_ROAD = { { 0, 252 }, { 0, 212 }, { MID_X, MID_Z + 30 }, { MID_X, MID_Z - 30 }, { ACHERON_WP.X, ACHERON_WP.Z }, { 0, 104 } }
local THRONE_ROAD = { { 0, -112 }, { 0, -190 }, { 0, -256 } }
local STAIR_ROAD = { { STAIR_WP.X, STAIR_WP.Z }, { -70, -300 }, { BOSS.X - 54, BOSS.Z + 6 } }
local PRIDE_ROAD = { { SPIRES_WP.X, SPIRES_WP.Z }, { 290, -110 }, { 300, -190 }, { 258, -270 }, { BOSS.X + 54, BOSS.Z + 6 } }
road("Penitents' Way", "Pavement", 14, EAST_ROAD)
road("Avenue of Envy", "Pavement", 14, NORTH_ROAD)
road("Bridge of Sighs", "Cobblestone", 14, MID_ROAD)
road("The Throne Stair", "Marble", 16, THRONE_ROAD)
road("Wrath Street", "Pavement", 12, STAIR_ROAD)
road("Pride Street", "Pavement", 12, PRIDE_ROAD)
road("Sloth Lane", "Cobblestone", 10, { { -110, 254 }, { -110, 272 } })
road("Gluttony Lane", "Cobblestone", 10, { { 140, 262 }, { 160, 284 } })
road("Greed Lane", "Cobblestone", 10, { { 330, 228 }, { 374, 248 } })

-- plazas
patch("Marble", ACHERON_WP.X, ACHERON_WP.Z, 16)
patch("Marble", SPIRES_WP.X, SPIRES_WP.Z, 16)
patch("Marble", STAIR_WP.X, STAIR_WP.Z, 16)
for _, c in PLAZAS do
	patch("Basalt", c.X, c.Z, 56)
	patch("Pavement", c.X, c.Z, 44)
	patch("Cobblestone", c.X, c.Z, 14)
end
-- the Court of the Fallen: a great round court of black and pale stone
patch("Basalt", COURT.X, COURT.Z, 126)
patch("Pavement", COURT.X, COURT.Z, 114)
patch("Marble", COURT.X, COURT.Z, 40)
patch("Basalt", COURT.X, COURT.Z, 26)
-- the Throne of Sin: its terrace
patch("Marble", BOSS.X, BOSS.Z, 62)
patch("Basalt", BOSS.X, BOSS.Z, 48)
patch("CrackedLava", BOSS.X, BOSS.Z, 16)

----------------------------------------------------------------------------------------------------
-- Boundaries: the throne mountain and the city's black cliffs north, walls of black stone west and east, ash south
----------------------------------------------------------------------------------------------------

for x = -600, 600, 60 do
	local cx = x + 30
	local h = rng:NextNumber(56, 80) + math.max(0, 40 - math.abs(cx) * 0.12) -- higher behind the throne
	block(if rng:NextNumber() < 0.7 then "Basalt" else "Slate", cx, FLOOR + h / 2 - 8, -448, 64, h + 16, 84)
	block("Slate", cx + rng:NextNumber(-6, 6), FLOOR + h + 2, -452, 52, 8, 64)
end
for x = -540, 540, 24 do
	ball(if rng:NextNumber() < 0.6 then "Basalt" else "Slate", x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -410 + rng:NextNumber(-4, 2), rng:NextNumber(11, 18))
end
for z = -500, 500, 60 do
	local h = rng:NextNumber(46, 64)
	block(if rng:NextNumber() < 0.6 then "Basalt" else "Slate", -549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	block("Slate", -552, FLOOR + h + 2, z + 30, 70, 8, 56)
end
for z = -400, 400, 24 do
	ball(if rng:NextNumber() < 0.6 then "Basalt" else "Slate", -510 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17))
end
for z = -500, 500, 60 do
	local h = rng:NextNumber(34, 48)
	block(if rng:NextNumber() < 0.6 then "Slate" else "Basalt", 549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -390, 390, 26 do
	ball(if rng:NextNumber() < 0.6 then "Slate" else "Basalt", 511 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(0, 6), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 15))
end
-- south: low ash drifts (the camera's side)
block("Ground", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	ball(if rng:NextNumber() < 0.7 then "Ground" else "Slate", x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 428 + rng:NextNumber(-4, 6), r)
end
block("Air", -620, FLOOR - 4, 110, 140, 8, RIVER_WIDTH, 0, false)
block("Water", -620, FLOOR - 5.5, 110, 140, 5, RIVER_WIDTH, 0, false)
block("Air", 620, FLOOR - 4, 120, 140, 8, RIVER_WIDTH, 0, false)
block("Water", 620, FLOOR - 5.5, 120, 140, 5, RIVER_WIDTH, 0, false)
-- the throne stair climbing the cliff behind the throne (visual: the terrace ends at the cliff)
for i = 0, 7 do
	block(if i % 2 == 0 then "Marble" else "Basalt", BOSS.X, FLOOR + 2 + i * 6, -404 - i * 9, 60 - i * 3, 6, 12, 0, false)
end

----------------------------------------------------------------------------------------------------
-- Backdrop (Solid = false): far ground FIRST; the endless black city of spires on every side
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Slate", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2400), Yaw = 0, Solid = false })
local function towerBlock(x: number, z: number, tall: number)
	local h = rng:NextNumber(60, 140) * tall
	local w = rng:NextNumber(40, 90)
	block(if rng:NextNumber() < 0.7 then "Basalt" else "Slate", x, FLOOR + h / 2 - 10, z, w, h + 20, w * rng:NextNumber(0.7, 1.3), rng:NextNumber(-20, 20), false)
	block("Basalt", x, FLOOR + h + w * 0.3, z, w * 0.45, w * 0.6, w * 0.45, rng:NextNumber(0, 45), false)
end
for x = -1100, 1100, 90 do
	towerBlock(x + rng:NextNumber(-25, 25), -620 - rng:NextNumber(0, 260), 1 + math.max(0, 1 - math.abs(x) / 500))
end
for z = -900, 800, 90 do
	towerBlock(-680 - rng:NextNumber(0, 260), z + rng:NextNumber(-25, 25), 0.9)
	towerBlock(680 + rng:NextNumber(0, 260), z + rng:NextNumber(-25, 25), 0.9)
end
for x = -1200, 1200, 100 do
	for z = 540, 1100, 120 do
		ball(if rng:NextNumber() < 0.7 then "Ground" else "Slate", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end
-- the great spires of the inner city over the throne mountain
for _, s in { { -260, -700, 2.6 }, { 0, -760, 3.4 }, { 250, -690, 2.4 }, { -520, -620, 1.8 }, { 520, -640, 2 }, { -760, -200, 1.6 }, { 780, -260, 1.7 } } do
	prop("BlackSpire", s[1], s[2], rng:NextNumber(0, 360), s[3], 0, { Height = 90 })
end

----------------------------------------------------------------------------------------------------
-- Penitent's Haven: the black walls, the chapel, the almshouses, the candle-fire, waypoint and Waygate
----------------------------------------------------------------------------------------------------

wall("BrassWall", -430, 170, -230, 170, { { 88, 112 } }, 7, { Style = "Obsidian" })
wall("BrassWall", -230, 170, -230, 330, { { 68, 92 } }, 7, { Style = "Obsidian" })
wall("BrassWall", -230, 330, -430, 330, nil, 7, { Style = "Obsidian", Low = true })
wall("BrassWall", -430, 330, -430, 170, nil, 7, { Style = "Obsidian" })
prop("GothicArch", -330, 170, 0, 1)
prop("GothicArch", -230, 250, 90, 1)
for _, corner in { { -430, 170 }, { -230, 170 }, { -230, 330 }, { -430, 330 } } do
	prop("BlackSpire", corner[1], corner[2], 0, 0.5, 0, { Height = 30 })
end
prop("CityBlock", -378, 204, 0, 1, 0, { Length = 40, Width = 22, Height = 16, Spire = true, Chapel = true }) -- the chapel
prop("CityBlock", -404, 284, 90, 1, 0, { Length = 34, Width = 16, Height = 10 })
prop("CityBlock", -262, 186, 0, 1, 0, { Length = 30, Width = 14, Height = 9 })
prop("FireBowl", -330, 248, 0, 1.3, 0, { Sacred = true })
prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Pandemonium_Haven" })
prop("Waygate", WAYGATE.X, WAYGATE.Z, 0, 1, 0, { Id = "Pandemonium_Waygate", Color = Color3.fromRGB(200, 90, 255) })
prop("Stash", STASH.X, STASH.Z, -90)
prop("HellLantern", -306, 196, 0, 1, 0, { Holy = true })
prop("HellLantern", -360, 290, 0, 1, 0, { Holy = true })
prop("HellLantern", -276, 300, 0, 1, 0, { Holy = true })

----------------------------------------------------------------------------------------------------
-- Landmarks: the waypoints, the Court of the Fallen, the seven sin plazas, the Throne of Sin
----------------------------------------------------------------------------------------------------

prop("Waypoint", ACHERON_WP.X, ACHERON_WP.Z, 0, 1, 0, { Id = "Pandemonium_Acheron" })
prop("Waypoint", SPIRES_WP.X, SPIRES_WP.Z, 0, 1, 0, { Id = "Pandemonium_Spires" })
prop("Waypoint", STAIR_WP.X, STAIR_WP.Z, 0, 1, 0, { Id = "Pandemonium_Stair" })
-- the Court: the seal of Pandemonium on its floor, a ring of spires and lanterns outside the open ground
prop("SinSigil", COURT.X, COURT.Z, 0, 1, 0, { Sin = "Seal", Radius = 38, Obelisks = false })
for i = 0, 11 do
	local a = math.rad(i * 30 + 15)
	local x, z = COURT.X + math.cos(a) * 136, COURT.Z + math.sin(a) * 136
	if z < 70 then
		prop("BlackSpire", x, z, rng:NextNumber(0, 360), 0.55, 0, { Height = 34 })
	end
end
for _, a in { 0, 180, -60, -120 } do
	local r = math.rad(a)
	prop("HellLantern", COURT.X + math.cos(r) * 122, COURT.Z + math.sin(r) * 122, 0, 1.1)
end
-- the sin plazas: a burning sigil each, ringed by four small obelisks and two lanterns
for sin, c in PLAZAS do
	prop("SinSigil", c.X, c.Z, 0, 1, 0, { Sin = sin, Radius = 30 })
	prop("HellLantern", c.X - 40, c.Z - 32, 0, 1, 0, { Light = sin ~= "Gluttony" })
	prop("HellLantern", c.X + 40, c.Z - 32, 0, 1, 0, { Light = false })
end
-- the Throne of Sin (boss): Lucifer's throne at the head of the stair, spires and fires round the terrace
prop("InfernalThrone", BOSS.X, BOSS.Z - 58, 0, 1.5)
for _, angle in { 200, 235, 305, 340 } do
	local r = math.rad(angle)
	prop("BlackSpire", BOSS.X + math.cos(r) * 58, BOSS.Z + math.sin(r) * 52, rng:NextNumber(0, 360), 0.45, 0, { Height = 30 })
end
prop("FireBowl", BOSS.X - 28, BOSS.Z + 38, 0, 1.1, 0, { Sacred = true })
prop("FireBowl", BOSS.X + 28, BOSS.Z + 38, 0, 1.1, 0, { Sacred = true })
prop("GothicArch", BOSS.X, BOSS.Z + 70, 0, 1.4) -- the throne gate on the stair

----------------------------------------------------------------------------------------------------
-- The city: halls lining the avenues (tall north of the river, low south of it) and spires between them
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ ACHERON_WP.X, ACHERON_WP.Z, 26 },
	{ SPIRES_WP.X, SPIRES_WP.Z, 26 },
	{ STAIR_WP.X, STAIR_WP.Z, 26 },
	{ COURT.X, COURT.Z, 146 },
	{ BOSS.X, BOSS.Z, 100 },
	{ BOSS.X, BOSS.Z + 80, 30 },
}
for _, c in PLAZAS do
	table.insert(KEEP_OUT, { c.X, c.Z, 66 })
end
local function open(x: number, z: number, margin: number): boolean
	if x > -446 and x < -214 and z > 154 and z < 346 then
		return false
	end
	if math.abs(x) > 500 or math.abs(z) > 396 then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 + margin then
			return false
		end
	end
	if polyDistance(x, z, RIVER) < RIVER_WIDTH / 2 + 10 + margin then
		return false
	end
	for _, k in KEEP_OUT do
		local dx, dz = x - k[1], z - k[2]
		if dx * dx + dz * dz < (k[3] + margin) ^ 2 then
			return false
		end
	end
	for _, p in props do
		if (p[6] or 0) == 0 then
			local dx, dz = x - p[2], z - p[3]
			local reach = if p[1] == "CityBlock" then 26 else 8
			if dx * dx + dz * dz < reach * reach then
				return false
			end
		end
	end
	return true
end
local function grove(kind: string, count: number, x0: number, x1: number, z0: number, z1: number, margin: number, scaleMin: number, scaleMax: number, options: any?)
	local placed = 0
	for _ = 1, count * 8 do
		if placed >= count then
			break
		end
		local x, z = rng:NextNumber(x0, x1), rng:NextNumber(z0, z1)
		if open(x, z, margin) then
			local yaw = if kind == "CityBlock" then (rng:NextInteger(0, 3) * 90) else rng:NextNumber(0, 360)
			prop(kind, x, z, yaw, rng:NextNumber(scaleMin, scaleMax), 0, options)
			placed += 1
		end
	end
end
-- halls: tall in the north half, low on the camera's side
grove("CityBlock", 16, -500, 500, -390, 40, 22, 0.9, 1.15, { Length = 30, Width = 18, Height = 18, Spire = true })
grove("CityBlock", 10, -500, 500, -390, 40, 20, 0.9, 1.1, { Length = 24, Width = 16, Height = 14 })
grove("CityBlock", 12, -500, 500, 200, 390, 18, 0.85, 1, { Length = 24, Width = 14, Height = 8 })
grove("BlackSpire", 18, -500, 500, -390, 40, 12, 0.45, 0.8, { Height = 40 })
grove("BlackSpire", 6, -500, 500, 200, 390, 12, 0.3, 0.45, { Height = 24 })
grove("HellLantern", 22, -490, 490, -380, 380, 6, 0.9, 1.1, { Light = false })
grove("DeadTree", 12, -500, 500, -390, 390, 8, 0.8, 1.2, { Pale = true })
grove("Gibbet", 6, -480, 480, -380, 380, 10, 0.9, 1)

----------------------------------------------------------------------------------------------------
-- Ground clutter: rubble, bones, ash-grass (no collision)
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 22 }, { WAYGATE.X, WAYGATE.Z, 22 }, { -330, 248, 22 }, { ACHERON_WP.X, ACHERON_WP.Z, 20 }, { SPIRES_WP.X, SPIRES_WP.Z, 20 }, { STAIR_WP.X, STAIR_WP.Z, 20 }, { BOSS.X, BOSS.Z, 52 }, { COURT.X, COURT.Z, 116 } }
for _, c in PLAZAS do
	table.insert(CLUTTER_KEEP, { c.X, c.Z, 34 })
end
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, RIVER) < RIVER_WIDTH / 2 + 2 then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 then
			return false
		end
	end
	return true
end
local function scatterAt(kind: string, x: number, z: number, scale: number, options: any?)
	if clutterClear(x, z) then
		table.insert(scatter, { kind, x, z, rng:NextNumber(0, 360), scale, 0, options })
	end
end
for _ = 1, 560 do
	local x, z = rng:NextNumber(-500, 500), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.24 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.8, 1.1), { Dry = true })
	elseif roll < 0.7 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.3))
	elseif roll < 0.82 then
		scatterAt("Shrub", x, z, rng:NextNumber(0.6, 0.9))
	else
		scatterAt("Bones", x, z, rng:NextNumber(0.8, 1.2))
	end
end
for _ = 1, 110 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-396, -378)
	scatterAt("Rock", x, z, rng:NextNumber(1, 2))
end

----------------------------------------------------------------------------------------------------
-- The zone
----------------------------------------------------------------------------------------------------

local function freezeList(list: { any }): { any }
	for i, item in list do
		list[i] = table.freeze(item)
	end
	return table.freeze(list)
end

local function camp(id: string, name: string, sin: string, levels: { number }, mobs: { any }, count: number, elite: number, respawn: number, spots: { Vector3 })
	return {
		Id = id,
		Name = name,
		Region = id,
		Center = PLAZAS[sin],
		Radius = 46,
		Level = table.freeze(levels),
		Mobs = table.freeze(mobs),
		Count = count,
		Packs = #spots,
		Spots = table.freeze(spots),
		EliteChance = elite,
		Respawn = respawn,
	}
end

local function region(id: string, name: string, sin: string, levels: { number }, theme: string)
	return { Id = id, Name = name, Center = PLAZAS[sin], Radius = 105, Levels = table.freeze(levels), Theme = theme }
end

return table.freeze({
	Id = "Pandemonium",
	Name = "Pandemonium, the Throne of Sin",
	Kind = "World",
	Portal = table.freeze({
		RequiredLevel = 75,
		Name = "Pandemonium",
		Title = "The Throne of Sin",
		Blurb = "The capital of Hell, a city of black spires over a river of souls. Seven sins rule its plazas, Hell's princes gather in the Court of the Fallen, and at the top of the great stair the Morning Star waits for his dawn.",
		Color = Color3.fromRGB(200, 90, 255),
		Arrival = "Pandemonium_Haven",
	}),
	Level = table.freeze({ 75, 80 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Pandemonium",
	Kit = "Asphodel",
	Scatter = scatter,
	LightScale = 0.85,
	MaxLights = 72,
	-- black and slate stone, pale processional marble, ash, ember-cracked flags (no pure whites). Polish step 2: the
	-- basalt was (40, 34, 46), so dark that the streets read as a void from the iso camera; lifted to a violet-black
	-- that still holds a shadow under the lighting preset
	MaterialColors = table.freeze({
		Slate = Color3.fromRGB(84, 80, 88), -- neutral black-violet (the paving read lilac)
		Basalt = Color3.fromRGB(60, 52, 68),
		Pavement = Color3.fromRGB(98, 92, 96),
		Cobblestone = Color3.fromRGB(90, 84, 90),
		Marble = Color3.fromRGB(176, 166, 176),
		Ground = Color3.fromRGB(86, 74, 74),
		CrackedLava = Color3.fromRGB(200, 70, 60),
		Rock = Color3.fromRGB(88, 74, 80),
		Mud = Color3.fromRGB(64, 54, 62),
		Grass = Color3.fromRGB(78, 68, 70),
		LeafyGrass = Color3.fromRGB(72, 62, 66),
		WoodPlanks = Color3.fromRGB(80, 60, 56),
	}),
	-- the Acheron: dark violet water full of pale soul-light (SoulStream props)
	WaterColor = Color3.fromRGB(40, 34, 52), -- a dark soul-river: the violet light already tints it (was a saturated violet)
	WaterTransparency = 0.1,
	WaterReflectance = 0.15,
	WaterWaveSize = 0.06,
	WaterWaveSpeed = 3,
	Greybox = table.freeze({ Material = "Slate", Color = Color3.fromRGB(80, 72, 86), Dark = Color3.fromRGB(46, 40, 52), Floor = Color3.fromRGB(104, 94, 108) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(70, 62, 76), Color3.fromRGB(96, 86, 100), Color3.fromRGB(46, 40, 52) }),
		Shrub = Color3.fromRGB(54, 42, 46),
		ShrubLeaf = Color3.fromRGB(90, 60, 80),
		Tuft = Color3.fromRGB(100, 84, 92),
		TuftDry = Color3.fromRGB(136, 116, 110),
	}),
	Map = table.freeze({
		Paper = table.freeze({ 214, 200, 186 }),
		Wash = table.freeze({ Basalt = { 132, 120, 140 }, Slate = { 172, 164, 178 }, Pavement = { 214, 204, 212 }, Marble = { 240, 236, 240 } }),
		WaterTint = table.freeze({ { 140, 116, 176 }, { 96, 70, 140 } }), -- the Acheron
	}),
	ClearSize = Vector3.new(2700, 380, 2500),
	StartWaypoint = "Pandemonium_Haven",
	Waypoints = table.freeze({
		table.freeze({ Id = "Pandemonium_Haven", Name = "Penitent's Haven", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Pandemonium_Acheron", Name = "The Bridge of Sighs", Position = ACHERON_WP }),
		table.freeze({ Id = "Pandemonium_Spires", Name = "The Spire Quarter", Position = SPIRES_WP }),
		table.freeze({ Id = "Pandemonium_Stair", Name = "The Foot of the Stair", Position = STAIR_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "PenitentsHaven", Name = "Penitent's Haven", Center = TOWN, Radius = 125 }),
	}),
	Town = table.freeze({
		Id = "PenitentsHaven",
		Name = "Penitent's Haven",
		Center = TOWN,
		Waypoint = "Pandemonium_Haven",
		Stash = STASH,
		Vendors = table.freeze({}),
	}),
	-- Open floor kept clear for the Bosses stream's world bosses and raids (Shared/Online/BossRoster Spot values are
	-- zone-local points inside one of these; nothing with collision stands inside Radius).
	BossArenas = freezeList({
		{ Id = "CourtOfTheFallen", Name = "The Court of the Fallen", Center = COURT, Radius = 115 },
	}),
	Regions = freezeList({
		{ Id = "PenitentsHaven", Name = "Penitent's Haven", Center = TOWN, Radius = 140, Levels = table.freeze({ 75, 75 }) },
		region("PlazaSloth", "The Plaza of Sloth", "Sloth", { 75, 76 }, "Banshees and Mara"),
		region("PlazaGluttony", "The Plaza of Gluttony", "Gluttony", { 76, 77 }, "Nuckelavee and Chimera"),
		region("PlazaGreed", "The Plaza of Greed", "Greed", { 76, 78 }, "Rakshasa"),
		region("PlazaEnvy", "The Plaza of Envy", "Envy", { 77, 78 }, "Mara and Tzitzimime"),
		region("PlazaLust", "The Plaza of Lust", "Lust", { 78, 79 }, "Tzitzimime"),
		region("PlazaWrath", "The Plaza of Wrath", "Wrath", { 78, 80 }, "Manticores and Hellspawn"),
		region("PlazaPride", "The Plaza of Pride", "Pride", { 79, 80 }, "The Proud"),
		{ Id = "CourtOfTheFallen", Name = "The Court of the Fallen", Center = COURT, Radius = 135, Levels = table.freeze({ 76, 80 }), Theme = "World Bosses" },
		{ Id = "ThroneOfSin", Name = "The Throne of Sin", Center = BOSS, Radius = 95, Levels = table.freeze({ 80, 80 }), Theme = "Lucifer" },
	}),
	Camps = freezeList({
		camp("PlazaSloth", "The Plaza of Sloth", "Sloth", { 75, 76 }, { { "banshee", 3 }, { "mara", 1 } }, 7, 0.08, 60, { v(-124, 290), v(-94, 296) }),
		camp("PlazaGluttony", "The Plaza of Gluttony", "Gluttony", { 76, 77 }, { { "nuckelavee", 2 }, { "chimera_cub", 2 } }, 7, 0.1, 62, { v(160, 298), v(186, 304) }),
		camp("PlazaGreed", "The Plaza of Greed", "Greed", { 76, 78 }, { { "rakshasa", 3 }, { "hellspawn_v2", 1 } }, 8, 0.1, 64, { v(386, 248), v(412, 248), v(398, 272) }),
		camp("PlazaEnvy", "The Plaza of Envy", "Envy", { 77, 78 }, { { "mara", 2 }, { "tzitzimitl", 2 } }, 8, 0.12, 66, { v(-378, -48), v(-394, -74), v(-362, -66) }),
		camp("PlazaLust", "The Plaza of Lust", "Lust", { 78, 79 }, { { "tzitzimitl", 2 }, { "chimera_cub", 1 }, { "banshee", 1 } }, 8, 0.14, 68, { v(348, -146), v(374, -150), v(360, -130) }),
		camp("PlazaWrath", "The Plaza of Wrath", "Wrath", { 78, 80 }, { { "manticore", 2 }, { "hellspawn_v2", 2 } }, 8, 0.18, 72, { v(-310, -296), v(-332, -304), v(-290, -306) }),
		camp("PlazaPride", "The Plaza of Pride", "Pride", { 79, 80 }, { { "rakshasa", 2 }, { "manticore", 1 }, { "nuckelavee", 1 } }, 8, 0.24, 75, { v(232, -314), v(210, -322), v(252, -322) }),
	}),
	Boss = table.freeze({
		Id = "Lucifer",
		Name = "Lucifer, the Morning Star",
		MobId = "boss_lucifer",
		Level = 80,
		Respawn = 900,
		Center = BOSS,
		Radius = 58,
		Spawn = v(BOSS.X, BOSS.Z - 16),
		Facing = Vector3.new(0, 0, 1),
	}),
	Exits = table.freeze({}),
	Entries = table.freeze({}),
	Roads = table.freeze(roads),
	Rivers = table.freeze(rivers),
	Terrain = table.freeze(terrain),
	Props = table.freeze(props),
	Collision = table.freeze(collision),
})
