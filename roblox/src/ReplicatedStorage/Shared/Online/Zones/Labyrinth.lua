-- World 3 of Pantheon Online's Waygates (roblox/ONLINE.md "Wave 5: One World, One Style", Zones stream): the Sunken
-- Labyrinth, level 55-65. The drowned palace of Minos on a sea-worn Aegean shore. A canal of green sea water cuts the
-- shore west to east and is crossed at three causeways. South of it: the walled harbour town of Amnisos
-- (south-west), the Reed Marsh, the Serpent Stair and the Siren Shoals on their lagoon. North of it: the Flooded
-- Halls of the old palace, the Broken Maze (its walls ring the open Heart of the Maze, where the Bosses stream's world
-- bosses rise: see BossArenas), the Petrified Gallery, the Drowned Sanctum and, under the northern sea cliffs and
-- their caves, the Court of Horns where Zodd the Immortal waits (zone boss, level 65).
--
-- Reached through the Waygates only (Kind = "World"; Services/Online/PortalService). Same data format and frame as
-- Frostveil.lua: positions LOCAL to the zone origin (WorldOrigin + Zones/Index Offsets.Labyrinth), +Y up, -Z north,
-- walkable ground flat at FloorY, height only in impassable shapes. The camera looks from the south-east: tall walls,
-- cliffs and columns stay north and west of the paths, and the maze is open on its south side.

local FLOOR = 0
local rng = Random.new(20270105) -- deterministic: client and server get the same zone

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

-- A sea-worn limestone crag (impassable): a rock mass, a pale cap, boulders at its foot.
local function crag(x: number, z: number, radius: number, height: number)
	ball("Rock", x, FLOOR + height - radius, z, radius)
	ball("Limestone", x + rng:NextNumber(-0.2, 0.2) * radius, FLOOR + height - radius * 0.6, z + rng:NextNumber(-0.2, 0.2) * radius, radius * 0.7)
	cylinder("Rock", x + rng:NextNumber(-2, 2), FLOOR + height * 0.3 - 2, z + rng:NextNumber(-2, 2), height * 0.6 + 4, radius * 0.7)
	for _ = 1, 3 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = radius * 0.85 + rng:NextNumber(-1, 3)
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Limestone", x + math.cos(a) * r, FLOOR + rng:NextNumber(-1, 2), z + math.sin(a) * r, rng:NextNumber(4.5, 7))
	end
end

-- An impassable pool of sea water sunk below the floor (round), with a muddy rim.
local function pool(x: number, z: number, radius: number)
	patch("Mud", x, z, radius + 5)
	cylinder("Air", x, FLOOR - 4, z, 8, radius, false)
	cylinder("Water", x, FLOOR - 5.5, z, 5, radius, true)
end

----------------------------------------------------------------------------------------------------
-- The layout
----------------------------------------------------------------------------------------------------

local TOWN = v(-330, 250) -- Amnisos: walls x -430..-230, z 170..330
local TOWN_WP = v(-295, 255)
local WAYGATE = v(-330, 302)
local STASH = v(-262, 222)
local STAIR_WP = v(25, 302)
local MAZEGATE_WP = v(25, 116)
local HORNS_WP = v(185, -255)
local BOSS = v(60, -318)
local HEART = v(0, 0) -- the Heart of the Maze: the world-boss arena (open floor, radius 105; columns and fires at 108+)

-- the canal, west to east; stone causeways on segments 2, 5 and 8 at t
local CANAL = { { -560, 80 }, { -420, 90 }, { -300, 110 }, { -170, 150 }, { -40, 175 }, { 90, 165 }, { 220, 130 }, { 340, 110 }, { 460, 100 }, { 560, 90 } }
local CANAL_WIDTH = 40
local CROSSINGS = { [2] = 0.75, [5] = 0.5, [8] = 0.4 }
local CROSSING_GAP = 38
local function onCanal(segment: number, t: number): (number, number, number)
	local a, b = CANAL[segment], CANAL[segment + 1]
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, yawOf(b[1] - a[1], b[2] - a[2])
end
local WEST_X, WEST_Z = onCanal(2, 0.75) -- (-330, 105)
local MID_X, MID_Z = onCanal(5, 0.5) -- (25, 170)
local EAST_X, EAST_Z = onCanal(8, 0.4) -- (388, 106)

----------------------------------------------------------------------------------------------------
-- The ground: sun-dried earth and limestone, the roads, the canal
----------------------------------------------------------------------------------------------------

block("Ground", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
for _ = 1, 50 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-390, 390)
	local roll = rng:NextNumber()
	patch(if roll < 0.35 then "Grass" elseif roll < 0.6 then "Limestone" elseif roll < 0.82 then "Sand" else "LeafyGrass", x, z, rng:NextNumber(8, 26))
end

-- Amnisos: paved lanes round a sacred fire
block("Pavement", TOWN.X, FLOOR - 2, TOWN.Z, 196, 4, 156, 0, false)
patch("Cobblestone", -330, 248, 20) -- the fire court
patch("Limestone", TOWN_WP.X, TOWN_WP.Z, 14)
patch("Limestone", WAYGATE.X, WAYGATE.Z, 18)
strip("Cobblestone", -330, 172, -330, 232, 10)
strip("Cobblestone", -232, 250, -310, 250, 10)

-- the canal: limestone banks, green sea water (solid), causeways of paving
local rivers = {}
do
	for i = 1, #CANAL - 1 do
		local a, b = CANAL[i], CANAL[i + 1]
		strip("Limestone", a[1], a[2], b[1], b[2], CANAL_WIDTH + 14)
	end
	for _, p in CANAL do
		patch("Limestone", p[1], p[2], (CANAL_WIDTH + 14) / 2)
	end
	local function water(x1: number, z1: number, x2: number, z2: number)
		local dx, dz = x2 - x1, z2 - z1
		local length = math.sqrt(dx * dx + dz * dz)
		if length < 0.5 then
			return
		end
		local yaw = yawOf(dx, dz)
		block("Air", (x1 + x2) / 2, FLOOR - 4, (z1 + z2) / 2, CANAL_WIDTH, 8, length, yaw, false)
		block("Water", (x1 + x2) / 2, FLOOR - 5.5, (z1 + z2) / 2, CANAL_WIDTH, 5, length, yaw, true)
	end
	for i = 1, #CANAL - 1 do
		local a, b = CANAL[i], CANAL[i + 1]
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
	for i = 2, #CANAL - 1 do
		local p = CANAL[i]
		cylinder("Air", p[1], FLOOR - 4, p[2], 8, CANAL_WIDTH / 2, false)
		cylinder("Water", p[1], FLOOR - 5.5, p[2], 5, CANAL_WIDTH / 2, true)
	end
	-- the causeways (walkable paving at the floor) and their bridges
	for i, t in CROSSINGS do
		local x, z, yaw = onCanal(i, t)
		block("Pavement", x, FLOOR - 2, z, CANAL_WIDTH + 12, 4, CROSSING_GAP, yaw, false)
		prop("Bridge", x, z, yaw + 90, 1, 0, { Style = "Stone", Length = CANAL_WIDTH + 10 })
	end
	table.insert(rivers, { Points = CANAL, Width = CANAL_WIDTH })
end

-- roads (paved processional ways and packed earth)
local NORTH_ROAD = { { -330, 170 }, { -330, 140 }, { WEST_X, WEST_Z + 32 }, { WEST_X, WEST_Z - 32 }, { -320, 20 }, { -300, -40 }, { -280, -150 }, { -290, -236 } }
local EAST_ROAD = { { -230, 250 }, { -160, 258 }, { -60, 246 }, { 25, 252 }, { 110, 260 }, { 230, 250 }, { 320, 226 }, { 372, 186 }, { EAST_X, EAST_Z + 32 }, { EAST_X, EAST_Z - 32 }, { 380, 30 }, { 362, -50 }, { 330, -110 } }
local MAZE_ROAD = { { 25, 252 }, { 25, 200 }, { MID_X, MID_Z + 30 }, { MID_X, MID_Z - 30 }, { MAZEGATE_WP.X, MAZEGATE_WP.Z }, { 12, 70 } }
local COURT_ROAD = { { 0, -96 }, { 6, -150 }, { 20, -210 }, { 40, -250 }, { BOSS.X, BOSS.Z + 54 } }
local GALLERY_ROAD = { { 330, -110 }, { 270, -140 }, { 240, -220 }, { HORNS_WP.X, HORNS_WP.Z }, { 130, -280 }, { BOSS.X + 52, BOSS.Z + 22 } }
road("Harbour road", "Cobblestone", 14, EAST_ROAD)
road("Palace road", "Cobblestone", 14, NORTH_ROAD)
road("Maze road", "Pavement", 14, MAZE_ROAD)
road("Court of Horns road", "Pavement", 12, COURT_ROAD)
road("Gallery road", "Ground", 12, GALLERY_ROAD)
road("Pilgrims' stair", "Pavement", 10, { { 25, 252 }, { STAIR_WP.X, STAIR_WP.Z } })
road("Marsh path", "Ground", 10, { { -110, 252 }, { -110, 272 } })
road("Shoals path", "Ground", 10, { { 330, 228 }, { 372, 246 } })

-- plazas and camp grounds
patch("Pavement", STAIR_WP.X, STAIR_WP.Z, 16)
patch("Pavement", MAZEGATE_WP.X, MAZEGATE_WP.Z, 18)
patch("Pavement", HORNS_WP.X, HORNS_WP.Z, 16)
patch("Mud", -110, 292, 54) -- the Reed Marsh
patch("LeafyGrass", -110, 292, 36)
patch("Limestone", 160, 296, 46) -- the Serpent Stair
patch("Sand", 392, 250, 56) -- the Siren Shoals
patch("Pavement", -360, -84, 56) -- the Flooded Halls
patch("Limestone", 340, -175, 54) -- the Petrified Gallery
patch("Pavement", -300, -305, 56) -- the Drowned Sanctum
-- the Heart of the Maze: a great round mosaic court
patch("Limestone", HEART.X, HEART.Z, 112)
patch("Pavement", HEART.X, HEART.Z, 100)
patch("Cobblestone", HEART.X, HEART.Z, 34)
patch("Pavement", HEART.X, HEART.Z, 14)
-- the Court of Horns
patch("Limestone", BOSS.X, BOSS.Z, 62)
patch("Pavement", BOSS.X, BOSS.Z, 46)
patch("Cobblestone", BOSS.X, BOSS.Z, 18)

----------------------------------------------------------------------------------------------------
-- Boundaries: sea cliffs north (with caves), rock cliffs west, cliffs east over the canal mouth, dunes south
----------------------------------------------------------------------------------------------------

for x = -600, 600, 60 do
	local cx = x + 30
	local h = rng:NextNumber(46, 66)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Limestone", cx, FLOOR + h / 2 - 8, -448, 64, h + 16, 84)
	block("Grass", cx + rng:NextNumber(-6, 6), FLOOR + h + 1, -452, 56, 6, 70)
end
for x = -540, 540, 24 do
	ball(if rng:NextNumber() < 0.55 then "Rock" else "Limestone", x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -410 + rng:NextNumber(-4, 2), rng:NextNumber(11, 18))
end
for z = -500, 500, 60 do
	local h = rng:NextNumber(40, 58)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Limestone", -549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	block("Grass", -552, FLOOR + h + 1, z + 30, 70, 6, 56)
end
for z = -400, 400, 24 do
	ball(if rng:NextNumber() < 0.5 then "Rock" else "Limestone", -510 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17))
end
for z = -500, 500, 60 do
	local h = rng:NextNumber(30, 44)
	block(if rng:NextNumber() < 0.6 then "Limestone" else "Rock", 549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -390, 390, 26 do
	ball(if rng:NextNumber() < 0.6 then "Limestone" else "Rock", 511 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(0, 6), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 15))
end
-- south: low dunes and reed banks (the camera's side)
block("Sand", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	ball(if rng:NextNumber() < 0.8 then "Sand" else "Grass", x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 428 + rng:NextNumber(-4, 6), r)
end
-- the canal runs on under the west and east cliffs to the sea
block("Air", -620, FLOOR - 4, 80, 140, 8, CANAL_WIDTH, 0, false)
block("Water", -620, FLOOR - 5.5, 80, 140, 5, CANAL_WIDTH, 0, false)
block("Air", 620, FLOOR - 4, 90, 140, 8, CANAL_WIDTH, 0, false)
block("Water", 620, FLOOR - 5.5, 90, 140, 5, CANAL_WIDTH, 0, false)

----------------------------------------------------------------------------------------------------
-- Backdrop (Solid = false): far ground FIRST; the wine-dark sea north and east with its sea stacks, hills west
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Sand", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2400), Yaw = 0, Solid = false })
-- the open sea past the northern cliffs and the eastern headland
block("Air", 0, FLOOR - 3, -980, 2600, 6, 760, 0, false)
block("Water", 0, FLOOR - 4.5, -980, 2600, 5, 760, 0, false)
block("Air", 980, FLOOR - 3, 80, 640, 6, 1600, 0, false)
block("Water", 980, FLOOR - 4.5, 80, 640, 5, 1600, 0, false)
for _ = 1, 26 do
	local x, z
	if rng:NextNumber() < 0.6 then
		x, z = rng:NextNumber(-1150, 1150), rng:NextNumber(-1250, -700)
	else
		x, z = rng:NextNumber(720, 1200), rng:NextNumber(-600, 800)
	end
	local h = rng:NextNumber(30, 90)
	local w = rng:NextNumber(26, 70)
	block(if rng:NextNumber() < 0.6 then "Limestone" else "Rock", x, FLOOR + h / 2 - 12, z, w, h + 12, w * rng:NextNumber(0.7, 1.2), rng:NextNumber(0, 90), false)
	block("Grass", x, FLOOR + h, z, w * 0.8, 4, w * 0.7, rng:NextNumber(0, 90), false)
end
local function hill(x: number, z: number)
	local h = rng:NextNumber(70, 140)
	local w = rng:NextNumber(140, 220)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Limestone", x, FLOOR + h / 2 - 10, z, w, h + 20, rng:NextNumber(120, 180), rng:NextNumber(-25, 25), false)
	block("Grass", x + rng:NextNumber(-15, 15), FLOOR + h + rng:NextNumber(0, 6), z + rng:NextNumber(-15, 15), w * 0.75, rng:NextNumber(10, 18), w * 0.65, rng:NextNumber(-30, 30), false)
end
for z = -700, 700, 130 do
	hill(-720 - rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
end
for x = -1200, 1200, 100 do
	for z = 540, 1100, 120 do
		ball(if rng:NextNumber() < 0.75 then "Sand" else "Grass", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end

----------------------------------------------------------------------------------------------------
-- Interior landforms: limestone crags (low on the camera's side), the marsh and lagoon pools
----------------------------------------------------------------------------------------------------

crag(-460, -330, 24, 24)
crag(-440, 20, 18, 12)
crag(-150, -360, 18, 20)
crag(450, -340, 20, 18)
crag(470, 180, 16, 10)
crag(-470, 360, 18, 9)
crag(250, 360, 16, 8)
crag(-200, 370, 14, 7)
-- the Reed Marsh pools
pool(-152, 330, 15)
pool(-66, 334, 13)
pool(-176, 290, 9)
pool(-40, 300, 8)
-- the Siren Shoals: a lagoon in the dunes, ringed with sea rocks
pool(440, 296, 34)
pool(396, 322, 14)
for _, r in { { 470, 270, 7 }, { 418, 268, 5 }, { 452, 330, 6 } } do
	ball("Rock", r[1], FLOOR - 2, r[2], r[3])
end
-- the Flooded Halls: sunken basins between the column rows
for _, b in { { -390, -110, 22, 14 }, { -345, -40, 18, 12 }, { -392, -48, 12, 18 } } do
	patch("Mud", b[1], b[2], math.max(b[3], b[4]) * 0.75 + 4)
	block("Air", b[1], FLOOR - 4, b[2], b[3], 8, b[4], 0, false)
	block("Water", b[1], FLOOR - 5.5, b[2], b[3], 5, b[4], 0, true)
end
-- the Drowned Sanctum: its forecourt pool
block("Air", -300, FLOOR - 4, -260, 40, 8, 14, 0, false)
block("Water", -300, FLOOR - 5.5, -260, 40, 5, 14, 0, true)

----------------------------------------------------------------------------------------------------
-- Amnisos: the walls, the hall of the harbour-lords and two houses, the fire court, waypoint and Waygate
----------------------------------------------------------------------------------------------------

-- north (gate at x -330 to the palace road), east (gate at z 250), south (the camera side), west
wall("MinoanWall", -430, 170, -230, 170, { { 88, 112 } }, 7)
wall("MinoanWall", -230, 170, -230, 330, { { 68, 92 } }, 7)
wall("MinoanWall", -230, 330, -430, 330, nil, 5, { Low = true })
wall("MinoanWall", -430, 330, -430, 170, nil, 7)
for _, corner in { { -430, 170 }, { -230, 170 }, { -230, 330 }, { -430, 330 } } do
	prop("MinoanColumn", corner[1], corner[2], 0, 1.1, 0, { Height = 13 })
	prop("FireBowl", corner[1] + (if corner[1] < -300 then 9 else -9), corner[2] + (if corner[2] < 250 then 9 else -9), 0, 0.8)
end
for _, gate in { { -342, 170 }, { -318, 170 } } do
	prop("MinoanColumn", gate[1], gate[2] + 4, 0, 1.2, 0, { Height = 14 })
end
prop("HornsAltar", -330, 166, 0, 0.7) -- horns of consecration over the north gate
prop("MinoanHouse", -378, 202, 0, 1, 0, { Length = 44, Width = 22, Hall = true }) -- the harbour-lords' hall
prop("MinoanHouse", -402, 280, 90, 1, 0, { Length = 36, Width = 18 })
prop("MinoanHouse", -262, 186, 0, 1, 0, { Length = 30, Width = 16 })
prop("FireBowl", -330, 248, 0, 1.4, 0, { Sacred = true })
prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Labyrinth_Amnisos" })
prop("Waygate", WAYGATE.X, WAYGATE.Z, 0, 1, 0, { Id = "Labyrinth_Waygate", Color = Color3.fromRGB(90, 230, 220) })
prop("Stash", STASH.X, STASH.Z, -90)
prop("Labrys", -306, 196, 0, 1)
prop("Labrys", -360, 290, 0, 0.9)
for _, p in { { -412, 186 }, { -246, 314 }, { -414, 316 }, { -248, 206 } } do
	prop("Cypress", p[1], p[2], 0, 0.9)
end
for _, p in { { -276, 300 }, { -384, 236 } } do
	prop("OliveTree", p[1], p[2], rng:NextNumber(0, 360), 0.9)
end
-- the harbour: landing stages on the canal north of the gate
prop("Dock", -382, 118, 0, 1, 0, { Length = 12 })
prop("Dock", -276, 128, 10, 1, 0, { Length = 12, Light = false })

----------------------------------------------------------------------------------------------------
-- Landmarks: the waypoints, horns at the causeways, the sea caves under the northern cliffs
----------------------------------------------------------------------------------------------------

prop("Waypoint", STAIR_WP.X, STAIR_WP.Z, 0, 1, 0, { Id = "Labyrinth_Stair" })
prop("Waypoint", MAZEGATE_WP.X, MAZEGATE_WP.Z, 0, 1, 0, { Id = "Labyrinth_MazeGate" })
prop("Waypoint", HORNS_WP.X, HORNS_WP.Z, 0, 1, 0, { Id = "Labyrinth_Horns" })
for _, c in { { WEST_X, WEST_Z }, { MID_X, MID_Z }, { EAST_X, EAST_Z } } do
	prop("MinoanColumn", c[1] - 24, c[2] - 34, 0, 0.9, 0, { Height = 12 })
	prop("MinoanColumn", c[1] + 24, c[2] - 34, 0, 0.9, 0, { Height = 12, Broken = true })
end
prop("SeaCave", -250, -404, 0, 1.4)
prop("SeaCave", 300, -404, 0, 1.2)
prop("SeaCave", -506, -180, 90, 1.1)
prop("GodStatue", MAZEGATE_WP.X - 34, MAZEGATE_WP.Z - 8, 0, 1.1, 0, { God = "Poseidon", Broken = true })

----------------------------------------------------------------------------------------------------
-- The Broken Maze: two rings of Minoan walls (and a third, outer, in fragments) round the Heart, open to the south.
-- Built from chords; omitted chords are the breaches. Collision runs come with every standing chord.
----------------------------------------------------------------------------------------------------

do
	local rings = {
		-- gaps in degrees, in the loop's own range (-200..20; -90 is north, -180 west, 0 east)
		{ Radius = 132, Step = 12, Gaps = { { -100, -80 }, { -190, -170 }, { -10, 10 } }, Keep = 0.78 },
		{ Radius = 186, Step = 10, Gaps = { { -96, -80 }, { -164, -148 }, { -34, -20 }, { -125, -112 } }, Keep = 0.72 },
		{ Radius = 246, Step = 9, Gaps = { { -92, -76 }, { -150, -138 }, { -40, -28 }, { -180, -168 } }, Keep = 0.55 },
	}
	local function inGap(a: number, gaps: { { number } }): boolean
		for _, g in gaps do
			if a >= g[1] and a <= g[2] then
				return true
			end
		end
		return false
	end
	for ri, ring in rings do
		local a = -200
		while a < 20 do
			local b = a + ring.Step
			local mid = (a + b) / 2
			local mz = math.sin(math.rad(mid)) * ring.Radius
			local keep = rng:NextNumber() < ring.Keep
			if keep and mz < 30 and not inGap(mid, ring.Gaps) then
				local x1, z1 = math.cos(math.rad(a)) * ring.Radius, math.sin(math.rad(a)) * ring.Radius
				local x2, z2 = math.cos(math.rad(b)) * ring.Radius, math.sin(math.rad(b)) * ring.Radius
				wall("MinoanWall", HEART.X + x1, HEART.Z + z1, HEART.X + x2, HEART.Z + z2, nil, if ri == 3 then 6 else 7, { Broken = ri == 3 })
			end
			a = b
		end
	end
	-- radial spokes between the rings (dead ends)
	for _, angle in { -140, -108, -60, -8 } do
		local r1, r2 = 140, 180
		local c, s = math.cos(math.rad(angle)), math.sin(math.rad(angle))
		if s * r2 < 30 then
			wall("MinoanWall", HEART.X + c * r1, HEART.Z + s * r1, HEART.X + c * r2, HEART.Z + s * r2, nil, 7)
		end
	end
	for _, angle in { -120, -44, -100 } do
		local r1, r2 = 194, 238
		local c, s = math.cos(math.rad(angle)), math.sin(math.rad(angle))
		wall("MinoanWall", HEART.X + c * r1, HEART.Z + s * r1, HEART.X + c * r2, HEART.Z + s * r2, nil, 6, { Broken = true })
	end
end
-- the Heart: a ring of red columns and fire bowls round the open court (outside the world bosses' spots)
for i = 0, 11 do
	local a = math.rad(i * 30 + 15)
	local x, z = HEART.X + math.cos(a) * 114, HEART.Z + math.sin(a) * 114
	if z < 70 then
		prop("MinoanColumn", x, z, 0, 1, 0, { Height = 14, Broken = i % 3 == 1 })
	end
end
for _, a in { 0, 180, -60, -120 } do
	local r = math.rad(a)
	prop("FireBowl", HEART.X + math.cos(r) * 108, HEART.Z + math.sin(r) * 108, 0, 1.1)
end
-- labrys standards flank the north passage to the Court of Horns
prop("Labrys", HEART.X - 30, HEART.Z - 114, 0, 1.2)
prop("Labrys", HEART.X + 30, HEART.Z - 114, 0, 1.2)

----------------------------------------------------------------------------------------------------
-- Camps and their dressing
----------------------------------------------------------------------------------------------------

-- the Reed Marsh (55-57): reed beds round the pools, a sunk fishing skiff
for _ = 1, 22 do
	local a = rng:NextNumber(0, math.pi * 2)
	local r = rng:NextNumber(20, 60)
	local x, z = -110 + math.cos(a) * r, 300 + math.sin(a) * r * 0.7
	prop("Reeds", x, z, rng:NextNumber(0, 360), rng:NextNumber(0.8, 1.3))
end
prop("DeadTree", -140, 252, 40, 1, 0, { Pale = true })
-- the Serpent Stair (57-59): a sunken shrine and its broken stair
prop("Temple", 96, 300, 90, 0.9, 0, { Width = 40, Depth = 24 }) -- west of the camp, its whole columns on the far side
for _, c in { { 132, 278 }, { 196, 276 }, { 134, 304 }, { 194, 306 } } do
	prop("MinoanColumn", c[1], c[2], 0, 0.9, 0, { Broken = true })
end
-- the Siren Shoals (58-60): drowned skiffs and pale rocks in the lagoon
prop("Column", 420, 270, 0, 0.9, -1, { Broken = true })
prop("Column", 452, 312, 0, 0.8, -1, { Fallen = true })
prop("Bones", 380, 262, 0, 1.2)
prop("Bones", 404, 236, 0, 1)
-- the Flooded Halls (56-58): rows of red columns, low broken walls, the basins between
for row = 0, 2 do
	for col = 0, 3 do
		local x, z = -420 + col * 30, -130 + row * 34
		if not (row == 1 and col == 1) then
			prop("MinoanColumn", x, z, 0, 1, 0, { Height = 14, Broken = (row + col) % 3 == 0 })
		end
	end
end
wall("MinoanWall", -436, -146, -316, -146, { { 50, 70 } }, 6, { Broken = true })
wall("MinoanWall", -436, -146, -436, -20, { { 54, 76 } }, 6, { Broken = true })
prop("Labrys", -340, -150, 0, 1)
-- the Petrified Gallery (59-61): warriors turned to stone mid-flinch, a ring of broken columns
for i = 0, 9 do
	local a = math.rad(i * 36 + 10)
	local r = rng:NextNumber(28, 48)
	prop("PetrifiedStatue", 340 + math.cos(a) * r, -175 + math.sin(a) * r * 0.8, rng:NextNumber(0, 360), rng:NextNumber(0.95, 1.15), 0, { Pose = i % 3 })
end
for _, c in { { 300, -228 }, { 382, -226 }, { 404, -170 }, { 288, -150 } } do
	prop("Column", c[1], c[2], 0, 1, 0, { Broken = true })
end
-- the Broken Maze (61-63): the labrys standards of the old maze-wardens
prop("Labrys", -201, -94, 0, 1)
prop("Labrys", -154, -171, 0, 1)
prop("Bones", -176, -124, 0, 1.1)
-- the Drowned Sanctum (63-65): the drowned temple of the Mistress of the Labyrinth
prop("Temple", -300, -338, 0, 1.1, 0, { Width = 48, Depth = 26 })
for _, c in { { -340, -280 }, { -260, -280 }, { -350, -246 }, { -250, -246 } } do
	prop("MinoanColumn", c[1], c[2], 0, 1.1, 0, { Height = 15 })
end
prop("Labrys", -330, -264, 0, 1)
prop("Labrys", -270, -264, 0, 1)
-- the Court of Horns (boss): the great horns of consecration, labrys standards and fires round the court
prop("HornsAltar", BOSS.X, BOSS.Z - 60, 0, 2.4)
for _, angle in { 200, 240, 300, 340, 160, 20 } do
	local r = math.rad(angle)
	prop("Labrys", BOSS.X + math.cos(r) * 52, BOSS.Z + math.sin(r) * 46, 0, 1.2)
end
prop("FireBowl", BOSS.X - 28, BOSS.Z + 36, 0, 1.1)
prop("FireBowl", BOSS.X + 28, BOSS.Z + 36, 0, 1.1)

----------------------------------------------------------------------------------------------------
-- Trees: cypress and olive groves north and west of the paths, kept off roads, camps, plazas and the canal
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ STAIR_WP.X, STAIR_WP.Z, 24 },
	{ MAZEGATE_WP.X, MAZEGATE_WP.Z, 26 },
	{ HORNS_WP.X, HORNS_WP.Z, 24 },
	{ HEART.X, HEART.Z, 262 }, -- the maze
	{ BOSS.X, BOSS.Z, 96 },
	{ -110, 292, 62 },
	{ 160, 296, 56 },
	{ 96, 300, 30 }, -- the Serpent Stair shrine
	{ 400, 270, 70 },
	{ -360, -84, 80 },
	{ 340, -175, 66 },
	{ -300, -305, 72 },
}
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
	if polyDistance(x, z, CANAL) < CANAL_WIDTH / 2 + 8 + margin then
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
grove("Cypress", 18, -500, -100, -390, 60, 8, 0.85, 1.2) -- the palace hills, north-west
grove("OliveTree", 14, -500, -60, -390, 60, 8, 0.9, 1.2)
grove("Cypress", 12, 200, 500, -390, 0, 8, 0.85, 1.2) -- north-east, round the gallery
grove("OliveTree", 10, 200, 500, -390, 60, 8, 0.9, 1.2)
grove("OliveTree", 14, -500, 500, 190, 390, 10, 0.85, 1.15) -- the shore groves south of the canal
grove("Cypress", 8, -500, 500, 190, 390, 10, 0.8, 1.1)
grove("Column", 6, -480, 480, -380, 380, 10, 0.8, 1, { Broken = true })

----------------------------------------------------------------------------------------------------
-- Ground clutter: sea-worn stones, dry grass, myrtle shrubs, reeds by the water (no collision)
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 22 }, { WAYGATE.X, WAYGATE.Z, 22 }, { -330, 248, 22 }, { STAIR_WP.X, STAIR_WP.Z, 20 }, { MAZEGATE_WP.X, MAZEGATE_WP.Z, 20 }, { HORNS_WP.X, HORNS_WP.Z, 20 }, { BOSS.X, BOSS.Z, 50 }, { HEART.X, HEART.Z, 100 } }
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, CANAL) < CANAL_WIDTH / 2 + 2 then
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
	if roll < 0.42 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.9, 1.3), { Dry = rng:NextNumber() < 0.6 })
	elseif roll < 0.72 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.3))
	elseif roll < 0.94 then
		scatterAt("Shrub", x, z, rng:NextNumber(0.6, 1))
	else
		scatterAt("Bones", x, z, rng:NextNumber(0.8, 1.1))
	end
end
-- reeds along the canal banks
for i = 1, #CANAL - 1 do
	local a, b = CANAL[i], CANAL[i + 1]
	for _ = 1, 4 do
		local t = rng:NextNumber(0.05, 0.95)
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local l = math.sqrt(dx * dx + dz * dz)
		local side = if rng:NextNumber() < 0.5 then -1 else 1
		local x = a[1] + dx * t + (-dz / l) * side * (CANAL_WIDTH / 2 + 5)
		local z = a[2] + dz * t + (dx / l) * side * (CANAL_WIDTH / 2 + 5)
		if not (CROSSINGS[i] and math.abs(t - CROSSINGS[i]) < 0.25) then
			table.insert(scatter, { "Reeds", x, z, rng:NextNumber(0, 360), rng:NextNumber(0.7, 1), 0 })
		end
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
	Id = "Labyrinth",
	Name = "The Sunken Labyrinth",
	Kind = "World",
	Portal = table.freeze({
		RequiredLevel = 55,
		Name = "The Labyrinth",
		Title = "The Sunken Labyrinth",
		Blurb = "The palace of Minos lies drowned on a wine-dark shore. Its maze has broken open, its monsters roam the flooded halls, and Zodd the Immortal guards the way down.",
		Color = Color3.fromRGB(90, 230, 220),
		Arrival = "Labyrinth_Amnisos",
	}),
	Level = table.freeze({ 55, 65 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Labyrinth",
	Kit = "Asphodel",
	Scatter = scatter,
	LightScale = 0.75, -- a high Aegean sun: the fires only need to glint
	MaxLights = 64,
	-- sun-dried earth and limestone, olive-green grass, warm stone, sea-dark mud (nothing near pure white)
	MaterialColors = table.freeze({
		Ground = Color3.fromRGB(158, 130, 94),
		Grass = Color3.fromRGB(136, 134, 84), -- dry Mediterranean scrub
		LeafyGrass = Color3.fromRGB(102, 126, 66),
		Limestone = Color3.fromRGB(194, 180, 150),
		Sand = Color3.fromRGB(210, 190, 146),
		Pavement = Color3.fromRGB(182, 168, 142),
		Cobblestone = Color3.fromRGB(164, 142, 114),
		Rock = Color3.fromRGB(142, 124, 104),
		Slate = Color3.fromRGB(112, 104, 96),
		Mud = Color3.fromRGB(86, 82, 62),
		Sandstone = Color3.fromRGB(190, 146, 100),
		WoodPlanks = Color3.fromRGB(128, 90, 60),
	}),
	-- the canal: clear Aegean green over pale stone
	WaterColor = Color3.fromRGB(28, 126, 132),
	WaterTransparency = 0.35,
	WaterReflectance = 0.5,
	WaterWaveSize = 0.08,
	WaterWaveSpeed = 6,
	Greybox = table.freeze({ Material = "Limestone", Color = Color3.fromRGB(206, 190, 160), Dark = Color3.fromRGB(150, 132, 108), Floor = Color3.fromRGB(190, 174, 148) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(176, 164, 140), Color3.fromRGB(150, 138, 116), Color3.fromRGB(200, 190, 166) }),
		Shrub = Color3.fromRGB(96, 76, 56),
		ShrubLeaf = Color3.fromRGB(96, 122, 72),
		Tuft = Color3.fromRGB(116, 142, 70),
		TuftDry = Color3.fromRGB(196, 178, 120),
	}),
	Map = table.freeze({ Paper = table.freeze({ 234, 218, 182 }), WaterTint = table.freeze({ { 90, 162, 168 }, { 48, 118, 134 } }) }),
	ClearSize = Vector3.new(2700, 320, 2500),
	StartWaypoint = "Labyrinth_Amnisos",
	Waypoints = table.freeze({
		table.freeze({ Id = "Labyrinth_Amnisos", Name = "Amnisos", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Labyrinth_Stair", Name = "The Pilgrims' Stair", Position = STAIR_WP }),
		table.freeze({ Id = "Labyrinth_MazeGate", Name = "The Maze Gate", Position = MAZEGATE_WP }),
		table.freeze({ Id = "Labyrinth_Horns", Name = "The Horned Gate", Position = HORNS_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "Amnisos", Name = "Amnisos", Center = TOWN, Radius = 125 }),
	}),
	Town = table.freeze({
		Id = "Amnisos",
		Name = "Amnisos",
		Center = TOWN,
		Waypoint = "Labyrinth_Amnisos",
		Stash = STASH,
		Vendors = table.freeze({}),
	}),
	-- Open floor kept clear for the Bosses stream's world bosses (Shared/Online/BossRoster Spot values are zone-local
	-- points inside one of these; nothing with collision stands inside Radius).
	BossArenas = freezeList({
		{ Id = "HeartOfTheMaze", Name = "The Heart of the Maze", Center = HEART, Radius = 105 },
	}),
	-- Regions (ONLINE.md wave 4 contract): named areas with their level bands; every camp names its region
	Regions = freezeList({
		{ Id = "Amnisos", Name = "Amnisos", Center = TOWN, Radius = 140, Levels = table.freeze({ 55, 55 }) },
		{ Id = "ReedMarsh", Name = "The Reed Marsh", Center = v(-110, 292), Radius = 110, Levels = table.freeze({ 55, 57 }), Theme = "Leeches and Hydra-Spawn" },
		{ Id = "FloodedHalls", Name = "The Flooded Halls", Center = v(-360, -84), Radius = 125, Levels = table.freeze({ 56, 58 }), Theme = "Naga and Lamiae" },
		{ Id = "SerpentStair", Name = "The Serpent Stair", Center = v(160, 296), Radius = 110, Levels = table.freeze({ 57, 59 }), Theme = "Python's Brood" },
		{ Id = "SirenShoals", Name = "The Siren Shoals", Center = v(400, 262), Radius = 115, Levels = table.freeze({ 58, 60 }), Theme = "Sirens" },
		{ Id = "PetrifiedGallery", Name = "The Petrified Gallery", Center = v(340, -175), Radius = 125, Levels = table.freeze({ 59, 61 }), Theme = "Gorgons and Basilisks" },
		{ Id = "HeartOfTheMaze", Name = "The Heart of the Maze", Center = HEART, Radius = 112, Levels = table.freeze({ 60, 65 }), Theme = "World Bosses" },
		{ Id = "BrokenMaze", Name = "The Broken Maze", Center = v(0, -60), Radius = 270, Levels = table.freeze({ 61, 63 }), Theme = "Minotaur Calves" },
		{ Id = "DrownedSanctum", Name = "The Drowned Sanctum", Center = v(-300, -305), Radius = 115, Levels = table.freeze({ 63, 65 }), Theme = "The Mistress's Guard" },
		{ Id = "CourtOfHorns", Name = "The Court of Horns", Center = BOSS, Radius = 95, Levels = table.freeze({ 65, 65 }), Theme = "Zodd the Immortal" },
	}),
	Camps = freezeList({
		{
			Id = "ReedMarsh",
			Name = "The Reed Marsh",
			Region = "ReedMarsh",
			Center = v(-110, 290),
			Radius = 48,
			Level = table.freeze({ 55, 57 }),
			Mobs = table.freeze({ { "lernaean_leech", 3 }, { "hydra_spawn", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-122, 282), v(-92, 296) }),
			EliteChance = 0.06,
			Respawn = 60,
		},
		{
			Id = "FloodedHalls",
			Name = "The Flooded Halls",
			Region = "FloodedHalls",
			Center = v(-360, -84),
			Radius = 52,
			Level = table.freeze({ 56, 58 }),
			Mobs = table.freeze({ { "naga_guard", 2 }, { "lamia", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(-360, -82), v(-344, -112), v(-404, -78) }),
			EliteChance = 0.08,
			Respawn = 60,
		},
		{
			Id = "SerpentStair",
			Name = "The Serpent Stair",
			Region = "SerpentStair",
			Center = v(160, 292),
			Radius = 48,
			Level = table.freeze({ 57, 59 }),
			Mobs = table.freeze({ { "python_spawn", 3 }, { "empusa", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(148, 288), v(176, 290) }),
			EliteChance = 0.08,
			Respawn = 62,
		},
		{
			Id = "SirenShoals",
			Name = "The Siren Shoals",
			Region = "SirenShoals",
			Center = v(386, 252),
			Radius = 48,
			Level = table.freeze({ 58, 60 }),
			Mobs = table.freeze({ { "siren", 3 }, { "lernaean_leech", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(372, 244), v(398, 230), v(362, 270) }),
			EliteChance = 0.1,
			Respawn = 65,
		},
		{
			Id = "PetrifiedGallery",
			Name = "The Petrified Gallery",
			Region = "PetrifiedGallery",
			Center = v(340, -175),
			Radius = 52,
			Level = table.freeze({ 59, 61 }),
			Mobs = table.freeze({ { "gorgon", 2 }, { "basilisk", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(330, -172), v(356, -180), v(342, -150) }),
			EliteChance = 0.12,
			Respawn = 68,
		},
		{
			Id = "BrokenMaze",
			Name = "The Broken Maze",
			Region = "BrokenMaze",
			Center = v(-177, -124),
			Radius = 44,
			Level = table.freeze({ 61, 63 }),
			Mobs = table.freeze({ { "minotaur_calf", 3 }, { "empusa", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(-187, -108), v(-165, -139), v(-176, -124) }),
			EliteChance = 0.14,
			Respawn = 70,
		},
		{
			Id = "DrownedSanctum",
			Name = "The Drowned Sanctum",
			Region = "DrownedSanctum",
			Center = v(-300, -300),
			Radius = 50,
			Level = table.freeze({ 63, 65 }),
			Mobs = table.freeze({ { "naga_guard", 2 }, { "lamia", 1 }, { "hydra_spawn", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(-300, -296), v(-326, -300), v(-276, -300) }),
			EliteChance = 0.18,
			Respawn = 75,
		},
	}),
	Boss = table.freeze({
		Id = "Zodd",
		Name = "Zodd the Immortal",
		MobId = "boss_zodd",
		Level = 65,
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
