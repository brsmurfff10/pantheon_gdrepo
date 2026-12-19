-- World 1 of Pantheon Online's Waygates (roblox/ONLINE.md "Wave 4: Worlds, Regions and Polish"): Olympus, the
-- Shattered Heights. Level 35-45. The halls of the gods broke apart and drifted: eight marble sky-islands float over a
-- sea of sunset-gold cloud, joined by bridges of hardened light. Hestia's Hearth (the town, south-west) still keeps
-- the gods' fire; the Broken Colonnade (west), the Terrace of Iris (centre), the Harpy Eyrie (north-west), the Garden
-- of the Hesperides (south-east), the Forge of Hephaestus (east) and the Stormwall (north-east) ring the Bronze Throne
-- (north), where Talos still stands guard over an empty Olympus.
--
-- Reached through the Waygates only (Kind = "World"; Services/Online/PortalService). Same data format and frame as
-- Outskirts.lua / Asphodel.lua: positions LOCAL to the zone origin (WorldOrigin + Zones/Index Offsets.Olympus), +Y up,
-- -Z north, walkable ground flat at FloorY. The islands are terrain discs at the floor over stepped rock roots; the
-- void between them is open sky held shut by invisible Collision boxes (built from the islands and bridges below, so a
-- light bridge is the only way across a chasm). The camera looks from the south-east: statues and tall temples stand
-- on the north and west sides of their islands.

local FLOOR = 0
local rng = Random.new(20261224) -- deterministic: client and server get the same zone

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
-- The islands and the bridges of light
----------------------------------------------------------------------------------------------------

-- Each island is a few overlapping discs { x, z, radius } (its walkable ground ends WALK_MARGIN inside the rim).
local ISLANDS = {
	Hearth = { { -330, 250, 120 }, { -250, 300, 70 }, { -410, 170, 60 } },
	Colonnade = { { -380, -60, 85 }, { -300, -120, 70 }, { -420, -150, 55 } },
	Iris = { { -40, 80, 90 }, { 40, 40, 70 } },
	Eyrie = { { -120, -250, 80 }, { -60, -300, 55 } },
	Garden = { { 230, 250, 100 }, { 320, 200, 70 } },
	Forge = { { 330, -40, 90 }, { 420, -100, 60 } },
	Storm = { { 320, -270, 75 }, { 410, -290, 55 } },
	Throne = { { 110, -280, 75 } },
}
local ISLAND_ORDER = { "Hearth", "Colonnade", "Iris", "Eyrie", "Garden", "Forge", "Storm", "Throne" }
local WALK_MARGIN = 5

-- Bridges of light: { name, from, to } (both ends well inside an island)
local BRIDGES = {
	{ "Hearth-Iris", { -235, 235 }, { -100, 115 } },
	{ "Hearth-Colonnade", { -345, 150 }, { -360, 10 } },
	{ "Colonnade-Eyrie", { -305, -160 }, { -185, -230 } },
	{ "Iris-Eyrie", { -30, 5 }, { -95, -185 } },
	{ "Iris-Garden", { 65, 95 }, { 165, 205 } },
	{ "Iris-Forge", { 95, 25 }, { 255, -15 } },
	{ "Forge-Storm", { 345, -115 }, { 330, -200 } },
	{ "Eyrie-Throne", { -15, -300 }, { 45, -285 } },
	{ "Iris-Throne", { 40, -15 }, { 90, -210 } },
}
local BRIDGE_WIDTH = 14

local function onIsland(x: number, z: number, margin: number): boolean
	for _, name in ISLAND_ORDER do
		for _, lobe in ISLANDS[name] do
			local dx, dz = x - lobe[1], z - lobe[2]
			local r = lobe[3] - margin
			if r > 0 and dx * dx + dz * dz <= r * r then
				return true
			end
		end
	end
	return false
end

local function onBridge(x: number, z: number, extra: number): boolean
	for _, b in BRIDGES do
		if polyDistance(x, z, { b[2], b[3] }) <= BRIDGE_WIDTH / 2 + extra then
			return true
		end
	end
	return false
end

-- an island: a flat disc of `top` ground per lobe over stepped rock roots that taper down into the cloud sea, rim
-- boulders here and there (they're the island's edge, not a wall: the void collision does the stopping)
local function island(lobes: { { number } }, top: string)
	for _, lobe in lobes do
		local x, z, r = lobe[1], lobe[2], lobe[3]
		cylinder(top, x, FLOOR - 8, z, 16, r, false)
		local layers = if r >= 90 then 6 elseif r >= 60 then 5 else 4
		local jx, jz = 0, 0
		for k = 0, layers - 1 do
			local radius = r * (0.94 - k * (0.8 / layers))
			jx += rng:NextNumber(-0.06, 0.06) * r
			jz += rng:NextNumber(-0.06, 0.06) * r
			local material = if k == 0 then "Sandstone" elseif k % 2 == 0 then "Rock" else "Slate"
			cylinder(material, x + jx, FLOOR - 23 - k * 14, z + jz, 15, radius, false)
		end
		-- the tip of the root
		ball("Rock", x + jx, FLOOR - 23 - layers * 14, z + jz, r * 0.16, false)
		-- craggy underside
		for _ = 1, math.floor(r / 12) do
			local a = rng:NextNumber(0, math.pi * 2)
			local d = rng:NextNumber(0.55, 0.9) * r
			ball(if rng:NextNumber() < 0.5 then "Rock" else "Sandstone", x + math.cos(a) * d, FLOOR - rng:NextNumber(20, 34), z + math.sin(a) * d, rng:NextNumber(7, 13), false)
		end
		-- cliff lips under the rim (visual polish step 3): a ring of rock bulges just under the edge, so the island
		-- reads as a crag with an underside, not a pancake. They stay below the floor (never walkable; the void
		-- collision still does the stopping) and draw from their own seed, so nothing after them moves.
		local crag = Random.new(math.floor(x * 7 + z * 13 + r))
		local count = math.max(math.floor(2 * math.pi * r / 16), 8)
		for i = 1, count do
			local a = (i + crag:NextNumber(-0.3, 0.3)) / count * math.pi * 2
			local d = r - crag:NextNumber(2, 7)
			local size = crag:NextNumber(8, 13)
			ball(if crag:NextNumber() < 0.6 then "Rock" else "Slate", x + math.cos(a) * d, FLOOR - 4 - size - crag:NextNumber(0, 6), z + math.sin(a) * d, size, false)
		end
	end
end

-- a small floating rock in the void (scenery only; never walkable)
local function islet(x: number, z: number, r: number, y: number, top: string?)
	cylinder(top or "Grass", x, y - 4, z, 8, r, false)
	cylinder("Sandstone", x, y - 13, z, 10, r * 0.75, false)
	cylinder("Rock", x, y - 22, z, 10, r * 0.5, false)
	ball("Rock", x, y - 30, z, r * 0.3, false)
end

----------------------------------------------------------------------------------------------------
-- The layout
----------------------------------------------------------------------------------------------------

local TOWN = v(-325, 250) -- Hestia's Hearth
local TOWN_WP = v(-300, 262)
local IRIS_WP = v(0, 110)
local FORGE_WP = v(300, -10)
local BOSS = v(110, -282)
local WAYGATE = v(-272, 318)

for _, name in ISLAND_ORDER do
	island(ISLANDS[name], if name == "Forge" or name == "Storm" then "Ground" else "Grass")
end

-- meadow variation on the tops
for _ = 1, 70 do
	local x, z = rng:NextNumber(-470, 470), rng:NextNumber(-370, 370)
	if onIsland(x, z, 18) then
		local roll = rng:NextNumber()
		patch(if roll < 0.5 then "LeafyGrass" elseif roll < 0.8 then "Ground" else "Limestone", x, z, rng:NextNumber(8, 20))
	end
end

-- Hestia's Hearth: a marble agora round the sacred fire
patch("Limestone", TOWN.X, TOWN.Z, 74)
patch("Pavement", TOWN.X, TOWN.Z, 58)
patch("Salt", -345, 250, 14) -- the hearth's round
patch("Pavement", TOWN_WP.X, TOWN_WP.Z, 16)
patch("Limestone", WAYGATE.X, WAYGATE.Z, 24)
patch("Salt", WAYGATE.X, WAYGATE.Z, 16)
block("Pavement", -340, FLOOR - 2, 178, 56, 4, 40, 0, false) -- the temple of Hestia's stylobate ground

-- marble paths from the bridgeheads to the waypoints
road("Hearth way", "Limestone", 12, { { TOWN_WP.X, TOWN_WP.Z }, { -262, 246 }, { -235, 235 } })
road("Colonnade steps", "Limestone", 12, { { -330, 200 }, { -345, 150 } })
road("Iris terrace", "Pavement", 12, { { -100, 115 }, { -50, 115 }, { IRIS_WP.X, IRIS_WP.Z }, { 65, 95 } })
road("Iris cross", "Pavement", 12, { { IRIS_WP.X, IRIS_WP.Z }, { 10, 40 }, { -30, 5 } })
road("Iris south", "Pavement", 12, { { 10, 40 }, { 95, 25 } })
road("Iris north", "Limestone", 10, { { 10, 40 }, { 40, -15 } })
road("Colonnade way", "Limestone", 12, { { -360, 10 }, { -350, -60 }, { -320, -120 }, { -305, -160 } })
road("Eyrie track", "Ground", 10, { { -185, -230 }, { -120, -250 }, { -60, -295 }, { -15, -300 } })
road("Eyrie spur", "Ground", 10, { { -95, -185 }, { -110, -225 } })
road("Garden walk", "Limestone", 12, { { 165, 205 }, { 230, 236 }, { 300, 210 } })
road("Forge road", "Ground", 12, { { 255, -15 }, { FORGE_WP.X, FORGE_WP.Z }, { 350, -60 }, { 345, -115 } })
road("Storm stair", "Ground", 10, { { 330, -200 }, { 340, -255 }, { 395, -290 } })
road("Throne way", "Limestone", 12, { { 45, -285 }, { 90, -210 } })

-- plazas and camp grounds
patch("Limestone", IRIS_WP.X, IRIS_WP.Z, 20)
patch("Salt", IRIS_WP.X, IRIS_WP.Z, 12)
patch("Ground", FORGE_WP.X, FORGE_WP.Z, 20)
patch("Pavement", FORGE_WP.X, FORGE_WP.Z, 12)
patch("Limestone", -370, -95, 44) -- Broken Colonnade
patch("Pavement", -340, -130, 30)
patch("Ground", -110, -258, 40) -- Harpy Eyrie
patch("LeafyGrass", 255, 235, 50) -- Garden of the Hesperides
patch("CrackedLava", 385, -88, 9) -- the Forge's lava pool
patch("Basalt", 365, -70, 42)
patch("Ground", 350, -282, 44) -- Stormwall
patch("Limestone", BOSS.X, BOSS.Z, 58) -- the Bronze Throne
patch("Pavement", BOSS.X, BOSS.Z, 44)
patch("Salt", BOSS.X, BOSS.Z, 20)

----------------------------------------------------------------------------------------------------
-- The sky: floating islets in the chasms, far islands and Olympus's peak past the edge (Solid = false)
----------------------------------------------------------------------------------------------------

islet(-185, 345, 18, -18)
islet(-480, 40, 20, -34)
islet(180, 92, 14, -24)
islet(-200, -40, 16, -30)
islet(200, -168, 15, -20)
islet(480, 150, 16, -40)
islet(-20, -160, 12, -14)
islet(470, -200, 13, -26, "Limestone")
islet(-470, 330, 17, -44)
islet(60, 330, 22, -36)
-- far islands round the edge (some high in the north, behind the play space)
for _ = 1, 26 do
	local side = rng:NextInteger(1, 4)
	local x, z, y
	if side == 1 then
		x, z, y = rng:NextNumber(-1000, 1000), rng:NextNumber(-900, -520), rng:NextNumber(-20, 110)
	elseif side == 2 then
		x, z, y = rng:NextNumber(-1000, -620), rng:NextNumber(-600, 700), rng:NextNumber(-60, 50)
	elseif side == 3 then
		x, z, y = rng:NextNumber(620, 1000), rng:NextNumber(-600, 700), rng:NextNumber(-60, 50)
	else
		x, z, y = rng:NextNumber(-900, 900), rng:NextNumber(520, 900), rng:NextNumber(-90, -40)
	end
	islet(x, z, rng:NextNumber(24, 60), y, if rng:NextNumber() < 0.7 then "Grass" else "Limestone")
end
-- Olympus itself, far north: a marble-veined peak rising out of the clouds
do
	local px, pz = 120, -1080
	local radius = 330
	for k = 0, 9 do
		local r = radius * (1 - k * 0.095)
		cylinder(if k >= 7 then "Snow" elseif k % 3 == 0 then "Limestone" else "Rock", px + rng:NextNumber(-12, 12), FLOOR - 60 + k * 42, pz + rng:NextNumber(-12, 12), 46, r, false)
	end
	for _ = 1, 10 do
		local a = rng:NextNumber(0, math.pi * 2)
		ball("Rock", px + math.cos(a) * radius * 0.8, FLOOR + rng:NextNumber(-20, 90), pz + math.sin(a) * radius * 0.6, rng:NextNumber(60, 110), false)
	end
end

----------------------------------------------------------------------------------------------------
-- Hestia's Hearth (town): the sacred fire, the waypoint, the Waygate home, the temple of Hestia, stash
----------------------------------------------------------------------------------------------------

prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Olympus_Hearth" })
prop("Waygate", WAYGATE.X, WAYGATE.Z, -20, 1, 0, { Id = "Olympus_Waygate", Color = Color3.fromRGB(255, 200, 110) })
prop("FireBowl", -345, 250, 0, 2.2, 0, { Sacred = true })
for i = 0, 5 do
	local a = math.rad(i * 60 + 30)
	prop("FireBowl", -345 + math.cos(a) * 22, 250 + math.sin(a) * 22, 0, 0.8)
end
prop("GoldTemple", -340, 178, 0, 1, 0, { Width = 44, Depth = 26 }) -- the temple of Hestia, north of the agora
prop("Stash", -296, 222, 180)
prop("GodStatue", -432, 196, 70, 1.6, 0, { God = "Athena" })
prop("GodStatue", -398, 310, 140, 1.2, 0, { God = "Hera" })
for _, p in { { -270, 210 }, { -262, 282 }, { -392, 262 }, { -300, 330 } } do
	prop("Column", p[1], p[2], 0, 0.9, 0, { Broken = false, Height = 13 })
end
for _, p in { { -428, 240 }, { -436, 150 }, { -392, 136 }, { -430, 270 }, { -380, 340 } } do
	prop("Cypress", p[1], p[2], 0, 0.9)
end
for _, p in { { -250, 330 }, { -214, 300 }, { -360, 310 }, { -406, 214 } } do
	prop("OliveTree", p[1], p[2], rng:NextNumber(0, 360), 1)
end
prop("urn_0", -292, 300, 0)
prop("urn_1", -306, 304, 0)
prop("urn_0", -374, 214, 0)

----------------------------------------------------------------------------------------------------
-- Bridges of light, each end marked by a pair of golden pylons (LightBridge draws both)
----------------------------------------------------------------------------------------------------

for _, b in BRIDGES do
	local a, c = b[2], b[3]
	local dx, dz = c[1] - a[1], c[2] - a[2]
	local length = math.sqrt(dx * dx + dz * dz)
	prop("LightBridge", (a[1] + c[1]) / 2, (a[2] + c[2]) / 2, yawOf(dx, dz), 1, 0, { Length = length + 8, Width = BRIDGE_WIDTH })
end

----------------------------------------------------------------------------------------------------
-- The Terrace of Iris (centre): the waypoint, the Temple of the Twelve, the lions' terrace
----------------------------------------------------------------------------------------------------

prop("Waypoint", IRIS_WP.X, IRIS_WP.Z, 0, 1, 0, { Id = "Olympus_Iris" })
prop("GoldTemple", -78, 44, 0, 1, 0, { Width = 36, Depth = 24, Ruined = true }) -- the Temple of the Twelve
prop("FireBowl", -18, 122, 0, 0.9)
prop("FireBowl", 18, 122, 0, 0.9)
-- Lion Terrace (25-27): a lion-guarded stair of broken statues
prop("GodStatue", 70, -2, 0, 1.1, 0, { God = "Poseidon", Broken = true })
prop("Column", 30, 8, 0, 0.9, 0, { Fallen = true })
prop("Column", 80, 50, 0, 0.9, 0, { Broken = true })
prop("rubble_0", 44, 62, 30)
for _, p in { { -100, 60 }, { -110, 100 }, { -60, 5 }, { 60, -10 } } do
	prop("Cypress", p[1], p[2], 0, 1)
end

----------------------------------------------------------------------------------------------------
-- The Broken Colonnade (west, 24-26): a toppled stoa, a ruined temple, Hera's fallen statue
----------------------------------------------------------------------------------------------------

prop("Temple", -330, -140, 0, 1, 0, { Width = 40, Depth = 24 })
for i = 0, 6 do
	local x = -440 + i * 14
	prop("Column", x, -40 - i * 4, 0, 1, 0, { Broken = i % 3 == 1, Fallen = i == 4 })
end
prop("GodStatue", -430, -150, 40, 1.8, 0, { God = "Zeus", Broken = true })
prop("FireBowl", -350, -80, 0, 0.9)
prop("FireBowl", -390, -105, 0, 0.9)
prop("Column", -390, -20, 0, 0.9, 0, { Fallen = true })
prop("rubble_1", -360, -110, 0)
for _, p in { { -450, -100 }, { -408, -5 }, { -330, -60 } } do
	prop("OliveTree", p[1], p[2], rng:NextNumber(0, 360), 0.9)
end

----------------------------------------------------------------------------------------------------
-- The Harpy Eyrie (north-west, 26-28): crags and nests full of stolen shiny things
----------------------------------------------------------------------------------------------------

ball("Rock", -150, FLOOR + 6, -300, 20)
ball("Slate", -130, FLOOR + 2, -318, 16)
ball("Rock", -80, FLOOR + 4, -338, 15)
ball("Sandstone", -170, FLOOR - 2, -262, 12)
for _, p in { { -126, -262 }, { -94, -244 }, { -112, -232 }, { -140, -238 }, { -70, -280 } } do
	prop("Nest", p[1], p[2], rng:NextNumber(0, 360), rng:NextNumber(0.9, 1.3))
end
prop("FireBowl", -110, -210, 0, 0.8)
prop("Column", -60, -260, 0, 1, 0, { Broken = true })

----------------------------------------------------------------------------------------------------
-- The Garden of the Hesperides (south-east, 27-29): golden-apple trees round Apollo's statue
----------------------------------------------------------------------------------------------------

prop("GodStatue", 250, 168, 0, 1.8, 0, { God = "Apollo" })
for i = 0, 7 do
	local a = math.rad(i * 45 + 10)
	local r = 44 + (i % 2) * 10
	prop("OliveTree", 255 + math.cos(a) * r, 240 + math.sin(a) * r * 0.8, rng:NextNumber(0, 360), 1.15, 0, { Golden = true })
end
prop("OliveTree", 330, 172, 0, 1.3, 0, { Golden = true })
prop("FireBowl", 232, 210, 0, 0.9)
prop("FireBowl", 278, 210, 0, 0.9)
prop("fountain_0", 255, 240, 0, 1)
for _, p in { { 180, 300 }, { 330, 240 }, { 200, 180 } } do
	prop("Cypress", p[1], p[2], 0, 1)
end

----------------------------------------------------------------------------------------------------
-- The Forge of Hephaestus (east, 29-31): the god's anvil and lava hearth, the waypoint
----------------------------------------------------------------------------------------------------

prop("Waypoint", FORGE_WP.X, FORGE_WP.Z, 0, 1, 0, { Id = "Olympus_Forge" })
prop("Forge", 392, -104, -30, 1.4)
prop("Forge", 352, -30, 160, 0.8)
prop("FireBowl", 330, -70, 0, 1)
prop("FireBowl", 396, -60, 0, 1)
ball("Basalt", 440, FLOOR + 4, -126, 18)
ball("Basalt", 418, FLOOR + 2, -140, 13)
prop("Column", 316, -96, 0, 1, 0, { Broken = true })

----------------------------------------------------------------------------------------------------
-- The Stormwall (north-east, 30-32): Zeus's lightning rods, still crackling
----------------------------------------------------------------------------------------------------

for i = 0, 5 do
	local a = math.rad(i * 60)
	prop("StormPylon", 352 + math.cos(a) * 34, -282 + math.sin(a) * 26, 0, 1)
end
ball("Slate", 420, FLOOR + 6, -318, 18)
ball("Rock", 300, FLOOR + 4, -318, 16)
prop("Column", 330, -250, 0, 1, 0, { Fallen = true })

----------------------------------------------------------------------------------------------------
-- The Bronze Throne (boss): a ring of gilded columns round the dais, Zeus's colossus behind it
----------------------------------------------------------------------------------------------------

for _, angle in { 200, 235, 270, 305, 340, 165, 15 } do
	local r = math.rad(angle)
	prop("Column", BOSS.X + math.cos(r) * 48, BOSS.Z + math.sin(r) * 48, 0, 1, 0, { Broken = angle == 165 or angle == 15, Height = 15 })
end
prop("GodStatue", BOSS.X, BOSS.Z - 62, 0, 3, 0, { God = "Zeus" })
prop("FireBowl", BOSS.X - 24, BOSS.Z + 34, 0, 1.2)
prop("FireBowl", BOSS.X + 24, BOSS.Z + 34, 0, 1.2)

----------------------------------------------------------------------------------------------------
-- Clouds: a gold-lit sea far below, banks drifting in the chasms and on the horizon
----------------------------------------------------------------------------------------------------

prop("CloudSea", 0, 0, 0, 1, -150, { Size = 2600 })
for _ = 1, 150 do
	local x, z = rng:NextNumber(-900, 900), rng:NextNumber(-800, 800)
	if not onIsland(x, z, -30) and not onBridge(x, z, 30) then
		local inside = math.abs(x) < 540 and math.abs(z) < 430
		local y = if inside then rng:NextNumber(-110, -45) else rng:NextNumber(-80, 10)
		prop("Cloud", x, z, rng:NextNumber(0, 360), rng:NextNumber(1.6, 3.6), y)
	end
end

----------------------------------------------------------------------------------------------------
-- Trees on the islands (west and north sides of their paths), kept off roads, camps and plazas
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ TOWN.X, TOWN.Z, 80 },
	{ WAYGATE.X, WAYGATE.Z, 26 },
	{ IRIS_WP.X, IRIS_WP.Z, 24 },
	{ FORGE_WP.X, FORGE_WP.Z, 24 },
	{ BOSS.X, BOSS.Z, 70 },
	{ -370, -92, 46 },
	{ 52, 28, 40 },
	{ -110, -255, 44 },
	{ 255, 235, 60 },
	{ 368, -76, 48 },
	{ 350, -282, 46 },
	{ -340, 178, 30 },
	{ -78, 44, 30 },
}
local function openGround(x: number, z: number, margin: number): boolean
	if not onIsland(x, z, WALK_MARGIN + margin + 4) then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 + margin then
			return false
		end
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
			if dx * dx + dz * dz < 81 then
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
		if openGround(x, z, margin) then
			prop(kind, x, z, rng:NextNumber(0, 360), rng:NextNumber(scaleMin, scaleMax), 0, options)
			placed += 1
		end
	end
end
grove("Cypress", 8, -460, -380, -200, 0, 8, 0.9, 1.15)
grove("OliveTree", 8, -460, -250, 150, 370, 8, 0.85, 1.1)
grove("Cypress", 6, -190, -40, -330, -220, 8, 0.9, 1.1)
grove("OliveTree", 8, -120, 100, 0, 160, 8, 0.85, 1.1)
grove("OliveTree", 6, 140, 360, 160, 340, 8, 0.85, 1.1)
grove("Cypress", 4, 280, 480, -150, 30, 8, 0.9, 1.1)
grove("Column", 10, -480, 480, -380, 380, 10, 0.8, 1, { Fallen = true })

----------------------------------------------------------------------------------------------------
-- Ground clutter on the islands: gold and white flowers, grass, marble chips (no collision)
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 26 }, { WAYGATE.X, WAYGATE.Z, 22 }, { -345, 250, 30 }, { IRIS_WP.X, IRIS_WP.Z, 20 }, { FORGE_WP.X, FORGE_WP.Z, 20 }, { BOSS.X, BOSS.Z, 48 } }
local function clutterClear(x: number, z: number): boolean
	if not onIsland(x, z, WALK_MARGIN + 2) or nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 then
			return false
		end
	end
	return true
end
local function scatterAt(kind: string, x: number, z: number, scale: number)
	if clutterClear(x, z) then
		table.insert(scatter, { kind, x, z, rng:NextNumber(0, 360), scale, 0 })
	end
end
for _ = 1, 2000 do
	local x, z = rng:NextNumber(-480, 480), rng:NextNumber(-380, 380)
	local roll = rng:NextNumber()
	if roll < 0.42 then
		scatterAt("Flowers", x, z, rng:NextNumber(0.9, 1.3))
	elseif roll < 0.74 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.9, 1.3))
	elseif roll < 0.94 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.2))
	else
		scatterAt("Shrub", x, z, rng:NextNumber(0.6, 1))
	end
end

----------------------------------------------------------------------------------------------------
-- The void: open sky between the islands, shut by invisible collision boxes (row by row, 8 studs deep; a cell is
-- open when its middle is on an island or its band crosses a bridge)
----------------------------------------------------------------------------------------------------

do
	local ROW, STEP = 8, 4
	local HALF_X, HALF_Z = 524, 414
	for z0 = -HALF_Z, HALF_Z - ROW, ROW do
		local zc = z0 + ROW / 2
		local runStart: number? = nil
		local function close(xEnd: number)
			if runStart then
				local length = xEnd - runStart
				if length > 0.5 then
					table.insert(collision, { (runStart + xEnd) / 2, FLOOR + 6, zc, length, 12, ROW, 0 })
				end
				runStart = nil
			end
		end
		local x = -HALF_X
		while x <= HALF_X do
			local open = onIsland(x, zc, WALK_MARGIN) or onBridge(x, zc, 0) or onBridge(x, z0, 0) or onBridge(x, z0 + ROW, 0)
			if open then
				close(x - STEP / 2)
			elseif not runStart then
				runStart = x - STEP / 2
			end
			x += STEP
		end
		close(HALF_X + STEP / 2)
	end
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
	Id = "Olympus",
	Name = "The Shattered Heights",
	Kind = "World",
	Portal = table.freeze({
		RequiredLevel = 35,
		Name = "Olympus",
		Title = "The Shattered Heights",
		Blurb = "The halls of the gods broke and drifted. Marble islands float over a sea of golden cloud, joined by bridges of light, and Talos still guards an empty throne.",
		Color = Color3.fromRGB(255, 196, 92),
		Arrival = "Olympus_Hearth",
	}),
	Level = table.freeze({ 35, 45 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Olympus",
	Kit = "Asphodel",
	Scatter = scatter,
	LightScale = 0.6, -- an open golden sky: the fire bowls only glint by day
	MaxLights = 64,
	-- warm marble, golden meadows, sun-gilded rock
	MaterialColors = table.freeze({
		Grass = Color3.fromRGB(104, 146, 78), -- alpine green (was a yellow-olive that clashed with the marble)
		LeafyGrass = Color3.fromRGB(88, 132, 68),
		Ground = Color3.fromRGB(176, 150, 110),
		Limestone = Color3.fromRGB(208, 202, 188), -- mid-value marble so lamps read as pools (was near white)
		Pavement = Color3.fromRGB(196, 190, 178),
		Salt = Color3.fromRGB(216, 210, 198),
		Sandstone = Color3.fromRGB(214, 180, 128),
		Rock = Color3.fromRGB(170, 150, 128),
		Slate = Color3.fromRGB(140, 124, 110),
		Basalt = Color3.fromRGB(84, 72, 66),
		CrackedLava = Color3.fromRGB(255, 120, 40),
		Snow = Color3.fromRGB(250, 246, 240),
	}),
	Greybox = table.freeze({ Material = "Marble", Color = Color3.fromRGB(236, 230, 216), Dark = Color3.fromRGB(196, 170, 120), Floor = Color3.fromRGB(226, 218, 200) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(236, 230, 218), Color3.fromRGB(206, 196, 180), Color3.fromRGB(222, 200, 160) }),
		Shrub = Color3.fromRGB(120, 98, 70),
		ShrubLeaf = Color3.fromRGB(126, 148, 92),
		Tuft = Color3.fromRGB(150, 172, 84),
		TuftDry = Color3.fromRGB(212, 190, 120),
		Stem = Color3.fromRGB(120, 150, 80),
		Petal = Color3.fromRGB(255, 214, 90),
	}),
	ClearSize = Vector3.new(2700, 320, 2500),
	ClearBelow = 200, -- the islands' roots hang far under the floor
	StartWaypoint = "Olympus_Hearth",
	Waypoints = table.freeze({
		table.freeze({ Id = "Olympus_Hearth", Name = "Hestia's Hearth", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Olympus_Iris", Name = "Terrace of Iris", Position = IRIS_WP }),
		table.freeze({ Id = "Olympus_Forge", Name = "Forge of Hephaestus", Position = FORGE_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "HestiasHearth", Name = "Hestia's Hearth", Center = TOWN, Radius = 125 }),
	}),
	Town = table.freeze({
		Id = "HestiasHearth",
		Name = "Hestia's Hearth",
		Center = TOWN,
		Waypoint = "Olympus_Hearth",
		Stash = v(-296, 222),
		Vendors = table.freeze({}),
	}),
	-- Regions (ONLINE.md wave 4 contract): named areas with their level bands; every camp names its region
	Regions = freezeList({
		{ Id = "HestiasHearth", Name = "Hestia's Hearth", Center = TOWN, Radius = 150, Levels = table.freeze({ 35, 35 }) },
		{ Id = "BrokenColonnade", Name = "The Broken Colonnade", Center = v(-370, -90), Radius = 125, Levels = table.freeze({ 35, 38 }), Theme = "Automatons" },
		{ Id = "IrisTerrace", Name = "Terrace of Iris", Center = v(0, 60), Radius = 115, Levels = table.freeze({ 36, 39 }), Theme = "Nemean Lions" },
		{ Id = "HarpyEyrie", Name = "The Harpy Eyrie", Center = v(-100, -268), Radius = 105, Levels = table.freeze({ 38, 40 }), Theme = "Harpies" },
		{ Id = "Hesperides", Name = "Garden of the Hesperides", Center = v(265, 230), Radius = 125, Levels = table.freeze({ 39, 41 }), Theme = "Lions and Harpies" },
		{ Id = "HephaestusForge", Name = "Forge of Hephaestus", Center = v(365, -60), Radius = 115, Levels = table.freeze({ 41, 44 }), Theme = "Sentinels" },
		{ Id = "Stormwall", Name = "The Stormwall", Center = v(360, -280), Radius = 100, Levels = table.freeze({ 43, 45 }), Theme = "Storm Keres" },
		{ Id = "BronzeThrone", Name = "The Bronze Throne", Center = BOSS, Radius = 80, Levels = table.freeze({ 45, 45 }), Theme = "Talos" },
	}),
	Camps = freezeList({
		{
			Id = "BrokenColonnade",
			Name = "The Broken Colonnade",
			Region = "BrokenColonnade",
			Center = v(-370, -92),
			Radius = 50,
			Level = table.freeze({ 35, 38 }),
			Mobs = table.freeze({ { "bronze_hoplite", 3 }, { "harpy", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-386, -76), v(-350, -112) }),
			EliteChance = 0.06,
			Respawn = 60,
		},
		{
			Id = "LionTerrace",
			Name = "Lion Terrace",
			Region = "IrisTerrace",
			Center = v(52, 28),
			Radius = 40,
			Level = table.freeze({ 36, 39 }),
			Mobs = table.freeze({ { "nemean_cub", 3 }, { "bronze_hoplite", 1 } }),
			Count = 6,
			Packs = 2,
			Spots = table.freeze({ v(40, 30), v(66, 20) }),
			EliteChance = 0.07,
			Respawn = 60,
		},
		{
			Id = "HarpyEyrie",
			Name = "The Harpy Eyrie",
			Region = "HarpyEyrie",
			Center = v(-110, -255),
			Radius = 46,
			Level = table.freeze({ 38, 40 }),
			Mobs = table.freeze({ { "harpy", 3 }, { "bronze_hoplite", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-120, -250), v(-90, -268) }),
			EliteChance = 0.08,
			Respawn = 60,
		},
		{
			Id = "Hesperides",
			Name = "Garden of the Hesperides",
			Region = "Hesperides",
			Center = v(255, 235),
			Radius = 56,
			Level = table.freeze({ 39, 41 }),
			Mobs = table.freeze({ { "nemean_cub", 2 }, { "harpy", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(236, 226), v(276, 230), v(256, 262) }),
			EliteChance = 0.09,
			Respawn = 65,
		},
		{
			Id = "HephaestusForge",
			Name = "Forge of Hephaestus",
			Region = "HephaestusForge",
			Center = v(368, -76),
			Radius = 48,
			Level = table.freeze({ 41, 44 }),
			Mobs = table.freeze({ { "marble_sentinel", 2 }, { "bronze_hoplite", 2 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(350, -66), v(384, -80) }),
			EliteChance = 0.12,
			Respawn = 70,
		},
		{
			Id = "Stormwall",
			Name = "The Stormwall",
			Region = "Stormwall",
			Center = v(350, -282),
			Radius = 46,
			Level = table.freeze({ 43, 45 }),
			Mobs = table.freeze({ { "storm_ker", 3 }, { "marble_sentinel", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(334, -276), v(366, -276), v(352, -298) }),
			EliteChance = 0.18,
			Respawn = 75,
		},
	}),
	Boss = table.freeze({
		Id = "Talos",
		Name = "Talos",
		MobId = "talos",
		Level = 45,
		Respawn = 600,
		Center = BOSS,
		Radius = 52,
		Spawn = v(BOSS.X, BOSS.Z - 14),
		Facing = Vector3.new(0, 0, 1),
	}),
	Exits = table.freeze({}),
	Entries = table.freeze({}),
	Roads = table.freeze(roads),
	Rivers = table.freeze({}),
	Terrain = table.freeze(terrain),
	Props = table.freeze(props),
	Collision = table.freeze(collision),
})
