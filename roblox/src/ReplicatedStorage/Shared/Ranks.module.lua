--!strict
-- Competitive rank tiers by rating. Shared so the client can colour badges.

export type Tier = { Id: string, Name: string, MinRating: number, Color: Color3 }

local Ranks = {}

Ranks.Tiers = table.freeze({
	table.freeze({ Id = "Bronze", Name = "Bronze", MinRating = 0, Color = Color3.fromRGB(196, 128, 76) }),
	table.freeze({ Id = "Silver", Name = "Silver", MinRating = 1100, Color = Color3.fromRGB(196, 206, 222) }),
	table.freeze({ Id = "Gold", Name = "Gold", MinRating = 1250, Color = Color3.fromRGB(245, 200, 70) }),
	table.freeze({ Id = "Platinum", Name = "Platinum", MinRating = 1400, Color = Color3.fromRGB(90, 225, 205) }),
	table.freeze({ Id = "Diamond", Name = "Diamond", MinRating = 1600, Color = Color3.fromRGB(115, 175, 255) }),
	table.freeze({ Id = "Master", Name = "Master", MinRating = 1800, Color = Color3.fromRGB(195, 115, 255) }),
	table.freeze({ Id = "Grandmaster", Name = "Grandmaster", MinRating = 2000, Color = Color3.fromRGB(255, 85, 95) }),
}) :: { Tier }

function Ranks.ForRating(rating: number): Tier
	local result = Ranks.Tiers[1]
	for _, tier in Ranks.Tiers do
		if rating >= tier.MinRating then
			result = tier
		end
	end
	return result
end

function Ranks.Get(id: string): Tier?
	for _, tier in Ranks.Tiers do
		if tier.Id == id then
			return tier
		end
	end
	return nil
end

return table.freeze(Ranks)
