--!strict
-- Pantheon Online seasons (roblox/ONLINE.md "Endgame loops"): a framework. A season has an id, dates, a theme and a
-- seasonal rift ladder (its own OrderedDataStore keys, RiftService); clearing rift tiers in time during a season
-- reaches its milestones, each granting a reward once per hero per season. Pure data, shared.
--
--   Seasons.List = { { Id ("S1": also the key of its ladder and of BattlePass.Season()), Key (= Id), Name, Theme, Starts, Ends (unix UTC), Color, Milestones = { { Tier,
--                    Reward = { Kind = "Cosmetic", Id } | { Kind = "Gold", Amount } | { Kind = "Essence", Amount }
--                    | { Kind = "Title", Text } } } } }
--   Seasons.Current(now?) -> season?        the season running at `now` (os.time()); nil between seasons
--   Seasons.Get(id) -> season?
--   Seasons.Next(now?) -> season?           the next one to start
--   Seasons.TimeLeft(season, now?) -> number seconds
--   Seasons.OverrideId                      Studio / debug: RiftService may force a season (SetSeason)
--
-- Reward cosmetic ids are PLACEHOLDERS from Shared/Online/Cosmetics.lua until seasonal cosmetics exist (swap the ids
-- for dedicated ones; CosmeticService.Grant ignores unknown ids and ones already owned).

local Seasons = {}

-- UTC midnight of a date as a unix time (DateTime: the same on the server and every client, whatever its time zone)
local function utc(year: number, month: number, day: number): number
	return DateTime.fromUniversalTime(year, month, day, 0, 0, 0).UnixTimestamp
end

export type Milestone = { Tier: number, Reward: { [string]: any } }
export type Season = {
	Id: string,
	Key: string,
	Name: string,
	Theme: string,
	Starts: number,
	Ends: number,
	Color: Color3,
	Milestones: { Milestone },
}

Seasons.List = {
	{
		Id = "S1",
		Key = "S1",
		Name = "Season of the Dawn-Ember",
		Theme = "She Who Rises climbs; the rifts burn gold.",
		Starts = utc(2026, 12, 1),
		Ends = utc(2027, 3, 1),
		Color = Color3.fromRGB(255, 168, 72),
		Milestones = {
			{ Tier = 5, Reward = { Kind = "Gold", Amount = 5000 } },
			{ Tier = 10, Reward = { Kind = "Cosmetic", Id = "ember_steps" } }, -- placeholder cosmetic
			{ Tier = 20, Reward = { Kind = "Essence", Amount = 600 } },
			{ Tier = 30, Reward = { Kind = "Cosmetic", Id = "cinder_aura" } }, -- placeholder cosmetic
			{ Tier = 50, Reward = { Kind = "Cosmetic", Id = "phoenix_wings" } }, -- placeholder cosmetic
			{ Tier = 75, Reward = { Kind = "Title", Text = "Emberwalker" } },
			{ Tier = 100, Reward = { Kind = "Cosmetic", Id = "solar_trail" } }, -- placeholder cosmetic
		},
	},
	{
		Id = "S2",
		Key = "S2",
		Name = "Season of the Drowned Star",
		Theme = "The glacier cracks; something fell from the sky beneath it.",
		Starts = utc(2027, 3, 1),
		Ends = utc(2027, 6, 1),
		Color = Color3.fromRGB(120, 220, 255),
		Milestones = {
			{ Tier = 5, Reward = { Kind = "Gold", Amount = 5000 } },
			{ Tier = 10, Reward = { Kind = "Cosmetic", Id = "frost_steps" } }, -- placeholder cosmetic
			{ Tier = 20, Reward = { Kind = "Essence", Amount = 600 } },
			{ Tier = 30, Reward = { Kind = "Cosmetic", Id = "winter_aura" } }, -- placeholder cosmetic
			{ Tier = 50, Reward = { Kind = "Cosmetic", Id = "frost_wings" } }, -- placeholder cosmetic
			{ Tier = 75, Reward = { Kind = "Title", Text = "Starfallen" } },
			{ Tier = 100, Reward = { Kind = "Cosmetic", Id = "frost_trail" } }, -- placeholder cosmetic
		},
	},
} :: { Season }

Seasons.OverrideId = nil :: string?

function Seasons.Get(id: any): Season?
	for _, season in Seasons.List do
		if season.Id == id then
			return season
		end
	end
	return nil
end

function Seasons.Current(now: number?): Season?
	if Seasons.OverrideId then
		return Seasons.Get(Seasons.OverrideId)
	end
	local t = now or os.time()
	for _, season in Seasons.List do
		if t >= season.Starts and t < season.Ends then
			return season
		end
	end
	return nil
end

function Seasons.Next(now: number?): Season?
	local t = now or os.time()
	local best: Season? = nil
	for _, season in Seasons.List do
		if season.Starts > t and (best == nil or season.Starts < best.Starts) then
			best = season
		end
	end
	return best
end

function Seasons.TimeLeft(season: Season, now: number?): number
	return math.max(season.Ends - (now or os.time()), 0)
end

function Seasons.RewardText(reward: { [string]: any }): string
	local kind = reward.Kind
	if kind == "Gold" then
		return `{reward.Amount} gold`
	elseif kind == "Essence" then
		return `{reward.Amount} Essence`
	elseif kind == "Title" then
		return `Title: {reward.Text}`
	elseif kind == "Cosmetic" then
		local ok, Cosmetics = pcall(function()
			return require(script.Parent:FindFirstChild("Cosmetics") :: ModuleScript) :: any
		end)
		local def = ok and Cosmetics and Cosmetics.Get(reward.Id)
		return if def then `Cosmetic: {def.Name}` else `Cosmetic ({reward.Id})`
	end
	return "Reward"
end

return Seasons
