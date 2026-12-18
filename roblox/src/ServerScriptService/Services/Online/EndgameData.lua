--!strict
-- Pantheon Online endgame data (roblox/ONLINE.md "Endgame loops"): the hero's Endgame table (ProfileService keeps
-- Hero.Endgame opaque and saves it) read and sanitized for RiftService, ParagonService and WeeklyChallengeService.
-- Every key is a string (data stores can't hold sparse arrays):
--
--   Hero.Endgame = {
--     Rift    = { Max = highest tier unlocked (1..), Best = best tier cleared in time (0 = none), BestTime = seconds,
--                 Clears = n, Class = the class Best was set with },
--     Paragon = { Level = n, Xp = n (towards the next), Points = { [boardId] = n } },
--     Weekly  = { Week = the last week whose first-kill chest was claimed (-1 = never) },
--     Seasons = { ["S1"] = { Best = tier, BestTime = s, Claimed = { ["10"] = true } } },
--     Titles  = { [title] = true },   season title rewards (shown in the Ascension panel; a framework)
--     Raid    = { Shards = Umbral Shards (the raid currency), Clears = n, Kills = { [bossKey] = n },
--                 Lockout = { [bossKey] = the week index its loot was last taken (RaidService) } },
--   }
--
-- API: EndgameData.Hero(player) -> hero?   EndgameData.Get(player) -> endgame table? (created / sanitized in place)
--      EndgameData.Rift(player), Paragon(player), Weekly(player), Season(player, key), Raid(player) -> sub-table?
--      EndgameData.Dirty(player, soon?)   ProfileService.MarkDirty (SaveSoon when soon)

local OnlineNet = require(script.Parent.OnlineNet)
local Rifts = require(game:GetService("ReplicatedStorage").Shared.Online.Rifts)

local getProfile = OnlineNet.Lazy("Online/ProfileService")

local EndgameData = {}

local function num(v: any, default: number, min: number, max: number): number
	if typeof(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return default
	end
	return math.clamp(math.floor(v), min, max)
end

function EndgameData.Hero(player: Player): any?
	local profile = getProfile()
	if not profile or type(profile.IsLoaded) ~= "function" then
		return nil
	end
	local okLoaded, loaded = pcall(profile.IsLoaded, player)
	if not (okLoaded and loaded) then
		return nil
	end
	local ok, hero = pcall(profile.Active, player)
	return if ok and type(hero) == "table" then hero else nil
end

function EndgameData.Get(player: Player): { [string]: any }?
	local hero = EndgameData.Hero(player)
	if not hero then
		return nil
	end
	if type(hero.Endgame) ~= "table" then
		hero.Endgame = {}
	end
	return hero.Endgame
end

function EndgameData.Rift(player: Player): { [string]: any }?
	local e = EndgameData.Get(player)
	if not e then
		return nil
	end
	local r = if type(e.Rift) == "table" then e.Rift else {}
	r.Max = num(r.Max, 1, 1, Rifts.MaxTier)
	r.Best = num(r.Best, 0, 0, Rifts.MaxTier)
	r.BestTime = num(r.BestTime, 0, 0, 1e6)
	r.Clears = num(r.Clears, 0, 0, 1e9)
	r.Class = if type(r.Class) == "string" and #r.Class <= 40 then r.Class else nil
	e.Rift = r
	return r
end

function EndgameData.Paragon(player: Player): { [string]: any }?
	local e = EndgameData.Get(player)
	if not e then
		return nil
	end
	local p = if type(e.Paragon) == "table" then e.Paragon else {}
	p.Level = num(p.Level, 0, 0, 1e6)
	p.Xp = num(p.Xp, 0, 0, 1e15)
	local points = {}
	if type(p.Points) == "table" then
		for id, n in p.Points do
			if type(id) == "string" and #id <= 32 then
				points[id] = num(n, 0, 0, 1e6)
			end
		end
	end
	p.Points = points
	e.Paragon = p
	return p
end

function EndgameData.Weekly(player: Player): { [string]: any }?
	local e = EndgameData.Get(player)
	if not e then
		return nil
	end
	local w = if type(e.Weekly) == "table" then e.Weekly else {}
	w.Week = num(w.Week, -1, -1, 1e7)
	e.Weekly = w
	return w
end

function EndgameData.Season(player: Player, key: string): { [string]: any }?
	local e = EndgameData.Get(player)
	if not e then
		return nil
	end
	if type(e.Seasons) ~= "table" then
		e.Seasons = {}
	end
	local s = if type(e.Seasons[key]) == "table" then e.Seasons[key] else {}
	s.Best = num(s.Best, 0, 0, Rifts.MaxTier)
	s.BestTime = num(s.BestTime, 0, 0, 1e6)
	local claimed = {}
	if type(s.Claimed) == "table" then
		for k, on in s.Claimed do
			if type(k) == "string" and on == true then
				claimed[k] = true
			end
		end
	end
	s.Claimed = claimed
	e.Seasons[key] = s
	return s
end

function EndgameData.Raid(player: Player): { [string]: any }?
	local e = EndgameData.Get(player)
	if not e then
		return nil
	end
	local r = if type(e.Raid) == "table" then e.Raid else {}
	r.Shards = num(r.Shards, 0, 0, 1e7)
	r.Clears = num(r.Clears, 0, 0, 1e9)
	local kills, lockout = {}, {}
	if type(r.Kills) == "table" then
		for k, n in r.Kills do
			if type(k) == "string" and #k <= 40 then
				kills[k] = num(n, 0, 0, 1e9)
			end
		end
	end
	if type(r.Lockout) == "table" then
		for k, week in r.Lockout do
			if type(k) == "string" and #k <= 40 then
				lockout[k] = num(week, -1, -1, 1e7)
			end
		end
	end
	r.Kills, r.Lockout = kills, lockout
	e.Raid = r
	return r
end

function EndgameData.Titles(player: Player): { [string]: boolean }?
	local e = EndgameData.Get(player)
	if not e then
		return nil
	end
	if type(e.Titles) ~= "table" then
		e.Titles = {}
	end
	return e.Titles
end

function EndgameData.Dirty(player: Player, soon: boolean?)
	local profile = getProfile()
	if not profile then
		return
	end
	pcall(profile.MarkDirty, player)
	if soon then
		pcall(profile.SaveSoon, player)
	end
end

return EndgameData
