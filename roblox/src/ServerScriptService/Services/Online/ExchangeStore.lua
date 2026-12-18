-- Pantheon Online: the Agora Exchange's storage (roblox/ONLINE.md "The Agora Exchange"). One interface, two backends:
--
--   "Live"    DataStore "AgoraExchange_v1" holds the authoritative listing records (the escrow: `l_<listingId>`) and
--             the price history (`h_<historyKey>`); MemoryStoreService sorted maps "AgoraIdx_v1_<category>" are the
--             browse index (key = listing id, sort key = the buyout price, expiring with the listing);
--             MessagingService topic "PantheonExchange_v1" tells other servers about sales.
--   "Memory"  plain tables with the same behaviour (values deep-copied in and out, index entries expire), used in
--             Studio unless Config.Online.PersistInStudio, and whenever the live services can't even be opened at
--             start. Calls never switch backend midway: a live call that keeps failing returns ok = false and the
--             caller keeps the player's side of the deal pending (see ExchangeService) instead of guessing.
--
-- Every live call is retried with exponential backoff (0.5, 1, 2, 4 s) on errors and throttling.
--
-- API:
--   ExchangeStore.Kind                                  "Live" | "Memory"
--   ExchangeStore.Update(key, fn(old) -> new?) -> (ok, written?, old?)   UpdateAsync semantics: fn may run more
--                                                       than once (no yields in it); nil = no write
--   ExchangeStore.Read(key) -> (ok, value?)             a fresh read (UpdateAsync that writes nothing)
--   ExchangeStore.Get(key) -> (ok, value?)              GetAsync (may be up to 4 s stale live)
--   ExchangeStore.Remove(key) -> ok
--   ExchangeStore.IndexSet(category, id, summary, price, ttlSeconds) -> ok
--   ExchangeStore.IndexRemove(category, id) -> ok
--   ExchangeStore.IndexAll(category, maxEntries) -> (ok, { summary })    cheapest first
--   ExchangeStore.Publish(message), ExchangeStore.Subscribe(fn(message))
--   ExchangeStore.MemoryRecords() -> { [key] = value }  the memory backend's records (debug commands only)

local DataStoreService = game:GetService("DataStoreService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local MessagingService = game:GetService("MessagingService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local DataStores = require(script.Parent.Parent.DataStores)

local settings = (Config :: any).Online or {}

local ExchangeStore = {}

local STORE_NAME = "AgoraExchange_v1"
-- Studio gets "_Studio" names (DataStores.Name), so a Studio Exchange never sees live listings
local INDEX_PREFIX = DataStores.Name("AgoraIdx_v1") .. "_"
local TOPIC = DataStores.Name("PantheonExchange_v1")
local BACKOFF = { 0.5, 1, 2, 4 }
local PAGE = 200 -- GetRangeAsync's maximum

local live = not RunService:IsStudio() or settings.PersistInStudio == true
local store: DataStore? = nil
local maps: { [string]: MemorySortedMap } = {}
local subscribers: { (any) -> () } = {}

if live then
	local ok, result = pcall(DataStoreService.GetDataStore, DataStoreService, DataStores.Name(STORE_NAME))
	if ok then
		store = result
	else
		warn(`[ExchangeStore] DataStore unavailable ({result}); the Exchange runs in memory on this server only.`)
		live = false
	end
end
ExchangeStore.Kind = if live then "Live" else "Memory"

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, value in v do
		out[k] = deepCopy(value)
	end
	return out
end

local function retry<T...>(label: string, fn: () -> T...): (boolean, T...)
	for attempt = 1, #BACKOFF + 1 do
		local result = table.pack(pcall(fn))
		if result[1] then
			return true, table.unpack(result, 2, result.n)
		end
		if attempt > #BACKOFF then
			warn(`[ExchangeStore] {label} failed: {result[2]}`)
		else
			task.wait(BACKOFF[attempt])
		end
	end
	return false
end

local function map(category: string): MemorySortedMap?
	local m = maps[category]
	if not m then
		local ok, result = pcall(MemoryStoreService.GetSortedMap, MemoryStoreService, INDEX_PREFIX .. category)
		if not ok then
			warn(`[ExchangeStore] MemoryStore map {category} unavailable: {result}`)
			return nil
		end
		m = result
		maps[category] = m
	end
	return m
end

----------------------------------------------------------------------------------------------------
-- Memory backend state
----------------------------------------------------------------------------------------------------

local records: { [string]: any } = {}
local index: { [string]: { [string]: { Value: any, Price: number, Expires: number } } } = {}

function ExchangeStore.MemoryRecords(): { [string]: any }
	return records
end

----------------------------------------------------------------------------------------------------
-- Records (DataStore)
----------------------------------------------------------------------------------------------------

function ExchangeStore.Update(key: string, fn: (any) -> any): (boolean, any, any)
	if not live then
		local old = deepCopy(records[key])
		local new = fn(deepCopy(old))
		if new ~= nil then
			records[key] = deepCopy(new)
		end
		return true, new, old
	end
	local written, seen = nil, nil
	local ok = retry("UpdateAsync " .. key, function()
		written, seen = nil, nil
		;(store :: DataStore):UpdateAsync(key, function(old)
			seen = old
			local new = fn(deepCopy(old))
			written = new
			return new
		end)
	end)
	return ok, written, seen
end

function ExchangeStore.Read(key: string): (boolean, any)
	if not live then
		return true, deepCopy(records[key])
	end
	local seen = nil
	local ok = retry("UpdateAsync(read) " .. key, function()
		seen = nil
		;(store :: DataStore):UpdateAsync(key, function(old)
			seen = old
			return nil
		end)
	end)
	return ok, seen
end

function ExchangeStore.Get(key: string): (boolean, any)
	if not live then
		return true, deepCopy(records[key])
	end
	return retry("GetAsync " .. key, function()
		return (store :: DataStore):GetAsync(key)
	end)
end

function ExchangeStore.Remove(key: string): boolean
	if not live then
		records[key] = nil
		return true
	end
	return (retry("RemoveAsync " .. key, function()
		local s = store :: DataStore
		s:RemoveAsync(key)
	end))
end

----------------------------------------------------------------------------------------------------
-- Browse index (MemoryStore sorted maps)
----------------------------------------------------------------------------------------------------

function ExchangeStore.IndexSet(category: string, id: string, summary: any, price: number, ttl: number): boolean
	ttl = math.clamp(math.floor(ttl), 1, 3_888_000) -- MemoryStore: at most 45 days
	if not live then
		local list = index[category]
		if not list then
			list = {}
			index[category] = list
		end
		list[id] = { Value = deepCopy(summary), Price = price, Expires = os.time() + ttl }
		return true
	end
	local m = map(category)
	if not m then
		return false
	end
	return (retry("SortedMap SetAsync " .. id, function()
		local sm = m :: MemorySortedMap
		sm:SetAsync(id, summary, ttl, price)
	end))
end

function ExchangeStore.IndexRemove(category: string, id: string): boolean
	if not live then
		local list = index[category]
		if list then
			list[id] = nil
		end
		return true
	end
	local m = map(category)
	if not m then
		return false
	end
	return (retry("SortedMap RemoveAsync " .. id, function()
		local sm = m :: MemorySortedMap
		sm:RemoveAsync(id)
	end))
end

-- Every live entry of a category, cheapest first (at most maxEntries: the cheapest ones).
function ExchangeStore.IndexAll(category: string, maxEntries: number): (boolean, { any })
	local out = {}
	if not live then
		local now = os.time()
		local list = index[category] or {}
		local sorted = {}
		for id, entry in list do
			if entry.Expires <= now then
				list[id] = nil
			else
				table.insert(sorted, entry)
			end
		end
		table.sort(sorted, function(a, b)
			if a.Price ~= b.Price then
				return a.Price < b.Price
			end
			return tostring(a.Value.Id) < tostring(b.Value.Id)
		end)
		for i = 1, math.min(#sorted, maxEntries) do
			table.insert(out, deepCopy(sorted[i].Value))
		end
		return true, out
	end
	local m = map(category)
	if not m then
		return false, out
	end
	local lower: any = nil
	while #out < maxEntries do
		local ok, page = retry("SortedMap GetRangeAsync " .. category, function()
			return (m :: MemorySortedMap):GetRangeAsync(Enum.SortDirection.Ascending, math.min(PAGE, maxEntries - #out), lower)
		end)
		if not ok then
			return false, out
		end
		for _, entry in page do
			table.insert(out, entry.value)
		end
		if #page < PAGE then
			break
		end
		local last = page[#page]
		lower = { key = last.key, sortKey = last.sortKey }
	end
	return true, out
end

-- Debug: every category's entries removed (memory), or each listed key removed (live).
function ExchangeStore.IndexClear(categories: { string })
	if not live then
		table.clear(index)
		return
	end
	for _, category in categories do
		local ok, entries = ExchangeStore.IndexAll(category, 2000)
		if ok then
			for _, summary in entries do
				if type(summary) == "table" and typeof(summary.Id) == "string" then
					ExchangeStore.IndexRemove(category, summary.Id)
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Cross-server messages
----------------------------------------------------------------------------------------------------

function ExchangeStore.Publish(message: any)
	if not live then
		for _, fn in subscribers do
			task.spawn(fn, deepCopy(message))
		end
		return
	end
	task.spawn(function()
		local ok, err = pcall(MessagingService.PublishAsync, MessagingService, TOPIC, message)
		if not ok then
			warn(`[ExchangeStore] PublishAsync failed: {err}`)
		end
	end)
end

function ExchangeStore.Subscribe(fn: (any) -> ())
	table.insert(subscribers, fn)
	if live and #subscribers == 1 then
		task.spawn(function()
			local ok, err = pcall(MessagingService.SubscribeAsync, MessagingService, TOPIC, function(packet)
				for _, handler in subscribers do
					task.spawn(handler, packet.Data)
				end
			end)
			if not ok then
				warn(`[ExchangeStore] SubscribeAsync failed ({err}); sales on other servers show up when the window opens.`)
			end
		end)
	end
end

return ExchangeStore
