-- Pantheon Online elite affixes (roblox/ONLINE.md "Elite affixes"): the Diablo-style modifiers an Online elite
-- (world camp, world event or dungeon run mob with the Elite attribute) carries. Read by Services/Online/EliteService
-- (rolls and runs them), Controllers/Online/EliteFx (auras, hazard visuals, affix plates) and MobPlates (prefix).
--
-- Every Online elite is spawned by MobService with a *base* (Shared/Trials/Mobs.Affixes: Champion, Molten, Vampiric,
-- Hasted, Shielded): the base gives the x1.6 size / x3.5 health / x1.25 damage and, for four of them, a Trials
-- mechanic MobService already runs. EliteService then rolls the elite's affix list here: the base's own affix first
-- (Molten -> Molten, Vampiric -> Vampiric, Hasted -> Fast, Shielded -> Shielding; Champion has none), then extras
-- from the EliteService-run pool until it has Count(level) affixes. MobService runs the base-mapped ones; EliteService
-- runs every other one on its shared scheduler. Each affix past the first adds HealthPerExtra health and better loot.
--
-- Model attributes (EliteService): EliteAffixes = "Vampiric,Frozen" (display order), EliteAffixCount (LootService
-- reads it), EliteBubbleUntil (server time a Shielding bubble ends), EliteHome (Vector3, where it was decorated).
--
-- Fields: Name, Color, Glyph (Gotham-safe), Desc, BaseOf (the Mobs.Affixes base that implements it in MobService),
-- BaseOnly (never rolled as an extra: only MobService implements it), Cooldown (s, jittered +-20%), and the
-- per-affix numbers below (DamageScale x the mob's Basic attack damage x its damage multiplier).

local EliteAffixes = {}

export type Affix = { [string]: any }

EliteAffixes.Defs = table.freeze({
	Molten = table.freeze({
		Name = "Molten", Glyph = "▲", Color = Color3.fromRGB(255, 120, 30), BaseOf = "Molten", BaseOnly = true,
		Desc = "Leaves burning ground and erupts when it dies.",
	}),
	Vampiric = table.freeze({
		Name = "Vampiric", Glyph = "♥", Color = Color3.fromRGB(220, 30, 60), BaseOf = "Vampiric", BaseOnly = true,
		Desc = "Heals from the damage it deals.",
	}),
	Fast = table.freeze({
		Name = "Fast", Glyph = "►", Color = Color3.fromRGB(120, 255, 170), BaseOf = "Hasted", BaseOnly = true,
		Desc = "Moves and attacks faster, and hastens its pack.",
	}),
	Shielding = table.freeze({
		Name = "Shielding", Glyph = "✚", Color = Color3.fromRGB(150, 210, 255), BaseOf = "Shielded",
		Desc = "Periodically becomes invulnerable inside a bubble.",
		Cooldown = 11, Duration = 2.6,
	}),
	Frozen = table.freeze({
		Name = "Frozen", Glyph = "◆", Color = Color3.fromRGB(140, 225, 255),
		Desc = "Drops ice orbs that freeze everything near them.",
		Cooldown = 7, Delay = 1.8, Radius = 5, Count = 2, CountHigh = 3, Spread = 9, DamageScale = 1.0, Freeze = 1.1,
	}),
	Teleporter = table.freeze({
		Name = "Teleporter", Glyph = "♦", Color = Color3.fromRGB(190, 120, 255),
		Desc = "Blinks to its prey.",
		Cooldown = 6, MinRange = 12, MaxRange = 38, Offset = 4,
	}),
	Arcane = table.freeze({
		Name = "Arcane", Glyph = "★", Color = Color3.fromRGB(235, 90, 255),
		Desc = "Summons a sentry that sweeps a rotating beam.",
		Cooldown = 13, Warn = 1.3, Duration = 8, Length = 20, Width = 2.2, Speed = 45, DamageScale = 0.45, HitEvery = 0.5,
	}),
	Waller = table.freeze({
		Name = "Waller", Glyph = "■", Color = Color3.fromRGB(196, 170, 120),
		Desc = "Raises stone walls to trap its prey.",
		Cooldown = 10, Warn = 0.9, Duration = 5, Length = 18, Height = 7, Thickness = 2, Behind = 7,
	}),
	Plagued = table.freeze({
		Name = "Plagued", Glyph = "●", Color = Color3.fromRGB(130, 230, 70),
		Desc = "Spills pools of poison under its prey.",
		Cooldown = 6.5, Warn = 1.0, Radius = 5.5, Duration = 7, Tick = 0.5, DamageScale = 0.22,
	}),
	Mortar = table.freeze({
		Name = "Mortar", Glyph = "▼", Color = Color3.fromRGB(255, 190, 80),
		Desc = "Lobs explosive shells at anyone who keeps their distance.",
		Cooldown = 5, MinRange = 9, Delay = 1.5, Radius = 4.5, Count = 2, CountHigh = 3, Spread = 6, Stagger = 0.25,
		DamageScale = 0.9,
	}),
	-- 2026-12-18 (ONLINE.md "Deeper combat"): four more affixes with a mechanic to play around.
	-- Two waves of frost round itself: the inner circle first, the outer ring Gap seconds later. Step out of both, or
	-- step back in once the first has burst. Each wave hurts and Slows for Slow seconds.
	Frostnova = table.freeze({
		Name = "Frostnova", Glyph = "✱", Color = Color3.fromRGB(170, 235, 255),
		Desc = "Bursts in two rings of frost: step out, or step back in after the first.",
		Cooldown = 9, Warn = 1.3, Inner = 7, Outer = 15, Gap = 0.75, DamageScale = 0.9, Slow = 2,
	}),
	-- Chained to a pack-mate by a crackling tether: damage to either is split between the two (kill them together), and
	-- the tether burns whoever stands in it. Passive: no cooldown.
	Linked = table.freeze({
		Name = "Linked", Glyph = "∞", Color = Color3.fromRGB(255, 120, 200), Passive = true,
		Desc = "Chained to a pack-mate: damage is shared between them, and the chain burns.",
		Range = 40, Share = 0.5, Width = 2, DamageScale = 0.3, HitEvery = 0.6,
	}),
	-- Raises a mirrored shell (Warn seconds of shimmer first, then Duration): while it holds, Reflect of every hit comes
	-- back at the attacker (at most MaxPct of their health a hit). Stop hitting it, or kill it fast.
	Reflecting = table.freeze({
		Name = "Reflecting", Glyph = "◈", Color = Color3.fromRGB(230, 230, 255),
		Desc = "Raises a mirrored shell that turns damage back on its attackers.",
		Cooldown = 10, Warn = 1.0, Duration = 2.5, Reflect = 0.35, MaxPct = 0.06,
	}),
	-- Arcane orbs wheel round it (Count, Radius studs out) for Duration after a Warn ring: they hurt whoever they touch.
	-- Fight it from inside the ring, or from range.
	Orbiter = table.freeze({
		Name = "Orbiter", Glyph = "✺", Color = Color3.fromRGB(150, 110, 255),
		Desc = "Wheels arcane orbs around itself: get inside the ring or stay out of it.",
		Cooldown = 13, Warn = 1.0, Duration = 7, Count = 3, CountHigh = 4, Radius = 9, Speed = 80, OrbRadius = 2,
		DamageScale = 0.45, HitEvery = 0.6,
	}),
})

-- Display / roll order (extras are drawn from the non-BaseOnly ones).
EliteAffixes.Order = table.freeze({
	"Molten", "Vampiric", "Fast", "Shielding", "Frozen", "Teleporter", "Arcane", "Waller", "Plagued", "Mortar",
	"Frostnova", "Linked", "Reflecting", "Orbiter",
})

-- MobService bases an Online elite spawns with (Shared/Trials/Mobs.Affixes keys), rolled evenly.
EliteAffixes.Bases = table.freeze({ "Champion", "Molten", "Vampiric", "Hasted", "Shielded" })

EliteAffixes.HealthPerExtra = 0.2 -- +20% max health per affix past the first
EliteAffixes.MagicFindPerExtra = 0.25 -- LootService: + magic find per affix past the first
EliteAffixes.Pity = 2 -- a camp that spawned Pity / chance mobs without an elite makes the next one an elite
EliteAffixes.HighLevel = 40 -- from this mob level Frozen / Mortar fire CountHigh orbs / shells

-- Affix count for an elite of mob level `level`, from a 0..1 roll.
function EliteAffixes.CountFor(level: number, roll: number): number
	if level < 12 then
		return 1
	elseif level < 30 then
		return if roll < 0.6 then 1 else 2
	elseif level < 50 then
		return if roll < 0.7 then 2 else 3
	end
	return if roll < 0.5 then 2 else 3
end

-- Zone-tier floor on a camp's elite chance (the camp's own EliteChance wins when higher). None below level 6.
function EliteAffixes.ChanceFloor(level: number): number
	if level < 6 then
		return 0
	end
	return math.min(0.02 + (level - 6) * 0.0012, 0.08)
end

-- The affix a MobService base stands for (nil for Champion / unknown).
function EliteAffixes.ForBase(base: string?): string?
	if type(base) ~= "string" then
		return nil
	end
	for _, id in EliteAffixes.Order do
		if EliteAffixes.Defs[id].BaseOf == base then
			return id
		end
	end
	return nil
end

function EliteAffixes.Get(id: string?): Affix?
	return if type(id) == "string" then EliteAffixes.Defs[id] else nil
end

-- "Vampiric,Frozen" -> { "Vampiric", "Frozen" } (unknown ids dropped).
function EliteAffixes.Parse(text: any): { string }
	local list = {}
	if type(text) ~= "string" then
		return list
	end
	for id in string.gmatch(text, "[^,%s]+") do
		if EliteAffixes.Defs[id] then
			table.insert(list, id)
		end
	end
	return list
end

-- Name prefix: "Vampiric Frozen" (nameplates: "Vampiric Frozen Scarab").
function EliteAffixes.Prefix(list: { string }): string
	local names = {}
	for _, id in list do
		local def = EliteAffixes.Defs[id]
		if def then
			table.insert(names, def.Name)
		end
	end
	return table.concat(names, " ")
end

-- Rich-text affix line: coloured glyph + upper-case name per affix ("◆ FROZEN   ▼ MORTAR").
function EliteAffixes.RichLine(list: { string }): string
	local parts = {}
	for _, id in list do
		local def = EliteAffixes.Defs[id]
		if def then
			table.insert(parts, `<font color="#{def.Color:ToHex()}">{def.Glyph} {string.upper(def.Name)}</font>`)
		end
	end
	return table.concat(parts, "   ")
end

return table.freeze(EliteAffixes)
