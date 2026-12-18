-- The Codex (ONLINE.md "Overhaul: the Godforged" / "Ability customization"): every ability in AbilityDefinitions,
-- as a Pantheon Online hero can earn and equip it. Shared, pure data + helpers (server LoadoutService, client
-- AbilitiesUi).
--
-- Entry = {
--   Id, Name, Description,                AbilityDefinitions id, DisplayName, Description
--   Group,       "Primary" | "Secondary" | "Skill" | "Ultimate" | "Mobility" (from the kit slot it comes from:
--                Q and E -> Skill (fits Q or E), R -> Ultimate, Space -> Mobility)
--   Champion,    the champion whose kit it belongs to (legacy abilities: the champion they were cut from)
--   Class,       the class of that champion (Shared/Online/Classes); nil for an ability with no champion (any class)
--   Signature,   true: needs its champion's own machinery, so it is only usable with that champion as the hero's
--                PATRON (Shared/Online/Patrons; was: the worn Vessel; audit below)
--   Unlock,      how it is earned: "Starter" (comes with its Vessel: signatures), "Oracle" (bought; also drops as an
--                Echo), "Echo" (mainly drops; the Oracle sells it dearer), "Quest" (legacy techniques, quest rewards)
--   OracleCost,  { Gold, Essence } to buy it at the Oracle, nil when it can't be bought
--   Tier,        1 (Primary / Secondary / Mobility), 2 (Skill), 3 (Ultimate): drop rarity, prices, rank costs
--   Heals,       true when the ability heals (rank bonus to healing, see LoadoutService)
--   Synergy,     optional { abilityId }: what it plays off (Seal needs ink strokes...), for the UI
--   Lore,        one or two evocative lines
--   ClassOnly,   true for a class-only ability (CLASS_ONLY: Taunt, Execute, Backstab, Vent, Resurrect): no champion,
--                Class set directly, equippable only by that class (never in another class's flex slot)
-- }
-- Every kit ability is also a starting ability for a hero created with that Vessel (Codex.KitLoadout).
--
-- API:
--   Codex.Groups, Codex.Slots, Codex.SlotLevels ({ [slot] = level }), Codex.MaxRank (15), Codex.MaxSockets (2)
--   Codex.RankLevels ({ [rank] = hero level }): wave 5 (MaxLevel 80) ranks 11-15 open at levels 30, 40, 50, 60, 70;
--   ranks 1-10 need only gold and Essence
--   Codex.RankUnlockLevel(rank) -> number           the hero level rank `rank` needs (1 for ranks 1-10)
--   Codex.Get(id) -> Entry?                          Codex.All() -> { Entry } (by champion, then slot order)
--   Codex.ForGroup(group) -> { Entry }               Codex.ForChampion(championId) -> { Entry }
--   Codex.SlotGroup(slot) -> group?                  Codex.FitsSlot(id, slot) -> boolean
--   Codex.SlotUnlockLevel(slot) -> number            (Primary / Secondary / Space 1, Q 2, E 4, R 6)
--   Codex.KitLoadout(championId) -> { [slot] = id }  the Vessel's kit
--   Codex.IsUnlocked(hero, id) -> boolean            hero.Abilities[id], or a signature of the hero's patron
--   Codex.CanEquip(hero, id, slot) -> (ok, reason?)  reasons: "Unknown", "BadSlot", "WrongGroup", "SlotLocked",
--                                                    "WrongClass" (another class's ability outside the flex slot),
--                                                    "Signature" (needs its champion as patron), "Locked" (not unlocked)
--   Codex.IsFavoured(hero, id) -> boolean            its origin champion is the hero's patron (Patrons: +damage /
--                                                    healing, -cooldown)
--   Codex.ClassAllows(hero, id, slot) -> boolean     the class rule alone: the ability is the hero's class's (or
--                                                    classless), or it is a Skill going into the flex slot (E)
--   Codex.IsFlex(hero, id) -> boolean                another class's Skill (only the flex slot takes it; never a
--                                                    ClassOnly one: those only fit their own class)
--   Codex.ForClass(classId) -> { Entry }             the class's pool (its champions' kits, legacy ones included)
--   Codex.RankCost(id, rank) -> { Gold, Essence }?   the price of rank -> rank + 1 (nil at MaxRank)
--   Codex.RankDamage(rank) -> number                 1 + 0.07 (rank - 1): damage / healing multiplier
--   Codex.RankCooldown(rank) -> number               1 - 0.015 (rank - 1): cooldown multiplier
--   Codex.SocketCount(rank) -> number                1, 2 from rank 5
--   Codex.EchoEssence(id) -> number                  Essence an Echo of an already-unlocked ability becomes
--
-- SIGNATURE AUDIT (2026-12-15). Every champion service, AbilityService, AbilityHandlers, CounterService,
-- ProjectileService and CombatService path that keys on the champion (ChampionId == "<X>", champion.Abilities, a
-- champion-only attribute) was read. Ability behaviour is driven by definition fields (Beam, Bloom, Spindle, Javelin,
-- Wisp, InkStroke, Chill...) and state keyed by the caster Model, so almost everything works on any Vessel. What is
-- tied to a champion is its PASSIVE, which stays with the Vessel (it is the body's power, not an ability's):
--
--   Champion  Champion-keyed thing                          Verdict
--   --------  --------------------------------------------  ---------------------------------------------------------
--   Lyra      Tempo (TempoStart, AbilityService -> Judge)   Vessel passive. Her abilities work anywhere; only a Lyra
--                                                           Vessel's casts can land On Beat (LyraService.Boost = 1
--                                                           otherwise). LyraService's OnBeat slot lookup -> Loadout.
--   Skadi     Charge (ChargeStart remote only for Skadi),   Generalised: ChargeStart charges any slot whose ability has
--             charge-break / primed / owl clean-up only     Javelin; SkadiService's tick and death clean-up run for any
--             for ChampionId "Skadi"                        model holding charge / primed / owl state. Ice self-speed
--                                                           stays the Skadi Vessel's passive. Chill is per ability.
--   Tamamo    Nine Tails (Tails attribute only on Tamamo)   Generalised: tail costs are paid only by a Vessel with the
--                                                           Tails resource (AbilityService); TamamoService.SetTails
--                                                           never creates the attribute. Other Vessels cast free.
--             Mirror Fox: a TamamoClone summon in her       SIGNATURE: the decoy is a Tamamo body that only mimics
--             body that mimics Foxfire Wisp                 Foxfire Wisp; on another Vessel it fools no one.
--             Swap Step: swaps with the clone if alive      Plain dash otherwise: not signature.
--   Khepri    Sand Armour (ChampionId "Khepri")             Vessel passive. Rolling Sun / Sinkhole / Sandwall /
--                                                           Dune Shell are keyed by the caster: work anywhere.
--   Ariadne   Spindles / threads (caster attribute)         Per caster: works anywhere (Snap / Silk Swing pair with
--                                                           Spindle; see Synergy). Client AriadneFx draws threads only
--                                                           for ChampionId "Ariadne" models (cosmetic; reported).
--   Oren      Ink strokes (definition.InkStroke)            Per ability: works anywhere. Seal / Final Calligraphy want
--                                                           strokes from Brushstroke / Ink Lunge (Synergy).
--   Ostra     Beam lease, bloom, link, sunrise              Per caster: works anywhere. Ray of Dawn is a held Primary.
--   Thessa    Rods (RodService, PlantRod / Rod / Storm)     Per caster: Thunderhead needs rods from Static Step / Pylon
--                                                           Toss (Synergy), refused "NoRods" otherwise.
--   Vex, Bront, Nyx, Liora, Korrin, Maren, Mammon, Plutus   Generic handlers only (Mark, Combo, Counter, Toggle,
--                                                           Burrow, Barrier...): work anywhere.
--   CombatService.Register sets TempoStart (Lyra) and Tails (Tamamo): Vessel passives, unchanged.
-- Patrons (2026-12-17, Shared/Online/Patrons): for a Pantheon Online hero every "Vessel passive" above now follows the
-- hero's PATRON instead of the worn body (CombatService.PassiveOf; PatronService fixes TempoStart / Tails), and
-- signatures need their champion as the patron. Arena / VS AI / Trials bodies keep their own passives.
-- Result: Signature = { MirrorFox }. Champion-tied visuals in client FX modules (BrontFx, KhepriFx, OrenFx, LyraFx,
-- AriadneFx, TamamoFx, PlutusFx, EffectsController's Korrin / Maren stuns) check ChampionId for cosmetic extras.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions")) :: any
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions")) :: any
local Classes = require(script.Parent:WaitForChild("Classes")) :: any
local Patrons = require(script.Parent:WaitForChild("Patrons")) :: any

local Codex = {}

Codex.Groups = table.freeze({ "Primary", "Secondary", "Skill", "Ultimate", "Mobility" })
Codex.Slots = table.freeze({ "Primary", "Secondary", "Q", "E", "R", "Space" })
Codex.SlotLevels = table.freeze({ Primary = 1, Secondary = 1, Space = 1, Q = 2, E = 4, R = 6 })
Codex.MaxRank = 15
Codex.RankLevels = table.freeze({ [11] = 30, [12] = 40, [13] = 50, [14] = 60, [15] = 70 })
Codex.MaxSockets = 2

local SLOT_GROUP = table.freeze({
	Primary = "Primary",
	Secondary = "Secondary",
	Q = "Skill",
	E = "Skill",
	R = "Ultimate",
	Space = "Mobility",
})
local GROUP_TIER = { Primary = 1, Secondary = 1, Mobility = 1, Skill = 2, Ultimate = 3 }
local GROUP_UNLOCK = { Primary = "Oracle", Secondary = "Oracle", Mobility = "Oracle", Skill = "Echo", Ultimate = "Echo" }
local ORACLE_COST = {
	[1] = { Gold = 150, Essence = 10 },
	[2] = { Gold = 400, Essence = 35 },
	[3] = { Gold = 900, Essence = 90 },
}
-- Echo-unlocked abilities cost this much more at the Oracle (the drop is the intended road)
local ECHO_PRICE_MULT = 1.5
local TIER_RANK_MULT = { [1] = 1, [2] = 1.5, [3] = 2.2 }
local ECHO_ESSENCE = { [1] = 10, [2] = 20, [3] = 40 }

local SIGNATURE: { [string]: boolean } = {
	MirrorFox = true,
}

-- Class-only abilities (ONLINE.md "Class-only abilities"; server: Services/Online/ClassAbilities): no champion, the
-- class given here. Bought at the Oracle (also drop as Echoes), like any kit ability of their group.
local CLASS_ONLY: { [string]: { Group: string, Class: string } } = {
	Taunt = { Group = "Skill", Class = "Guardian" },
	Execute = { Group = "Skill", Class = "Slayer" },
	Backstab = { Group = "Skill", Class = "Shadow" },
	Vent = { Group = "Skill", Class = "Arcanist" },
	Resurrect = { Group = "Ultimate", Class = "Oracle" },
}

-- Abilities in AbilityDefinitions that no current kit uses (older drafts of Vex, Bront and Nyx): earned by quests.
local LEGACY: { [string]: { Group: string, Champion: string } } = {
	ArcaneBolt = { Group = "Primary", Champion = "Vex" },
	Blink = { Group = "Mobility", Champion = "Vex" },
	BrontStrike = { Group = "Primary", Champion = "Bront" },
	SeismicCleave = { Group = "Secondary", Champion = "Bront" },
	Earthshatter = { Group = "Ultimate", Champion = "Bront" },
	CombatRoll = { Group = "Mobility", Champion = "Bront" },
	Shadowstep = { Group = "Mobility", Champion = "Nyx" },
	ShadowBlades = { Group = "Skill", Champion = "Nyx" },
}

local SYNERGY: { [string]: { string } } = {
	Snap = { "Spindle" },
	SilkSwing = { "Spindle" },
	Seal = { "OrenBrushstroke", "InkLunge" },
	FinalCalligraphy = { "OrenBrushstroke", "InkLunge" },
	Thunderhead = { "StaticStep", "PylonToss" },
	SwapStep = { "MirrorFox" },
	AvalancheStep = { "FrostJavelin" },
	Glide = { "GlacialShard", "AvalancheStep", "Fimbulwinter" },
	GildedPyre = { "BlackTithe" },
	Eruption = { "KorrinJab", "KindlingGuard", "CinderChain" },
}

local LORE: { [string]: string } = {
	-- Vex
	VexShard = "A splinter of the night sky, still cold from the void between stars.",
	PiercingBolt = "Vex drew this bolt from a comet's tail; it has never learned to stop.",
	ArcaneSnare = "A slow orb of bound starlight. What it touches forgets how to move.",
	AstralBarrage = "The heavens remember every grudge, and settle them in spirals.",
	PrismWard = "A ward of folded light: strike it and your own hand answers.",
	PhaseShift = "For a heartbeat the body becomes rumour, and rumour cannot bleed.",
	ArcaneBolt = "The first spell every star-reader learns, and the last one they forget.",
	Blink = "Step through the seam of the world. Mind the walls; they mind you.",
	-- Bront
	BrontCleaves = "Two swings of a mountain-forged axe: the second always lands heavier.",
	AxeThrow = "Bront's axe comes back eventually. The ones it hits rarely do.",
	Bulwark = "A shield that has stood against avalanches does not fear arrows.",
	Charge = "Bront does not go around things.",
	IronRally = "Raise the shield, raise the line. Iron answers iron.",
	BrontLeap = "The mountain leaps, and the valley braces.",
	BrontStrike = "The plain swing of a man who has chopped more trees than enemies. So far.",
	SeismicCleave = "Patience, then thunder: the axe sings low before it sings loud.",
	Earthshatter = "A warning, a tremor, then the ground itself takes your side.",
	CombatRoll = "No grace, no glory. Just out of the way.",
	-- Nyx
	ShadeCombo = "Stab, stab, and the shadow finishes the sentence.",
	NyxDagger = "A dagger with a grudge: it never settles for one throat.",
	Fade = "Strike at Nyx and you strike at smoke; the knife comes from elsewhere.",
	UmbralHook = "A hooked blade on a thread of night. Where it bites, she follows.",
	Nightfall = "Pull the dusk down early. In the dark, everyone is prey but you.",
	EvasiveDash = "Shadows have no distance, only doorways.",
	Shadowstep = "An older trick of the umbral school: become the gap between torches.",
	ShadowBlades = "Five blades in a fan. Up close, mercy is a rounding error.",
	-- Liora
	VenomDart = "An alchemist's kiss, slow and patient as rot.",
	MendingFlask = "Glass, honey, and something better left unnamed. It works.",
	PurifyingFlash = "A burst of white light that remembers what you were before the curse.",
	Petrify = "Liora's stone arrow: the target becomes a statue of their last mistake.",
	Tumble = "Roll with the fall, rise faster than they can aim.",
	Sanctuary = "A bubble of distilled devotion, thrown across any distance.",
	-- Korrin
	KorrinJab = "Jab, jab, and an uppercut that leaves embers in the bruise.",
	SearingHaymaker = "Rise above the fight, then bring the sun down with your fist.",
	KindlingGuard = "Hit the forge and the forge hits back.",
	CinderChain = "A burning chain: it never asks you to come closer.",
	Eruption = "Korrin slams the ground and the mountain's temper answers.",
	BlazeRush = "A streak of fire across the field, and whatever stood in it.",
	-- Thessa
	SparkBolt = "Every third spark remembers it was meant to be lightning.",
	ForkedLightning = "The bolt splits, as rivers do, toward everything downhill.",
	StormWall = "A curtain of lightning: the storm's way of saying no.",
	PylonToss = "Plant a rod and the sky learns your address.",
	Thunderhead = "Call the storm home to every rod you planted. It is always hungry.",
	StaticStep = "Thessa moves at the speed of a thought, and leaves a rod where she stood.",
	-- Maren
	TideOrb = "Sea-water blessed in a drowned temple: cool for friends, cold for foes.",
	Undertow = "The tide pulls back before it strikes; so does Maren.",
	RiptideBubble = "A sphere of the deep, carried up to keep the arrows out.",
	Whirlpool = "Every current ends somewhere. This one ends at the centre.",
	HighTide = "Bring the sea ashore, all at once, around you.",
	Surf = "Ride the wave in, and keep the momentum.",
	-- Mammon
	GildedRend = "Gold has edges, and Mammon knows every one of them.",
	AlchemistsGamble = "Three potions, one choice, and the house always wins.",
	MidasHoard = "Become your own treasure: untouchable, unmoving, and about to burst.",
	BlackTithe = "Oil for the lamps of the greedy. It burns beautifully.",
	GildedPyre = "A ring of fire paid for in gold. Oiled debtors pay double.",
	CoinRush = "Wherever Mammon runs, coins fall. Wherever coins fall, Mammon runs.",
	-- Plutus
	CovetousStaff = "The staff wants what you have. It reaches for it, thrice.",
	CrystalBarrage = "Crystal grown in the dark of the earth, loosed into the light.",
	CrystalBulwark = "A ring of crystal no one crosses, not even the one who raised it.",
	AvariceAura = "Greed is heavy. Those near Plutus feel it in their legs.",
	Shatterquake = "Strike the hoard beneath the world and let the spikes do the talking.",
	Burrow = "The earth keeps its treasures underground. Plutus is a treasure.",
	-- Ostra
	OstraRay = "A thread of first light: it mends a friend or burns a foe, never both.",
	MorningBloom = "A bud of dawn that opens for allies and closes like a fist on enemies.",
	Dawnlink = "Ostra shares the blows meant for her friend, as the sun shares the sky.",
	Daybreak = "The sun breaks the horizon, and the enemy's voice breaks with it.",
	SecondSunrise = "The sun always rises again. So, for a while, does whoever she marks.",
	Sunstep = "Petals scatter where she steps; allies she passes feel morning in their veins.",
	-- Ariadne
	AriadneNeedle = "A silver needle trailing crimson thread. Three stitches and you're hemmed in.",
	Spindle = "Every labyrinth starts with a single spindle in the ground.",
	Snap = "Pull every thread at once, and the web becomes a trap.",
	Reel = "A barbed thread with a patient hand on the other end.",
	Labyrinth = "Ariadne once led a hero out of the maze. She remembers how to lock one in.",
	SilkSwing = "The thread holds. It always holds, if she spun it.",
	-- Oren
	OrenBrushstroke = "Every cut is a character; every enemy, a page.",
	Riposte = "An ensō drawn in the air: strike it and the circle closes on you.",
	InkLunge = "A single stroke from margin to margin, through whoever stands in the line.",
	Seal = "The vermilion seal finishes the poem. The more strokes, the louder it reads.",
	FinalCalligraphy = "He writes his last word across four enemies before any of them falls.",
	InkStep = "Melt into ink, re-form a breath away, leave the floor stained behind.",
	-- Khepri
	ScarabMaul = "The scarab pushes the sun across the sky. The maul pushes everything else.",
	Sandwall = "Khepri raises the desert itself between his friends and their foes.",
	DuneShell = "A bronze carapace that has outlasted empires shuts around him.",
	Sinkhole = "The desert opens its mouth, and it is always hungry.",
	RollingSun = "Curl up, catch fire, and roll the dawn over your enemies.",
	SandSurge = "A wave of sand that carries its first victim like a trophy.",
	-- Skadi
	FrostJavelin = "Patience freezes into power: hold it, and the ice creeps up the shaft.",
	GlacialShard = "A piece of the glacier, thrown hard enough to start a new one.",
	FrostSentinel = "An owl of living ice that pecks at warmth wherever it finds it.",
	AvalancheStep = "Skate away from the danger and leave the danger a slope.",
	Fimbulwinter = "The endless winter, summoned for a few seconds. Long enough.",
	Glide = "On ice, Skadi never quite stops.",
	-- Lyra
	NoteShot = "A note that wounds a foe and then, still ringing, finds a friend.",
	Chorus = "Sing as you walk, and the wounded walk with you.",
	Crescendo = "The music swells, and whoever hears it moves faster and hits harder.",
	Discord = "A chord no ear can bear: the enemy stumbles out of time.",
	GrandFinale = "Every song ends. Hers ends with a shockwave and a standing ovation.",
	Waltz = "Take my hand: we trade places, and the enemy aims at the wrong dancer.",
	-- Tamamo
	FoxfireWisp = "Blue foxfire that curls toward its prey like a playful, hungry pet.",
	KitsuneBi = "Three lanterns on a mountain path, and each one has seen you.",
	MirrorFox = "Which one is the fox? Only Tamamo's own body can cast this lie.",
	FoxMaskCharm = "Put on the mask and walk toward the trickster, smiling.",
	ShrineGates = "Seven torii in a row: walk through them for blessings, stand in them for ruin.",
	SwapStep = "A hop, a giggle, and the fox is suddenly where her copy was.",
	-- Class-only
	Taunt = "A Guardian's oath, shouted loud enough that every beast in earshot takes it personally.",
	Execute = "The Slayer's last lesson: the weaker they get, the heavier the blade.",
	Backstab = "A Shadow is never in front of you. That is the whole trick.",
	Vent = "Every Arcanist learns to open the valve before the vessel cracks.",
	Resurrect = "The Oracle catches a soul on its way out and politely insists it stay.",
}

local entries: { [string]: any } = {}
local order: { any } = {}

local HEAL_KEYS = { AllyHeal = true, SelfHeal = true, Heal = true, HealPerSecond = true, HealFraction = true }
local function heals(value: any, depth: number): boolean
	if type(value) ~= "table" or depth > 4 then
		return false
	end
	for key, child in value do
		if HEAL_KEYS[key] and type(child) == "number" and child > 0 then
			return true
		end
		if type(child) == "table" and heals(child, depth + 1) then
			return true
		end
	end
	return false
end

local function costOf(tier: number, unlock: string): any
	if unlock ~= "Oracle" and unlock ~= "Echo" then
		return nil
	end
	local base = ORACLE_COST[tier] or ORACLE_COST[1]
	local mult = if unlock == "Echo" then ECHO_PRICE_MULT else 1
	return table.freeze({ Gold = math.floor(base.Gold * mult), Essence = math.floor(base.Essence * mult) })
end

local function add(id: string, group: string, championId: string?, slotIndex: number, legacy: boolean)
	local definition = AbilityDefinitions[id]
	if not definition or entries[id] then
		return
	end
	local signature = SIGNATURE[id] == true
	local classOnly = CLASS_ONLY[id]
	local tier = GROUP_TIER[group] or 1
	local unlock = if signature then "Starter"
		elseif legacy then "Quest"
		elseif classOnly then "Oracle"
		else GROUP_UNLOCK[group] or "Oracle"
	local entry = table.freeze({
		Id = id,
		Name = definition.DisplayName or id,
		Description = definition.Description or "",
		Group = group,
		Champion = championId,
		Class = if classOnly then classOnly.Class else Classes.ForChampion(championId),
		ClassOnly = classOnly ~= nil,
		Signature = signature,
		Unlock = unlock,
		OracleCost = costOf(tier, unlock),
		Tier = tier,
		Heals = heals(definition, 0),
		Synergy = if SYNERGY[id] then table.freeze(table.clone(SYNERGY[id])) else nil,
		Lore = LORE[id] or "",
		Legacy = legacy,
		SortKey = slotIndex,
	})
	entries[id] = entry
	table.insert(order, entry)
end

-- Kit abilities, champion by champion (alphabetical), in slot order.
local championIds = {}
for id, champion in ChampionDefinitions do
	if champion.Playable ~= false and type(champion.Abilities) == "table" and next(champion.Abilities) ~= nil then
		table.insert(championIds, id)
	end
end
table.sort(championIds)
for _, championId in championIds do
	local kit = ChampionDefinitions[championId].Abilities
	for index, slot in Codex.Slots do
		local id = kit[slot]
		if type(id) == "string" then
			add(id, SLOT_GROUP[slot], championId, index, false)
		end
	end
end
-- Class-only abilities, class by class (Classes.Order).
for classIndex, classId in Classes.Order do
	local ids = {}
	for id, info in CLASS_ONLY do
		if info.Class == classId then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	for _, id in ids do
		add(id, CLASS_ONLY[id].Group, nil, 50 + classIndex, false)
	end
end
-- Legacy abilities, then anything else (a definition added later without a kit or a LEGACY entry: a Skill).
local legacyIds = {}
for id in LEGACY do
	table.insert(legacyIds, id)
end
table.sort(legacyIds)
for _, id in legacyIds do
	add(id, LEGACY[id].Group, LEGACY[id].Champion, 99, true)
end
local rest = {}
for id in AbilityDefinitions do
	if not entries[id] then
		table.insert(rest, id)
	end
end
table.sort(rest)
for _, id in rest do
	add(id, "Skill", nil, 99, true)
end

-- API ------------------------------------------------------------------------------------------------------------

function Codex.Get(id: any): any
	return if type(id) == "string" then entries[id] else nil
end

function Codex.All(): { any }
	return table.clone(order)
end

function Codex.ForGroup(group: string): { any }
	local out = {}
	for _, entry in order do
		if entry.Group == group then
			table.insert(out, entry)
		end
	end
	return out
end

function Codex.ForChampion(championId: string): { any }
	local out = {}
	for _, entry in order do
		if entry.Champion == championId and not entry.Legacy then
			table.insert(out, entry)
		end
	end
	return out
end

function Codex.ForClass(classId: string): { any }
	local out = {}
	for _, entry in order do
		if entry.Class ~= nil and entry.Class == classId then
			table.insert(out, entry)
		end
	end
	return out
end

function Codex.IsFlex(hero: any, id: any): boolean
	local entry = Codex.Get(id)
	local class = Classes.Of(hero)
	return entry ~= nil and entry.Group == "Skill" and not entry.ClassOnly and entry.Class ~= nil and class ~= nil and entry.Class ~= class
end

function Codex.ClassAllows(hero: any, id: any, slot: any): boolean
	local entry = Codex.Get(id)
	if not entry then
		return false
	end
	local class = Classes.Of(hero)
	if entry.Class == nil or class == nil or entry.Class == class then
		return true
	end
	return slot == Classes.FlexSlot and entry.Group == "Skill" and not entry.ClassOnly
end

function Codex.SlotGroup(slot: any): string?
	return if type(slot) == "string" then SLOT_GROUP[slot] else nil
end

function Codex.FitsSlot(id: any, slot: any): boolean
	local entry = Codex.Get(id)
	local group = Codex.SlotGroup(slot)
	return entry ~= nil and group ~= nil and entry.Group == group
end

function Codex.SlotUnlockLevel(slot: any): number
	return (type(slot) == "string" and Codex.SlotLevels[slot]) or math.huge
end

function Codex.KitLoadout(championId: string): { [string]: string }
	local out = {}
	local champion = ChampionDefinitions[championId]
	for _, slot in Codex.Slots do
		local id = champion and champion.Abilities and champion.Abilities[slot]
		if type(id) == "string" and AbilityDefinitions[id] then
			out[slot] = id
		end
	end
	return out
end

function Codex.IsUnlocked(hero: any, id: string): boolean
	local entry = Codex.Get(id)
	if not entry or type(hero) ~= "table" then
		return false
	end
	if entry.Signature then
		return entry.Champion ~= nil and Patrons.Of(hero) == entry.Champion
	end
	return type(hero.Abilities) == "table" and hero.Abilities[id] ~= nil
end

function Codex.CanEquip(hero: any, id: any, slot: any): (boolean, string?)
	local entry = Codex.Get(id)
	if not entry then
		return false, "Unknown"
	end
	local group = Codex.SlotGroup(slot)
	if not group then
		return false, "BadSlot"
	end
	if entry.Group ~= group then
		return false, "WrongGroup"
	end
	local level = if type(hero) == "table" and type(hero.Level) == "number" then hero.Level else 1
	if level < Codex.SlotUnlockLevel(slot) then
		return false, "SlotLocked"
	end
	if not Codex.ClassAllows(hero, id, slot) then
		return false, "WrongClass"
	end
	if entry.Signature and (type(hero) ~= "table" or entry.Champion == nil or Patrons.Of(hero) ~= entry.Champion) then
		return false, "Signature"
	end
	if not Codex.IsUnlocked(hero, id) then
		return false, "Locked"
	end
	return true, nil
end

function Codex.IsFavoured(hero: any, id: any): boolean
	local entry = Codex.Get(id)
	return entry ~= nil and entry.Champion ~= nil and Patrons.Of(hero) == entry.Champion
end

function Codex.RankCost(id: any, rank: number): { Gold: number, Essence: number }?
	local entry = Codex.Get(id)
	if not entry or rank < 1 or rank >= Codex.MaxRank then
		return nil
	end
	local mult = TIER_RANK_MULT[entry.Tier] or 1
	return {
		Gold = math.floor(60 * rank ^ 1.5 * mult),
		Essence = math.floor(8 * rank ^ 1.3 * mult),
	}
end

function Codex.RankUnlockLevel(rank: number): number
	return (type(rank) == "number" and Codex.RankLevels[rank]) or 1
end

function Codex.RankDamage(rank: number): number
	return 1 + 0.07 * (math.clamp(rank, 1, Codex.MaxRank) - 1)
end

function Codex.RankCooldown(rank: number): number
	return 1 - 0.015 * (math.clamp(rank, 1, Codex.MaxRank) - 1)
end

function Codex.SocketCount(rank: number): number
	return if rank >= 5 then 2 else 1
end

function Codex.EchoEssence(id: any): number
	local entry = Codex.Get(id)
	return ECHO_ESSENCE[entry and entry.Tier or 1] or 10
end

return table.freeze(Codex)
