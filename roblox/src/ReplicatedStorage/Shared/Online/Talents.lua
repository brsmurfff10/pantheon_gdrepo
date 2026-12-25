-- Pantheon Online talent trees and specializations (roblox/ONLINE.md "Talents and specializations"). Shared, pure data
-- + helpers: TalentService (server) validates, compiles and applies them; TalentsUi (client) draws the trees and uses
-- the same rules to show what can be learned.
--
-- Points: 1 talent point per hero level from level 2 (level 80 = 79 points) + hero.Talents.Bonus (debug grants).
-- Each class has 3 branches of 9 nodes on 5 tiers; a node on tier t needs TierGates[t] points spent in its branch on
-- lower tiers, and its Requires node (same branch) at full rank. At SpecLevel (30) the hero picks one of the class's
-- two specializations: its Passive package applies at once and its own 4th branch opens (SpecGates). Talents are saved
-- per class: hero.Talents[classId] = { Nodes = { [nodeId] = rank }, Spec = specId? } (and hero.Talents.Bonus).
--
-- Node = { Id ("<Class>_<Key>"), Name, Class, Branch (branch id), Tier, Col (1-3), MaxRank, Effects, Requires?,
--   Capstone?, Spec? (spec branch nodes) }
-- Effect (every number is per rank; a capstone has MaxRank 1):
--   { Stat = key, Per }                       a StatSheet key (Damage, MaxHealthPct, CritChance, CooldownReduction,
--                                             Healing, Lifesteal, MoveSpeed, GoldFind, DamageVsElites...): goes into
--                                             the hero's stat sheet (GearStatService)
--   { Resource = key, Per }                   the class resource (ClassService.ModProviders): "Gain" (built faster),
--                                             "Decay" (Per < 0: decays slower), "Spend" (what spending gives: Resolve
--                                             shield, Fury / Combo damage, Overload damage, Grace heal bonus), "Vent"
--                                             (Overload burst damage)
--   { Ability = id | { id }, Damage?, Cooldown? }   that ability's hits deal +Damage, its cooldown is -Cooldown
--   { Group = codexGroup, Damage?, Cooldown? }       the same for every ability of a Codex group (Primary,
--                                             Secondary, Skill, Ultimate, Mobility)
--   { Boon = id, Rarity? }                    a Trials boon through BoonService's "Talents" layer: rank 1/2/3 =
--                                             Common/Rare/Epic (or the fixed Rarity). Champion ability boons are the
--                                             real ability modifiers (Bront's Ricochet Axe, Skadi's Long Winter...)
--   { Cond = "VsBelow", Threshold, Damage }   +Damage vs targets under Threshold health
--   { Cond = "VsFull", Damage }               +Damage vs targets at full health
--   { Cond = "VsStatus", Statuses, Damage }   +Damage vs targets with any of these statuses
--   { Cond = "Resource", Damage }             +Damage x (class resource / max)
--   { Cond = "SelfBelow", Threshold, Damage?, Taken? }   while the hero is under Threshold health
--   { Taken = f }                             take f less damage (all reduction capped at TakenCap)
-- An effect naming an ability that AbilityDefinitions doesn't have (class-only abilities still to come) makes its node
-- "Later": drawn, never learnable (Talents.IsAvailable).
--
-- API:
--   Talents.SpecLevel, Talents.TierGates, Talents.SpecGates, Talents.TakenCap, Talents.BoonRarities
--   Talents.Branches(classId) -> { Branch }        Branch = { Id, Name, Blurb, Nodes = { Node }, Spec? }
--   Talents.Specs(classId) -> { Spec }             Spec = { Id, Class, Name, Glyph, Blurb, Passive = { Effect },
--                                                   Branch }
--   Talents.GetSpec(specId) -> Spec?               Talents.Get(nodeId) -> Node?     Talents.IsAvailable(node) -> bool
--   Talents.Points(level, bonus?) -> number        Talents.Spent(nodes) -> number
--   Talents.BranchSpent(nodes, branchId, belowTier?) -> number
--   Talents.IsValid(classId, nodes, specId?) -> (ok, reason?)
--   Talents.CanLearn(classId, nodes, specId?, nodeId, level, bonus?) -> (ok, reason?)
--   Talents.CanUnlearn(classId, nodes, specId?, nodeId) -> (ok, reason?)
--   Talents.Restore(classId, savedNodes, specId?, level, bonus?) -> (nodes, droppedRanks)   a saved build's tree,
--                                                   re-learned under today's rules (BuildService)
--   Talents.Compile(classId, nodes, specId?) -> Compiled   the summed effects (see TalentService)
--   Talents.Describe(effect, rank, classId?) -> string      Talents.DescribeNode(node, rank) -> { string }
--   Talents.SpecOf(hero) -> specId?                Talents.RespecCost(level), Talents.UnlearnCost(level)
--   Talents.Reasons: { [reason] = player-facing text }

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions")) :: any
local Online = Shared:WaitForChild("Online")
local Classes = require(Online:WaitForChild("Classes")) :: any
local StatSheet = require(Online:WaitForChild("StatSheet")) :: any
local Boons = require(Shared:WaitForChild("Trials"):WaitForChild("Boons")) :: any

local Talents = {}

Talents.SpecLevel = 30
Talents.TierGates = table.freeze({ 0, 3, 6, 10, 14 }) -- points in the branch on lower tiers
Talents.SpecGates = table.freeze({ 0, 3, 7 })
Talents.TakenCap = 0.5
Talents.BoonRarities = table.freeze({ "Common", "Rare", "Epic" })

Talents.Reasons = table.freeze({
	Unknown = "Unknown talent.",
	WrongClass = "That talent belongs to another class.",
	Later = "That talent isn't ready yet.",
	MaxRank = "Already at full rank.",
	NoPoints = "No talent points left.",
	Tier = "Spend more points in this branch first.",
	Requires = "Learn the talent it builds on first.",
	NoSpec = "Choose this specialization first.",
	Level = `Reach level {Talents.SpecLevel} to specialize.`,
	NotLearned = "You haven't learned that talent.",
	Dependents = "Other talents depend on that one.",
	Invalid = "That would break your tree.",
})

----------------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------------

-- n(key, name, tier, col, maxRank, effects, extra?)
local function n(key: string, name: string, tier: number, col: number, maxRank: number, effects: { any }, extra: { [string]: any }?): any
	local out = { Key = key, Name = name, Tier = tier, Col = col, MaxRank = maxRank, Effects = effects }
	for k, v in extra or {} do
		out[k] = v
	end
	return out
end

local TREES: { [string]: any } = {
	Guardian = {
		{ Id = "Bastion", Name = "Bastion", Blurb = "Health, armour and stronger Resolve shields.", Nodes = {
			n("Stoneskin", "Stoneskin", 1, 1, 5, { { Stat = "MaxHealthPct", Per = 0.02 } }),
			n("Steadfast", "Steadfast", 1, 3, 3, { { Taken = 0.01 } }),
			n("Unyielding", "Unyielding", 2, 1, 3, { { Resource = "Gain", Per = 0.08 } }),
			n("BulwarkDrills", "Bulwark Drills", 2, 3, 3, { { Ability = { "Bulwark", "CrystalBulwark" }, Cooldown = 0.06 } }),
			n("LastStand", "Last Stand", 3, 3, 3, { { Cond = "SelfBelow", Threshold = 0.35, Taken = 0.05 } }),
			n("IronResolve", "Iron Resolve", 3, 1, 3, { { Resource = "Spend", Per = 0.1 } }, { Requires = "Unyielding" }),
			n("Fortress", "Fortress", 4, 1, 3, { { Stat = "MaxHealthPct", Per = 0.03 } }),
			n("Bedrock", "Bedrock", 4, 3, 3, { { Stat = "Healing", Per = 0.04 } }),
			n("Immovable", "Immovable", 5, 2, 1, { { Taken = 0.06 }, { Resource = "Spend", Per = 0.25 } }, { Capstone = true, Requires = "IronResolve" }),
		} },
		{ Id = "Sands", Name = "Sands", Blurb = "Khepri's and Plutus' walls, pits and crystal.", Nodes = {
			n("ShiftingSands", "Shifting Sands", 1, 1, 3, { { Ability = { "Sandwall", "Sinkhole" }, Cooldown = 0.08 } }),
			n("ScarabStrength", "Scarab Strength", 1, 3, 3, { { Ability = { "ScarabMaul", "CovetousStaff" }, Damage = 0.05 } }),
			n("DuneSentinel", "Dune Sentinel", 2, 1, 2, { { Ability = "DuneShell", Cooldown = 0.08 } }),
			n("CrystalEdge", "Crystal Edge", 2, 3, 3, { { Ability = "CrystalBarrage", Damage = 0.08 } }),
			n("SinkingGround", "Sinking Ground", 3, 1, 3, { { Ability = "Sinkhole", Damage = 0.1 } }),
			n("Avarice", "Avarice", 3, 3, 3, { { Ability = "AvariceAura", Damage = 0.1 } }),
			n("RollingThunder", "Rolling Thunder", 4, 1, 3, { { Ability = { "RollingSun", "Shatterquake" }, Damage = 0.08 } }),
			n("Burrower", "Burrower", 4, 3, 3, { { Group = "Mobility", Cooldown = 0.06 } }),
			n("SunGodsWrath", "Sun God's Wrath", 5, 2, 1, { { Group = "Ultimate", Damage = 0.2, Cooldown = 0.1 } }, { Capstone = true, Requires = "RollingThunder" }),
		} },
		{ Id = "Vanguard", Name = "Vanguard", Blurb = "Bront's axes: damage for a tank that hits back.", Nodes = {
			n("BruteForce", "Brute Force", 1, 1, 5, { { Stat = "Damage", Per = 0.02 } }),
			n("HeavyHands", "Heavy Hands", 1, 3, 3, { { Group = "Primary", Damage = 0.04 } }),
			n("AxeMastery", "Axe Mastery", 2, 1, 3, { { Ability = { "BrontCleaves", "AxeThrow" }, Damage = 0.06 } }),
			n("Onslaught", "Onslaught", 2, 3, 3, { { Ability = { "Charge", "IronRally" }, Cooldown = 0.08 } }),
			n("RendingWave", "Rending Wave", 3, 1, 3, { { Boon = "BrontCleaveWave" } }, { Requires = "AxeMastery" }),
			n("RicochetAxe", "Ricochet Axe", 3, 3, 3, { { Boon = "BrontRicochet" } }),
			n("Earthquake", "Earthquake", 4, 1, 3, { { Boon = "BrontQuakeLeap" } }),
			n("TauntingRoar", "Taunting Roar", 4, 3, 2, { { Ability = "Taunt", Cooldown = 0.1 } }),
			n("ChampionOfTheLine", "Champion of the Line", 5, 2, 1, { { Stat = "DamageVsElites", Per = 0.15 }, { Stat = "Damage", Per = 0.05 } }, { Capstone = true }),
		} },
	},
	Slayer = {
		{ Id = "Carnage", Name = "Carnage", Blurb = "Raw damage, crits and Fury.", Nodes = {
			n("Sharpened", "Sharpened", 1, 1, 5, { { Stat = "Damage", Per = 0.02 } }),
			n("BattleFever", "Battle Fever", 1, 3, 3, { { Resource = "Gain", Per = 0.08 } }),
			n("Relentless", "Relentless", 2, 3, 3, { { Resource = "Decay", Per = -0.15 } }, { Requires = "BattleFever" }),
			n("KillingBlow", "Killing Blow", 2, 1, 3, { { Cond = "VsBelow", Threshold = 0.3, Damage = 0.05 } }),
			n("Bloodlust", "Bloodlust", 3, 1, 3, { { Stat = "Lifesteal", Per = 0.01 } }),
			n("CritTraining", "Killer Instinct", 3, 3, 3, { { Stat = "CritChance", Per = 0.02 } }),
			n("Brutality", "Brutality", 4, 3, 3, { { Stat = "CritDamage", Per = 0.08 } }, { Requires = "CritTraining" }),
			n("ExecuteDrills", "Headsman", 4, 1, 3, { { Ability = "Execute", Damage = 0.1, Cooldown = 0.05 } }),
			n("Rampage", "Rampage", 5, 2, 1, { { Resource = "Spend", Per = 0.3 }, { Stat = "Damage", Per = 0.04 } }, { Capstone = true }),
		} },
		{ Id = "EmberFist", Name = "Ember Fist", Blurb = "Korrin's burning combos.", Nodes = {
			n("QuickJabs", "Quick Jabs", 1, 1, 3, { { Ability = "KorrinJab", Damage = 0.06 } }),
			n("Searing", "Searing", 1, 3, 3, { { Ability = "SearingHaymaker", Damage = 0.08 } }),
			n("Kindling", "Kindling", 2, 1, 3, { { Ability = "KindlingGuard", Cooldown = 0.08 } }),
			n("ChainMastery", "Chain Mastery", 2, 3, 3, { { Ability = "CinderChain", Damage = 0.08 } }),
			n("Cinders", "Cinders", 3, 1, 3, { { Boon = "HeliosSunfire" } }),
			n("BlazeRunner", "Blaze Runner", 3, 3, 2, { { Ability = "BlazeRush", Cooldown = 0.1 } }),
			n("Eruption", "Volcanic", 4, 1, 3, { { Ability = "Eruption", Damage = 0.1 } }, { Requires = "Cinders" }),
			n("FireWithin", "Fire Within", 4, 3, 3, { { Group = "Secondary", Cooldown = 0.06 } }),
			n("Inferno", "Inferno", 5, 2, 1, { { Boon = "HeliosSolarFlare", Rarity = "Epic" }, { Group = "Ultimate", Damage = 0.1 } }, { Capstone = true }),
		} },
		{ Id = "InkAndGold", Name = "Ink & Gold", Blurb = "Oren's brush and Mammon's greed.", Nodes = {
			n("Brushwork", "Brushwork", 1, 1, 3, { { Ability = { "OrenBrushstroke", "GildedRend" }, Damage = 0.05 } }),
			n("Parry", "Parry", 1, 3, 3, { { Ability = "Riposte", Cooldown = 0.08 } }),
			n("InkLunge", "Long Stroke", 2, 1, 3, { { Ability = "InkLunge", Damage = 0.08 } }),
			n("Midas", "Midas Touch", 2, 3, 3, { { Ability = "MidasHoard", Cooldown = 0.08 } }),
			n("SealMastery", "Sealmaster", 3, 1, 3, { { Ability = "Seal", Damage = 0.1 } }, { Requires = "InkLunge" }),
			n("Tithe", "Tithe Collector", 3, 3, 3, { { Ability = "BlackTithe", Damage = 0.1 } }),
			n("FinalStroke", "Final Stroke", 4, 1, 3, { { Ability = { "FinalCalligraphy", "GildedPyre" }, Damage = 0.08 } }),
			n("Fortune", "Fortune", 4, 3, 3, { { Stat = "GoldFind", Per = 0.05 } }),
			n("Masterpiece", "Masterpiece", 5, 2, 1, { { Group = "Skill", Damage = 0.15, Cooldown = 0.08 } }, { Capstone = true }),
		} },
	},
	Shadow = {
		{ Id = "Umbra", Name = "Umbra", Blurb = "Nyx's blades: crits and openers.", Nodes = {
			n("KeenBlades", "Keen Blades", 1, 1, 4, { { Stat = "CritChance", Per = 0.015 } }),
			n("ShadeFlurry", "Shade Flurry", 1, 3, 3, { { Ability = "ShadeCombo", Damage = 0.05 } }),
			n("Opportunist", "Opportunist", 2, 1, 3, { { Cond = "VsFull", Damage = 0.08 } }),
			n("Vanish", "Vanish", 2, 3, 3, { { Ability = "Fade", Cooldown = 0.08 } }),
			n("UmbralReach", "Umbral Reach", 3, 3, 3, { { Ability = "UmbralHook", Damage = 0.1, Cooldown = 0.05 } }),
			n("BackstabMastery", "Knife in the Dark", 3, 1, 3, { { Ability = "Backstab", Damage = 0.1 } }, { Requires = "Opportunist" }),
			n("Lethality", "Lethality", 4, 1, 3, { { Stat = "CritDamage", Per = 0.08 } }),
			n("DaggerDance", "Dagger Dance", 4, 3, 3, { { Ability = "NyxDagger", Damage = 0.08 } }),
			n("Nightfall", "Endless Night", 5, 2, 1, { { Ability = "Nightfall", Damage = 0.2 }, { Group = "Ultimate", Cooldown = 0.1 } }, { Capstone = true }),
		} },
		{ Id = "Foxfire", Name = "Foxfire", Blurb = "Tamamo's flames and charms.", Nodes = {
			n("WillOWisp", "Will-o'-Wisp", 1, 1, 3, { { Ability = "FoxfireWisp", Damage = 0.05 } }),
			n("KitsuneFlame", "Kitsune Flame", 1, 3, 3, { { Ability = "KitsuneBi", Damage = 0.08 } }),
			n("Beguile", "Beguile", 2, 1, 3, { { Ability = "FoxMaskCharm", Cooldown = 0.08 } }),
			n("Switcheroo", "Switcheroo", 2, 3, 2, { { Ability = "SwapStep", Cooldown = 0.1 } }),
			n("ShrineKeeper", "Shrine Keeper", 3, 1, 3, { { Ability = "ShrineGates", Damage = 0.1 } }),
			n("Ember", "Fox Embers", 3, 3, 3, { { Boon = "HeliosSunfire" } }),
			n("Reflections", "Reflections", 4, 1, 3, { { Ability = "MirrorFox", Cooldown = 0.08 } }),
			n("Kindle", "Kindle", 4, 3, 3, { { Cond = "VsStatus", Statuses = { "Burning", "Charmed" }, Damage = 0.06 } }, { Requires = "Ember" }),
			n("NineTails", "Nine Tails", 5, 2, 1, { { Group = "Secondary", Damage = 0.15 }, { Boon = "HeliosRadiance", Rarity = "Rare" } }, { Capstone = true }),
		} },
		{ Id = "Threads", Name = "Threads", Blurb = "Ariadne's needle, spindle and snare.", Nodes = {
			n("Needlepoint", "Needlepoint", 1, 1, 3, { { Ability = "AriadneNeedle", Damage = 0.05 } }),
			n("Spinner", "Spinner", 1, 3, 3, { { Ability = "Spindle", Cooldown = 0.08 } }),
			n("SnapTight", "Snap Tight", 2, 1, 3, { { Ability = "Snap", Damage = 0.08 } }),
			n("ReelIn", "Reel In", 2, 3, 3, { { Ability = "Reel", Cooldown = 0.08 } }),
			n("SilkSwing", "Silk Swing", 3, 3, 2, { { Ability = "SilkSwing", Cooldown = 0.1 } }),
			n("Webbed", "Webbed", 3, 1, 3, { { Cond = "VsStatus", Statuses = { "Slowed", "Rooted", "Snared" }, Damage = 0.06 } }, { Requires = "SnapTight" }),
			n("Labyrinth", "Labyrinthine", 4, 1, 3, { { Ability = "Labyrinth", Damage = 0.1 } }),
			n("Finesse", "Finesse", 4, 3, 3, { { Stat = "CooldownReduction", Per = 0.02 } }),
			n("Weaver", "Fateweaver", 5, 2, 1, { { Boon = "WinterShatter", Rarity = "Epic" }, { Group = "Skill", Cooldown = 0.06 } }, { Capstone = true }),
		} },
	},
	Arcanist = {
		{ Id = "Starlore", Name = "Starlore", Blurb = "Vex's shards and bolts.", Nodes = {
			n("Starshards", "Starshards", 1, 1, 3, { { Ability = "VexShard", Damage = 0.05 } }),
			n("Focus", "Focus", 1, 3, 5, { { Stat = "Damage", Per = 0.02 } }),
			n("Starburst", "Starburst", 2, 1, 3, { { Boon = "VexSplitShard" } }, { Requires = "Starshards" }),
			n("PrismWard", "Prism Ward", 2, 3, 3, { { Ability = "PrismWard", Cooldown = 0.08 } }),
			n("ReturningBolt", "Returning Bolt", 3, 3, 3, { { Boon = "VexReturningBolt" } }),
			n("BindingStars", "Binding Stars", 3, 1, 3, { { Boon = "VexStarRoot" } }),
			n("Ensnare", "Ensnare", 4, 1, 3, { { Ability = "ArcaneSnare", Damage = 0.1, Cooldown = 0.05 } }),
			n("PhaseWalker", "Phase Walker", 4, 3, 2, { { Ability = "PhaseShift", Cooldown = 0.1 } }),
			n("AstralConvergence", "Astral Convergence", 5, 2, 1, { { Ability = "AstralBarrage", Damage = 0.25 }, { Group = "Ultimate", Cooldown = 0.1 } }, { Capstone = true }),
		} },
		{ Id = "Tempest", Name = "Tempest", Blurb = "Thessa's storms and Overload.", Nodes = {
			n("Spark", "Spark", 1, 1, 3, { { Ability = "SparkBolt", Damage = 0.05 } }),
			n("Capacitor", "Capacitor", 1, 3, 3, { { Resource = "Gain", Per = 0.08 } }),
			n("Forking", "Forking Paths", 2, 1, 3, { { Ability = "ForkedLightning", Damage = 0.08 } }),
			n("StaticField", "Static Field", 2, 3, 3, { { Boon = "ZeusChainLightning" } }),
			n("Pylons", "Pylons", 3, 1, 3, { { Ability = "PylonToss", Cooldown = 0.08 } }),
			n("StormWall", "Storm Wall", 3, 3, 3, { { Ability = "StormWall", Damage = 0.1 } }),
			n("Discharge", "Discharge", 4, 3, 3, { { Resource = "Vent", Per = 0.2 } }),
			n("StaticStep", "Static Step", 4, 1, 2, { { Ability = "StaticStep", Cooldown = 0.1 } }),
			n("Thunderhead", "Thunderhead", 5, 2, 1, { { Ability = "Thunderhead", Damage = 0.2 }, { Resource = "Vent", Per = 0.5 } }, { Capstone = true }),
		} },
		{ Id = "Rime", Name = "Rime", Blurb = "Skadi's frost and ice.", Nodes = {
			n("Javelin", "Frost Javelin", 1, 1, 3, { { Ability = "FrostJavelin", Damage = 0.05 } }),
			n("Glacial", "Glacial", 1, 3, 3, { { Ability = "GlacialShard", Damage = 0.08 } }),
			n("Shatterpoint", "Shatterpoint", 2, 1, 3, { { Boon = "SkadiShatter" } }, { Requires = "Javelin" }),
			n("Sentinel", "Ice Sentinel", 2, 3, 3, { { Ability = "FrostSentinel", Cooldown = 0.08 } }),
			n("DeepFreeze", "Deep Freeze", 3, 3, 3, { { Boon = "SkadiDeepFreeze" } }),
			n("Frostbite", "Frostbite", 3, 1, 3, { { Boon = "WinterFrostbite" } }),
			n("Avalanche", "Avalanche", 4, 3, 3, { { Ability = "AvalancheStep", Damage = 0.1 } }),
			n("ColdBlooded", "Cold Blooded", 4, 1, 3, { { Cond = "VsStatus", Statuses = { "Slowed", "Frozen", "Rooted" }, Damage = 0.05 } }),
			n("LongWinter", "Long Winter", 5, 2, 1, { { Boon = "SkadiLongWinter", Rarity = "Epic" }, { Ability = "Fimbulwinter", Damage = 0.15 } }, { Capstone = true }),
		} },
	},
	Oracle = {
		{ Id = "Dawn", Name = "Dawn", Blurb = "Ostra's light: healing and Grace.", Nodes = {
			n("Mercy", "Mercy", 1, 1, 5, { { Stat = "Healing", Per = 0.03 } }),
			n("RayOfDawn", "Ray of Dawn", 1, 3, 3, { { Ability = "OstraRay", Damage = 0.05 } }),
			n("SplitRay", "Split Ray", 2, 3, 3, { { Boon = "OstraSplitBeam" } }, { Requires = "RayOfDawn" }),
			n("FullBloom", "Full Bloom", 2, 1, 3, { { Boon = "OstraFullBloom" } }),
			n("Bond", "Dawnbond", 3, 1, 3, { { Ability = "Dawnlink", Cooldown = 0.08 } }),
			n("Devotion", "Devotion", 3, 3, 3, { { Resource = "Gain", Per = 0.08 } }),
			n("Daybreak", "First Light", 4, 1, 3, { { Ability = "Daybreak", Cooldown = 0.08 } }),
			n("DawnfireStep", "Dawnfire Step", 4, 3, 3, { { Boon = "OstraBlazingStep" } }),
			n("SecondSunrise", "Eternal Sunrise", 5, 2, 1, { { Ability = "SecondSunrise", Cooldown = 0.15 }, { Resource = "Spend", Per = 0.3 } }, { Capstone = true, Requires = "Devotion" }),
		} },
		{ Id = "Tides", Name = "Tides", Blurb = "Maren's waves: sturdy support.", Nodes = {
			n("TideOrb", "Tide Orb", 1, 1, 3, { { Ability = "TideOrb", Damage = 0.05 } }),
			n("Undertow", "Undertow", 1, 3, 3, { { Ability = "Undertow", Damage = 0.08 } }),
			n("Riptide", "Riptide", 2, 1, 3, { { Ability = "RiptideBubble", Cooldown = 0.08 } }),
			n("Flow", "Flow", 2, 3, 3, { { Stat = "MaxHealthPct", Per = 0.02 } }),
			n("Whirlpool", "Maelstrom", 3, 3, 3, { { Ability = "Whirlpool", Damage = 0.1 } }),
			n("SurfRider", "Surf Rider", 3, 1, 2, { { Ability = "Surf", Cooldown = 0.1 } }),
			n("HighTide", "Spring Tide", 4, 1, 3, { { Ability = "HighTide", Cooldown = 0.08 } }),
			n("Ebb", "Ebb", 4, 3, 3, { { Taken = 0.03 } }),
			n("TidalWave", "Tidal Wave", 5, 2, 1, { { Group = "Ultimate", Damage = 0.2 }, { Stat = "Healing", Per = 0.05 } }, { Capstone = true }),
		} },
		{ Id = "Verse", Name = "Verse", Blurb = "Lyra's songs and Liora's remedies.", Nodes = {
			n("NoteShot", "Grace Note", 1, 1, 3, { { Ability = "NoteShot", Damage = 0.05 } }),
			n("Venom", "Venom", 1, 3, 3, { { Ability = "VenomDart", Damage = 0.05 } }),
			n("Chorus", "Chorus", 2, 1, 3, { { Ability = "Chorus", Cooldown = 0.08 } }),
			n("Flask", "Deep Flask", 2, 3, 3, { { Ability = "MendingFlask", Cooldown = 0.08 } }),
			n("Crescendo", "Crescendo", 3, 1, 3, { { Ability = "Crescendo", Damage = 0.1 } }, { Requires = "Chorus" }),
			n("Purify", "Purity", 3, 3, 3, { { Ability = "PurifyingFlash", Cooldown = 0.08 } }),
			n("Footwork", "Light Feet", 4, 1, 2, { { Ability = { "Waltz", "Tumble" }, Cooldown = 0.1 } }),
			n("Sanctuary", "Sanctum", 4, 3, 3, { { Ability = "Sanctuary", Cooldown = 0.08 } }),
			n("GrandFinale", "Grand Finale", 5, 2, 1, { { Ability = "GrandFinale", Damage = 0.2 }, { Group = "Ultimate", Cooldown = 0.1 } }, { Capstone = true }),
		} },
	},
}

local SPECS: { [string]: any } = {
	Guardian = {
		{ Id = "Bulwark", Name = "Bulwark", Glyph = "◆", Blurb = "An unbreakable wall: far more health and much stronger Resolve shields.",
			Passive = { { Stat = "MaxHealthPct", Per = 0.2 }, { Resource = "Spend", Per = 0.3 }, { Taken = 0.05 } },
			Nodes = {
				n("LivingWall", "Living Wall", 1, 1, 3, { { Stat = "MaxHealthPct", Per = 0.02 } }),
				n("AegisMastery", "Aegis Mastery", 1, 3, 3, { { Resource = "Spend", Per = 0.1 } }),
				n("Rally", "Rally", 2, 1, 3, { { Stat = "Healing", Per = 0.05 } }),
				n("Unbroken", "Unbroken", 2, 3, 3, { { Cond = "SelfBelow", Threshold = 0.5, Taken = 0.04 } }),
				n("MountainsHeart", "Mountain's Heart", 3, 2, 1, { { Boon = "WinterGlacialArmor", Rarity = "Epic" }, { Resource = "Gain", Per = 0.2 } }, { Capstone = true }),
			} },
		{ Id = "Warlord", Name = "Warlord", Glyph = "⚔", Blurb = "Turns punishment into power: your damage scales with your Resolve.",
			Passive = { { Cond = "Resource", Damage = 0.3 }, { Stat = "Damage", Per = 0.05 } },
			Nodes = {
				n("BattleCry", "Battle Cry", 1, 1, 3, { { Stat = "Damage", Per = 0.02 } }),
				n("WrathOfTheLine", "Wrath of the Line", 1, 3, 3, { { Cond = "Resource", Damage = 0.05 } }),
				n("Cleaver", "Cleaver", 2, 1, 3, { { Group = "Secondary", Damage = 0.06 } }),
				n("BloodiedArmour", "Bloodied Armour", 2, 3, 3, { { Stat = "Lifesteal", Per = 0.01 } }),
				n("Command", "Warlord's Command", 3, 2, 1, { { Boon = "AresRupture", Rarity = "Rare" }, { Stat = "Damage", Per = 0.05 } }, { Capstone = true }),
			} },
	},
	Slayer = {
		{ Id = "Berserker", Name = "Berserker", Glyph = "♦", Blurb = "Rage made flesh: damage climbs with Fury, and every hit feeds you.",
			Passive = { { Cond = "Resource", Damage = 0.25 }, { Resource = "Gain", Per = 0.2 }, { Stat = "Lifesteal", Per = 0.03 } },
			Nodes = {
				n("Frenzy", "Frenzy", 1, 1, 3, { { Cond = "Resource", Damage = 0.05 } }),
				n("BloodRage", "Blood Rage", 1, 3, 3, { { Cond = "SelfBelow", Threshold = 0.5, Damage = 0.05 } }),
				n("ThickSkin", "Thick Skin", 2, 1, 3, { { Stat = "MaxHealthPct", Per = 0.03 } }),
				n("Unstoppable", "Unstoppable", 2, 3, 2, { { Resource = "Decay", Per = -0.2 } }),
				n("Ragnarok", "Ragnarok", 3, 2, 1, { { Boon = "AresDoomStrike", Rarity = "Epic" }, { Resource = "Spend", Per = 0.2 } }, { Capstone = true }),
			} },
		{ Id = "Duelist", Name = "Duelist", Glyph = "⚔", Blurb = "Precision over power: crits, clean openers and fast feet.",
			Passive = { { Stat = "CritChance", Per = 0.08 }, { Stat = "CritDamage", Per = 0.25 }, { Cond = "VsFull", Damage = 0.15 } },
			Nodes = {
				n("Precision", "Precision", 1, 1, 3, { { Stat = "CritChance", Per = 0.02 } }),
				n("Counterstrike", "Counterstrike", 1, 3, 3, { { Ability = "Riposte", Damage = 0.1, Cooldown = 0.05 } }),
				n("Footwork", "Footwork", 2, 1, 3, { { Stat = "MoveSpeed", Per = 0.02 } }),
				n("LethalEdge", "Lethal Edge", 2, 3, 3, { { Stat = "CritDamage", Per = 0.08 } }),
				n("PerfectForm", "Perfect Form", 3, 2, 1, { { Group = "Primary", Damage = 0.15 }, { Boon = "AresExecution", Rarity = "Epic" } }, { Capstone = true }),
			} },
	},
	Shadow = {
		{ Id = "Assassin", Name = "Assassin", Glyph = "▼", Blurb = "One perfect strike: huge openers and harder Combo finishers.",
			Passive = { { Cond = "VsFull", Damage = 0.25 }, { Resource = "Spend", Per = 0.25 }, { Stat = "CritDamage", Per = 0.2 } },
			Nodes = {
				n("Ambush", "Ambush", 1, 1, 3, { { Cond = "VsFull", Damage = 0.06 } }),
				n("DeepCuts", "Deep Cuts", 1, 3, 3, { { Resource = "Spend", Per = 0.08 } }),
				n("MarkForDeath", "Mark for Death", 2, 1, 3, { { Cond = "VsBelow", Threshold = 0.3, Damage = 0.06 } }),
				n("ColdBlood", "Cold Blood", 2, 3, 3, { { Stat = "CritChance", Per = 0.02 } }),
				n("DeathsShadow", "Death's Shadow", 3, 2, 1, { { Boon = "AresExecution", Rarity = "Epic" }, { Ability = "Backstab", Cooldown = 0.15 } }, { Capstone = true }),
			} },
		{ Id = "Trickster", Name = "Trickster", Glyph = "★", Blurb = "Never where they aim: faster dashes, shorter cooldowns, always moving.",
			Passive = { { Group = "Mobility", Cooldown = 0.25 }, { Stat = "MoveSpeed", Per = 0.08 }, { Group = "Skill", Cooldown = 0.1 } },
			Nodes = {
				n("Sleight", "Sleight of Hand", 1, 1, 3, { { Stat = "CooldownReduction", Per = 0.02 } }),
				n("SmokeAndMirrors", "Smoke and Mirrors", 1, 3, 3, { { Ability = { "Fade", "MirrorFox" }, Cooldown = 0.1 } }),
				n("Quicksilver", "Quicksilver", 2, 1, 3, { { Stat = "MoveSpeed", Per = 0.02 } }),
				n("Misdirection", "Misdirection", 2, 3, 3, { { Taken = 0.03 } }),
				n("GrandIllusion", "Grand Illusion", 3, 2, 1, { { Boon = "ZeusThunderStep", Rarity = "Epic" }, { Boon = "WinterColdSnap", Rarity = "Rare" } }, { Capstone = true }),
			} },
	},
	Arcanist = {
		{ Id = "Stormcaller", Name = "Stormcaller", Glyph = "★", Blurb = "Rides the edge: Overload builds faster, hits harder and vents in a storm.",
			Passive = { { Resource = "Gain", Per = 0.25 }, { Resource = "Vent", Per = 0.75 }, { Cond = "Resource", Damage = 0.15 } },
			Nodes = {
				n("Overcharge", "Overcharge", 1, 1, 3, { { Cond = "Resource", Damage = 0.05 } }),
				n("ArcFlash", "Arc Flash", 1, 3, 3, { { Boon = "ZeusStaticDischarge" } }),
				n("Conductor", "Conductor", 2, 1, 3, { { Group = "Secondary", Damage = 0.06 } }),
				n("Grounded", "Grounded", 2, 3, 2, { { Taken = 0.03 } }),
				n("EyeOfTheStorm", "Eye of the Storm", 3, 2, 1, { { Boon = "ZeusChainLightning", Rarity = "Epic" }, { Resource = "Vent", Per = 0.5 } }, { Capstone = true }),
			} },
		{ Id = "Frostbinder", Name = "Frostbinder", Glyph = "◆", Blurb = "Controls the field: everything you hit slows, and slowed foes shatter.",
			Passive = { { Cond = "VsStatus", Statuses = { "Slowed", "Frozen", "Rooted", "Snared" }, Damage = 0.2 }, { Boon = "WinterFrostbite", Rarity = "Rare" }, { Taken = 0.05 } },
			Nodes = {
				n("Hoarfrost", "Hoarfrost", 1, 1, 3, { { Cond = "VsStatus", Statuses = { "Slowed", "Frozen", "Rooted", "Snared" }, Damage = 0.05 } }),
				n("Permafrost", "Permafrost", 1, 3, 3, { { Stat = "MaxHealthPct", Per = 0.03 } }),
				n("GlacialArmour", "Glacial Armour", 2, 1, 3, { { Boon = "WinterGlacialArmor" } }),
				n("WintersGrip", "Winter's Grip", 2, 3, 3, { { Group = "Primary", Damage = 0.05 } }),
				n("AbsoluteZero", "Absolute Zero", 3, 2, 1, { { Boon = "WinterShatter", Rarity = "Epic" }, { Resource = "Decay", Per = -0.3 } }, { Capstone = true }),
			} },
	},
	Oracle = {
		{ Id = "Lightbringer", Name = "Lightbringer", Glyph = "✚", Blurb = "The party's sun: bigger heals, faster Grace and brighter empowered heals.",
			Passive = { { Stat = "Healing", Per = 0.2 }, { Resource = "Gain", Per = 0.25 }, { Resource = "Spend", Per = 0.25 } },
			Nodes = {
				n("Radiant", "Radiant", 1, 1, 3, { { Stat = "Healing", Per = 0.04 } }),
				n("Halo", "Halo", 1, 3, 3, { { Boon = "DemeterOvergrowth" } }),
				n("Beacon", "Beacon", 2, 1, 3, { { Group = "Secondary", Cooldown = 0.06 } }),
				n("Blessed", "Blessed", 2, 3, 3, { { Stat = "MaxHealthPct", Per = 0.03 } }),
				n("DawnEternal", "Dawn Eternal", 3, 2, 1, { { Boon = "DemeterAbundance", Rarity = "Epic" }, { Resource = "Spend", Per = 0.25 } }, { Capstone = true }),
			} },
		{ Id = "Tidecaller", Name = "Tidecaller", Glyph = "♦", Blurb = "A battle healer: deals real damage, and the damage heals.",
			Passive = { { Stat = "Damage", Per = 0.1 }, { Stat = "Healing", Per = 0.1 }, { Stat = "Lifesteal", Per = 0.03 } },
			Nodes = {
				n("RiptideFury", "Riptide Fury", 1, 1, 3, { { Stat = "Damage", Per = 0.03 } }),
				n("DrowningDepths", "Drowning Depths", 1, 3, 3, { { Cond = "VsStatus", Statuses = { "Slowed", "Snared", "Rooted" }, Damage = 0.06 } }),
				n("UndertowPull", "Undertow Pull", 2, 1, 3, { { Group = "Primary", Damage = 0.05 } }),
				n("SeaLegs", "Sea Legs", 2, 3, 3, { { Stat = "MoveSpeed", Per = 0.02 } }),
				n("Leviathan", "Leviathan", 3, 2, 1, { { Boon = "DemeterLifesteal", Rarity = "Epic" }, { Boon = "ZeusChainLightning", Rarity = "Rare" } }, { Capstone = true }),
			} },
	},
}

----------------------------------------------------------------------------------------------------
-- Build the indexes
----------------------------------------------------------------------------------------------------

local byId: { [string]: any } = {}
local branchesOf: { [string]: { any } } = {}
local specsOf: { [string]: { any } } = {}
local specById: { [string]: any } = {}
local branchById: { [string]: any } = {}

local function freezeDeep(t: any)
	if type(t) == "table" and not table.isfrozen(t) then
		for _, v in t do
			freezeDeep(v)
		end
		table.freeze(t)
	end
end

local function addNodes(classId: string, branch: any, nodes: { any }, prefix: string, specId: string?)
	local keyToId: { [string]: string } = {}
	for _, node in nodes do
		keyToId[node.Key] = `{prefix}_{node.Key}`
	end
	for _, node in nodes do
		node.Id = keyToId[node.Key]
		node.Class = classId
		node.Branch = branch.Id
		node.Spec = specId
		if node.Requires then
			node.Requires = keyToId[node.Requires] or `{prefix}_{node.Requires}`
		end
		byId[node.Id] = node
	end
end

for _, classId in Classes.Order do
	local branches = {}
	for _, branch in TREES[classId] or {} do
		branch.Id = `{classId}_{branch.Id}`
		branch.Class = classId
		addNodes(classId, branch, branch.Nodes, branch.Id, nil)
		branchById[branch.Id] = branch
		table.insert(branches, branch)
	end
	branchesOf[classId] = branches
	local specs = {}
	for _, spec in SPECS[classId] or {} do
		spec.Class = classId
		local branch = { Id = `{classId}_{spec.Id}`, Name = spec.Name, Blurb = spec.Blurb, Class = classId, Spec = spec.Id, Nodes = spec.Nodes }
		spec.Nodes = nil
		addNodes(classId, branch, branch.Nodes, branch.Id, spec.Id)
		spec.Branch = branch
		branchById[branch.Id] = branch
		specById[spec.Id] = spec
		table.insert(specs, spec)
	end
	specsOf[classId] = specs
end
for _, branches in branchesOf do
	freezeDeep(branches)
end
for _, specs in specsOf do
	freezeDeep(specs)
end

----------------------------------------------------------------------------------------------------
-- Lookups
----------------------------------------------------------------------------------------------------

function Talents.Branches(classId: any): { any }
	return table.clone(branchesOf[classId] or {})
end

function Talents.Specs(classId: any): { any }
	return table.clone(specsOf[classId] or {})
end

function Talents.GetSpec(specId: any): any
	return if type(specId) == "string" then specById[specId] else nil
end

function Talents.Get(nodeId: any): any
	return if type(nodeId) == "string" then byId[nodeId] else nil
end

function Talents.GetBranch(branchId: any): any
	return if type(branchId) == "string" then branchById[branchId] else nil
end

local function abilityList(effect: any): { string }
	if type(effect.Ability) == "table" then
		return effect.Ability
	elseif type(effect.Ability) == "string" then
		return { effect.Ability }
	end
	return {}
end

-- Whether every ability / boon a node names exists (class-only abilities still being built read as "Later").
local availableCache: { [string]: boolean } = {}
function Talents.IsAvailable(node: any): boolean
	if type(node) ~= "table" then
		return false
	end
	local cached = availableCache[node.Id]
	if cached ~= nil then
		return cached
	end
	local ok = true
	for _, effect in node.Effects do
		if effect.Ability ~= nil then
			local any = false
			for _, id in abilityList(effect) do
				if AbilityDefinitions[id] then
					any = true
				end
			end
			ok = ok and any
		end
		if effect.Boon ~= nil and not Boons.Get(effect.Boon) then
			ok = false
		end
	end
	availableCache[node.Id] = ok
	return ok
end

function Talents.SpecOf(hero: any): string?
	if type(hero) ~= "table" or type(hero.Talents) ~= "table" then
		return nil
	end
	local classId = Classes.Of(hero)
	local entry = classId and hero.Talents[classId]
	local spec = if type(entry) == "table" then Talents.GetSpec(entry.Spec) else nil
	return if spec and spec.Class == classId then spec.Id else nil
end

----------------------------------------------------------------------------------------------------
-- Points and rules
----------------------------------------------------------------------------------------------------

function Talents.Points(level: any, bonus: any?): number
	local l = math.floor(tonumber(level) or 1)
	return math.max(l - 1, 0) + math.max(math.floor(tonumber(bonus) or 0), 0)
end

function Talents.Spent(nodes: any): number
	local total = 0
	if type(nodes) == "table" then
		for id, rank in nodes do
			if byId[id] and type(rank) == "number" then
				total += rank
			end
		end
	end
	return total
end

function Talents.BranchSpent(nodes: any, branchId: string, belowTier: number?): number
	local total = 0
	if type(nodes) == "table" then
		for id, rank in nodes do
			local node = byId[id]
			if node and node.Branch == branchId and type(rank) == "number" and (belowTier == nil or node.Tier < belowTier) then
				total += rank
			end
		end
	end
	return total
end

local function gateOf(node: any): number
	local gates = if node.Spec then Talents.SpecGates else Talents.TierGates
	return gates[node.Tier] or math.huge
end
Talents.GateOf = gateOf

-- The whole tree is consistent: known nodes of this class, ranks in 1..MaxRank, spec nodes only of the chosen spec,
-- every node's tier gate and Requires met. (Checked after every change, so unlearning can't strand a node.)
function Talents.IsValid(classId: any, nodes: any, specId: any?): (boolean, string?)
	if type(nodes) ~= "table" then
		return false, "Invalid"
	end
	for id, rank in nodes do
		local node = byId[id]
		if not node then
			return false, "Unknown"
		end
		if node.Class ~= classId then
			return false, "WrongClass"
		end
		if type(rank) ~= "number" or rank < 1 or rank > node.MaxRank or rank % 1 ~= 0 then
			return false, "Invalid"
		end
		if node.Spec and node.Spec ~= specId then
			return false, "NoSpec"
		end
		if Talents.BranchSpent(nodes, node.Branch, node.Tier) < gateOf(node) then
			return false, "Tier"
		end
		if node.Requires then
			local req = byId[node.Requires]
			if not req or (nodes[node.Requires] or 0) < req.MaxRank then
				return false, "Requires"
			end
		end
	end
	return true, nil
end

function Talents.CanLearn(classId: any, nodes: any, specId: any?, nodeId: any, level: any, bonus: any?): (boolean, string?)
	local node = Talents.Get(nodeId)
	if not node then
		return false, "Unknown"
	end
	if node.Class ~= classId then
		return false, "WrongClass"
	end
	if not Talents.IsAvailable(node) then
		return false, "Later"
	end
	nodes = if type(nodes) == "table" then nodes else {}
	local rank = nodes[nodeId] or 0
	if rank >= node.MaxRank then
		return false, "MaxRank"
	end
	if node.Spec then
		if (tonumber(level) or 1) < Talents.SpecLevel then
			return false, "Level"
		end
		if node.Spec ~= specId then
			return false, "NoSpec"
		end
	end
	if Talents.Spent(nodes) >= Talents.Points(level, bonus) then
		return false, "NoPoints"
	end
	if Talents.BranchSpent(nodes, node.Branch, node.Tier) < gateOf(node) then
		return false, "Tier"
	end
	if node.Requires then
		local req = byId[node.Requires]
		if not req or (nodes[node.Requires] or 0) < req.MaxRank then
			return false, "Requires"
		end
	end
	return true, nil
end

function Talents.CanUnlearn(classId: any, nodes: any, specId: any?, nodeId: any): (boolean, string?)
	local node = Talents.Get(nodeId)
	if not node then
		return false, "Unknown"
	end
	if node.Class ~= classId then
		return false, "WrongClass"
	end
	nodes = if type(nodes) == "table" then nodes else {}
	local rank = nodes[nodeId] or 0
	if rank <= 0 then
		return false, "NotLearned"
	end
	local after = table.clone(nodes)
	after[nodeId] = if rank > 1 then rank - 1 else nil
	local ok = Talents.IsValid(classId, after, specId)
	if not ok then
		return false, "Dependents"
	end
	return true, nil
end

-- Rebuilds a saved tree (a saved build, ONLINE.md "Wave 9" Stream B) under today's rules: learns the saved ranks one
-- at a time, lowest tier first, keeping every rank that CanLearn still allows (points, tier gates, Requires, spec,
-- "Later" nodes), so a build saved at a higher level or before a tree change comes back as much as it legally can.
-- Returns (nodes, dropped ranks).
function Talents.Restore(classId: any, saved: any, specId: any?, level: any, bonus: any?): ({ [string]: number }, number)
	local wanted: { [string]: number } = {}
	local total = 0
	if type(saved) == "table" then
		for id, rank in saved do
			local node = byId[id]
			if node and node.Class == classId and type(rank) == "number" and rank >= 1 then
				wanted[id] = math.clamp(math.floor(rank), 1, node.MaxRank)
				total += wanted[id]
			end
		end
	end
	local order = {}
	for id in wanted do
		table.insert(order, byId[id])
	end
	table.sort(order, function(a, b)
		if (a.Spec ~= nil) ~= (b.Spec ~= nil) then
			return a.Spec == nil
		end
		if a.Tier ~= b.Tier then
			return a.Tier < b.Tier
		end
		return a.Id < b.Id
	end)
	local nodes: { [string]: number } = {}
	local learned = 0
	local progress = true
	while progress do
		progress = false
		for _, node in order do
			while (nodes[node.Id] or 0) < wanted[node.Id]
				and Talents.CanLearn(classId, nodes, specId, node.Id, level, bonus)
			do
				nodes[node.Id] = (nodes[node.Id] or 0) + 1
				learned += 1
				progress = true
			end
		end
	end
	return nodes, total - learned
end

function Talents.RespecCost(level: any): number
	local l = math.max(math.floor(tonumber(level) or 1), 1)
	return 20 * l + l * l
end

function Talents.UnlearnCost(level: any): number
	return math.max(math.ceil(Talents.RespecCost(level) / 10), 1)
end

----------------------------------------------------------------------------------------------------
-- Compile
----------------------------------------------------------------------------------------------------

export type Compiled = {
	Class: string,
	Spec: string?,
	Sheet: { [string]: number },
	Resource: { [string]: number }, -- summed fractions (multiplier = 1 + value)
	Abilities: { [string]: { Damage: number, Cooldown: number } },
	Groups: { [string]: { Damage: number, Cooldown: number } },
	Conds: { any },
	Taken: number,
	Boons: { [string]: string },
}

local RARITY_INDEX = { Common = 1, Rare = 2, Epic = 3 }

local function addEffect(out: Compiled, effect: any, rank: number)
	if effect.Stat then
		out.Sheet[effect.Stat] = (out.Sheet[effect.Stat] or 0) + (effect.Per or 0) * rank
	elseif effect.Resource then
		out.Resource[effect.Resource] = (out.Resource[effect.Resource] or 0) + (effect.Per or 0) * rank
	elseif effect.Ability then
		for _, id in abilityList(effect) do
			local entry = out.Abilities[id] or { Damage = 0, Cooldown = 0 }
			out.Abilities[id] = entry
			entry.Damage += (effect.Damage or 0) * rank
			entry.Cooldown += (effect.Cooldown or 0) * rank
		end
	elseif effect.Group then
		local entry = out.Groups[effect.Group] or { Damage = 0, Cooldown = 0 }
		out.Groups[effect.Group] = entry
		entry.Damage += (effect.Damage or 0) * rank
		entry.Cooldown += (effect.Cooldown or 0) * rank
	elseif effect.Boon then
		if Boons.Get(effect.Boon) then
			local rarity = effect.Rarity or Talents.BoonRarities[math.clamp(rank, 1, 3)]
			local current = out.Boons[effect.Boon]
			if current == nil or (RARITY_INDEX[rarity] or 1) > (RARITY_INDEX[current] or 1) then
				out.Boons[effect.Boon] = rarity
			end
		end
	elseif effect.Cond then
		table.insert(out.Conds, {
			Cond = effect.Cond,
			Threshold = effect.Threshold,
			Statuses = effect.Statuses,
			Damage = (effect.Damage or 0) * rank,
			Taken = (effect.Taken or 0) * rank,
		})
	elseif effect.Taken then
		out.Taken += effect.Taken * rank
	end
end

function Talents.Compile(classId: string, nodes: any, specId: string?): Compiled
	local out: Compiled = {
		Class = classId,
		Spec = nil,
		Sheet = {},
		Resource = {},
		Abilities = {},
		Groups = {},
		Conds = {},
		Taken = 0,
		Boons = {},
	}
	if type(nodes) == "table" then
		for id, rank in nodes do
			local node = byId[id]
			if node and node.Class == classId and type(rank) == "number" and rank > 0 and Talents.IsAvailable(node)
				and (node.Spec == nil or node.Spec == specId)
			then
				for _, effect in node.Effects do
					addEffect(out, effect, math.min(rank, node.MaxRank))
				end
			end
		end
	end
	local spec = Talents.GetSpec(specId)
	if spec and spec.Class == classId then
		out.Spec = spec.Id
		for _, effect in spec.Passive do
			addEffect(out, effect, 1)
		end
	end
	out.Taken = math.min(out.Taken, Talents.TakenCap)
	return out
end

----------------------------------------------------------------------------------------------------
-- Text
----------------------------------------------------------------------------------------------------

local function pct(value: number): string
	local v = math.round(math.abs(value) * 1000) / 10
	if v == math.floor(v) then
		return `{math.floor(v)}%`
	end
	return `{v}%`
end

local GROUP_TEXT = {
	Primary = "Primary attacks",
	Secondary = "Secondary abilities",
	Skill = "Skills (Q / E)",
	Ultimate = "Ultimates",
	Mobility = "Movement abilities",
}

local function abilityName(id: string): string
	local def = AbilityDefinitions[id]
	if def and type(def.DisplayName) == "string" then
		return def.DisplayName
	end
	return (string.gsub(id, "(%l)(%u)", "%1 %2"))
end

local function resourceName(classId: string?): string
	local def = classId and Classes.Get(classId)
	return if def then def.Resource.Name else "Your resource"
end

local function damageCooldown(effect: any, rank: number): string
	local parts = {}
	if effect.Damage and effect.Damage ~= 0 then
		table.insert(parts, `+{pct(effect.Damage * rank)} damage`)
	end
	if effect.Cooldown and effect.Cooldown ~= 0 then
		table.insert(parts, `-{pct(effect.Cooldown * rank)} cooldown`)
	end
	return table.concat(parts, ", ")
end

function Talents.Describe(effect: any, rank: number, classId: string?): string
	rank = math.max(rank, 1)
	if effect.Stat then
		return StatSheet.Describe(effect.Stat, (effect.Per or 0) * rank)
	elseif effect.Resource then
		local name = resourceName(classId)
		local v = (effect.Per or 0) * rank
		if effect.Resource == "Gain" then
			return `{name} builds {pct(v)} faster`
		elseif effect.Resource == "Decay" then
			return `{name} decays {pct(v)} {if v < 0 then "slower" else "faster"}`
		elseif effect.Resource == "Spend" then
			return `Spending {name} is {pct(v)} stronger`
		elseif effect.Resource == "Vent" then
			return `Overload vents deal {pct(v)} more damage`
		end
		return `{name} +{pct(v)}`
	elseif effect.Ability then
		local names = {}
		for _, id in abilityList(effect) do
			table.insert(names, abilityName(id))
		end
		return `{table.concat(names, " and ")}: {damageCooldown(effect, rank)}`
	elseif effect.Group then
		return `{GROUP_TEXT[effect.Group] or effect.Group}: {damageCooldown(effect, rank)}`
	elseif effect.Boon then
		local boon = Boons.Get(effect.Boon)
		if not boon then
			return effect.Boon
		end
		local rarity = effect.Rarity or Talents.BoonRarities[math.clamp(rank, 1, 3)]
		return `{boon.Name} ({rarity}): {Boons.Describe(effect.Boon, rarity)}`
	elseif effect.Cond then
		local damage = (effect.Damage or 0) * rank
		local taken = (effect.Taken or 0) * rank
		if effect.Cond == "VsBelow" then
			return `+{pct(damage)} damage to enemies below {pct(effect.Threshold or 0.3)} health`
		elseif effect.Cond == "VsFull" then
			return `+{pct(damage)} damage to enemies at full health`
		elseif effect.Cond == "VsStatus" then
			return `+{pct(damage)} damage to {string.lower(table.concat(effect.Statuses or {}, ", "))} enemies`
		elseif effect.Cond == "Resource" then
			return `Up to +{pct(damage)} damage, scaling with your {resourceName(classId)}`
		elseif effect.Cond == "SelfBelow" then
			local parts = {}
			if damage ~= 0 then
				table.insert(parts, `deal +{pct(damage)} damage`)
			end
			if taken ~= 0 then
				table.insert(parts, `take {pct(taken)} less damage`)
			end
			return `Below {pct(effect.Threshold or 0.5)} health: {table.concat(parts, " and ")}`
		end
	elseif effect.Taken then
		return `Take {pct(effect.Taken * rank)} less damage`
	end
	return "?"
end

-- The node's effect lines at `rank` (rank 0 reads as rank 1: what learning it gives).
function Talents.DescribeNode(node: any, rank: number): { string }
	local out = {}
	if type(node) ~= "table" then
		return out
	end
	for _, effect in node.Effects do
		table.insert(out, Talents.Describe(effect, math.max(rank, 1), node.Class))
	end
	return out
end

function Talents.DescribeSpec(spec: any): { string }
	local out = {}
	if type(spec) ~= "table" then
		return out
	end
	for _, effect in spec.Passive do
		table.insert(out, Talents.Describe(effect, 1, spec.Class))
	end
	return out
end

-- A one-glyph icon for a node, from its first effect.
function Talents.Glyph(node: any): string
	if type(node) ~= "table" then
		return "●"
	end
	if node.Capstone then
		return "★"
	end
	local effect = node.Effects[1] or {}
	if effect.Boon then
		return "♦"
	elseif effect.Ability or effect.Group then
		return "⚔"
	elseif effect.Resource then
		return "●"
	elseif effect.Taken or effect.Stat == "MaxHealthPct" or effect.Stat == "Healing" then
		return "✚"
	end
	return "◆"
end

return table.freeze(Talents)
