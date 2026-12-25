--!strict
-- Myth MMO flora by zone (environment overhaul, 2026-12-25): which trees, bushes, rocks and ground-cover patches grow
-- where. Pure data, shared:
--   * the server's FloraScatter plants Trees / Bushes / Rocks over the whole zone (groves and outcrops from noise,
--     kept off roads, camps' fight spots, towns, exits, NPCs, water and buildings), once per zone build;
--   * the client's Environment ground detail lays Cover patches (grass, flowers, ferns, pebbles) round the camera.
--
-- Assets are the Flora pack (vfx/flora_roblox, imported as ReplicatedStorage.VfxMeshes.Flora.<Id>, sizes in
-- Shared/Online/FloraKit). Until the pack is imported every id falls back to the procedural builder named in
-- Fallback (WorldService's Procedural table: Palm, Pine, OliveTree, Cypress, Maple, Cedar, DeadTree, Shrub, Rock, ...),
-- so the zones fill in either way; with the fallbacks the counts are scaled by FallbackDensity (those builders are
-- 10-20 parts each, a mesh is one).
--
-- Per zone:
--   Ground  { [terrain material name] = group }: the painted material under a spot picks its group (ZoneGround's
--           stand-in slots are their default material names, e.g. Outskirts' cracked clay is Basalt). A material that
--           is not listed (paving, roads, cliffs, lava) grows nothing.
--   Shore   group used instead when water is within SHORE studs (palms and papyrus on the Nile banks)
--   Groups  { [group] = { Trees, Bushes, Rocks, Cover = { { id, weight } }, Density = { Tree, Bush, Rock, Cover } } }
--           Density: items per 10,000 square studs (a 100 x 100 patch) where the cluster noise is average; groves and
--           outcrops come out at up to ~2.5x that, clearings at none.
--   Frame   multiplier for trees in the band just outside the playable region (a wall of growth framing the zone)

export type Pick = { any }
export type Group = {
	Trees: { Pick }?,
	Bushes: { Pick }?,
	Rocks: { Pick }?,
	Cover: { Pick }?,
	Density: { Tree: number?, Bush: number?, Rock: number?, Cover: number? },
}
export type Zone = { Ground: { [string]: string }, Shore: string?, Groups: { [string]: Group }, Frame: number? }

local FloraBiomes = {}

FloraBiomes.SHORE = 16 -- studs: water this close turns a spot's group into the zone's Shore group
FloraBiomes.FallbackDensity = 0.45 -- counts while the mesh pack is not imported

-- Procedural stand-ins (server builders) and the client's cover stand-in kinds, by flora id.
FloraBiomes.Fallback = table.freeze({
	PalmDate = "Palm", PalmSmall = "Palm",
	TreeAcacia = "Cedar", TreeOak = "Cedar", TreeBeech = "Cedar", TreeSpread = "Cedar", TreeYoung = "Cedar",
	TreeBirch = "Cedar", TreeGreatOak = "Cedar", TreeWeeping = "Cedar",
	TreeBlossom = "Maple", TreeRedMaple = "Maple", TreeGoldenAsh = "Maple",
	TreeOlive = "OliveTree", TreeCypress = "Cypress",
	TreePine = "Pine", TreePineSnow = "Pine", TreePineTall = "Pine",
	TreeDead = "DeadTree", TreeCharred = "DeadTree", TreeGhost = "DeadTree",
	BushBoxwood = "Shrub", BushBerry = "Shrub", BushHazel = "Shrub", BushLilac = "Shrub", BushBurning = "Shrub",
	BushTamarisk = "Shrub", BushJuniper = "Shrub",
	RockBoulder = "Rock", RockPile = "Rock", RockMossy = "Rock", RockSplit = "Rock", RockMenhir = "Rock",
	RockFlat = "Rock", RockRubble = "Rock", RockBoulderSand = "Rock", RockPileSand = "Rock", RockFlatSand = "Rock",
	RockBoulderSnow = "Rock", RockBoulderDark = "Rock",
	-- cover (client kinds in Environment's spawnItem)
	GrassMeadow = "Tuft", GrassTall = "Tuft", GrassClover = "Tuft", GrassMoss = "Tuft", GrassFerns = "Tuft",
	GrassWildflowers = "Flower", GrassLavender = "Flower", GrassAsphodel = "Flower",
	GrassSavanna = "DryTuft", GrassFrost = "DryTuft", GrassEmber = "Shard", GrassPapyrus = "Tuft",
	PebblesGrey = "Pebble", PebblesSand = "Pebble",
})

-- Default footprint radius (studs, at scale 1) by kind when FloraKit has no entry yet.
-- MeshPart.Color multiplies the pack's vertex colours: the cel bands were baked for a dim render, and under the
-- game's sun (bright desert especially) they read washed out. Tint by kind, then by zone (Tint[zone][kind]).
FloraBiomes.KindTint = table.freeze({ Tree = 0.9, Bush = 0.8, Rock = 0.8, Grass = 0.9, Pebbles = 0.85 })
FloraBiomes.ZoneTint = table.freeze({
	Outskirts = table.freeze({ Rock = Color3.fromRGB(196, 178, 160), Bush = Color3.fromRGB(176, 186, 160), Tree = Color3.fromRGB(214, 214, 196) }),
	Frostveil = table.freeze({ Rock = Color3.fromRGB(200, 208, 222) }),
})

-- The Color a Flora mesh takes in a zone.
function FloraBiomes.TintFor(zoneId: string, id: string): Color3
	local kind = FloraBiomes.KindOf(id)
	local z = FloraBiomes.ZoneTint[zoneId]
	if z and z[kind] then
		return z[kind]
	end
	local k = FloraBiomes.KindTint[kind] or 0.9
	return Color3.new(k, k, k)
end

FloraBiomes.DefaultRadius = table.freeze({ Tree = 4.5, Bush = 2.4, Rock = 2.6, Grass = 3, Pebbles = 1.5 })

function FloraBiomes.KindOf(id: string): string
	if string.sub(id, 1, 4) == "Palm" or string.sub(id, 1, 4) == "Tree" then
		return "Tree"
	elseif string.sub(id, 1, 4) == "Bush" then
		return "Bush"
	elseif string.sub(id, 1, 4) == "Rock" then
		return "Rock"
	elseif string.sub(id, 1, 7) == "Pebbles" then
		return "Pebbles"
	end
	return "Grass"
end

local function freezeZone(z: any): Zone
	for _, g in z.Groups do
		for _, key in { "Trees", "Bushes", "Rocks", "Cover" } do
			if g[key] then
				for _, p in g[key] do
					table.freeze(p)
				end
				table.freeze(g[key])
			end
		end
		table.freeze(g.Density)
		table.freeze(g)
	end
	table.freeze(z.Groups)
	table.freeze(z.Ground)
	return table.freeze(z)
end

FloraBiomes.Zones = table.freeze({
	-- The desert: open dunes stay open (a few dry tufts and sand rocks), scrub on the dirt and cracked clay, and the
	-- green belt along the water is thick with date palms and papyrus.
	Outskirts = freezeZone({
		Ground = { Sand = "Dunes", Snow = "Dunes", Ground = "Scrub", Basalt = "Scrub", Salt = "Salt", Mud = "Oasis", Grass = "Oasis", LeafyGrass = "Oasis" },
		Shore = "Oasis",
		Frame = 1.6,
		Groups = {
			Dunes = {
				Trees = { { "PalmSmall", 3 }, { "TreeDead", 1 } },
				Bushes = { { "BushTamarisk", 1 } },
				Rocks = { { "RockBoulderSand", 3 }, { "RockPileSand", 2 }, { "RockFlatSand", 2 } },
				Cover = { { "GrassSavanna", 3 }, { "PebblesSand", 2 } },
				Density = { Tree = 0.9, Bush = 2.4, Rock = 3.2, Cover = 9 },
			},
			Scrub = {
				Trees = { { "TreeAcacia", 4 }, { "PalmSmall", 2 }, { "TreeDead", 1 } },
				Bushes = { { "BushTamarisk", 3 }, { "BushHazel", 1 } },
				Rocks = { { "RockBoulderSand", 2 }, { "RockPileSand", 2 }, { "RockFlatSand", 2 } },
				Cover = { { "GrassSavanna", 4 }, { "PebblesSand", 2 } },
				Density = { Tree = 1.6, Bush = 3, Rock = 2.6, Cover = 12 },
			},
			Salt = {
				Rocks = { { "RockFlatSand", 2 }, { "RockPileSand", 1 } },
				Cover = { { "PebblesSand", 1 } },
				Density = { Rock = 1.2, Cover = 3 },
			},
			Oasis = {
				Trees = { { "PalmDate", 6 }, { "PalmSmall", 3 }, { "TreeAcacia", 1 } },
				Bushes = { { "BushTamarisk", 2 }, { "BushBerry", 1 } },
				Rocks = { { "RockBoulderSand", 1 } },
				Cover = { { "GrassPapyrus", 3 }, { "GrassTall", 2 }, { "GrassMeadow", 2 } },
				Density = { Tree = 7, Bush = 4, Rock = 0.6, Cover = 26 },
			},
		},
	}),
	-- Yomi: a temple garden forest, sakura and red maples over ferns and moss.
	Yomi = freezeZone({
		Ground = { LeafyGrass = "Garden", Grass = "Garden", Ground = "Garden", Asphalt = "Forest", Snow = "Forest", Mud = "Waterside" },
		Shore = "Waterside",
		Frame = 2,
		Groups = {
			Garden = {
				Trees = { { "TreeBlossom", 4 }, { "TreeRedMaple", 3 }, { "TreeYoung", 2 }, { "TreeGoldenAsh", 1 } },
				Bushes = { { "BushBoxwood", 3 }, { "BushBurning", 2 }, { "BushLilac", 1 } },
				Rocks = { { "RockMossy", 3 }, { "RockBoulder", 2 }, { "RockFlat", 1 } },
				Cover = { { "GrassFerns", 2 }, { "GrassMoss", 2 }, { "GrassMeadow", 2 }, { "GrassClover", 1 } },
				Density = { Tree = 4, Bush = 4, Rock = 1.6, Cover = 22 },
			},
			Forest = {
				Trees = { { "TreeRedMaple", 4 }, { "TreeGoldenAsh", 2 }, { "TreeBeech", 2 }, { "TreeBlossom", 1 } },
				Bushes = { { "BushBurning", 2 }, { "BushHazel", 2 } },
				Rocks = { { "RockMossy", 3 }, { "RockSplit", 1 } },
				Cover = { { "GrassFerns", 3 }, { "GrassMoss", 2 } },
				Density = { Tree = 7, Bush = 4, Rock = 1.6, Cover = 20 },
			},
			Waterside = {
				Trees = { { "TreeWeeping", 3 }, { "TreeBlossom", 1 } },
				Bushes = { { "BushBoxwood", 1 } },
				Rocks = { { "RockMossy", 2 }, { "RockFlat", 1 } },
				Cover = { { "GrassTall", 3 }, { "GrassMoss", 1 } },
				Density = { Tree = 3, Bush = 2, Rock = 2, Cover = 24 },
			},
		},
	}),
	-- Asphodel: pale ghost trees over grey asphodel meadows; dead trees and standing stones on the ash.
	Asphodel = freezeZone({
		Ground = { Grass = "Meadow", LeafyGrass = "Meadow", Snow = "Ashen", Asphalt = "Ashen", Ground = "Ashen", Mud = "Ashen", Slate = "Ashen", Rock = "Ashen", Basalt = "Ashen" },
		Shore = "Meadow",
		Frame = 1.8,
		Groups = {
			Meadow = {
				Trees = { { "TreeGhost", 4 }, { "TreeDead", 1 } },
				Bushes = { { "BushJuniper", 1 } },
				Rocks = { { "RockBoulder", 2 }, { "RockMenhir", 1 } },
				Cover = { { "GrassAsphodel", 5 }, { "GrassMeadow", 1 } },
				Density = { Tree = 3, Bush = 1.2, Rock = 1.4, Cover = 24 },
			},
			Ashen = {
				Trees = { { "TreeDead", 3 }, { "TreeGhost", 1 } },
				Rocks = { { "RockBoulder", 2 }, { "RockMenhir", 2 }, { "RockRubble", 1 } },
				Cover = { { "GrassAsphodel", 2 }, { "PebblesGrey", 2 } },
				Density = { Tree = 1.6, Rock = 2.2, Cover = 9 },
			},
		},
	}),
	-- Olympus: olive groves and cypress spires on the slopes, lavender and wildflowers underneath.
	Olympus = freezeZone({
		Ground = { LeafyGrass = "Grove", Grass = "Grove", Ground = "Grove", Asphalt = "Grove" },
		Frame = 1.6,
		Groups = {
			Grove = {
				Trees = { { "TreeOlive", 5 }, { "TreeCypress", 4 }, { "TreeSpread", 1 } },
				Bushes = { { "BushLilac", 2 }, { "BushBoxwood", 2 } },
				Rocks = { { "RockBoulder", 2 }, { "RockFlat", 2 }, { "RockSplit", 1 } },
				Cover = { { "GrassLavender", 3 }, { "GrassWildflowers", 3 }, { "GrassMeadow", 2 } },
				Density = { Tree = 7, Bush = 5, Rock = 2, Cover = 30 }, -- islands: little ground, so it is used fully
			},
		},
	}),
	-- Frostveil: snow-capped pine forest; the packed-snow tracks stay mostly open.
	Frostveil = freezeZone({
		Ground = { Snow = "Taiga", Sand = "Taiga", Grass = "Taiga", Concrete = "Open", Limestone = "Rocky" },
		Frame = 2.2,
		Groups = {
			Taiga = {
				Trees = { { "TreePineSnow", 5 }, { "TreePine", 3 }, { "TreePineTall", 2 }, { "TreeDead", 1 } },
				Bushes = { { "BushJuniper", 1 } },
				Rocks = { { "RockBoulderSnow", 3 }, { "RockBoulder", 1 } },
				Cover = { { "GrassFrost", 3 }, { "PebblesGrey", 1 } },
				Density = { Tree = 6, Bush = 2, Rock = 1.8, Cover = 10 },
			},
			Open = {
				Trees = { { "TreePineSnow", 1 } },
				Rocks = { { "RockBoulderSnow", 1 } },
				Cover = { { "GrassFrost", 1 } },
				Density = { Tree = 0.4, Rock = 0.6, Cover = 3 },
			},
			Rocky = {
				Trees = { { "TreePine", 1 } },
				Rocks = { { "RockBoulderSnow", 2 }, { "RockPile", 2 }, { "RockSplit", 1 } },
				Cover = { { "PebblesGrey", 2 }, { "GrassFrost", 1 } },
				Density = { Tree = 0.8, Rock = 3, Cover = 8 },
			},
		},
	}),
	-- The Labyrinth (Crete): cypress and olive over boxwood hedges and clover; dry terra rossa between.
	Labyrinth = freezeZone({
		Ground = { Grass = "Garden", LeafyGrass = "Garden", Mud = "Garden", Sand = "Dry", Concrete = "Dry", Ground = "Dry" },
		Shore = "Garden",
		Frame = 1.6,
		Groups = {
			Garden = {
				Trees = { { "TreeCypress", 4 }, { "TreeOlive", 3 }, { "TreeSpread", 1 } },
				Bushes = { { "BushBoxwood", 4 }, { "BushBerry", 1 }, { "BushLilac", 1 } },
				Rocks = { { "RockBoulder", 2 }, { "RockMossy", 1 } },
				Cover = { { "GrassClover", 2 }, { "GrassMeadow", 3 }, { "GrassWildflowers", 2 } },
				Density = { Tree = 3.6, Bush = 4, Rock = 1.2, Cover = 22 },
			},
			Dry = {
				Trees = { { "TreeOlive", 2 }, { "TreeAcacia", 1 } },
				Bushes = { { "BushTamarisk", 2 }, { "BushJuniper", 1 } },
				Rocks = { { "RockBoulderSand", 2 }, { "RockFlatSand", 2 }, { "RockPileSand", 1 } },
				Cover = { { "GrassSavanna", 3 }, { "PebblesSand", 1 } },
				Density = { Tree = 1.4, Bush = 2.4, Rock = 2.2, Cover = 10 },
			},
		},
	}),
	-- Gehenna: charred trees with ember cracks, black basalt boulders, ember grass on the ash.
	Gehenna = freezeZone({
		Ground = { Ground = "Burnt", Concrete = "Burnt", Asphalt = "Burnt", Mud = "Burnt", Basalt = "Rocky", Slate = "Rocky", Rock = "Rocky" },
		Frame = 1.6,
		Groups = {
			Burnt = {
				Trees = { { "TreeCharred", 4 }, { "TreeDead", 2 } },
				Rocks = { { "RockBoulderDark", 3 }, { "RockRubble", 1 } },
				Cover = { { "GrassEmber", 3 }, { "PebblesGrey", 1 } },
				Density = { Tree = 2.4, Rock = 2.4, Cover = 12 },
			},
			Rocky = {
				Rocks = { { "RockBoulderDark", 3 }, { "RockSplit", 1 } },
				Cover = { { "GrassEmber", 1 } },
				Density = { Rock = 2.4, Cover = 4 },
			},
		},
	}),
	-- Pandemonium: the same burnt ground, more obsidian.
	Pandemonium = freezeZone({
		Ground = { Ground = "Burnt", Slate = "Burnt", Asphalt = "Rocky", Basalt = "Rocky", Concrete = "Rocky", Limestone = "Rocky", Mud = "Burnt" },
		Frame = 1.6,
		Groups = {
			Burnt = {
				Trees = { { "TreeCharred", 3 }, { "TreeDead", 2 } },
				Rocks = { { "RockBoulderDark", 3 }, { "RockMenhir", 1 } },
				Cover = { { "GrassEmber", 3 } },
				Density = { Tree = 2, Rock = 2.4, Cover = 10 },
			},
			Rocky = {
				Rocks = { { "RockBoulderDark", 3 }, { "RockMenhir", 1 }, { "RockRubble", 1 } },
				Cover = { { "GrassEmber", 1 } },
				Density = { Rock = 2.6, Cover = 4 },
			},
		},
	}),
	-- The Sundered Fields: green war meadows (oaks, wildflowers) and the blighted, burnt stretches between.
	Sundered = freezeZone({
		Ground = { Grass = "Meadow", LeafyGrass = "Meadow", Ground = "Meadow", Asphalt = "Blight", Mud = "Blight", Basalt = "Blight" },
		Shore = "Meadow",
		Frame = 1.4,
		Groups = {
			Meadow = {
				Trees = { { "TreeOak", 3 }, { "TreeBeech", 2 }, { "TreeGreatOak", 1 }, { "TreeBirch", 1 } },
				Bushes = { { "BushBerry", 2 }, { "BushHazel", 2 } },
				Rocks = { { "RockBoulder", 2 }, { "RockMossy", 1 } },
				Cover = { { "GrassMeadow", 3 }, { "GrassWildflowers", 2 }, { "GrassTall", 1 } },
				Density = { Tree = 2.4, Bush = 3, Rock = 1.2, Cover = 20 },
			},
			Blight = {
				Trees = { { "TreeDead", 3 }, { "TreeCharred", 2 } },
				Rocks = { { "RockBoulderDark", 2 }, { "RockRubble", 2 } },
				Cover = { { "GrassSavanna", 2 }, { "GrassEmber", 1 } },
				Density = { Tree = 1.4, Rock = 2, Cover = 9 },
			},
		},
	}),
})

-- Weighted pick from { { id, weight } } with a roll in [0, 1).
function FloraBiomes.Pick(list: { Pick }?, roll: number): string?
	if not list or #list == 0 then
		return nil
	end
	local total = 0
	for _, p in list do
		total += p[2]
	end
	local x = roll * total
	for _, p in list do
		x -= p[2]
		if x <= 0 then
			return p[1]
		end
	end
	return list[#list][1]
end

return table.freeze(FloraBiomes)
