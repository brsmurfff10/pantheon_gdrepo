-- Realm 3, "Yomi Shrine": the realm table in exactly the Realms.Realms.Necropolis shape (Shared/Trials/Realms.lua),
-- for the coordinator to merge as Realms.Realms.Yomi. Mob ids are the keys of MobDefs/Yomi.lua; layouts are the
-- generated Shared/Trials/Dungeons/Yomi_A/B/C (kit Kit_Yomi, meshes vfx/Roblox/Dungeon_Yomi.glb).

return {
	Id = "Yomi",
	Name = "Yomi Shrine",
	-- Nominal room sequence (clients' fallback for the room pips; a run's real sequence is its layout's path).
	Rooms = { "Combat", "Combat", "Choice", "Combat", "Elite", "Combat", "Choice", "Boss" },
	Layouts = { "Yomi_A", "Yomi_B", "Yomi_C" },
	FallbackLayout = "Test_Mini",
	-- Mobs: Cost (wave budget), MinRoom (first room index it can appear in). Same roles and costs as realm 1.
	Mobs = {
		kappa = { Cost = 1, MinRoom = 1 }, -- melee fodder
		tengu = { Cost = 1, MinRoom = 1 }, -- melee pack (knockback gust)
		jorogumo = { Cost = 2, MinRoom = 1 }, -- ranged kiter (rooting silk)
		kamaitachi = { Cost = 2, MinRoom = 2 }, -- fast lunger
		jiangshi = { Cost = 2, MinRoom = 2 }, -- charger (devours the fallen)
		oni = { Cost = 4, MinRoom = 4 }, -- bruiser
	},
	-- A wave's budget: Base + PerRoom * roomIndex + PerExtraPlayer * (party size - 1). Realm 1's numbers: the realm's
	-- difficulty step is in the mobs' own health and damage (~1.5x realm 1).
	WaveBudget = { Base = 5, PerRoom = 0.8, PerExtraPlayer = 2 },
	Waves = { Early = 2, Late = 3, LateFrom = 4 },
	Elites = { "oni", "jiangshi", "kamaitachi", "tengu" },
	Affixes = { "Shielded", "Hasted", "Vampiric", "Molten" },
	EliteFodderWaves = 2,
	Boss = "shuten_doji", -- an oni at x1.85 (BodyOf oni)
	BossAdds = { "kappa", "kappa", "tengu", "tengu" },
}
