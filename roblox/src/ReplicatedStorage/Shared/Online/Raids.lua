-- Group content data (roblox/ONLINE.md "Dungeon Finder" and "Raids"): what the Dungeon Finder can queue for, the roles,
-- the Halls of Erebus raid (its bosses, mechanics tuning, loot, lockout) and Melinoë's Umbral Shard vendor. Shared:
-- the server (Services/Online/FinderService, RaidService) and the client (Controllers/Online/FinderUi, RaidUi) read it.
--
--   Raids.Roles                    { "Tank", "Healer", "Damage" } (queue order)
--   Raids.RoleInfo[role]           { Name, Glyph, Color }
--   Raids.RolesOf(classId) -> { role }   the roles a class may queue as (Guardian: Tank or Damage; Oracle: Healer;
--                                  the rest Damage); Raids.PrimaryRole(classId) -> role
--   Raids.Activities               ordered { Activity }: Id, Kind ("Dungeon" | "Raid"), Name, RealmId, MinLevel, Size,
--                                  Roles = { Tank = n, Healer = n, Damage = n }, BackfillAfter (seconds in queue before
--                                  the matchmaker fills the gaps with companions), Blurb
--   Raids.Activity(id) -> Activity?
--   Raids.ReadyCheck               seconds a ready check waits (20)
--   Raids.Companions               { Tank = { championId }, Healer = { ... }, Damage = { ... } } (AI companion picks)
--   Raids.Erebus                   the raid: Bosses (keyed "achlys" / "erebus"), Tuning, Loot, Shards
--   Raids.Vendor                   Melinoë's stock: { Id, Kind ("SetPiece" | "Item" | "Title"), Name, Cost, Slot?, Text }
--   Raids.VendorItem(id) -> entry?

local Raids = {}

Raids.Roles = table.freeze({ "Tank", "Healer", "Damage" })

Raids.RoleInfo = table.freeze({
	Tank = table.freeze({ Name = "Tank", Glyph = "◆", Color = Color3.fromRGB(110, 170, 255) }),
	Healer = table.freeze({ Name = "Healer", Glyph = "✚", Color = Color3.fromRGB(120, 230, 140) }),
	Damage = table.freeze({ Name = "Damage", Glyph = "⚔", Color = Color3.fromRGB(255, 120, 100) }),
})

local CLASS_ROLES = {
	Guardian = { "Tank", "Damage" },
	Oracle = { "Healer" },
}

function Raids.RolesOf(classId: any): { string }
	return table.clone(CLASS_ROLES[classId] or { "Damage" })
end

function Raids.PrimaryRole(classId: any): string
	return Raids.RolesOf(classId)[1]
end

function Raids.CanQueueAs(classId: any, role: any): boolean
	return table.find(Raids.RolesOf(classId), role) ~= nil
end

Raids.ReadyCheck = 20

-- AI companions (BotService champions) the matchmaker fills empty seats with, by role
Raids.Companions = table.freeze({
	Tank = table.freeze({ "Khepri", "Bront" }),
	Healer = table.freeze({ "Ostra", "Liora", "Maren", "Lyra" }),
	Damage = table.freeze({ "Korrin", "Vex", "Thessa", "Nyx", "Oren", "Skadi", "Ariadne", "Tamamo" }),
})

local activities = {
	{
		Id = "Necropolis",
		Kind = "Dungeon",
		Name = "The Necropolis",
		RealmId = "Necropolis",
		MinLevel = 8,
		Size = 5,
		Roles = { Tank = 1, Healer = 1, Damage = 3 },
		BackfillAfter = 20,
		Blurb = "Tombs beneath the Sunscorched Outskirts. The Sunken Warden waits at the bottom.",
	},
	{
		Id = "Yomi",
		Kind = "Dungeon",
		Name = "Yomi Shrine",
		RealmId = "Yomi",
		MinLevel = 18,
		Size = 5,
		Roles = { Tank = 1, Healer = 1, Damage = 3 },
		BackfillAfter = 20,
		Blurb = "The shrine at the end of the Lantern Road, haunted by yokai.",
	},
	{
		Id = "Asphodel",
		Kind = "Dungeon",
		Name = "Asphodel Depths",
		RealmId = "Asphodel",
		MinLevel = 28,
		Size = 5,
		Roles = { Tank = 1, Healer = 1, Damage = 3 },
		BackfillAfter = 20,
		Blurb = "Grey meadows of the dead and Cerberus' court.",
	},
	{
		Id = "Erebus",
		Kind = "Raid",
		Name = "The Halls of Erebus",
		RealmId = "Erebus",
		MinLevel = 35,
		Size = 10,
		Roles = { Tank = 2, Healer = 2, Damage = 6 },
		BackfillAfter = 30,
		Blurb = "Raid. Beneath the Underworld, the first darkness wakes. Three halls, two bosses, one weekly prize each.",
	},
}

local byId: { [string]: any } = {}
for _, activity in activities do
	activity.Roles = table.freeze(activity.Roles)
	table.freeze(activity)
	byId[activity.Id] = activity
end
Raids.Activities = table.freeze(activities)

function Raids.Activity(id: any): any
	return if type(id) == "string" then byId[id] else nil
end

----------------------------------------------------------------------------------------------------
-- The Halls of Erebus
----------------------------------------------------------------------------------------------------

Raids.Erebus = table.freeze({
	ActivityId = "Erebus",
	Name = "The Halls of Erebus",
	-- the weekly loot lockout keys and the rooms they live in (Shared/Trials/Dungeons/Erebus_Halls)
	Bosses = table.freeze({
		achlys = table.freeze({ Key = "achlys", Name = "Achlys, the Death-Mist", Room = "A", MobId = "raid_achlys", Shards = 15, Order = 1 }),
		erebus = table.freeze({ Key = "erebus", Name = "Erebus, the Unlit", Room = "T", MobId = "raid_erebus", Shards = 30, Order = 2 }),
	}),
	BossOrder = table.freeze({ "achlys", "erebus" }),
	TrashShards = 5, -- the Hall of Hollow Kings, every clear (no lockout)
	Tuning = table.freeze({
		-- health / damage on top of the level power (Leveling.MobHealthMult / MobDamageMult); group scaling below
		BossHealth = 1.0,
		BossDamage = 1.0,
		TrashHealth = 1.0,
		TrashDamage = 1.0,
		HealthPerMember = 0.45, -- every member past the first adds this much boss / trash health (companions count 0.45)
		-- balance pass 2026-12-18 (ONLINE.md "Deeper combat"): one player + 6 companions wiped on the trash's third wave
		-- and at Achlys' Wail. Companions now weigh 0.45 (was 0.6) and enemy damage eases toward CompanionDamage with
		-- the share of companions in the group (1 player + 6: x0.74; 10 players: x1).
		CompanionWeight = 0.45,
		CompanionDamage = 0.7,
		-- the trash hall
		TrashWaves = 3,
		TrashWaveGap = 4,
		-- Erebus phase 1
		WeightTick = 3, -- seconds per Umbral Weight stack on his target
		WeightMax = 10,
		WeightPerStack = 0.08, -- +8% damage taken from Erebus per stack
		WeightDecay = 4, -- seconds per stack lost when he looks elsewhere
		WeightSwapAt = 5, -- an off-tank (bot) taunts at this many stacks; players see the warning at it
		AddEvery = 26,
		AddCount = 2, -- +1 per 4 members
		AddShroud = 0.1, -- -10% damage he takes per living add
		-- phase 2
		Phase2At = 0.66,
		PulseEvery = 15,
		PulseDamage = 0.12, -- of max health, raid-wide; ramps
		PulseRamp = 0.15,
		LightOrbs = 3,
		LightRadius = 13,
		GloomTick = 1,
		GloomDamage = 0.04, -- of max health per second outside the light
		ShadeCount = 2, -- +1 per 4 members
		ShadeSpeed = 11,
		ShadeHit = 0.3, -- of max health when a shade reaches its prey
		SoakEvery = 20,
		SoakRadius = 9,
		SoakTime = 6,
		SoakFail = 0.45, -- of max health, raid-wide, when a circle isn't held
		-- phase 3
		Phase3At = 0.33,
		Enrage = 150, -- seconds after the split before he wipes the raid
		VoidStart = 88, -- the arena circle's radius at the split
		VoidEnd = 34, -- ... and at the enrage
		VoidDamage = 0.12, -- of max health per second in the void
		SplitWindow = 10, -- seconds the second half has to die after the first
		ReformHealth = 0.5, -- a half that dies alone comes back with this fraction of its health
		-- Achlys
		TearsEvery = 14,
		TearsRadius = 8,
		TearsDamage = 0.08,
		WailAt = 0.5,
		WailCount = 3,
	}),
	-- what each boss's loot chest holds (per player, within the lockout): an item of the class's Raiment of the
	-- Unlit with SetChance, else a Legendary-or-better roll; always gold
	Loot = table.freeze({
		achlys = table.freeze({ SetChance = 0.35, Gold = 900 }),
		erebus = table.freeze({ SetChance = 0.7, Gold = 2200, Title = "Bane of the Unlit" }),
	}),
})

----------------------------------------------------------------------------------------------------
-- Melinoë's Umbral Shard vendor (Helios' Rest)
----------------------------------------------------------------------------------------------------

local vendor = {
	{ Id = "set_helm", Kind = "SetPiece", Slot = "Helm", Name = "Raiment of the Unlit: helm", Cost = 60, Text = "Your class's Unlit helm (or another piece if it has none)." },
	{ Id = "set_chest", Kind = "SetPiece", Slot = "Chest", Name = "Raiment of the Unlit: chest", Cost = 90, Text = "Your class's Unlit chest piece (or another piece if it has none)." },
	{ Id = "set_any", Kind = "SetPiece", Slot = nil, Name = "Raiment of the Unlit: any piece", Cost = 75, Text = "A random piece of your class's Raiment of the Unlit." },
	{ Id = "umbral_cache", Kind = "Item", Name = "Umbral Cache", Cost = 40, Text = "A Legendary-or-better item at your level." },
	{ Id = "title_lightbringer", Kind = "Title", Name = "Title: Lightbringer", Title = "Lightbringer", Achievement = "raid_lightbringer", Cost = 250, Text = "Wear the dark's defeat: the title \"Lightbringer\"." },
}
for _, entry in vendor do
	table.freeze(entry)
end
Raids.Vendor = table.freeze(vendor)

function Raids.VendorItem(id: any): any
	for _, entry in vendor do
		if entry.Id == id then
			return entry
		end
	end
	return nil
end

return table.freeze(Raids)
