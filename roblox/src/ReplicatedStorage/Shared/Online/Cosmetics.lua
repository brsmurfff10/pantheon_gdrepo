-- Pantheon Online vanity cosmetics and the Ambrosia shop: pure data, shared. Cosmetics never change power: they are
-- looks only. Server: Services/Online/CosmeticService (ownership, Ambrosia, purchases, receipts). Client:
-- Controllers/Online/CosmeticFx (draws every hero's equipped set) and ShopUi (the shop, N).
--
-- Slots (one equipped per slot):
--   Back    wings or a cape, hung from the hero's chest bone
--   Aura    a halo, orbiting wisps, falling petals, sparks...
--   Trail   a ribbon behind the weapon while attacking
--   Steps   footprints and little bursts where the hero walks
--
--   Cosmetics.Defs[id] = {
--     Id, Name, Slot, Order, Rarity (OnlineUi rarities: "Magic" | "Rare" | "Legendary" | "Mythic"), Description,
--     Style        the client's procedural look (CosmeticFx): Back "Feather" | "Ember" | "Void" | "Butterfly" |
--                  "Crystal" | "Bone" | "Cape"; Aura "Halo" | "Wisps" | "Petals" | "Storm" | "Embers" | "Snow";
--                  Trail "Ribbon" | "Fire" | "Spark" | "Prism"; Steps "Prints" with Burst "Petals" | "Embers" |
--                  "Frost" | "Stars" | "Coins" | "Ripple"
--     Colors       { Main, Accent, Glow } (Color3)
--     Burst?       Steps only: the little burst at each footprint
--     Fx?          Capes only: the hem's extra ("Stars" | "Embers" | "Glow" | "Gold"; none: a plain cloth hem)
--     Cost         { Ambrosia = n } (the shop) or { Gold = n } (the shop, for gold)
--     Unlock?      { Kind = "Achievement", Achievement = id }: not sold; granted with that achievement
--                  { Kind = "Arena", Tier = rankTierId }: not sold; an arena season reward (Seasons.ArenaRewards,
--                  granted by RatingService through CosmeticService.Grant when a season closes)
--   }
--   Cosmetics.Slots                 { "Back", "Aura", "Trail", "Steps" } (shop tab order)
--   Cosmetics.SlotLabels            { [slot] = "Wings & Capes" ... }
--   Cosmetics.Get(id) -> def?       Cosmetics.List(slot?) -> { def } (by slot, then Order)
--   Cosmetics.Bundles               { { Id, ProductId, Robux, Ambrosia, Bonus, Name } }: Ambrosia sold for Robux as
--                                   developer products. ProductId 0 = not created on Roblox yet (the shop shows the
--                                   bundle as "coming soon"; Studio grants it for free as a test purchase).
--   Cosmetics.BundleByProduct(productId) -> bundle?
--   Cosmetics.Featured(day) -> { id }   the day's FEATURED_COUNT discounted shop items (same for every server)
--   Cosmetics.Price(def, day) -> (currency: "Ambrosia" | "Gold" | nil, amount: number, discounted: boolean)
--   Cosmetics.Day(unixTime?) -> utc day number
--   Cosmetics.SourceText(def) -> string   "Unlocked by the achievement Hound of Hades" style text

local Cosmetics = {}

Cosmetics.Slots = table.freeze({ "Back", "Aura", "Trail", "Steps" })
Cosmetics.SlotLabels = table.freeze({
	Back = "Wings & Capes",
	Aura = "Auras",
	Trail = "Weapon Trails",
	Steps = "Footsteps",
})
Cosmetics.FeaturedCount = 4
Cosmetics.FeaturedDiscount = 0.25

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

-- Prices by rarity (Ambrosia).
local PRICE = { Magic = 150, Rare = 350, Legendary = 750, Mythic = 1400 }

local defs: { [string]: any } = {
	------------------------------------------------------------------------------------------------ Back: wings
	seraph_wings = {
		Slot = "Back", Order = 1, Rarity = "Legendary", Style = "Feather",
		Name = "Seraph Wings",
		Description = "Six long white pinions tipped in gold. They beat slowly when you stand and sweep back when you run.",
		Colors = { Main = rgb(250, 246, 236), Accent = rgb(240, 196, 92), Glow = rgb(255, 236, 170) },
	},
	phoenix_wings = {
		Slot = "Back", Order = 2, Rarity = "Mythic", Style = "Ember",
		Name = "Wings of the Phoenix",
		Description = "Feathers of living flame that shed embers with every beat. Hephaestus swears he didn't make them.",
		Colors = { Main = rgb(255, 120, 40), Accent = rgb(255, 214, 90), Glow = rgb(255, 160, 60) },
	},
	void_wings = {
		Slot = "Back", Order = 3, Rarity = "Mythic", Style = "Void",
		Name = "Erebus Wings",
		Description = "Torn from the first darkness. Violet light leaks between the feathers like stars through a shroud.",
		Colors = { Main = rgb(36, 20, 60), Accent = rgb(170, 90, 255), Glow = rgb(200, 120, 255) },
	},
	psyche_wings = {
		Slot = "Back", Order = 4, Rarity = "Legendary", Style = "Butterfly",
		Name = "Psyche's Wings",
		Description = "Glass-thin butterfly wings that shift from rose to sky as they catch the light.",
		Colors = { Main = rgb(255, 150, 200), Accent = rgb(130, 200, 255), Glow = rgb(255, 220, 250) },
	},
	frost_wings = {
		Slot = "Back", Order = 5, Rarity = "Legendary", Style = "Crystal",
		Name = "Frostveil Shards",
		Description = "Ice that never melts, hung in a fan of blue shards. A cold mist falls from their edges.",
		Colors = { Main = rgb(170, 225, 255), Accent = rgb(230, 250, 255), Glow = rgb(140, 210, 255) },
	},
	bone_wings = {
		Slot = "Back", Order = 6, Rarity = "Rare", Style = "Bone",
		Name = "Gehenna Bonewings",
		Description = "The bare frame of a fallen thing's wings, wrapped in smoulder. They creak.",
		Colors = { Main = rgb(232, 222, 200), Accent = rgb(255, 110, 50), Glow = rgb(255, 130, 60) },
	},
	------------------------------------------------------------------------------------------------ Back: capes
	traveler_cloak = {
		Slot = "Back", Order = 10, Rarity = "Magic", Style = "Cape",
		Name = "Traveller's Cloak",
		Description = "Sun-faded canvas and a brass clasp. Every road out of Helios' Rest starts under one.",
		Colors = { Main = rgb(150, 112, 72), Accent = rgb(214, 172, 112), Glow = rgb(240, 196, 92) },
		Cost = { Gold = 5000 },
	},
	royal_cape = {
		Fx = "Gold", Slot = "Back", Order = 11, Rarity = "Rare", Style = "Cape",
		Name = "Olympian Mantle",
		Description = "Crimson wool edged with gold thread, the kind heralds wear before kings.",
		Colors = { Main = rgb(150, 24, 36), Accent = rgb(240, 196, 92), Glow = rgb(255, 214, 120) },
	},
	starfield_cape = {
		Fx = "Stars", Slot = "Back", Order = 12, Rarity = "Legendary", Style = "Cape",
		Name = "Cloak of Nyx",
		Description = "A sweep of night sky that keeps its own stars. They drift loose as you walk.",
		Colors = { Main = rgb(18, 20, 52), Accent = rgb(120, 140, 255), Glow = rgb(210, 220, 255) },
	},
	ashen_cape = {
		Fx = "Embers", Slot = "Back", Order = 13, Rarity = "Rare", Style = "Cape",
		Name = "Ashen Mantle",
		Description = "Charcoal cloth whose hem never stops burning, and never burns away.",
		Colors = { Main = rgb(40, 36, 38), Accent = rgb(255, 110, 40), Glow = rgb(255, 140, 60) },
	},
	tide_cape = {
		Fx = "Glow", Slot = "Back", Order = 14, Rarity = "Rare", Style = "Cape",
		Name = "Tidecloak",
		Description = "Sea-green silk from the Labyrinth's drowned halls. It moves like water even in still air.",
		Colors = { Main = rgb(24, 110, 120), Accent = rgb(120, 230, 220), Glow = rgb(160, 255, 240) },
	},
	cerberus_cape = {
		Fx = "Embers", Slot = "Back", Order = 15, Rarity = "Rare", Style = "Cape",
		Name = "Hide of the Hound",
		Description = "Black fur from the court of Cerberus, still warm. Only those who beat him wear it.",
		Colors = { Main = rgb(28, 24, 26), Accent = rgb(200, 60, 40), Glow = rgb(255, 90, 50) },
		Unlock = { Kind = "Achievement", Achievement = "boss_cerberus" },
	},
	-- the Faction War's quartermasters (Shared/Online/Factions Vendor "cape": War Marks, PvP rank 3)
	concord_cape = {
		Fx = "Gold", Slot = "Back", Order = 16, Rarity = "Legendary", Style = "Cape",
		Name = "Banner-Cloak of the Concord",
		Description = "Sky-blue wool under a sun of beaten gold: the Concord of Olympus, worn where the enemy can see it.",
		Colors = { Main = rgb(70, 130, 210), Accent = rgb(255, 206, 96), Glow = rgb(255, 228, 150) },
		Unlock = { Kind = "Achievement", Achievement = "war_cape_concord" },
	},
	pact_cape = {
		Fx = "Embers", Slot = "Back", Order = 17, Rarity = "Legendary", Style = "Cape",
		Name = "Banner-Cloak of the Pact",
		Description = "Black-violet cloth stitched with asphodel, its hem smouldering green: the Chthonic Pact's colours.",
		Colors = { Main = rgb(44, 22, 66), Accent = rgb(110, 236, 160), Glow = rgb(184, 120, 255) },
		Unlock = { Kind = "Achievement", Achievement = "war_cape_pact" },
	},
	-- Coliseum season rewards (Seasons.ArenaRewards; ranked 2v2 / 3v3 peak tier): never sold
	gladiator_cape = {
		Fx = "Gold", Slot = "Back", Order = 18, Rarity = "Rare", Style = "Cape",
		Name = "Gladiator's Mantle",
		Description = "Sand-red wool with a bronze hem, handed out under the Coliseum's arches to those who reach Gold.",
		Colors = { Main = rgb(170, 64, 36), Accent = rgb(214, 150, 74), Glow = rgb(255, 196, 120) },
		Unlock = { Kind = "Arena", Tier = "Gold" },
	},
	gladiator_master_cape = {
		Fx = "Stars", Slot = "Back", Order = 19, Rarity = "Mythic", Style = "Cape",
		Name = "Cloak of the Master Gladiator",
		Description = "Imperial purple scattered with the crowd's thrown stars. Only a Master of the arena wears it.",
		Colors = { Main = rgb(58, 18, 74), Accent = rgb(230, 120, 255), Glow = rgb(255, 214, 140) },
		Unlock = { Kind = "Arena", Tier = "Master" },
	},
	------------------------------------------------------------------------------------------------ Aura
	golden_halo = {
		Slot = "Aura", Order = 1, Rarity = "Legendary", Style = "Halo",
		Name = "Golden Halo",
		Description = "A ring of light over your head. Insufferable. Beautiful.",
		Colors = { Main = rgb(255, 214, 110), Accent = rgb(255, 245, 200), Glow = rgb(255, 220, 130) },
	},
	spirit_wisps = {
		Slot = "Aura", Order = 2, Rarity = "Rare", Style = "Wisps",
		Name = "Lantern Wisps",
		Description = "Three hitodama from the Lantern Road that decided they like you.",
		Colors = { Main = rgb(120, 220, 255), Accent = rgb(200, 245, 255), Glow = rgb(130, 220, 255) },
	},
	sakura_drift = {
		Slot = "Aura", Order = 3, Rarity = "Magic", Style = "Petals",
		Name = "Sakura Drift",
		Description = "Pink petals fall around you wherever you stand.",
		Colors = { Main = rgb(255, 170, 200), Accent = rgb(255, 225, 235), Glow = rgb(255, 190, 215) },
	},
	storm_crown = {
		Slot = "Aura", Order = 4, Rarity = "Mythic", Style = "Storm",
		Name = "Crown of Zeus",
		Description = "Arcs of lightning crackle around your shoulders. Small thunder follows you.",
		Colors = { Main = rgb(150, 200, 255), Accent = rgb(255, 255, 255), Glow = rgb(160, 210, 255) },
	},
	cinder_aura = {
		Slot = "Aura", Order = 5, Rarity = "Rare", Style = "Embers",
		Name = "Cinder Veil",
		Description = "Embers rise off you like heat off a forge.",
		Colors = { Main = rgb(255, 120, 40), Accent = rgb(255, 210, 120), Glow = rgb(255, 140, 50) },
	},
	winter_aura = {
		Slot = "Aura", Order = 6, Rarity = "Magic", Style = "Snow",
		Name = "Frostbreath",
		Description = "A private snowfall. Frostveil's spirits send their regards.",
		Colors = { Main = rgb(235, 245, 255), Accent = rgb(170, 220, 255), Glow = rgb(200, 235, 255) },
		Unlock = { Kind = "Achievement", Achievement = "zones_5" },
	},
	gladiator_storm = {
		Slot = "Aura", Order = 7, Rarity = "Legendary", Style = "Storm",
		Name = "Roar of the Crowd",
		Description = "Pale lightning that crackles like applause. Earned at Platinum in a Coliseum season.",
		Colors = { Main = rgb(210, 226, 240), Accent = rgb(255, 255, 255), Glow = rgb(190, 220, 245) },
		Unlock = { Kind = "Arena", Tier = "Platinum" },
	},
	gladiator_halo = {
		Slot = "Aura", Order = 8, Rarity = "Mythic", Style = "Halo",
		Name = "Grand Gladiator's Laurel",
		Description = "A crimson-gold ring of light, the Coliseum's highest honour: Grandmaster in a season.",
		Colors = { Main = rgb(255, 90, 60), Accent = rgb(255, 222, 130), Glow = rgb(255, 150, 90) },
		Unlock = { Kind = "Arena", Tier = "Grandmaster" },
	},
	------------------------------------------------------------------------------------------------ Trail
	solar_trail = {
		Slot = "Trail", Order = 1, Rarity = "Rare", Style = "Ribbon",
		Name = "Solar Arc",
		Description = "Every swing leaves a band of sunlight hanging in the air.",
		Colors = { Main = rgb(255, 210, 100), Accent = rgb(255, 250, 220), Glow = rgb(255, 200, 90) },
	},
	frost_trail = {
		Slot = "Trail", Order = 2, Rarity = "Rare", Style = "Ribbon",
		Name = "Frostbite Edge",
		Description = "A pale blue wake that frosts over as it fades.",
		Colors = { Main = rgb(140, 210, 255), Accent = rgb(240, 250, 255), Glow = rgb(150, 220, 255) },
	},
	hellfire_trail = {
		Slot = "Trail", Order = 3, Rarity = "Legendary", Style = "Fire",
		Name = "Hellfire Wake",
		Description = "Your blade drags fire behind it, and the fire spits sparks.",
		Colors = { Main = rgb(255, 90, 30), Accent = rgb(255, 220, 110), Glow = rgb(255, 120, 40) },
	},
	thunder_trail = {
		Slot = "Trail", Order = 4, Rarity = "Legendary", Style = "Spark",
		Name = "Thunderstroke",
		Description = "A jagged white-blue streak, with a crackle of static at the end of every swing.",
		Colors = { Main = rgb(170, 210, 255), Accent = rgb(255, 255, 255), Glow = rgb(170, 210, 255) },
	},
	prism_trail = {
		Slot = "Trail", Order = 5, Rarity = "Mythic", Style = "Prism",
		Name = "Iris's Prism",
		Description = "The messenger goddess's rainbow, split across every strike.",
		Colors = { Main = rgb(255, 80, 120), Accent = rgb(120, 220, 255), Glow = rgb(255, 255, 255) },
	},
	shadow_trail = {
		Slot = "Trail", Order = 6, Rarity = "Magic", Style = "Ribbon",
		Name = "Umbral Wake",
		Description = "A smear of shadow that clings a moment too long.",
		Colors = { Main = rgb(60, 30, 90), Accent = rgb(150, 90, 220), Glow = rgb(120, 70, 200) },
		Cost = { Gold = 8000 },
	},
	gladiator_trail = {
		Slot = "Trail", Order = 7, Rarity = "Legendary", Style = "Spark",
		Name = "Diamond Edge",
		Description = "An ice-bright streak that cuts the air like a cut gem. Earned at Diamond in a Coliseum season.",
		Colors = { Main = rgb(120, 236, 255), Accent = rgb(235, 255, 255), Glow = rgb(140, 240, 255) },
		Unlock = { Kind = "Arena", Tier = "Diamond" },
	},
	------------------------------------------------------------------------------------------------ Steps
	blossom_steps = {
		Slot = "Steps", Order = 1, Rarity = "Magic", Style = "Prints", Burst = "Petals",
		Name = "Blossom Steps",
		Description = "Flowers open in your footprints and drop their petals.",
		Colors = { Main = rgb(255, 160, 200), Accent = rgb(255, 230, 240), Glow = rgb(255, 180, 210) },
	},
	ember_steps = {
		Slot = "Steps", Order = 2, Rarity = "Rare", Style = "Prints", Burst = "Embers",
		Name = "Smouldering Tread",
		Description = "Each step scorches the ground and kicks up sparks.",
		Colors = { Main = rgb(255, 110, 40), Accent = rgb(255, 200, 90), Glow = rgb(255, 120, 40) },
	},
	frost_steps = {
		Slot = "Steps", Order = 3, Rarity = "Rare", Style = "Prints", Burst = "Frost",
		Name = "Rimewalker",
		Description = "Frost blooms where you put your feet down.",
		Colors = { Main = rgb(170, 225, 255), Accent = rgb(240, 250, 255), Glow = rgb(170, 225, 255) },
	},
	star_steps = {
		Slot = "Steps", Order = 4, Rarity = "Legendary", Style = "Prints", Burst = "Stars",
		Name = "Stardust Path",
		Description = "You walk on starlight, and a little of it stays behind.",
		Colors = { Main = rgb(200, 180, 255), Accent = rgb(255, 255, 255), Glow = rgb(210, 190, 255) },
	},
	gold_steps = {
		Slot = "Steps", Order = 5, Rarity = "Legendary", Style = "Prints", Burst = "Coins",
		Name = "Plutus's Footsteps",
		Description = "Gold coins spill from every step. They're not real. Don't try.",
		Colors = { Main = rgb(255, 205, 80), Accent = rgb(255, 240, 170), Glow = rgb(255, 210, 90) },
		Unlock = { Kind = "Achievement", Achievement = "bosses_all" },
	},
	ripple_steps = {
		Slot = "Steps", Order = 6, Rarity = "Magic", Style = "Prints", Burst = "Ripple",
		Name = "Water-Strider",
		Description = "Rings of light spread out from your feet as if the ground were a pond.",
		Colors = { Main = rgb(110, 210, 255), Accent = rgb(220, 250, 255), Glow = rgb(130, 220, 255) },
	},
}

-- Shop pictures: real renders of each item, taken in a dark booth in play and uploaded.
local ICONS: { [string]: number } = {
	seraph_wings = 125130340423307,
	phoenix_wings = 113707199744195,
	void_wings = 89234093654346,
	frost_wings = 137123160946053,
	bone_wings = 131915894533522,
	psyche_wings = 96483104271293,
	royal_cape = 133249595846341,
	traveler_cloak = 125888460851331,
	starfield_cape = 120425771978350,
	ashen_cape = 84837623470309,
	tide_cape = 83454938099934,
	cerberus_cape = 81238267896326,
	golden_halo = 74383322854450,
	spirit_wisps = 131247185208621,
	sakura_drift = 139474169804766,
	storm_crown = 97237757982703,
	cinder_aura = 104147749074886,
	winter_aura = 122798392623198,
	solar_trail = 112235920475086,
	frost_trail = 109872556583562,
	hellfire_trail = 130650473642367,
	thunder_trail = 91119638363365,
	prism_trail = 116941529865493,
	shadow_trail = 99771547100711,
	blossom_steps = 120901208718719,
	ember_steps = 81501669253888,
	frost_steps = 103127928157356,
	star_steps = 124171932337481,
	gold_steps = 87188511884093,
	ripple_steps = 82755856903511,
}

local list: { any } = {}
local slotRank = {}
for index, slot in Cosmetics.Slots do
	slotRank[slot] = index
end
for id, def in defs do
	def.Id = id
	if ICONS[id] then
		def.Icon = `rbxassetid://{ICONS[id]}`
	end
	if not def.Unlock and not def.Cost then
		def.Cost = { Ambrosia = PRICE[def.Rarity] or 500 }
	end
	table.freeze(def.Colors)
	if def.Cost then
		table.freeze(def.Cost)
	end
	if def.Unlock then
		table.freeze(def.Unlock)
	end
	table.freeze(def)
	table.insert(list, def)
end
table.sort(list, function(a, b)
	if a.Slot ~= b.Slot then
		return (slotRank[a.Slot] or 99) < (slotRank[b.Slot] or 99)
	end
	if a.Order ~= b.Order then
		return a.Order < b.Order
	end
	return a.Id < b.Id
end)
Cosmetics.Defs = table.freeze(defs)

function Cosmetics.Get(id: any): any?
	return if type(id) == "string" then defs[id] else nil
end

function Cosmetics.List(slot: string?): { any }
	if not slot then
		return list
	end
	local out = {}
	for _, def in list do
		if def.Slot == slot then
			table.insert(out, def)
		end
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Ambrosia bundles (developer products)
----------------------------------------------------------------------------------------------------

-- ProductId: set each to the developer product's id once it exists on Roblox (Creator Hub > Monetization >
-- Developer Products, or Open Cloud). 0 = not created yet. Created 2026-12-24 in universe 10773630789.
Cosmetics.Bundles = table.freeze({
	table.freeze({ Id = "ambrosia_1", Name = "A Sip of Ambrosia", ProductId = 3751821906, Robux = 99, Ambrosia = 100, Bonus = 0 }),
	table.freeze({ Id = "ambrosia_2", Name = "A Cup of Ambrosia", ProductId = 3751821991, Robux = 399, Ambrosia = 400, Bonus = 50 }),
	table.freeze({ Id = "ambrosia_3", Name = "An Amphora", ProductId = 3751822001, Robux = 799, Ambrosia = 800, Bonus = 200 }),
	table.freeze({ Id = "ambrosia_4", Name = "A Feast of the Gods", ProductId = 3751822057, Robux = 1699, Ambrosia = 1700, Bonus = 500 }),
	table.freeze({ Id = "ambrosia_5", Name = "The Cup of Hebe", ProductId = 3751822061, Robux = 4499, Ambrosia = 4500, Bonus = 1500 }),
})

function Cosmetics.BundleByProduct(productId: any): any?
	if type(productId) ~= "number" or productId <= 0 then
		return nil
	end
	for _, bundle in Cosmetics.Bundles do
		if bundle.ProductId == productId then
			return bundle
		end
	end
	return nil
end

function Cosmetics.Bundle(id: any): any?
	for _, bundle in Cosmetics.Bundles do
		if bundle.Id == id then
			return bundle
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Featured rotation and prices
----------------------------------------------------------------------------------------------------

function Cosmetics.Day(unixTime: number?): number
	return (unixTime or os.time()) // 86400
end

local featuredCache: { day: number, ids: { string }, set: { [string]: boolean } }? = nil

function Cosmetics.Featured(day: number): { string }
	if featuredCache and featuredCache.day == day then
		return featuredCache.ids
	end
	local pool = {}
	for _, def in list do
		if def.Cost and def.Cost.Ambrosia then
			table.insert(pool, def.Id)
		end
	end
	local rng = Random.new(day * 7919 + 17)
	local ids = {}
	local set = {}
	-- one per slot first (so the row always shows a bit of everything), then fill
	for _, slot in Cosmetics.Slots do
		local choices = {}
		for _, id in pool do
			if defs[id].Slot == slot then
				table.insert(choices, id)
			end
		end
		if #choices > 0 and #ids < Cosmetics.FeaturedCount then
			local id = choices[rng:NextInteger(1, #choices)]
			table.insert(ids, id)
			set[id] = true
		end
	end
	while #ids < Cosmetics.FeaturedCount and #ids < #pool do
		local id = pool[rng:NextInteger(1, #pool)]
		if not set[id] then
			table.insert(ids, id)
			set[id] = true
		end
	end
	featuredCache = { day = day, ids = ids, set = set }
	return ids
end

function Cosmetics.IsFeatured(id: string, day: number): boolean
	Cosmetics.Featured(day)
	return featuredCache ~= nil and featuredCache.set[id] == true
end

function Cosmetics.Price(def: any, day: number): (string?, number, boolean)
	if not def or not def.Cost then
		return nil, 0, false
	end
	if def.Cost.Ambrosia then
		local amount = def.Cost.Ambrosia
		if Cosmetics.IsFeatured(def.Id, day) then
			-- round to a tidy 5
			return "Ambrosia", math.floor(amount * (1 - Cosmetics.FeaturedDiscount) / 5 + 0.5) * 5, true
		end
		return "Ambrosia", amount, false
	end
	if def.Cost.Gold then
		return "Gold", def.Cost.Gold, false
	end
	return nil, 0, false
end

function Cosmetics.SourceText(def: any): string
	local unlock = def and def.Unlock
	if unlock and unlock.Kind == "Achievement" then
		local ok, Achievements = pcall(function()
			return require(script.Parent.Achievements)
		end)
		local a = ok and Achievements.Get(unlock.Achievement)
		return if a then `Earned: the achievement {a.Name} ({a.Text})` else "Earned through an achievement"
	end
	if unlock and unlock.Kind == "Arena" then
		return `Earned in the Coliseum: reach {unlock.Tier or "a high rank"} in a ranked season (2v2 or 3v3)`
	end
	return ""
end

return Cosmetics
