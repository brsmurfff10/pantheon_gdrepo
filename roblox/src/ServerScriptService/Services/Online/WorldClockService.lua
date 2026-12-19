-- Pantheon Online world clock and weather (ONLINE.md "Wave 3: the Living World", stream B). The server only
-- publishes a few ReplicatedStorage attributes; every client computes the time of day and plays the weather from
-- them (Controllers/Online/WorldLighting, Weather, AmbientLife), so all players share one sky.
--
-- Clock (seconds are Workspace:GetServerTimeNow() time):
--   WorldClockStart   number  server time when the current cycle began (cycle position = (now - start) % length)
--   WorldClockLength  number  cycle length (default 1440 s = 24 real minutes)
--   WorldClockDay / WorldClockDusk / WorldClockNight / WorldClockDawn   phase lengths in that order (default 840 /
--                     180 / 300 / 120 s), summing to WorldClockLength. Config.Online.DayCycle = { Day, Dusk, Night,
--                     Dawn } overrides them, when present.
--   WorldClockSeed    number  the weather seed (changes per server)
-- Weather, per zone id of Shared/Online/Zones/Index:
--   Weather_<zoneId>       string  the current state (below)
--   WeatherSince_<zoneId>  number  server time it began
--   WeatherUntil_<zoneId>  number  server time it ends (the next state is picked then)
-- States: Outskirts Clear | Heat | Sandstorm; Yomi Clear | Mist | Rain; Asphodel Motes | Ash | SoulTide; Labyrinth
-- Brine | SeaFog | Squall; Gehenna Smolder | Ashfall | Brimstone; Pandemonium Gloom | Eclipse | SoulStorm; Frostveil
-- Crisp | Snowfall | Blizzard; Sundered Calm | Riftstorm. Each spell
-- lasts a random time from its range; picks come from Random(seed, zone, spell number), so a restart reshuffles.
-- A zone's spell never repeats its last state twice running for the rare ones (Sandstorm, Rain, SoulTide).
--
-- API:
--   WorldClockService.Start()
--   WorldClockService.Phase() -> (phaseName, secondsIntoPhase)
--   WorldClockService.Weather(zoneId) -> string?
-- Debug (TrainingService.RegisterDebugCommand):
--   WorldTime(phase | fraction)   jumps the clock: "Day" | "Dusk" | "Night" | "Dawn" (a few seconds before its
--                                 middle) or a cycle fraction 0..1
--   WorldTimeScale(lengthSeconds) a shorter / longer cycle (phases scale with it); nil restores the default
--   WorldWeather(zoneId, state, seconds?)   forces a state for `seconds` (default 180)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WorldClockService = {}

local DEFAULT_PHASES = { Day = 840, Dusk = 180, Night = 300, Dawn = 120 }
local PHASE_ORDER = { "Day", "Dusk", "Night", "Dawn" }
local TICK = 2

-- state -> { weight, minSeconds, maxSeconds, rare? }
local WEATHER: { [string]: { [string]: { number } } } = {
	Outskirts = {
		Clear = { 5, 240, 480 },
		Heat = { 3, 180, 360 },
		Sandstorm = { 1.2, 120, 220, 1 },
	},
	Yomi = {
		Clear = { 3, 240, 420 },
		Mist = { 4, 240, 480 },
		Rain = { 2.2, 180, 320, 1 },
	},
	Asphodel = {
		Motes = { 5, 240, 480 },
		Ash = { 3, 180, 360 },
		SoulTide = { 1, 90, 180, 1 },
	},
	-- the wave 5 worlds (Zones stream)
	Labyrinth = {
		Brine = { 5, 240, 480 },
		SeaFog = { 3, 200, 400 },
		Squall = { 1.2, 120, 220, 1 },
	},
	Gehenna = {
		Smolder = { 5, 240, 480 },
		Ashfall = { 3, 180, 360 },
		Brimstone = { 1, 90, 180, 1 },
	},
	Pandemonium = {
		Gloom = { 5, 240, 480 },
		Eclipse = { 2.4, 180, 320 },
		SoulStorm = { 1, 90, 180, 1 },
	},
	-- polish step 2: snow over the Drowned Glacier, rift storms over the warzone
	Frostveil = {
		Crisp = { 4, 240, 420 },
		Snowfall = { 4, 240, 480 },
		Blizzard = { 1.2, 120, 220, 1 },
	},
	Sundered = {
		Calm = { 5, 240, 480 },
		Riftstorm = { 1.2, 120, 220, 1 },
	},
}
local DEFAULT_STATE = { Outskirts = "Clear", Yomi = "Clear", Asphodel = "Motes", Labyrinth = "Brine", Gehenna = "Smolder", Pandemonium = "Gloom", Frostveil = "Crisp", Sundered = "Calm" }

local phases = table.clone(DEFAULT_PHASES)
local cycleLength = 0
local seed = 0
local spells: { [string]: number } = {}
local started = false

local function now(): number
	return workspace:GetServerTimeNow()
end

local function warnOnce(key: string, message: string)
	local seen = WorldClockService :: any
	seen._warned = seen._warned or {}
	if not seen._warned[key] then
		seen._warned[key] = true
		warn("[WorldClockService] " .. message)
	end
end

local function lazyChild(root: Instance, ...: string): Instance?
	local node: Instance? = root
	for _, name in { ... } do
		node = node and node:FindFirstChild(name)
	end
	return node
end

local function tryRequire(module: Instance?): any
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		return result
	end
	warnOnce(module:GetFullName(), `{module.Name} failed to load: {result}`)
	return nil
end

local function zoneIds(): { string }
	local index = tryRequire(lazyChild(ReplicatedStorage, "Shared", "Online", "Zones", "Index"))
	local out = {}
	for _, id in (if index and type(index.Zones) == "table" then index.Zones else { "Outskirts", "Yomi", "Asphodel" }) do
		table.insert(out, id)
	end
	return out
end

local function publishPhases()
	cycleLength = 0
	for _, name in PHASE_ORDER do
		cycleLength += phases[name]
		ReplicatedStorage:SetAttribute("WorldClock" .. name, phases[name])
	end
	ReplicatedStorage:SetAttribute("WorldClockLength", cycleLength)
end

local function loadPhases()
	local config = tryRequire(lazyChild(ReplicatedStorage, "Shared", "Config"))
	local custom = config and type(config.Online) == "table" and config.Online.DayCycle
	for _, name in PHASE_ORDER do
		local value = type(custom) == "table" and tonumber(custom[name])
		phases[name] = if value and value > 0 then value else DEFAULT_PHASES[name]
	end
	publishPhases()
end

-- Cycle position (seconds) -> phase name, seconds into it.
function WorldClockService.Phase(): (string, number)
	local start = tonumber(ReplicatedStorage:GetAttribute("WorldClockStart")) or now()
	local t = (now() - start) % math.max(cycleLength, 1)
	for _, name in PHASE_ORDER do
		if t < phases[name] then
			return name, t
		end
		t -= phases[name]
	end
	return "Day", 0
end

function WorldClockService.Weather(zoneId: string): string?
	local value = ReplicatedStorage:GetAttribute("Weather_" .. zoneId)
	return if type(value) == "string" then value else nil
end

local function setWeather(zoneId: string, state: string, seconds: number)
	local t = now()
	ReplicatedStorage:SetAttribute("Weather_" .. zoneId, state)
	ReplicatedStorage:SetAttribute("WeatherSince_" .. zoneId, t)
	ReplicatedStorage:SetAttribute("WeatherUntil_" .. zoneId, t + seconds)
end

local function pickWeather(zoneId: string)
	local states = WEATHER[zoneId]
	if not states then
		if ReplicatedStorage:GetAttribute("Weather_" .. zoneId) == nil then
			setWeather(zoneId, "Clear", 3600)
		end
		return
	end
	spells[zoneId] = (spells[zoneId] or 0) + 1
	local zoneSalt = 0
	for i = 1, #zoneId do
		zoneSalt = (zoneSalt * 31 + string.byte(zoneId, i)) % 100003
	end
	local rng = Random.new(seed + zoneSalt * 7919 + spells[zoneId] * 104729)
	local last = ReplicatedStorage:GetAttribute("Weather_" .. zoneId)
	local names, total = {}, 0
	for name, entry in states do
		-- the rare states never run twice in a row
		if not (entry[4] and name == last) then
			table.insert(names, name)
			total += entry[1]
		end
	end
	table.sort(names) -- pairs order is not stable: sort so a seed always gives the same pick
	local roll = rng:NextNumber(0, total)
	local chosen = names[#names]
	for _, name in names do
		roll -= states[name][1]
		if roll <= 0 then
			chosen = name
			break
		end
	end
	-- the first spell of a fresh server is always the zone's calm state
	if spells[zoneId] == 1 then
		chosen = DEFAULT_STATE[zoneId] or chosen
	end
	local entry = states[chosen]
	setWeather(zoneId, chosen, rng:NextNumber(entry[2], entry[3]))
end

local function tick()
	local t = now()
	for _, zoneId in zoneIds() do
		local untilTime = tonumber(ReplicatedStorage:GetAttribute("WeatherUntil_" .. zoneId))
		if not untilTime or t >= untilTime then
			pickWeather(zoneId)
		end
	end
end

local function registerDebugCommands()
	local training = tryRequire(lazyChild(script.Parent.Parent, "TrainingService"))
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local register = training.RegisterDebugCommand
	register("WorldTime", function(at: any)
		local offset: number? = nil
		if type(at) == "string" and phases[at] then
			offset = 0
			for _, name in PHASE_ORDER do
				if name == at then
					offset += phases[name] * 0.45
					break
				end
				offset += phases[name]
			end
		elseif tonumber(at) then
			offset = ((tonumber(at) :: number) % 1) * cycleLength
		end
		if not offset then
			return "WorldTime(Day | Dusk | Night | Dawn | 0..1)"
		end
		ReplicatedStorage:SetAttribute("WorldClockStart", now() - offset)
		return { Phase = (WorldClockService.Phase()) }
	end)
	register("WorldTimeScale", function(length: number?)
		local start = tonumber(ReplicatedStorage:GetAttribute("WorldClockStart")) or now()
		local fraction = ((now() - start) % math.max(cycleLength, 1)) / math.max(cycleLength, 1)
		if tonumber(length) and (tonumber(length) :: number) > 10 then
			local scale = (tonumber(length) :: number) / (DEFAULT_PHASES.Day + DEFAULT_PHASES.Dusk + DEFAULT_PHASES.Night + DEFAULT_PHASES.Dawn)
			for _, name in PHASE_ORDER do
				phases[name] = DEFAULT_PHASES[name] * scale
			end
			publishPhases()
		else
			loadPhases()
		end
		-- keep the same moment of the day
		ReplicatedStorage:SetAttribute("WorldClockStart", now() - fraction * cycleLength)
		return { Length = cycleLength }
	end)
	register("WorldWeather", function(zoneId: string?, state: string?, seconds: number?)
		local zone = zoneId or "Outskirts"
		if not (WEATHER[zone] and state and WEATHER[zone][state]) then
			local names = {}
			for name in (WEATHER[zone] or {}) do
				table.insert(names, name)
			end
			return `WorldWeather(zoneId, {table.concat(names, " | ")}, seconds?)`
		end
		setWeather(zone, state, tonumber(seconds) or 180)
		return true
	end)
end

function WorldClockService.Start()
	if started then
		return
	end
	started = true
	loadPhases()
	seed = math.floor(now() * 1000) % 2147483
	ReplicatedStorage:SetAttribute("WorldClockSeed", seed)
	-- a fresh server opens mid-morning (a quarter into the day), so the first visitors see the sun
	ReplicatedStorage:SetAttribute("WorldClockStart", now() - phases.Day * 0.25)
	tick()
	registerDebugCommands()
	task.spawn(function()
		while true do
			task.wait(TICK)
			local ok, err = pcall(tick)
			if not ok then
				warnOnce("tick", "tick failed: " .. tostring(err))
			end
		end
	end)
end

return WorldClockService
