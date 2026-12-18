-- Pantheon Online classes (ONLINE.md "Classes"): the class IS the character. Its ability pool is every ability from
-- the kits of its origin champions (Champions; Codex entries by Champion), its starter loadout is DefaultBody's kit.
-- The body the hero wears (hero.ChampionId, "Appearance" to players) is cosmetic: any champion, any class, and it is
-- not part of the class. Its champions are also its PATRON GODS (Shared/Online/Patrons, level 25): signatures and
-- champion passives follow the patron, not the body. The E slot is the FLEX slot: it also takes any other class's
-- Skill. Each class has a resource that ClassService (server) runs and replicates as character attributes;
-- ClassResourceUi (client) draws it.
-- Shared, pure data + helpers (Codex, LoadoutService, ClassService, HeroSetup, AbilitiesUi, ClassResourceUi).
--
-- Class = {
--   Id, DisplayName, Role ("Tank" | "Melee" | "Assassin" | "Ranged" | "Healer"), Color (Color3), Glyph (fallback icon
--   character), Description (one or two lines), Champions ({ championId }, the ability origins of its pool),
--   DefaultBody (championId: the starter kit, and the appearance a new hero of the class starts in),
--   Resource = { Name, Max, Pips? (draw as pips instead of a bar), Blurb (how it fills and what spending does) },
-- }
--
-- API:
--   Classes.Order                         { classId } in display order
--   Classes.Get(classId) -> Class?         Classes.All() -> { Class }
--   Classes.ForChampion(championId) -> classId?   the class a champion's kit (its abilities) belongs to
--   Classes.Of(hero) -> classId?           hero.Class when valid, else the class of hero.ChampionId (migration)
--   Classes.DefaultBody(classId) -> championId?
--   Classes.HasChampion(classId, championId) -> boolean
--   Classes.FlexSlot                       "E"
--   Classes.IsValid(classId) -> boolean

local Classes = {}

Classes.FlexSlot = "E"

local DEFS = {
	Guardian = {
		DisplayName = "Guardian",
		MaxHealth = 270, -- the hero's base health and move speed: the class decides, not the worn body
		MoveSpeed = 17,
		Role = "Tank",
		Color = Color3.fromRGB(226, 178, 92),
		Glyph = "◆",
		Description = "Holds the line: walls, shells and shields. Takes the hits so the party doesn't.",
		Champions = { "Khepri", "Plutus", "Bront" },
		DefaultBody = "Khepri",
		Resource = {
			Name = "Resolve",
			Max = 100,
			Blurb = "Taking damage builds Resolve. Your next Skill or Ultimate spends it all for a shield.",
		},
	},
	Slayer = {
		DisplayName = "Slayer",
		MaxHealth = 230, -- the hero's base health and move speed: the class decides, not the worn body
		MoveSpeed = 18.5,
		Role = "Melee",
		Color = Color3.fromRGB(240, 96, 70),
		Glyph = "⚔",
		Description = "Up close and relentless: combos, chains and finishers that end fights.",
		Champions = { "Korrin", "Oren", "Mammon" },
		DefaultBody = "Korrin",
		Resource = {
			Name = "Fury",
			Max = 100,
			Blurb = "Hitting enemies builds Fury; it cools out of combat. Skills and Ultimates spend it for bonus damage.",
		},
	},
	Shadow = {
		DisplayName = "Shadow",
		MaxHealth = 200, -- the hero's base health and move speed: the class decides, not the worn body
		MoveSpeed = 19.5,
		Role = "Assassin",
		Color = Color3.fromRGB(170, 110, 255),
		Glyph = "▼",
		Description = "Strikes from nowhere: hooks, charms, threads and vanishing acts.",
		Champions = { "Nyx", "Tamamo", "Ariadne" },
		DefaultBody = "Nyx",
		Resource = {
			Name = "Combo",
			Max = 5,
			Pips = true,
			Blurb = "Each Primary hit adds a Combo point. Any other ability spends them all: +12% damage per point.",
		},
	},
	Arcanist = {
		DisplayName = "Arcanist",
		MaxHealth = 190, -- the hero's base health and move speed: the class decides, not the worn body
		MoveSpeed = 18,
		Role = "Ranged",
		Color = Color3.fromRGB(90, 170, 255),
		Glyph = "★",
		Description = "Storm, star and frost from range. Chains spells into ever bigger damage.",
		Champions = { "Vex", "Thessa", "Skadi" },
		DefaultBody = "Vex",
		Resource = {
			Name = "Overload",
			Max = 100,
			Blurb = "Casting builds Overload: more damage the hotter you run. At full it vents in a burst and silences you briefly.",
		},
	},
	Oracle = {
		DisplayName = "Oracle",
		MaxHealth = 205, -- the hero's base health and move speed: the class decides, not the worn body
		MoveSpeed = 18,
		Role = "Healer",
		Color = Color3.fromRGB(110, 230, 170),
		Glyph = "✚",
		Description = "Keeps the party standing: heals, shields, cleanses and songs.",
		Champions = { "Liora", "Maren", "Ostra", "Lyra" },
		DefaultBody = "Ostra",
		Resource = {
			Name = "Grace",
			Max = 100,
			Blurb = "Healing and shielding build Grace. At full, your next healing ability heals 50% more and cleanses.",
		},
	},
}

Classes.Order = table.freeze({ "Guardian", "Slayer", "Shadow", "Arcanist", "Oracle" })

local byChampion: { [string]: string } = {}
local list = {}
for _, id in Classes.Order do
	local def = DEFS[id]
	def.Id = id
	table.freeze(def.Champions)
	table.freeze(def.Resource)
	for _, championId in def.Champions do
		byChampion[championId] = id
	end
	table.insert(list, table.freeze(def))
end

function Classes.Get(classId: any): any
	return if type(classId) == "string" then DEFS[classId] else nil
end

function Classes.All(): { any }
	return table.clone(list)
end

function Classes.IsValid(classId: any): boolean
	return type(classId) == "string" and DEFS[classId] ~= nil
end

function Classes.ForChampion(championId: any): string?
	return if type(championId) == "string" then byChampion[championId] else nil
end

function Classes.HasChampion(classId: any, championId: any): boolean
	return type(championId) == "string" and Classes.IsValid(classId) and byChampion[championId] == classId
end

-- The class's base { MaxHealth, MoveSpeed } (an Online hero's body stats; the worn body is only a look).
function Classes.Body(classId: any): { MaxHealth: number, MoveSpeed: number }?
	local def = Classes.Get(classId)
	if def and def.MaxHealth and def.MoveSpeed then
		return { MaxHealth = def.MaxHealth, MoveSpeed = def.MoveSpeed }
	end
	return nil
end

function Classes.DefaultBody(classId: any): string?
	local def = Classes.Get(classId)
	return if def then def.DefaultBody else nil
end

function Classes.Of(hero: any): string?
	if type(hero) ~= "table" then
		return nil
	end
	if Classes.IsValid(hero.Class) then
		return hero.Class
	end
	return Classes.ForChampion(hero.ChampionId)
end

return table.freeze(Classes)
