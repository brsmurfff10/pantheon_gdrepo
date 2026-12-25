-- Pantheon Online prop kits (visual polish step 4, "props and set dressing"). Not a service (no Start): WorldService
-- installs these builders into its Procedural table and calls Dress after a zone is built. Everything is plain parts
-- (Block / Wedge / CornerWedge / Cylinder / Ball, sphere SpecialMeshes), anchored, no imported art, so the look is
-- reproducible from the Rojo tree alone.
--
-- Two jobs:
--   1. Themed builders. Each town used to get the same kit (Outskirts' gold-and-lapis chest, striped box stalls, box
--      tents, neon-sun banners). Stash / Tent / Banner / Vendor / Maple / Pine are replaced here by builders that
--      read the zone (THEMES, by zone id; the Sundered Fields by side: x < 0 Concord, else Pact) and draw that
--      culture's version. New props for each theme (jars, goods, braziers with real fire, sun shades, obelisks,
--      sakura, graves, mourners, asphodel beds, ferry posts, Ionic columns, anvils, chains, carved posts, wood piles,
--      fur racks, frescoes, cages, chain posts, iron spikes, pavilions) and the landmarks (FallenPharaoh, Pagoda,
--      GiantMourner, FrostGiant, CretanMaze, FallenAngel, TitanBones, ThroneRuin, BonePile).
--   2. Dressing (Shared data in ZoneDress, by zone): `Build` entries are placed while the zone is built (landmarks
--      and set pieces: they get collision, so later builders such as gathering nodes avoid them); `Town` entries
--      are placed DRESS_DELAY seconds after the zone is built, once NPCs, stations, quest objects, secrets, fishing
--      spots and gathering nodes stand, and every entry is skipped when its footprint would touch one of them, a
--      waypoint, an exit, a camp's pack spot, a boss arena, a collision box, a road, water or a cliff. Town entries
--      are cosmetic (no collision unless Solid = true) and go in Models tagged "DecorDetail": the client
--      (Controllers/Online/DecorDetail) hides them on the Low preset or a low Foliage density.
--
-- Entry format (as zone Props): { id, x, z, yaw?, scale?, y?, options? } in the zone's local frame; options.R is
-- the footprint radius the dress check keeps clear (default 4 * scale), options.Road = true allows a spot on a road,
-- options.Force = true skips the checks (used for hand-placed landmarks on known-clear ground).
--
-- Randomness: each prop seeds its own Random from its position (never the zone's shared Random), so a prop looks the
-- same on every server and adding one never reshuffles the rest.
--
-- API:
--   PropKit.Install(Procedural, api)   adds the builders. api = { Decor, AddLight, AddLocalBox, Marker, Barrier }
--   PropKit.Flame(parent, cf, size, color, secondary?) -> BasePart   a small fire: a soft core and flame particles
--   PropKit.Dress(ctx, list, deferred) -> (placed, skipped, parts)

local CollectionService = game:GetService("CollectionService")

local PropKit = {}

local DETAIL_TAG = "DecorDetail"
local FIRE_TEXTURE = "rbxasset://textures/particles/fire_main.dds"
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- a Cylinder part's axis is X: this stands it up

local api: any = nil

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

----------------------------------------------------------------------------------------------------
-- Themes
----------------------------------------------------------------------------------------------------

-- Per culture: wood, dark wood, stone (+ material), dark stone, metal, cloth (main, second, trim), fire colours,
-- the stone material.
local THEMES: { [string]: any } = {
	Desert = {
		Wood = rgb(120, 84, 52), WoodDark = rgb(84, 58, 38), Stone = rgb(196, 160, 112), StoneDark = rgb(150, 112, 74),
		StoneMat = Enum.Material.Sandstone, Metal = rgb(156, 112, 58), MetalMat = Enum.Material.Metal,
		Cloth = rgb(168, 70, 48), Cloth2 = rgb(56, 78, 132), Trim = rgb(222, 196, 146),
		Fire = rgb(255, 150, 60), Fire2 = rgb(255, 90, 30), Clay = rgb(176, 104, 66), Clay2 = rgb(204, 150, 98),
	},
	Yomi = {
		Wood = rgb(92, 60, 44), WoodDark = rgb(40, 32, 34), Stone = rgb(128, 128, 120), StoneDark = rgb(88, 88, 86),
		StoneMat = Enum.Material.Slate, Metal = rgb(58, 56, 60), MetalMat = Enum.Material.Metal,
		Cloth = rgb(44, 56, 104), Cloth2 = rgb(178, 54, 40), Trim = rgb(236, 226, 204),
		Fire = rgb(255, 160, 80), Fire2 = rgb(255, 96, 40), Clay = rgb(110, 84, 64), Clay2 = rgb(150, 120, 88),
	},
	Asphodel = {
		Wood = rgb(112, 108, 102), WoodDark = rgb(66, 64, 64), Stone = rgb(184, 188, 184), StoneDark = rgb(124, 130, 132),
		StoneMat = Enum.Material.Limestone, Metal = rgb(150, 156, 160), MetalMat = Enum.Material.Metal,
		Cloth = rgb(146, 152, 156), Cloth2 = rgb(96, 104, 112), Trim = rgb(208, 210, 204),
		Fire = rgb(176, 232, 214), Fire2 = rgb(120, 170, 180), Clay = rgb(170, 172, 166), Clay2 = rgb(136, 140, 138),
	},
	Olympus = {
		Wood = rgb(126, 92, 60), WoodDark = rgb(88, 62, 42), Stone = rgb(228, 224, 212), StoneDark = rgb(184, 180, 170),
		StoneMat = Enum.Material.Marble, Metal = rgb(206, 162, 78), MetalMat = Enum.Material.Foil,
		Cloth = rgb(236, 230, 214), Cloth2 = rgb(150, 44, 38), Trim = rgb(206, 162, 78),
		Fire = rgb(255, 160, 70), Fire2 = rgb(255, 100, 40), Clay = rgb(176, 92, 56), Clay2 = rgb(44, 36, 32),
	},
	Frostveil = {
		Wood = rgb(102, 72, 50), WoodDark = rgb(66, 46, 36), Stone = rgb(118, 124, 136), StoneDark = rgb(84, 90, 102),
		StoneMat = Enum.Material.Slate, Metal = rgb(64, 64, 70), MetalMat = Enum.Material.Metal,
		Cloth = rgb(150, 52, 44), Cloth2 = rgb(54, 76, 112), Trim = rgb(214, 190, 120),
		Fire = rgb(255, 156, 70), Fire2 = rgb(255, 92, 36), Clay = rgb(120, 100, 80), Clay2 = rgb(150, 130, 104),
	},
	Labyrinth = {
		Wood = rgb(120, 82, 54), WoodDark = rgb(70, 48, 34), Stone = rgb(214, 194, 156), StoneDark = rgb(160, 140, 108),
		StoneMat = Enum.Material.Limestone, Metal = rgb(176, 128, 62), MetalMat = Enum.Material.Metal,
		Cloth = rgb(164, 52, 38), Cloth2 = rgb(52, 96, 150), Trim = rgb(40, 32, 30),
		Fire = rgb(255, 160, 70), Fire2 = rgb(255, 96, 40), Clay = rgb(196, 146, 96), Clay2 = rgb(164, 52, 38),
	},
	Gehenna = {
		Wood = rgb(70, 52, 44), WoodDark = rgb(40, 32, 30), Stone = rgb(70, 60, 62), StoneDark = rgb(42, 34, 38),
		StoneMat = Enum.Material.Basalt, Metal = rgb(54, 50, 52), MetalMat = Enum.Material.Metal,
		Cloth = rgb(112, 32, 28), Cloth2 = rgb(66, 44, 40), Trim = rgb(150, 104, 56),
		Fire = rgb(255, 176, 64), Fire2 = rgb(255, 84, 24), Clay = rgb(96, 70, 60), Clay2 = rgb(70, 52, 48),
	},
	Pandemonium = {
		Wood = rgb(60, 50, 64), WoodDark = rgb(34, 28, 40), Stone = rgb(80, 72, 90), StoneDark = rgb(40, 34, 48),
		StoneMat = Enum.Material.Slate, Metal = rgb(70, 66, 78), MetalMat = Enum.Material.Metal,
		Cloth = rgb(86, 46, 110), Cloth2 = rgb(44, 36, 56), Trim = rgb(150, 120, 170),
		Fire = rgb(196, 140, 255), Fire2 = rgb(120, 70, 220), Clay = rgb(72, 62, 82), Clay2 = rgb(52, 44, 60),
	},
	Concord = {
		Wood = rgb(140, 104, 66), WoodDark = rgb(96, 70, 46), Stone = rgb(226, 220, 204), StoneDark = rgb(176, 168, 150),
		StoneMat = Enum.Material.Marble, Metal = rgb(212, 168, 82), MetalMat = Enum.Material.Foil,
		Cloth = rgb(236, 230, 212), Cloth2 = rgb(62, 92, 158), Trim = rgb(212, 168, 82),
		Fire = rgb(255, 176, 80), Fire2 = rgb(255, 110, 40), Clay = rgb(176, 104, 66), Clay2 = rgb(204, 150, 98),
	},
	Pact = {
		Wood = rgb(58, 48, 54), WoodDark = rgb(34, 28, 34), Stone = rgb(70, 62, 74), StoneDark = rgb(40, 34, 44),
		StoneMat = Enum.Material.Slate, Metal = rgb(60, 56, 64), MetalMat = Enum.Material.Metal,
		Cloth = rgb(52, 42, 58), Cloth2 = rgb(104, 58, 136), Trim = rgb(214, 202, 176),
		Fire = rgb(200, 150, 255), Fire2 = rgb(120, 70, 220), Clay = rgb(80, 70, 84), Clay2 = rgb(60, 52, 64),
	},
}

local ZONE_THEME = {
	Outskirts = "Desert", Yomi = "Yomi", Asphodel = "Asphodel", Olympus = "Olympus", Frostveil = "Frostveil",
	Labyrinth = "Labyrinth", Gehenna = "Gehenna", Pandemonium = "Pandemonium",
}

local function themeKey(ctx: any, cf: CFrame?, options: any?): string
	local o = if type(options) == "table" then options else {}
	if type(o.Theme) == "string" and THEMES[o.Theme] then
		return o.Theme
	end
	local id = ctx.Zone and ctx.Zone.Id
	if id == "Sundered" then
		local x = if cf then cf.Position.X - ctx.Zone.Origin.X else 0
		return if x < 0 then "Concord" else "Pact"
	end
	return ZONE_THEME[id] or "Desert"
end

local function theme(ctx: any, cf: CFrame?, options: any?): any
	return THEMES[themeKey(ctx, cf, options)]
end

PropKit.Themes = THEMES
PropKit.ThemeKey = themeKey

----------------------------------------------------------------------------------------------------
-- Primitives
----------------------------------------------------------------------------------------------------

local function opt(options: any): { [string]: any }
	return if type(options) == "table" then options else {}
end

-- A Random seeded by where the prop stands (and a salt), so a prop's look never depends on build order.
local function rngAt(cf: CFrame, salt: number?): Random
	local p = cf.Position
	return Random.new((math.floor(p.X * 7.31) * 73856093 + math.floor(p.Z * 5.17) * 19349663 + (salt or 0) * 83492791) % 2147483647)
end

local function setFade(part: BasePart, parent: Instance)
	if parent.Name == "Tall" then
		part:SetAttribute("Fade", true)
	end
end

-- A cosmetic part: anchored, never collides, never queried or touched. shadow: casts a shadow.
local function part(parent: Instance, name: string, size: Vector3, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?, class: string?, transparency: number?): BasePart
	local p = Instance.new(class or "Part") :: BasePart
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = shadow == true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = Vector3.new(math.max(size.X, 0.05), math.max(size.Y, 0.05), math.max(size.Z, 0.05))
	p.CFrame = cf
	p.Material = material
	p.Color = color
	if transparency and transparency > 0 then
		p.Transparency = transparency
	end
	setFade(p, parent)
	p.Parent = parent
	return p
end

-- An upright cylinder `height` tall centred at cf.
local function cyl(parent: Instance, name: string, cf: CFrame, height: number, diameter: number, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	local p = part(parent, name, Vector3.new(height, diameter, diameter), cf * UPRIGHT, material, color, shadow)
	p.Shape = Enum.PartType.Cylinder
	return p
end

-- A cylinder lying along cf's X axis.
local function rod(parent: Instance, name: string, cf: CFrame, length: number, diameter: number, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	local p = part(parent, name, Vector3.new(length, diameter, diameter), cf, material, color, shadow)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function ball(parent: Instance, name: string, diameter: number, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	local p = part(parent, name, Vector3.one * diameter, cf, material, color, shadow)
	p.Shape = Enum.PartType.Ball
	return p
end

-- An ellipsoid (a Part with a sphere SpecialMesh: a Ball part can't be squashed).
local function blob(parent: Instance, name: string, size: Vector3, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?, transparency: number?): BasePart
	local p = part(parent, name, size, cf, material, color, shadow, nil, transparency)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = p
	return p
end

local function wedge(parent: Instance, name: string, size: Vector3, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	return part(parent, name, size, cf, material, color, shadow, "WedgePart")
end

-- A square pyramid: four CornerWedges round the apex (a CornerWedge's peak is its +X / -Z corner). `cf` is the base
-- centre; colours alternate between color and color2 by face pair.
local function pyramid(parent: Instance, name: string, cf: CFrame, width: number, height: number, material: Enum.Material, color: Color3, color2: Color3?, shadow: boolean?)
	for i = 0, 3 do
		local q = cf * CFrame.Angles(0, i * math.pi / 2, 0) * CFrame.new(-width / 4, height / 2, width / 4)
		part(parent, name, Vector3.new(width / 2, height, width / 2), q, material, if color2 and i % 2 == 1 then color2 else color, shadow, "CornerWedgePart")
	end
end

-- A gabled roof along local X: ridge at base + rise, eaves depth / 2 each side (two WedgeParts back to back).
local function gable(parent: Instance, name: string, cf: CFrame, width: number, depth: number, base: number, rise: number, material: Enum.Material, color: Color3)
	wedge(parent, name, Vector3.new(width, rise, depth / 2), cf * CFrame.new(0, base + rise / 2, -depth / 4), material, color, true)
	wedge(parent, name, Vector3.new(width, rise, depth / 2), cf * CFrame.new(0, base + rise / 2, depth / 4) * CFrame.Angles(0, math.pi, 0), material, color, true)
end

-- A thin slab from a to b (a beam, a rope, a bar), `thickness` square.
local function beam(parent: Instance, name: string, a: Vector3, b: Vector3, thickness: number, material: Enum.Material, color: Color3, shadow: boolean?): BasePart?
	local d = b - a
	if d.Magnitude < 0.05 then
		return nil
	end
	return part(parent, name, Vector3.new(thickness, thickness, d.Magnitude), CFrame.lookAt((a + b) / 2, b), material, color, shadow)
end

-- A sagging chain of flat links from a to b (alternating link orientation reads as a chain from the camera).
local function chain(parent: Instance, name: string, a: Vector3, b: Vector3, link: number, sag: number, color: Color3)
	local length = (b - a).Magnitude
	local count = math.clamp(math.floor(length / (link * 0.8)), 2, 28)
	local prev = a
	for i = 1, count do
		local t = i / count
		local point = a:Lerp(b, t) - Vector3.new(0, sag * 4 * t * (1 - t), 0)
		local mid = (prev + point) / 2
		local look = CFrame.lookAt(mid, point)
		local p = part(parent, name, Vector3.new(if i % 2 == 0 then link * 0.22 else link * 0.62, if i % 2 == 0 then link * 0.62 else link * 0.22, (point - prev).Magnitude + link * 0.15), look, Enum.Material.Metal, color)
		p.Name = name
		prev = point
	end
end

-- A small fire: a soft glowing core and rising flame particles (real fire, not a neon dome). Returns the core.
function PropKit.Flame(parent: Instance, cf: CFrame, size: number, color: Color3, secondary: Color3?): BasePart
	local second = secondary or color
	-- a toon flame you can see by day: an orange teardrop with a pale heart and two licking tongues (additive particles
	-- alone vanish over bright ground), the particles flicker over it and carry it at night
	local core = blob(parent, "FlameCore", Vector3.new(0.9, 1.5, 0.9) * size, cf * CFrame.new(0, 0.2 * size, 0), Enum.Material.Neon, color, false, 0.2)
	blob(parent, "FlameHeart", Vector3.new(0.5, 0.85, 0.5) * size, cf * CFrame.new(0, 0 * size, 0), Enum.Material.Neon, color:Lerp(Color3.new(1, 0.95, 0.75), 0.6), false, 0)
	for _, side in { -1, 1 } do
		blob(parent, "FlameTongue", Vector3.new(0.35, 0.9, 0.35) * size, cf * CFrame.new(side * 0.3 * size, 0.75 * size, 0) * CFrame.Angles(0, 0, math.rad(-side * 18)), Enum.Material.Neon, color:Lerp(second, 0.4), false, 0.25)
	end
	local e = Instance.new("ParticleEmitter")
	e.Name = "Flames"
	e.Texture = FIRE_TEXTURE
	e.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, color:Lerp(Color3.new(1, 0.95, 0.8), 0.5)),
		ColorSequenceKeypoint.new(0.45, color),
		ColorSequenceKeypoint.new(1, second),
	})
	e.LightEmission = 1 -- the fire sprite has a black ground: it needs full additive blending
	e.LightInfluence = 0
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.5 * size), NumberSequenceKeypoint.new(0.6, 1.1 * size), NumberSequenceKeypoint.new(1, 0.2 * size) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.7, 0.45), NumberSequenceKeypoint.new(1, 1) })
	e.Lifetime = NumberRange.new(0.5, 0.9)
	e.Rate = math.clamp(14 + size * 6, 14, 40)
	e.Speed = NumberRange.new(1.5 * size, 2.8 * size)
	e.SpreadAngle = Vector2.new(10, 10)
	e.Rotation = NumberRange.new(-30, 30)
	e.RotSpeed = NumberRange.new(-60, 60)
	e.Acceleration = Vector3.new(0, 1.5 * size, 0)
	e.Parent = core
	return core
end

local function smoke(at: BasePart, color: Color3, size: number)
	local s = Instance.new("Smoke")
	s.Color = color
	s.Opacity = 0.12
	s.RiseVelocity = 4
	s.Size = size
	s.Parent = at
end

-- Collision (kit-style local box, tall boxes reach the barrier), only when `on`.
local function solid(ctx: any, cf: CFrame, x: number, z: number, sx: number, sz: number, height: number, yaw: number?)
	api.AddLocalBox(ctx.Zone, cf, { x, height / 2, z, sx, height, sz, yaw or 0 }, 1)
end

local function light(ctx: any, at: Vector3, color: Color3, range: number, brightness: number)
	api.AddLight(ctx, at, color, range, brightness)
end

-- The folder a prop's parts go in: the dress model when dressing, else Decor / Tall.
local function holder(ctx: any, tall: boolean): Instance
	if ctx.DressModel then
		return ctx.DressModel
	end
	return if tall then ctx.Tall else ctx.Decor
end

----------------------------------------------------------------------------------------------------
-- Builders
----------------------------------------------------------------------------------------------------

local B: { [string]: (any, CFrame, number, any?) -> () } = {}

-- The stash chest per culture (the marker and collision as the original Stash).
function B.Stash(ctx, cf, s, options)
	local key = themeKey(ctx, cf, options)
	local t = THEMES[key]
	local d = ctx.Decor
	local body, bodyMat, band, bandMat, lid, lidMat = t.Wood, Enum.Material.Wood, t.Metal, t.MetalMat, t.WoodDark, Enum.Material.Wood
	if key == "Asphodel" or key == "Olympus" or key == "Concord" then
		body, bodyMat, lid, lidMat = t.Stone, t.StoneMat, t.StoneDark, t.StoneMat
	elseif key == "Gehenna" or key == "Pandemonium" or key == "Pact" then
		body, bodyMat, lid, lidMat = t.Metal, Enum.Material.Metal, t.StoneDark, Enum.Material.Metal
		band = t.Trim
	elseif key == "Yomi" then
		body, bodyMat, lid, lidMat, band = t.WoodDark, Enum.Material.SmoothPlastic, rgb(120, 34, 30), Enum.Material.SmoothPlastic, rgb(176, 138, 66)
	elseif key == "Labyrinth" then
		body, band = rgb(150, 62, 44), t.Metal
	end
	part(d, "StashFeet", Vector3.new(6.2, 0.5, 4) * s, cf * CFrame.new(0, 0.25 * s, 0), bodyMat, lid, true)
	part(d, "StashChest", Vector3.new(5.8, 2.6, 3.6) * s, cf * CFrame.new(0, 1.8 * s, 0), bodyMat, body, true)
	-- a rounded lid (a half-buried cylinder) over the box
	rod(d, "StashLid", cf * CFrame.new(0, 3.05 * s, 0), 5.9 * s, 3.6 * s, lidMat, lid, true)
	for _, x in { -2.2, 0, 2.2 } do
		part(d, "StashBand", Vector3.new(0.45, 2.7, 3.75) * s, cf * CFrame.new(x * s, 1.85 * s, 0), bandMat, band)
		rod(d, "StashLidBand", cf * CFrame.new(x * s, 3.05 * s, 0), 0.5 * s, 3.75 * s, bandMat, band)
	end
	part(d, "StashLock", Vector3.new(0.9, 1, 0.3) * s, cf * CFrame.new(0, 2.5 * s, -1.9 * s), bandMat, band)
	if key == "Frostveil" then
		blob(d, "StashFur", Vector3.new(4.6, 0.7, 3.2) * s, cf * CFrame.new(0.6 * s, 3.9 * s, 0) * CFrame.Angles(0, 0.2, 0.08), Enum.Material.Fabric, rgb(196, 188, 176))
	elseif key == "Gehenna" or key == "Pact" then
		chain(d, "StashChain", (cf * CFrame.new(-3 * s, 2.6 * s, -1.9 * s)).Position, (cf * CFrame.new(3 * s, 2.6 * s, -1.9 * s)).Position, 0.7 * s, 0.9 * s, rgb(70, 66, 70))
	end
	api.Marker(ctx, "Stash", cf * CFrame.new(0, 2, 0), Vector3.new(7, 4, 5) * s, { Stash = true, ZoneId = ctx.Zone.Id })
	api.AddLocalBox(ctx.Zone, cf, { 0, 1.75, 0, 6.4, 3.5, 4.2, 0 }, s)
end

-- A ridge tent (canvas / hide), a round pavilion (Concord) or a dark peaked tent (Pact). Collision as before.
function B.Tent(ctx, cf, s, options)
	local o = opt(options)
	local key = themeKey(ctx, cf, o)
	local t = THEMES[key]
	local r = rngAt(cf, 3)
	local d = holder(ctx, false)
	if key == "Concord" then
		local radius = 4.6 * s
		local wall = cyl(d, "PavilionWall", cf * CFrame.new(0, 2.6 * s, 0), 5.2 * s, radius * 2, Enum.Material.Fabric, t.Cloth, true)
		wall.Name = "PavilionWall"
		for i = 0, 7 do
			local a = i * math.pi / 4
			part(d, "PavilionValance", Vector3.new(radius * 0.8, 1 * s, 0.2 * s), cf * CFrame.Angles(0, a, 0) * CFrame.new(0, 5.4 * s, -radius - 0.05 * s), Enum.Material.Fabric, if i % 2 == 0 then t.Cloth2 else t.Trim)
		end
		pyramid(d, "PavilionRoof", cf * CFrame.new(0, 5.2 * s, 0) * CFrame.Angles(0, math.rad(45), 0), radius * 2.4, 4.6 * s, Enum.Material.Fabric, t.Cloth, t.Trim, true)
		cyl(d, "PavilionPole", cf * CFrame.new(0, 11 * s, 0), 3 * s, 0.3 * s, Enum.Material.Metal, t.Metal)
		part(d, "PavilionPennant", Vector3.new(2.2, 0.9, 0.1) * s, cf * CFrame.new(1.1 * s, 12 * s, 0), Enum.Material.Fabric, t.Cloth2)
		part(d, "PavilionDoor", Vector3.new(2.6, 3.8, 0.2) * s, cf * CFrame.new(0, 1.9 * s, -radius - 0.02 * s), Enum.Material.Fabric, rgb(40, 34, 30))
		api.AddLocalBox(ctx.Zone, cf, { 0, 3, 0, 9, 6, 9, 0 }, s)
		return
	end
	if key == "Pact" then
		pyramid(d, "PactTent", cf * CFrame.Angles(0, math.rad(45), 0), 10 * s, 9 * s, Enum.Material.Fabric, t.Cloth, rgb(66, 54, 70), true)
		for _, side in { -1, 1 } do
			local base = (cf * CFrame.new(side * 1.2 * s, 7.5 * s, 0)).Position
			beam(d, "PactBone", base, base + Vector3.new(side * 1.6, 4.2, 0) * s, 0.5 * s, Enum.Material.SmoothPlastic, t.Trim)
		end
		part(d, "PactDoor", Vector3.new(2.4, 3.4, 0.2) * s, cf * CFrame.new(0, 1.7 * s, -3.4 * s) * CFrame.Angles(math.rad(-20), 0, 0), Enum.Material.Fabric, rgb(20, 16, 22))
		part(d, "PactSigil", Vector3.new(1.6, 1.6, 0.1) * s, cf * CFrame.new(0, 5 * s, -2.25 * s) * CFrame.Angles(math.rad(-42), 0, math.rad(45)), Enum.Material.Fabric, t.Cloth2)
		api.AddLocalBox(ctx.Zone, cf, { 0, 3, 0, 9, 6, 9, 0 }, s)
		return
	end
	-- a ridge tent along local X, the open front toward local -Z
	local width, depth, height = 10 * s, 8 * s, 5.4 * s
	local hide = key == "Gehenna" or key == "Pandemonium" or key == "Frostveil"
	local cloth = if key == "Desert" then t.Trim elseif hide then rgb(96, 74, 60) else t.Cloth
	local stripe = if key == "Desert" then t.Cloth else t.Cloth2
	if key == "Gehenna" then
		cloth = rgb(70, 50, 44)
	elseif key == "Pandemonium" then
		cloth = t.Cloth2
	end
	local pitch = math.atan2(height, depth / 2)
	local slope = math.sqrt(height * height + depth * depth / 4)
	for _, side in { -1, 1 } do
		-- the sloped sheet, a little longer than the slope so its eave hangs past the wall line
		local sheet = cf * CFrame.new(0, height / 2, side * depth / 4) * CFrame.Angles(-side * (math.pi / 2 - pitch), 0, 0)
		part(d, "TentSheet", Vector3.new(width, slope + 1 * s, 0.25 * s), sheet, Enum.Material.Fabric, cloth, true)
		part(d, "TentStripe", Vector3.new(width + 0.1 * s, 0.9 * s, 0.3 * s), sheet * CFrame.new(0, -slope * 0.25, 0), Enum.Material.Fabric, stripe)
		cyl(d, "TentPole", cf * CFrame.new(side * (width / 2 - 0.3 * s), height / 2, 0), height + 0.6 * s, 0.35 * s, Enum.Material.Wood, t.Wood)
		-- guy ropes and pegs off the ends
		local top = (cf * CFrame.new(side * (width / 2 - 0.3 * s), height, 0)).Position
		local peg = (cf * CFrame.new(side * (width / 2 + 2.4 * s), 0.2, 0)).Position
		beam(d, "TentRope", top, peg, 0.1 * s, Enum.Material.Fabric, rgb(170, 150, 110))
	end
	-- the gable ends: two wedges filling each triangle (a wedge's high edge is its +Z side)
	for _, side in { -1, 1 } do
		for _, half in { -1, 1 } do
			local turn = if half > 0 then CFrame.Angles(0, math.pi, 0) else CFrame.identity
			wedge(d, "TentEnd", Vector3.new(0.2 * s, height, depth / 2), cf * CFrame.new(side * (width / 2 - 0.1 * s), height / 2, half * depth / 4) * turn, Enum.Material.Fabric, cloth)
		end
	end
	part(d, "TentShade", Vector3.new(width * 0.8, height * 0.55, 0.2 * s), cf * CFrame.new(0, height * 0.28, depth * 0.1), Enum.Material.SmoothPlastic, rgb(34, 28, 24))
	rod(d, "TentRidge", cf * CFrame.new(0, height + 0.1 * s, 0), width + 0.8 * s, 0.4 * s, Enum.Material.Wood, t.WoodDark)
	if key == "Desert" and r:NextNumber() < 0.7 then
		part(d, "TentRug", Vector3.new(4.4, 0.12, 3.2) * s, cf * CFrame.new(r:NextNumber(-1.5, 1.5) * s, 0.08, -depth * 0.5 - 1.2 * s), Enum.Material.Fabric, t.Cloth2)
	end
	if key == "Gehenna" then
		for _, side in { -1, 1 } do
			wedge(d, "TentSpike", Vector3.new(0.5, 1.6, 0.5) * s, cf * CFrame.new(side * (width / 2 - 0.3 * s), height + 1.2 * s, 0), Enum.Material.Metal, t.Metal)
		end
	end
	api.AddLocalBox(ctx.Zone, cf, { 0, 3, 0, 9, 6, 10, 0 }, s)
end

-- A standard: a pole, a cross-bar, a hanging cloth with a swallow-tail, an emblem in metal (never neon).
function B.Banner(ctx, cf, s, options)
	local key = themeKey(ctx, cf, options)
	local t = THEMES[key]
	local d = holder(ctx, false)
	local metal = if key == "Desert" or key == "Olympus" or key == "Concord" then t.Metal else rgb(70, 66, 70)
	cyl(d, "BannerPole", cf * CFrame.new(0, 5.5 * s, 0), 11 * s, 0.45 * s, Enum.Material.Wood, t.WoodDark, true)
	rod(d, "BannerBar", cf * CFrame.new(0, 10.3 * s, -0.15 * s), 3.6 * s, 0.28 * s, Enum.Material.Metal, metal)
	ball(d, "BannerFinial", 0.7 * s, cf * CFrame.new(0, 11.2 * s, 0), Enum.Material.Metal, metal)
	local cloth = if key == "Desert" then t.Cloth2 else t.Cloth
	if key == "Concord" then
		cloth = t.Cloth2
	elseif key == "Pact" then
		cloth = t.Cloth2
	end
	part(d, "BannerCloth", Vector3.new(3, 5.4, 0.12) * s, cf * CFrame.new(0, 7.4 * s, -0.25 * s) * CFrame.Angles(math.rad(3), 0, 0), Enum.Material.Fabric, cloth, true)
	-- the swallow-tail: two wedges hanging under the cloth
	for _, side in { -1, 1 } do
		wedge(d, "BannerTail", Vector3.new(0.12, 1.4, 1.5) * s, cf * CFrame.new(side * 0.75 * s, 4 * s, -0.3 * s) * CFrame.Angles(0, math.rad(side * 90), math.rad(180)), Enum.Material.Fabric, cloth)
	end
	part(d, "BannerTrim", Vector3.new(3.05, 0.4, 0.14) * s, cf * CFrame.new(0, 9.9 * s, -0.25 * s), Enum.Material.Fabric, t.Trim)
	local emblem = rod(d, "BannerEmblem", cf * CFrame.new(0, 7.8 * s, -0.36 * s) * CFrame.Angles(0, math.rad(90), 0), 0.1 * s, 1.6 * s, Enum.Material.Metal, t.Trim)
	emblem.Name = "BannerEmblem"
	if key == "Gehenna" or key == "Pact" then
		chain(d, "BannerChain", (cf * CFrame.new(-1.6 * s, 10.3 * s, -0.3 * s)).Position, (cf * CFrame.new(1.6 * s, 10.3 * s, -0.3 * s)).Position, 0.45 * s, 0.9 * s, rgb(70, 66, 70))
	end
	if not ctx.DressModel then
		api.AddLocalBox(ctx.Zone, cf, { 0, 5.5, 0, 0.8, 11, 0.8, 0 }, s)
	end
end

-- Pots: 2-5 jars / amphorae / pithoi in the culture's clay (or pale stone, or iron). Options: Count, Big.
function B.Jars(ctx, cf, s, options)
	local o = opt(options)
	local key = themeKey(ctx, cf, o)
	local t = THEMES[key]
	local r = rngAt(cf, 5)
	local d = holder(ctx, false)
	local n = tonumber(o.Count) or r:NextInteger(2, 4)
	local mat = if key == "Asphodel" then Enum.Material.Limestone elseif key == "Gehenna" or key == "Pandemonium" or key == "Pact" then Enum.Material.Basalt else Enum.Material.Slate
	for i = 1, n do
		local size = (if o.Big then r:NextNumber(2.6, 3.6) else r:NextNumber(1.4, 2.4)) * s * (if i == 1 then 1.2 else 1)
		local at = cf * CFrame.new(if i == 1 then 0 else r:NextNumber(-2.4, 2.4) * s, 0, if i == 1 then 0 else r:NextNumber(-2.4, 2.4) * s)
		local color = if r:NextNumber() < 0.6 then t.Clay else t.Clay2
		local tall = key == "Labyrinth" or key == "Olympus"
		local h = size * (if tall then 1.45 else 1.1)
		if r:NextNumber() < 0.15 and not o.Big then
			-- one lying on its side
			blob(d, "JarBody", Vector3.new(h, size, size), at * CFrame.new(0, size * 0.42, 0) * CFrame.Angles(0, r:NextNumber(0, 6), 0), mat, color, true)
		else
			blob(d, "JarBody", Vector3.new(size, h, size), at * CFrame.new(0, h * 0.48, 0), mat, color, true)
			cyl(d, "JarNeck", at * CFrame.new(0, h * 0.98, 0), size * 0.3, size * 0.42, mat, color)
			cyl(d, "JarLip", at * CFrame.new(0, h * 1.12, 0), size * 0.1, size * 0.56, mat, color:Lerp(Color3.new(0, 0, 0), 0.15))
			if key == "Labyrinth" or key == "Olympus" or key == "Desert" then
				cyl(d, "JarBand", at * CFrame.new(0, h * 0.62, 0), size * 0.14, size * 1.01, Enum.Material.SmoothPlastic, if key == "Labyrinth" then t.Trim elseif key == "Olympus" then t.Clay2 else t.WoodDark)
			end
		end
	end
	if o.Solid then
		solid(ctx, cf, 0, 0, 3.4 * s, 3.4 * s, 3 * s)
	end
end

-- Market goods: sacks and baskets (Desert), rice bales and a sake cask (Yomi), barrels and a wood stack
-- (Frostveil), iron-bound crates and chain (Gehenna / Pandemonium / Pact), wrapped bundles elsewhere.
function B.Goods(ctx, cf, s, options)
	local o = opt(options)
	local key = themeKey(ctx, cf, o)
	local t = THEMES[key]
	local r = rngAt(cf, 7)
	local d = holder(ctx, false)
	local function barrel(at: CFrame, size: number, color: Color3)
		cyl(d, "Barrel", at * CFrame.new(0, size * 0.65, 0), size * 1.3, size, Enum.Material.Wood, color, true)
		for _, y in { 0.25, 1.05 } do
			cyl(d, "BarrelHoop", at * CFrame.new(0, size * y, 0), size * 0.12, size * 1.04, Enum.Material.Metal, rgb(58, 54, 54))
		end
	end
	if key == "Desert" or key == "Concord" then
		for _ = 1, r:NextInteger(2, 3) do
			local size = r:NextNumber(1.6, 2.2) * s
			blob(d, "Sack", Vector3.new(size, size * 1.2, size * 0.9), cf * CFrame.new(r:NextNumber(-2, 2) * s, size * 0.55, r:NextNumber(-2, 2) * s) * CFrame.Angles(0, r:NextNumber(0, 6), math.rad(r:NextNumber(-8, 8))), Enum.Material.Fabric, rgb(196, 170, 124):Lerp(t.Trim, r:NextNumber()), true)
		end
		for _ = 1, r:NextInteger(1, 2) do
			local at = cf * CFrame.new(r:NextNumber(-2.4, 2.4) * s, 0, r:NextNumber(-2.4, 2.4) * s)
			cyl(d, "Basket", at * CFrame.new(0, 0.6 * s, 0), 1.2 * s, 2.4 * s, Enum.Material.Fabric, rgb(176, 136, 78), true)
			cyl(d, "BasketGoods", at * CFrame.new(0, 1.15 * s, 0), 0.2 * s, 2 * s, Enum.Material.Grass, if r:NextNumber() < 0.5 then rgb(196, 120, 52) else rgb(130, 150, 70))
		end
	elseif key == "Yomi" then
		for i = 0, r:NextInteger(1, 2) do
			rod(d, "RiceBale", cf * CFrame.new(0, (0.8 + i * 1.4) * s, i * 0.3 * s) * CFrame.Angles(0, math.rad(r:NextNumber(-10, 10)), 0), 2.8 * s, 1.6 * s, Enum.Material.Grass, rgb(196, 176, 112), true)
		end
		barrel(cf * CFrame.new(2.6 * s, 0, 1.2 * s), 1.6 * s, rgb(150, 112, 70))
	elseif key == "Frostveil" then
		barrel(cf, 1.8 * s, t.Wood)
		barrel(cf * CFrame.new(2.2 * s, 0, 0.8 * s), 1.6 * s, t.WoodDark)
		for i = 0, 2 do
			rod(d, "Log", cf * CFrame.new(-2.6 * s, (0.5 + i * 0.8) * s, (i % 2) * 0.5 * s) * CFrame.Angles(0, math.rad(90), 0), 3.2 * s, 0.8 * s, Enum.Material.Wood, t.Wood)
		end
	elseif key == "Gehenna" or key == "Pandemonium" or key == "Pact" then
		for i = 0, r:NextInteger(1, 2) do
			local size = r:NextNumber(1.8, 2.4) * s
			local at = cf * CFrame.new(i * 2.6 * s, 0, r:NextNumber(-0.8, 0.8) * s) * CFrame.Angles(0, r:NextNumber(-0.3, 0.3), 0)
			part(d, "Crate", Vector3.one * size, at * CFrame.new(0, size / 2, 0), Enum.Material.Wood, t.Wood, true)
			part(d, "CrateBand", Vector3.new(size * 1.02, size * 0.18, size * 1.02), at * CFrame.new(0, size * 0.75, 0), Enum.Material.Metal, t.Metal)
			part(d, "CrateBand", Vector3.new(size * 1.02, size * 0.18, size * 1.02), at * CFrame.new(0, size * 0.25, 0), Enum.Material.Metal, t.Metal)
		end
	else
		for _ = 1, r:NextInteger(2, 3) do
			local size = r:NextNumber(1.4, 2) * s
			blob(d, "Bundle", Vector3.new(size * 1.3, size, size), cf * CFrame.new(r:NextNumber(-2, 2) * s, size * 0.45, r:NextNumber(-2, 2) * s) * CFrame.Angles(0, r:NextNumber(0, 6), 0), Enum.Material.Fabric, t.Cloth:Lerp(t.Trim, r:NextNumber(0, 0.6)), true)
		end
		B.Jars(ctx, cf * CFrame.new(2.4 * s, 0, -1.6 * s), s * 0.8, { Count = 2 })
	end
end

-- A brazier with a real fire (flame particles over a soft core). The culture's stand: a bronze tripod (Desert), a
-- marble pedestal and gilded bowl (Olympus / Concord), an iron fire-cage on a chain stand (Gehenna), an obsidian
-- spike bowl with violet fire (Pandemonium / Pact), a pale stone basin with soul-fire (Asphodel), an iron fire
-- basket (Frostveil), a kagaribi fire basket on three legs (Yomi), a red pedestal (Labyrinth). Options: Light = false.
function B.Brazier(ctx, cf, s, options)
	local o = opt(options)
	local key = themeKey(ctx, cf, o)
	local t = THEMES[key]
	local d = holder(ctx, false)
	local bowlY = 4.2 * s
	if key == "Olympus" or key == "Concord" or key == "Asphodel" then
		local stone = if key == "Asphodel" then t.StoneDark else t.Stone
		part(d, "BrazierPlinth", Vector3.new(2.6, 0.6, 2.6) * s, cf * CFrame.new(0, 0.3 * s, 0), t.StoneMat, t.StoneDark, true)
		cyl(d, "BrazierShaft", cf * CFrame.new(0, 2 * s, 0), 3 * s, 1.2 * s, t.StoneMat, stone, true)
		cyl(d, "BrazierBowl", cf * CFrame.new(0, 3.8 * s, 0), 0.9 * s, 3.4 * s, if key == "Asphodel" then t.StoneMat else Enum.Material.Foil, if key == "Asphodel" then t.Stone else t.Metal, true)
		cyl(d, "BrazierRim", cf * CFrame.new(0, 4.25 * s, 0), 0.15 * s, 2.8 * s, Enum.Material.SmoothPlastic, rgb(40, 30, 24))
		bowlY = 4.4 * s
	elseif key == "Gehenna" then
		for i = 0, 3 do
			local a = i * math.pi / 2 + math.pi / 4
			beam(d, "CageLeg", (cf * CFrame.new(math.cos(a) * 1.6 * s, 0, math.sin(a) * 1.6 * s)).Position, (cf * CFrame.new(math.cos(a) * 1 * s, 4.6 * s, math.sin(a) * 1 * s)).Position, 0.3 * s, Enum.Material.Metal, t.Metal, true)
			wedge(d, "CageSpike", Vector3.new(0.3, 1.2, 0.3) * s, cf * CFrame.new(math.cos(a) * 1 * s, 5.2 * s, math.sin(a) * 1 * s), Enum.Material.Metal, t.Metal)
		end
		cyl(d, "CageBowl", cf * CFrame.new(0, 3.6 * s, 0), 0.8 * s, 2.6 * s, Enum.Material.Metal, t.Metal, true)
		blob(d, "Brimstone", Vector3.new(1.8, 0.7, 1.8) * s, cf * CFrame.new(0, 4 * s, 0), Enum.Material.Neon, rgb(230, 150, 50), false, 0.3)
		bowlY = 4.1 * s
	elseif key == "Pandemonium" or key == "Pact" then
		pyramid(d, "BrazierBase", cf, 3 * s, 1.4 * s, Enum.Material.Slate, t.StoneDark, t.Stone, true)
		cyl(d, "BrazierShaft", cf * CFrame.new(0, 2.2 * s, 0), 2.8 * s, 0.8 * s, Enum.Material.Metal, t.Metal, true)
		for i = 0, 4 do
			local a = i * math.pi * 2 / 5
			wedge(d, "BrazierClaw", Vector3.new(0.4, 1.8, 0.8) * s, cf * CFrame.new(math.cos(a) * 1.2 * s, 4.1 * s, math.sin(a) * 1.2 * s) * CFrame.Angles(0, -a + math.pi / 2, 0), Enum.Material.Slate, t.StoneDark)
		end
		cyl(d, "BrazierBowl", cf * CFrame.new(0, 3.6 * s, 0), 0.6 * s, 2.4 * s, Enum.Material.Slate, t.StoneDark, true)
		bowlY = 4 * s
	elseif key == "Frostveil" then
		cyl(d, "BasketPost", cf * CFrame.new(0, 2 * s, 0), 4 * s, 0.5 * s, Enum.Material.Wood, t.WoodDark, true)
		for i = 0, 5 do
			local a = i * math.pi / 3
			beam(d, "BasketBar", (cf * CFrame.new(math.cos(a) * 0.6 * s, 3.8 * s, math.sin(a) * 0.6 * s)).Position, (cf * CFrame.new(math.cos(a) * 1.3 * s, 5.4 * s, math.sin(a) * 1.3 * s)).Position, 0.18 * s, Enum.Material.Metal, t.Metal)
		end
		for i = 0, 2 do
			rod(d, "BasketLog", cf * CFrame.new(0, 4.4 * s, 0) * CFrame.Angles(0, i * math.pi / 3, math.rad(20)), 2 * s, 0.4 * s, Enum.Material.Wood, t.Wood)
		end
		bowlY = 4.8 * s
	elseif key == "Yomi" then
		for i = 0, 2 do
			local a = i * math.pi * 2 / 3
			beam(d, "KagaribiLeg", (cf * CFrame.new(math.cos(a) * 1.6 * s, 0, math.sin(a) * 1.6 * s)).Position, (cf * CFrame.new(-math.cos(a) * 0.6 * s, 4.2 * s, -math.sin(a) * 0.6 * s)).Position, 0.3 * s, Enum.Material.Wood, t.WoodDark, true)
		end
		for i = 0, 5 do
			local a = i * math.pi / 3
			beam(d, "KagaribiBar", (cf * CFrame.new(math.cos(a) * 0.7 * s, 3.6 * s, math.sin(a) * 0.7 * s)).Position, (cf * CFrame.new(math.cos(a) * 1.2 * s, 5 * s, math.sin(a) * 1.2 * s)).Position, 0.16 * s, Enum.Material.Metal, t.Metal)
		end
		bowlY = 4.6 * s
	elseif key == "Labyrinth" then
		cyl(d, "BrazierShaft", cf * CFrame.new(0, 1.8 * s, 0), 3.2 * s, 1.1 * s, Enum.Material.SmoothPlastic, t.Cloth, true)
		cyl(d, "BrazierCushion", cf * CFrame.new(0, 3.5 * s, 0), 0.6 * s, 2 * s, Enum.Material.SmoothPlastic, t.Trim)
		cyl(d, "BrazierBowl", cf * CFrame.new(0, 4 * s, 0), 0.8 * s, 3 * s, Enum.Material.Metal, t.Metal, true)
		bowlY = 4.4 * s
	else
		-- Desert: a bronze tripod and a shallow bowl
		for i = 0, 2 do
			local a = i * math.pi * 2 / 3
			beam(d, "TripodLeg", (cf * CFrame.new(math.cos(a) * 1.5 * s, 0, math.sin(a) * 1.5 * s)).Position, (cf * CFrame.new(math.cos(a) * 0.7 * s, 3.8 * s, math.sin(a) * 0.7 * s)).Position, 0.28 * s, Enum.Material.Metal, t.Metal, true)
		end
		cyl(d, "BrazierBowl", cf * CFrame.new(0, 3.9 * s, 0), 0.7 * s, 3 * s, Enum.Material.Metal, t.Metal, true)
		cyl(d, "BrazierCoals", cf * CFrame.new(0, 4.26 * s, 0), 0.1 * s, 2.5 * s, Enum.Material.Slate, rgb(60, 36, 28))
		bowlY = 4.3 * s
	end
	if o.Cold then
		return
	end
	PropKit.Flame(d, cf * CFrame.new(0, bowlY + 0.5 * s, 0), 1.3 * s * (tonumber(o.Fire) or 1), t.Fire, t.Fire2)
	if o.Light ~= false then
		light(ctx, (cf * CFrame.new(0, bowlY + 1.5 * s, 0)).Position, t.Fire, 22 * s, 1.3)
	end
	if o.Solid then
		solid(ctx, cf, 0, 0, 2.6 * s, 2.6 * s, 5 * s)
	end
end

-- A palm-frond sun shade (Desert): four poles, a frame and drooping fronds with thickness, a rug under it.
function B.Shade(ctx, cf, s, options)
	local o = opt(options)
	local t = theme(ctx, cf, o)
	local r = rngAt(cf, 11)
	local d = holder(ctx, false)
	local w, depth, h = 10 * s, 7 * s, 6.4 * s
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			cyl(d, "ShadePost", cf * CFrame.new(x * w / 2, h / 2, z * depth / 2), h + (if z < 0 then 0.6 * s else 0), 0.4 * s, Enum.Material.Wood, t.Wood, true)
		end
		rod(d, "ShadeBeam", cf * CFrame.new(x * w / 2, h + 0.1 * s, 0) * CFrame.Angles(0, math.rad(90), 0), depth + 1 * s, 0.35 * s, Enum.Material.Wood, t.WoodDark)
	end
	-- fronds laid across the frame, each drooping a little past the edges
	local count = 7
	for i = 0, count - 1 do
		local x = -w / 2 + w * (i + 0.5) / count + r:NextNumber(-0.3, 0.3) * s
		local frond = cf * CFrame.new(x, h + 0.45 * s, 0) * CFrame.Angles(math.rad(r:NextNumber(-6, 6)), math.rad(r:NextNumber(-8, 8)), 0)
		local color = if r:NextNumber() < 0.4 then rgb(118, 124, 62) elseif r:NextNumber() < 0.5 then rgb(160, 140, 78) else rgb(176, 150, 92)
		part(d, "Frond", Vector3.new(w / count * 1.35, 0.25 * s, depth * 0.72), frond, Enum.Material.Grass, color, true)
		for _, side in { -1, 1 } do
			part(d, "FrondTip", Vector3.new(w / count * 1.1, 0.2 * s, depth * 0.3), frond * CFrame.new(0, -0.45 * s, side * depth * 0.46) * CFrame.Angles(math.rad(side * 24), 0, 0), Enum.Material.Grass, color:Lerp(rgb(170, 150, 90), 0.3))
		end
	end
	if o.Rug ~= false then
		part(d, "ShadeRug", Vector3.new(w * 0.7, 0.12, depth * 0.7), cf * CFrame.new(0, 0.08, 0), Enum.Material.Fabric, t.Cloth)
		part(d, "ShadeRugBorder", Vector3.new(w * 0.74, 0.1, depth * 0.74), cf * CFrame.new(0, 0.06, 0), Enum.Material.Fabric, t.Cloth2)
	end
end

-- A sandstone obelisk with a gilded pyramidion and incised glyph bands (collision unless dressing).
function B.Obelisk(ctx, cf, s, options)
	local o = opt(options)
	local t = theme(ctx, cf, o)
	local r = rngAt(cf, 13)
	local d = holder(ctx, true)
	local h = (tonumber(o.Height) or 16) * s * r:NextNumber(0.9, 1.1)
	part(d, "ObeliskBase", Vector3.new(4.6, 1.4, 4.6) * s, cf * CFrame.new(0, 0.7 * s, 0), t.StoneMat, t.StoneDark, true)
	-- a tapering shaft: three stacked blocks, each a little narrower
	for i = 0, 2 do
		local w = (2.8 - i * 0.35) * s
		local seg = h / 3
		part(d, "ObeliskShaft", Vector3.new(w, seg + 0.05, w), cf * CFrame.new(0, 1.4 * s + seg * (i + 0.5), 0), t.StoneMat, t.Stone, true)
		part(d, "ObeliskGlyphs", Vector3.new(w * 0.4, seg * 0.8, w + 0.06), cf * CFrame.new(0, 1.4 * s + seg * (i + 0.5), 0), Enum.Material.SmoothPlastic, t.StoneDark)
	end
	pyramid(d, "ObeliskCap", cf * CFrame.new(0, 1.4 * s + h, 0), 1.9 * s, 1.8 * s, Enum.Material.Foil, t.Metal, nil, true)
	if not ctx.DressModel or o.Solid then
		solid(ctx, cf, 0, 0, 3 * s, 3 * s, h)
	end
end

-- Yomi --------------------------------------------------------------------------------------------------------

-- A tree's crown as layered, flattened clumps round and over the branch ends (no three-sphere lollipop): `colors`
-- picked per clump, the crown widest in its lower middle.
local function crown(d: Instance, name: string, r: Random, top: Vector3, radius: number, height: number, colors: { Color3 }, count: number)
	for i = 1, count do
		local a = r:NextNumber(0, math.pi * 2)
		local layer = (i - 1) / math.max(count - 1, 1)
		local spread = radius * (1 - layer * 0.55) * r:NextNumber(0.55, 1)
		local size = Vector3.new(r:NextNumber(0.7, 1) * radius, r:NextNumber(0.5, 0.68) * height, r:NextNumber(0.7, 1) * radius)
		local at = top + Vector3.new(math.cos(a) * spread * 0.6, layer * height * 0.6 - height * 0.1, math.sin(a) * spread * 0.6)
		blob(d, name, size, CFrame.new(at) * CFrame.Angles(math.rad(r:NextNumber(-8, 8)), a, math.rad(r:NextNumber(-8, 8))), Enum.Material.Grass, colors[r:NextInteger(1, #colors)], true)
	end
end

local function branchyTrunk(d: Instance, r: Random, cf: CFrame, height: number, width: number, color: Color3, branches: number): { Vector3 }
	local lean = CFrame.Angles(math.rad(r:NextNumber(-7, 7)), 0, math.rad(r:NextNumber(-7, 7)))
	local trunk = cf * lean * CFrame.new(0, height * 0.35, 0)
	cyl(d, "Trunk", trunk, height * 0.7, width, Enum.Material.Wood, color, true)
	local top = (trunk * CFrame.new(0, height * 0.35, 0)).Position
	local ends = { top }
	for i = 1, branches do
		local a = (i / branches) * math.pi * 2 + r:NextNumber(-0.4, 0.4)
		local length = height * r:NextNumber(0.3, 0.45)
		local from = top - Vector3.new(0, height * r:NextNumber(0.05, 0.2), 0)
		local to = from + Vector3.new(math.cos(a) * length, length * r:NextNumber(0.35, 0.7), math.sin(a) * length)
		beam(d, "Branch", from, to, width * 0.45, Enum.Material.Wood, color)
		table.insert(ends, to)
	end
	return ends
end

-- A cherry in blossom: a dark leaning trunk, spreading branches, a wide crown of pinks.
function B.Sakura(ctx, cf, s, options)
	local r = rngAt(cf, 17)
	local d = holder(ctx, true)
	local height = r:NextNumber(10, 13) * s
	local ends = branchyTrunk(d, r, cf, height, 1.1 * s, rgb(70, 48, 44), 4)
	local pinks = { rgb(242, 188, 204), rgb(226, 156, 182), rgb(250, 214, 224), rgb(214, 140, 168) }
	for _, e in ends do
		crown(d, "Blossom", r, e, 7 * s, 4.6 * s, pinks, 2)
	end
	if not ctx.DressModel then
		solid(ctx, cf, 0, 0, 1.6 * s, 1.6 * s, height)
	end
end

-- An autumn maple (replaces the three-sphere one): a branching trunk and a layered crown of reds, orange and gold.
function B.Maple(ctx, cf, s, options)
	local r = rngAt(cf, 19)
	local d = holder(ctx, true)
	local height = r:NextNumber(10, 13) * s
	local ends = branchyTrunk(d, r, cf, height, 1.1 * s, rgb(86, 56, 42), 4)
	local reds = { rgb(186, 64, 40), rgb(206, 92, 42), rgb(160, 46, 36), rgb(214, 132, 52) }
	for _, e in ends do
		crown(d, "MapleCrown", r, e, 6.6 * s, 4.4 * s, reds, 2)
	end
	if not ctx.DressModel then
		solid(ctx, cf, 0, 0, 1.6 * s, 1.6 * s, height)
	end
end

-- A grave plot: a gorinto (stacked stone elements) or a slab stone on a base, sotoba planks, an incense cup.
function B.Grave(ctx, cf, s, options)
	local t = THEMES.Yomi
	local r = rngAt(cf, 23)
	local d = holder(ctx, false)
	local stone = t.Stone:Lerp(t.StoneDark, r:NextNumber(0, 0.6))
	local tilt = cf * CFrame.Angles(math.rad(r:NextNumber(-5, 5)), r:NextNumber(-0.2, 0.2), math.rad(r:NextNumber(-5, 5)))
	part(d, "GraveBase", Vector3.new(3.4, 0.7, 3) * s, cf * CFrame.new(0, 0.35 * s, 0), t.StoneMat, t.StoneDark, true)
	if r:NextNumber() < 0.5 then
		-- a gorinto: cube, sphere, roof, crescent, jewel
		part(d, "Gorinto", Vector3.new(1.8, 1.4, 1.8) * s, tilt * CFrame.new(0, 1.4 * s, 0), t.StoneMat, stone, true)
		ball(d, "Gorinto", 1.7 * s, tilt * CFrame.new(0, 2.8 * s, 0), t.StoneMat, stone, true)
		pyramid(d, "Gorinto", tilt * CFrame.new(0, 3.5 * s, 0) * CFrame.Angles(0, math.rad(45), 0), 2.2 * s, 0.9 * s, t.StoneMat, stone)
		blob(d, "Gorinto", Vector3.new(0.9, 0.9, 0.9) * s, tilt * CFrame.new(0, 4.7 * s, 0), t.StoneMat, stone)
	else
		part(d, "GraveStone", Vector3.new(1.3, 3.8, 0.9) * s, tilt * CFrame.new(0, 2.6 * s, 0.3 * s), t.StoneMat, stone, true)
		part(d, "GraveCap", Vector3.new(1.5, 0.3, 1.1) * s, tilt * CFrame.new(0, 4.6 * s, 0.3 * s), t.StoneMat, t.StoneDark)
	end
	for i = 1, r:NextInteger(2, 4) do
		local h = r:NextNumber(3.5, 5.5) * s
		part(d, "Sotoba", Vector3.new(0.5, h, 0.12) * s * Vector3.new(1, 1 / s, 1), cf * CFrame.new((i - 2.5) * 0.6 * s, h / 2, 1.6 * s) * CFrame.Angles(math.rad(r:NextNumber(-6, 6)), 0, math.rad(r:NextNumber(-6, 6))), Enum.Material.Wood, rgb(196, 182, 150))
	end
	cyl(d, "Incense", cf * CFrame.new(0, 0.95 * s, -1 * s), 0.5 * s, 0.6 * s, Enum.Material.Metal, t.Metal)
end

-- A five-storey pagoda (Yomi's landmark): a stone base, five tiers that shrink upward, each under deep flared eaves
-- (four wedges round a slab), a bronze sorin spire with rings. About 52 studs at scale 1. Collision: its base.
function B.Pagoda(ctx, cf, s, options)
	local t = THEMES.Yomi
	local d = ctx.Tall
	part(d, "PagodaBase", Vector3.new(20, 2, 20) * s, cf * CFrame.new(0, 1 * s, 0), t.StoneMat, t.StoneDark, true)
	local y = 2 * s
	for i = 0, 4 do
		local w = (13 - i * 1.6) * s
		local h = (i == 0 and 8.5 or 6.4) * s
		part(d, "PagodaWall", Vector3.new(w, h, w), cf * CFrame.new(0, y + h / 2, 0), Enum.Material.Wood, if i % 2 == 0 then rgb(164, 52, 38) else rgb(140, 44, 34), true)
		for k = 0, 3 do
			local face = cf * CFrame.Angles(0, k * math.pi / 2, 0)
			part(d, "PagodaDoor", Vector3.new(w * 0.3, h * 0.6, 0.2 * s), face * CFrame.new(0, y + h * 0.4, -w / 2 - 0.05 * s), Enum.Material.Wood, rgb(70, 30, 26))
			part(d, "PagodaPillar", Vector3.new(0.7 * s, h, 0.7 * s), face * CFrame.new(-0.5 * w, y + h / 2, -w / 2), Enum.Material.Wood, rgb(60, 36, 30))
		end
		part(d, "PagodaRail", Vector3.new(w + 0.6 * s, 0.5 * s, w + 0.6 * s), cf * CFrame.new(0, y + 0.25 * s, 0), Enum.Material.Wood, t.WoodDark)
		y += h
		local eave = w + 4.6 * s
		part(d, "PagodaEaveCore", Vector3.new(w + 1 * s, 0.9 * s, w + 1 * s), cf * CFrame.new(0, y + 0.45 * s, 0), Enum.Material.Slate, t.Stone:Lerp(rgb(40, 44, 52), 0.6), true)
		for k = 0, 3 do
			local side = cf * CFrame.Angles(0, k * math.pi / 2, 0)
			wedge(d, "PagodaEave", Vector3.new(eave, 1.6 * s, (eave - w) / 2 + 0.4 * s), side * CFrame.new(0, y + 0.3 * s, -(w / 2 + (eave - w) / 4)) * CFrame.Angles(0, 0, 0), Enum.Material.Slate, rgb(52, 56, 66), true)
		end
		y += 1.4 * s
	end
	pyramid(d, "PagodaCap", cf * CFrame.new(0, y, 0), 5 * s, 2.6 * s, Enum.Material.Slate, rgb(52, 56, 66), nil, true)
	cyl(d, "PagodaSpire", cf * CFrame.new(0, y + 6 * s, 0), 10 * s, 0.5 * s, Enum.Material.Metal, rgb(150, 120, 60), true)
	for k = 0, 5 do
		cyl(d, "PagodaRing", cf * CFrame.new(0, y + 3 * s + k * 1.2 * s, 0), 0.3 * s, (1.8 - k * 0.15) * s, Enum.Material.Metal, rgb(150, 120, 60))
	end
	solid(ctx, cf, 0, 0, 20 * s, 20 * s, y)
end

-- Asphodel -----------------------------------------------------------------------------------------------------

-- A veiled mourner in pale stone: a tall robed figure on a plinth, head bowed under a veil that falls to her heels
-- behind, hands raised to her face, the robe flaring to the ground in stacked tapers with fold lines. Scale 1 is a
-- little over life-size (about 11 studs); the GiantMourner landmark is the same figure at scale 4.5.
function B.Mourner(ctx, cf, s, options)
	local o = opt(options)
	local t = THEMES.Asphodel
	local big = s > 2
	local d = if big then ctx.Tall else holder(ctx, false)
	local stone, mat = rgb(200, 204, 202), Enum.Material.Limestone
	local shade = rgb(118, 126, 132)
	local r = rngAt(cf, 71)
	part(d, "MournerPlinth", Vector3.new(4.6, 1.4, 4.6) * s, cf * CFrame.new(0, 0.7 * s, 0), mat, t.StoneDark, true)
	part(d, "MournerPlinthCap", Vector3.new(4, 0.4, 4) * s, cf * CFrame.new(0, 1.6 * s, 0), mat, t.Stone, true)
	local base = cf * CFrame.new(0, 1.8 * s, 0) * CFrame.Angles(0, r:NextNumber(-0.3, 0.3), 0)
	-- the robe: a faceted bell of eight sloped panels around a core, flaring to the hem (reads as falling drapery,
	-- not as a stack of drums)
	local y = 6.6 * s
	local rTop, rHem = 0.95 * s, 2.3 * s
	cyl(d, "MournerRobe", base * CFrame.new(0, y / 2, 0), y, rTop * 2, mat, stone, true)
	for i = 0, 7 do
		local a = i * math.pi / 4 + r:NextNumber(-0.06, 0.06)
		local depth = rHem - rTop
		local width = 2 * rHem * math.tan(math.pi / 8) * 1.05
		part(d, "MournerRobe", Vector3.new(width, y, depth), base * CFrame.Angles(0, a, 0) * CFrame.new(0, y / 2, -(rTop + depth / 2)), mat, if i % 2 == 0 then stone else stone:Lerp(shade, 0.35), true, "WedgePart")
	end
	-- the shoulders bowed forward (-Z), the veiled head lower still
	local chest = base * CFrame.new(0, y + 1.2 * s, -0.2 * s) * CFrame.Angles(math.rad(-14), 0, 0)
	blob(d, "MournerShoulders", Vector3.new(3, 2.6, 2.2) * s, chest, mat, stone, true)
	local head = chest * CFrame.new(0, 1.9 * s, -0.7 * s) * CFrame.Angles(math.rad(-30), 0, 0)
	blob(d, "MournerHead", Vector3.new(1.5, 1.9, 1.6) * s, head, mat, stone, true)
	-- the veil: a hood over the head running into a long fall down the back to the hem
	blob(d, "MournerVeil", Vector3.new(2.4, 2.8, 2.5) * s, head * CFrame.new(0, 0.3 * s, 0.3 * s), mat, shade, true)
	part(d, "MournerHood", Vector3.new(2.2 * s, 1.4 * s, 1.6 * s), head * CFrame.new(0, 1.2 * s, -0.2 * s) * CFrame.Angles(0, math.pi, 0), mat, shade, true, "WedgePart")
	part(d, "MournerVeilFall", Vector3.new(3.2 * s, y + 3 * s, 1.4 * s), base * CFrame.new(0, (y + 3 * s) / 2, 1.2 * s) * CFrame.Angles(0, math.pi, 0), mat, shade, true, "WedgePart")
	-- the forearms raised to the veiled face
	for _, side in { -1, 1 } do
		local elbow = (chest * CFrame.new(side * 1.35 * s, -0.8 * s, -0.6 * s)).Position
		local hand = (head * CFrame.new(side * 0.4 * s, -0.4 * s, -1 * s)).Position
		beam(d, "MournerArm", (chest * CFrame.new(side * 1.3 * s, 0.6 * s, 0)).Position, elbow, 0.75 * s, mat, stone)
		beam(d, "MournerArm", elbow, hand, 0.65 * s, mat, stone)
	end
	if big then
		solid(ctx, cf, 0, 0, 4.6 * s, 4.6 * s, 10 * s)
	elseif not ctx.DressModel or o.Solid then
		solid(ctx, cf, 0, 0, 4.6 * s, 4.6 * s, 4 * s)
	end
end

function B.GiantMourner(ctx, cf, s, options)
	B.Mourner(ctx, cf, s * 4.5, options)
end

-- A bed of asphodels: grey-green blades and pale star blooms on tall stems (cheap: few parts, read as a clump).
function B.Asphodels(ctx, cf, s, options)
	local r = rngAt(cf, 29)
	local d = holder(ctx, false)
	local leaf, petal = rgb(118, 136, 120), rgb(232, 230, 218)
	blob(d, "AsphodelLeaves", Vector3.new(3.4, 1.2, 3) * s, cf * CFrame.new(0, 0.4 * s, 0) * CFrame.Angles(0, r:NextNumber(0, 6), 0), Enum.Material.Grass, leaf)
	for _ = 1, r:NextInteger(4, 6) do
		local h = r:NextNumber(2.4, 3.8) * s
		local base = cf * CFrame.new(r:NextNumber(-1.3, 1.3) * s, 0, r:NextNumber(-1.3, 1.3) * s) * CFrame.Angles(math.rad(r:NextNumber(-10, 10)), 0, math.rad(r:NextNumber(-10, 10)))
		part(d, "AsphodelStem", Vector3.new(0.16, h, 0.16), base * CFrame.new(0, h / 2, 0), Enum.Material.Grass, leaf)
		blob(d, "AsphodelBloom", Vector3.new(0.6, 1.2, 0.6) * s, base * CFrame.new(0, h - 0.2 * s, 0), Enum.Material.SmoothPlastic, petal)
	end
end

-- A ferry post: a tall dark mooring pole with a cross-arm, a hanging soul-lamp and a coil of rope at its foot.
function B.FerryPost(ctx, cf, s, options)
	local o = opt(options)
	local t = THEMES.Asphodel
	local d = holder(ctx, false)
	cyl(d, "FerryPole", cf * CFrame.new(0, 5 * s, 0), 10 * s, 0.7 * s, Enum.Material.Wood, rgb(60, 58, 58), true)
	part(d, "FerryArm", Vector3.new(0.4, 0.4, 2.8) * s, cf * CFrame.new(0, 9.4 * s, -1.1 * s), Enum.Material.Wood, rgb(60, 58, 58))
	beam(d, "FerryCord", (cf * CFrame.new(0, 9.2 * s, -2.3 * s)).Position, (cf * CFrame.new(0, 7.6 * s, -2.3 * s)).Position, 0.08 * s, Enum.Material.Fabric, rgb(150, 140, 120))
	part(d, "FerryLampCage", Vector3.new(1, 1.3, 1) * s, cf * CFrame.new(0, 7 * s, -2.3 * s), Enum.Material.Metal, rgb(70, 74, 78))
	blob(d, "FerryLamp", Vector3.new(0.7, 0.9, 0.7) * s, cf * CFrame.new(0, 7 * s, -2.3 * s), Enum.Material.Neon, t.Fire, false, 0.3)
	cyl(d, "FerryRope", cf * CFrame.new(0.9 * s, 0.3 * s, 0.6 * s), 0.5 * s, 1.8 * s, Enum.Material.Fabric, rgb(150, 140, 120))
	if o.Light then
		light(ctx, (cf * CFrame.new(0, 7 * s, -2.3 * s)).Position, t.Fire, 16 * s, 0.9)
	end
end

-- Olympus -------------------------------------------------------------------------------------------------------

-- An Ionic column: base, a fluted shaft, a capital with two scrolled volutes and an abacus. Options: Height (14).
function B.IonicColumn(ctx, cf, s, options)
	local o = opt(options)
	local t = theme(ctx, cf, o)
	local h = (tonumber(o.Height) or 14) * s
	local d = holder(ctx, h > 8)
	local marble, light2, shade = Enum.Material.Marble, t.Stone, t.StoneDark
	part(d, "IonicPlinth", Vector3.new(3.8, 0.6, 3.8) * s, cf * CFrame.new(0, 0.3 * s, 0), marble, shade, true)
	cyl(d, "IonicTorus", cf * CFrame.new(0, 0.85 * s, 0), 0.5 * s, 3.2 * s, marble, light2)
	cyl(d, "IonicShaft", cf * CFrame.new(0, 1.1 * s + h / 2, 0), h, 2.4 * s, marble, light2, true)
	for i = 0, 5 do
		local a = i * math.pi / 3
		part(d, "IonicFlute", Vector3.new(0.25 * s, h * 0.92, 0.25 * s), cf * CFrame.new(math.cos(a) * 1.14 * s, 1.1 * s + h / 2, math.sin(a) * 1.14 * s), marble, shade)
	end
	local top = 1.1 * s + h
	part(d, "IonicEchinus", Vector3.new(2.8, 0.6, 2.8) * s, cf * CFrame.new(0, top + 0.3 * s, 0), marble, light2)
	for _, side in { -1, 1 } do
		rod(d, "IonicVolute", cf * CFrame.new(side * 1.5 * s, top + 0.75 * s, 0) * CFrame.Angles(0, math.rad(90), 0), 2.8 * s, 1.2 * s, marble, light2)
	end
	part(d, "IonicAbacus", Vector3.new(3.6, 0.5, 3) * s, cf * CFrame.new(0, top + 1.45 * s, 0), marble, shade, true)
	if not ctx.DressModel or o.Solid then
		solid(ctx, cf, 0, 0, 3 * s, 3 * s, top + 1.7 * s)
	end
end

-- An anvil on a stump block, a hammer leaning on it, tongs on the ground.
function B.Anvil(ctx, cf, s, options)
	local d = holder(ctx, false)
	local iron, iron2 = rgb(56, 54, 60), rgb(74, 72, 80)
	cyl(d, "AnvilStump", cf * CFrame.new(0, 1.1 * s, 0), 2.2 * s, 2.6 * s, Enum.Material.Wood, rgb(92, 64, 44), true)
	part(d, "AnvilWaist", Vector3.new(1.4, 1, 1.2) * s, cf * CFrame.new(0, 2.7 * s, 0), Enum.Material.Metal, iron, true)
	part(d, "AnvilFace", Vector3.new(3.4, 0.9, 1.5) * s, cf * CFrame.new(-0.3 * s, 3.6 * s, 0), Enum.Material.Metal, iron2, true)
	wedge(d, "AnvilHorn", Vector3.new(1.3, 0.9, 1.6) * s, cf * CFrame.new(2.1 * s, 3.6 * s, 0) * CFrame.Angles(0, math.rad(-90), 0), Enum.Material.Metal, iron2)
	beam(d, "HammerHaft", (cf * CFrame.new(-1.8 * s, 0, 1.3 * s)).Position, (cf * CFrame.new(-1.2 * s, 3.4 * s, 1 * s)).Position, 0.25 * s, Enum.Material.Wood, rgb(110, 76, 48))
	part(d, "HammerHead", Vector3.new(1.1, 0.7, 0.7) * s, cf * CFrame.new(-1.2 * s, 3.5 * s, 1 * s), Enum.Material.Metal, iron)
	if not ctx.DressModel then
		solid(ctx, cf, 0, 0, 3 * s, 2.6 * s, 4 * s)
	end
end

-- Chains: a sagging chain between two iron rings on posts, along local X. Options: Length (14), Posts = false.
function B.Chains(ctx, cf, s, options)
	local o = opt(options)
	local t = theme(ctx, cf, o)
	local d = holder(ctx, false)
	local length = (tonumber(o.Length) or 14) * s
	local h = (tonumber(o.Height) or 4) * s
	if o.Posts ~= false then
		for _, side in { -1, 1 } do
			cyl(d, "ChainPost", cf * CFrame.new(side * length / 2, h / 2, 0), h, 0.8 * s, Enum.Material.Metal, t.Metal, true)
			wedge(d, "ChainPostSpike", Vector3.new(0.7, 1, 0.7) * s, cf * CFrame.new(side * length / 2, h + 0.5 * s, 0), Enum.Material.Metal, t.Metal)
		end
	end
	chain(d, "Chain", (cf * CFrame.new(-length / 2, h * 0.85, 0)).Position, (cf * CFrame.new(length / 2, h * 0.85, 0)).Position, 0.9 * s, math.min(length * 0.18, h * 0.6), rgb(64, 60, 66))
	if o.Solid then
		for _, side in { -1, 1 } do
			solid(ctx, cf, side * length / 2, 0, 1, 1, h)
		end
	end
end

-- Frostveil -----------------------------------------------------------------------------------------------------

-- A pine (replaces the stacked ellipsoid "beehive"): a trunk under four tiers of faceted needles (square pyramids
-- turned against each other), the upper tiers dusted with snow on their north faces. Collision as the old one.
function B.Pine(ctx, cf, s, options)
	local r = rngAt(cf, 31)
	local d = holder(ctx, true)
	s *= r:NextNumber(0.85, 1.15)
	local snowy = (ctx.Zone and ctx.Zone.Id == "Frostveil")
	local needles, needlesDark = rgb(46, 76, 60), rgb(32, 56, 46)
	local snow = rgb(226, 234, 242)
	cyl(d, "PineTrunk", cf * CFrame.new(0, 3 * s, 0), 6 * s, 1.1 * s, Enum.Material.Wood, rgb(82, 58, 44), true)
	local y = 3.2 * s
	local turn = r:NextNumber(0, math.pi / 2)
	for k = 0, 3 do
		local w = (11 - k * 2.4) * s * r:NextNumber(0.92, 1.08)
		local h = (7.2 - k * 0.9) * s
		local tier = cf * CFrame.new(r:NextNumber(-0.3, 0.3) * s, y, r:NextNumber(-0.3, 0.3) * s) * CFrame.Angles(0, turn + k * math.rad(37) + r:NextNumber(-0.2, 0.2), 0)
		local second = if snowy and k >= 1 then snow else needlesDark
		pyramid(d, "PineTier", tier, w, h, Enum.Material.Grass, if k % 2 == 0 then needles else needlesDark, second, true)
		y += h * 0.52
	end
	if not ctx.DressModel then
		solid(ctx, cf, 0, 0, 2 * s, 2 * s, 20 * s)
	end
end

-- A carved post: a log with painted bands and a dragon head on top (Norse town dressing).
function B.CarvedPost(ctx, cf, s, options)
	local t = THEMES.Frostveil
	local r = rngAt(cf, 37)
	local d = holder(ctx, true)
	local h = r:NextNumber(9, 12) * s
	cyl(d, "PostLog", cf * CFrame.new(0, h / 2, 0), h, 1.3 * s, Enum.Material.Wood, t.Wood, true)
	for k = 1, 3 do
		cyl(d, "PostBand", cf * CFrame.new(0, h * (0.35 + k * 0.15), 0), 0.5 * s, 1.42 * s, Enum.Material.SmoothPlastic, if k % 2 == 0 then t.Cloth else t.Trim)
	end
	local head = cf * CFrame.new(0, h + 0.6 * s, 0) * CFrame.Angles(0, r:NextNumber(0, 6.28), 0)
	blob(d, "PostHead", Vector3.new(1.4, 1.6, 2.6) * s, head * CFrame.new(0, 0, -0.6 * s), Enum.Material.Wood, t.WoodDark, true)
	wedge(d, "PostJaw", Vector3.new(1, 0.6, 1.6) * s, head * CFrame.new(0, -0.5 * s, -1.8 * s), Enum.Material.Wood, t.WoodDark)
	for _, side in { -1, 1 } do
		wedge(d, "PostHorn", Vector3.new(0.3, 1.4, 0.8) * s, head * CFrame.new(side * 0.5 * s, 1.1 * s, 0.2 * s) * CFrame.Angles(math.rad(-30), 0, 0), Enum.Material.Wood, t.Trim)
	end
	if not ctx.DressModel then
		solid(ctx, cf, 0, 0, 1.6 * s, 1.6 * s, h)
	end
end

-- A fur-drying rack: an A-frame with a cross-pole and hides hanging off it.
function B.FurRack(ctx, cf, s, options)
	local t = THEMES.Frostveil
	local r = rngAt(cf, 41)
	local d = holder(ctx, false)
	for _, x in { -2.6, 2.6 } do
		for _, z in { -1, 1 } do
			beam(d, "RackLeg", (cf * CFrame.new(x * s, 0, z * 1.2 * s)).Position, (cf * CFrame.new(x * s, 4.6 * s, 0)).Position, 0.3 * s, Enum.Material.Wood, t.Wood)
		end
	end
	rod(d, "RackPole", cf * CFrame.new(0, 4.5 * s, 0), 6 * s, 0.35 * s, Enum.Material.Wood, t.WoodDark)
	for i = 1, r:NextInteger(2, 3) do
		local x = (i - 2) * 1.8 * s
		local color = ({ rgb(124, 96, 70), rgb(206, 198, 186), rgb(92, 74, 60) })[r:NextInteger(1, 3)]
		part(d, "Hide", Vector3.new(1.7, 3.2, 0.15) * s, cf * CFrame.new(x, 2.9 * s, -0.25 * s) * CFrame.Angles(math.rad(r:NextNumber(-6, 6)), 0, math.rad(r:NextNumber(-5, 5))), Enum.Material.Fabric, color, true)
	end
end

-- The Frostveil landmark: the frozen skeleton of a jotun lying on its belly, spine along local Z arching over the snow,
-- its ribs curving down from the spine to the ground on both sides, its horned skull at the -Z end. About 70 studs
-- long and 16 high at scale 1. Collision: the skull, the spine's footing and the rib tips.
function B.FrostGiant(ctx, cf, s, options)
	local d = ctx.Tall
	local bone, boneDark = rgb(204, 190, 162), rgb(164, 150, 126)
	local ice = rgb(170, 214, 240)
	local function spineY(z: number): number
		return (10 + math.cos(z / 26 * math.pi * 0.5) * 4) * s
	end
	-- the spine: vertebrae with spines standing up off them
	for k = 0, 11 do
		local z = (-22 + k * 4.2) * s
		local y = spineY(z / s)
		blob(d, "JotunVertebra", Vector3.new(3.2, 2.6, 3.6) * s, cf * CFrame.new(0, y, z), Enum.Material.SmoothPlastic, if k % 2 == 0 then bone else boneDark, true)
		part(d, "JotunSpinous", Vector3.new(0.9, 3.2, 1.6) * s, cf * CFrame.new(0, y + 2.4 * s, z + 0.6 * s) * CFrame.Angles(math.rad(-20), 0, 0), Enum.Material.SmoothPlastic, bone, true, "WedgePart")
	end
	-- the ribs: three segments each side curving out and down to the snow
	for k = 0, 6 do
		local z = (-14 + k * 5) * s
		local span = (13 - math.abs(k - 2.5) * 1.5) * s
		local top = spineY(z / s)
		for _, side in { -1, 1 } do
			local p0 = (cf * CFrame.new(side * 1.4 * s, top, z)).Position
			local p1 = (cf * CFrame.new(side * span * 0.6, top - 0.5 * s, z + 1 * s)).Position
			local p2 = (cf * CFrame.new(side * span * 0.95, top * 0.5, z + 1.8 * s)).Position
			local p3 = (cf * CFrame.new(side * span * 0.88, 0, z + 2.2 * s)).Position
			beam(d, "JotunRib", p0, p1, 1.4 * s, Enum.Material.SmoothPlastic, bone, true)
			beam(d, "JotunRib", p1, p2, 1.2 * s, Enum.Material.SmoothPlastic, bone, true)
			beam(d, "JotunRib", p2, p3, 1 * s, Enum.Material.SmoothPlastic, boneDark, true)
			solid(ctx, cf, side * span * 0.88, z + 2.2 * s, 2.4 * s, 2.4 * s, 5 * s)
		end
	end
	-- the skull, resting on its jaw, with curling horns and ice in its eye sockets
	local skull = cf * CFrame.new(0, 5 * s, -30 * s) * CFrame.Angles(math.rad(-8), math.rad(12), math.rad(4))
	blob(d, "JotunSkull", Vector3.new(10, 8.5, 12) * s, skull, Enum.Material.SmoothPlastic, bone, true)
	part(d, "JotunSnout", Vector3.new(7, 4, 7) * s, skull * CFrame.new(0, -1.4 * s, -6 * s), Enum.Material.SmoothPlastic, bone, true)
	part(d, "JotunJaw", Vector3.new(7.4, 1.6, 10) * s, skull * CFrame.new(0, -4.2 * s, -3.4 * s), Enum.Material.SmoothPlastic, boneDark, true)
	for i = -2, 2 do
		part(d, "JotunTooth", Vector3.new(0.7, 1.6, 0.7) * s, skull * CFrame.new(i * 1.3 * s, -3 * s, -9.2 * s), Enum.Material.SmoothPlastic, bone, false, "WedgePart")
	end
	for _, side in { -1, 1 } do
		blob(d, "JotunEye", Vector3.new(2.4, 2, 1) * s, skull * CFrame.new(side * 2.4 * s, 1.4 * s, -5.4 * s), Enum.Material.Glass, ice, false, 0.15)
		local h0 = (skull * CFrame.new(side * 4 * s, 3 * s, 0)).Position
		local h1 = (skull * CFrame.new(side * 9 * s, 7 * s, 3 * s)).Position
		local h2 = (skull * CFrame.new(side * 11 * s, 4 * s, 8 * s)).Position
		local h3 = (skull * CFrame.new(side * 9.5 * s, 1 * s, 10 * s)).Position
		beam(d, "JotunHorn", h0, h1, 2.2 * s, Enum.Material.SmoothPlastic, boneDark, true)
		beam(d, "JotunHorn", h1, h2, 1.6 * s, Enum.Material.SmoothPlastic, boneDark, true)
		beam(d, "JotunHorn", h2, h3, 1 * s, Enum.Material.SmoothPlastic, boneDark, true)
	end
	-- snow lying on the spine and the skull, a low drift under the ribs
	for k = 0, 3 do
		local z = (-18 + k * 11) * s
		part(d, "JotunSnow", Vector3.new(2.8, 0.5, 4) * s, cf * CFrame.new(0, spineY(z / s) + 1.3 * s, z), Enum.Material.Snow, rgb(236, 240, 246))
	end
	blob(d, "JotunSkullSnow", Vector3.new(7, 1.4, 8) * s, skull * CFrame.new(0, 4 * s, 1 * s), Enum.Material.Snow, rgb(236, 240, 246))
	blob(d, "JotunDrift", Vector3.new(16, 2.2, 36) * s, cf * CFrame.new(0, 0, 2 * s), Enum.Material.Snow, rgb(226, 232, 240))
	solid(ctx, cf, 0, -30 * s, 11 * s, 14 * s, 9 * s)
	solid(ctx, cf, 0, 0, 5 * s, 44 * s, 6 * s)
end

-- Labyrinth -----------------------------------------------------------------------------------------------------

-- A fresco wall: a low plaster wall painted with a red frieze, blue waves and leaping dolphins, a black base band.
-- Along local X, facing -Z. Options: Length (12).
function B.Fresco(ctx, cf, s, options)
	local o = opt(options)
	local t = THEMES.Labyrinth
	local r = rngAt(cf, 43)
	local d = holder(ctx, false)
	local length = (tonumber(o.Length) or 12) * s
	local h = 5.5 * s
	part(d, "FrescoWall", Vector3.new(length, h, 1.4 * s), cf * CFrame.new(0, h / 2, 0), Enum.Material.Plaster, t.Stone, true)
	part(d, "FrescoBase", Vector3.new(length + 0.1, 1 * s, 1.5 * s), cf * CFrame.new(0, 0.5 * s, 0), Enum.Material.SmoothPlastic, t.Trim)
	part(d, "FrescoFrieze", Vector3.new(length + 0.1, 0.7 * s, 1.5 * s), cf * CFrame.new(0, h - 0.6 * s, 0), Enum.Material.SmoothPlastic, t.Cloth)
	part(d, "FrescoSea", Vector3.new(length * 0.94, 1.6 * s, 0.1), cf * CFrame.new(0, 1.9 * s, -0.72 * s), Enum.Material.SmoothPlastic, rgb(84, 140, 186))
	for i = 1, math.max(math.floor(length / (4 * s)), 1) do
		local x = -length / 2 + (i - 0.5) * (length / math.max(math.floor(length / (4 * s)), 1))
		blob(d, "FrescoDolphin", Vector3.new(2.4, 0.9, 0.12) * s, cf * CFrame.new(x, 3.3 * s + r:NextNumber(-0.3, 0.3) * s, -0.74 * s) * CFrame.Angles(0, 0, math.rad(r:NextNumber(-20, 20))), Enum.Material.SmoothPlastic, rgb(52, 96, 150))
	end
	part(d, "FrescoCoping", Vector3.new(length + 0.4 * s, 0.4 * s, 1.8 * s), cf * CFrame.new(0, h + 0.2 * s, 0), Enum.Material.Limestone, t.StoneDark)
	solid(ctx, cf, 0, 0, length, 1.6 * s, h)
end

-- The Cretan labyrinth inlaid in the Heart's floor: seven concentric circuits of low dark-stone kerbs round a
-- centre, joined by the classic turns, with the mouth to the south (+Z). Knee-high and non-colliding: the court stays
-- an open arena for the world bosses, but the maze reads from the camera. Options: Radius (96), Rings (7).
function B.CretanMaze(ctx, cf, s, options)
	local o = opt(options)
	local d = ctx.Decor
	local outer = (tonumber(o.Radius) or 96) * s
	local rings = tonumber(o.Rings) or 7
	local inner = outer * 0.22
	local step = (outer - inner) / rings
	local kerb, kerbTop = rgb(120, 104, 86), rgb(150, 132, 108)
	local mouth = math.rad(90) -- +Z (the camera side)
	local function arc(radius: number, a0: number, a1: number)
		local length = radius * math.abs(a1 - a0)
		local n = math.max(math.floor(length / (9 * s)), 1)
		for i = 0, n - 1 do
			local a = a0 + (a1 - a0) * (i + 0.5) / n
			local seg = radius * math.abs(a1 - a0) / n + 0.6 * s
			local at = cf * CFrame.new(math.cos(a) * radius, 0.45 * s, math.sin(a) * radius) * CFrame.Angles(0, -a, 0)
			part(d, "MazeKerb", Vector3.new(1.8 * s, 1 * s, seg), at, Enum.Material.Slate, if i % 2 == 0 then kerb else kerbTop)
		end
	end
	local function spoke(a: number, r0: number, r1: number)
		local p0 = cf * CFrame.new(math.cos(a) * r0, 0, math.sin(a) * r0)
		local p1 = cf * CFrame.new(math.cos(a) * r1, 0, math.sin(a) * r1)
		local mid = (p0.Position + p1.Position) / 2
		local look = CFrame.lookAt(mid, p1.Position) * CFrame.new(0, 0.45 * s, 0)
		part(d, "MazeKerb", Vector3.new(1.6 * s, 0.9 * s, (r1 - r0) + 1.2 * s), look, Enum.Material.Slate, kerb)
	end
	-- each circuit is a ring broken by a gap; gaps alternate side so the path winds (a meander, Cretan in spirit)
	for k = 0, rings do
		local radius = inner + k * step
		local gapHalf = math.rad(9) * (outer / math.max(radius, 1)) ^ 0.5
		local gapAt = if k == rings then mouth elseif k % 2 == 0 then mouth else mouth + math.pi
		if k == 0 then
			gapAt = mouth + math.pi
		end
		arc(radius, gapAt + gapHalf, gapAt + 2 * math.pi - gapHalf)
		-- a wall across the corridor beside every gap turns walkers back the other way
		if k < rings then
			spoke(gapAt + gapHalf + math.rad(4) * (outer / math.max(radius, 1)) ^ 0.5, radius, radius + step)
		end
	end
	-- the centre: a raised labrys dais
	cyl(d, "MazeCentre", cf * CFrame.new(0, 0.3 * s, 0), 0.6 * s, inner * 1.3, Enum.Material.Limestone, rgb(184, 166, 136))
end

-- Gehenna / Pandemonium -----------------------------------------------------------------------------------------

-- A hanging cage: a gibbet-arm post and a barred iron cage with bones (or a ground cage). Options: Ground.
function B.Cage(ctx, cf, s, options)
	local o = opt(options)
	local t = theme(ctx, cf, o)
	local d = holder(ctx, true)
	local iron = t.Metal
	local at = cf * CFrame.new(0, (if o.Ground then 0 else 4) * s, 0)
	if not o.Ground then
		cyl(d, "CagePost", cf * CFrame.new(-3.2 * s, 6 * s, 0), 12 * s, 0.8 * s, Enum.Material.Metal, iron, true)
		part(d, "CageArm", Vector3.new(4.2, 0.6, 0.6) * s, cf * CFrame.new(-1.3 * s, 11.6 * s, 0), Enum.Material.Metal, iron)
		chain(d, "CageChain", (cf * CFrame.new(0, 11.4 * s, 0)).Position, (at * CFrame.new(0, 5.2 * s, 0)).Position, 0.6 * s, 0.1, rgb(64, 60, 66))
	end
	cyl(d, "CageFloor", at * CFrame.new(0, 0.2 * s, 0), 0.4 * s, 3.6 * s, Enum.Material.Metal, iron, true)
	cyl(d, "CageTop", at * CFrame.new(0, 4.8 * s, 0), 0.4 * s, 3.6 * s, Enum.Material.Metal, iron, true)
	for i = 0, 7 do
		local a = i * math.pi / 4
		part(d, "CageBar", Vector3.new(0.22, 4.6, 0.22) * s, at * CFrame.new(math.cos(a) * 1.65 * s, 2.5 * s, math.sin(a) * 1.65 * s), Enum.Material.Metal, iron, true)
	end
	ball(d, "CageSkull", 0.9 * s, at * CFrame.new(0.3 * s, 0.9 * s, 0.2 * s), Enum.Material.SmoothPlastic, rgb(206, 196, 172))
	if not ctx.DressModel or o.Solid then
		solid(ctx, cf, 0, 0, 3.6 * s, 3.6 * s, 6 * s)
	end
end

-- Iron stakes: a cluster of black spikes driven into the ground, a skull on one.
function B.Spikes(ctx, cf, s, options)
	local t = theme(ctx, cf, options)
	local r = rngAt(cf, 47)
	local d = holder(ctx, false)
	for i = 1, r:NextInteger(4, 6) do
		local h = r:NextNumber(3, 6) * s
		local base = cf * CFrame.new(r:NextNumber(-2.2, 2.2) * s, 0, r:NextNumber(-2.2, 2.2) * s) * CFrame.Angles(math.rad(r:NextNumber(-14, 14)), r:NextNumber(0, 6), math.rad(r:NextNumber(-14, 14)))
		pyramid(d, "Spike", base, r:NextNumber(0.6, 1) * s, h, Enum.Material.Metal, t.Metal, t.StoneDark, true)
		if i == 1 then
			ball(d, "SpikeSkull", 1 * s, base * CFrame.new(0, h * 0.7, 0), Enum.Material.SmoothPlastic, rgb(206, 196, 172))
		end
	end
end

-- A heap of the fallen: shields, broken spears, helms and bones (Field of Thrones, Titan's Grave).
function B.BonePile(ctx, cf, s, options)
	local t = theme(ctx, cf, options)
	local r = rngAt(cf, 53)
	local d = holder(ctx, false)
	local bone = rgb(206, 196, 172)
	for _ = 1, r:NextInteger(3, 5) do
		local a, dist = r:NextNumber(0, 6.28), r:NextNumber(0, 3) * s
		local at = cf * CFrame.new(math.cos(a) * dist, 0, math.sin(a) * dist)
		local roll = r:NextNumber()
		if roll < 0.3 then
			ball(d, "PileSkull", 1.1 * s, at * CFrame.new(0, 0.5 * s, 0), Enum.Material.SmoothPlastic, bone)
		elseif roll < 0.55 then
			rod(d, "PileShield", at * CFrame.new(0, 0.3 * s, 0) * CFrame.Angles(0, r:NextNumber(0, 6), math.rad(80 + r:NextNumber(-10, 10))), 0.3 * s, 2.6 * s, Enum.Material.Metal, t.Metal, true)
		elseif roll < 0.8 then
			local from = (at * CFrame.new(0, 0, 0)).Position
			beam(d, "PileSpear", from, from + Vector3.new(r:NextNumber(-2, 2), r:NextNumber(2.5, 4), r:NextNumber(-2, 2)) * s, 0.22 * s, Enum.Material.Wood, t.WoodDark)
		else
			rod(d, "PileBone", at * CFrame.new(0, 0.2 * s, 0) * CFrame.Angles(0, r:NextNumber(0, 6), 0), r:NextNumber(1.6, 2.6) * s, 0.35 * s, Enum.Material.SmoothPlastic, bone)
		end
	end
end

-- A ruined throne for the Field of Thrones: a stepped dais, a seat with a cracked, leaning back, scattered
-- blocks and one fallen finial. Bigger than DukeThrone (about 24 studs) so the ring reads from the camera.
function B.ThroneRuin(ctx, cf, s, options)
	local t = THEMES.Gehenna
	local r = rngAt(cf, 59)
	local d = ctx.Tall
	local stone, dark, brass = rgb(74, 62, 64), rgb(44, 36, 40), rgb(150, 104, 56)
	part(d, "RuinDais", Vector3.new(16, 1.4, 13) * s, cf * CFrame.new(0, 0.7 * s, 0), Enum.Material.Basalt, dark, true)
	part(d, "RuinStep", Vector3.new(12, 1.2, 10) * s, cf * CFrame.new(0, 2 * s, -0.5 * s), Enum.Material.Basalt, stone, true)
	part(d, "RuinSeat", Vector3.new(8, 3, 6) * s, cf * CFrame.new(0, 4.1 * s, -1 * s), Enum.Material.Basalt, stone, true)
	local lean = math.rad(r:NextNumber(-10, 10))
	local back = cf * CFrame.new(0, 5.6 * s, -4 * s) * CFrame.Angles(math.rad(-6), 0, lean)
	part(d, "RuinBack", Vector3.new(9, 13, 2.2) * s, back * CFrame.new(0, 6.5 * s, 0), Enum.Material.Basalt, stone, true)
	-- a broken top: a wedge where the crest snapped off
	wedge(d, "RuinCrest", Vector3.new(9, 3, 2.2) * s, back * CFrame.new(0, 14.5 * s, 0) * CFrame.Angles(0, if r:NextNumber() < 0.5 then 0 else math.pi, 0), Enum.Material.Basalt, stone, true)
	for _, side in { -1, 1 } do
		part(d, "RuinArm", Vector3.new(1.6, 3, 6) * s, cf * CFrame.new(side * 4.6 * s, 6.2 * s, -1 * s), Enum.Material.Metal, brass, true)
		wedge(d, "RuinHorn", Vector3.new(1.6, 6, 2) * s, back * CFrame.new(side * 5.2 * s, 11 * s, 0) * CFrame.Angles(0, 0, math.rad(side * -20)), Enum.Material.Metal, brass, true)
	end
	part(d, "RuinCloth", Vector3.new(4, 7, 0.15) * s, back * CFrame.new(0, 5 * s, -1.2 * s), Enum.Material.Fabric, t.Cloth)
	for _ = 1, 3 do
		part(d, "RuinBlock", Vector3.new(r:NextNumber(2, 4), r:NextNumber(1.4, 2.4), r:NextNumber(2, 3.4)) * s, cf * CFrame.new(r:NextNumber(-9, 9) * s, 0.9 * s, r:NextNumber(3, 8) * s) * CFrame.Angles(r:NextNumber(-0.3, 0.3), r:NextNumber(0, 3), r:NextNumber(-0.3, 0.3)), Enum.Material.Basalt, stone, true)
	end
	solid(ctx, cf, 0, -1 * s, 14 * s, 10 * s, 16 * s)
end

-- The Pandemonium landmark: a fallen angel in black stone, kneeling on a broken plinth, wings half-spread and
-- shattered, a chain from its wrist to the ground. About 40 studs at scale 1.
function B.FallenAngel(ctx, cf, s, options)
	local d = ctx.Tall
	local stone, dark = rgb(92, 84, 102), rgb(56, 50, 64)
	part(d, "AngelPlinth", Vector3.new(16, 3, 14) * s, cf * CFrame.new(0, 1.5 * s, 0) * CFrame.Angles(0, 0, math.rad(3)), Enum.Material.Slate, dark, true)
	local base = cf * CFrame.new(0, 3 * s, 0)
	blob(d, "AngelLegs", Vector3.new(8, 5, 9) * s, base * CFrame.new(0, 2.4 * s, 1 * s), Enum.Material.Slate, stone, true)
	blob(d, "AngelBody", Vector3.new(6, 11, 4.6) * s, base * CFrame.new(0, 9 * s, 0) * CFrame.Angles(math.rad(-14), 0, 0), Enum.Material.Slate, stone, true)
	blob(d, "AngelHead", Vector3.new(2.8, 3.4, 3) * s, base * CFrame.new(0, 15.6 * s, -2.2 * s) * CFrame.Angles(math.rad(-34), 0, 0), Enum.Material.Slate, stone, true)
	-- wings: feather slabs fanned up and back, the left one snapped short
	for _, side in { -1, 1 } do
		local root = base * CFrame.new(side * 2 * s, 12 * s, 1.6 * s)
		local feathers = if side < 0 then 3 else 6
		for k = 0, feathers - 1 do
			local a = math.rad(20 + k * 14)
			local len = (12 - k * 0.8) * s
			local f = root * CFrame.Angles(0, side * math.rad(25), side * -a) * CFrame.new(side * len / 2, 0, 0)
			part(d, "AngelWing", Vector3.new(len, 2.2 * s, 0.6 * s), f, Enum.Material.Slate, if k % 2 == 0 then stone else dark, true)
		end
	end
	for _, side in { -1, 1 } do
		beam(d, "AngelArm", (base * CFrame.new(side * 3 * s, 12.5 * s, -1 * s)).Position, (base * CFrame.new(side * 3.8 * s, 6 * s, -3.4 * s)).Position, 1.5 * s, Enum.Material.Slate, stone, true)
	end
	chain(d, "AngelChain", (base * CFrame.new(3.8 * s, 6 * s, -3.4 * s)).Position, (cf * CFrame.new(10 * s, 0.4, -8 * s)).Position, 1.1 * s, 2 * s, rgb(70, 66, 78))
	part(d, "AngelShard", Vector3.new(5, 1.2, 3) * s, cf * CFrame.new(-10 * s, 0.6 * s, 5 * s) * CFrame.Angles(0.2, 0.8, 0.1), Enum.Material.Slate, dark, true)
	solid(ctx, cf, 0, 0, 16 * s, 14 * s, 18 * s)
end

-- Sundered Fields ----------------------------------------------------------------------------------------------

-- The bones and armour of a titan who fell at the crossing: a great rib cage, a cracked helm, a broken sword, along
-- local Z. About 60 studs long at scale 1. Collision: helm, sword hilt and rib feet.
function B.TitanBones(ctx, cf, s, options)
	local d = ctx.Tall
	local bone, boneDark = rgb(206, 198, 180), rgb(160, 152, 136)
	local bronze = rgb(150, 110, 60)
	for k = 0, 4 do
		local z = (-10 + k * 5) * s
		local span = (11 - math.abs(k - 2) * 1.4) * s
		for _, side in { -1, 1 } do
			local p0 = (cf * CFrame.new(side * 1.2 * s, 1.5 * s, z)).Position
			local p1 = (cf * CFrame.new(side * span * 0.55, 9 * s, z + 1 * s)).Position
			local p2 = (cf * CFrame.new(side * span, -0.5 * s, z + 2 * s)).Position
			beam(d, "TitanRib", p0, p1, 1.4 * s, Enum.Material.SmoothPlastic, bone, true)
			beam(d, "TitanRib", p1, p2, 1.2 * s, Enum.Material.SmoothPlastic, boneDark, true)
			solid(ctx, cf * CFrame.new(side * span, 0, z + 2 * s), 0, 0, 2.2 * s, 2.2 * s, 5 * s)
		end
	end
	for k = 0, 6 do
		blob(d, "TitanSpine", Vector3.new(2.6, 2.4, 3.6) * s, cf * CFrame.new(0, 1.4 * s, (-14 + k * 4.4) * s), Enum.Material.SmoothPlastic, bone, true)
	end
	-- the helm, fallen on its side, a crest of red horsehair
	local helm = cf * CFrame.new(-6 * s, 4.2 * s, -22 * s) * CFrame.Angles(0, math.rad(30), math.rad(70))
	blob(d, "TitanHelm", Vector3.new(9, 9, 10) * s, helm, Enum.Material.Metal, bronze, true)
	part(d, "TitanHelmCrest", Vector3.new(1.4, 3, 12) * s, helm * CFrame.new(0, 5 * s, 0), Enum.Material.Fabric, rgb(150, 44, 38), true)
	part(d, "TitanVisor", Vector3.new(6, 2.2, 0.6) * s, helm * CFrame.new(0, 0.5 * s, -4.8 * s), Enum.Material.SmoothPlastic, rgb(24, 20, 22))
	-- the sword, its blade snapped, hilt standing
	local sword = cf * CFrame.new(9 * s, 0, 16 * s) * CFrame.Angles(math.rad(-14), math.rad(-20), math.rad(8))
	part(d, "TitanBlade", Vector3.new(2.4, 18, 0.7) * s, sword * CFrame.new(0, 6 * s, 0), Enum.Material.Metal, rgb(150, 150, 156), true)
	part(d, "TitanGuard", Vector3.new(8, 1.2, 1.6) * s, sword * CFrame.new(0, 15.4 * s, 0), Enum.Material.Metal, bronze, true)
	cyl(d, "TitanGrip", sword * CFrame.new(0, 18 * s, 0), 4 * s, 1.2 * s, Enum.Material.Fabric, rgb(70, 46, 34), true)
	ball(d, "TitanPommel", 1.8 * s, sword * CFrame.new(0, 20.4 * s, 0), Enum.Material.Metal, bronze, true)
	solid(ctx, cf, -6 * s, -22 * s, 9 * s, 9 * s, 8 * s)
	solid(ctx, cf, 9 * s, 16 * s, 3 * s, 3 * s, 16 * s)
end

-- Outskirts -----------------------------------------------------------------------------------------------------

-- The Outskirts landmark: the toppled upper half of a pharaoh's colossus (the legs of the Broken Colossi are what is
-- left standing). Cut blocks like ColossusLegs, not blobs: the head lies face-up at local -X, nemes striped gold and
-- lapis, kohl eyes, a false beard; the torso with its broad collar sprawls to +X, one arm and its crook across it,
-- the other arm broken off beside. About 64 studs long and 22 high at scale 1. Collision: head, torso, fallen arm.
function B.FallenPharaoh(ctx, cf, s, options)
	local d = ctx.Tall
	local stone, dark, gold, lapis, glyph = rgb(198, 160, 110), rgb(150, 112, 72), rgb(206, 160, 70), rgb(52, 72, 132), rgb(120, 88, 58)
	local mat = Enum.Material.Sandstone
	local function block(name: string, size: Vector3, at: CFrame, color: Color3, material: Enum.Material?)
		part(d, name, size * s, at, material or mat, color, true)
	end
	-- the head, fallen face-up to the sky (it reads best from the high camera), its crown toward -X and its chin and
	-- beard toward the torso, sunk half into the sand
	local head = cf * CFrame.new(-24 * s, 5 * s, 0) * CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(math.rad(-90), 0, math.rad(10))
	-- (polish step 6) The face is the landmark's read from the iso camera: a paler, warmer face plate than the body,
	-- big almond eyes (pale stone round a dark iris, a lapis kohl wing), arched brows, a strong nose and full lips,
	-- and cheek planes that bevel the block's edges. The features were thin dark lines that vanished at 130 studs.
	local face = rgb(222, 186, 132)
	block("PharaohFace", Vector3.new(13, 15, 12), head, stone)
	block("PharaohFacePlate", Vector3.new(10.4, 13, 0.5), head * CFrame.new(0, -0.6 * s, 6.05 * s), face)
	for _, side in { -1, 1 } do
		-- cheek bevels: the face plate's sides turned back into the block
		block("PharaohCheek", Vector3.new(2.4, 10, 0.5), head * CFrame.new(side * 5.6 * s, -1.4 * s, 5.5 * s) * CFrame.Angles(0, math.rad(side * 38), 0), stone)
		local eye = head * CFrame.new(side * 2.8 * s, 1.2 * s, 6.3 * s)
		block("PharaohEyeWhite", Vector3.new(4.4, 2.2, 0.3), eye, rgb(236, 226, 206), Enum.Material.SmoothPlastic)
		block("PharaohIris", Vector3.new(2, 2, 0.32), eye * CFrame.new(0, 0, 0.04 * s), rgb(26, 22, 30), Enum.Material.SmoothPlastic)
		block("PharaohKohl", Vector3.new(2.8, 0.6, 0.34), eye * CFrame.new(side * 2.9 * s, -0.4 * s, 0.02 * s) * CFrame.Angles(0, 0, math.rad(side * -14)), lapis, Enum.Material.SmoothPlastic)
		block("PharaohBrow", Vector3.new(4.8, 0.8, 0.5), head * CFrame.new(side * 2.8 * s, 3.2 * s, 6.3 * s) * CFrame.Angles(0, 0, math.rad(side * -9)), lapis, Enum.Material.SmoothPlastic)
	end
	part(d, "PharaohNose", Vector3.new(3, 5, 2.8) * s, head * CFrame.new(0, -1.9 * s, 7.0 * s) * CFrame.Angles(0, math.pi, 0), mat, face, true, "WedgePart")
	block("PharaohLipTop", Vector3.new(4.6, 0.9, 0.5), head * CFrame.new(0, -5 * s, 6.35 * s), rgb(150, 82, 58), Enum.Material.SmoothPlastic)
	block("PharaohMouth", Vector3.new(3.8, 0.9, 0.5), head * CFrame.new(0, -5.9 * s, 6.3 * s), rgb(128, 70, 50), Enum.Material.SmoothPlastic)
	block("PharaohBeard", Vector3.new(3, 6, 3), head * CFrame.new(0, -9.6 * s, 4.4 * s) * CFrame.Angles(math.rad(-10), 0, 0), lapis)
	for k = -2, 2 do
		block("PharaohBeardBand", Vector3.new(3.2, 0.5, 3.2), head * CFrame.new(0, (-9.6 + k * 1.1) * s, 4.4 * s) * CFrame.Angles(math.rad(-10), 0, 0), gold, Enum.Material.Foil)
	end
	-- the nemes: a striped cloth over the crown and flaring lappets either side of the face
	block("PharaohNemesTop", Vector3.new(15, 4, 13), head * CFrame.new(0, 8.6 * s, -0.8 * s), gold, Enum.Material.Foil)
	for k = 0, 4 do
		block("PharaohNemesStripe", Vector3.new(15.2, 0.7, 13.2), head * CFrame.new(0, (7.2 + k * 0.8) * s, -0.8 * s), if k % 2 == 0 then lapis else gold, Enum.Material.SmoothPlastic)
	end
	for _, side in { -1, 1 } do
		-- the lappets flare out from the temples toward the chin, lying on the sand (they stood up as striped walls)
		local lappet = head * CFrame.new(side * 8.6 * s, -3 * s, 1.5 * s) * CFrame.Angles(0, 0, math.rad(side * 10))
		block("PharaohLappet", Vector3.new(4.6, 15, 3.2), lappet, gold, Enum.Material.Foil)
		for k = 0, 6 do
			block("PharaohLappetStripe", Vector3.new(4.7, 1, 3.3), lappet * CFrame.new(0, (-6 + k * 2) * s, 0), lapis, Enum.Material.SmoothPlastic)
		end
	end
	part(d, "PharaohUraeus", Vector3.new(2, 4, 2.6) * s, head * CFrame.new(0, 10.4 * s, 5.8 * s), Enum.Material.Foil, gold, true, "WedgePart")
	part(d, "PharaohCrack", Vector3.new(0.6, 12, 0.4) * s, head * CFrame.new(2.4 * s, 1 * s, 6.2 * s) * CFrame.Angles(0, 0, math.rad(18)), Enum.Material.SmoothPlastic, rgb(80, 58, 40))
	-- the torso: chest and shoulders lying back, the broad collar in bands, a crook across it
	local torso = cf * CFrame.new(4 * s, 6 * s, -2 * s) * CFrame.Angles(math.rad(-62), math.rad(-6), 0)
	block("PharaohChest", Vector3.new(26, 18, 11), torso, stone)
	for k = 0, 3 do
		local band = torso * CFrame.new(-11 * s, 5.5 * s - k * 1.6 * s, 5.6 * s)
		block("PharaohCollar", Vector3.new(9 + k * 0.6, 1.3, 0.6), band * CFrame.new(4.5 * s, 0, 0), if k % 2 == 0 then gold else lapis, Enum.Material.SmoothPlastic)
		block("PharaohCollar", Vector3.new(9 + k * 0.6, 1.3, 0.6), torso * CFrame.new(6.5 * s, 5.5 * s - k * 1.6 * s, 5.6 * s), if k % 2 == 0 then gold else lapis, Enum.Material.SmoothPlastic)
	end
	block("PharaohShoulder", Vector3.new(8, 8, 9), torso * CFrame.new(15 * s, 5 * s, 0), stone)
	block("PharaohArm", Vector3.new(6, 20, 6), torso * CFrame.new(10 * s, -2 * s, 7 * s) * CFrame.Angles(0, 0, math.rad(-58)), dark)
	block("PharaohFist", Vector3.new(6.4, 6, 6.4), torso * CFrame.new(-1 * s, -7 * s, 8 * s), stone)
	block("PharaohCrook", Vector3.new(1.4, 24, 1.4), torso * CFrame.new(-1 * s, -2 * s, 11 * s) * CFrame.Angles(0, 0, math.rad(48)), gold, Enum.Material.Foil)
	for k = 0, 3 do
		block("PharaohCrookBand", Vector3.new(1.6, 1, 1.6), torso * CFrame.new(-1 * s, -2 * s, 11 * s) * CFrame.Angles(0, 0, math.rad(48)) * CFrame.new(0, (-8 + k * 4) * s, 0), lapis, Enum.Material.SmoothPlastic)
	end
	-- the other arm, broken off, lying in the sand in front, a row of glyphs down it
	local arm = cf * CFrame.new(16 * s, 2.6 * s, 18 * s) * CFrame.Angles(0, math.rad(-24), math.rad(4))
	block("PharaohFallenArm", Vector3.new(24, 5.6, 6), arm, stone)
	block("PharaohArmGlyphs", Vector3.new(16, 0.4, 2), arm * CFrame.new(-1 * s, 2.9 * s, 0), glyph, Enum.Material.SmoothPlastic)
	block("PharaohArmBreak", Vector3.new(1, 5.8, 6.2), arm * CFrame.new(-12 * s, 0, 0), dark)
	-- rubble at the break
	local r = rngAt(cf, 67)
	for _ = 1, 6 do
		part(d, "PharaohRubble", Vector3.new(r:NextNumber(2, 5), r:NextNumber(1.5, 3), r:NextNumber(2, 4)) * s, cf * CFrame.new(r:NextNumber(-6, 20) * s, 1 * s, r:NextNumber(8, 16) * s) * CFrame.Angles(r:NextNumber(-0.4, 0.4), r:NextNumber(0, 3), r:NextNumber(-0.4, 0.4)), mat, if r:NextNumber() < 0.5 then stone else dark, true)
	end
	solid(ctx, cf, -24 * s, 0, 17 * s, 18 * s, 12 * s)
	solid(ctx, cf, 6 * s, -3 * s, 28 * s, 16 * s, 14 * s)
	solid(ctx, cf, 16 * s, 18 * s, 24 * s, 6 * s, 5 * s, -24)
end

----------------------------------------------------------------------------------------------------
-- Vendor stalls per culture (replace the striped kit stall; marker and collision as before)
----------------------------------------------------------------------------------------------------

function B.Vendor(ctx, cf, s, options)
	local o = opt(options)
	local key = themeKey(ctx, cf, o)
	local t = THEMES[key]
	local d = ctx.Decor
	local r = rngAt(cf, 61)
	if key == "Yomi" then
		-- a yatai: a timber counter under a small tiled roof, indigo noren, a red paper lantern
		part(d, "YataiCounter", Vector3.new(11, 3, 2.6) * s, cf * CFrame.new(0, 1.5 * s, 1.5 * s), Enum.Material.Wood, t.Wood, true)
		part(d, "YataiTop", Vector3.new(11.6, 0.4, 3) * s, cf * CFrame.new(0, 3.2 * s, 1.5 * s), Enum.Material.Wood, t.WoodDark)
		for _, x in { -5.4, 5.4 } do
			for _, z in { -2.6, 2.6 } do
				cyl(d, "YataiPost", cf * CFrame.new(x * s, 3.8 * s, z * s), 7.6 * s, 0.5 * s, Enum.Material.Wood, t.WoodDark, true)
			end
		end
		gable(d, "YataiRoof", cf, 13.6 * s, 8.4 * s, 7.6 * s, 2.4 * s, Enum.Material.Slate, rgb(56, 60, 72))
		for i = -3, 3 do
			part(d, "Noren", Vector3.new(1.4, 2.2, 0.1) * s, cf * CFrame.new(i * 1.55 * s, 6.3 * s, 2.9 * s), Enum.Material.Fabric, if i % 2 == 0 then t.Cloth else t.Cloth:Lerp(Color3.new(0, 0, 0), 0.2))
		end
		blob(d, "YataiLantern", Vector3.new(1.4, 2, 1.4) * s, cf * CFrame.new(5.4 * s, 5.4 * s, 3.4 * s), Enum.Material.Neon, rgb(240, 110, 80), false, 0.2)
		B.Goods(ctx, cf * CFrame.new(-4 * s, 0, -2 * s), s * 0.8, {})
	elseif key == "Asphodel" then
		part(d, "StallCounter", Vector3.new(11, 3, 2.6) * s, cf * CFrame.new(0, 1.5 * s, 1.5 * s), t.StoneMat, t.Stone, true)
		part(d, "StallCounterTop", Vector3.new(11.6, 0.4, 3) * s, cf * CFrame.new(0, 3.2 * s, 1.5 * s), t.StoneMat, t.StoneDark)
		for _, x in { -5.6, 5.6 } do
			cyl(d, "StallPost", cf * CFrame.new(x * s, 4 * s, -2.4 * s), 8 * s, 0.6 * s, Enum.Material.Wood, t.WoodDark, true)
			cyl(d, "StallPost", cf * CFrame.new(x * s, 3.2 * s, 3.6 * s), 6.4 * s, 0.6 * s, Enum.Material.Wood, t.WoodDark, true)
		end
		-- a grey linen awning with a fold: two slabs at slightly different pitches, a valance along the front
		part(d, "StallAwning", Vector3.new(12.4, 0.3, 4) * s, cf * CFrame.new(0, 7.9 * s, -1 * s) * CFrame.Angles(math.rad(-8), 0, 0), Enum.Material.Fabric, t.Cloth, true)
		part(d, "StallAwning", Vector3.new(12.4, 0.3, 3.4) * s, cf * CFrame.new(0, 7 * s, 2.6 * s) * CFrame.Angles(math.rad(-18), 0, 0), Enum.Material.Fabric, t.Cloth, true)
		part(d, "StallValance", Vector3.new(12.4, 0.9, 0.15) * s, cf * CFrame.new(0, 6.1 * s, 4.25 * s), Enum.Material.Fabric, t.Cloth2)
		B.Jars(ctx, cf * CFrame.new(-3.5 * s, 3.4 * s, 1.5 * s), s * 0.5, { Count = 3 })
	else
		-- Desert (and anywhere else): a mud-brick counter under a palm-frond canopy, a rug over it, baskets and jars
		part(d, "StallCounter", Vector3.new(11, 3, 2.6) * s, cf * CFrame.new(0, 1.5 * s, 1.5 * s), Enum.Material.Sandstone, t.Stone, true)
		part(d, "StallRug", Vector3.new(4, 0.15, 3.2) * s, cf * CFrame.new(r:NextNumber(-3, 3) * s, 3.05 * s, 1.6 * s), Enum.Material.Fabric, t.Cloth)
		part(d, "StallRugHang", Vector3.new(4, 2.2, 0.15) * s, cf * CFrame.new(0, 2 * s, 2.9 * s), Enum.Material.Fabric, t.Cloth2)
		B.Shade(ctx, cf * CFrame.new(0, 0, -0.5 * s), s * 1.2, { Rug = false })
		B.Jars(ctx, cf * CFrame.new(-3.6 * s, 3 * s, 1.4 * s), s * 0.55, { Count = 2 })
		B.Goods(ctx, cf * CFrame.new(5 * s, 0, -2 * s), s * 0.8, {})
	end
	api.Marker(ctx, "Vendor", cf * CFrame.new(0, 2, 0), Vector3.new(15, 4, 9) * s, {
		Vendor = o.Id or "Vendor",
		VendorName = o.Name or "Vendor",
		ZoneId = ctx.Zone.Id,
	})
	api.AddLocalBox(ctx.Zone, cf, { 0, 1.5, 1.5, 11.1, 3, 2.7, 0 }, s)
end

----------------------------------------------------------------------------------------------------
-- Install
----------------------------------------------------------------------------------------------------

function PropKit.Install(Procedural: { [string]: any }, injected: any)
	api = injected
	for name, builder in B do
		Procedural[name] = builder
	end
end

----------------------------------------------------------------------------------------------------
-- Dressing: placing a zone's ZoneDress lists with a clearance check
----------------------------------------------------------------------------------------------------

local function flatDist(a: Vector3, b: Vector3): number
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

local function segDist(px: number, pz: number, a: Vector3, b: Vector3): number
	local dx, dz = b.X - a.X, b.Z - a.Z
	local l2 = dx * dx + dz * dz
	local t = if l2 > 0 then math.clamp(((px - a.X) * dx + (pz - a.Z) * dz) / l2, 0, 1) else 0
	local qx, qz = a.X + dx * t - px, a.Z + dz * t - pz
	return math.sqrt(qx * qx + qz * qz)
end

-- Everything a dress entry must keep clear of: { { Position, Radius } } in world space. Live: whatever other
-- builders already put in the zone's folder (NPC anchors, quest objects, secrets, interactables, gathering nodes,
-- fishing spots, stations, markers); data: waypoints, exits, camps' pack spots, the boss arena, NPC defs.
local LIVE_RADIUS = {
	Npcs = 7, QuestObjects = 6, Secrets = 5, Interactables = 5, Gathering = 4, Fishing = 5, Stations = 7,
	RiftObelisk = 7, Events = 8, Markers = 5,
}

local function blockersOf(zone: any, deferred: boolean): { { any } }
	local list = {}
	local function add(p: Vector3, radius: number)
		table.insert(list, { p, radius })
	end
	for _, wp in zone.WaypointList or {} do
		add(wp.Position, 11)
	end
	for _, camp in zone.CampList or {} do
		for _, spot in camp.Spots or {} do
			add(spot, 12)
		end
	end
	if zone.Boss then
		add(zone.Boss.Center, (zone.Boss.Radius or 50) * 0.8)
	end
	if zone.Town and zone.Town.Stash then
		add(zone.Town.Stash, 7)
	end
	local ok, npcs = pcall(function()
		return require(game:GetService("ReplicatedStorage").Shared.Online.Npcs)
	end)
	if ok and type(npcs) == "table" and type(npcs.ForZone) == "function" then
		for _, def in npcs.ForZone(zone.Id) do
			if typeof(def.Position) == "Vector3" then
				add(zone.World(def.Position), 7)
			end
		end
	end
	if deferred and zone.Folder then
		for name, radius in LIVE_RADIUS do
			local f = zone.Folder:FindFirstChild(name)
			if f then
				for _, item in f:GetChildren() do
					local at: Vector3? = nil
					if item:IsA("BasePart") then
						at = item.Position
						if name == "Markers" then
							-- the waygate / gate / vendor markers are big: their own footprint
							radius = math.max(5, math.max(item.Size.X, item.Size.Z) * 0.6)
						end
					elseif item:IsA("Model") or item:IsA("Folder") then
						local okPivot, pivot = pcall(function()
							return (item :: any):GetPivot()
						end)
						if okPivot then
							at = pivot.Position
						else
							local first = item:FindFirstChildWhichIsA("BasePart", true)
							at = first and first.Position
						end
						if item.Name == "SpringPool" then
							radius = 12
						end
					end
					if at then
						add(at, radius)
					end
				end
			end
		end
		-- the fishing folder holds the spring pool model too, the stations live in Gathering.Stations
		local gathering = zone.Folder:FindFirstChild("Gathering")
		local stations = gathering and gathering:FindFirstChild("Stations")
		if stations then
			for _, m in stations:GetChildren() do
				if m:IsA("Model") then
					add(m:GetPivot().Position, 8)
				end
			end
		end
	end
	return list
end

local function inExit(zone: any, at: Vector3, margin: number): boolean
	for _, exit in zone.Exits or {} do
		if math.abs(at.X - exit.Center.X) < exit.HalfX + margin and math.abs(at.Z - exit.Center.Z) < exit.HalfZ + margin then
			return true
		end
	end
	return false
end

local function onRoad(zone: any, at: Vector3, margin: number): boolean
	local roads = zone.Data and zone.Data.Roads
	if type(roads) ~= "table" then
		return false
	end
	for _, road in roads do
		local pts = road.Points
		local half = (tonumber(road.Width) or 10) / 2
		if type(pts) == "table" then
			for i = 1, #pts - 1 do
				local a, b = pts[i], pts[i + 1]
				local wa = Vector3.new(zone.Origin.X + a[1], 0, zone.Origin.Z + a[2])
				local wb = Vector3.new(zone.Origin.X + b[1], 0, zone.Origin.Z + b[2])
				if segDist(at.X, at.Z, wa, wb) < half + margin then
					return true
				end
			end
		end
	end
	return false
end

-- Solid floor at the zone's FloorY under the footprint (terrain, not water, not a cliff or pit).
local function floorOk(zone: any, at: Vector3, radius: number): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }
	params.IgnoreWater = false
	for _, offset in { Vector3.zero, Vector3.new(radius, 0, 0), Vector3.new(-radius, 0, 0), Vector3.new(0, 0, radius), Vector3.new(0, 0, -radius) } do
		local p = at + offset
		local hit = workspace:Raycast(Vector3.new(p.X, zone.FloorY + 40, p.Z), Vector3.new(0, -60, 0), params)
		if not hit or hit.Material == Enum.Material.Water or math.abs(hit.Position.Y - zone.FloorY) > 2.5 then
			return false
		end
	end
	return true
end

local function collisionFree(zone: any, at: Vector3, radius: number): boolean
	if not zone.Collision then
		return true
	end
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	overlap.FilterDescendantsInstances = { zone.Collision }
	local hits = workspace:GetPartBoundsInBox(CFrame.new(at.X, zone.FloorY + 4, at.Z), Vector3.new(radius * 1.6, 6, radius * 1.6), overlap)
	return #hits == 0
end

local function countParts(root: Instance): number
	local n = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			n += 1
		end
	end
	return n
end

-- Places `list` (dress entries) in the zone. deferred: the town pass (live blockers, DecorDetail models, cosmetic);
-- else the build pass (data blockers only; the prop's own collision). Returns (placed, skipped, parts).
function PropKit.Dress(ctx: any, list: { any }, deferred: boolean, place: (any, any) -> ()): (number, number, number)
	local zone = ctx.Zone
	local blockers = blockersOf(zone, deferred)
	local placed, skipped, parts = 0, 0, 0
	local dressFolder: Instance? = nil
	if deferred then
		dressFolder = zone.Folder and zone.Folder:FindFirstChild("Dress")
		if not dressFolder then
			local f = Instance.new("Folder")
			f.Name = "Dress"
			f.Parent = zone.Folder
			dressFolder = f
		end
	end
	local taken: { { any } } = {}
	for i, entry in list do
		local id = entry[1]
		local o = opt(entry[7])
		local scale = tonumber(entry[5]) or 1
		local at = Vector3.new(zone.Origin.X + (tonumber(entry[2]) or 0), zone.FloorY, zone.Origin.Z + (tonumber(entry[3]) or 0))
		local radius = (tonumber(o.R) or 4) * (if o.R then 1 else scale)
		local why: string? = nil
		if not o.Force then
			for _, b in blockers do
				if flatDist(at, b[1]) < radius + b[2] then
					why = `a blocker at {math.floor(b[1].X - zone.Origin.X)}, {math.floor(b[1].Z - zone.Origin.Z)}`
					break
				end
			end
			if not why then
				for _, b in taken do
					if flatDist(at, b[1]) < (radius + b[2]) * 0.75 then
						why = "another dress prop"
						break
					end
				end
			end
			if not why and inExit(zone, at, radius + 4) then
				why = "an exit"
			elseif not why and o.Road ~= true and onRoad(zone, at, radius * 0.6) then
				why = "a road"
			elseif not why and o.NoFloor ~= true and not floorOk(zone, at, math.min(radius, 6)) then
				why = "no flat floor"
			elseif not why and o.Overlap ~= true and not collisionFree(zone, at, radius) then
				why = "a collision box"
			end
		end
		if why then
			skipped += 1
			if not deferred then
				-- set pieces are hand-placed: say why one did not go in
				warn(`[PropKit] {zone.Id}: set piece {id} at {entry[2]}, {entry[3]} skipped ({why})`)
			end
			continue
		end
		local model: Model? = nil
		local buildCtx = ctx
		if deferred then
			-- a Model per entry: every builder's parts (WorldService's own builders write to Decor / Tall / Pieces) land
			-- in it, so the client can hide the whole thing on low settings
			local m = Instance.new("Model")
			m.Name = `Dress_{id}_{i}`
			m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
			buildCtx = table.clone(ctx)
			buildCtx.Decor = m
			buildCtx.Tall = m
			buildCtx.Pieces = m
			buildCtx.DressModel = m
			model = m
		end
		local collisionFolder: Instance? = if deferred then zone.Collision else nil
		local before: { [Instance]: boolean } = {}
		if collisionFolder then
			for _, c in collisionFolder:GetChildren() do
				before[c] = true
			end
		end
		local okBuild, err = pcall(place, buildCtx, entry)
		if collisionFolder and o.Solid ~= true then
			-- town dressing never blocks a walk: the procedural trees and posts it borrows add a trunk box each,
			-- which snags click-to-move in the plazas. Footprints wider than a trunk (stalls, tents, stashes) stay.
			for _, c in collisionFolder:GetChildren() do
				if not before[c] and c:IsA("BasePart") and math.min(c.Size.X, c.Size.Z) < 4 then
					c:Destroy()
				end
			end
		end
		if not okBuild then
			warn(`[PropKit] {zone.Id}: dress {id} failed: {err}`)
			if model then
				model:Destroy()
			end
			skipped += 1
			continue
		end
		if model then
			parts += countParts(model)
			if o.Detail ~= false then
				CollectionService:AddTag(model, DETAIL_TAG)
			end
			model.Parent = dressFolder
		end
		placed += 1
		table.insert(taken, { at, radius })
	end
	return placed, skipped, parts
end

PropKit.DetailTag = DETAIL_TAG

-- The dress checks, for FloraScatter (which places thousands of entries with its own spatial hash and frame budget
-- instead of going through Dress's list-against-list loop).
PropKit.Checks = table.freeze({
	Blockers = blockersOf, -- (zone, deferred) -> { { Position, Radius } }
	InExit = inExit, -- (zone, at, margin) -> boolean
	OnRoad = onRoad, -- (zone, at, margin) -> boolean
	FloorOk = floorOk, -- (zone, at, radius) -> boolean
	CollisionFree = collisionFree, -- (zone, at, radius) -> boolean
})

return PropKit
