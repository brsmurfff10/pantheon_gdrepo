-- Pantheon Online: the Faction War's weekly score across servers (roblox/ONLINE.md "The Sundered Fields", project 5).
-- One interface, two backends (as ExchangeStore):
--
--   "Live"    DataStore "FactionWar_v1": key "w_<week>" = { Concord = n, Pact = n } (the week's summed score from every
--             server), key "r_<week>" = { Winner, Concord, Pact } once a server has closed that week. Each server
--             adds only its unflushed delta with UpdateAsync (WarService flushes every Factions.War.FlushEvery s).
--   "Memory"  a plain table, used in Studio unless Config.Online.PersistInStudio, and whenever the DataStore can't be
--             opened at start (this server's war only).
--
-- Every live call is retried with exponential backoff (0.5, 1, 2, 4 s).
--
-- API (yields; call from a task):
--   WarStore.Kind                                     "Live" | "Memory"
--   WarStore.AddScore(week, { Concord, Pact }) -> (ok, totals?)   adds the delta and returns the week's new totals
--   WarStore.Totals(week) -> (ok, totals?)            the week's totals ({ Concord = 0, Pact = 0 } when none)
--   WarStore.Close(week, fallback) -> (ok, result?)   the week's result: written once (the first server to close the
--                                                     week decides it from the totals, else `fallback`), read after
--   WarStore.Result(week) -> (ok, result?)            the closed week's result, nil while it is still open

local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local DataStores = require(script.Parent.Parent.DataStores)

local settings = (Config :: any).Online or {}

local WarStore = {}

local STORE_NAME = "FactionWar_v1"
local BACKOFF = { 0.5, 1, 2, 4 }

local live = not RunService:IsStudio() or settings.PersistInStudio == true
local store: DataStore? = nil

if live then
	local ok, result = pcall(DataStoreService.GetDataStore, DataStoreService, DataStores.Name(STORE_NAME)) -- "_Studio" in Studio
	if ok then
		store = result
	else
		warn(`[WarStore] DataStore unavailable ({result}); the Faction War scores this server only.`)
		live = false
	end
end
WarStore.Kind = if live then "Live" else "Memory"

local memory: { [string]: any } = {}

local function retry<T...>(label: string, fn: () -> T...): (boolean, T...)
	for attempt = 1, #BACKOFF + 1 do
		local result = table.pack(pcall(fn))
		if result[1] then
			return true, table.unpack(result, 2, result.n)
		end
		if attempt > #BACKOFF then
			warn(`[WarStore] {label} failed: {result[2]}`)
		else
			task.wait(BACKOFF[attempt])
		end
	end
	return false
end

local function clean(t: any): { Concord: number, Pact: number }
	local out = { Concord = 0, Pact = 0 }
	if type(t) == "table" then
		out.Concord = math.max(math.floor(tonumber(t.Concord) or 0), 0)
		out.Pact = math.max(math.floor(tonumber(t.Pact) or 0), 0)
	end
	return out
end

local function update(key: string, fn: (any) -> any): (boolean, any)
	if not live or not store then
		local new = fn(memory[key])
		if new ~= nil then
			memory[key] = new
		end
		return true, memory[key]
	end
	local ds = store :: DataStore
	-- the value after the call: what fn wrote, else (fn cancelled the write) what was there
	local result = nil
	local ok = retry("update " .. key, function()
		result = nil
		ds:UpdateAsync(key, function(old)
			local new = fn(old)
			result = if new ~= nil then new else old
			return new
		end)
	end)
	return ok, result
end

function WarStore.AddScore(week: number, delta: { [string]: number }): (boolean, any)
	local d = clean(delta)
	local ok, value = update("w_" .. tostring(week), function(old)
		local t = clean(old)
		t.Concord += d.Concord
		t.Pact += d.Pact
		return t
	end)
	return ok, if ok then clean(value) else nil
end

function WarStore.Totals(week: number): (boolean, any)
	local ok, value = update("w_" .. tostring(week), function(_old)
		return nil -- a fresh read: writes nothing
	end)
	return ok, if ok then clean(value) else nil
end

function WarStore.Close(week: number, fallback: { [string]: number }): (boolean, any)
	local totals = clean(fallback)
	local okTotals, stored = WarStore.Totals(week)
	if okTotals and stored and (stored.Concord + stored.Pact) > 0 then
		totals = stored
	end
	local ok, value = update("r_" .. tostring(week), function(old)
		if type(old) == "table" and type(old.Winner) == "string" then
			return nil -- another server closed it first: keep theirs
		end
		local winner = if totals.Concord > totals.Pact then "Concord" elseif totals.Pact > totals.Concord then "Pact" else "None"
		return { Winner = winner, Concord = totals.Concord, Pact = totals.Pact }
	end)
	return ok, if ok and type(value) == "table" then value else nil
end

function WarStore.Result(week: number): (boolean, any)
	local ok, value = update("r_" .. tostring(week), function(_old)
		return nil
	end)
	return ok, if ok and type(value) == "table" and type(value.Winner) == "string" then value else nil
end

return WarStore
