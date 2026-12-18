--!strict
-- DataStores: the one door to DataStoreService for every service that persists anything (ONLINE.md "Launch
-- readiness"). It keeps Studio away from live data and gives every store the same retry / budget behaviour.
--
-- Store names. In Studio every name gets the suffix "_Studio" ("Online_v1" -> "Online_v1_Studio"), so a playtest with
-- persistence turned on reads and writes its own stores and can never touch a live player's record. Live servers use
-- the plain names (unchanged from before, so existing saves keep loading).
--
-- Modes (DataStores.Mode(persistFlag)), from a service's PersistInStudio-style flag:
--   "Live"    a live server: the real stores (flag ignored).
--   "Studio"  Studio with flag == true: the real DataStoreService, "_Studio" names. Needs Game Settings > Security >
--             "Enable Studio Access to API Services" (the place must be published); without it the Get fails and the
--             service falls back to memory with a warning.
--   "Mock"    Studio with flag == "Mock": an in-memory store with the DataStore API (GetAsync / SetAsync / UpdateAsync /
--             RemoveAsync / IncrementAsync, UpdateAsync semantics incl. the userIds return) that lives as long as the
--             Studio server. Lets the session-lock / save / migration code be tested without API access.
--   "Off"     Studio with the flag false / nil: the service keeps its data in memory only (its own fallback).
--
-- API:
--   DataStores.IsStudio: boolean
--   DataStores.Name(name) -> string                         name .. "_Studio" in Studio
--   DataStores.Mode(persistFlag) -> "Live" | "Studio" | "Mock" | "Off"
--   DataStores.Get(name, scope?, persistFlag?) -> (store?, mode)   store = DataStore or a mock; nil for "Off" or when
--                                                           DataStoreService refuses (then mode = "Off" and it warns)
--   DataStores.GetOrdered(name, scope?, persistFlag?) -> (store?, mode)   OrderedDataStore; "Mock" -> nil (memory)
--   DataStores.ForceGet(name, scope?) -> DataStore?         the real store regardless of flags (persistence that was
--                                                           always on, e.g. RatingService live); still "_Studio" in Studio
--   DataStores.Budget(requestType) -> number                GetRequestBudgetForRequestType (mock: 999)
--   DataStores.WaitForBudget(requestType, timeout, minimum?) -> boolean   waits (polling) until the budget is at
--                                                           least `minimum` (1); false on timeout (callers may go ahead)
--   DataStores.Retry(label, fn, backoff?) -> (ok, ...)      pcall with backoff (default 0.5, 1, 2, 4 s), warns at the end
--   DataStores.Registry() -> { { Name, Mode, Kind } }       every store opened this session (ProfileDump / docs)
--   DataStores.MockFail(name, count)                        the mock store `name` errors on its next `count` calls
--   DataStores.MockPeek(name, key) -> any                   a deep copy of a mock record (debug commands only)
--   DataStores.MockPoke(name, key, value)                   overwrites a mock record (SimulateLock)

local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")

local DataStores = {}
DataStores.IsStudio = RunService:IsStudio()

local SUFFIX = if DataStores.IsStudio then "_Studio" else ""
local DEFAULT_BACKOFF = { 0.5, 1, 2, 4 }

type Mode = "Live" | "Studio" | "Mock" | "Off"
type Entry = { Name: string, Mode: string, Kind: string }

local registry: { [string]: Entry } = {}

local function deepCopy(v: any, depth: number?): any
	if type(v) ~= "table" then
		return v
	end
	local d = (depth or 0) + 1
	if d > 40 then
		error("DataStores mock: value nests too deep")
	end
	local out = {}
	for k, value in v do
		out[deepCopy(k, d)] = deepCopy(value, d)
	end
	return out
end

function DataStores.Name(name: string): string
	return name .. SUFFIX
end

function DataStores.Mode(persistFlag: any): Mode
	if not DataStores.IsStudio then
		return "Live"
	end
	if persistFlag == true then
		return "Studio"
	elseif persistFlag == "Mock" then
		return "Mock"
	end
	return "Off"
end

-- Mock store -------------------------------------------------------------------------------------------------

local mocks: { [string]: any } = {}

local function mockStore(fullName: string): any
	local existing = mocks[fullName]
	if existing then
		return existing
	end
	local records: { [string]: any } = {}
	local failures = 0
	local mock = {}
	mock.Name = fullName
	mock._records = records
	local function step()
		task.wait() -- a real call always yields; so does the mock
		if failures > 0 then
			failures -= 1
			error(`DataStores mock {fullName}: simulated failure`)
		end
	end
	function mock._fail(count: number)
		failures = math.max(math.floor(count), 0)
	end
	function mock.GetAsync(_self: any, key: string): (any, any)
		step()
		return deepCopy(records[key]), nil
	end
	function mock.SetAsync(_self: any, key: string, value: any, _userIds: any?): string
		step()
		records[key] = deepCopy(value)
		return "mock"
	end
	function mock.UpdateAsync(_self: any, key: string, fn: (any, any) -> (any, any?)): (any, any)
		step()
		local result = fn(deepCopy(records[key]), nil)
		if result ~= nil then
			records[key] = deepCopy(result)
		end
		return deepCopy(records[key]), nil
	end
	function mock.RemoveAsync(_self: any, key: string): (any, any)
		step()
		local old = records[key]
		records[key] = nil
		return old, nil
	end
	function mock.IncrementAsync(_self: any, key: string, delta: number?): number
		step()
		local value = (tonumber(records[key]) or 0) + (delta or 1)
		records[key] = value
		return value
	end
	mocks[fullName] = mock
	return mock
end

function DataStores.MockFail(name: string, count: number)
	local mock = mocks[DataStores.Name(name)] or mocks[name]
	if mock then
		mock._fail(count)
	end
end

function DataStores.MockPeek(name: string, key: string): any
	local mock = mocks[DataStores.Name(name)] or mocks[name]
	return if mock then deepCopy(mock._records[key]) else nil
end

function DataStores.MockPoke(name: string, key: string, value: any)
	local mock = mocks[DataStores.Name(name)] or mocks[name]
	if mock then
		mock._records[key] = deepCopy(value)
	end
end

-- Opening stores ---------------------------------------------------------------------------------------------

local function register(fullName: string, mode: string, kind: string)
	registry[fullName .. "|" .. kind] = { Name = fullName, Mode = mode, Kind = kind }
end

local function open(name: string, scope: string?, persistFlag: any, ordered: boolean): (any, Mode)
	local mode = DataStores.Mode(persistFlag)
	local fullName = DataStores.Name(name)
	local kind = if ordered then "Ordered" else "DataStore"
	if mode == "Off" then
		register(fullName, "Off", kind)
		return nil, "Off"
	end
	if mode == "Mock" then
		if ordered then
			register(fullName, "Off", kind) -- no ordered mock: the service keeps its in-memory board
			return nil, "Off"
		end
		register(fullName, "Mock", kind)
		return mockStore(fullName .. (if scope then "/" .. scope else "")), "Mock"
	end
	local ok, result = pcall(function()
		if ordered then
			return DataStoreService:GetOrderedDataStore(fullName, scope)
		end
		return if scope then DataStoreService:GetDataStore(fullName, scope) else DataStoreService:GetDataStore(fullName)
	end)
	if not ok then
		warn(`[DataStores] {fullName} unavailable ({result}); falling back to memory.` .. (if DataStores.IsStudio
			then " In Studio, turn on Game Settings > Security > Enable Studio Access to API Services."
			else ""))
		register(fullName, "Off", kind)
		return nil, "Off"
	end
	register(fullName, mode, kind)
	return result, mode
end

function DataStores.Get(name: string, scope: string?, persistFlag: any?): (any, Mode)
	return open(name, scope, persistFlag, false)
end

function DataStores.GetOrdered(name: string, scope: string?, persistFlag: any?): (any, Mode)
	return open(name, scope, persistFlag, true)
end

-- For callers whose own flag already decided to persist (they pass no flag of ours): Studio still gets "_Studio".
function DataStores.ForceGet(name: string, scope: string?): DataStore?
	local store = open(name, scope, true, false)
	return store
end

function DataStores.ForceGetOrdered(name: string, scope: string?): OrderedDataStore?
	local store = open(name, scope, true, true)
	return store
end

function DataStores.Registry(): { Entry }
	local list = {}
	for _, entry in registry do
		table.insert(list, entry)
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	return list
end

-- Budget and retries -----------------------------------------------------------------------------------------

function DataStores.Budget(requestType: Enum.DataStoreRequestType): number
	local ok, value = pcall(DataStoreService.GetRequestBudgetForRequestType, DataStoreService, requestType)
	return if ok and type(value) == "number" then value else 0
end

function DataStores.WaitForBudget(requestType: Enum.DataStoreRequestType, timeout: number, minimum: number?): boolean
	local need = minimum or 1
	local deadline = os.clock() + timeout
	while DataStores.Budget(requestType) < need do
		if os.clock() >= deadline then
			return false
		end
		task.wait(0.5)
	end
	return true
end

function DataStores.Retry<T...>(label: string, fn: () -> T..., backoff: { number }?): (boolean, T...)
	local waits = backoff or DEFAULT_BACKOFF
	for attempt = 1, #waits + 1 do
		local result = table.pack(pcall(fn))
		if result[1] then
			return true, table.unpack(result, 2, result.n)
		end
		if attempt > #waits then
			warn(`[DataStores] {label} failed after {attempt} tries: {result[2]}`)
		else
			task.wait(waits[attempt])
		end
	end
	return false
end

return DataStores
