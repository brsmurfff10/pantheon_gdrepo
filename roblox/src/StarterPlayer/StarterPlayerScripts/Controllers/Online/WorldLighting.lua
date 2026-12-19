-- Pantheon Online zone lighting (client): while the local player is InWorld, Lighting eases to the zone's preset
-- (DungeonLighting's PRESETS, owner "world": a Trials run's dungeon mood still wins over it, and the main menu
-- backdrop loses to it). Leaving the world eases back to the arena's lighting.
--
-- Day / night (wave 3): every TICK seconds the shared world clock (Weather.Clock, from WorldClockService's
-- attributes) gives the dusk / night / dawn blend and the sun's hour (the preset's Clock), DungeonLighting blends the
-- zone preset's Phases with them (plus Weather's mood) and eases there over the tick (RefreshWorld). Only the
-- "world" owner changes: an Online dungeon run or a Trials run keeps its own lighting.
-- Lamps: the zone's PointLights (Workspace.World.<zone>.Lights.LightAnchor, WorldService addLight) near the camera
-- glow brighter and reach further at night and dim by day (LAMPS), ramping through the dusk; at night a few of the
-- lights the server left off (past MaxWorldLights) fade up near the hero (fewer on Medium, none on Low). Leaving the
-- world or the zone restores them.

local Players = game:GetService("Players")

local DungeonLighting = require(script.Parent.Parent.Trials.DungeonLighting)

local WorldLighting = {}

local player = Players.LocalPlayer

local TICK = 2
local LAMP_RADIUS = 260
local EXTRA_RADIUS = 150
local MAX_EXTRA = 16
-- PointLight brightness factor by day and at full night (on top of the zone's LightScale, which the server applied).
-- Polish step 2: night factors were up to x3.2 (Outskirts), which blew the lamp pools out into white discs on the
-- sand under the night bloom; ~x1.4-1.7 lights the ground round each lamp and keeps the colour.
local LAMPS = {
	Outskirts = { Day = 0.75, Night = 1.5 },
	Yomi = { Day = 0.8, Night = 1.7 },
	Asphodel = { Day = 0.5, Night = 0.85 }, -- the pale pavement threw the green lamp light back as a bloom
	Olympus = { Day = 0.35, Night = 0.8 }, -- the white marble throws lamp light back: pink pools by day, a blowout by night
	Frostveil = { Day = 0.4, Night = 1.05 }, -- snow throws lamp light everywhere: keep the fires small
	Labyrinth = { Day = 0.45, Night = 0.9 }, -- pale limestone: as with Olympus, strong pools blew out
	Gehenna = { Day = 0.85, Night = 1 }, -- the lava already glows: lamps only warm their own pools
	Pandemonium = { Day = 0.75, Night = 1.1 },
	Sundered = { Day = 0.75, Night = 1.5 },
}
-- Lamps come on over the dusk instead of at a step: the night factor follows a smooth ramp of the night level, and
-- the extra lights the server left off fade in between these night levels (full at the second).
local EXTRA_FADE = { 0.25, 0.6 }
local MAX_RANGE = 44

local function smooth(u: number): number
	u = math.clamp(u, 0, 1)
	return u * u * (3 - 2 * u)
end

local weatherModule: any = nil
local function weather(): any
	if weatherModule == nil then
		local module = script.Parent:FindFirstChild("Weather")
		local ok, result = false, nil
		if module and module:IsA("ModuleScript") then
			ok, result = pcall(require, module)
		end
		weatherModule = if ok and type(result) == "table" then result else false
	end
	return weatherModule or nil
end

local function currentZone(): string?
	if player:GetAttribute("InWorld") ~= true then
		return nil
	end
	local zone = player:GetAttribute("OnlineZone")
	return if typeof(zone) == "string" and zone ~= "" then zone else "Outskirts"
end

-- The clock's blend for `zone` -> DungeonLighting (stored; Enter / RefreshWorld apply it).
local nightLevel = 0
local function pushTime(zone: string)
	local w = weather()
	if not w then
		nightLevel = 0
		DungeonLighting.SetWorldTime(nil, nil)
		return
	end
	local clock = w.Clock()
	nightLevel = clock.Night or 0
	local dayClock = DungeonLighting.WorldClock(zone)
	local hour = if clock.Active and dayClock then w.Hour(clock, dayClock.From, dayClock.To, dayClock.Dusk) else nil
	DungeonLighting.SetWorldTime(if clock.Active then clock.Weights else nil, hour)
end

----------------------------------------------------------------------------------------------------
-- Lamps
----------------------------------------------------------------------------------------------------

type LampBase = { Brightness: number, Range: number, Enabled: boolean }
local lamps: { [PointLight]: LampBase } = setmetatable({}, { __mode = "k" }) :: any

local function restoreLamps()
	for light, base in lamps do
		if light.Parent then
			light.Brightness = base.Brightness
			light.Range = base.Range
			light.Enabled = base.Enabled
		end
	end
	table.clear(lamps)
end

local function updateLamps(zone: string)
	local world = workspace:FindFirstChild("World")
	local folder = world and world:FindFirstChild(zone)
	local lights = folder and folder:FindFirstChild("Lights")
	local w = weather()
	local focus = w and w.Focus()
	if not lights or not focus then
		return
	end
	local tune = LAMPS[zone] or { Day = 1, Night = 1.6 }
	local night = smooth(nightLevel)
	local factor = tune.Day + (tune.Night - tune.Day) * night
	local extraLevel = smooth((nightLevel - EXTRA_FADE[1]) / (EXTRA_FADE[2] - EXTRA_FADE[1]))
	local extra = 0
	-- phones: fewer extra night lights (GraphicsSettings Quality, mirrored as Gfx_Quality)
	local quality = player:GetAttribute("Gfx_Quality")
	local maxExtra = if quality == "Low" then 0 elseif quality == "Medium" then MAX_EXTRA // 2 else MAX_EXTRA
	for _, anchor in lights:GetChildren() do
		local light = anchor:FindFirstChildOfClass("PointLight")
		if light and anchor:IsA("BasePart") then
			local base = lamps[light]
			local distance = (anchor.Position - focus).Magnitude
			if not base then
				if distance > LAMP_RADIUS then
					continue
				end
				-- the server's own values, kept on the light: the weak `lamps` table can lose an Instance key while the
				-- light lives, and re-reading the scaled Brightness as the base compounded every lamp to white (wave 5)
				local b0 = light:GetAttribute("LampBaseBrightness")
				if typeof(b0) ~= "number" then
					light:SetAttribute("LampBaseBrightness", light.Brightness)
					light:SetAttribute("LampBaseRange", light.Range)
					light:SetAttribute("LampBaseEnabled", light.Enabled)
				end
				base = {
					Brightness = light:GetAttribute("LampBaseBrightness") :: number,
					Range = (light:GetAttribute("LampBaseRange") :: number?) or light.Range,
					Enabled = light:GetAttribute("LampBaseEnabled") ~= false,
				}
				lamps[light] = base
			end
			if distance <= LAMP_RADIUS then
				light.Brightness = base.Brightness * factor
				light.Range = math.min(base.Range * (1 + 0.25 * night), MAX_RANGE)
				if not base.Enabled then
					local want = extraLevel > 0.02 and distance <= EXTRA_RADIUS and extra < maxExtra
					if want then
						extra += 1
						-- an extra light fades up with the dusk rather than popping on
						light.Brightness = base.Brightness * factor * extraLevel
					end
					light.Enabled = want
				end
			else
				light.Brightness = base.Brightness
				light.Range = base.Range
				light.Enabled = base.Enabled
				lamps[light] = nil
			end
		end
	end
end

----------------------------------------------------------------------------------------------------

local lampZone: string? = nil

local function refresh()
	local zone = currentZone()
	if zone then
		pushTime(zone)
		DungeonLighting.Enter(zone, "world")
	else
		DungeonLighting.Leave("world")
	end
	if zone ~= lampZone then
		restoreLamps()
		lampZone = zone
	end
end

local function tick()
	local zone = currentZone()
	if not zone then
		return
	end
	pushTime(zone)
	DungeonLighting.RefreshWorld(TICK)
	-- lamps only matter in the open world, not while an Online dungeon run holds the player
	if player:GetAttribute("InOnlineRun") ~= true then
		updateLamps(zone)
	end
end

function WorldLighting.Start()
	player:GetAttributeChangedSignal("InWorld"):Connect(refresh)
	player:GetAttributeChangedSignal("OnlineZone"):Connect(refresh)
	refresh()
	task.spawn(function()
		while true do
			task.wait(TICK)
			local ok, err = pcall(tick)
			if not ok then
				warn("[WorldLighting] tick:", err)
			end
		end
	end)
end

return WorldLighting
