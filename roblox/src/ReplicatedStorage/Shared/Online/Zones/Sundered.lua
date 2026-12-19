-- The Faction War's warzone (roblox/ONLINE.md "The Sundered Fields", project 5): the Sundered Fields, where a shard of
-- Olympus fell on the meadows above Asphodel and broke them open. The west is the sky's: gold-veined marble, toppled
-- colonnades, olive groves and the Gilded Bastion (the Concord's camp). The east is the dark's: ash and slate, black
-- spires, dead cypresses and the Ashen Redoubt (the Pact's camp). Down the middle runs the Rift, where the Styx bleeds
-- up as a violet river of souls; the Riven Altar is the island at its heart. Five shrines (Shared/Online/Factions
-- Shrines) stand on the field; the Titan's Grave lies on the north crossing, where a chained titan kneels.
--
-- Reached through the Waygates only (Kind = "World"; PortalService asks FactionService: pledged heroes only, arriving
-- at their own camp). WarService builds the shrines, the camp standards and the soldiers on top of this module.
-- Same data format and frame as Pandemonium.lua: positions LOCAL to the zone origin (WorldOrigin + Zones/Index
-- Offsets.Sundered), +Y up, -Z north, walkable ground flat at FloorY, height only in impassable shapes. The camera
-- looks from the south-east: cliffs, temples and spires stand north and on the far edges; the south stays low.
-- NoRegionWaypoints: no quick-travel stones on the battlefield (only the two camps' graveyards).

local FLOOR = 0
local rng = Random.new(20261218) -- deterministic: client and server get the same zone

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
-- Terrain and prop helpers (as Pandemonium)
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

local CONCORD = v(-430, 0) -- the Gilded Bastion (west camp)
local PACT = v(430, 0) -- the Ashen Redoubt (east camp)
local CONCORD_WP = v(-446, 26)
local PACT_WP = v(446, 26)
local CONCORD_GATE = v(-478, -34)
local PACT_GATE = v(478, -34)
local SHRINES = {
	Dawn = v(-205, -165),
	Hearth = v(-205, 168),
	Riven = v(0, 0),
	Asphodel = v(205, -165),
	Night = v(205, 168),
}
local TITAN = v(0, -238) -- the Titan's Grave: the north crossing, where Talos breaks his chains
local CAMP_RADIUS = 74

-- the Rift: a soul-river down the middle (x wobbling round 0), cut by three crossings: the Titan's Grave (north), the
-- Riven Altar's island (centre) and the Ferryman's Bridge (south)
local RIFT_WIDTH = 34
local RIFT_GAPS = { { -282, -196 }, { -52, 52 }, { 210, 252 } }
local rift = {}
for z = -400, 400, 25 do
	table.insert(rift, { math.sin(z / 70) * 14, z })
end
local function inGap(z: number): boolean
	for _, g in RIFT_GAPS do
		if z > g[1] and z < g[2] then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- The ground: gold-veined marble and pale meadow west, ash and slate east, the Rift between
----------------------------------------------------------------------------------------------------

block("Ground", 0, FLOOR - 8, 0, 1200, 16, 900, 0, false)
-- the sky's half: pale meadow with marble flags breaking through
block("LeafyGrass", -260, FLOOR - 2, 0, 520, 4, 800, 0, false)
for _ = 1, 46 do
	local x, z = rng:NextNumber(-500, -40), rng:NextNumber(-370, 370)
	local roll = rng:NextNumber()
	patch(if roll < 0.35 then "Grass" elseif roll < 0.65 then "Marble" elseif roll < 0.85 then "Limestone" else "Pavement", x, z, rng:NextNumber(8, 26))
end
-- the dark's half: ash and slate, cracked with violet light near the Rift
block("Ground", 260, FLOOR - 2, 0, 520, 4, 800, 0, false)
for _ = 1, 46 do
	local x, z = rng:NextNumber(40, 500), rng:NextNumber(-370, 370)
	local roll = rng:NextNumber()
	patch(if roll < 0.35 then "Slate" elseif roll < 0.6 then "Basalt" elseif roll < 0.85 then "Mud" else "CrackedLava", x, z, rng:NextNumber(8, 24))
end
-- the seam: scorched ground on both banks of the Rift
for z = -390, 390, 30 do
	patch("Basalt", rng:NextNumber(-40, -22), z + rng:NextNumber(-8, 8), rng:NextNumber(10, 18))
	patch("Limestone", rng:NextNumber(22, 40), z + rng:NextNumber(-8, 8), rng:NextNumber(8, 14))
end

-- the Rift: carved out and filled with soul-water (solid: nobody wades it), a soul-stream on top
local rivers = {}
do
	local wet = {}
	for i = 1, #rift - 1 do
		local a, b = rift[i], rift[i + 1]
		wet[i] = not (inGap(a[2]) or inGap(b[2]) or inGap((a[2] + b[2]) / 2))
		if wet[i] then
			strip("Basalt", a[1], a[2], b[1], b[2], RIFT_WIDTH + 14)
		end
	end
	for i = 1, #rift - 1 do
		if not wet[i] then
			continue
		end
		local a, b = rift[i], rift[i + 1]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local length = math.sqrt(dx * dx + dz * dz)
		local yaw = yawOf(dx, dz)
		local cx, cz = (a[1] + b[1]) / 2, (a[2] + b[2]) / 2
		block("Air", cx, FLOOR - 4, cz, RIFT_WIDTH, 8, length, yaw, false)
		block("Water", cx, FLOOR - 5.5, cz, RIFT_WIDTH, 5, length, yaw, true)
		prop("SoulStream", cx, cz, yaw, 1, -3.2, { Length = length, Width = RIFT_WIDTH - 6 })
		if i > 1 and wet[i - 1] then
			cylinder("Air", a[1], FLOOR - 4, a[2], 8, RIFT_WIDTH / 2, false)
			cylinder("Water", a[1], FLOOR - 5.5, a[2], 5, RIFT_WIDTH / 2, true)
		end
	end
	table.insert(rivers, { Points = rift, Width = RIFT_WIDTH })
end

-- the crossings: the Riven Altar's island (marble and black stone), the Titan's Grave, the Ferryman's Bridge
-- (visual polish step 3: an irregular court of marble over broken black stone, not concentric rings; the
-- shapes draw from their own seed so the rest of the zone is unchanged)
do
	local shards = Random.new(5150)
	patch("Basalt", 0, 0, 50)
	for i = 1, 9 do
		local a = i / 9 * math.pi * 2 + shards:NextNumber(-0.25, 0.25)
		local d = shards:NextNumber(36, 54)
		patch("Basalt", math.cos(a) * d, math.sin(a) * d, shards:NextNumber(9, 16))
	end
	patch("Marble", 0, 0, 34)
	for i = 1, 7 do
		local a = i / 7 * math.pi * 2 + shards:NextNumber(-0.3, 0.3)
		local d = shards:NextNumber(26, 36)
		patch("Marble", math.cos(a) * d, math.sin(a) * d, shards:NextNumber(7, 12))
	end
	patch("Basalt", TITAN.X, TITAN.Z, 56)
	patch("Pavement", TITAN.X, TITAN.Z, 44)
	for i = 1, 8 do
		local a = i / 8 * math.pi * 2 + shards:NextNumber(-0.3, 0.3)
		local d = shards:NextNumber(40, 50)
		patch(if i % 2 == 0 then "Pavement" else "Slate", TITAN.X + math.cos(a) * d, TITAN.Z + math.sin(a) * d, shards:NextNumber(6, 11))
	end
end
block("Pavement", 0, FLOOR - 2, 231, RIFT_WIDTH + 30, 4, 42, 0, false)

-- the roads (each camp to its near shrines, the near shrines to the Altar, and the north and south crossings)
road("The Sunward Way", "Pavement", 14, { { CONCORD.X + 50, CONCORD.Z }, { -330, -10 }, { -260, -10 }, { -120, -6 }, { -50, 0 } })
road("The Ashen Way", "Slate", 14, { { PACT.X - 50, PACT.Z }, { 330, 10 }, { 260, 10 }, { 120, 6 }, { 50, 0 } })
road("Dawn Road", "Pavement", 12, { { -330, -10 }, { -260, -100 }, { SHRINES.Dawn.X, SHRINES.Dawn.Z } })
road("Hearth Road", "Pavement", 12, { { -330, -10 }, { -260, 100 }, { SHRINES.Hearth.X, SHRINES.Hearth.Z } })
road("Road of Asphodel", "Slate", 12, { { 330, 10 }, { 260, -100 }, { SHRINES.Asphodel.X, SHRINES.Asphodel.Z } })
road("Night Road", "Slate", 12, { { 330, 10 }, { 260, 100 }, { SHRINES.Night.X, SHRINES.Night.Z } })
road("The Grave Path", "Cobblestone", 12, { { SHRINES.Dawn.X, SHRINES.Dawn.Z }, { -110, -220 }, { TITAN.X, TITAN.Z }, { 110, -220 }, { SHRINES.Asphodel.X, SHRINES.Asphodel.Z } })
road("The Ferryman's Bridge", "Cobblestone", 12, { { SHRINES.Hearth.X, SHRINES.Hearth.Z }, { -110, 228 }, { 0, 231 }, { 110, 228 }, { SHRINES.Night.X, SHRINES.Night.Z } })

-- the shrine plazas
for id, c in SHRINES do
	local west = c.X < 0 or id == "Riven"
	patch(if west then "Limestone" else "Basalt", c.X, c.Z, 40)
	patch(if west then "Marble" else "Slate", c.X, c.Z, 28)
end

-- the camps: marble west, black slate east
patch("Limestone", CONCORD.X, CONCORD.Z, CAMP_RADIUS + 8)
patch("Marble", CONCORD.X, CONCORD.Z, CAMP_RADIUS - 6)
patch("Pavement", CONCORD.X, CONCORD.Z, 22)
patch("Basalt", PACT.X, PACT.Z, CAMP_RADIUS + 8)
patch("Slate", PACT.X, PACT.Z, CAMP_RADIUS - 6)
patch("Cobblestone", PACT.X, PACT.Z, 22)

----------------------------------------------------------------------------------------------------
-- Boundaries: Olympus' broken cliffs (north-west), the black crags (north-east), the far walls west and east
----------------------------------------------------------------------------------------------------

for x = -600, 600, 60 do
	local cx = x + 30
	local west = cx < 0
	local h = rng:NextNumber(54, 78) + (if west then 14 else 0)
	block(if west then (if rng:NextNumber() < 0.6 then "Limestone" else "Rock") else (if rng:NextNumber() < 0.6 then "Basalt" else "Slate"), cx, FLOOR + h / 2 - 8, -428, 64, h + 16, 84)
	block(if west then "Marble" else "Slate", cx + rng:NextNumber(-6, 6), FLOOR + h + 2, -432, 52, 8, 64)
end
for x = -540, 540, 24 do
	ball(if x < 0 then "Limestone" else "Basalt", x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -390 + rng:NextNumber(-4, 2), rng:NextNumber(11, 18))
end
for z = -480, 480, 60 do
	local h = rng:NextNumber(46, 66)
	block(if rng:NextNumber() < 0.6 then "Limestone" else "Rock", -569, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	block("Marble", -572, FLOOR + h + 2, z + 30, 70, 8, 56)
	block(if rng:NextNumber() < 0.6 then "Basalt" else "Slate", 569, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -380, 380, 24 do
	ball(if rng:NextNumber() < 0.6 then "Limestone" else "Rock", -530 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17))
	ball(if rng:NextNumber() < 0.6 then "Basalt" else "Slate", 530 + rng:NextNumber(-5, 2), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17))
end
-- south: low earth banks (the camera's side)
block("Ground", 0, FLOOR + 1, 438, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	ball(if x < 0 then "LeafyGrass" else "Ground", x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 408 + rng:NextNumber(-4, 6), r)
end
-- the Rift runs on under the walls, north and south
block("Air", 0, FLOOR - 4, -470, RIFT_WIDTH, 8, 140, 0, false)
block("Water", 0, FLOOR - 5.5, -470, RIFT_WIDTH, 5, 140, 0, false)
block("Air", 0, FLOOR - 4, 470, RIFT_WIDTH, 8, 140, 0, false)
block("Water", 0, FLOOR - 5.5, 470, RIFT_WIDTH, 5, 140, 0, false)

----------------------------------------------------------------------------------------------------
-- Backdrop (Solid = false): far ground FIRST; marble peaks and clouds west, black spires east
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Ground", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2300), Yaw = 0, Solid = false })
for x = -1100, -100, 90 do
	local h = rng:NextNumber(90, 190)
	block(if rng:NextNumber() < 0.6 then "Limestone" else "Marble", x + rng:NextNumber(-25, 25), FLOOR + h / 2 - 10, -600 - rng:NextNumber(0, 240), rng:NextNumber(70, 120), h + 20, rng:NextNumber(60, 110), rng:NextNumber(-20, 20), false)
end
for x = 100, 1100, 90 do
	local h = rng:NextNumber(70, 160)
	local w = rng:NextNumber(40, 80)
	block(if rng:NextNumber() < 0.7 then "Basalt" else "Slate", x + rng:NextNumber(-25, 25), FLOOR + h / 2 - 10, -600 - rng:NextNumber(0, 240), w, h + 20, w * rng:NextNumber(0.7, 1.3), rng:NextNumber(-20, 20), false)
end
for z = -900, 700, 100 do
	local h = rng:NextNumber(70, 140)
	block("Limestone", -700 - rng:NextNumber(0, 240), FLOOR + h / 2 - 10, z + rng:NextNumber(-30, 30), rng:NextNumber(70, 110), h + 20, rng:NextNumber(70, 110), rng:NextNumber(-20, 20), false)
	block("Basalt", 700 + rng:NextNumber(0, 240), FLOOR + h / 2 - 10, z + rng:NextNumber(-30, 30), rng:NextNumber(50, 80), h + 20, rng:NextNumber(50, 80), rng:NextNumber(-20, 20), false)
end
for x = -1200, 1200, 100 do
	for z = 520, 1000, 120 do
		ball(if x < 0 then "LeafyGrass" else "Ground", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end
for _, s in { { 200, -700, 2.4 }, { 420, -640, 2 }, { 640, -560, 1.8 }, { 760, -200, 1.6 }, { 300, -820, 2.8 } } do
	prop("BlackSpire", s[1], s[2], rng:NextNumber(0, 360), s[3], 0, { Height = 90 })
end
for _, c in { { -300, -620, 90 }, { -620, -480, 110 }, { -820, -120, 100 }, { -160, -760, 120 }, { -520, 260, 80 } } do
	prop("Cloud", c[1], c[2], rng:NextNumber(0, 360), 3, c[3])
end

----------------------------------------------------------------------------------------------------
-- The camps: the Gilded Bastion (Concord, west) and the Ashen Redoubt (Pact, east)
----------------------------------------------------------------------------------------------------

-- the Gilded Bastion: a ring of marble columns, the graveyard stone, a Waygate home, fires and tents
prop("Waypoint", CONCORD_WP.X, CONCORD_WP.Z, 0, 1, 0, { Id = "Sundered_Concord" })
prop("Waygate", CONCORD_GATE.X, CONCORD_GATE.Z, 90, 1, 0, { Id = "Sundered_ConcordGate", Color = Color3.fromRGB(255, 206, 96) })
-- (polish step 4: the rings are jittered from their own Random, so the zone's rng sequence is unchanged and the
-- columns no longer stand like a perfect fence)
local ringJitter = Random.new(5213)
for i = 0, 13 do
	local a = math.rad(i * (360 / 14) + 10 + ringJitter:NextNumber(-6, 6))
	local d = CAMP_RADIUS - 4 + ringJitter:NextNumber(-4, 3)
	local x, z = CONCORD.X + math.cos(a) * d, CONCORD.Z + math.sin(a) * d
	if math.abs(math.sin(a)) > 0.32 or math.cos(a) < 0 then -- the east side stays open to the field
		prop("Column", x, z, 0, 0.9, 0, { Broken = i % 4 == 1, Height = 13 })
	end
end
prop("FireBowl", CONCORD.X + 10, CONCORD.Z - 4, 0, 1.6, 0, { Sacred = true })
prop("GodStatue", CONCORD.X - 52, CONCORD.Z + 34, 70, 1.4, 0, { God = "Athena" })
prop("GodStatue", CONCORD.X - 52, CONCORD.Z - 50, 110, 1.4, 0, { God = "Apollo" })
for _, t in { { -462, 48, 0 }, { -480, 20, 90 }, { -408, 50, 0 }, { -390, -58, 90 } } do
	prop("Tent", t[1], t[2], t[3], 1.1)
end
prop("OliveTree", -470, -66, 0, 1.2, 0, { Golden = true })
prop("OliveTree", -380, 56, 40, 1)

-- the Ashen Redoubt: black spires and soul-lanterns round a pit of green fire, the graveyard stone, a Waygate home
prop("Waypoint", PACT_WP.X, PACT_WP.Z, 0, 1, 0, { Id = "Sundered_Pact" })
prop("Waygate", PACT_GATE.X, PACT_GATE.Z, -90, 1, 0, { Id = "Sundered_PactGate", Color = Color3.fromRGB(184, 120, 255) })
for i = 0, 11 do
	local a = math.rad(i * 30 + 15 + ringJitter:NextNumber(-6, 6))
	local d = CAMP_RADIUS - 2 + ringJitter:NextNumber(-4, 3)
	local x, z = PACT.X + math.cos(a) * d, PACT.Z + math.sin(a) * d
	if math.abs(math.sin(a)) > 0.32 or math.cos(a) > 0 then -- the west side stays open to the field
		prop("BlackSpire", x, z, rng:NextNumber(0, 360), 0.32, 0, { Height = 26 })
	end
end
prop("FireBowl", PACT.X - 10, PACT.Z - 4, 0, 1.6, 0, { Sacred = true })
for _, l in { { 400, 40 }, { 460, -60 }, { 400, -56 }, { 470, 58 }, { 380, 4 } } do
	prop("HellLantern", l[1], l[2], 0, 1.1, 0, { Souls = true, Light = l[1] ~= 470 })
end
prop("Gibbet", 486, 62, 30, 1)
prop("DeadTree", 470, -70, 0, 1.2, 0, { Pale = true })
prop("DeadTree", 384, 60, 0, 1, 0, { Pale = true })

----------------------------------------------------------------------------------------------------
-- The shrines' surroundings (WarService builds the shrines themselves) and the Titan's Grave
----------------------------------------------------------------------------------------------------

-- Dawn: a ruined sun temple behind it, Helios' fires
prop("GoldTemple", SHRINES.Dawn.X - 8, SHRINES.Dawn.Z - 62, 0, 1, 0, { Width = 40, Depth = 24, Ruined = true })
prop("FireBowl", SHRINES.Dawn.X - 34, SHRINES.Dawn.Z + 26, 0, 1)
prop("FireBowl", SHRINES.Dawn.X + 34, SHRINES.Dawn.Z + 26, 0, 1)
prop("GodStatue", SHRINES.Dawn.X + 52, SHRINES.Dawn.Z - 30, -60, 1.3, 0, { God = "Zeus", Broken = true })
-- Hearth: an olive grove and a ring of columns round the old hearth
for i = 0, 5 do
	local a = math.rad(i * 60 + 30 + ringJitter:NextNumber(-10, 10))
	local d = 34 + ringJitter:NextNumber(-3, 4)
	prop("Column", SHRINES.Hearth.X + math.cos(a) * d, SHRINES.Hearth.Z + math.sin(a) * d, 0, 0.85, 0, { Broken = i % 2 == 0, Height = 12 + ringJitter:NextNumber(-2, 3) })
end
for _, o in { { -262, 210 }, { -150, 214 }, { -270, 128 }, { -236, 236 } } do
	prop("OliveTree", o[1], o[2], rng:NextNumber(0, 360), 1)
end
-- the Riven Altar: half marble, half black stone; fallen columns west, spires east
prop("Column", -38, -22, 0, 1, 0, { Fallen = true })
prop("Column", -40, 26, 0, 1, 0, { Broken = true, Height = 14 })
prop("BlackSpire", 40, -26, 20, 0.4, 0, { Height = 30 })
prop("BlackSpire", 42, 24, 70, 0.34, 0, { Height = 30 })
-- Asphodel: dark cypresses round a soul-fire, the old temple of the pale queen
for i = 0, 5 do
	local a = math.rad(i * 60 + ringJitter:NextNumber(-12, 12))
	local d = 38 + ringJitter:NextNumber(-4, 5)
	prop("Cypress", SHRINES.Asphodel.X + math.cos(a) * d, SHRINES.Asphodel.Z + math.sin(a) * d, 0, ringJitter:NextNumber(0.85, 1.15))
end
prop("Temple", SHRINES.Asphodel.X + 6, SHRINES.Asphodel.Z - 64, 0, 1, 0, { Width = 34, Depth = 20 })
-- Night: a sealed sigil under it, lanterns of soul-fire
prop("SinSigil", SHRINES.Night.X, SHRINES.Night.Z, 0, 1, 0, { Sin = "Seal", Radius = 30, Obelisks = false })
for _, l in { { 168, 136 }, { 242, 136 }, { 168, 200 }, { 242, 200 } } do
	prop("HellLantern", l[1], l[2], 0, 1, 0, { Souls = true, Light = l[2] == 136 })
end
-- the Titan's Grave: the chained titan kneels against the north cliffs; obsidian and storm-rods round the crossing
prop("ChainedTitan", TITAN.X, TITAN.Z - 92, 0, 1.6)
prop("StormPylon", TITAN.X - 54, TITAN.Z - 30, 0, 1)
prop("ObsidianSpire", TITAN.X + 56, TITAN.Z - 28, 0, 1.2)
prop("FireBowl", TITAN.X - 40, TITAN.Z + 44, 0, 1)
prop("HellLantern", TITAN.X + 40, TITAN.Z + 44, 0, 1, 0, { Souls = true })
-- the Ferryman's Bridge: a lantern at each end
prop("HellLantern", -34, 214, 0, 1, 0, { Souls = true, Light = false })
prop("HellLantern", 34, 248, 0, 1, 0, { Souls = true })
prop("FireBowl", -34, 248, 0, 0.8)

----------------------------------------------------------------------------------------------------
-- The battlefield: the wreck of the sky west (fallen columns, broken gods), the dark's growth east
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ CONCORD.X, CONCORD.Z, CAMP_RADIUS + 14 },
	{ PACT.X, PACT.Z, CAMP_RADIUS + 14 },
	{ TITAN.X, TITAN.Z, 78 },
	{ TITAN.X, TITAN.Z - 92, 46 },
	{ 0, 231, 40 },
}
for _, c in SHRINES do
	table.insert(KEEP_OUT, { c.X, c.Z, 58 })
end
local function open(x: number, z: number, margin: number): boolean
	if math.abs(x) > 500 or math.abs(z) > 370 then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 + margin then
			return false
		end
	end
	if polyDistance(x, z, rift) < RIFT_WIDTH / 2 + 12 + margin then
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
			local reach = if p[1] == "GoldTemple" or p[1] == "Temple" then 34 else 9
			if dx * dx + dz * dz < reach * reach then
				return false
			end
		end
	end
	return true
end
local function grove(kind: string, count: number, x0: number, x1: number, z0: number, z1: number, margin: number, scaleMin: number, scaleMax: number, options: any?)
	local placed = 0
	for _ = 1, count * 10 do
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
-- west: the shard of Olympus
grove("Column", 14, -500, -60, -370, 370, 8, 0.85, 1.1, { Fallen = true })
grove("Column", 10, -500, -60, -370, 370, 8, 0.85, 1.1, { Broken = true, Height = 14 })
grove("OliveTree", 12, -500, -60, -360, 360, 10, 0.9, 1.2)
grove("Cypress", 8, -500, -60, -360, 360, 8, 0.85, 1.05)
grove("FireBowl", 4, -460, -80, -340, 340, 8, 0.8, 0.9, { Cold = true })
-- east: the dark coming up
grove("DeadTree", 14, 60, 500, -360, 360, 9, 0.85, 1.25, { Pale = true })
grove("BlackSpire", 9, 60, 500, -370, 370, 12, 0.28, 0.46, { Height = 30 })
grove("ObsidianSpire", 7, 60, 500, -360, 360, 10, 0.8, 1.2)
grove("Gibbet", 4, 80, 480, -340, 340, 10, 0.9, 1)
grove("HellLantern", 8, 60, 490, -360, 360, 6, 0.9, 1.05, { Souls = true, Light = false })

----------------------------------------------------------------------------------------------------
-- Ground clutter (no collision): rubble and grass west, bones and ash east
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = {
	{ CONCORD.X, CONCORD.Z, CAMP_RADIUS - 10 },
	{ PACT.X, PACT.Z, CAMP_RADIUS - 10 },
	{ TITAN.X, TITAN.Z, 54 },
}
for _, c in SHRINES do
	table.insert(CLUTTER_KEEP, { c.X, c.Z, 26 })
end
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, rift) < RIFT_WIDTH / 2 + 4 then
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
	local x, z = rng:NextNumber(-500, 500), rng:NextNumber(-375, 375)
	local roll = rng:NextNumber()
	if x < 0 then
		if roll < 0.5 then
			scatterAt("Tuft", x, z, rng:NextNumber(0.8, 1.2))
		elseif roll < 0.85 then
			scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.2))
		else
			scatterAt("Shrub", x, z, rng:NextNumber(0.6, 0.9))
		end
	else
		if roll < 0.3 then
			scatterAt("Tuft", x, z, rng:NextNumber(0.8, 1.1), { Dry = true })
		elseif roll < 0.7 then
			scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.3))
		else
			scatterAt("Bones", x, z, rng:NextNumber(0.8, 1.2))
		end
	end
end
for _ = 1, 100 do
	scatterAt("Rock", rng:NextNumber(-490, 490), rng:NextNumber(-376, -360), rng:NextNumber(1, 2))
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
	Id = "Sundered",
	Name = "The Sundered Fields",
	Kind = "World",
	Portal = table.freeze({
		RequiredLevel = 20,
		Name = "The Sundered Fields",
		Title = "The Faction War",
		Blurb = "Where a shard of Olympus fell on the meadows above Asphodel and broke them open. The Concord of Olympus and the Chthonic Pact fight over its five shrines: the other banner can kill you here. Pledged heroes only; every hero fights at level 40.",
		Color = Color3.fromRGB(255, 150, 120),
		Arrival = "Sundered_Concord",
	}),
	-- every hero is normalized here (Shared/Online/Factions.War.NormalLevel); the band only feeds the travel lists
	Level = table.freeze({ 20, 80 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 380 }),
	Theme = "Olympus",
	Kit = "Asphodel",
	NoRegionWaypoints = true,
	Scatter = scatter,
	LightScale = 0.75,
	MaxLights = 64,
	-- gold-veined marble and pale meadow west; ash, slate and violet-cracked stone east
	MaterialColors = table.freeze({
		LeafyGrass = Color3.fromRGB(156, 150, 86), -- the Concord side: gold-green meadow
		Grass = Color3.fromRGB(168, 172, 110),
		Marble = Color3.fromRGB(230, 218, 196),
		Limestone = Color3.fromRGB(206, 190, 160),
		Pavement = Color3.fromRGB(196, 182, 156),
		Cobblestone = Color3.fromRGB(150, 136, 130),
		Ground = Color3.fromRGB(96, 82, 98), -- the Pact side: violet blight
		Mud = Color3.fromRGB(70, 58, 70),
		Slate = Color3.fromRGB(86, 76, 96),
		Basalt = Color3.fromRGB(52, 44, 60),
		CrackedLava = Color3.fromRGB(122, 84, 176), -- blight veins and rift-glow cracks (was a neon lilac)
		Rock = Color3.fromRGB(150, 136, 120),
		Sand = Color3.fromRGB(196, 178, 140),
		WoodPlanks = Color3.fromRGB(110, 84, 60),
	}),
	-- the Rift: the Styx bleeding up, violet and full of pale soul-light (SoulStream props)
	WaterColor = Color3.fromRGB(70, 36, 110),
	WaterTransparency = 0.3,
	WaterReflectance = 0.4,
	WaterWaveSize = 0.08,
	WaterWaveSpeed = 4,
	Greybox = table.freeze({ Material = "Marble", Color = Color3.fromRGB(214, 204, 186), Dark = Color3.fromRGB(70, 60, 78), Floor = Color3.fromRGB(196, 182, 156) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(190, 176, 156), Color3.fromRGB(120, 108, 116), Color3.fromRGB(72, 62, 76) }),
		Shrub = Color3.fromRGB(90, 104, 60),
		ShrubLeaf = Color3.fromRGB(130, 150, 80),
		Tuft = Color3.fromRGB(150, 164, 96),
		TuftDry = Color3.fromRGB(140, 120, 116),
	}),
	Map = table.freeze({
		Paper = table.freeze({ 222, 206, 184 }),
		Wash = table.freeze({ Marble = { 244, 236, 222 }, Slate = { 150, 140, 160 }, Basalt = { 120, 108, 130 }, Pavement = { 226, 214, 196 } }),
		WaterTint = table.freeze({ { 170, 140, 210 }, { 110, 70, 160 } }), -- the Rift
	}),
	ClearSize = Vector3.new(2700, 380, 2400),
	StartWaypoint = "Sundered_Concord",
	Waypoints = table.freeze({
		table.freeze({ Id = "Sundered_Concord", Name = "The Gilded Bastion", Position = CONCORD_WP, Town = true, Faction = "Concord" }),
		table.freeze({ Id = "Sundered_Pact", Name = "The Ashen Redoubt", Position = PACT_WP, Town = true, Faction = "Pact" }),
	}),
	-- no SafeZones: the camps are sanctuaries only for their own banner (WarService reads WarCamps: no harm comes to a
	-- hero in their own camp; an enemy inside it is burned by its wardens)
	SafeZones = table.freeze({}),
	WarCamps = table.freeze({
		table.freeze({ Id = "ConcordCamp", Name = "The Gilded Bastion", Center = CONCORD, Radius = CAMP_RADIUS, Faction = "Concord" }),
		table.freeze({ Id = "PactCamp", Name = "The Ashen Redoubt", Center = PACT, Radius = CAMP_RADIUS, Faction = "Pact" }),
	}),
	BossArenas = freezeList({
		{ Id = "TitansGrave", Name = "The Titan's Grave", Center = TITAN, Radius = 70 },
	}),
	Regions = freezeList({
		{ Id = "GildedBastion", Name = "The Gilded Bastion", Center = CONCORD, Radius = CAMP_RADIUS + 20, Levels = table.freeze({ 40, 40 }), Theme = "Concord camp" },
		{ Id = "AshenRedoubt", Name = "The Ashen Redoubt", Center = PACT, Radius = CAMP_RADIUS + 20, Levels = table.freeze({ 40, 40 }), Theme = "Pact camp" },
		{ Id = "ShrineDawn", Name = "Shrine of Dawn", Center = SHRINES.Dawn, Radius = 70, Levels = table.freeze({ 40, 40 }), Theme = "Shrine" },
		{ Id = "ShrineHearth", Name = "Shrine of the Hearth", Center = SHRINES.Hearth, Radius = 70, Levels = table.freeze({ 40, 40 }), Theme = "Shrine" },
		{ Id = "RivenAltar", Name = "The Riven Altar", Center = SHRINES.Riven, Radius = 70, Levels = table.freeze({ 40, 40 }), Theme = "Shrine" },
		{ Id = "ShrineAsphodel", Name = "Shrine of Asphodel", Center = SHRINES.Asphodel, Radius = 70, Levels = table.freeze({ 40, 40 }), Theme = "Shrine" },
		{ Id = "ShrineNight", Name = "Shrine of Night", Center = SHRINES.Night, Radius = 70, Levels = table.freeze({ 40, 40 }), Theme = "Shrine" },
		{ Id = "TitansGrave", Name = "The Titan's Grave", Center = TITAN, Radius = 80, Levels = table.freeze({ 40, 40 }), Theme = "The Titan" },
		{ Id = "SunderedFields", Name = "The Sundered Fields", Center = Vector3.zero, Radius = 600, Levels = table.freeze({ 40, 40 }), Theme = "Open war" },
	}),
	Camps = table.freeze({}),
	Exits = table.freeze({}),
	Entries = table.freeze({}),
	Roads = table.freeze(roads),
	Rivers = table.freeze(rivers),
	Terrain = table.freeze(terrain),
	Props = table.freeze(props),
	Collision = table.freeze(collision),
})
