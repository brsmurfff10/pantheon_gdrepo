-- Pantheon Online companions (roblox/ONLINE.md "Mounts and Companions", project 4): pure data, shared. A companion is
-- a small creature that follows the hero with ONE light utility. The server's PetService owns ownership, levels,
-- names and every utility; the client's PetController renders and animates every player's companion; StableUi lists
-- them. (Code says "pet"; players see "companion". Raids.Companions are something else: AI raid fillers.)
--
--   Pets.Defs[id] = {
--     Id, Name, Order, Rarity, Description,
--     Style        the client's procedural model: "Scarab" | "Owl" | "Fox" | "Gryphon" | "Wisp" | "Sprite" | "Cat" | "Golem"
--     Colors       { Body, Accent, Trim, Glow } (Color3)
--     Fly          true: hovers and swoops (else it hops / trots on the ground)
--     Size         studs, the model's rough height at tier 1 (tiers grow it: Pets.TierScale)
--     Utility      { Kind, Values = { tier1, tier2, tier3 }, Radius? = { tier1, tier2, tier3 } }:
--                    "GoldMagnet"  collects your gold piles within Radius studs (Values unused)
--                    "Fetch"       carries your dropped items, runes and echoes within Radius into your bag
--                    "SecretSense" senses an unfound secret within Radius studs, flies to it and marks it
--                    "GoldFind"    +Values[t] extra gold whenever a gold pile drops for you (fraction)
--                    "Pings"       every Every s in combat, zaps the nearest foe within Radius for Values[t] of its
--                                  max health (x0.4 on elites, x0.08 on bosses)
--                    "Mend"        every Every s, heals you for Values[t] of your max health while hurt
--                    "Swift"       +Values[t] move speed out of combat (5 s without dealing or taking damage)
--                    "Forage"      on every kill, a Values[t] chance to dig up the zone's herb or ore
--     Unlock       the same kinds as Shared/Online/Mounts ("Quest", "Achievement", "Drop", "Shop", "Paragon",
--                  "Patron"); Mounts.UnlockText reads them
--   }
--   Pets.MaxLevel = 30   Pets.Tiers = { 1, 10, 25 } (the level each tier starts at)   Pets.TierNames
--   Pets.XpToNext(level) -> kills (elite x3, boss x10) to reach level + 1
--   Pets.TierOf(level) -> 1 | 2 | 3       Pets.TierScale[t] -> model scale
--   Pets.Value(def, level) -> number      Pets.Radius(def, level) -> number?
--   Pets.UtilityText(def, level) -> string   ("Collects your gold within 22 studs.")
--   Pets.NameMax (20), Pets.RenameCooldown (60 s, server-enforced: TextService filtering)
--   Pets.Get(id) -> def?   Pets.List() -> { def } (by Order)   Pets.SourceText(def) -> string

local Pets = {}

Pets.MaxLevel = 30
Pets.Tiers = table.freeze({ 1, 10, 25 })
Pets.TierNames = table.freeze({ "Young", "Grown", "Exalted" })
Pets.TierScale = table.freeze({ 1, 1.22, 1.45 })
Pets.NameMax = 20
Pets.RenameCooldown = 60
Pets.Xp = table.freeze({ Normal = 1, Elite = 3, Boss = 10 })

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local defs = {
	dawn_scarab = {
		Order = 1,
		Name = "Dawn Scarab",
		Rarity = "Common",
		Description = "A thumb-sized beetle with a sun-disc on its back. It rolls anything shiny straight to your feet.",
		Style = "Scarab",
		Colors = { Body = rgb(40, 110, 170), Accent = rgb(240, 196, 92), Trim = rgb(24, 30, 52), Glow = rgb(255, 214, 120) },
		Fly = false,
		Size = 1.3,
		Utility = { Kind = "GoldMagnet", Values = { 0, 0, 0 }, Radius = { 20, 26, 32 } },
		Unlock = { Kind = "Quest", Quest = "m1_scarab" },
	},
	kitsune_kit = {
		Order = 2,
		Name = "Kitsune Kit",
		Rarity = "Rare",
		Description = "A one-tailed fox cub of the Lantern Road. It sniffs out the coin other people drop and never gives it back.",
		Style = "Fox",
		Colors = { Body = rgb(236, 128, 56), Accent = rgb(252, 240, 222), Trim = rgb(40, 28, 30), Glow = rgb(110, 200, 255) },
		Fly = false,
		Size = 1.8,
		Utility = { Kind = "GoldFind", Values = { 0.06, 0.08, 0.1 } },
		Unlock = { Kind = "Quest", Quest = "m2_fox" },
	},
	athena_owl = {
		Order = 3,
		Name = "Owl of Athena",
		Rarity = "Rare",
		Description = "A little grey owl with silver eyes. Nothing hidden stays hidden from it for long.",
		Style = "Owl",
		Colors = { Body = rgb(150, 140, 128), Accent = rgb(230, 222, 206), Trim = rgb(90, 80, 70), Glow = rgb(200, 230, 255) },
		Fly = true,
		Size = 1.6,
		Utility = { Kind = "SecretSense", Values = { 0, 0, 0 }, Radius = { 70, 90, 110 } },
		Unlock = { Kind = "Quest", Quest = "m4_feathers" },
	},
	frost_sprite = {
		Order = 4,
		Name = "Frost Sprite",
		Rarity = "Rare",
		Description = "A snowflake with opinions. It hums a cold little song that knits wounds shut.",
		Style = "Sprite",
		Colors = { Body = rgb(200, 236, 255), Accent = rgb(120, 190, 255), Trim = rgb(255, 255, 255), Glow = rgb(150, 220, 255) },
		Fly = true,
		Size = 1.4,
		Utility = { Kind = "Mend", Values = { 0.01, 0.0125, 0.015 }, Every = 3 },
		Unlock = { Kind = "Quest", Quest = "m5_skald" },
	},
	ember_wisp = {
		Order = 5,
		Name = "Ember Wisp",
		Rarity = "Legendary",
		Description = "A spark that escaped the Ledger of Ash. It spits tiny bolts at anything that threatens its new friend.",
		Style = "Wisp",
		Colors = { Body = rgb(255, 140, 50), Accent = rgb(255, 220, 120), Trim = rgb(120, 30, 20), Glow = rgb(255, 120, 40) },
		Fly = true,
		Size = 1.3,
		Utility = { Kind = "Pings", Values = { 0.02, 0.025, 0.03 }, Radius = { 28, 32, 36 }, Every = 2.5 },
		Unlock = { Kind = "Quest", Quest = "m7_fire" },
	},
	shadow_cat = {
		Order = 6,
		Name = "Shadow Cat",
		Rarity = "Legendary",
		Description = "A black cat with lantern eyes that walks where the light doesn't. Follow it and you'll always be a step ahead.",
		Style = "Cat",
		Colors = { Body = rgb(34, 30, 44), Accent = rgb(70, 60, 96), Trim = rgb(20, 18, 26), Glow = rgb(190, 255, 120) },
		Fly = false,
		Size = 1.5,
		Utility = { Kind = "Swift", Values = { 0.05, 0.065, 0.08 } },
		Unlock = { Kind = "Achievement", Achievement = "secrets_25" },
	},
	mini_golem = {
		Order = 7,
		Name = "Mini-Golem",
		Rarity = "Rare",
		Description = "A knee-high sandstone golem that digs while you fight. Mostly it finds rocks. Sometimes the rocks are ore.",
		Style = "Golem",
		Colors = { Body = rgb(196, 160, 110), Accent = rgb(120, 96, 70), Trim = rgb(80, 60, 44), Glow = rgb(120, 220, 255) },
		Fly = false,
		Size = 1.9,
		Utility = { Kind = "Forage", Values = { 0.08, 0.11, 0.14 } },
		Unlock = { Kind = "Achievement", Achievement = "gather_50" },
	},
	baby_gryphon = {
		Order = 8,
		Name = "Gryphon Chick",
		Rarity = "Legendary",
		Description = "A fluffy gryphon chick from the Agora's aviary. It fetches everything you drop and expects praise for it.",
		Style = "Gryphon",
		Colors = { Body = rgb(236, 210, 150), Accent = rgb(250, 246, 236), Trim = rgb(200, 130, 50), Glow = rgb(255, 224, 150) },
		Fly = true,
		Size = 1.8,
		Utility = { Kind = "Fetch", Values = { 0, 0, 0 }, Radius = { 16, 20, 24 } },
		Unlock = { Kind = "Shop", Ambrosia = 600 },
	},
}

local list = {}
for id, def in defs do
	def.Id = id
	table.freeze(def.Colors)
	table.freeze(def.Utility.Values)
	if def.Utility.Radius then
		table.freeze(def.Utility.Radius)
	end
	table.freeze(def.Utility)
	table.freeze(def.Unlock)
	table.freeze(def)
	table.insert(list, def)
end
table.sort(list, function(a, b)
	return a.Order < b.Order
end)

Pets.Defs = table.freeze(defs)

function Pets.Get(id: any): any
	return if type(id) == "string" then defs[id] else nil
end

function Pets.List(): { any }
	return table.clone(list)
end

function Pets.XpToNext(level: number): number
	return 10 + 4 * math.max(math.floor(level), 1)
end

function Pets.TierOf(level: any): number
	local n = tonumber(level) or 1
	if n >= Pets.Tiers[3] then
		return 3
	elseif n >= Pets.Tiers[2] then
		return 2
	end
	return 1
end

function Pets.Value(def: any, level: any): number
	local values = def and def.Utility and def.Utility.Values
	return if values then values[Pets.TierOf(level)] or 0 else 0
end

function Pets.Radius(def: any, level: any): number?
	local radius = def and def.Utility and def.Utility.Radius
	return if radius then radius[Pets.TierOf(level)] else nil
end

local function pct(x: number): string
	local v = x * 100
	return if math.abs(v - math.floor(v + 0.5)) < 0.01 then `{math.floor(v + 0.5)}%` else `{string.format("%.1f", v)}%`
end

function Pets.UtilityText(def: any, level: any): string
	if not def then
		return ""
	end
	local u = def.Utility
	local value = Pets.Value(def, level)
	local radius = Pets.Radius(def, level)
	if u.Kind == "GoldMagnet" then
		return `Collects your gold piles within {radius} studs.`
	elseif u.Kind == "Fetch" then
		return `Fetches your items, runes and echoes within {radius} studs into your bag.`
	elseif u.Kind == "SecretSense" then
		return `Senses hidden secrets within {radius} studs, flies to them and marks them.`
	elseif u.Kind == "GoldFind" then
		return `+{pct(value)} gold whenever gold drops for you.`
	elseif u.Kind == "Pings" then
		return `In combat, zaps the nearest foe within {radius} studs every {u.Every} s.`
	elseif u.Kind == "Mend" then
		return `Heals {pct(value)} of your max health every {u.Every} s while you're hurt.`
	elseif u.Kind == "Swift" then
		return `+{pct(value)} move speed out of combat.`
	elseif u.Kind == "Forage" then
		return `{pct(value)} chance per kill to dig up the zone's herbs or ore.`
	end
	return ""
end

function Pets.SourceText(def: any): string
	local module = script.Parent:FindFirstChild("Mounts")
	local ok, Mounts = pcall(require, module :: ModuleScript)
	return if ok and type(Mounts) == "table" then Mounts.UnlockText(def and def.Unlock) else ""
end

return table.freeze(Pets)
