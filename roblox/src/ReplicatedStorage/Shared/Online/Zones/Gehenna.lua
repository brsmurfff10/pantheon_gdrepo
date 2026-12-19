-- World 4 of Pantheon Online's Waygates (roblox/ONLINE.md "Wave 5: One World, One Style", Zones stream): Gehenna, the
-- Burning Marches, level 65-75. The infernal wastes beyond the Labyrinth's last door: a river of lava cuts the marches
-- west to east and is crossed on three obsidian causeways. South of it: the brass bastion of Cinderwatch (south-west,
-- the exiles' hold), the Cinder Flats, the Chained Titans and the Locust Dunes. North of it: the obsidian badlands of
-- the Abishai Roost, the Charnel Pits, the Brass Citadel, the Hell-Forge and, under the northern obsidian cliffs,
-- Moloch's Furnace (zone boss, level 75). In the middle lies the Field of Ten Thrones, open ground where the Bosses
-- stream's world bosses and raids rise (see BossArenas).
--
-- Reached through the Waygates only (Kind = "World"; Services/Online/PortalService). Same data format and frame as
-- Frostveil.lua: positions LOCAL to the zone origin (WorldOrigin + Zones/Index Offsets.Gehenna), +Y up, -Z north,
-- walkable ground flat at FloorY, height only in impassable shapes (the lava is a solid, sunken fill). The camera
-- looks from the south-east: towers, spires and cliffs stay north and west of the paths.

local FLOOR = 0
local rng = Random.new(20270216) -- deterministic: client and server get the same zone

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

-- An obsidian crag (impassable): a black glass mass, a rust-red cap, shards at its foot.
local function crag(x: number, z: number, radius: number, height: number)
	ball("Basalt", x, FLOOR + height - radius, z, radius)
	ball("Rock", x + rng:NextNumber(-0.2, 0.2) * radius, FLOOR + height - radius * 0.55, z + rng:NextNumber(-0.2, 0.2) * radius, radius * 0.65)
	cylinder("Basalt", x + rng:NextNumber(-2, 2), FLOOR + height * 0.3 - 2, z + rng:NextNumber(-2, 2), height * 0.6 + 4, radius * 0.7)
	for _ = 1, 3 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = radius * 0.85 + rng:NextNumber(-1, 3)
		ball(if rng:NextNumber() < 0.6 then "Basalt" else "Rock", x + math.cos(a) * r, FLOOR + rng:NextNumber(-1, 2), z + math.sin(a) * r, rng:NextNumber(4.5, 7))
	end
end

-- An impassable round pool of lava sunk below the floor: a cracked rim, the molten fill, the glowing surface prop.
local function lavaPool(x: number, z: number, radius: number)
	patch("CrackedLava", x, z, radius + 5)
	cylinder("Air", x, FLOOR - 4, z, 8, radius, false)
	cylinder("CrackedLava", x, FLOOR - 5.5, z, 5, radius, true)
	prop("LavaFlow", x, z, 0, 1, -2.7, { Shape = "Disc", Radius = radius - 1 })
end

----------------------------------------------------------------------------------------------------
-- The layout
----------------------------------------------------------------------------------------------------

local TOWN = v(-330, 250) -- Cinderwatch: brass walls x -430..-230, z 170..330
local TOWN_WP = v(-295, 255)
local WAYGATE = v(-330, 302)
local STASH = v(-262, 222)
local BRIMSTONE_WP = v(-20, 138)
local CITADEL_WP = v(250, -90)
local FORGE_WP = v(-150, -296)
local BOSS = v(60, -318)
local FIELD = v(0, 0) -- the Field of Ten Thrones: the world-boss / raid arena (open floor, radius 118)

-- the lava river, west to east; obsidian causeways on segments 2, 5 and 8 at t
local LAVA = { { -560, 120 }, { -420, 110 }, { -300, 90 }, { -200, 140 }, { -80, 180 }, { 40, 190 }, { 160, 160 }, { 280, 120 }, { 400, 140 }, { 560, 120 } }
local LAVA_WIDTH = 36
local CROSSINGS = { [2] = 0.75, [5] = 0.5, [8] = 0.5 }
local CROSSING_GAP = 36
local function onLava(segment: number, t: number): (number, number, number)
	local a, b = LAVA[segment], LAVA[segment + 1]
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, yawOf(b[1] - a[1], b[2] - a[2])
end
local WEST_X, WEST_Z = onLava(2, 0.75) -- (-330, 95)
local MID_X, MID_Z = onLava(5, 0.5) -- (-20, 185)
local EAST_X, EAST_Z = onLava(8, 0.5) -- (340, 130)

----------------------------------------------------------------------------------------------------
-- The ground: ash and cinders, obsidian flats, sulphur, the roads, the lava river
----------------------------------------------------------------------------------------------------

block("Ground", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
for _ = 1, 54 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-390, 390)
	local roll = rng:NextNumber()
	patch(if roll < 0.36 then "Basalt" elseif roll < 0.62 then "Slate" elseif roll < 0.8 then "Sandstone" else "CrackedLava", x, z, rng:NextNumber(8, 24))
end

-- Cinderwatch: brass-plated yards round the watch-fire
block("Pavement", TOWN.X, FLOOR - 2, TOWN.Z, 196, 4, 156, 0, false)
patch("Cobblestone", -330, 248, 20)
patch("Slate", TOWN_WP.X, TOWN_WP.Z, 14)
patch("Slate", WAYGATE.X, WAYGATE.Z, 18)
strip("Cobblestone", -330, 172, -330, 232, 10)
strip("Cobblestone", -232, 250, -310, 250, 10)

-- the lava river: cracked obsidian banks, the molten fill (solid), causeways of basalt
local rivers = {}
do
	for i = 1, #LAVA - 1 do
		local a, b = LAVA[i], LAVA[i + 1]
		strip("Basalt", a[1], a[2], b[1], b[2], LAVA_WIDTH + 16)
	end
	for _, p in LAVA do
		patch("Basalt", p[1], p[2], (LAVA_WIDTH + 16) / 2)
	end
	local function molten(x1: number, z1: number, x2: number, z2: number)
		local dx, dz = x2 - x1, z2 - z1
		local length = math.sqrt(dx * dx + dz * dz)
		if length < 0.5 then
			return
		end
		local yaw = yawOf(dx, dz)
		block("Air", (x1 + x2) / 2, FLOOR - 4, (z1 + z2) / 2, LAVA_WIDTH, 8, length, yaw, false)
		block("CrackedLava", (x1 + x2) / 2, FLOOR - 5.5, (z1 + z2) / 2, LAVA_WIDTH, 5, length, yaw, true)
		prop("LavaFlow", (x1 + x2) / 2, (z1 + z2) / 2, yaw, 1, -2.7, { Length = length + 2, Width = LAVA_WIDTH - 2 })
	end
	for i = 1, #LAVA - 1 do
		local a, b = LAVA[i], LAVA[i + 1]
		local t = CROSSINGS[i]
		if t then
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local length = math.sqrt(dx * dx + dz * dz)
			local t0, t1 = t - CROSSING_GAP / 2 / length, t + CROSSING_GAP / 2 / length
			molten(a[1], a[2], a[1] + dx * t0, a[2] + dz * t0)
			molten(a[1] + dx * t1, a[2] + dz * t1, b[1], b[2])
		else
			molten(a[1], a[2], b[1], b[2])
		end
	end
	for i = 2, #LAVA - 1 do
		local p = LAVA[i]
		cylinder("Air", p[1], FLOOR - 4, p[2], 8, LAVA_WIDTH / 2, false)
		cylinder("CrackedLava", p[1], FLOOR - 5.5, p[2], 5, LAVA_WIDTH / 2, true)
		prop("LavaFlow", p[1], p[2], 0, 1, -2.7, { Shape = "Disc", Radius = LAVA_WIDTH / 2 - 1, Light = false })
	end
	-- the causeways (walkable basalt at the floor), each lit by four hell-lanterns
	for i, t in CROSSINGS do
		local x, z, yaw = onLava(i, t)
		block("Basalt", x, FLOOR - 2, z, LAVA_WIDTH + 14, 4, CROSSING_GAP, yaw, false)
		local r = math.rad(yaw)
		local fx, fz = math.sin(r), math.cos(r) -- along the river
		local sx, sz = fz, -fx -- across it
		for _, along in { -1, 1 } do
			for _, across in { -1, 1 } do
				prop("HellLantern", x + fx * along * (CROSSING_GAP / 2 - 3) + sx * across * (LAVA_WIDTH / 2 + 5), z + fz * along * (CROSSING_GAP / 2 - 3) + sz * across * (LAVA_WIDTH / 2 + 5), 0, 0.9, 0, { Light = along == 1 and across == 1 })
			end
		end
	end
	table.insert(rivers, { Points = LAVA, Width = LAVA_WIDTH, Kind = "Lava" })
end

-- roads (brass-shod causeways and cinder tracks)
local NORTH_ROAD = { { -330, 170 }, { -330, 140 }, { WEST_X, WEST_Z + 30 }, { WEST_X, WEST_Z - 30 }, { -340, 10 }, { -310, -80 }, { -270, -170 }, { -240, -250 }, { FORGE_WP.X, FORGE_WP.Z } }
local EAST_ROAD = { { -230, 250 }, { -160, 258 }, { -60, 250 }, { -20, 252 }, { 80, 262 }, { 230, 252 }, { 316, 228 }, { 340, 190 }, { EAST_X, EAST_Z + 30 }, { EAST_X, EAST_Z - 30 }, { 330, 60 }, { 290, -30 }, { CITADEL_WP.X, CITADEL_WP.Z } }
local MID_ROAD = { { -20, 252 }, { -20, 216 }, { MID_X, MID_Z + 30 }, { MID_X, MID_Z - 30 }, { BRIMSTONE_WP.X, BRIMSTONE_WP.Z }, { -10, 108 } }
local FURNACE_ROAD = { { 0, -116 }, { 10, -190 }, { 36, -256 }, { BOSS.X, BOSS.Z + 54 } }
local FORGE_ROAD = { { FORGE_WP.X, FORGE_WP.Z }, { -60, -312 }, { BOSS.X - 54, BOSS.Z + 4 } }
road("Exiles' road", "Cobblestone", 14, EAST_ROAD)
road("Badlands road", "Slate", 14, NORTH_ROAD)
road("Brimstone road", "Cobblestone", 14, MID_ROAD)
road("Furnace road", "Pavement", 12, FURNACE_ROAD)
road("Forge road", "Slate", 12, FORGE_ROAD)
road("Citadel road", "Slate", 12, { { CITADEL_WP.X, CITADEL_WP.Z }, { 300, -136 } })
road("Titans' path", "Ground", 10, { { 120, 262 }, { 150, 286 } })
road("Cinder path", "Ground", 10, { { -110, 252 }, { -110, 272 } })
road("Dunes path", "Ground", 10, { { 330, 226 }, { 372, 246 } })

-- plazas and camp grounds
patch("Cobblestone", BRIMSTONE_WP.X, BRIMSTONE_WP.Z, 16)
patch("Slate", CITADEL_WP.X, CITADEL_WP.Z, 16)
patch("Slate", FORGE_WP.X, FORGE_WP.Z, 16)
patch("Ground", -110, 292, 54) -- the Cinder Flats
patch("Slate", -110, 292, 30)
patch("Basalt", 175, 300, 50) -- the Chained Titans
patch("Sandstone", 400, 254, 60) -- the Locust Dunes
patch("Basalt", -380, -60, 56) -- the Abishai Roost
patch("Mud", -200, -170, 52) -- the Charnel Pits
patch("Pavement", 330, -182, 54) -- the Brass Citadel
patch("CrackedLava", -330, -310, 54) -- the Hell-Forge
patch("Slate", -330, -310, 40)
-- the Field of Ten Thrones: a vast court of black flags round a brass seal
patch("Basalt", FIELD.X, FIELD.Z, 124)
patch("Slate", FIELD.X, FIELD.Z, 112)
patch("Pavement", FIELD.X, FIELD.Z, 30)
patch("Cobblestone", FIELD.X, FIELD.Z, 12)
-- Moloch's Furnace
patch("CrackedLava", BOSS.X, BOSS.Z, 64)
patch("Basalt", BOSS.X, BOSS.Z, 48)
patch("Pavement", BOSS.X, BOSS.Z, 18)

----------------------------------------------------------------------------------------------------
-- Boundaries: obsidian cliffs north (lava pouring from them), basalt west and east, ash dunes south
----------------------------------------------------------------------------------------------------

for x = -600, 600, 60 do
	local cx = x + 30
	local h = rng:NextNumber(52, 76)
	block(if rng:NextNumber() < 0.65 then "Basalt" else "Rock", cx, FLOOR + h / 2 - 8, -448, 64, h + 16, 84)
	block("CrackedLava", cx + rng:NextNumber(-6, 6), FLOOR + h + 1, -452, 50, 6, 60)
end
for x = -540, 540, 24 do
	ball(if rng:NextNumber() < 0.6 then "Basalt" else "Rock", x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -410 + rng:NextNumber(-4, 2), rng:NextNumber(11, 18))
end
for z = -500, 500, 60 do
	local h = rng:NextNumber(44, 62)
	block(if rng:NextNumber() < 0.6 then "Basalt" else "Rock", -549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	block("Slate", -552, FLOOR + h + 2, z + 30, 70, 8, 56)
end
for z = -400, 400, 24 do
	ball(if rng:NextNumber() < 0.6 then "Basalt" else "Rock", -510 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17))
end
for z = -500, 500, 60 do
	local h = rng:NextNumber(30, 44)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Basalt", 549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -390, 390, 26 do
	ball(if rng:NextNumber() < 0.6 then "Rock" else "Basalt", 511 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(0, 6), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 15))
end
-- south: low ash dunes (the camera's side)
block("Ground", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	ball(if rng:NextNumber() < 0.75 then "Ground" else "Basalt", x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 428 + rng:NextNumber(-4, 6), r)
end
-- the river runs on under the west and east cliffs
block("Air", -620, FLOOR - 4, 120, 140, 8, LAVA_WIDTH, 0, false)
block("CrackedLava", -620, FLOOR - 5.5, 120, 140, 5, LAVA_WIDTH, 0, false)
block("Air", 620, FLOOR - 4, 120, 140, 8, LAVA_WIDTH, 0, false)
block("CrackedLava", 620, FLOOR - 5.5, 120, 140, 5, LAVA_WIDTH, 0, false)
-- lava falls down the northern cliffs into pools at their feet
for _, f in { { -360, 1.2 }, { 140, 1 }, { 380, 0.9 } } do
	prop("LavaFall", f[1], -404, 0, f[2], 0, { Height = 56, Width = 20 })
end

----------------------------------------------------------------------------------------------------
-- Backdrop (Solid = false): far ground FIRST; burning peaks and a sea of fire on every side
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Basalt", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2400), Yaw = 0, Solid = false })
local function peak(x: number, z: number)
	local h = rng:NextNumber(110, 210)
	local w = rng:NextNumber(120, 200)
	block(if rng:NextNumber() < 0.65 then "Basalt" else "Rock", x, FLOOR + h / 2 - 10, z, w, h + 20, rng:NextNumber(110, 170), rng:NextNumber(-25, 25), false)
	block("CrackedLava", x + rng:NextNumber(-15, 15), FLOOR + h + rng:NextNumber(2, 8), z + rng:NextNumber(-15, 15), w * 0.5, rng:NextNumber(10, 18), w * 0.45, rng:NextNumber(-30, 30), false)
	ball("Slate", x + rng:NextNumber(-30, 30), FLOOR + h * 0.55, z + rng:NextNumber(-30, 30), w * 0.3, false)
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
		ball(if rng:NextNumber() < 0.7 then "Ground" else "Basalt", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end
-- two titans chained to the far peaks, kneeling in the haze
prop("ChainedTitan", -820, -560, 30, 3.2)
prop("ChainedTitan", 860, -380, -40, 2.8)

----------------------------------------------------------------------------------------------------
-- Interior landforms: obsidian crags (low on the camera's side), lava pools, sulphur mounds, the charnel pits
----------------------------------------------------------------------------------------------------

crag(-460, -330, 26, 26)
crag(-440, 30, 18, 12)
crag(-140, -360, 20, 22)
crag(460, -330, 20, 18)
crag(470, 190, 16, 10)
crag(-470, 360, 18, 9)
crag(250, 360, 16, 8)
crag(110, -150, 16, 14)
crag(-150, -36, 14, 10)
lavaPool(-58, 326, 11) -- the Cinder Flats
lavaPool(-372, -354, 18) -- the Hell-Forge
lavaPool(-282, -360, 12)
lavaPool(170, -230, 14) -- the badlands
lavaPool(-160, -244, 10)
lavaPool(470, -40, 13)
-- the Locust Dunes: sulphur mounds (impassable)
for _, d in { { 440, 300, 16 }, { 452, 216, 12 }, { 360, 318, 10 } } do
	ball("Sandstone", d[1], FLOOR + 2 - d[3] * 0.4, d[2], d[3])
end
-- the Charnel Pits: sunk pits of bone-mud (impassable)
for _, b in { { -230, -196, 16 }, { -168, -146, 12 }, { -236, -134, 10 } } do
	patch("Mud", b[1], b[2], b[3] + 4)
	cylinder("Air", b[1], FLOOR - 4, b[2], 8, b[3], false)
	cylinder("Mud", b[1], FLOOR - 7, b[2], 4, b[3], true)
end

----------------------------------------------------------------------------------------------------
-- Cinderwatch: the brass walls, the keep and barracks tents, the watch-fire, waypoint and Waygate
----------------------------------------------------------------------------------------------------

wall("BrassWall", -430, 170, -230, 170, { { 88, 112 } }, 7)
wall("BrassWall", -230, 170, -230, 330, { { 68, 92 } }, 7)
wall("BrassWall", -230, 330, -430, 330, nil, 7, { Low = true })
wall("BrassWall", -430, 330, -430, 170, nil, 7)
for _, corner in { { -430, 170 }, { -230, 170 }, { -230, 330 }, { -430, 330 } } do
	prop("BrassTower", corner[1], corner[2], 0, 1)
end
prop("BrassTower", -380, 212, 0, 1.4, 0, { Keep = true }) -- the exiles' keep
prop("Tent", -270, 192, 180, 1.3)
prop("Tent", -404, 280, 90, 1.3)
prop("Tent", -404, 302, 90, 1.2)
prop("Bonfire", -330, 248, 0, 1.4)
prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Gehenna_Cinderwatch" })
prop("Waygate", WAYGATE.X, WAYGATE.Z, 0, 1, 0, { Id = "Gehenna_Waygate", Color = Color3.fromRGB(255, 120, 50) })
prop("Stash", STASH.X, STASH.Z, -90)
prop("HellLantern", -306, 196, 0, 1)
prop("HellLantern", -360, 290, 0, 1)
prop("Banner", -342, 176, 0, 1.2)
prop("Banner", -318, 176, 0, 1.2)
prop("Gibbet", -416, 186, 0, 1)

----------------------------------------------------------------------------------------------------
-- Landmarks: the waypoints, obsidian spires at the causeways, the Field of Ten Thrones
----------------------------------------------------------------------------------------------------

prop("Waypoint", BRIMSTONE_WP.X, BRIMSTONE_WP.Z, 0, 1, 0, { Id = "Gehenna_Brimstone" })
prop("Waypoint", CITADEL_WP.X, CITADEL_WP.Z, 0, 1, 0, { Id = "Gehenna_Citadel" })
prop("Waypoint", FORGE_WP.X, FORGE_WP.Z, 0, 1, 0, { Id = "Gehenna_Forge" })
for _, c in { { WEST_X, WEST_Z }, { MID_X, MID_Z }, { EAST_X, EAST_Z } } do
	prop("ObsidianSpire", c[1] - 34, c[2] - 40, rng:NextNumber(0, 360), 1)
end
-- the ten thrones round the field (empty seats of hell's dukes), spires between them
for i = 0, 9 do
	local a = math.rad(i * 36 - 90)
	local x, z = FIELD.X + math.cos(a) * 130, FIELD.Z + math.sin(a) * 130
	if z < 80 then
		prop("DukeThrone", x, z, yawOf(FIELD.X - x, FIELD.Z - z), 1)
	end
	local a2 = math.rad(i * 36 - 72)
	local sx, sz = FIELD.X + math.cos(a2) * 142, FIELD.Z + math.sin(a2) * 142
	if sz < 60 then
		prop("ObsidianSpire", sx, sz, rng:NextNumber(0, 360), 0.9)
	end
end
for _, a in { 0, 180, -60, -120 } do
	local r = math.rad(a)
	prop("HellLantern", FIELD.X + math.cos(r) * 120, FIELD.Z + math.sin(r) * 120, 0, 1.1)
end

----------------------------------------------------------------------------------------------------
-- Camps and their dressing
----------------------------------------------------------------------------------------------------

-- the Cinder Flats (65-67): gibbets and the bones of the damned
prop("Gibbet", -146, 262, 20, 1)
prop("Gibbet", -70, 268, -30, 1)
prop("Bones", -118, 304, 0, 1.2)
prop("Bones", -96, 276, 0, 1)
prop("Brimstone", -140, 320, 0, 1)
-- the Chained Titans (67-69): a fallen titan kneeling in chains, west of the camp
prop("ChainedTitan", 110, 318, 60, 1.2)
prop("Brimstone", 196, 322, 0, 1.1)
prop("Bones", 168, 300, 0, 1.2)
-- the Locust Dunes (68-70): sulphur crystals in the dunes
for _, b in { { 384, 230 }, { 420, 262 }, { 372, 280 }, { 430, 236 } } do
	prop("Brimstone", b[1], b[2], rng:NextNumber(0, 360), rng:NextNumber(0.9, 1.3))
end
-- the Abishai Roost (66-68): a forest of obsidian spires, roosts in their crooks
for _, s in { { -410, -96 }, { -350, -100 }, { -420, -34 }, { -342, -22 }, { -384, -112 }, { -438, -64 } } do
	prop("ObsidianSpire", s[1], s[2], rng:NextNumber(0, 360), rng:NextNumber(0.9, 1.3))
end
prop("Nest", -380, -60, 0, 1.4)
-- the Charnel Pits (69-71): gibbets round the pits
prop("Gibbet", -204, -210, 10, 1.1)
prop("Gibbet", -150, -180, -40, 1)
prop("Bones", -196, -168, 0, 1.3)
prop("Bones", -212, -150, 0, 1.1)
-- the Brass Citadel (71-73): a ruined brass fortress, its north and west walls standing, towers at the corners
wall("BrassWall", 290, -226, 390, -226, { { 40, 62 } }, 7)
wall("BrassWall", 290, -226, 290, -140, { { 34, 54 } }, 7)
wall("BrassWall", 390, -226, 390, -190, nil, 7, { Broken = true })
prop("BrassTower", 290, -226, 0, 1.1)
prop("BrassTower", 390, -226, 0, 1.1)
prop("BrassTower", 290, -140, 0, 0.9, 0, { Broken = true })
prop("HellLantern", 330, -150, 0, 1)
-- the Hell-Forge (73-75): the great forge and its anvils over the lava
prop("Forge", -330, -338, 0, 2)
prop("Forge", -404, -300, 90, 1.2)
prop("HellLantern", -300, -286, 0, 1)
prop("Brimstone", -290, -330, 0, 1.2)
-- Moloch's Furnace (boss): the bull-headed idol with fire in its belly, a ring of spires and braziers
prop("MolochIdol", BOSS.X, BOSS.Z - 60, 0, 1.6)
for _, angle in { 200, 240, 300, 340, 160, 20 } do
	local r = math.rad(angle)
	prop("ObsidianSpire", BOSS.X + math.cos(r) * 56, BOSS.Z + math.sin(r) * 50, rng:NextNumber(0, 360), 0.8)
end
prop("FireBowl", BOSS.X - 28, BOSS.Z + 36, 0, 1.1)
prop("FireBowl", BOSS.X + 28, BOSS.Z + 36, 0, 1.1)

----------------------------------------------------------------------------------------------------
-- Spires and dead trees north and west of the paths, kept off roads, camps, plazas and the river
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ BRIMSTONE_WP.X, BRIMSTONE_WP.Z, 26 },
	{ CITADEL_WP.X, CITADEL_WP.Z, 26 },
	{ FORGE_WP.X, FORGE_WP.Z, 26 },
	{ FIELD.X, FIELD.Z, 150 },
	{ BOSS.X, BOSS.Z, 96 },
	{ -110, 292, 62 },
	{ 175, 300, 60 },
	{ 110, 318, 30 },
	{ 400, 254, 70 },
	{ -380, -60, 70 },
	{ -200, -170, 66 },
	{ 340, -182, 74 },
	{ -330, -310, 76 },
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
	if polyDistance(x, z, LAVA) < LAVA_WIDTH / 2 + 10 + margin then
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
grove("ObsidianSpire", 26, -500, 500, -390, 80, 10, 0.8, 1.4) -- the badlands north of the river
grove("DeadTree", 18, -500, 500, -390, 80, 8, 0.9, 1.3, { Pale = true })
grove("ObsidianSpire", 10, -500, 500, 190, 390, 12, 0.6, 0.9) -- low ones on the camera's side
grove("DeadTree", 12, -500, 500, 190, 390, 10, 0.8, 1.1)
grove("Brimstone", 14, -480, 480, -380, 380, 8, 0.7, 1.1)
grove("Gibbet", 5, -480, 480, -380, 380, 10, 0.9, 1)

----------------------------------------------------------------------------------------------------
-- Ground clutter: cinders, charred scrub, bones, sulphur (no collision)
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 22 }, { WAYGATE.X, WAYGATE.Z, 22 }, { -330, 248, 22 }, { BRIMSTONE_WP.X, BRIMSTONE_WP.Z, 20 }, { CITADEL_WP.X, CITADEL_WP.Z, 20 }, { FORGE_WP.X, FORGE_WP.Z, 20 }, { BOSS.X, BOSS.Z, 50 }, { FIELD.X, FIELD.Z, 110 } }
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, LAVA) < LAVA_WIDTH / 2 + 4 then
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
for _ = 1, 620 do
	local x, z = rng:NextNumber(-500, 500), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.3 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.8, 1.1), { Dry = true })
	elseif roll < 0.68 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.4))
	elseif roll < 0.86 then
		scatterAt("Shrub", x, z, rng:NextNumber(0.6, 1))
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

return table.freeze({
	Id = "Gehenna",
	Name = "The Burning Marches",
	Kind = "World",
	Portal = table.freeze({
		RequiredLevel = 65,
		Name = "Gehenna",
		Title = "The Burning Marches",
		Blurb = "Beyond the Labyrinth's last door the ground burns. Lava rivers, brass citadels and chained titans, and at the head of the marches Moloch's Furnace, where the stolen dawns are fed to the fire.",
		Color = Color3.fromRGB(255, 120, 50),
		Arrival = "Gehenna_Cinderwatch",
	}),
	Level = table.freeze({ 65, 75 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Gehenna",
	Kit = "Asphodel",
	Scatter = scatter,
	LightScale = 0.8, -- the lava already lights the marches: lamps only warm their own pools
	MaxLights = 72,
	-- obsidian black, ash-brown earth, rust rock, sulphur yellow, the lava's crust (dark enough that the sky reads).
	-- Polish step 2: basalt and slate lifted a step, so the forge and the marches separate from their shadows
	MaterialColors = table.freeze({
		Ground = Color3.fromRGB(82, 68, 64), -- less orange: oxblood-grey cinders
		Basalt = Color3.fromRGB(62, 50, 52),
		Slate = Color3.fromRGB(90, 76, 74),
		Rock = Color3.fromRGB(92, 74, 68),
		CrackedLava = Color3.fromRGB(180, 72, 34), -- deeper: the lava glowed flat neon yellow
		Sandstone = Color3.fromRGB(190, 160, 72),
		Sand = Color3.fromRGB(128, 108, 92),
		Pavement = Color3.fromRGB(76, 72, 74), -- cool basalt grey: the warm Gehenna light adds the orange
		Cobblestone = Color3.fromRGB(80, 74, 74),
		Mud = Color3.fromRGB(58, 46, 44),
		Grass = Color3.fromRGB(90, 72, 52),
		LeafyGrass = Color3.fromRGB(84, 66, 48),
		WoodPlanks = Color3.fromRGB(90, 62, 46),
	}),
	WaterColor = Color3.fromRGB(80, 30, 20),
	WaterTransparency = 0.2,
	WaterReflectance = 0.3,
	WaterWaveSize = 0.05,
	WaterWaveSpeed = 4,
	Greybox = table.freeze({ Material = "Basalt", Color = Color3.fromRGB(70, 60, 62), Dark = Color3.fromRGB(44, 38, 40), Floor = Color3.fromRGB(96, 80, 72) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(64, 54, 56), Color3.fromRGB(96, 74, 62), Color3.fromRGB(40, 34, 38) }),
		Shrub = Color3.fromRGB(56, 40, 34),
		ShrubLeaf = Color3.fromRGB(96, 56, 40),
		Tuft = Color3.fromRGB(110, 86, 60),
		TuftDry = Color3.fromRGB(150, 116, 74),
	}),
	-- the painted map: scorched paper, the lava inked in red
	Map = table.freeze({
		Paper = table.freeze({ 222, 196, 160 }),
		Wash = table.freeze({ Basalt = { 128, 112, 112 }, Slate = { 166, 152, 150 }, Ground = { 222, 196, 168 }, Sandstone = { 236, 214, 130 } }),
	}),
	ClearSize = Vector3.new(2700, 340, 2500),
	StartWaypoint = "Gehenna_Cinderwatch",
	Waypoints = table.freeze({
		table.freeze({ Id = "Gehenna_Cinderwatch", Name = "Cinderwatch", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Gehenna_Brimstone", Name = "The Brimstone Causeway", Position = BRIMSTONE_WP }),
		table.freeze({ Id = "Gehenna_Citadel", Name = "The Citadel Road", Position = CITADEL_WP }),
		table.freeze({ Id = "Gehenna_Forge", Name = "The Forge Gate", Position = FORGE_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "Cinderwatch", Name = "Cinderwatch", Center = TOWN, Radius = 125 }),
	}),
	Town = table.freeze({
		Id = "Cinderwatch",
		Name = "Cinderwatch",
		Center = TOWN,
		Waypoint = "Gehenna_Cinderwatch",
		Stash = STASH,
		Vendors = table.freeze({}),
	}),
	-- Open floor kept clear for the Bosses stream's world bosses and raids (Shared/Online/BossRoster Spot values are
	-- zone-local points inside one of these; nothing with collision stands inside Radius).
	BossArenas = freezeList({
		{ Id = "FieldOfThrones", Name = "The Field of Ten Thrones", Center = FIELD, Radius = 118 },
	}),
	Regions = freezeList({
		{ Id = "Cinderwatch", Name = "Cinderwatch", Center = TOWN, Radius = 140, Levels = table.freeze({ 65, 65 }) },
		{ Id = "CinderFlats", Name = "The Cinder Flats", Center = v(-110, 292), Radius = 110, Levels = table.freeze({ 65, 67 }), Theme = "Imps and Hellspawn" },
		{ Id = "AbishaiRoost", Name = "The Abishai Roost", Center = v(-380, -60), Radius = 125, Levels = table.freeze({ 66, 68 }), Theme = "Abishai" },
		{ Id = "ChainedTitans", Name = "The Chained Titans", Center = v(160, 300), Radius = 110, Levels = table.freeze({ 67, 69 }), Theme = "Hellspawn and Gallu" },
		{ Id = "LocustDunes", Name = "The Locust Dunes", Center = v(400, 258), Radius = 115, Levels = table.freeze({ 68, 70 }), Theme = "Pazuzu's Swarm" },
		{ Id = "CharnelPits", Name = "The Charnel Pits", Center = v(-200, -170), Radius = 105, Levels = table.freeze({ 69, 71 }), Theme = "Corpse-Eaters" },
		{ Id = "FieldOfThrones", Name = "The Field of Ten Thrones", Center = FIELD, Radius = 135, Levels = table.freeze({ 66, 75 }), Theme = "World Bosses" },
		{ Id = "BrassCitadel", Name = "The Brass Citadel", Center = v(335, -182), Radius = 125, Levels = table.freeze({ 71, 73 }), Theme = "The Abishai Host" },
		{ Id = "HellForge", Name = "The Hell-Forge", Center = v(-330, -310), Radius = 115, Levels = table.freeze({ 73, 75 }), Theme = "Ifrits" },
		{ Id = "MolochFurnace", Name = "Moloch's Furnace", Center = BOSS, Radius = 95, Levels = table.freeze({ 75, 75 }), Theme = "Moloch" },
	}),
	Camps = freezeList({
		{
			Id = "CinderFlats",
			Name = "The Cinder Flats",
			Region = "CinderFlats",
			Center = v(-110, 290),
			Radius = 48,
			Level = table.freeze({ 65, 67 }),
			Mobs = table.freeze({ { "imp", 3 }, { "hellspawn", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-122, 284), v(-92, 296) }),
			EliteChance = 0.06,
			Respawn = 60,
		},
		{
			Id = "AbishaiRoost",
			Name = "The Abishai Roost",
			Region = "AbishaiRoost",
			Center = v(-380, -60),
			Radius = 52,
			Level = table.freeze({ 66, 68 }),
			Mobs = table.freeze({ { "abishai", 2 }, { "abishai_black", 1 }, { "abishai_green", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(-378, -48), v(-394, -76), v(-360, -66) }),
			EliteChance = 0.08,
			Respawn = 60,
		},
		{
			Id = "ChainedTitans",
			Name = "The Chained Titans",
			Region = "ChainedTitans",
			Center = v(176, 298),
			Radius = 48,
			Level = table.freeze({ 67, 69 }),
			Mobs = table.freeze({ { "hellspawn", 2 }, { "gallu", 2 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(164, 294), v(192, 298) }),
			EliteChance = 0.08,
			Respawn = 62,
		},
		{
			Id = "LocustDunes",
			Name = "The Locust Dunes",
			Region = "LocustDunes",
			Center = v(396, 252),
			Radius = 48,
			Level = table.freeze({ 68, 70 }),
			Mobs = table.freeze({ { "pazuzu_locust", 3 }, { "imp", 1 } }),
			Count = 9,
			Packs = 3,
			Spots = table.freeze({ v(380, 246), v(404, 248), v(392, 270) }),
			EliteChance = 0.1,
			Respawn = 64,
		},
		{
			Id = "CharnelPits",
			Name = "The Charnel Pits",
			Region = "CharnelPits",
			Center = v(-196, -172),
			Radius = 50,
			Level = table.freeze({ 69, 71 }),
			Mobs = table.freeze({ { "eurynomos", 2 }, { "cacodemon", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(-196, -172), v(-212, -158), v(-182, -196) }),
			EliteChance = 0.12,
			Respawn = 68,
		},
		{
			Id = "BrassCitadel",
			Name = "The Brass Citadel",
			Region = "BrassCitadel",
			Center = v(338, -186),
			Radius = 46,
			Level = table.freeze({ 71, 73 }),
			Mobs = table.freeze({ { "abishai_blue", 1 }, { "abishai_white", 1 }, { "abishai", 1 }, { "gallu", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(326, -196), v(352, -196), v(338, -170) }),
			EliteChance = 0.15,
			Respawn = 70,
		},
		{
			Id = "HellForge",
			Name = "The Hell-Forge",
			Region = "HellForge",
			Center = v(-322, -300),
			Radius = 46,
			Level = table.freeze({ 73, 75 }),
			Mobs = table.freeze({ { "ifrit", 2 }, { "cacodemon", 1 }, { "hellspawn", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(-322, -300), v(-346, -306), v(-300, -310) }),
			EliteChance = 0.2,
			Respawn = 75,
		},
	}),
	Boss = table.freeze({
		Id = "Moloch",
		Name = "Moloch",
		MobId = "boss_moloch",
		Level = 75,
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
