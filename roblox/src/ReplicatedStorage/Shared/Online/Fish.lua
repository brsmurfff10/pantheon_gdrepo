-- Pantheon Online fish (roblox/ONLINE.md "Gathering, fishing, professions"): every species, where and when it bites,
-- its rarity, weight and price, and the fight tuning of the fishing minigame. Pure data, shared: the server's
-- FishingService rolls the catch and checks the fight time, the client's FishingUi plays the minigame and
-- ProfessionsUi draws the Fish Journal from the same table.
--
--   Fish.Rarities                 { { Id, Name, Color, Weight, Difficulty } } Common .. Trophy (roll weights)
--   Fish.Rarity(id) -> rarity?    Fish.RarityIndex(id) -> 1..5
--   Fish.Difficulty[d]            { Zone (sweet-zone width 0..1), Rate (progress / s inside it), Drain (progress / s
--                                 outside), Surge (tension kick), SurgeEvery (s), Rise / Fall (tension / s holding /
--                                 releasing) }: the fight. The server never lands a fish faster than MinFight(d).
--   Fish.MinFight(d) -> seconds   the fastest legal fight (a perfect player), with a little slack
--   Fish.Species[id]              { Id, Name, Zone? (nil = any water), Rarity, Weight = { min, max } (lb), Price
--                                 (gold, at the average weight), Req (Fishing level), Time? = { phase }, Weather? =
--                                 { state }, Color, Accent, Size (model scale), Text, Junk? }
--   Fish.List                     species in journal order (zone ladder, then rarity)
--   Fish.ForZone(zoneId) -> { species }   what can bite there (its own fish, then the any-water ones)
--   Fish.MaterialId(fishId) -> "fish_<id>"; Fish.FromMaterial(materialId) -> fishId?
--   Fish.Roll(rng, zoneId, ctx) -> species?   ctx = { Skill, Luck, Phase, Weather }: picks a rarity (luck shifts the
--                                 weight toward the rare end), then a species of it that may bite now
--   Fish.RollWeight(rng, species, luck) -> number (lb, 2 decimals)
--   Fish.PriceOf(species, weight) -> gold

local Fish = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

Fish.Rarities = table.freeze({
	table.freeze({ Id = "Common", Name = "Common", Color = rgb(200, 200, 200), Weight = 60, Difficulty = 1 }),
	table.freeze({ Id = "Uncommon", Name = "Uncommon", Color = rgb(61, 220, 110), Weight = 26, Difficulty = 2 }),
	table.freeze({ Id = "Rare", Name = "Rare", Color = rgb(90, 140, 255), Weight = 10, Difficulty = 3 }),
	table.freeze({ Id = "Epic", Name = "Epic", Color = rgb(224, 76, 255), Weight = 3.4, Difficulty = 4 }),
	table.freeze({ Id = "Trophy", Name = "Trophy", Color = rgb(255, 160, 40), Weight = 0.6, Difficulty = 5 }),
})
local rarityIndex: { [string]: number } = {}
for index, rarity in Fish.Rarities do
	rarityIndex[rarity.Id] = index
end

function Fish.Rarity(id: any): any
	local index = rarityIndex[id]
	return if index then Fish.Rarities[index] else nil
end

function Fish.RarityIndex(id: any): number
	return rarityIndex[id] or 1
end

-- The fight: hold to reel (tension rises), let go (it falls); progress fills while the tension sits in the sweet zone
-- (centred at 0.55), drains outside it; tension at 1 snaps the line.
Fish.Difficulty = table.freeze({
	table.freeze({ Zone = 0.42, Rate = 0.36, Drain = 0.10, Surge = 0.16, SurgeEvery = 1.7, Rise = 0.75, Fall = 0.55 }),
	table.freeze({ Zone = 0.36, Rate = 0.30, Drain = 0.12, Surge = 0.22, SurgeEvery = 1.4, Rise = 0.8, Fall = 0.6 }),
	table.freeze({ Zone = 0.30, Rate = 0.25, Drain = 0.14, Surge = 0.28, SurgeEvery = 1.2, Rise = 0.85, Fall = 0.62 }),
	table.freeze({ Zone = 0.25, Rate = 0.21, Drain = 0.16, Surge = 0.34, SurgeEvery = 1.0, Rise = 0.9, Fall = 0.65 }),
	table.freeze({ Zone = 0.21, Rate = 0.18, Drain = 0.18, Surge = 0.40, SurgeEvery = 0.85, Rise = 0.95, Fall = 0.7 }),
})
Fish.SweetCentre = 0.55
Fish.StartProgress = 0.2
Fish.MaxFight = 60 -- the fish gets away after this long

function Fish.MinFight(d: number): number
	local tuning = Fish.Difficulty[math.clamp(math.floor(d), 1, #Fish.Difficulty)]
	return math.max((1 - Fish.StartProgress) / tuning.Rate * 0.85 - 0.35, 1)
end

----------------------------------------------------------------------------------------------------
-- Species
----------------------------------------------------------------------------------------------------

local species: { [string]: any } = {}
local order: { string } = {}

-- id, name, zone, rarity, { min, max } lb, price, req, color, accent, size, text, extra?
local function add(id: string, name: string, zone: string?, rarity: string, weight: { number }, price: number, req: number, color: Color3, accent: Color3, size: number, text: string, extra: any?)
	local def = {
		Id = id, Name = name, Zone = zone, Rarity = rarity, Weight = table.freeze(weight), Price = price, Req = req,
		Color = color, Accent = accent, Size = size, Text = text,
	}
	for k, v in extra or {} do
		def[k] = if type(v) == "table" then table.freeze(v) else v
	end
	species[id] = table.freeze(def)
	table.insert(order, id)
end

-- Any water (junk: the low-skill misses)
add("junk_sandal", "Waterlogged Sandal", nil, "Common", { 0.4, 0.9 }, 1, 1, rgb(122, 96, 70), rgb(90, 70, 50), 0.8, "Someone walked home with one foot wet.", { Junk = true })
add("junk_amphora", "Cracked Amphora", nil, "Common", { 2, 4 }, 2, 1, rgb(176, 108, 70), rgb(40, 30, 26), 0.9, "Empty. Whatever it held, the river drank it.", { Junk = true })

-- Sunscorched Outskirts (tier 1): the oasis pools of Helios' Rest and the Last Well
add("oasis_minnow", "Oasis Minnow", "Outskirts", "Common", { 0.2, 0.6 }, 3, 1, rgb(196, 200, 170), rgb(130, 150, 120), 0.6, "Silver flickers that live off the dates that fall into the pool.")
add("sun_carp", "Sun Carp", "Outskirts", "Common", { 1.5, 4 }, 4, 1, rgb(230, 170, 70), rgb(200, 110, 40), 1, "Basks at the surface at noon. Tastes faintly of honey.")
add("scarab_perch", "Scarab Perch", "Outskirts", "Uncommon", { 1, 3 }, 9, 2, rgb(60, 110, 140), rgb(212, 170, 60), 0.9, "Its scales shine like a beetle's back.")
add("lotus_koi", "Lotus Koi", "Outskirts", "Rare", { 3, 7 }, 24, 4, rgb(250, 240, 230), rgb(240, 110, 120), 1.1, "Sacred to the temple; the priests swear they never ate one.", { Time = { "Day", "Dawn" } })
add("nile_whiskerfish", "Nile Whiskerfish", "Outskirts", "Rare", { 5, 12 }, 26, 4, rgb(96, 86, 70), rgb(160, 140, 110), 1.2, "Only rises after dark, feeling for crumbs with its long whiskers.", { Time = { "Night", "Dusk" } })
add("ra_goldfin", "Ra's Goldfin", "Outskirts", "Epic", { 4, 9 }, 70, 7, rgb(255, 208, 80), rgb(255, 150, 40), 1.1, "Catches the first and last light of the day on its fins.", { Time = { "Dawn", "Dusk" } })
add("sobek_gar", "Sobek's Gar", "Outskirts", "Trophy", { 30, 70 }, 220, 9, rgb(80, 110, 70), rgb(214, 162, 52), 1.9, "A crocodile-toothed giant. The god of the Nile would want it back.")

-- The Lantern Road (tier 2)
add("lantern_ayu", "Lantern Ayu", "Yomi", "Common", { 0.4, 1 }, 6, 6, rgb(170, 190, 150), rgb(255, 190, 110), 0.7, "Drawn to the lantern light on the water.")
add("yamame_trout", "Yamame Trout", "Yomi", "Common", { 1, 3 }, 7, 6, rgb(150, 160, 170), rgb(170, 90, 120), 0.9, "Its spotted flanks match the river stones.")
add("kappa_catfish", "Kappa's Catfish", "Yomi", "Uncommon", { 4, 9 }, 15, 7, rgb(80, 120, 70), rgb(150, 190, 90), 1.1, "Kappa keep them as pets. Bow before you take one.")
add("ghost_koi", "Ghost Koi", "Yomi", "Rare", { 4, 9 }, 40, 9, rgb(220, 230, 255), rgb(150, 120, 255), 1.1, "Translucent; you can see the moon through it.", { Time = { "Night" } })
add("mist_eel", "Mist Eel", "Yomi", "Epic", { 3, 8 }, 110, 11, rgb(170, 180, 200), rgb(90, 100, 140), 1.3, "Swims as easily through fog as through water.", { Weather = { "Mist", "Rain" } })
add("namazu", "Namazu the Quaker", "Yomi", "Trophy", { 60, 140 }, 340, 13, rgb(70, 60, 50), rgb(200, 160, 90), 2, "The catfish whose thrashing shakes the islands. It is smaller than the stories. Barely.")

-- The Fields of Asphodel (tier 3)
add("lethe_smelt", "Lethe Smelt", "Asphodel", "Common", { 0.3, 0.8 }, 9, 12, rgb(190, 200, 210), rgb(120, 130, 150), 0.6, "Eat one and forget what you had for breakfast.")
add("styx_pike", "Styx Pike", "Asphodel", "Common", { 3, 8 }, 11, 12, rgb(70, 80, 90), rgb(40, 44, 52), 1.1, "Black as the river it swears by.")
add("shade_eel", "Shade Eel", "Asphodel", "Uncommon", { 2, 6 }, 22, 13, rgb(60, 50, 80), rgb(140, 110, 200), 1.2, "Half there. Hold it tightly.")
add("obol_fish", "Obol Fish", "Asphodel", "Rare", { 2, 5 }, 60, 15, rgb(120, 130, 110), rgb(220, 180, 70), 1, "Always found with a coin in its mouth. Charon's tip jar.")
add("soul_salmon", "Soul Salmon", "Asphodel", "Epic", { 6, 14 }, 150, 17, rgb(150, 200, 255), rgb(90, 140, 255), 1.3, "Swims upstream toward the living when the soul tide rises.", { Weather = { "SoulTide" } })
add("ferryman_pike", "The Ferryman's Pike", "Asphodel", "Trophy", { 50, 110 }, 460, 19, rgb(40, 46, 56), rgb(110, 230, 200), 2, "Older than the ferry. It has bitten off more oars than Charon can count.")

-- The Shattered Heights (tier 4): sky pools
add("cloud_minnow", "Cloud Minnow", "Olympus", "Common", { 0.3, 0.7 }, 12, 18, rgb(230, 240, 255), rgb(170, 200, 240), 0.6, "Fluffy. Somehow.")
add("nectar_trout", "Nectar Trout", "Olympus", "Common", { 2, 5 }, 14, 18, rgb(240, 200, 120), rgb(220, 140, 90), 0.9, "Fattened on spilled nectar from the god's tables.")
add("thunder_bass", "Thunder Bass", "Olympus", "Uncommon", { 4, 9 }, 28, 19, rgb(70, 90, 160), rgb(255, 230, 110), 1.1, "Hums with static. Don't hold it in the rain.")
add("golden_dace", "Golden Dace", "Olympus", "Rare", { 1, 3 }, 75, 21, rgb(255, 215, 100), rgb(255, 250, 220), 0.8, "Solid gold scales over a very surprised fish.")
add("ichor_koi", "Ichor Koi", "Olympus", "Epic", { 5, 11 }, 190, 23, rgb(255, 230, 150), rgb(255, 190, 40), 1.2, "Glows with the gods' golden blood.", { Time = { "Night", "Dusk" } })
add("poseidon_herald", "Poseidon's Herald", "Olympus", "Trophy", { 40, 90 }, 560, 25, rgb(40, 120, 160), rgb(160, 240, 255), 1.9, "Carries messages for the sea god. This one will be late.")

-- The Drowned Glacier (tier 5)
add("ice_char", "Ice Char", "Frostveil", "Common", { 1, 3 }, 16, 24, rgb(200, 220, 230), rgb(230, 110, 90), 0.9, "Red-bellied and cold to the bone.")
add("fjord_cod", "Fjord Cod", "Frostveil", "Common", { 3, 9 }, 18, 24, rgb(160, 150, 120), rgb(120, 110, 90), 1.1, "The staple of every longhouse winter.")
add("rime_pike", "Rime Pike", "Frostveil", "Uncommon", { 5, 12 }, 36, 25, rgb(170, 210, 230), rgb(90, 140, 180), 1.2, "Its teeth are icicles. Literally.")
add("glacier_salmon", "Glacier Salmon", "Frostveil", "Rare", { 8, 16 }, 95, 27, rgb(240, 140, 120), rgb(200, 220, 240), 1.3, "Leaps the melt-falls every spring.")
add("aurora_trout", "Aurora Trout", "Frostveil", "Epic", { 4, 10 }, 240, 29, rgb(110, 240, 190), rgb(190, 120, 255), 1.1, "Its colours shift with the northern lights.", { Time = { "Night" } })
add("jormungandr_fry", "Jörmungandr's Fry", "Frostveil", "Trophy", { 70, 160 }, 700, 31, rgb(60, 90, 80), rgb(150, 220, 190), 2.1, "One day it will circle the world. Today it fits on your line.")

-- The Sunken Labyrinth (tier 6)
add("reed_bream", "Reed Bream", "Labyrinth", "Common", { 1, 4 }, 20, 30, rgb(170, 180, 130), rgb(110, 130, 90), 0.9, "Hides in the marsh reeds and the palace drains.")
add("palace_mullet", "Palace Mullet", "Labyrinth", "Common", { 2, 6 }, 22, 30, rgb(160, 170, 190), rgb(60, 120, 170), 1, "Once served at Minos' table.")
add("knossos_cuttlefish", "Knossos Cuttlefish", "Labyrinth", "Uncommon", { 2, 7 }, 44, 31, rgb(200, 150, 160), rgb(120, 60, 110), 1, "Ink-writes curses on the walls of its cave.")
add("siren_snapper", "Siren Snapper", "Labyrinth", "Rare", { 6, 14 }, 115, 33, rgb(230, 90, 90), rgb(255, 200, 200), 1.2, "Sings when it bites. Don't listen.")
add("bull_grouper", "Bull Grouper", "Labyrinth", "Epic", { 30, 70 }, 290, 35, rgb(120, 80, 60), rgb(220, 200, 160), 1.6, "Horned, huge and furious. Thrives in a squall.", { Weather = { "Squall", "SeaFog" } })
add("scylla_spawn", "Scylla's Spawn", "Labyrinth", "Trophy", { 80, 180 }, 860, 37, rgb(80, 130, 120), rgb(230, 120, 140), 2.1, "Six little heads. Six little appetites.")

-- The Burning Marches (tier 7): fire rivers
add("cinder_carp", "Cinder Carp", "Gehenna", "Common", { 2, 5 }, 24, 37, rgb(110, 60, 50), rgb(255, 120, 40), 1, "Swims in fire the way other carp swim in mud.")
add("magma_minnow", "Magma Minnow", "Gehenna", "Common", { 0.4, 1 }, 25, 37, rgb(255, 120, 50), rgb(255, 220, 120), 0.6, "Glows orange. Handle with tongs.")
add("brimstone_eel", "Brimstone Eel", "Gehenna", "Uncommon", { 3, 9 }, 52, 38, rgb(220, 200, 70), rgb(140, 90, 30), 1.3, "Smells exactly as you would expect.")
add("phlegethon_pike", "Phlegethon Pike", "Gehenna", "Rare", { 8, 18 }, 135, 40, rgb(170, 40, 30), rgb(255, 160, 60), 1.3, "Hunts in the river of fire's fastest currents.")
add("salamander_koi", "Salamander Koi", "Gehenna", "Epic", { 5, 12 }, 340, 42, rgb(255, 90, 40), rgb(255, 230, 90), 1.2, "Rises when brimstone falls from the sky.", { Weather = { "Brimstone", "Ashfall" } })
add("hellmaw", "The Hellmaw", "Gehenna", "Trophy", { 120, 260 }, 1000, 44, rgb(60, 30, 30), rgb(255, 90, 30), 2.2, "All mouth. The demons feed it the slow ones.")

-- Pandemonium (tier 8)
add("gloom_perch", "Gloom Perch", "Pandemonium", "Common", { 1, 4 }, 28, 44, rgb(90, 80, 110), rgb(160, 120, 200), 0.9, "Never seen the sun. Doesn't want to.")
add("sin_eel", "Sin Eel", "Pandemonium", "Common", { 2, 6 }, 30, 44, rgb(120, 40, 80), rgb(220, 90, 150), 1.2, "Tempting. Don't.")
add("wrath_piranha", "Wrath Piranha", "Pandemonium", "Uncommon", { 1, 3 }, 60, 45, rgb(180, 50, 50), rgb(255, 200, 80), 0.8, "Furious about everything, especially you.")
add("void_angler", "Void Angler", "Pandemonium", "Rare", { 8, 20 }, 160, 47, rgb(30, 30, 50), rgb(150, 255, 240), 1.3, "Its lure shows you what you want most.")
add("eclipse_koi", "Eclipse Koi", "Pandemonium", "Epic", { 6, 13 }, 400, 48, rgb(20, 20, 30), rgb(255, 210, 120), 1.2, "Surfaces only when the sun goes dark.", { Weather = { "Eclipse", "SoulStorm" } })
add("behemoth_spawn", "Behemoth Spawn", "Pandemonium", "Trophy", { 160, 320 }, 1300, 50, rgb(70, 50, 60), rgb(255, 120, 200), 2.3, "The smallest of the great beasts. It still needs two hands and a prayer.")

Fish.Species = table.freeze(species)
Fish.List = table.freeze(order)

local byZone: { [string]: { any } } = {}
local anyWater: { any } = {}
for _, id in order do
	local def = species[id]
	if def.Zone then
		byZone[def.Zone] = byZone[def.Zone] or {}
		table.insert(byZone[def.Zone], def)
	else
		table.insert(anyWater, def)
	end
end

function Fish.ForZone(zoneId: any): { any }
	local list = table.clone(byZone[zoneId] or {})
	for _, def in anyWater do
		table.insert(list, def)
	end
	return list
end

function Fish.MaterialId(fishId: string): string
	return "fish_" .. fishId
end

function Fish.FromMaterial(materialId: any): string?
	if type(materialId) ~= "string" then
		return nil
	end
	local id = string.match(materialId, "^fish_(.+)$")
	return if id and species[id] then id else nil
end

local function allowed(def: any, ctx: any): boolean
	if def.Junk then
		return false
	end
	if (ctx.Skill or 1) < (def.Req or 1) - 2 then
		return false -- a little over your head is fine; far over is not
	end
	if def.Time and not table.find(def.Time, ctx.Phase) then
		return false
	end
	if def.Weather and not table.find(def.Weather, ctx.Weather) then
		return false
	end
	return true
end

-- Picks the catch. Luck (0 = none; ~0.1 per lure / buff, plus skill over the zone's fish) multiplies the weights of
-- Rare and better; a low skill also fishes up junk now and then. Falls back down the rarity ladder when nothing of
-- the rolled rarity may bite now.
function Fish.Roll(rng: Random, zoneId: string, ctx: any): any
	local pool = Fish.ForZone(zoneId)
	local luck = math.max(tonumber(ctx.Luck) or 0, 0)
	local junkChance = math.clamp(0.08 - (ctx.Skill or 1) * 0.004, 0.01, 0.08)
	if rng:NextNumber() < junkChance then
		local junk = {}
		for _, def in pool do
			if def.Junk then
				table.insert(junk, def)
			end
		end
		if #junk > 0 then
			return junk[rng:NextInteger(1, #junk)]
		end
	end
	local total = 0
	local weights = {}
	for index, rarity in Fish.Rarities do
		local w = rarity.Weight * (if index >= 3 then 1 + luck * (index - 1) else 1)
		weights[index] = w
		total += w
	end
	local pick = rng:NextNumber() * total
	local rolled = 1
	for index, w in weights do
		pick -= w
		if pick <= 0 then
			rolled = index
			break
		end
	end
	for index = rolled, 1, -1 do
		local candidates = {}
		local candidateWeight = 0
		for _, def in pool do
			if Fish.RarityIndex(def.Rarity) == index and allowed(def, ctx) then
				-- conditional fish (a time or a weather) are twice as likely when their moment comes
				local w = if def.Time or def.Weather then 2 else 1
				table.insert(candidates, { def, w })
				candidateWeight += w
			end
		end
		if #candidates > 0 then
			local roll = rng:NextNumber() * candidateWeight
			for _, entry in candidates do
				roll -= entry[2]
				if roll <= 0 then
					return entry[1]
				end
			end
			return candidates[#candidates][1]
		end
	end
	return nil
end

function Fish.RollWeight(rng: Random, def: any, luck: number?): number
	local lo, hi = def.Weight[1], def.Weight[2]
	-- skewed toward the light end; luck nudges it up
	local t = rng:NextNumber() ^ (1.6 - math.clamp(luck or 0, 0, 0.6))
	return math.floor((lo + (hi - lo) * t) * 100 + 0.5) / 100
end

function Fish.PriceOf(def: any, weight: number?): number
	local lo, hi = def.Weight[1], def.Weight[2]
	local mid = (lo + hi) / 2
	local w = tonumber(weight) or mid
	return math.max(math.floor(def.Price * (0.75 + 0.5 * math.clamp((w - lo) / math.max(hi - lo, 0.01), 0, 1)) + 0.5), 1)
end

return table.freeze(Fish)
