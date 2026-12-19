-- World 2 of Pantheon Online's Waygates (roblox/ONLINE.md "Wave 4: Worlds, Regions and Polish"): Frostveil, the
-- Drowned Glacier. Level 45-55. A Norse fjord locked in a winter that will not end: a black channel of sea cuts the
-- valley west to east under ice cliffs and frozen waterfalls, crossed only where it has frozen solid. South of it: the
-- palisaded longhouse town Ravenhold (south-west), the Rimewood pines and the wolves' den. North of it: the draugr
-- barrows and their runestones, the Drowned Hulk (a dragon-prowed longship frozen into the north shore), the
-- Glacier's Maw and, under the greatest of the frozen falls, the throne of Hrimthurs the frost jotun (zone boss).
--
-- Reached through the Waygates only (Kind = "World"; Services/Online/PortalService). Same data format and frame as
-- Outskirts.lua / Asphodel.lua: positions LOCAL to the zone origin (WorldOrigin + Zones/Index Offsets.Frostveil), +Y
-- up, -Z north, walkable ground flat at FloorY, height only in impassable shapes. The camera looks from the
-- south-east: longhouses, cliffs and falls stay north and west of the paths.

local FLOOR = 0
local rng = Random.new(20261231) -- deterministic: client and server get the same zone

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
-- Terrain and prop helpers (as Asphodel)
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

-- A palisade run of `piece` props with collision runs (as Asphodel's wall), gaps = { { from, to } } along it.
local function wall(piece: string, x1: number, z1: number, x2: number, z2: number, yaw: number, gaps: { { number } }?, height: number)
	local dx, dz = x2 - x1, z2 - z1
	local length = math.sqrt(dx * dx + dz * dz)
	local ux, uz = dx / length, dz / length
	local count = math.floor(length / 9 + 0.5)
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
			prop(piece, x1 + ux * s, z1 + uz * s, yaw, 1, 0, { Length = step })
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

-- A snowy crag (impassable): a rock mass, a snow cap, boulders at its foot.
local function crag(x: number, z: number, radius: number, height: number)
	ball("Rock", x, FLOOR + height - radius, z, radius)
	ball("Snow", x + rng:NextNumber(-0.2, 0.2) * radius, FLOOR + height - radius * 0.55, z + rng:NextNumber(-0.2, 0.2) * radius, radius * 0.7)
	cylinder("Slate", x + rng:NextNumber(-2, 2), FLOOR + height * 0.3 - 2, z + rng:NextNumber(-2, 2), height * 0.6 + 4, radius * 0.7)
	for _ = 1, 3 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = radius * 0.85 + rng:NextNumber(-1, 3)
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Snow", x + math.cos(a) * r, FLOOR + rng:NextNumber(-1, 2), z + math.sin(a) * r, rng:NextNumber(4.5, 7))
	end
end

----------------------------------------------------------------------------------------------------
-- The layout
----------------------------------------------------------------------------------------------------

local TOWN = v(-320, 240) -- Ravenhold: palisade x -420..-220, z 160..320
local TOWN_WP = v(-285, 250)
local CROSSING_WP = v(50, -75)
local FALLS_WP = v(268, -300)
local BOSS = v(20, -300)
local WAYGATE = v(-318, 294)

-- the fjord, west to east; frozen crossings on segments 3, 5 and 8 at t
local FJORD = { { -560, 20 }, { -420, 40 }, { -290, 10 }, { -160, -20 }, { -30, 0 }, { 100, -20 }, { 230, 10 }, { 360, -20 }, { 470, 0 }, { 560, -10 } }
local FJORD_WIDTH = 54
local CROSSINGS = { [3] = 0.45, [5] = 0.5, [8] = 0.5 }
local CROSSING_GAP = 40
local function onFjord(segment: number, t: number): (number, number, number)
	local a, b = FJORD[segment], FJORD[segment + 1]
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, yawOf(b[1] - a[1], b[2] - a[2])
end
local WEST_X, WEST_Z = onFjord(3, 0.45) -- (-231.5, -3.5)
local MID_X, MID_Z = onFjord(5, 0.5) -- (35, -10)
local EAST_X, EAST_Z = onFjord(8, 0.5) -- (415, -10)

----------------------------------------------------------------------------------------------------
-- The ground: snow, frozen earth and ice, the roads, the fjord
----------------------------------------------------------------------------------------------------

block("Snow", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
for _ = 1, 46 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-390, 390)
	local roll = rng:NextNumber()
	patch(if roll < 0.35 then "Glacier" elseif roll < 0.65 then "Ground" elseif roll < 0.85 then "Grass" else "Rock", x, z, rng:NextNumber(8, 24))
end

-- Ravenhold: trampled snow and plank walks round the longhouses
block("Ground", TOWN.X, FLOOR - 2, TOWN.Z, 196, 4, 156, 0, false)
patch("Cobblestone", -325, 245, 22) -- the fire ring
patch("Cobblestone", TOWN_WP.X, TOWN_WP.Z, 14)
patch("Pavement", WAYGATE.X, WAYGATE.Z, 18)
strip("WoodPlanks", -300, 162, -300, 230, 10)
strip("WoodPlanks", -222, 245, -300, 245, 10)

-- the fjord: slate banks, black water (solid), frozen crossings of glacier ice
local rivers = {}
do
	for i = 1, #FJORD - 1 do
		local a, b = FJORD[i], FJORD[i + 1]
		strip("Slate", a[1], a[2], b[1], b[2], FJORD_WIDTH + 14)
	end
	for _, p in FJORD do
		patch("Slate", p[1], p[2], (FJORD_WIDTH + 14) / 2)
	end
	local function water(x1: number, z1: number, x2: number, z2: number)
		local dx, dz = x2 - x1, z2 - z1
		local length = math.sqrt(dx * dx + dz * dz)
		if length < 0.5 then
			return
		end
		local yaw = yawOf(dx, dz)
		block("Air", (x1 + x2) / 2, FLOOR - 4, (z1 + z2) / 2, FJORD_WIDTH, 8, length, yaw, false)
		block("Water", (x1 + x2) / 2, FLOOR - 5.5, (z1 + z2) / 2, FJORD_WIDTH, 5, length, yaw, true)
	end
	for i = 1, #FJORD - 1 do
		local a, b = FJORD[i], FJORD[i + 1]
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
	-- round the bends
	for i = 2, #FJORD - 1 do
		local p = FJORD[i]
		cylinder("Air", p[1], FLOOR - 4, p[2], 8, FJORD_WIDTH / 2, false)
		cylinder("Water", p[1], FLOOR - 5.5, p[2], 5, FJORD_WIDTH / 2, true)
	end
	-- the frozen crossings (walkable ice at the floor)
	for i, t in CROSSINGS do
		local x, z, yaw = onFjord(i, t)
		block("Glacier", x, FLOOR - 2, z, FJORD_WIDTH + 12, 4, CROSSING_GAP, yaw, false)
		patch("Ice", x + rng:NextNumber(-6, 6), z + rng:NextNumber(-6, 6), 12)
	end
	table.insert(rivers, { Points = FJORD, Width = FJORD_WIDTH })
end

-- roads (packed snow and plank walks)
local NORTH_ROAD = { { -300, 160 }, { -290, 100 }, { -262, 50 }, { WEST_X, WEST_Z + 34 }, { WEST_X, WEST_Z - 34 }, { -240, -90 }, { -270, -150 }, { -300, -190 } }
local EAST_ROAD = { { -222, 245 }, { -150, 250 }, { -90, 236 }, { 10, 224 }, { 110, 226 }, { 200, 232 }, { 300, 190 }, { 380, 120 }, { 412, 50 }, { EAST_X, EAST_Z + 34 }, { EAST_X, EAST_Z - 34 }, { 400, -100 }, { 392, -190 } }
local MID_ROAD = { { 10, 224 }, { 10, 150 }, { 28, 70 }, { MID_X, MID_Z + 34 }, { MID_X, MID_Z - 34 }, { CROSSING_WP.X, CROSSING_WP.Z }, { 110, -100 }, { 160, -120 } }
local THRONE_ROAD = { { CROSSING_WP.X, CROSSING_WP.Z }, { 36, -160 }, { 24, -230 }, { BOSS.X, BOSS.Z + 50 } }
local FALLS_ROAD = { { 160, -120 }, { 220, -190 }, { FALLS_WP.X, FALLS_WP.Z }, { 340, -260 }, { 392, -190 } }
road("North road", "Ground", 14, NORTH_ROAD)
road("East road", "Ground", 14, EAST_ROAD)
road("Skald's road", "Ground", 14, MID_ROAD)
road("Throne road", "Cobblestone", 12, THRONE_ROAD)
road("Falls road", "Ground", 12, FALLS_ROAD)
road("Rimewood path", "Ground", 10, { { -90, 236 }, { -60, 262 } })
road("Den path", "Ground", 10, { { 200, 232 }, { 214, 270 } })

-- plazas and camp grounds
patch("Cobblestone", CROSSING_WP.X, CROSSING_WP.Z, 18)
patch("Glacier", FALLS_WP.X, FALLS_WP.Z, 20)
patch("Cobblestone", FALLS_WP.X, FALLS_WP.Z, 12)
patch("Grass", -40, 240, 50) -- Rimewood
patch("Ground", 210, 250, 50) -- Wolfden
patch("Rock", 216, 266, 16)
patch("Ground", -300, -215, 50) -- Draugr Barrows
patch("Ground", 175, -105, 50) -- the Drowned Hulk
patch("Glacier", 390, -255, 54) -- Glacier's Maw
patch("Ice", 390, -255, 30)
patch("Glacier", BOSS.X, BOSS.Z, 60) -- Jotun's Throne
patch("Ice", BOSS.X, BOSS.Z, 44)
patch("Cobblestone", BOSS.X, BOSS.Z, 18)

----------------------------------------------------------------------------------------------------
-- Boundaries: ice cliffs north (with frozen falls), rock cliffs west, a snowy ridge east, drifts south
----------------------------------------------------------------------------------------------------

for x = -600, 600, 60 do
	local cx = x + 30
	local h = rng:NextNumber(52, 74)
	block(if rng:NextNumber() < 0.55 then "Glacier" else "Rock", cx, FLOOR + h / 2 - 8, -448, 64, h + 16, 84)
	block("Snow", cx + rng:NextNumber(-6, 6), FLOOR + h + 2, -452, 56, 10, 70)
end
for x = -540, 540, 24 do
	local material = if rng:NextNumber() < 0.5 then "Glacier" else "Rock"
	ball(material, x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -410 + rng:NextNumber(-4, 2), rng:NextNumber(11, 18))
end
-- west: dark rock under snow
for z = -500, 500, 60 do
	local h = rng:NextNumber(44, 62)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Slate", -549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	block("Snow", -552, FLOOR + h + 2, z + 30, 70, 10, 56)
end
for z = -400, 400, 24 do
	ball(if rng:NextNumber() < 0.5 then "Rock" else "Snow", -510 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17))
end
-- east: a lower snowy ridge
for z = -500, 500, 60 do
	local h = rng:NextNumber(24, 34)
	block(if rng:NextNumber() < 0.6 then "Snow" else "Rock", 549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -390, 390, 26 do
	ball(if rng:NextNumber() < 0.6 then "Snow" else "Rock", 511 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(0, 6), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 15))
end
-- south: low drifts (the camera's side)
block("Snow", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	ball(if rng:NextNumber() < 0.8 then "Snow" else "Rock", x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 428 + rng:NextNumber(-4, 6), r)
end
-- the fjord's mouths under the west and east cliffs: the water runs on (no collision needed: the cliffs close it)
block("Air", -620, FLOOR - 4, 20, 140, 8, FJORD_WIDTH, 0, false)
block("Water", -620, FLOOR - 5.5, 20, 140, 5, FJORD_WIDTH, 0, false)
block("Air", 620, FLOOR - 4, -10, 140, 8, FJORD_WIDTH, 0, false)
block("Water", 620, FLOOR - 5.5, -10, 140, 5, FJORD_WIDTH, 0, false)

----------------------------------------------------------------------------------------------------
-- Backdrop (Solid = false): far ground FIRST; snowbound peaks on every side, the open sea west
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Snow", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2400), Yaw = 0, Solid = false })
local function peak(x: number, z: number)
	local h = rng:NextNumber(110, 200)
	local w = rng:NextNumber(120, 200)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Slate", x, FLOOR + h / 2 - 10, z, w, h + 20, rng:NextNumber(110, 170), rng:NextNumber(-25, 25), false)
	block("Snow", x + rng:NextNumber(-15, 15), FLOOR + h + rng:NextNumber(2, 12), z + rng:NextNumber(-15, 15), w * 0.7, rng:NextNumber(18, 34), w * 0.6, rng:NextNumber(-30, 30), false)
	ball("Glacier", x + rng:NextNumber(-30, 30), FLOOR + h * 0.6, z + rng:NextNumber(-30, 30), w * 0.3, false)
end
for x = -1050, 1050, 130 do
	peak(x + rng:NextNumber(-30, 30), -650 - rng:NextNumber(0, 170))
end
for z = -900, 700, 130 do
	peak(-720 - rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
	peak(720 + rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
end
for x = -1200, 1200, 100 do
	for z = 540, 1100, 120 do
		ball("Snow", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end

----------------------------------------------------------------------------------------------------
-- Interior landforms: snowy crags (low on the camera's side), the wolves' den, barrow mounds
----------------------------------------------------------------------------------------------------

crag(-450, -300, 26, 26)
crag(-420, -60, 20, 14)
crag(-140, -340, 20, 22)
crag(120, -340, 18, 22)
crag(470, -330, 20, 18)
crag(-150, 120, 14, 8)
crag(130, 120, 13, 8)
crag(460, 200, 18, 10)
crag(-470, 360, 18, 9)
crag(120, 340, 18, 9)
crag(330, 330, 16, 8)
-- the Wolfden: a horseshoe of rock open to the south
crag(186, 290, 16, 12)
crag(240, 292, 15, 11)
crag(258, 258, 12, 9)
-- the Draugr Barrows: three snow-covered burial mounds
for _, m in { { -330, -244, 18 }, { -262, -236, 15 }, { -310, -180, 12 } } do
	ball("Ground", m[1], FLOOR - m[3] + 7, m[2], m[3])
	ball("Snow", m[1], FLOOR - m[3] + 8.5, m[2], m[3] * 0.9)
end

----------------------------------------------------------------------------------------------------
-- Ravenhold: the palisade, the jarl's hall and two longhouses, the fire ring, the waypoint, the Waygate home
----------------------------------------------------------------------------------------------------

-- north (gate at x -300 to the fjord road), east (gate at z 245), south (the camera side), west
wall("LogWall", -420, 160, -220, 160, 0, { { 108, 132 } }, 6)
wall("LogWall", -220, 160, -220, 320, -90, { { 72, 98 } }, 6)
wall("LogWall", -220, 320, -420, 320, 180, nil, 6)
wall("LogWall", -420, 320, -420, 160, 90, nil, 6)
for _, corner in { { -420, 160 }, { -220, 160 }, { -220, 320 }, { -420, 320 } } do
	prop("Watchtower", corner[1], corner[2], 0, 1)
end
prop("Longhouse", -345, 192, 0, 1, 0, { Length = 48, Width = 20, Hall = true }) -- the jarl's hall
prop("Longhouse", -392, 262, 90, 1, 0, { Length = 40, Width = 18 })
prop("Longhouse", -255, 190, 90, 1, 0, { Length = 34, Width = 16 })
prop("Bonfire", -325, 245, 0, 1.4)
prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Frostveil_Ravenhold" })
prop("Waygate", WAYGATE.X, WAYGATE.Z, 0, 1, 0, { Id = "Frostveil_Waygate", Color = Color3.fromRGB(140, 220, 255) })
prop("Stash", -262, 226, -90)
prop("Runestone", -300, 214, 0, 1)
prop("Runestone", -360, 290, 30, 0.8)
prop("FireBowl", -300, 168, 0, 0.8)
prop("FireBowl", -230, 236, 0, 0.8)
prop("FireBowl", -230, 256, 0, 0.8)
for _, p in { { -405, 178 }, { -236, 306 }, { -404, 306 }, { -236, 214 } } do
	prop("Pine", p[1], p[2], rng:NextNumber(0, 360), 0.85)
end

----------------------------------------------------------------------------------------------------
-- Landmarks along the roads: runestones at the crossings, the waypoints, the frozen falls
----------------------------------------------------------------------------------------------------

prop("Waypoint", CROSSING_WP.X, CROSSING_WP.Z, 0, 1, 0, { Id = "Frostveil_Crossing" })
prop("Waypoint", FALLS_WP.X, FALLS_WP.Z, 0, 1, 0, { Id = "Frostveil_Falls" })
for _, c in { { WEST_X, WEST_Z }, { MID_X, MID_Z }, { EAST_X, EAST_Z } } do
	prop("Runestone", c[1] - 26, c[2] + 40, 20, 0.9)
	prop("Runestone", c[1] + 26, c[2] - 40, -160, 0.9)
end
-- floes and pressure ridges on the open water (decor; the water's own collision holds)
for i = 1, #FJORD - 1 do
	local a, b = FJORD[i], FJORD[i + 1]
	for _ = 1, 3 do
		local t = rng:NextNumber(0.1, 0.9)
		if not (CROSSINGS[i] and math.abs(t - CROSSINGS[i]) < 0.3) then
			prop("IceFloe", a[1] + (b[1] - a[1]) * t + rng:NextNumber(-10, 10), a[2] + (b[2] - a[2]) * t + rng:NextNumber(-8, 8), rng:NextNumber(0, 360), rng:NextNumber(0.8, 1.6), -3)
		end
	end
end
-- the frozen falls on the north cliffs
prop("FrozenFall", BOSS.X, -398, 0, 1.6, 0, { Height = 60, Width = 34 })
prop("FrozenFall", 262, -398, 0, 1.2, 0, { Height = 52, Width = 26 })
prop("FrozenFall", -190, -398, 0, 1, 0, { Height = 48, Width = 22 })
prop("FrozenFall", -480, -150, 90, 1, 0, { Height = 44, Width = 20 })
-- the aurora over the northern peaks (always faint; it burns at night when the sky goes dark)
for i = 0, 4 do
	prop("Aurora", -500 + i * 250, -720 + (i % 2) * 60, 0, 1, 150 + (i % 3) * 30, { Length = 320, Seed = i })
end

----------------------------------------------------------------------------------------------------
-- Camps and their dressing
----------------------------------------------------------------------------------------------------

-- Rimewood (32-34): a ring of old pines, a hunters' fire gone cold
prop("Bonfire", -40, 238, 0, 0.9, 0, { Cold = true })
prop("Runestone", -72, 214, 40, 0.8)
-- Wolfden (33-35): bones and a ruined hunting lodge
prop("Longhouse", 168, 214, 20, 0.8, 0, { Length = 24, Width = 14, Ruined = true })
prop("Bones", 206, 252, 0, 1.2)
prop("Bones", 226, 236, 0, 1)
-- Draugr Barrows (34-36): runestones round the mounds
for i = 0, 5 do
	local a = math.rad(i * 60 + 15)
	prop("Runestone", -300 + math.cos(a) * 48, -215 + math.sin(a) * 40, -math.deg(a) + 90, 1)
end
prop("FireBowl", -300, -168, 0, 0.9, 0, { Cold = true })
-- the Drowned Hulk (36-38): a longship frozen into the north shore, listing toward the water
prop("Longship", 172, -48, yawOf(130, 30) - 90, 1.5, -2.5, { Tilt = 14, Broken = true })
prop("Longship", -470, 70, 80, 0.9, -3.5, { Tilt = -22, Broken = true }) -- a second wreck in the west, half sunk
prop("Runestone", 150, -130, 0, 1)
prop("FireBowl", 200, -128, 0, 0.9)
-- Glacier's Maw (38-40): ice spires torn up through the snow
for _, s in { { 372, -282, 1.3 }, { 418, -268, 1.1 }, { 388, -226, 0.9 }, { 352, -244, 0.8 }, { 430, -300, 1.5 }, { 340, -300, 1 } } do
	prop("IceSpire", s[1], s[2], rng:NextNumber(0, 360), s[3])
end
-- Jotun's Throne (boss): the ice throne under the great fall, a ring of broken runestones
prop("JotunThrone", BOSS.X, BOSS.Z - 58, 0, 1.4)
for _, angle in { 200, 240, 300, 340, 160, 20 } do
	local r = math.rad(angle)
	prop("Runestone", BOSS.X + math.cos(r) * 50, BOSS.Z + math.sin(r) * 46, -angle + 90, 1.1)
end
prop("FireBowl", BOSS.X - 26, BOSS.Z + 34, 0, 1.1)
prop("FireBowl", BOSS.X + 26, BOSS.Z + 34, 0, 1.1)

----------------------------------------------------------------------------------------------------
-- Pines (north and west of the paths, in woods and clumps), ice spires, kept off roads, camps, plazas and the fjord
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ CROSSING_WP.X, CROSSING_WP.Z, 26 },
	{ FALLS_WP.X, FALLS_WP.Z, 26 },
	{ BOSS.X, BOSS.Z, 96 },
	{ -40, 240, 40 },
	{ 210, 250, 52 },
	{ -300, -215, 58 },
	{ 175, -105, 56 },
	{ 390, -255, 60 },
	{ 172, -48, 34 },
}
local function open(x: number, z: number, margin: number): boolean
	if x > -436 and x < -204 and z > 144 and z < 336 then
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
	if polyDistance(x, z, FJORD) < FJORD_WIDTH / 2 + 8 + margin then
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
			if dx * dx + dz * dz < 64 then
				return false
			end
		end
	end
	return true
end
local function grove(kind: string, count: number, x0: number, x1: number, z0: number, z1: number, margin: number, scaleMin: number, scaleMax: number, options: any?)
	local placed = 0
	for _ = 1, count * 6 do
		if placed >= count then
			break
		end
		local x, z = rng:NextNumber(x0, x1), rng:NextNumber(z0, z1)
		if open(x, z, margin) then
			prop(kind, x, z, rng:NextNumber(0, 360), rng:NextNumber(scaleMin, scaleMax), 0, options)
			placed += 1
		end
	end
end
-- Rimewood: a dense ring of pines round the camp
for i = 0, 13 do
	local a = math.rad(i * (360 / 14) + rng:NextNumber(-8, 8))
	local r = rng:NextNumber(52, 70)
	local x, z = -40 + math.cos(a) * r, 240 + math.sin(a) * r * 0.8
	if open(x, z, 2) then
		prop("Pine", x, z, rng:NextNumber(0, 360), rng:NextNumber(0.9, 1.25))
	end
end
grove("Pine", 28, -500, -100, 60, 390, 8, 0.85, 1.3) -- the woods south-west of the fjord
grove("Pine", 18, 60, 480, 60, 390, 8, 0.85, 1.25)
grove("Pine", 22, -500, -60, -390, -60, 8, 0.85, 1.3) -- north-west
grove("Pine", 12, 60, 330, -390, -150, 8, 0.85, 1.2)
grove("Pine", 8, 420, 500, -390, -120, 8, 0.9, 1.2)
grove("IceSpire", 8, -480, 480, -380, -60, 10, 0.5, 0.9)
grove("Runestone", 5, -480, 480, -380, 380, 10, 0.8, 1)

----------------------------------------------------------------------------------------------------
-- Ground clutter: frosted stones, dry grass through the snow, frozen shrubs, old bones (no collision)
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 22 }, { WAYGATE.X, WAYGATE.Z, 22 }, { -325, 245, 24 }, { CROSSING_WP.X, CROSSING_WP.Z, 20 }, { FALLS_WP.X, FALLS_WP.Z, 20 }, { BOSS.X, BOSS.Z, 50 } }
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, FJORD) < FJORD_WIDTH / 2 + 2 then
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
for _ = 1, 640 do
	local x, z = rng:NextNumber(-500, 500), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.4 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.9, 1.3), { Dry = true })
	elseif roll < 0.72 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.3))
	elseif roll < 0.92 then
		scatterAt("Shrub", x, z, rng:NextNumber(0.6, 1))
	else
		scatterAt("Bones", x, z, rng:NextNumber(0.8, 1.1))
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

return table.freeze({
	Id = "Frostveil",
	Name = "The Drowned Glacier",
	Kind = "World",
	Portal = table.freeze({
		RequiredLevel = 45,
		Name = "Frostveil",
		Title = "The Drowned Glacier",
		Blurb = "A fjord locked in a winter that will not end. The drowned rise from the black water, wolves hunt the pines, and a frost jotun sits enthroned beneath the frozen falls.",
		Color = Color3.fromRGB(140, 220, 255),
		Arrival = "Frostveil_Ravenhold",
	}),
	Level = table.freeze({ 45, 55 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Frostveil",
	Kit = "Asphodel",
	Scatter = scatter,
	LightScale = 0.85, -- a low pale sun: the fires carry the warmth
	MaxLights = 64,
	-- blue-white snow, green-blue glacier ice, dark wet rock, frozen earth. Polish step 2: the snow a shade off white
	-- and the slate paths lighter, so the snowfield keeps its form under the sun and the paths stop reading as stains
	MaterialColors = table.freeze({
		Snow = Color3.fromRGB(198, 208, 222), -- a touch darker and bluer: the bright snow blew out
		Glacier = Color3.fromRGB(150, 206, 232),
		Ice = Color3.fromRGB(186, 224, 244),
		Rock = Color3.fromRGB(92, 100, 114),
		Slate = Color3.fromRGB(96, 106, 120),
		Basalt = Color3.fromRGB(48, 54, 66),
		Ground = Color3.fromRGB(120, 112, 104),
		Grass = Color3.fromRGB(126, 142, 126),
		LeafyGrass = Color3.fromRGB(104, 124, 110),
		Cobblestone = Color3.fromRGB(128, 132, 140),
		Pavement = Color3.fromRGB(150, 156, 166),
		WoodPlanks = Color3.fromRGB(112, 84, 62),
		Mud = Color3.fromRGB(60, 58, 58),
	}),
	-- the fjord: black-green sea under a skin of cold light
	WaterColor = Color3.fromRGB(20, 46, 60),
	WaterTransparency = 0.25,
	WaterReflectance = 0.7,
	WaterWaveSize = 0.05,
	WaterWaveSpeed = 4,
	Greybox = table.freeze({ Material = "Slate", Color = Color3.fromRGB(132, 140, 152), Dark = Color3.fromRGB(90, 96, 108), Floor = Color3.fromRGB(150, 156, 166) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(120, 128, 142), Color3.fromRGB(150, 158, 170), Color3.fromRGB(206, 216, 228) }),
		Shrub = Color3.fromRGB(86, 74, 64),
		ShrubLeaf = Color3.fromRGB(150, 174, 170),
		Tuft = Color3.fromRGB(150, 166, 150),
		TuftDry = Color3.fromRGB(196, 186, 150),
	}),
	ClearSize = Vector3.new(2700, 320, 2500),
	StartWaypoint = "Frostveil_Ravenhold",
	Waypoints = table.freeze({
		table.freeze({ Id = "Frostveil_Ravenhold", Name = "Ravenhold", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Frostveil_Crossing", Name = "Skald's Crossing", Position = CROSSING_WP }),
		table.freeze({ Id = "Frostveil_Falls", Name = "The Frozen Falls", Position = FALLS_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "Ravenhold", Name = "Ravenhold", Center = TOWN, Radius = 125 }),
	}),
	Town = table.freeze({
		Id = "Ravenhold",
		Name = "Ravenhold",
		Center = TOWN,
		Waypoint = "Frostveil_Ravenhold",
		Stash = v(-262, 226),
		Vendors = table.freeze({}),
	}),
	-- Regions (ONLINE.md wave 4 contract): named areas with their level bands; every camp names its region
	Regions = freezeList({
		{ Id = "Ravenhold", Name = "Ravenhold", Center = TOWN, Radius = 140, Levels = table.freeze({ 45, 45 }) },
		{ Id = "Rimewood", Name = "The Rimewood", Center = v(-40, 240), Radius = 120, Levels = table.freeze({ 45, 48 }), Theme = "Frost Wraiths" },
		{ Id = "Wolfden", Name = "The Wolfden", Center = v(220, 250), Radius = 120, Levels = table.freeze({ 46, 49 }), Theme = "Rimewolves" },
		{ Id = "DraugrBarrows", Name = "The Draugr Barrows", Center = v(-300, -210), Radius = 130, Levels = table.freeze({ 48, 50 }), Theme = "Draugr" },
		{ Id = "DrownedHulk", Name = "The Drowned Hulk", Center = v(170, -95), Radius = 120, Levels = table.freeze({ 50, 53 }), Theme = "The Drowned" },
		{ Id = "GlacierMaw", Name = "The Glacier's Maw", Center = v(380, -255), Radius = 120, Levels = table.freeze({ 53, 55 }), Theme = "Trolls and Golems" },
		{ Id = "JotunThrone", Name = "Jotun's Throne", Center = BOSS, Radius = 95, Levels = table.freeze({ 55, 55 }), Theme = "Hrimthurs" },
	}),
	Camps = freezeList({
		{
			Id = "Rimewood",
			Name = "The Rimewood",
			Region = "Rimewood",
			Center = v(-40, 240),
			Radius = 48,
			Level = table.freeze({ 45, 48 }),
			Mobs = table.freeze({ { "frost_wraith", 3 }, { "rimewolf", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-58, 236), v(-20, 246) }),
			EliteChance = 0.06,
			Respawn = 60,
		},
		{
			Id = "Wolfden",
			Name = "The Wolfden",
			Region = "Wolfden",
			Center = v(210, 250),
			Radius = 50,
			Level = table.freeze({ 46, 49 }),
			Mobs = table.freeze({ { "rimewolf", 3 }, { "frost_wraith", 1 } }),
			Count = 7,
			Packs = 3,
			Spots = table.freeze({ v(196, 244), v(226, 244), v(212, 268) }),
			EliteChance = 0.08,
			Respawn = 60,
		},
		{
			Id = "DraugrBarrows",
			Name = "The Draugr Barrows",
			Region = "DraugrBarrows",
			Center = v(-300, -212),
			Radius = 54,
			Level = table.freeze({ 48, 50 }),
			Mobs = table.freeze({ { "draugr", 3 }, { "valkyrie", 1 } }),
			Count = 8,
			Packs = 2,
			Spots = table.freeze({ v(-296, -210), v(-280, -200) }),
			EliteChance = 0.09,
			Respawn = 65,
		},
		{
			Id = "DrownedHulk",
			Name = "The Drowned Hulk",
			Region = "DrownedHulk",
			Center = v(175, -105),
			Radius = 52,
			Level = table.freeze({ 50, 53 }),
			Mobs = table.freeze({ { "draugr", 2 }, { "valkyrie", 2 }, { "frost_troll", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(158, -104), v(194, -110), v(176, -134) }),
			EliteChance = 0.12,
			Respawn = 70,
		},
		{
			Id = "GlacierMaw",
			Name = "The Glacier's Maw",
			Region = "GlacierMaw",
			Center = v(390, -255),
			Radius = 54,
			Level = table.freeze({ 53, 55 }),
			Mobs = table.freeze({ { "rime_golem", 2 }, { "frost_troll", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(376, -258), v(404, -250), v(392, -280) }),
			EliteChance = 0.18,
			Respawn = 75,
		},
	}),
	Boss = table.freeze({
		Id = "Hrimthurs",
		Name = "Hrimthurs",
		MobId = "hrimthurs",
		Level = 55,
		Respawn = 600,
		Center = BOSS,
		Radius = 56,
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
