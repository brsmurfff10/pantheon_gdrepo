-- Realm 2, the Asphodel Depths: a realm table in exactly the Realms.Realms.Necropolis shape (Shared/Trials/Realms.lua).
-- The coordinating session merges it as Realms.Realms.Asphodel. Mob ids are the keys of MobDefs/Asphodel.lua.
--
-- Layouts: Shared/Trials/Dungeons/Asphodel_{A,B,C} + Kit_Asphodel (vfx/dungeon/asphodel, exported with
-- `python -X utf8 roblox/tools/dungeon_to_roblox.py --realm Asphodel`); kit meshes vfx/Roblox/Dungeon_Asphodel.glb
-- imported into ReplicatedStorage.VfxMeshes.Dungeon.Asphodel. Same room sequence rule as realm 1 on every path.

return {
	Id = "Asphodel",
	Name = "Asphodel Depths",
	-- Nominal room sequence (clients' fallback for the room pips; a run's real sequence is its layout's path).
	Rooms = { "Combat", "Combat", "Choice", "Combat", "Elite", "Combat", "Choice", "Boss" },
	Layouts = { "Asphodel_A", "Asphodel_B", "Asphodel_C" },
	FallbackLayout = "Test_Mini",
	-- Mobs: Cost (wave budget), MinRoom (first room index it can appear in). Same costs per role as realm 1.
	Mobs = {
		shade = { Cost = 1, MinRoom = 1 }, -- melee fodder
		skeletal_hoplite = { Cost = 1, MinRoom = 1 }, -- melee pack
		erinyes = { Cost = 2, MinRoom = 1 }, -- ranged kiter
		cerberus_whelp = { Cost = 2, MinRoom = 2 }, -- fast (lunge)
		keres = { Cost = 2, MinRoom = 2 }, -- charger
		lemure = { Cost = 4, MinRoom = 4 }, -- bruiser
	},
	-- A wave's budget: Base + PerRoom * roomIndex + PerExtraPlayer * (party size - 1). As realm 1: the step up is in
	-- the mobs themselves (~1.25x health and damage).
	WaveBudget = { Base = 5, PerRoom = 0.8, PerExtraPlayer = 2 },
	Waves = { Early = 2, Late = 3, LateFrom = 4 },
	Elites = { "lemure", "keres", "cerberus_whelp", "skeletal_hoplite" },
	Affixes = { "Shielded", "Hasted", "Vampiric", "Molten" },
	EliteFodderWaves = 2,
	Boss = "cerberus",
	BossAdds = { "shade", "shade", "skeletal_hoplite", "skeletal_hoplite" },
}
