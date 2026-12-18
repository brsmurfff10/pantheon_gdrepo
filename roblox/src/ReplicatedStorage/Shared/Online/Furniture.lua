--!strict
-- Pantheon Online housing furniture (roblox/ONLINE.md "Guilds and housing"): the catalog, the room grid and the
-- procedural (Part-built, no assets) furniture models. Shared: HousingService builds the placed pieces with it and
-- HousingUi builds the same model as the build-mode ghost and checks placement with the same rules.
--
-- Grid: a house floor is Grid x Grid cells (15 x 15) of Cell studs (4): 60 x 60 studs, the room's local origin at the
-- floor's centre (top surface). A piece covers W x D cells from its anchor cell (X, Z) (1-based; X grows +X, Z grows
-- +Z: the camera side, where the door is); R (0-3) turns it in 90 degree steps (odd R swaps W and D). Rugs lie on
-- the floor layer: they may sit under other pieces but not on another rug. The door lane (DoorCells) stays clear.
--
--   Furniture.Catalog[id] = { Id, Name, Category, Price, W, D, Order, Blurb }
--   Furniture.Ids                                 ids in catalog order
--   Furniture.Categories                          { category } in display order
--   Furniture.Footprint(id, r) -> (w, d)
--   Furniture.LocalCFrame(id, x, z, r) -> CFrame  the piece's pivot in room-local space
--   Furniture.Fits(layout, id, x, z, r, skip?) -> (boolean, reason?)   layout = { Entry }; skip = an index to ignore
--   Furniture.Build(id, trophy?) -> Model         pivot at the footprint centre on the floor; trophy = a boss id for
--                                                 the trophy pedestal (its plaque and gem)
--   Furniture.Encode(entry) -> string, Furniture.Decode(string) -> Entry?   compact saved form "id|x|z|r|trophy"
--   Furniture.MaxPlaced                           pieces per house
--   Entry = { F = id, X, Z, R, T = bossId? }

local Furniture = {}

Furniture.Grid = 15
Furniture.Cell = 4
Furniture.Half = Furniture.Grid * Furniture.Cell / 2
Furniture.MaxPlaced = 60
Furniture.MaxOwned = 99 -- of one piece

export type Entry = { F: string, X: number, Z: number, R: number, T: string? }

-- Catalog -----------------------------------------------------------------------------------------------------

Furniture.Categories = table.freeze({ "Tables", "Seating", "Rugs", "Banners", "Lighting", "Plants", "Decor", "Trophies" })

local catalog: { [string]: any } = {}
local ids: { string } = {}
local function add(id: string, name: string, category: string, price: number, w: number, d: number, blurb: string)
	table.insert(ids, id)
	catalog[id] = table.freeze({ Id = id, Name = name, Category = category, Price = price, W = w, D = d, Order = #ids, Blurb = blurb })
end

add("table_long", "Feasting Table", "Tables", 400, 2, 1, "Long cedar boards on carved legs.")
add("table_round", "Round Table", "Tables", 250, 1, 1, "A small table for dice and wine.")
add("table_altar", "Offering Altar", "Tables", 900, 2, 1, "Sandstone, gilded at the edges.")
add("bench", "Cedar Bench", "Seating", 180, 2, 1, "Seats two, comfortably three.")
add("stool", "Stool", "Seating", 80, 1, 1, "Three legs and a cushion.")
add("throne", "Gilded Throne", "Seating", 2500, 1, 1, "For heroes who have earned it.")
add("rug_crimson", "Crimson Rug", "Rugs", 300, 3, 2, "Woven in the Helios' Rest bazaar.")
add("rug_lapis", "Lapis Rug", "Rugs", 450, 3, 3, "Deep blue, bordered in gold thread.")
add("rug_sand", "Reed Mat", "Rugs", 120, 2, 2, "Plain, cool underfoot.")
add("banner_gold", "Banner of the Sun", "Banners", 350, 1, 1, "Gold on crimson: Helios' colours.")
add("banner_lapis", "Banner of the Nile", "Banners", 350, 1, 1, "Lapis and silver.")
add("banner_ember", "Banner of Embers", "Banners", 600, 1, 1, "Its hem glows like coals.")
add("brazier", "Bronze Brazier", "Lighting", 500, 1, 1, "A living flame.")
add("lamp", "Oil Lamp Stand", "Lighting", 220, 1, 1, "A warm, steady glow.")
add("palm", "Potted Palm", "Plants", 260, 1, 1, "A little oasis indoors.")
add("planter", "Lotus Planter", "Plants", 380, 2, 1, "Blue lotus on still water.")
add("urn", "Painted Urn", "Decor", 150, 1, 1, "Holds grain, or secrets.")
add("bookshelf", "Scroll Shelf", "Decor", 650, 2, 1, "Papyri from three dynasties.")
add("weapon_rack", "Weapon Rack", "Decor", 550, 2, 1, "Spears, khopesh and a bent sword.")
add("chest", "Treasure Chest", "Decor", 400, 1, 1, "Banded in bronze.")
add("statue", "Sphinx Statuette", "Decor", 1200, 1, 1, "It watches the door.")
add("trophy_pedestal", "Trophy Pedestal", "Trophies", 750, 1, 1, "Displays a trophy of a boss you have slain.")

Furniture.Catalog = table.freeze(catalog)
Furniture.Ids = table.freeze(ids)

-- The door lane: kept clear (front centre, +Z side).
local DOOR_CELLS: { [number]: boolean } = {}
for x = 7, 9 do
	for z = 14, 15 do
		DOOR_CELLS[x * 100 + z] = true
	end
end
Furniture.DoorCells = table.freeze(DOOR_CELLS)

-- Grid ----------------------------------------------------------------------------------------------------------

function Furniture.Footprint(id: string, r: number): (number, number)
	local def = catalog[id]
	if not def then
		return 1, 1
	end
	if r % 2 == 1 then
		return def.D, def.W
	end
	return def.W, def.D
end

function Furniture.LocalCFrame(id: string, x: number, z: number, r: number): CFrame
	local w, d = Furniture.Footprint(id, r)
	local cell, half = Furniture.Cell, Furniture.Half
	local cx = (x - 1 + w / 2) * cell - half
	local cz = (z - 1 + d / 2) * cell - half
	return CFrame.new(cx, 0, cz) * CFrame.Angles(0, math.rad(-90 * r), 0)
end

local function isRug(id: string): boolean
	local def = catalog[id]
	return def ~= nil and def.Category == "Rugs"
end

function Furniture.Fits(layout: { Entry }, id: string, x: number, z: number, r: number, skip: number?): (boolean, string?)
	if not catalog[id] then
		return false, "Unknown piece"
	end
	if typeof(x) ~= "number" or typeof(z) ~= "number" or x % 1 ~= 0 or z % 1 ~= 0 or r % 1 ~= 0 or r < 0 or r > 3 then
		return false, "Bad spot"
	end
	local w, d = Furniture.Footprint(id, r)
	if x < 1 or z < 1 or x + w - 1 > Furniture.Grid or z + d - 1 > Furniture.Grid then
		return false, "Outside the room"
	end
	local rug = isRug(id)
	local taken: { [number]: boolean } = {}
	for index, entry in layout do
		if index ~= skip and catalog[entry.F] and isRug(entry.F) == rug then
			local ew, ed = Furniture.Footprint(entry.F, entry.R)
			for ex = entry.X, entry.X + ew - 1 do
				for ez = entry.Z, entry.Z + ed - 1 do
					taken[ex * 100 + ez] = true
				end
			end
		end
	end
	for cx = x, x + w - 1 do
		for cz = z, z + d - 1 do
			if taken[cx * 100 + cz] then
				return false, "Something is already there"
			end
			if not rug and DOOR_CELLS[cx * 100 + cz] then
				return false, "Keep the doorway clear"
			end
		end
	end
	return true, nil
end

function Furniture.Encode(entry: Entry): string
	return string.format("%s|%d|%d|%d|%s", entry.F, entry.X, entry.Z, entry.R, entry.T or "")
end

function Furniture.Decode(text: any): Entry?
	if typeof(text) ~= "string" or #text > 96 then
		return nil
	end
	local f, x, z, r, t = string.match(text, "^([%w_]+)|(%d+)|(%d+)|(%d)|([%w_]*)$")
	if not f or not catalog[f] then
		return nil
	end
	local entry: Entry = { F = f, X = tonumber(x) :: number, Z = tonumber(z) :: number, R = tonumber(r) :: number, T = if t ~= "" then t else nil }
	return entry
end

-- Models --------------------------------------------------------------------------------------------------------

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local WOOD = rgb(120, 82, 50)
local WOOD_DARK = rgb(84, 56, 34)
local SANDSTONE = rgb(196, 160, 110)
local GOLD = rgb(214, 162, 52)
local BRONZE = rgb(140, 96, 48)
local CRIMSON = rgb(150, 40, 36)
local LAPIS = rgb(38, 72, 168)
local LEAF = rgb(70, 140, 60)
local CLOTH = rgb(226, 214, 186)

type Builder = (model: Model, part: (size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?) -> BasePart, trophy: string?) -> ()

local builders: { [string]: Builder } = {}

local function legs(part: any, w: number, d: number, h: number, color: Color3)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			part(Vector3.new(0.4, h, 0.4), CFrame.new(sx * (w / 2 - 0.4), h / 2, sz * (d / 2 - 0.4)), color, Enum.Material.Wood)
		end
	end
end

builders.table_long = function(_, part)
	legs(part, 7, 3, 2.6, WOOD_DARK)
	part(Vector3.new(7.4, 0.35, 3.2), CFrame.new(0, 2.78, 0), WOOD, Enum.Material.Wood)
	part(Vector3.new(1.2, 0.5, 0.8), CFrame.new(-1.6, 3.2, 0), GOLD, Enum.Material.Metal) -- a platter
	part(Vector3.new(0.5, 0.9, 0.5), CFrame.new(1.8, 3.4, 0.4), BRONZE, Enum.Material.Metal, Enum.PartType.Cylinder)
end

builders.table_round = function(_, part)
	part(Vector3.new(0.6, 2.4, 0.6), CFrame.new(0, 1.2, 0), WOOD_DARK, Enum.Material.Wood)
	part(Vector3.new(0.3, 3.2, 3.2), CFrame.new(0, 2.55, 0) * CFrame.Angles(0, 0, math.rad(90)), WOOD, Enum.Material.Wood, Enum.PartType.Cylinder)
	part(Vector3.new(1.6, 0.2, 1.6), CFrame.new(0, 0.1, 0), WOOD_DARK, Enum.Material.Wood)
end

builders.table_altar = function(_, part)
	part(Vector3.new(7, 2.6, 2.8), CFrame.new(0, 1.3, 0), SANDSTONE, Enum.Material.Sandstone)
	part(Vector3.new(7.4, 0.3, 3.2), CFrame.new(0, 2.75, 0), GOLD, Enum.Material.Metal)
	part(Vector3.new(0.7, 1.2, 0.7), CFrame.new(-2.4, 3.5, 0), BRONZE, Enum.Material.Metal)
	part(Vector3.new(0.7, 1.2, 0.7), CFrame.new(2.4, 3.5, 0), BRONZE, Enum.Material.Metal)
	local ember = part(Vector3.new(0.5, 0.5, 0.5), CFrame.new(0, 3.2, 0), rgb(255, 150, 60), Enum.Material.Neon, Enum.PartType.Ball)
	local light = Instance.new("PointLight")
	light.Color = rgb(255, 160, 80)
	light.Range = 10
	light.Brightness = 0.8
	light.Parent = ember
end

builders.bench = function(_, part)
	legs(part, 6.6, 1.6, 1.4, WOOD_DARK)
	part(Vector3.new(7, 0.35, 1.8), CFrame.new(0, 1.55, 0), WOOD, Enum.Material.Wood)
	part(Vector3.new(6.4, 0.25, 1.4), CFrame.new(0, 1.85, 0), CRIMSON, Enum.Material.Fabric)
end

builders.stool = function(_, part)
	part(Vector3.new(0.4, 1.4, 0.4), CFrame.new(0, 0.7, 0), WOOD_DARK, Enum.Material.Wood)
	part(Vector3.new(0.4, 1.8, 1.8), CFrame.new(0, 1.55, 0) * CFrame.Angles(0, 0, math.rad(90)), WOOD, Enum.Material.Wood, Enum.PartType.Cylinder)
	part(Vector3.new(0.3, 1.5, 1.5), CFrame.new(0, 1.85, 0) * CFrame.Angles(0, 0, math.rad(90)), CRIMSON, Enum.Material.Fabric, Enum.PartType.Cylinder)
end

builders.throne = function(_, part)
	part(Vector3.new(3.2, 1.8, 3), CFrame.new(0, 0.9, 0.2), GOLD, Enum.Material.Metal)
	part(Vector3.new(2.6, 0.4, 2.4), CFrame.new(0, 1.95, 0.3), CRIMSON, Enum.Material.Fabric)
	part(Vector3.new(3.2, 5, 0.5), CFrame.new(0, 2.5, -1.3), GOLD, Enum.Material.Metal)
	part(Vector3.new(0.9, 0.9, 0.9), CFrame.new(0, 5.4, -1.3), rgb(255, 200, 80), Enum.Material.Neon, Enum.PartType.Ball)
	part(Vector3.new(0.5, 1.2, 2.6), CFrame.new(-1.4, 2.4, 0.2), GOLD, Enum.Material.Metal)
	part(Vector3.new(0.5, 1.2, 2.6), CFrame.new(1.4, 2.4, 0.2), GOLD, Enum.Material.Metal)
end

local function rug(w: number, d: number, body: Color3, border: Color3): Builder
	return function(_, part)
		part(Vector3.new(w, 0.08, d), CFrame.new(0, 0.04, 0), border, Enum.Material.Fabric)
		part(Vector3.new(w - 0.8, 0.1, d - 0.8), CFrame.new(0, 0.06, 0), body, Enum.Material.Fabric)
		part(Vector3.new(w * 0.35, 0.12, d * 0.35), CFrame.new(0, 0.07, 0), border, Enum.Material.Fabric)
	end
end
builders.rug_crimson = rug(11.4, 7.4, CRIMSON, GOLD)
builders.rug_lapis = rug(11.4, 11.4, LAPIS, GOLD)
builders.rug_sand = rug(7.4, 7.4, rgb(200, 176, 120), rgb(150, 120, 74))

local function banner(cloth: Color3, trim: Color3, glow: boolean): Builder
	return function(_, part)
		part(Vector3.new(0.4, 8, 0.4), CFrame.new(0, 4, -1.2), BRONZE, Enum.Material.Metal)
		part(Vector3.new(2.6, 0.3, 0.3), CFrame.new(0, 7.6, -1.05), BRONZE, Enum.Material.Metal)
		part(Vector3.new(2.2, 4.4, 0.15), CFrame.new(0, 5.2, -0.95), cloth, Enum.Material.Fabric)
		part(Vector3.new(1, 1, 0.18), CFrame.new(0, 5.6, -0.9) * CFrame.Angles(0, 0, math.rad(45)), trim, if glow then Enum.Material.Neon else Enum.Material.Metal)
		part(Vector3.new(2.2, 0.35, 0.18), CFrame.new(0, 3.1, -0.9), trim, if glow then Enum.Material.Neon else Enum.Material.Fabric)
		part(Vector3.new(1.4, 0.3, 1.4), CFrame.new(0, 0.15, -1.2), BRONZE, Enum.Material.Metal)
	end
end
builders.banner_gold = banner(CRIMSON, GOLD, false)
builders.banner_lapis = banner(LAPIS, rgb(200, 210, 230), false)
builders.banner_ember = banner(rgb(60, 24, 20), rgb(255, 120, 40), true)

builders.brazier = function(_, part)
	part(Vector3.new(0.5, 2.6, 0.5), CFrame.new(0, 1.3, 0), BRONZE, Enum.Material.Metal)
	part(Vector3.new(1.2, 0.3, 1.8), CFrame.new(0, 0.15, 0), BRONZE, Enum.Material.Metal)
	local bowl = part(Vector3.new(0.9, 2.4, 2.4), CFrame.new(0, 2.9, 0) * CFrame.Angles(0, 0, math.rad(90)), BRONZE, Enum.Material.Metal, Enum.PartType.Cylinder)
	local coals = part(Vector3.new(1.6, 0.4, 1.6), CFrame.new(0, 3.3, 0), rgb(255, 120, 40), Enum.Material.Neon)
	local fire = Instance.new("Fire")
	fire.Size = 3
	fire.Heat = 6
	fire.Color = rgb(255, 140, 50)
	fire.SecondaryColor = rgb(255, 60, 20)
	fire.Parent = coals
	local light = Instance.new("PointLight")
	light.Color = rgb(255, 150, 70)
	light.Range = 16
	light.Brightness = 1.4
	light.Shadows = false
	light.Parent = bowl
end

builders.lamp = function(_, part)
	part(Vector3.new(0.3, 4.4, 0.3), CFrame.new(0, 2.2, 0), BRONZE, Enum.Material.Metal)
	part(Vector3.new(1.2, 0.2, 1.2), CFrame.new(0, 0.1, 0), BRONZE, Enum.Material.Metal)
	local flame = part(Vector3.new(0.5, 0.5, 0.5), CFrame.new(0, 4.7, 0), rgb(255, 210, 120), Enum.Material.Neon, Enum.PartType.Ball)
	local light = Instance.new("PointLight")
	light.Color = rgb(255, 200, 120)
	light.Range = 12
	light.Brightness = 1
	light.Shadows = false
	light.Parent = flame
end

builders.palm = function(_, part)
	part(Vector3.new(1.4, 1.2, 1.4), CFrame.new(0, 0.6, 0), rgb(170, 96, 60), Enum.Material.Slate)
	part(Vector3.new(0.4, 3.6, 0.4), CFrame.new(0, 2.8, 0) * CFrame.Angles(0, 0, math.rad(5)), rgb(120, 86, 52), Enum.Material.Wood)
	for i = 0, 4 do
		local yaw = math.rad(i * 72)
		part(Vector3.new(0.2, 0.25, 2.4), CFrame.new(0, 4.6, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0, 1.1) * CFrame.Angles(math.rad(-25), 0, 0), LEAF, Enum.Material.Grass)
	end
end

builders.planter = function(_, part)
	part(Vector3.new(7, 1.4, 3), CFrame.new(0, 0.7, 0), SANDSTONE, Enum.Material.Sandstone)
	part(Vector3.new(6.4, 0.2, 2.4), CFrame.new(0, 1.35, 0), rgb(60, 120, 150), Enum.Material.Glass)
	for _, x in { -2.2, 0, 2.2 } do
		part(Vector3.new(0.9, 0.25, 0.9), CFrame.new(x, 1.5, 0.2), rgb(120, 150, 230), Enum.Material.SmoothPlastic, Enum.PartType.Ball)
		part(Vector3.new(1.4, 0.1, 1.4), CFrame.new(x + 0.6, 1.45, -0.4), LEAF, Enum.Material.Grass, Enum.PartType.Cylinder)
	end
end

builders.urn = function(_, part)
	part(Vector3.new(1.8, 1.8, 1.8), CFrame.new(0, 1.1, 0), rgb(176, 100, 60), Enum.Material.Slate, Enum.PartType.Ball)
	part(Vector3.new(0.6, 1, 1), CFrame.new(0, 2.2, 0) * CFrame.Angles(0, 0, math.rad(90)), rgb(176, 100, 60), Enum.Material.Slate, Enum.PartType.Cylinder)
	part(Vector3.new(1.9, 0.25, 1.9), CFrame.new(0, 1.2, 0), LAPIS, Enum.Material.SmoothPlastic)
end

builders.bookshelf = function(_, part)
	part(Vector3.new(7, 6, 1.4), CFrame.new(0, 3, -1), WOOD_DARK, Enum.Material.Wood)
	for row = 0, 2 do
		part(Vector3.new(6.6, 0.2, 1.2), CFrame.new(0, 1 + row * 1.8, -0.9), WOOD, Enum.Material.Wood)
		for i = 0, 5 do
			local tint = if (i + row) % 3 == 0 then CLOTH elseif (i + row) % 3 == 1 then rgb(220, 200, 150) else rgb(190, 160, 110)
			part(Vector3.new(0.4, 1.2, 0.4), CFrame.new(-2.6 + i * 1.05, 1.75 + row * 1.8, -0.7) * CFrame.Angles(math.rad(90), 0, 0), tint, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		end
	end
end

builders.weapon_rack = function(_, part)
	part(Vector3.new(7, 0.4, 1.2), CFrame.new(0, 0.2, -1), WOOD_DARK, Enum.Material.Wood)
	part(Vector3.new(7, 0.4, 0.4), CFrame.new(0, 4.2, -1.2), WOOD_DARK, Enum.Material.Wood)
	part(Vector3.new(0.4, 4.4, 0.4), CFrame.new(-3.3, 2.2, -1.2), WOOD_DARK, Enum.Material.Wood)
	part(Vector3.new(0.4, 4.4, 0.4), CFrame.new(3.3, 2.2, -1.2), WOOD_DARK, Enum.Material.Wood)
	for i, x in { -2, -0.7, 0.6, 1.9 } do
		part(Vector3.new(0.2, 5, 0.2), CFrame.new(x, 2.6, -0.9) * CFrame.Angles(0, 0, math.rad(if i % 2 == 0 then 6 else -6)), rgb(170, 170, 180), Enum.Material.Metal)
		part(Vector3.new(0.5, 0.8, 0.15), CFrame.new(x, 5.2, -0.9), if i % 2 == 0 then GOLD else rgb(200, 200, 210), Enum.Material.Metal)
	end
end

builders.chest = function(_, part)
	part(Vector3.new(3, 1.8, 2), CFrame.new(0, 0.9, 0), WOOD, Enum.Material.Wood)
	part(Vector3.new(1, 3, 2), CFrame.new(0, 1.8, 0) * CFrame.Angles(0, 0, math.rad(90)), WOOD, Enum.Material.Wood, Enum.PartType.Cylinder)
	part(Vector3.new(0.3, 2.6, 2.1), CFrame.new(-1, 1.4, 0), BRONZE, Enum.Material.Metal)
	part(Vector3.new(0.3, 2.6, 2.1), CFrame.new(1, 1.4, 0), BRONZE, Enum.Material.Metal)
	part(Vector3.new(0.5, 0.6, 0.2), CFrame.new(0, 1.6, 1.05), GOLD, Enum.Material.Metal)
end

builders.statue = function(_, part)
	part(Vector3.new(3, 1, 3), CFrame.new(0, 0.5, 0), SANDSTONE, Enum.Material.Sandstone)
	part(Vector3.new(1.6, 1.4, 2.6), CFrame.new(0, 1.7, -0.2), GOLD, Enum.Material.Metal)
	part(Vector3.new(1.2, 1.6, 1.1), CFrame.new(0, 2.9, 0.7), GOLD, Enum.Material.Metal)
	part(Vector3.new(1.6, 1.2, 0.4), CFrame.new(0, 3.1, 0.5), LAPIS, Enum.Material.SmoothPlastic)
end

-- Trophy look per boss kind (Shared/Online/BossRoster), and a hue from the id so trophies differ.
local function trophyColor(trophy: string?): (Color3, string)
	if not trophy then
		return rgb(120, 120, 130), "Empty pedestal"
	end
	local name, kind = trophy, "WorldBoss"
	local ok, BossRoster = pcall(function()
		return require(script.Parent:WaitForChild("BossRoster", 2) :: ModuleScript) :: any
	end)
	if ok and type(BossRoster) == "table" and BossRoster.Bosses and BossRoster.Bosses[trophy] then
		local e = BossRoster.Bosses[trophy]
		name = e.Name or trophy
		kind = e.Kind or kind
	else
		name = Furniture.TrophyName(trophy)
	end
	local hash = 0
	for i = 1, #trophy do
		hash = (hash * 17 + string.byte(trophy, i)) % 360
	end
	local base = if kind == "Raid" then Color3.fromHSV(0.78, 0.7, 1) elseif kind == "ZoneBoss" then Color3.fromHSV(0.02, 0.75, 1) else Color3.fromHSV(0.12, 0.7, 1)
	return base:Lerp(Color3.fromHSV(hash / 360, 0.6, 1), 0.25), name
end

-- A display name for a trophy id that isn't a BossRoster boss (zone bosses: their mob id).
function Furniture.TrophyName(trophy: string): string
	local s = string.gsub(string.gsub(trophy, "^boss_", ""), "_", " ")
	return (string.gsub(s, "(%a)([%w']*)", function(a, b)
		return string.upper(a) .. b
	end))
end

builders.trophy_pedestal = function(model, part, trophy)
	part(Vector3.new(2.6, 0.5, 2.6), CFrame.new(0, 0.25, 0), SANDSTONE, Enum.Material.Sandstone)
	local column = part(Vector3.new(1.8, 2.6, 1.8), CFrame.new(0, 1.8, 0), SANDSTONE, Enum.Material.Sandstone)
	part(Vector3.new(2.4, 0.3, 2.4), CFrame.new(0, 3.25, 0), GOLD, Enum.Material.Metal)
	local color, name = trophyColor(trophy)
	if trophy then
		local gem = part(Vector3.new(1.3, 1.3, 1.3), CFrame.new(0, 4.4, 0) * CFrame.Angles(math.rad(45), math.rad(45), 0), color, Enum.Material.Neon)
		gem.Name = "Gem"
		local light = Instance.new("PointLight")
		light.Color = color
		light.Range = 8
		light.Brightness = 1.2
		light.Shadows = false
		light.Parent = gem
		model:SetAttribute("Trophy", trophy)
	end
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0
	gui.Parent = column
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 0.5)
	label.Position = UDim2.fromScale(0, 0.25)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = if trophy then color else rgb(90, 70, 50)
	label.Text = if trophy then "★ " .. name else name
	label.Parent = gui
end

function Furniture.Build(id: string, trophy: string?): Model
	local model = Instance.new("Model")
	model.Name = id
	local base = Instance.new("Part")
	base.Name = "Base"
	local def = catalog[id]
	local w, d = if def then def.W else 1, if def then def.D else 1
	base.Size = Vector3.new(w * Furniture.Cell - 0.2, 0.1, d * Furniture.Cell - 0.2)
	base.CFrame = CFrame.new(0, 0.05, 0)
	base.Anchored = true
	base.CanCollide = false
	base.CanQuery = true
	base.CanTouch = false
	base.Transparency = 1
	base.Parent = model
	model.PrimaryPart = base
	local function part(size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): BasePart
		local p = Instance.new("Part")
		p.Size = size
		p.CFrame = cf
		p.Color = color
		p.Material = material or Enum.Material.SmoothPlastic
		if shape then
			p.Shape = shape
		end
		p.Anchored = true
		p.CanCollide = size.Y > 1.2 and not isRug(id)
		p.CanTouch = false
		p.CastShadow = size.Y > 1
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = model
		return p
	end
	local builder = builders[id]
	if builder then
		builder(model, part, trophy)
	else
		part(Vector3.new(2, 2, 2), CFrame.new(0, 1, 0), rgb(200, 0, 200))
	end
	model:SetAttribute("Furniture", id)
	return model
end

return table.freeze(Furniture)
