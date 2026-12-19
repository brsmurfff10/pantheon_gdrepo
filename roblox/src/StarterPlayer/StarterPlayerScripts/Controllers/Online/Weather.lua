-- Pantheon Online weather and the shared world clock (client; ONLINE.md "Wave 3: the Living World", stream B).
--
-- Clock: ServerScriptService/Services/Online/WorldClockService publishes ReplicatedStorage attributes
-- (WorldClockStart, WorldClockLength, WorldClockDay / Dusk / Night / Dawn) and every client reads the same time from
-- Workspace:GetServerTimeNow(). Without them (the service isn't running) it is always day.
--   Weather.Clock() -> { Active, Phase ("Day" | "Dusk" | "Night" | "Dawn"), Position (s into the cycle), Length,
--                        Lengths = { Day, Dusk, Night, Dawn }, Weights = { Dusk, Night, Dawn } (smooth 0..1 blend
--                        weights, the rest is day), Night (0..1: 1 = full night, dusk / dawn count half) }
--   Weather.Hour(clock, from, to, dusk?) -> number   the sun's hour: from..to over the day, on to `dusk` (default
--                        sunset) over the dusk, a moonlit sweep through the night, rising at dawn (hours may run past
--                        24; callers use % 24)
-- Weather: the server picks each zone's state (attributes Weather_<zone>, WeatherSince_<zone>, WeatherUntil_<zone>),
-- so all players see the same sky. States: Outskirts Clear | Heat | Sandstorm; Yomi Clear | Mist | Rain; Asphodel
-- Motes | Ash | SoulTide; Labyrinth Brine | SeaFog | Squall; Gehenna Smolder | Ashfall | Brimstone; Pandemonium
-- Gloom | Eclipse | SoulStorm; Frostveil Crisp | Snowfall | Blizzard; Sundered Calm | Riftstorm (polish step 2).
-- A state eases in over its first FADE seconds and out over its last.
--   Weather.State(zoneId?) -> (state, intensity 0..1)
--   Weather.Wind() -> Vector3 (horizontal; magnitude ~0..1.3 = calm..gale)
--   Weather.Focus() -> Vector3?   the ground point the camera looks at (the hero, else the camera's floor point)
--   Weather.Active() -> boolean   InWorld and not in an Online dungeon run
--   Weather.Badge(parent, position) -> Frame   the minimap's small time / weather glyph (drawn shapes, no text)
--
-- Visuals (only while Active): three invisible anchored holder parts follow the camera focus, Sky (rain, leaves,
-- ash), Ground (mist, dust, motes, fireflies) and Wind (sand streaks; turned to blow downwind), plus a Floor plate
-- for rain ripples. Their ParticleEmitters' rates follow the state, its intensity, the night and the graphics
-- quality. The mood (Atmosphere / grade) leans through DungeonLighting.SetWorldWeather. Sounds: a "Weather" and a
-- "Night" ambience layer through SoundController.SetLayer (Sounds entries amb_weather_<state>, amb_night_<zone>).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Weather = {}

local player = Players.LocalPlayer

local FADE = 20 -- s a state takes to ease in / out
local TICK = 0.5
local PHASE_ORDER = { "Day", "Dusk", "Night", "Dawn" }

local TEX = {
	Smoke = "rbxassetid://85978123583046", -- GlowFx 4x4 flipbook
	Wisp = "rbxassetid://89098456622187", -- GlowFx 4x4 flipbook
	Ring = "rbxassetid://103756160072557", -- GlowFx shockwave
	Dot = "rbxasset://textures/particles/sparkles_main.dds",
	Circle = "rbxasset://textures/whiteCircle.png",
	Square = "rbxasset://textures/particles/SquareParticle.png",
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

----------------------------------------------------------------------------------------------------
-- Clock
----------------------------------------------------------------------------------------------------

local function now(): number
	return workspace:GetServerTimeNow()
end

local function smooth(u: number): number
	u = math.clamp(u, 0, 1)
	return u * u * (3 - 2 * u)
end

function Weather.Clock(): any
	local start = tonumber(ReplicatedStorage:GetAttribute("WorldClockStart"))
	local lengths = {}
	local total = 0
	for _, name in PHASE_ORDER do
		local value = tonumber(ReplicatedStorage:GetAttribute("WorldClock" .. name))
		lengths[name] = if value and value > 0 then value else 0
		total += lengths[name]
	end
	if not start or total <= 0 then
		return { Active = false, Phase = "Day", Position = 0, Length = 0, Lengths = lengths, Weights = { Dusk = 0, Night = 0, Dawn = 0 }, Night = 0 }
	end
	local p = (now() - start) % total
	local phase, q = "Day", p
	for _, name in PHASE_ORDER do
		if q < lengths[name] then
			phase = name
			break
		end
		q -= lengths[name]
	end
	local D, K, N, W = lengths.Day, lengths.Dusk, lengths.Night, lengths.Dawn
	-- keyframes (cycle seconds, the state at full weight); smooth blends between neighbours
	local frames = {
		{ 0, "Day" },
		{ D - math.min(30, D * 0.1), "Day" },
		{ D + K * 0.45, "Dusk" },
		{ D + K * 0.6, "Dusk" },
		{ D + K + math.min(40, N * 0.2), "Night" },
		{ D + K + N - math.min(40, N * 0.2), "Night" },
		{ D + K + N + W * 0.45, "Dawn" },
		{ D + K + N + W * 0.6, "Dawn" },
		{ total, "Day" },
	}
	local weights = { Day = 0, Dusk = 0, Night = 0, Dawn = 0 }
	for i = 1, #frames - 1 do
		local a, b = frames[i], frames[i + 1]
		if p >= a[1] and p < b[1] then
			local u = smooth((p - a[1]) / math.max(b[1] - a[1], 1e-3))
			weights[a[2]] += 1 - u
			weights[b[2]] += u
			break
		end
	end
	return {
		Active = true,
		Phase = phase,
		Position = p,
		Length = total,
		Lengths = lengths,
		Weights = { Dusk = weights.Dusk, Night = weights.Night, Dawn = weights.Dawn },
		Night = math.clamp(weights.Night + 0.5 * (weights.Dusk + weights.Dawn), 0, 1),
	}
end

local SUNSET, SUNRISE = 19.2, 29.0 -- hours (29 = 5:00 the next morning)

function Weather.Hour(clock: any, from: number, to: number, dusk: number?): number
	if not clock or not clock.Active then
		return from + (to - from) * 0.5
	end
	local L = clock.Lengths
	local p = clock.Position
	if p < L.Day then
		return from + (to - from) * (p / math.max(L.Day, 1e-3))
	end
	p -= L.Day
	if p < L.Dusk then
		-- eased in: the sun lingers 15-25 degrees up for most of the dusk (warm side light, readable ground) and
		-- drops through the last few degrees at the end; a linear sweep left it under 10 degrees for half the
		-- phase, where every ridge and prop shadowed the whole frame into a flat wash
		-- `dusk` stops it higher in zones whose low western sun is blocked by ridges (the Sundered Fields)
		local t = p / math.max(L.Dusk, 1e-3)
		return to + ((dusk or SUNSET) - to) * t * t
	end
	p -= L.Dusk
	if p < L.Night then
		return SUNSET + (SUNRISE - SUNSET) * (p / math.max(L.Night, 1e-3))
	end
	p -= L.Night
	return SUNRISE + (from + 24 - SUNRISE) * math.clamp(p / math.max(L.Dawn, 1e-3), 0, 1)
end

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local function zoneId(): string?
	local zone = player:GetAttribute("OnlineZone")
	return if typeof(zone) == "string" and zone ~= "" then zone else nil
end

function Weather.Active(): boolean
	return player:GetAttribute("InWorld") == true and player:GetAttribute("InOnlineRun") ~= true and zoneId() ~= nil
end

function Weather.State(zone: string?): (string, number)
	local id = zone or zoneId()
	if not id then
		return "Clear", 0
	end
	local state = ReplicatedStorage:GetAttribute("Weather_" .. id)
	if type(state) ~= "string" then
		return "Clear", 0
	end
	local t = now()
	local since = tonumber(ReplicatedStorage:GetAttribute("WeatherSince_" .. id)) or (t - FADE)
	local untilTime = tonumber(ReplicatedStorage:GetAttribute("WeatherUntil_" .. id)) or (t + FADE)
	local intensity = math.clamp(math.min((t - since) / FADE, (untilTime - t) / FADE), 0, 1)
	return state, smooth(intensity)
end

local WIND_BASE = {
	Outskirts = { Clear = 0.4, Heat = 0.2, Sandstorm = 1.3 },
	Yomi = { Clear = 0.3, Mist = 0.15, Rain = 0.6 },
	Asphodel = { Motes = 0.15, Ash = 0.35, SoulTide = 0.5 },
	Labyrinth = { Brine = 0.45, SeaFog = 0.15, Squall = 1.4 },
	Gehenna = { Smolder = 0.3, Ashfall = 0.5, Brimstone = 0.8 },
	Pandemonium = { Gloom = 0.2, Eclipse = 0.15, SoulStorm = 1.2 },
	Frostveil = { Crisp = 0.35, Snowfall = 0.45, Blizzard = 1.4 },
	Sundered = { Calm = 0.3, Riftstorm = 1 },
}

function Weather.Wind(): Vector3
	local id = zoneId() or "Outskirts"
	local state, intensity = Weather.State(id)
	local seed = tonumber(ReplicatedStorage:GetAttribute("WorldClockSeed")) or 0
	local angle = math.rad((seed % 360) + math.sin(now() / 90) * 30)
	local base = WIND_BASE[id] or {}
	local calm = 0.25
	local strength = calm + ((base[state] or calm) - calm) * intensity
	return Vector3.new(math.cos(angle), 0, math.sin(angle)) * strength
end

function Weather.Focus(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local cf = camera.CFrame
	local look = cf.LookVector
	if look.Y > -0.05 then
		return cf.Position
	end
	local t = (cf.Position.Y - 2) / -look.Y
	return cf.Position + look * t
end

----------------------------------------------------------------------------------------------------
-- Emitters
----------------------------------------------------------------------------------------------------

local function seq(...: number): NumberSequence
	local points = {}
	local values = { ... }
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

-- Layer specs per zone: Holder, Props (ParticleEmitter properties), Rate(env) -> particles / s at full quality,
-- and optional Tint(env) -> Color3 (re-coloured when it drifts), Accel(env) -> Vector3.
-- env = { State, I (intensity), Night, Day, Wind, Tide (Vector3 toward the river or nil) }
type Env = { State: string, I: number, Night: number, Day: number, Wind: Vector3, Tide: Vector3? }
type Spec = { Holder: string, Props: { [string]: any }, Rate: (Env) -> number, Tint: ((Env) -> Color3)?, Accel: ((Env) -> Vector3)? }

local function when(env: Env, state: string): number
	return if env.State == state then env.I else 0
end

local LAYERS: { [string]: { [string]: Spec } } = {
	Outskirts = {
		Dust = {
			Holder = "Ground",
			Props = {
				Texture = TEX.Smoke,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				LightEmission = 0,
				LightInfluence = 1,
				Size = seq(0, 7, 1, 14),
				Transparency = seq(0, 1, 0.2, 0.55, 0.7, 0.65, 1, 1),
				Lifetime = NumberRange.new(3, 5),
				Speed = NumberRange.new(1, 3),
				SpreadAngle = Vector2.new(180, 180),
				Drag = 0.6,
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-30, 30),
				Color = ColorSequence.new(rgb(214, 172, 122)),
			},
			Rate = function(env)
				return 34 * when(env, "Sandstorm")
			end,
			Accel = function(env)
				return env.Wind * 14
			end,
		},
		Streaks = {
			Holder = "Wind",
			Props = {
				Texture = TEX.Circle,
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				Squash = seq(0, -3, 1, -3),
				Size = seq(0, 0.22, 1, 0.16),
				Transparency = seq(0, 1, 0.15, 0.35, 0.8, 0.5, 1, 1),
				Lifetime = NumberRange.new(2, 2.6),
				Speed = NumberRange.new(42, 60),
				SpreadAngle = Vector2.new(6, 4),
				EmissionDirection = Enum.NormalId.Front,
				LightEmission = 0.2,
				LightInfluence = 0.8,
				Color = ColorSequence.new(rgb(236, 206, 156)),
			},
			Rate = function(env)
				return 160 * when(env, "Sandstorm")
			end,
		},
		Drift = { -- a few sand wisps blowing over the dunes on any calm day
			Holder = "Wind",
			Props = {
				Texture = TEX.Wisp,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				Size = seq(0, 2, 1, 4),
				Transparency = seq(0, 1, 0.3, 0.8, 0.7, 0.85, 1, 1),
				Lifetime = NumberRange.new(5, 7),
				Speed = NumberRange.new(10, 16),
				SpreadAngle = Vector2.new(10, 3),
				EmissionDirection = Enum.NormalId.Front,
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(236, 214, 176)),
			},
			Rate = function(env)
				return 3 * (1 - when(env, "Sandstorm"))
			end,
		},
		Shimmer = { -- heat haze: faint pale wisps rising off the sand
			Holder = "Ground",
			Props = {
				Texture = TEX.Wisp,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				Size = seq(0, 4, 1, 8),
				Transparency = seq(0, 1, 0.3, 0.88, 0.7, 0.9, 1, 1),
				Lifetime = NumberRange.new(3, 4.5),
				Speed = NumberRange.new(0.5, 1.5),
				EmissionDirection = Enum.NormalId.Top,
				Acceleration = Vector3.new(0, 1.6, 0),
				LightEmission = 0.35,
				LightInfluence = 0.4,
				Color = ColorSequence.new(rgb(255, 238, 206)),
			},
			Rate = function(env)
				return 14 * when(env, "Heat") * env.Day
			end,
		},
	},
	Yomi = {
		Mist = {
			Holder = "Ground",
			Props = {
				Texture = TEX.Smoke,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				Size = seq(0, 14, 1, 22),
				Transparency = seq(0, 1, 0.3, 0.8, 0.7, 0.82, 1, 1),
				Lifetime = NumberRange.new(8, 12),
				Speed = NumberRange.new(0.3, 1.2),
				SpreadAngle = Vector2.new(180, 20),
				Drag = 0.3,
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-8, 8),
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(222, 226, 242)),
			},
			Rate = function(env)
				-- a thin drift always (thicker at night and dawn), a bank when the Mist rolls in
				return 2 + 2 * env.Night + 9 * when(env, "Mist")
			end,
			Tint = function(env)
				return rgb(222, 226, 242):Lerp(rgb(150, 160, 206), env.Night)
			end,
			Accel = function(env)
				return env.Wind * 1.5
			end,
		},
		Rain = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Circle,
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				Squash = seq(0, -3, 1, -3),
				Size = seq(0, 0.12, 1, 0.12),
				Transparency = seq(0, 0.45, 1, 0.3),
				Lifetime = NumberRange.new(0.42, 0.46),
				Speed = NumberRange.new(68, 76),
				SpreadAngle = Vector2.new(3, 3),
				EmissionDirection = Enum.NormalId.Bottom,
				LightEmission = 0.3,
				LightInfluence = 0.7,
				Color = ColorSequence.new(rgb(206, 216, 236)),
			},
			Rate = function(env)
				return 420 * when(env, "Rain")
			end,
		},
		Ripples = {
			Holder = "Floor",
			Props = {
				Texture = TEX.Ring,
				Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
				Size = seq(0, 0.1, 1, 1.6),
				Transparency = seq(0, 0.35, 1, 1),
				Lifetime = NumberRange.new(0.45, 0.6),
				Speed = NumberRange.new(0.01, 0.02),
				EmissionDirection = Enum.NormalId.Top,
				LightEmission = 0.4,
				LightInfluence = 0.6,
				Color = ColorSequence.new(rgb(214, 224, 244)),
			},
			Rate = function(env)
				return 110 * when(env, "Rain")
			end,
		},
		Maple = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Square,
				Size = seq(0, 0.55, 1, 0.5),
				Squash = seq(0, 0.45, 0.5, -0.3, 1, 0.45),
				Transparency = seq(0, 1, 0.08, 0, 0.9, 0, 1, 1),
				Lifetime = NumberRange.new(9, 12),
				Speed = NumberRange.new(1.5, 3),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(40, 40),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-160, 160),
				Drag = 1,
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(214, 74, 44), rgb(226, 136, 52)),
			},
			Rate = function(env)
				return (4 - 2.5 * when(env, "Rain")) * (1 - 0.4 * env.Night)
			end,
			Accel = function(env)
				return env.Wind * 4 + Vector3.new(0, -1.4, 0)
			end,
		},
		Sakura = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0.42, 1, 0.38),
				Squash = seq(0, 0.5, 0.5, -0.2, 1, 0.5),
				Transparency = seq(0, 1, 0.08, 0.05, 0.9, 0.05, 1, 1),
				Lifetime = NumberRange.new(9, 12),
				Speed = NumberRange.new(1.5, 3),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(40, 40),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-120, 120),
				Drag = 1.2,
				LightEmission = 0.1,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(255, 196, 214), rgb(255, 226, 234)),
			},
			Rate = function(env)
				return (3 - 2 * when(env, "Rain")) * (1 - 0.4 * env.Night)
			end,
			Accel = function(env)
				return env.Wind * 4 + Vector3.new(0, -1.1, 0)
			end,
		},
		Fireflies = {
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.15, 0.32, 0.35, 0.14, 0.55, 0.34, 0.8, 0.16, 1, 0),
				Transparency = seq(0, 0, 1, 0),
				Lifetime = NumberRange.new(4, 7),
				Speed = NumberRange.new(0.4, 1.4),
				SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, 0.25, 0),
				Drag = 0.4,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 3,
				Color = ColorSequence.new(rgb(214, 255, 130)),
			},
			Rate = function(env)
				return 16 * math.clamp((env.Night - 0.25) / 0.6, 0, 1) * (1 - 0.7 * when(env, "Rain"))
			end,
		},
	},
	Asphodel = {
		Mist = { -- a low pale mist always lying over the fields (polish step 2), thicker in the ash and at night
			Holder = "Ground",
			Props = {
				Texture = TEX.Smoke,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				Size = seq(0, 14, 1, 22),
				Transparency = seq(0, 1, 0.3, 0.84, 0.7, 0.86, 1, 1),
				Lifetime = NumberRange.new(8, 12),
				Speed = NumberRange.new(0.3, 1),
				SpreadAngle = Vector2.new(180, 15),
				Drag = 0.3,
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-6, 6),
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(206, 218, 200)),
			},
			Rate = function(env)
				return 2 + 1.5 * env.Night + 3 * when(env, "Ash")
			end,
			Tint = function(env)
				return rgb(206, 218, 200):Lerp(rgb(120, 156, 150), env.Night)
			end,
			Accel = function(env)
				return env.Wind * 1.2
			end,
		},
		Motes = {
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.2, 0.32, 0.8, 0.26, 1, 0),
				Transparency = seq(0, 0.1, 1, 0.4),
				Lifetime = NumberRange.new(5, 8),
				Speed = NumberRange.new(0.3, 1),
				SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, 0.6, 0),
				Drag = 0.3,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2,
				Color = ColorSequence.new(rgb(190, 255, 238)),
			},
			Rate = function(env)
				return (10 - 5 * when(env, "Ash")) * (1 + 0.8 * env.Night)
			end,
		},
		Ash = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Square,
				Size = seq(0, 0.22, 1, 0.18),
				Transparency = seq(0, 1, 0.1, 0.2, 0.9, 0.3, 1, 1),
				Lifetime = NumberRange.new(10, 14),
				Speed = NumberRange.new(1.5, 2.5),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(30, 30),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-90, 90),
				Drag = 0.8,
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(176, 176, 182), rgb(128, 128, 136)),
			},
			Rate = function(env)
				return 5 + 30 * when(env, "Ash")
			end,
			Accel = function(env)
				return env.Wind * 2 + Vector3.new(0, -0.6, 0)
			end,
		},
		Tide = { -- the soul tide: motes stream toward the black river
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.15, 0.42, 0.85, 0.3, 1, 0),
				Transparency = seq(0, 0, 1, 0.3),
				Lifetime = NumberRange.new(4, 6),
				Speed = NumberRange.new(0.5, 1.5),
				SpreadAngle = Vector2.new(180, 180),
				Drag = 0.35,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2.5,
				Color = ColorSequence.new(rgb(150, 255, 236), rgb(120, 200, 255)),
			},
			Rate = function(env)
				return 70 * when(env, "SoulTide")
			end,
			Accel = function(env)
				return (env.Tide or env.Wind) * 7 + Vector3.new(0, 0.3, 0)
			end,
		},
	},
	-- the wave 5 worlds (Zones stream): the Labyrinth's sea air, Gehenna's embers, Pandemonium's drifting souls
	Labyrinth = {
		Spray = { -- salt glints over the flooded halls
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.2, 0.22, 0.8, 0.18, 1, 0),
				Transparency = seq(0, 0.2, 1, 0.5),
				Lifetime = NumberRange.new(4, 6),
				Speed = NumberRange.new(0.3, 0.9),
				SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, 0.4, 0),
				Drag = 0.3,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 1.5,
				Color = ColorSequence.new(rgb(190, 250, 240)),
			},
			Rate = function(env)
				return (5 - 3 * when(env, "Squall")) * (1 + 0.6 * env.Night)
			end,
		},
		Fog = {
			Holder = "Ground",
			Props = {
				Texture = TEX.Smoke,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				Size = seq(0, 14, 1, 22),
				Transparency = seq(0, 1, 0.3, 0.82, 0.7, 0.84, 1, 1),
				Lifetime = NumberRange.new(8, 12),
				Speed = NumberRange.new(0.3, 1.2),
				SpreadAngle = Vector2.new(180, 20),
				Drag = 0.3,
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-8, 8),
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(206, 230, 228)),
			},
			Rate = function(env)
				return 1 + 1.5 * env.Night + 9 * when(env, "SeaFog")
			end,
			Tint = function(env)
				return rgb(206, 230, 228):Lerp(rgb(120, 168, 180), env.Night)
			end,
			Accel = function(env)
				return env.Wind * 1.5
			end,
		},
		Squall = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Circle,
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				Squash = seq(0, -3, 1, -3),
				Size = seq(0, 0.12, 1, 0.12),
				Transparency = seq(0, 0.45, 1, 0.3),
				Lifetime = NumberRange.new(0.42, 0.46),
				Speed = NumberRange.new(68, 76),
				SpreadAngle = Vector2.new(6, 6),
				EmissionDirection = Enum.NormalId.Bottom,
				LightEmission = 0.3,
				LightInfluence = 0.7,
				Color = ColorSequence.new(rgb(200, 222, 230)),
			},
			Rate = function(env)
				return 380 * when(env, "Squall")
			end,
			Accel = function(env)
				return env.Wind * 18
			end,
		},
	},
	Gehenna = {
		Embers = { -- sparks rising off the lava everywhere
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.15, 0.24, 0.85, 0.16, 1, 0),
				Transparency = seq(0, 0, 0.8, 0.3, 1, 1),
				Lifetime = NumberRange.new(3, 5),
				Speed = NumberRange.new(0.6, 1.6),
				SpreadAngle = Vector2.new(180, 180),
				Drag = 0.4,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2.5,
				Color = ColorSequence.new(rgb(255, 190, 90), rgb(255, 90, 40)),
			},
			Rate = function(env)
				return 10 + 6 * env.Night + 18 * when(env, "Brimstone")
			end,
			Accel = function(env)
				return env.Wind * 2 + Vector3.new(0, 2.2, 0)
			end,
		},
		Ash = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Square,
				Size = seq(0, 0.22, 1, 0.18),
				Transparency = seq(0, 1, 0.1, 0.2, 0.9, 0.3, 1, 1),
				Lifetime = NumberRange.new(10, 14),
				Speed = NumberRange.new(1.5, 2.5),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(30, 30),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-90, 90),
				Drag = 0.8,
				LightEmission = 0,
				LightInfluence = 1,
				Color = ColorSequence.new(rgb(96, 84, 82), rgb(60, 52, 52)),
			},
			Rate = function(env)
				return 4 + 34 * when(env, "Ashfall")
			end,
			Accel = function(env)
				return env.Wind * 2 + Vector3.new(0, -0.6, 0)
			end,
		},
		Brimstone = { -- burning sulphur falling like slow hail
			Holder = "Sky",
			Props = {
				Texture = TEX.Circle,
				Orientation = Enum.ParticleOrientation.VelocityParallel,
				Squash = seq(0, -1.5, 1, -1.5),
				Size = seq(0, 0.3, 1, 0.22),
				Transparency = seq(0, 0.2, 1, 0.4),
				Lifetime = NumberRange.new(1.4, 1.6),
				Speed = NumberRange.new(22, 28),
				SpreadAngle = Vector2.new(8, 8),
				EmissionDirection = Enum.NormalId.Bottom,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2,
				Color = ColorSequence.new(rgb(255, 214, 90), rgb(255, 120, 40)),
			},
			Rate = function(env)
				return 90 * when(env, "Brimstone")
			end,
		},
	},
	Pandemonium = {
		Souls = { -- pale soul-lights drifting up out of the streets
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.2, 0.34, 0.8, 0.26, 1, 0),
				Transparency = seq(0, 0.1, 1, 0.4),
				Lifetime = NumberRange.new(5, 8),
				Speed = NumberRange.new(0.3, 1),
				SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, 0.7, 0),
				Drag = 0.3,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2,
				Color = ColorSequence.new(rgb(210, 190, 255), rgb(170, 230, 255)),
			},
			Rate = function(env)
				return (7 + 4 * env.Night) * (1 + 0.6 * when(env, "Eclipse"))
			end,
		},
		Storm = { -- the soul storm: a gale of wailing lights
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.15, 0.42, 0.85, 0.3, 1, 0),
				Transparency = seq(0, 0, 1, 0.3),
				Lifetime = NumberRange.new(3, 5),
				Speed = NumberRange.new(2, 4),
				SpreadAngle = Vector2.new(180, 180),
				Drag = 0.2,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2.5,
				Color = ColorSequence.new(rgb(220, 160, 255), rgb(140, 200, 255)),
			},
			Rate = function(env)
				return 80 * when(env, "SoulStorm")
			end,
			Accel = function(env)
				return env.Wind * 12 + Vector3.new(0, 0.6, 0)
			end,
		},
		Cinders = {
			Holder = "Sky",
			Props = {
				Texture = TEX.Square,
				Size = seq(0, 0.2, 1, 0.16),
				Transparency = seq(0, 1, 0.1, 0.25, 0.9, 0.35, 1, 1),
				Lifetime = NumberRange.new(10, 14),
				Speed = NumberRange.new(1.2, 2.2),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(30, 30),
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-90, 90),
				Drag = 0.8,
				LightEmission = 0.4,
				LightInfluence = 0.6,
				Color = ColorSequence.new(rgb(110, 90, 120), rgb(70, 56, 80)),
			},
			Rate = function(env)
				return 3 + 10 * when(env, "Eclipse")
			end,
			Accel = function(env)
				return env.Wind * 2 + Vector3.new(0, -0.5, 0)
			end,
		},
	},
	-- polish step 2: Frostveil's snow and the Sundered Fields' rift weather (the server's states, WorldClockService)
	Frostveil = {
		Snow = { -- a few flakes always drifting down; a steady fall in Snowfall, a driving one in a Blizzard
			Holder = "Sky",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0.26, 1, 0.2),
				Transparency = seq(0, 1, 0.08, 0.1, 0.9, 0.15, 1, 1),
				Lifetime = NumberRange.new(7, 9),
				Speed = NumberRange.new(3.5, 5),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(25, 25),
				Drag = 0.4,
				LightEmission = 0.15,
				LightInfluence = 0.9,
				Color = ColorSequence.new(rgb(240, 246, 255)),
			},
			Rate = function(env)
				return 8 + 46 * when(env, "Snowfall") + 110 * when(env, "Blizzard")
			end,
			Accel = function(env)
				return env.Wind * 5 + Vector3.new(0, -0.3, 0)
			end,
		},
		Spindrift = { -- snow smoke blown low over the ground
			Holder = "Ground",
			Props = {
				Texture = TEX.Smoke,
				FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
				FlipbookMode = Enum.ParticleFlipbookMode.Loop,
				LightEmission = 0,
				LightInfluence = 1,
				Size = seq(0, 6, 1, 13),
				Transparency = seq(0, 1, 0.25, 0.7, 0.7, 0.78, 1, 1),
				Lifetime = NumberRange.new(3, 5),
				Speed = NumberRange.new(1, 3),
				SpreadAngle = Vector2.new(180, 10),
				Drag = 0.5,
				Rotation = NumberRange.new(0, 360),
				RotSpeed = NumberRange.new(-30, 30),
				Color = ColorSequence.new(rgb(232, 240, 252)),
			},
			Rate = function(env)
				return 1 + 4 * when(env, "Snowfall") + 26 * when(env, "Blizzard")
			end,
			Accel = function(env)
				return env.Wind * 12
			end,
		},
	},
	Sundered = {
		Dust = { -- gold dust on the Concord's light, any calm day
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.2, 0.22, 0.8, 0.18, 1, 0),
				Transparency = seq(0, 0.2, 1, 0.6),
				Lifetime = NumberRange.new(5, 8),
				Speed = NumberRange.new(0.3, 0.9),
				SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, 0.3, 0),
				Drag = 0.4,
				LightEmission = 0.6,
				LightInfluence = 0.4,
				Color = ColorSequence.new(rgb(255, 226, 170)),
			},
			Rate = function(env)
				return 4 * env.Day * (1 - when(env, "Riftstorm"))
			end,
		},
		Rift = { -- violet rift-light motes; a gale of them in a Riftstorm
			Holder = "Ground",
			Props = {
				Texture = TEX.Circle,
				Size = seq(0, 0, 0.15, 0.36, 0.85, 0.26, 1, 0),
				Transparency = seq(0, 0.05, 1, 0.4),
				Lifetime = NumberRange.new(4, 6),
				Speed = NumberRange.new(0.5, 2),
				SpreadAngle = Vector2.new(180, 180),
				Drag = 0.3,
				LightEmission = 1,
				LightInfluence = 0,
				Brightness = 2,
				Color = ColorSequence.new(rgb(200, 160, 255), rgb(150, 120, 255)),
			},
			Rate = function(env)
				return 3 + 3 * env.Night + 60 * when(env, "Riftstorm")
			end,
			Accel = function(env)
				return env.Wind * 8 + Vector3.new(0, 0.6, 0)
			end,
		},
	},
}

-- Atmosphere / grade lean per state (DungeonLighting.SetWorldWeather; weight = the state's intensity).
local MOODS: { [string]: any } = {
	-- Lighting.ColorShift_Top (the zone presets' sun / moon tint, wave 4): storms take the hue, keep the brightness
	Sandstorm = {
		Lighting = { Brightness = 1.7, ColorShift_Top = rgb(230, 168, 110), ShadowSoftness = 0.6 },
		Atmosphere = { Density = 0.44, Haze = 2.8, Glare = 0.15, Color = rgb(214, 168, 112), Decay = rgb(170, 112, 62) },
		Grade = { Saturation = -0.04, Contrast = 0.03 },
	},
	Heat = { Atmosphere = { Glare = 0.65, Haze = 2.2 }, Grade = { Brightness = 0.04, Saturation = 0.16 } },
	Mist = { Atmosphere = { Density = 0.33, Haze = 2.3, Color = rgb(204, 208, 228) } },
	Rain = {
		Lighting = { Brightness = 1.15, ColorShift_Top = rgb(170, 182, 204), ShadowSoftness = 0.6 },
		Atmosphere = { Density = 0.31, Haze = 2, Color = rgb(150, 160, 184), Glare = 0 },
		Grade = { Saturation = -0.12, Contrast = 0.12 },
	},
	Ash = {
		Lighting = { ColorShift_Top = rgb(176, 178, 182) },
		Atmosphere = { Density = 0.31, Haze = 2.2, Color = rgb(150, 150, 158) },
		Grade = { Saturation = -0.32 },
	},
	SoulTide = {
		Atmosphere = { Color = rgb(120, 220, 210), Decay = rgb(60, 140, 150), Glare = 0.4 },
		Grade = { TintColor = rgb(212, 255, 246) },
	},
	-- the wave 5 worlds: Brine, Smolder and Gloom are their fair weather (the zone presets carry it)
	SeaFog = { Atmosphere = { Density = 0.36, Haze = 2.4, Color = rgb(170, 206, 206), Decay = rgb(90, 140, 150) } },
	Squall = {
		Lighting = { Brightness = 1.2, ColorShift_Top = rgb(160, 190, 200), ShadowSoftness = 0.6 },
		Atmosphere = { Density = 0.33, Haze = 2.1, Color = rgb(130, 160, 172), Glare = 0 },
		Grade = { Saturation = -0.12, Contrast = 0.12 },
	},
	Ashfall = {
		Atmosphere = { Density = 0.36, Haze = 2.4, Color = rgb(120, 96, 88) },
		Grade = { Saturation = -0.18 },
	},
	Brimstone = {
		Lighting = { ColorShift_Top = rgb(255, 170, 90) },
		Atmosphere = { Color = rgb(220, 140, 70), Decay = rgb(150, 60, 30), Glare = 0.3 },
		Grade = { TintColor = rgb(255, 232, 206), Contrast = 0.06 },
	},
	Eclipse = {
		Lighting = { Brightness = 1.1, ColorShift_Top = rgb(170, 140, 200) },
		Atmosphere = { Density = 0.34, Color = rgb(110, 90, 140), Decay = rgb(60, 40, 90) },
		Grade = { Saturation = -0.1, Contrast = 0.1 },
	},
	SoulStorm = {
		Atmosphere = { Color = rgb(170, 140, 230), Decay = rgb(90, 70, 160), Glare = 0.3, Haze = 2.2 },
		Grade = { TintColor = rgb(236, 226, 255), Contrast = 0.08 },
	},
	-- polish step 2: Crisp and Calm are fair weather (the zone presets carry it)
	Snowfall = { Atmosphere = { Density = 0.3, Haze = 2, Color = rgb(214, 226, 242) }, Grade = { Saturation = -0.08 } },
	Blizzard = {
		Lighting = { Brightness = 1.4, ColorShift_Top = rgb(210, 224, 240), ShadowSoftness = 0.6 },
		Atmosphere = { Density = 0.42, Haze = 2.8, Glare = 0, Color = rgb(220, 230, 244), Decay = rgb(170, 186, 210) },
		Grade = { Saturation = -0.12, Contrast = 0.05 },
	},
	Riftstorm = {
		Lighting = { Brightness = 1.6, ColorShift_Top = rgb(200, 170, 255) },
		Atmosphere = { Color = rgb(170, 130, 220), Decay = rgb(90, 60, 160), Glare = 0.3, Haze = 2 },
		Grade = { TintColor = rgb(240, 228, 255), Contrast = 0.08 },
	},
}

local state = {
	Zone = nil :: string?,
	Folder = nil :: Folder?,
	Holders = {} :: { [string]: BasePart },
	Emitters = {} :: { [string]: { Emitter: ParticleEmitter, Spec: Spec, Tint: Color3? } },
	Tide = nil :: Vector3?,
	LastTide = 0,
	Quality = 1,
	Sound = nil :: string?,
	NightSound = nil :: string?,
	NightOn = false,
}

local function lazyModule(parent: Instance?, name: string): any
	local module = parent and parent:FindFirstChild(name)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			return result
		end
	end
	return nil
end

local dungeonLighting: any = nil
local function lighting(): any
	dungeonLighting = dungeonLighting or lazyModule(script.Parent.Parent:FindFirstChild("Trials"), "DungeonLighting")
	return dungeonLighting
end

local soundController: any = nil
local function sounds(): any
	soundController = soundController or lazyModule(script.Parent.Parent, "SoundController")
	return soundController
end

local mapKit: any = nil
local function maps(): any
	mapKit = mapKit or lazyModule(script.Parent, "MapKit")
	return mapKit
end

local soundRegistry: any = nil
local function hasSound(name: string): boolean
	if soundRegistry == nil then
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local module = lazyModule(shared, "Sounds")
		soundRegistry = if module and type(module.Registry) == "table" then module.Registry else false
	end
	return soundRegistry and soundRegistry[name] ~= nil or false
end

local function setLayer(layer: string, name: string?)
	local controller = sounds()
	if controller and type(controller.SetLayer) == "function" then
		pcall(controller.SetLayer, layer, name)
	end
end

-- GraphicsSettings' Quality preset (Gfx_Quality) thins the particles on phones; Roblox's own slider still scales them.
local PRESET_SCALE = { Low = 0.35, Medium = 0.6 }

local function qualityScale(): number
	local preset = PRESET_SCALE[player:GetAttribute("Gfx_Quality") :: any] or 1
	local ok, level = pcall(function()
		return (UserSettings():GetService("UserGameSettings") :: any).SavedQualityLevel.Value
	end)
	if not ok or type(level) ~= "number" or level == 0 then
		return preset -- automatic
	end
	return preset * math.clamp(0.3 + level * 0.07, 0.35, 1) -- level 1..10
end

local function holder(name: string, size: Vector3, parent: Instance): BasePart
	local part = Instance.new("Part")
	part.Name = "Weather" .. name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = size
	part.Parent = parent
	return part
end

local function teardown()
	if state.Folder then
		state.Folder:Destroy()
	end
	state.Folder = nil
	state.Holders = {}
	state.Emitters = {}
	state.Zone = nil
	state.Tide = nil
	local light = lighting()
	if light and type(light.SetWorldWeather) == "function" then
		light.SetWorldWeather(nil, 0)
	end
	if state.Sound then
		setLayer("Weather", nil)
		state.Sound = nil
	end
	if state.NightSound then
		setLayer("Night", nil)
		state.NightSound = nil
	end
	state.NightOn = false
end

local function build(zone: string)
	teardown()
	state.Zone = zone
	local folder = Instance.new("Folder")
	folder.Name = "PantheonWeather"
	state.Folder = folder
	state.Holders = {
		Sky = holder("Sky", Vector3.new(120, 1, 120), folder),
		Ground = holder("Ground", Vector3.new(110, 6, 110), folder),
		Wind = holder("Wind", Vector3.new(120, 16, 2), folder),
		Floor = holder("Floor", Vector3.new(80, 0.2, 80), folder),
	}
	for name, spec in LAYERS[zone] or {} do
		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = name
		emitter.Rate = 0
		emitter.Rotation = NumberRange.new(0, 360)
		for key, value in spec.Props do
			local ok, err = pcall(function()
				(emitter :: any)[key] = value
			end)
			if not ok then
				warn(`[Weather] {zone}.{name}.{key}: {err}`)
			end
		end
		emitter.Parent = state.Holders[spec.Holder] or state.Holders.Ground
		state.Emitters[name] = { Emitter = emitter, Spec = spec, Tint = nil }
	end
	folder.Parent = workspace
end

-- Nearest point of the zone's river polylines (zone data Rivers, local { x, z } points) as a horizontal unit
-- direction from `focus`, or nil when the zone has no river.
local function tideDirection(zone: string, focus: Vector3): Vector3?
	local kit = maps()
	local data = kit and kit.ZoneData(zone)
	if type(data) ~= "table" or type(data.Rivers) ~= "table" then
		return nil
	end
	local origin = kit.Origin(zone)
	local here = Vector2.new(focus.X - origin.X, focus.Z - origin.Z)
	local best, bestD = nil :: Vector2?, math.huge
	for _, river in data.Rivers do
		local points = type(river) == "table" and river.Points
		if type(points) == "table" then
			for i = 1, #points - 1 do
				local a = Vector2.new(points[i][1], points[i][2])
				local b = Vector2.new(points[i + 1][1], points[i + 1][2])
				local ab = b - a
				local t = math.clamp((here - a):Dot(ab) / math.max(ab:Dot(ab), 1e-3), 0, 1)
				local p = a + ab * t
				local d = (here - p).Magnitude
				if d < bestD then
					best, bestD = p, d
				end
			end
		end
	end
	if not best or bestD < 2 then
		return nil
	end
	local dir = (best - here).Unit
	return Vector3.new(dir.X, 0, dir.Y)
end

local function floorY(zone: string, focus: Vector3): number
	local kit = maps()
	local data = kit and kit.ZoneData(zone)
	if type(data) == "table" and type(data.FloorY) == "number" then
		return kit.Origin(zone).Y + data.FloorY
	end
	return focus.Y - 3
end

local function follow()
	local focus = Weather.Focus()
	local zone = state.Zone
	if not focus or not zone or not state.Folder then
		return
	end
	local holders = state.Holders
	local ground = floorY(zone, focus)
	local base = Vector3.new(focus.X, ground, focus.Z)
	holders.Sky.CFrame = CFrame.new(base + Vector3.new(0, 30, 0))
	holders.Ground.CFrame = CFrame.new(base + Vector3.new(0, 3.5, 0))
	holders.Floor.CFrame = CFrame.new(base + Vector3.new(0, 0.15, 0))
	local wind = Weather.Wind()
	local dir = if wind.Magnitude > 1e-3 then wind.Unit else Vector3.new(1, 0, 0)
	local at = base + Vector3.new(0, 7, 0) - dir * 60
	holders.Wind.CFrame = CFrame.lookAt(at, at + dir)
end

local function update()
	local zone = if Weather.Active() then zoneId() else nil
	if zone ~= state.Zone then
		if zone then
			build(zone)
		else
			teardown()
		end
	end
	if not zone then
		return
	end
	local clock = Weather.Clock()
	local current, intensity = Weather.State(zone)
	local focus = Weather.Focus()
	if focus and os.clock() - state.LastTide > 1 then
		state.LastTide = os.clock()
		state.Tide = tideDirection(zone, focus)
	end
	local env: Env = {
		State = current,
		I = intensity,
		Night = clock.Night,
		Day = 1 - clock.Night,
		Wind = Weather.Wind(),
		Tide = state.Tide,
	}
	-- settings window: Weather Density (GraphicsSettings mirrors it to the player attribute Gfx_Weather, 0..1)
	local density = player:GetAttribute("Gfx_Weather")
	state.Quality = qualityScale() * (if typeof(density) == "number" then math.clamp(density, 0, 1) else 1)
	for _, entry in state.Emitters do
		local spec = entry.Spec
		local ok, rate = pcall(spec.Rate, env)
		entry.Emitter.Rate = if ok and type(rate) == "number" then math.max(rate, 0) * state.Quality else 0
		if spec.Accel then
			local okA, accel = pcall(spec.Accel, env)
			if okA and typeof(accel) == "Vector3" then
				entry.Emitter.Acceleration = accel
			end
		end
		if spec.Tint then
			local okT, tint = pcall(spec.Tint, env)
			if okT and typeof(tint) == "Color3" then
				local last = entry.Tint
				if not last or math.abs(last.R - tint.R) + math.abs(last.G - tint.G) + math.abs(last.B - tint.B) > 0.03 then
					entry.Tint = tint
					entry.Emitter.Color = ColorSequence.new(tint)
				end
			end
		end
	end

	-- mood
	local light = lighting()
	if light and type(light.SetWorldWeather) == "function" then
		local mood = MOODS[current]
		local weight = intensity
		if current == "Heat" then
			weight *= env.Day
		end
		light.SetWorldWeather(mood, if mood then weight else 0)
	end

	-- sound layers: the weather bed while the state is up, the zone's night bed while it's night
	local weatherSound = "amb_weather_" .. current
	local want = if intensity > 0.15 and hasSound(weatherSound) then weatherSound else nil
	if want ~= state.Sound then
		state.Sound = want
		setLayer("Weather", want)
	end
	if state.NightOn then
		state.NightOn = clock.Night > 0.4
	else
		state.NightOn = clock.Night > 0.6
	end
	local nightSound = "amb_night_" .. zone
	local wantNight = if state.NightOn and hasSound(nightSound) then nightSound else nil
	if wantNight ~= state.NightSound then
		state.NightSound = wantNight
		setLayer("Night", wantNight)
	end
end

----------------------------------------------------------------------------------------------------
-- Minimap badge
----------------------------------------------------------------------------------------------------

local function disc(parent: Instance, size: number, color: Color3, position: UDim2, z: number): Frame
	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = position
	frame.Size = UDim2.fromOffset(size, size)
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.ZIndex = z
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = frame
	frame.Parent = parent
	return frame
end

local function bar(parent: Instance, w: number, h: number, color: Color3, x: number, y: number, rotation: number, z: number): Frame
	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.new(0.5, x, 0.5, y)
	frame.Size = UDim2.fromOffset(w, h)
	frame.Rotation = rotation
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.ZIndex = z
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = frame
	frame.Parent = parent
	return frame
end

local BADGE_BG = rgb(26, 18, 10)

-- A 24 px round badge: a sun (day), a low sun on a horizon (dusk / dawn) or a crescent moon (night), with a small
-- weather mark in its lower-right (rain streaks, dust bands, mist bars, ash / soul dots). Redrawn when the phase or
-- the weather changes; stops when the parent goes away.
function Weather.Badge(parent: Instance, position: UDim2?, zIndex: number?): Frame
	local z = zIndex or 10
	local root = Instance.new("Frame")
	root.Name = "WorldTimeBadge"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = position or UDim2.fromScale(0.85, 0.85)
	root.Size = UDim2.fromOffset(24, 24)
	root.BackgroundColor3 = BADGE_BG
	root.BorderSizePixel = 0
	root.ZIndex = z
	root.ClipsDescendants = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = root
	local stroke = Instance.new("UIStroke")
	stroke.Color = rgb(176, 128, 44)
	stroke.Thickness = 1
	stroke.Parent = root
	local art = Instance.new("Frame")
	art.Name = "Art"
	art.BackgroundTransparency = 1
	art.Size = UDim2.fromScale(1, 1)
	art.ZIndex = z + 1
	art.Parent = root
	root.Parent = parent

	local drawn = ""
	local function draw(phase: string, weather: string)
		art:ClearAllChildren()
		local c = UDim2.fromScale(0.5, 0.5)
		if phase == "Night" then
			disc(art, 13, rgb(226, 232, 255), c, z + 1)
			disc(art, 11, BADGE_BG, UDim2.new(0.5, 4, 0.5, -3), z + 2) -- the bite that makes the crescent
		elseif phase == "Dusk" or phase == "Dawn" then
			local sun = disc(art, 12, if phase == "Dusk" then rgb(255, 140, 70) else rgb(255, 186, 150), UDim2.new(0.5, 0, 0.5, 2), z + 1)
			sun.Name = "LowSun"
			-- the horizon hides the sun's lower half
			local ground = Instance.new("Frame")
			ground.AnchorPoint = Vector2.new(0.5, 0)
			ground.Position = UDim2.new(0.5, 0, 0.5, 2)
			ground.Size = UDim2.fromOffset(16, 8)
			ground.BackgroundColor3 = BADGE_BG
			ground.BorderSizePixel = 0
			ground.ZIndex = z + 2
			ground.Parent = art
			bar(art, 16, 1, rgb(240, 196, 92), 0, 2, 0, z + 3)
		else
			disc(art, 10, rgb(255, 210, 90), c, z + 1)
			for i = 0, 7 do
				local a = math.rad(i * 45)
				bar(art, 4, 1.5, rgb(255, 210, 90), math.cos(a) * 8, math.sin(a) * 8, i * 45, z + 1)
			end
		end
		-- the weather mark
		if weather == "Rain" then
			for i = -1, 1 do
				bar(art, 1.5, 5, rgb(150, 190, 255), 7 + i * 3, 8, 20, z + 4)
			end
		elseif weather == "Sandstorm" then
			bar(art, 9, 2, rgb(226, 182, 120), 6, 6, 0, z + 4)
			bar(art, 7, 2, rgb(226, 182, 120), 8, 9, 0, z + 4)
		elseif weather == "Mist" then
			bar(art, 9, 2, rgb(214, 218, 232), 6, 6, 0, z + 4)
			bar(art, 9, 2, rgb(214, 218, 232), 7, 9, 0, z + 4)
		elseif weather == "Heat" then
			disc(art, 6, rgb(255, 110, 60), UDim2.new(0.5, 8, 0.5, 8), z + 4)
		elseif weather == "Ash" then
			disc(art, 3, rgb(170, 170, 176), UDim2.new(0.5, 6, 0.5, 8), z + 4)
			disc(art, 3, rgb(170, 170, 176), UDim2.new(0.5, 9, 0.5, 5), z + 4)
		elseif weather == "SoulTide" then
			disc(art, 6, rgb(140, 255, 230), UDim2.new(0.5, 8, 0.5, 8), z + 4)
		elseif weather == "SeaFog" then
			bar(art, 9, 2, rgb(180, 220, 220), 6, 6, 0, z + 4)
			bar(art, 9, 2, rgb(180, 220, 220), 7, 9, 0, z + 4)
		elseif weather == "Squall" then
			for i = -1, 1 do
				bar(art, 1.5, 5, rgb(150, 210, 220), 7 + i * 3, 8, 35, z + 4)
			end
		elseif weather == "Ashfall" then
			disc(art, 3, rgb(120, 100, 96), UDim2.new(0.5, 6, 0.5, 8), z + 4)
			disc(art, 3, rgb(120, 100, 96), UDim2.new(0.5, 9, 0.5, 5), z + 4)
		elseif weather == "Brimstone" then
			disc(art, 6, rgb(255, 200, 70), UDim2.new(0.5, 8, 0.5, 8), z + 4)
		elseif weather == "Eclipse" then
			disc(art, 6, rgb(120, 80, 170), UDim2.new(0.5, 8, 0.5, 8), z + 4)
		elseif weather == "SoulStorm" then
			disc(art, 6, rgb(200, 150, 255), UDim2.new(0.5, 8, 0.5, 8), z + 4)
		elseif weather == "Snowfall" or weather == "Blizzard" then
			disc(art, 3, rgb(236, 244, 255), UDim2.new(0.5, 6, 0.5, 8), z + 4)
			disc(art, 3, rgb(236, 244, 255), UDim2.new(0.5, 9, 0.5, 5), z + 4)
			if weather == "Blizzard" then
				bar(art, 9, 2, rgb(210, 226, 244), 7, 10, 0, z + 4)
			end
		elseif weather == "Riftstorm" then
			disc(art, 6, rgb(170, 130, 255), UDim2.new(0.5, 8, 0.5, 8), z + 4)
		end
	end

	task.spawn(function()
		while root.Parent do
			local clock = Weather.Clock()
			local weather, intensity = Weather.State()
			local shown = if intensity > 0.2 then weather else "Clear"
			local key = clock.Phase .. ":" .. shown
			if key ~= drawn then
				drawn = key
				draw(clock.Phase, shown)
			end
			task.wait(1)
		end
	end)
	return root
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false

function Weather.Start()
	if started then
		return
	end
	started = true
	RunService.RenderStepped:Connect(function()
		if state.Folder then
			local ok, err = pcall(follow)
			if not ok then
				warn("[Weather] follow:", err)
			end
		end
	end)
	task.spawn(function()
		while true do
			local ok, err = pcall(update)
			if not ok then
				warn("[Weather] update:", err)
			end
			task.wait(TICK)
		end
	end)
end

return Weather
