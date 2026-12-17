-- The Altar: permanent Trials upgrades bought with Ichor in the lobby (ProgressService keeps the ranks; TrialService
-- applies them at run start). Each upgrade has 5 ranks; Costs[r] is the Ichor price of rank r, PerRank what each
-- rank adds.

local Altar = {}

Altar.Order = table.freeze({ "MaxHealth", "StartingObols", "Reroll", "DeathDefiance", "Damage" })

Altar.Upgrades = table.freeze({
	MaxHealth = table.freeze({
		Id = "MaxHealth",
		Name = "Vigour of the Gods",
		Description = "+10 max health per rank.",
		PerRank = 10,
		Costs = table.freeze({ 20, 40, 70, 110, 160 }),
	}),
	StartingObols = table.freeze({
		Id = "StartingObols",
		Name = "Charon's Favour",
		Description = "Start each run with 25 more obols per rank.",
		PerRank = 25,
		Costs = table.freeze({ 15, 30, 55, 85, 125 }),
	}),
	Reroll = table.freeze({
		Id = "Reroll",
		Name = "Fated Choice",
		Description = "+1 Aspect reroll per run per rank.",
		PerRank = 1,
		Costs = table.freeze({ 30, 60, 100, 150, 220 }),
	}),
	DeathDefiance = table.freeze({
		Id = "DeathDefiance",
		Name = "Death Defiance",
		Description = "Once per run, rise again where you fall. Each rank revives with 10% more health (30% at rank 1); rank 5 gives a second defiance.",
		PerRank = 0.1,
		Costs = table.freeze({ 50, 80, 120, 170, 250 }),
	}),
	Damage = table.freeze({
		Id = "Damage",
		Name = "Wrath of Olympus",
		Description = "+5% damage per rank.",
		PerRank = 0.05,
		Costs = table.freeze({ 25, 50, 85, 130, 190 }),
	}),
})

Altar.MaxRank = 5

-- Ichor price of the next rank of `id` from `rank`, or nil when maxed or unknown.
function Altar.NextCost(id: string, rank: number): number?
	local upgrade = Altar.Upgrades[id]
	if not upgrade or rank >= Altar.MaxRank then
		return nil
	end
	return upgrade.Costs[rank + 1]
end

-- Death Defiance: how many a run starts with, and the health fraction each revives with.
function Altar.DeathDefiance(rank: number): (number, number)
	if rank <= 0 then
		return 0, 0
	end
	local charges = if rank >= Altar.MaxRank then 2 else 1
	return charges, 0.3 + 0.1 * (rank - 1)
end

return Altar
