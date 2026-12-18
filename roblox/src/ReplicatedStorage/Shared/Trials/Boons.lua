-- Trials boons: the gods, their palettes and every boon (roblox/TRIALS.md "Boons"). Shared so the client can
-- draw boon cards and tooltips from the ids the server sends ({ Id, Rarity }).
--
-- A boon: { Id, God, Name, Description, Kind, Effect, Values, Champion? }
--   Values     the boon's number per rarity ({ Common, Rare, Epic }); Description's "{v}" shows it (as a
--              percentage when Percent is set).
--   Kind "Stat"     Effect = { Stat, Slot?, VsStatus?, VsBelow?, VsElite? }: Values add to the stat.
--                   Stats: DamageMult (+fraction of damage dealt), CooldownMult (-fraction of cooldown; Slot
--                   limits it to one slot), MoveSpeedMult, MaxHealthAdd, HealingMult, Lifesteal, ObolMult.
--                   DamageMult conditions: Slot (only that slot's ability), VsStatus (target has one of these
--                   statuses), VsBelow (target under this health fraction), VsElite (elite or boss targets).
--   Kind "Proc"     Effect = { Trigger = "Hit"|"Kill"|"Dash", Chance?, Every?, Payload, ... }: Values feed the
--                   payload's main number (damage, heal or shield). Payloads: Burn (Ticks), Chill (Slow,
--                   Duration), ChainLightning (Bounces, Range), Explode (Radius), HealSelf, Shield (Duration),
--                   Strike (bonus damage to the target).
--   Kind "Ability"  Effect = { Ability = ability id, Change = name }: read by that champion's service or the
--                   generic handlers (BoonService.Has(model, Id)); Values are the change's number.

local Boons = {}

Boons.Rarities = table.freeze({ "Common", "Rare", "Epic" })
Boons.RarityColors = table.freeze({
	Common = Color3.fromRGB(220, 220, 225),
	Rare = Color3.fromRGB(80, 160, 255),
	Epic = Color3.fromRGB(190, 90, 255),
})

-- The six gods of wave 1. Color: the card's main colour; Accent: highlights and particles.
Boons.Gods = table.freeze({
	Helios = table.freeze({ Name = "Helios", Title = "the Sun", Color = Color3.fromRGB(255, 166, 48), Accent = Color3.fromRGB(255, 226, 120) }),
	Winter = table.freeze({ Name = "Skadi's Winter", Title = "the Endless Frost", Color = Color3.fromRGB(110, 200, 255), Accent = Color3.fromRGB(220, 245, 255) }),
	Zeus = table.freeze({ Name = "Zeus", Title = "the Thunderer", Color = Color3.fromRGB(120, 170, 255), Accent = Color3.fromRGB(240, 248, 255) }),
	Demeter = table.freeze({ Name = "Demeter", Title = "the Harvest", Color = Color3.fromRGB(96, 200, 96), Accent = Color3.fromRGB(200, 255, 170) }),
	Ares = table.freeze({ Name = "Ares", Title = "the Bloodied", Color = Color3.fromRGB(205, 30, 45), Accent = Color3.fromRGB(255, 120, 110) }),
	Hermes = table.freeze({ Name = "Hermes", Title = "the Swift", Color = Color3.fromRGB(40, 220, 220), Accent = Color3.fromRGB(190, 255, 250) }),
})
Boons.GodOrder = table.freeze({ "Helios", "Winter", "Zeus", "Demeter", "Ares", "Hermes" })

local function v(common: number, rare: number, epic: number)
	return table.freeze({ Common = common, Rare = rare, Epic = epic })
end

local list = {
	-- ------------------------------------------------------------------ Helios (sun, burn)
	{ Id = "HeliosSunfire", God = "Helios", Name = "Sunfire", Kind = "Proc",
		Description = "Hits have a 25% chance to set enemies burning for {v} damage a second for 3s.",
		Effect = { Trigger = "Hit", Chance = 0.25, Payload = "Burn", Ticks = 3 }, Values = v(3, 4, 6) },
	{ Id = "HeliosSolarFlare", God = "Helios", Name = "Solar Flare", Kind = "Proc",
		Description = "Enemies you kill explode in a burst of sunlight, dealing {v} to enemies within 8 studs.",
		Effect = { Trigger = "Kill", Payload = "Explode", Radius = 8 }, Values = v(14, 20, 28) },
	{ Id = "HeliosRadiance", God = "Helios", Name = "Radiance", Kind = "Stat", Percent = true,
		Description = "Deal {v} more damage to burning enemies.",
		Effect = { Stat = "DamageMult", VsStatus = { "Burning" } }, Values = v(0.2, 0.3, 0.42) },
	{ Id = "HeliosBlazingStep", God = "Helios", Name = "Blazing Step", Kind = "Proc",
		Description = "Your movement ability leaves a flare where it starts, dealing {v} to enemies within 7 studs.",
		Effect = { Trigger = "Dash", Payload = "Explode", Radius = 7 }, Values = v(14, 20, 28) },
	{ Id = "HeliosNoonday", God = "Helios", Name = "Noonday Strike", Kind = "Stat", Percent = true,
		Description = "Your basic attack deals {v} more damage.",
		Effect = { Stat = "DamageMult", Slot = "Primary" }, Values = v(0.15, 0.22, 0.32) },

	-- ------------------------------------------------------------------ Skadi's Winter (frost, chill)
	{ Id = "WinterFrostbite", God = "Winter", Name = "Frostbite", Kind = "Proc", Percent = true,
		Description = "Hits have a 30% chance to chill enemies, slowing them by {v} for 1.5s.",
		Effect = { Trigger = "Hit", Chance = 0.3, Payload = "Chill", Duration = 1.5 }, Values = v(0.3, 0.4, 0.5) },
	{ Id = "WinterGlacialArmor", God = "Winter", Name = "Glacial Armour", Kind = "Proc",
		Description = "Killing an enemy grants a {v} ice shield for 4s.",
		Effect = { Trigger = "Kill", Payload = "Shield", Duration = 4 }, Values = v(8, 12, 18) },
	{ Id = "WinterShatter", God = "Winter", Name = "Shatter", Kind = "Stat", Percent = true,
		Description = "Deal {v} more damage to slowed, rooted, frozen or stunned enemies.",
		Effect = { Stat = "DamageMult", VsStatus = { "Slowed", "Rooted", "Frozen", "Stunned", "Snared" } }, Values = v(0.18, 0.27, 0.38) },
	{ Id = "WinterColdSnap", God = "Winter", Name = "Cold Snap", Kind = "Proc", Percent = true,
		Description = "Your movement ability chills enemies within 8 studs, slowing them by {v} for 2s.",
		Effect = { Trigger = "Dash", Payload = "Chill", Duration = 2, Radius = 8 }, Values = v(0.35, 0.45, 0.6) },
	{ Id = "WinterPermafrost", God = "Winter", Name = "Permafrost", Kind = "Stat",
		Description = "+{v} max health.",
		Effect = { Stat = "MaxHealthAdd" }, Values = v(18, 27, 40) },

	-- ------------------------------------------------------------------ Zeus (lightning chains)
	{ Id = "ZeusChainLightning", God = "Zeus", Name = "Chain Lightning", Kind = "Proc",
		Description = "Every 5th hit arcs lightning to up to 3 nearby enemies for {v} each.",
		Effect = { Trigger = "Hit", Every = 5, Payload = "ChainLightning", Bounces = 3, Range = 14 }, Values = v(6, 8, 11) },
	{ Id = "ZeusStaticDischarge", God = "Zeus", Name = "Static Discharge", Kind = "Proc",
		Description = "Enemies you kill release lightning that strikes up to 3 nearby enemies for {v}.",
		Effect = { Trigger = "Kill", Payload = "ChainLightning", Bounces = 3, Range = 14 }, Values = v(12, 16, 22) },
	{ Id = "ZeusThunderStep", God = "Zeus", Name = "Thunder Step", Kind = "Proc",
		Description = "Your movement ability calls lightning on up to 2 enemies within 14 studs for {v}.",
		Effect = { Trigger = "Dash", Payload = "ChainLightning", Bounces = 2, Range = 14 }, Values = v(14, 20, 28) },
	{ Id = "ZeusStormCaller", God = "Zeus", Name = "Storm Caller", Kind = "Stat", Percent = true,
		Description = "Your E ability's cooldown is {v} shorter.",
		Effect = { Stat = "CooldownMult", Slot = "E" }, Values = v(0.15, 0.22, 0.3) },
	{ Id = "ZeusHighVoltage", God = "Zeus", Name = "High Voltage", Kind = "Stat", Percent = true,
		Description = "Your secondary ability deals {v} more damage.",
		Effect = { Stat = "DamageMult", Slot = "Secondary" }, Values = v(0.22, 0.32, 0.45) },

	-- ------------------------------------------------------------------ Demeter (healing, lifesteal)
	{ Id = "DemeterLifesteal", God = "Demeter", Name = "Bountiful Harvest", Kind = "Stat", Percent = true,
		Description = "Heal for {v} of the damage you deal.",
		Effect = { Stat = "Lifesteal" }, Values = v(0.04, 0.06, 0.09) },
	{ Id = "DemeterReaping", God = "Demeter", Name = "Reaping", Kind = "Proc",
		Description = "Killing an enemy heals you for {v}.",
		Effect = { Trigger = "Kill", Payload = "HealSelf" }, Values = v(3, 5, 7) },
	{ Id = "DemeterAbundance", God = "Demeter", Name = "Abundance", Kind = "Stat", Percent = true,
		Description = "Healing you give and receive is {v} stronger.",
		Effect = { Stat = "HealingMult" }, Values = v(0.15, 0.25, 0.38) },
	{ Id = "DemeterDeepRoots", God = "Demeter", Name = "Deep Roots", Kind = "Stat",
		Description = "+{v} max health.",
		Effect = { Stat = "MaxHealthAdd" }, Values = v(22, 32, 48) },
	{ Id = "DemeterOvergrowth", God = "Demeter", Name = "Overgrowth", Kind = "Proc",
		Description = "Hits have a 12% chance to heal you for {v}.",
		Effect = { Trigger = "Hit", Chance = 0.12, Payload = "HealSelf" }, Values = v(3, 4, 6) },

	-- ------------------------------------------------------------------ Ares (raw damage, execute)
	{ Id = "AresWrath", God = "Ares", Name = "Wrath of Ares", Kind = "Stat", Percent = true,
		Description = "Deal {v} more damage.",
		Effect = { Stat = "DamageMult" }, Values = v(0.08, 0.12, 0.17) },
	{ Id = "AresExecution", God = "Ares", Name = "Execution", Kind = "Stat", Percent = true,
		Description = "Deal {v} more damage to enemies below 30% health.",
		Effect = { Stat = "DamageMult", VsBelow = 0.3 }, Values = v(0.3, 0.45, 0.65) },
	{ Id = "AresSlayer", God = "Ares", Name = "Slayer", Kind = "Stat", Percent = true,
		Description = "Deal {v} more damage to elites and bosses.",
		Effect = { Stat = "DamageMult", VsElite = true }, Values = v(0.2, 0.3, 0.42) },
	{ Id = "AresDoomStrike", God = "Ares", Name = "Doom Strike", Kind = "Proc",
		Description = "Every 6th hit on an enemy deals {v} bonus damage.",
		Effect = { Trigger = "Hit", Every = 6, Payload = "Strike" }, Values = v(10, 14, 20) },
	{ Id = "AresRupture", God = "Ares", Name = "Rupture", Kind = "Proc",
		Description = "Every 5th hit ruptures the enemy, dealing {v} to enemies within 5 studs of it.",
		Effect = { Trigger = "Hit", Every = 5, Payload = "Explode", Radius = 5 }, Values = v(8, 11, 16) },

	-- ------------------------------------------------------------------ Hermes (speed, cooldowns)
	{ Id = "HermesSwiftness", God = "Hermes", Name = "Swiftness", Kind = "Stat", Percent = true,
		Description = "Move {v} faster.",
		Effect = { Stat = "MoveSpeedMult" }, Values = v(0.08, 0.12, 0.17) },
	{ Id = "HermesQuickening", God = "Hermes", Name = "Quickening", Kind = "Stat", Percent = true,
		Description = "All your cooldowns are {v} shorter.",
		Effect = { Stat = "CooldownMult" }, Values = v(0.08, 0.11, 0.15) },
	{ Id = "HermesFleetFoot", God = "Hermes", Name = "Fleet Foot", Kind = "Stat", Percent = true,
		Description = "Your movement ability's cooldown is {v} shorter.",
		Effect = { Stat = "CooldownMult", Slot = "Space" }, Values = v(0.2, 0.3, 0.4) },
	{ Id = "HermesSecondWind", God = "Hermes", Name = "Second Wind", Kind = "Proc",
		Description = "Your movement ability grants a {v} shield for 2.5s.",
		Effect = { Trigger = "Dash", Payload = "Shield", Duration = 2.5 }, Values = v(12, 18, 25) },
	{ Id = "HermesPurse", God = "Hermes", Name = "Hermes' Purse", Kind = "Stat", Percent = true,
		Description = "Gain {v} more obols.",
		Effect = { Stat = "ObolMult" }, Values = v(0.2, 0.3, 0.45) },

	-- ------------------------------------------------------------------ champion ability boons
	-- Ostra (OstraService)
	{ Id = "OstraSplitBeam", God = "Helios", Champion = "Ostra", Name = "Split Ray", Kind = "Ability", Percent = true,
		Description = "Ray of Dawn: while it burns an enemy, a second ray scorches the nearest other enemy within 10 studs of it for {v} of the damage.",
		Effect = { Ability = "OstraRay", Change = "SplitBeam" }, Values = v(0.5, 0.75, 1) },
	{ Id = "OstraFullBloom", God = "Demeter", Champion = "Ostra", Name = "Full Bloom", Kind = "Ability", Percent = true,
		Description = "Morning Bloom: blooms are 40% wider and deal {v} more damage.",
		Effect = { Ability = "MorningBloom", Change = "FullBloom" }, Values = v(0.4, 0.65, 1) },
	{ Id = "OstraBlazingStep", God = "Helios", Champion = "Ostra", Name = "Dawnfire Step", Kind = "Ability",
		Description = "Sunstep: enemies you pass through take {v} and burn for 3s.",
		Effect = { Ability = "Sunstep", Change = "Blaze" }, Values = v(10, 15, 22) },
	-- Vex (AbilityHandlers)
	{ Id = "VexSplitShard", God = "Zeus", Champion = "Vex", Name = "Starburst", Kind = "Ability", Percent = true,
		Description = "Starshard: fires 3 shards in a fan; the side shards deal {v} damage.",
		Effect = { Ability = "VexShard", Change = "SplitShard" }, Values = v(0.5, 0.7, 1) },
	{ Id = "VexReturningBolt", God = "Hermes", Champion = "Vex", Name = "Returning Bolt", Kind = "Ability", Percent = true,
		Description = "Piercing Bolt: at the end of its flight it flies back to you, piercing again for {v} damage.",
		Effect = { Ability = "PiercingBolt", Change = "Return" }, Values = v(0.6, 0.8, 1) },
	{ Id = "VexStarRoot", God = "Winter", Champion = "Vex", Name = "Binding Stars", Kind = "Ability",
		Description = "Starshard: its mark procs every 2nd hit instead of every 3rd, and deals {v} bonus damage.",
		Effect = { Ability = "VexShard", Change = "QuickMark" }, Values = v(2, 4, 6) },
	-- Bront (AbilityHandlers)
	{ Id = "BrontCleaveWave", God = "Ares", Champion = "Bront", Name = "Rending Wave", Kind = "Ability",
		Description = "Cleaving Axe: the heavy backswing sends a shockwave forward, dealing {v} to every enemy it passes.",
		Effect = { Ability = "BrontCleaves", Change = "Wave" }, Values = v(9, 13, 18) },
	{ Id = "BrontRicochet", God = "Zeus", Champion = "Bront", Name = "Ricochet Axe", Kind = "Ability",
		Description = "Axe Throw: the axe bounces on to up to {v} more enemies.",
		Effect = { Ability = "AxeThrow", Change = "Ricochet" }, Values = v(1, 2, 3) },
	{ Id = "BrontQuakeLeap", God = "Ares", Champion = "Bront", Name = "Earthquake", Kind = "Ability",
		Description = "Mountain Leap: the landing deals {v} to every enemy under you.",
		Effect = { Ability = "BrontLeap", Change = "Quake" }, Values = v(16, 24, 34) },
	-- Skadi (SkadiService)
	{ Id = "SkadiShatter", God = "Winter", Champion = "Skadi", Name = "Shatterpoint", Kind = "Ability",
		Description = "Frost Javelin: hits on Frozen enemies deal {v} bonus damage.",
		Effect = { Ability = "FrostJavelin", Change = "Shatter" }, Values = v(12, 18, 26) },
	{ Id = "SkadiDeepFreeze", God = "Winter", Champion = "Skadi", Name = "Deep Freeze", Kind = "Ability", Percent = true,
		Description = "Glacial Shard: lands {v} wider and adds 2 Chill stacks.",
		Effect = { Ability = "GlacialShard", Change = "DeepFreeze" }, Values = v(0.3, 0.5, 0.75) },
	{ Id = "SkadiLongWinter", God = "Winter", Champion = "Skadi", Name = "Long Winter", Kind = "Ability",
		Description = "Fimbulwinter: the blizzard rages {v}s longer.",
		Effect = { Ability = "Fimbulwinter", Change = "LongWinter" }, Values = v(2, 3, 4) },
	-- Khepri (KhepriService), Korrin / Oren / Ariadne / Nyx (AbilityHandlers): Pantheon Online legendaries grant these
	-- through the gear layer (Shared/Online/Legendaries, ItemSets); Trials offers them to those champions as well.
	{ Id = "KhepriSandburst", God = "Helios", Champion = "Khepri", Name = "Sandburst", Kind = "Ability",
		Description = "Sandwall: when it crumbles it bursts, dealing {v} to enemies within 7 studs of it.",
		Effect = { Ability = "Sandwall", Change = "Burst" }, Values = v(14, 20, 28) },
	{ Id = "KorrinFlameWave", God = "Helios", Champion = "Korrin", Name = "Rising Flame", Kind = "Ability",
		Description = "Ember Jab: the uppercut hurls a wave of fire forward, dealing {v} to every enemy it passes and Scorching them.",
		Effect = { Ability = "KorrinJab", Change = "Wave" }, Values = v(8, 12, 16) },
	{ Id = "OrenInkCrescent", God = "Ares", Champion = "Oren", Name = "Ink Crescent", Kind = "Ability",
		Description = "Brushstroke: the overhead finisher flings an ink crescent forward, dealing {v} to every enemy it passes.",
		Effect = { Ability = "OrenBrushstroke", Change = "Crescent" }, Values = v(10, 15, 21) },
	{ Id = "AriadneThreadNeedle", God = "Hermes", Champion = "Ariadne", Name = "Running Stitch", Kind = "Ability",
		Description = "Needle: bounces on to up to {v} more enemies within 12 studs.",
		Effect = { Ability = "AriadneNeedle", Change = "Ricochet" }, Values = v(1, 2, 3) },
	{ Id = "NyxFanOfKnives", God = "Zeus", Champion = "Nyx", Name = "Fan of Knives", Kind = "Ability", Percent = true,
		Description = "Umbral Dagger: throws three daggers in a fan; the side daggers deal {v} damage and bounce too.",
		Effect = { Ability = "NyxDagger", Change = "Fan" }, Values = v(0.5, 0.7, 1) },
}

local byId = {}
for _, boon in list do
	assert(byId[boon.Id] == nil, `duplicate boon {boon.Id}`)
	assert(Boons.Gods[boon.God], `boon {boon.Id}: unknown god {boon.God}`)
	byId[boon.Id] = boon
end

Boons.List = list
Boons.ById = byId

function Boons.Get(id: string)
	return byId[id]
end

function Boons.IsRarity(rarity: any): boolean
	return rarity == "Common" or rarity == "Rare" or rarity == "Epic"
end

-- The boon's number at `rarity` (Common if unknown).
function Boons.Value(id: string, rarity: string?): number
	local boon = byId[id]
	if not boon then
		return 0
	end
	return boon.Values[rarity or "Common"] or boon.Values.Common
end

-- The description with its number filled in, e.g. "Deal 12% more damage."
function Boons.Describe(id: string, rarity: string?): string
	local boon = byId[id]
	if not boon then
		return ""
	end
	local value = Boons.Value(id, rarity)
	-- fractions below 1 always read as percentages ("0.6 more damage" -> "60% more damage")
	local percent = boon.Percent or (value > 0 and value < 1)
	local text = if percent then `{math.round(value * 100)}%` else tostring(math.round(value * 10) / 10)
	return (string.gsub(boon.Description, "{v}", function()
		return text -- a function: "%" in the text must not be read as a capture reference
	end))
end

-- Boons any champion can be offered (the generic ones).
function Boons.Generic(): { any }
	local out = {}
	for _, boon in list do
		if boon.Champion == nil then
			table.insert(out, boon)
		end
	end
	return out
end

-- The champion's own ability boons.
function Boons.ForChampion(championId: string): { any }
	local out = {}
	for _, boon in list do
		if boon.Champion == championId then
			table.insert(out, boon)
		end
	end
	return out
end

return Boons
