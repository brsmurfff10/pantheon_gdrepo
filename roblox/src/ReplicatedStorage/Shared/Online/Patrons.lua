-- Pantheon Online patron gods (ONLINE.md "Patrons"): at level 25 a hero pledges to one of its class's origin champions
-- (Classes[class].Champions), now worshipped as gods. Saved per class: hero.Patrons[classId] = championId (like
-- ClassLoadouts / Talents). Shared, pure data + helpers (server PatronService / LoadoutService / Codex, client
-- PatronUi / AbilitiesUi).
--
-- What a patron grants (Online only; arena / VS AI / practice / Trials never see a patron):
--   Gift        the champion's PASSIVE (ChampionDefinitions[id].Passive: Khepri, Skadi, Lyra, Tamamo) or, for a champion
--               without one, a PATRON PASSIVE below (a small unique mechanic, server Online/PatronPassives). Both follow
--               the patron, never the worn body (CombatService.PassiveOf).
--   Favoured    abilities whose Codex origin (entry.Champion) is the patron: +FavouredDamage damage / healing and
--               -FavouredCooldown cooldown.
--   Signature   signature abilities (Codex Signature: MirrorFox) need their champion as the patron.
--   Form        casting any Ultimate turns the hero into the patron's champion body for Form.Duration s
--               (+Form.Damage damage, +Form.MoveSpeed move speed), a temporary body override (character attribute
--               FormBody; ToonBody draws it) that never touches the saved appearance, class, loadout or abilities.
--
-- API:
--   Patrons.Level                          25: the level a hero can pledge at
--   Patrons.FavouredDamage / FavouredCooldown / Form = { Duration, Damage, MoveSpeed }
--   Patrons.Options(classId) -> { championId }   the class's champions (who it may pledge to)
--   Patrons.CanPledge(hero, championId) -> (ok, reason?)   reasons: "NoClass", "Level", "NotInClass"
--   Patrons.Of(hero) -> championId?         the patron of the hero's current class (valid: in the class, level 25+)
--   Patrons.Gift(championId) -> { Name, Description, Kind = "Passive" }?
--   Patrons.Tuning(championId) -> { [string]: number }?   a patron passive's numbers (nil for champion passives)
--   Patrons.Epithet(championId) -> string   the god's epithet ("the Scarab of Dawn")
--   Patrons.ChangeCost(level) -> number     gold to change a patron (the first pledge of a class is free)
--   Patrons.EmpoweredTuning(championId) -> tuning?   the patron passive's numbers + its patron set's 4-piece overrides
--   Patrons.EmpoweredText(championId) -> string?     that 4-piece line (ItemSets.Describe)
--   Patrons.Flag                            NPC dialog flag set while the current class has a patron ("Change patron")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions")) :: any
local Classes = require(script.Parent:WaitForChild("Classes")) :: any

local Patrons = {}

Patrons.Level = 25
Patrons.FavouredDamage = 0.15
Patrons.FavouredCooldown = 0.10
Patrons.Form = table.freeze({ Duration = 8, Damage = 0.10, MoveSpeed = 0.15 })
Patrons.Flag = "patron_pledged"

-- Epithets: each champion as a god of the shattered pantheon.
local EPITHETS: { [string]: string } = {
	Khepri = "the Scarab of Dawn",
	Plutus = "Lord of the Buried Hoard",
	Bront = "the Thunder-Smith",
	Korrin = "the Unbroken Fist",
	Oren = "Master of the Ink Blade",
	Mammon = "the Golden Hunger",
	Nyx = "Mother of Night",
	Tamamo = "the Nine-Tailed Fox",
	Ariadne = "Weaver of Fates",
	Vex = "the Star-Torn",
	Thessa = "Mistress of Storms",
	Skadi = "the Winter Huntress",
	Liora = "the Dawnlight",
	Maren = "Keeper of the Tides",
	Ostra = "the Rising Sun",
	Lyra = "the Songweaver",
}

-- Patron passives for the champions without a champion Passive: a small unique mechanic each (server
-- Online/PatronPassives runs them; Tuning is read there, so the numbers here are the only copy).
local PASSIVES: { [string]: { Name: string, Description: string, Tuning: { [string]: number } } } = {
	Plutus = {
		Name = "Golden Hoard",
		Description = "Each enemy you kill adds a Hoard stack (max 10, kept 20s after your last kill): -1.5% damage taken per stack. A hit over 15% of your max health spends every stack into a shield of 3% max health per stack (4s).",
		Tuning = { MaxStacks = 10, Keep = 20, Reduction = 0.015, BigHit = 0.15, ShieldPer = 0.03, ShieldTime = 4 },
	},
	Bront = {
		Name = "Anvil Heart",
		Description = "Every 4th Primary hit calls down thunder on the target: 40% of that hit as bonus damage to enemies within 6 studs, slowing them by 25% for 1.5s.",
		Tuning = { Every = 4, Fraction = 0.40, Radius = 6, Slow = 0.25, SlowTime = 1.5 },
	},
	Korrin = {
		Name = "Warpath",
		Description = "Killing an enemy grants Warpath for 5s: +8% damage per stack, up to 3 stacks (each kill refreshes it).",
		Tuning = { MaxStacks = 3, Duration = 5, DamagePer = 0.08 },
	},
	Oren = {
		Name = "Steady Brush",
		Description = "Your first hit on each enemy above 90% health is a guaranteed critical hit with +30% critical damage.",
		Tuning = { Above = 0.90, CritDamage = 0.30 },
	},
	Mammon = {
		Name = "Greed",
		Description = "+1% damage per 2,000 gold you carry (up to +10%), and enemies you kill drop 25% more gold.",
		Tuning = { GoldPer = 2000, DamagePer = 0.01, MaxDamage = 0.10, GoldFind = 0.25 },
	},
	Nyx = {
		Name = "Night's Edge",
		Description = "Hits from behind an enemy deal +20% damage. For 3s after your Mobility ability, your next hit is a guaranteed critical hit.",
		Tuning = { Behind = 0.20, Cone = 120, Window = 3 },
	},
	Ariadne = {
		Name = "Thread of Fate",
		Description = "Your hits tie a thread to the enemy: the 3rd hit on it within 4s snaps the thread and takes 1s off all your ability cooldowns (once every 2s).",
		Tuning = { Hits = 3, Window = 4, Refund = 1, Cooldown = 2 },
	},
	Vex = {
		Name = "Arcane Hunger",
		Description = "Each ability cast within 4s of your last one adds a Hunger stack (max 5): +4% damage per stack. All stacks fade after 4s without a cast.",
		Tuning = { MaxStacks = 5, Window = 4, DamagePer = 0.04 },
	},
	Thessa = {
		Name = "Static Charge",
		Description = "Every 6th ability hit arcs lightning to up to 2 other enemies within 10 studs for 30% of that hit.",
		Tuning = { Every = 6, Targets = 2, Radius = 10, Fraction = 0.30 },
	},
	Liora = {
		Name = "Radiance",
		Description = "Your overhealing becomes a shield on the target, up to 15% of its max health (6s).",
		Tuning = { Cap = 0.15, Duration = 6 },
	},
	Maren = {
		Name = "Tidewell",
		Description = "Your heals on a target below 35% health heal 40% more and wash away its slows.",
		Tuning = { Below = 0.35, Bonus = 0.40 },
	},
	Ostra = {
		Name = "Dawnlight",
		Description = "Every 8s your next heal blooms: you and allies within 8 studs of the healed target are also healed for 30% of it.",
		Tuning = { Cooldown = 8, Radius = 8, Fraction = 0.30 },
	},
}

-- Empowered gifts (ONLINE.md "Wave 9" Stream B: the patron sets' 4-piece bonus). Tuning overrides merged over the
-- patron passive's own numbers while the hero wears 4 pieces of its patron's set and is pledged to that god
-- (PatronService passes Patrons.EmpoweredTuning to PatronPassives.Attach). Text is the tooltip line. The four champion
-- passives (Khepri, Skadi, Tamamo, Lyra) have no tuning here: their sets lean on the boon / Favoured / Form bonuses.
local EMPOWERED: { [string]: { Tuning: { [string]: number }?, Text: string } } = {
	Plutus = { Tuning = { MaxStacks = 14, Reduction = 0.02, ShieldPer = 0.045 }, Text = "Golden Hoard holds 14 stacks, each -2% damage taken and 4.5% max health of shield." },
	Bront = { Tuning = { Every = 3, Fraction = 0.55 }, Text = "Anvil Heart strikes every 3rd Primary hit, for 55% of it." },
	Korrin = { Tuning = { MaxStacks = 4, DamagePer = 0.10, Duration = 7 }, Text = "Warpath stacks to 4, +10% damage each, and lasts 7s." },
	Oren = { Tuning = { Above = 0.75, CritDamage = 0.60 }, Text = "Steady Brush works on enemies above 75% health, with +60% crit damage." },
	Mammon = { Tuning = { GoldPer = 1500, MaxDamage = 0.15, GoldFind = 0.40 }, Text = "Greed: +1% damage per 1,500 gold (up to 15%), +40% gold from kills." },
	Nyx = { Tuning = { Behind = 0.30, Cone = 150, Window = 4 }, Text = "Night's Edge: +30% from a wider blind side; the sure crit waits 4s." },
	Ariadne = { Tuning = { Refund = 1.5, Cooldown = 1.5 }, Text = "Thread of Fate takes 1.5s off every cooldown, once every 1.5s." },
	Vex = { Tuning = { MaxStacks = 6, DamagePer = 0.05, Window = 5 }, Text = "Arcane Hunger: 6 stacks of +5% damage, fading after 5s." },
	Thessa = { Tuning = { Every = 4, Targets = 3, Fraction = 0.40 }, Text = "Static Charge arcs every 4th hit to 3 enemies for 40%." },
	Liora = { Tuning = { Cap = 0.25, Duration = 8 }, Text = "Radiance shields hold up to 25% max health for 8s." },
	Maren = { Tuning = { Below = 0.45, Bonus = 0.60 }, Text = "Tidewell: +60% healing on targets below 45% health." },
	Ostra = { Tuning = { Cooldown = 5, Radius = 10, Fraction = 0.40 }, Text = "Dawnlight blooms every 5s, 40% of the heal within 10 studs." },
}

-- A patron passive's numbers with the patron set's 4-piece overrides merged in (a fresh table), or nil when the god
-- has no tunable patron passive.
function Patrons.EmpoweredTuning(championId: any): { [string]: number }?
	local own = type(championId) == "string" and PASSIVES[championId]
	if not own then
		return nil
	end
	local out = table.clone(own.Tuning)
	local extra = EMPOWERED[championId]
	if extra and extra.Tuning then
		for key, value in extra.Tuning do
			out[key] = value
		end
	end
	return out
end

-- The 4-piece "empowered gift" tooltip line for a god (nil if none).
function Patrons.EmpoweredText(championId: any): string?
	local extra = type(championId) == "string" and EMPOWERED[championId]
	return if extra then extra.Text else nil
end

function Patrons.Options(classId: any): { string }
	local class = Classes.Get(classId)
	return if class then table.clone(class.Champions) else {}
end

local function levelOf(hero: any): number
	return if type(hero) == "table" and type(hero.Level) == "number" then hero.Level else 1
end

function Patrons.CanPledge(hero: any, championId: any): (boolean, string?)
	local classId = Classes.Of(hero)
	if not classId then
		return false, "NoClass"
	end
	if levelOf(hero) < Patrons.Level then
		return false, "Level"
	end
	if not Classes.HasChampion(classId, championId) then
		return false, "NotInClass"
	end
	return true, nil
end

function Patrons.Of(hero: any): string?
	if type(hero) ~= "table" or type(hero.Patrons) ~= "table" then
		return nil
	end
	local classId = Classes.Of(hero)
	local id = classId and hero.Patrons[classId]
	if type(id) ~= "string" or not Classes.HasChampion(classId, id) or levelOf(hero) < Patrons.Level then
		return nil
	end
	return id
end

function Patrons.Gift(championId: any): any
	local champion = type(championId) == "string" and ChampionDefinitions[championId]
	if not champion then
		return nil
	end
	local passive = champion.Passive
	if type(passive) == "table" and type(passive.Name) == "string" then
		return { Name = passive.Name, Description = tostring(passive.Description or ""), Kind = "Passive" }
	end
	local own = PASSIVES[championId]
	if own then
		return { Name = own.Name, Description = own.Description, Kind = "Passive" }
	end
	return nil
end

function Patrons.Tuning(championId: any): { [string]: number }?
	local own = type(championId) == "string" and PASSIVES[championId]
	return if own then own.Tuning else nil
end

function Patrons.Epithet(championId: any): string
	local epithet = type(championId) == "string" and EPITHETS[championId]
	if epithet then
		return epithet
	end
	local champion = type(championId) == "string" and ChampionDefinitions[championId]
	return if champion and type(champion.Title) == "string" then champion.Title else ""
end

function Patrons.ChangeCost(level: any): number
	local l = math.max(math.floor(tonumber(level) or 1), 1)
	return 30 * l + l * l
end

return table.freeze(Patrons)
