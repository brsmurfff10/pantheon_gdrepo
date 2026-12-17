-- Skillshot cast indicators, shown to EVERYONE (enemies included) through a skillshot's wind-up: a
-- charge-up where the shot leaves from, in that champion's kit: a banded core with a white-hot heart that
-- swells through the cast, pieces of the kit orbiting in toward it (Vex's star shards, Bront's molten
-- axe-heads, Nyx's kunai, Liora's petrifying stone, Korrin's chain links and flames, Thessa's lightning,
-- Ariadne's needles, Tamamo's paper charms and foxfire, Maren's water drops), and a light pooling on the
-- floor round the caster, brightening as the cast completes and pulsing in its last moments. On the
-- release the core pops (bigger, then gone), the pieces fly out along the aim and the light flashes and
-- fades over FADE_OUT; nothing vanishes at once.
--
-- Merge abilities (Plutus' Crystal Barrage / Shatterquake, Ostra's Daybreak, Lyra's Discord, Skadi's Frost
-- Javelin) already have a hand wind-up from their kit module: they get only the core and the light. For
-- every other ability here the indicator replaces the hand wind-up that would have drawn there
-- (EffectsController skips the generic hand gather and hides a module cast's non-preview parts).
--
-- Hostile vs friendly: an enemy's indicator has a red-crowned core, a red outline and a light pushed toward
-- red; ours and our team's keep the champion's colour with a near-black outline.
--
-- Port of the Godot cast_indicators.gd / cast_meshes.gd: the procedural toon meshes become small Neon /
-- SmoothPlastic part assemblies, the ink shader a Highlight outline, the omni light a PointLight.
--
-- Server events: CastStarted starts one (Duration is the wind-up), AbilityFired releases it (a Channel holds
-- it through its shots), Interrupted / CastCancelled / Death fade it; Frost Javelin uses ChargeStarted /
-- ChargeEnded.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local AimController = require(script.Parent.AimController)

local CastIndicators = {}

local player = Players.LocalPlayer

local FADE_IN = 0.07
local FADE_OUT = 0.2
local CHARGE_SHOW = 0.1 -- a javelin tap shorter than this draws nothing
local HOSTILE = Color3.new(1, 0.12, 0.1)
local HOSTILE_INK = Color3.fromRGB(180, 0, 12)
local FRIEND_INK = Color3.fromRGB(13, 8, 23)
local SCALE = 1.7 -- the whole indicator (reads at the game camera's distance)

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

-- Palette keys: D dark, M main, L light, H hot (the only glowing band), X accent, P paper (Tamamo).
type Palette = { [string]: Color3 }
local PAL: { [string]: Palette } = {
	Vex = { T = rgb(150, 105, 255), D = rgb(46, 34, 92), M = rgb(140, 100, 235), L = rgb(205, 185, 255), H = rgb(200, 240, 255), X = rgb(120, 220, 255) },
	VexSnare = { T = rgb(255, 110, 230), D = rgb(76, 26, 92), M = rgb(225, 100, 215), L = rgb(255, 185, 245), H = rgb(255, 225, 250), X = rgb(255, 140, 230) },
	Bront = { T = rgb(255, 140, 40), D = rgb(34, 30, 32), M = rgb(78, 72, 76), L = rgb(124, 116, 118), H = rgb(255, 165, 55), X = rgb(255, 140, 50) },
	Nyx = { T = rgb(90, 255, 200), D = rgb(22, 16, 34), M = rgb(50, 66, 76), L = rgb(95, 130, 140), H = rgb(130, 255, 205), X = rgb(120, 255, 200) },
	Liora = { T = rgb(120, 240, 160), D = rgb(78, 84, 86), M = rgb(142, 146, 148), L = rgb(206, 212, 208), H = rgb(150, 255, 185), X = rgb(130, 245, 170) },
	Korrin = { T = rgb(255, 120, 30), D = rgb(150, 34, 16), M = rgb(245, 108, 30), L = rgb(255, 190, 80), H = rgb(255, 226, 120), X = rgb(70, 50, 46) },
	Thessa = { T = rgb(90, 170, 255), D = rgb(34, 50, 124), M = rgb(88, 150, 235), L = rgb(170, 220, 255), H = rgb(205, 240, 255), X = rgb(255, 255, 255) },
	Plutus = { T = rgb(80, 205, 255), D = rgb(56, 54, 130), M = rgb(80, 195, 255), L = rgb(190, 240, 255), H = rgb(225, 250, 255), X = rgb(168, 118, 248) },
	Ariadne = { T = rgb(235, 50, 80), D = rgb(110, 14, 30), M = rgb(200, 200, 216), L = rgb(240, 240, 248), H = rgb(255, 150, 165), X = rgb(225, 46, 70) },
	Tamamo = { T = rgb(70, 160, 255), D = rgb(45, 105, 235), M = rgb(110, 190, 255), L = rgb(190, 228, 255), H = rgb(200, 240, 255), X = rgb(215, 40, 30), P = rgb(246, 238, 222) },
	Skadi = { T = rgb(110, 215, 255), D = rgb(22, 44, 100), M = rgb(105, 195, 245), L = rgb(220, 244, 255), H = rgb(225, 250, 255), X = rgb(60, 150, 230) },
	Maren = { T = rgb(60, 170, 240), D = rgb(24, 60, 120), M = rgb(45, 125, 210), L = rgb(110, 205, 250), H = rgb(200, 245, 255), X = rgb(220, 245, 255) },
	Ostra = { T = rgb(255, 190, 70), D = rgb(84, 26, 62), M = rgb(255, 176, 70), L = rgb(255, 230, 175), H = rgb(255, 240, 200), X = rgb(255, 135, 165) },
	Lyra = { T = rgb(255, 60, 180), D = rgb(62, 14, 92), M = rgb(255, 46, 170), L = rgb(255, 150, 215), H = rgb(110, 240, 255), X = rgb(80, 235, 255) },
}

-- Per ability: Pal, Orbit (kit pieces circling in; alternated when several), Merge (the kit module already
-- draws a hand wind-up: core + light only), Size, Charge (hold-to-charge: ChargeStarted / ChargeEnded).
type Style = { Pal: string, Orbit: { string }?, Merge: boolean?, Size: number, Charge: boolean? }
local STYLES: { [string]: Style } = {
	PiercingBolt = { Pal = "Vex", Orbit = { "shard" }, Size = 1.0 },
	ArcaneSnare = { Pal = "VexSnare", Orbit = { "star" }, Size = 1.0 },
	AxeThrow = { Pal = "Bront", Orbit = { "axe" }, Size = 1.05 },
	NyxDagger = { Pal = "Nyx", Orbit = { "kunai" }, Size = 0.9 },
	UmbralHook = { Pal = "Nyx", Orbit = { "kunai" }, Size = 1.05 },
	Petrify = { Pal = "Liora", Orbit = { "rock" }, Size = 1.1 },
	CinderChain = { Pal = "Korrin", Orbit = { "link" }, Size = 1.0 },
	BlazeRush = { Pal = "Korrin", Orbit = { "flame" }, Size = 1.1 },
	ForkedLightning = { Pal = "Thessa", Orbit = { "bolt", "spark" }, Size = 1.1 },
	Undertow = { Pal = "Maren", Orbit = { "gem" }, Size = 1.0 },
	Reel = { Pal = "Ariadne", Orbit = { "needle" }, Size = 1.0 },
	FoxMaskCharm = { Pal = "Tamamo", Orbit = { "ofuda", "foxfire" }, Size = 1.0 },
	CrystalBarrage = { Pal = "Plutus", Merge = true, Size = 0.9 },
	Shatterquake = { Pal = "Plutus", Merge = true, Size = 1.1 },
	Daybreak = { Pal = "Ostra", Merge = true, Size = 0.9 },
	Discord = { Pal = "Lyra", Merge = true, Size = 0.85 },
	FrostJavelin = { Pal = "Skadi", Merge = true, Size = 0.8, Charge = true },
}

-- The kit pieces as small part assemblies, each facing -Z at unit scale (cast_meshes.gd's shapes, simplified).
-- C: palette key (or a Color3), Hot: Neon (the glowing band) else SmoothPlastic, Ball: a sphere.
type Bit = { Size: Vector3, At: CFrame, C: any, Hot: boolean?, Ball: boolean? }
local D45 = math.rad(45)
local PIECES: { [string]: { Bit } } = {
	-- Vex: a crystal spike, dark root, violet body, white-hot tip, with a sister shard
	shard = {
		{ Size = Vector3.new(0.3, 0.3, 0.5), At = CFrame.new(0, 0.3, 0.45) * CFrame.Angles(0, 0, D45), C = "D" },
		{ Size = Vector3.new(0.26, 0.26, 0.75), At = CFrame.new(0, 0.3, -0.1) * CFrame.Angles(0, 0, D45), C = "M" },
		{ Size = Vector3.new(0.12, 0.12, 0.4), At = CFrame.new(0, 0.3, -0.6) * CFrame.Angles(0, 0, D45), C = "H", Hot = true },
		{ Size = Vector3.new(0.16, 0.16, 0.6), At = CFrame.new(0.25, 0.3, 0.05) * CFrame.Angles(0, 0.6, D45), C = "L" },
	},
	-- Vex's snare: a four-point star mote with a hot core
	star = {
		{ Size = Vector3.new(1.4, 0.12, 0.28), At = CFrame.new(0, 0.25, 0), C = "L" },
		{ Size = Vector3.new(0.28, 0.12, 1.4), At = CFrame.new(0, 0.25, 0), C = "M" },
		{ Size = Vector3.new(0.3, 0.3, 0.3), At = CFrame.new(0, 0.35, 0), C = "H", Hot = true, Ball = true },
	},
	-- Bront: a chevron axe-head, iron with a molten cutting edge at the front
	axe = {
		{ Size = Vector3.new(0.24, 0.22, 0.85), At = CFrame.new(-0.28, 0.3, 0.05) * CFrame.Angles(0, -0.75, 0), C = "M" },
		{ Size = Vector3.new(0.24, 0.22, 0.85), At = CFrame.new(0.28, 0.3, 0.05) * CFrame.Angles(0, 0.75, 0), C = "L" },
		{ Size = Vector3.new(0.26, 0.16, 0.14), At = CFrame.new(-0.28, 0.3, 0.05) * CFrame.Angles(0, -0.75, 0) * CFrame.new(0, 0.02, -0.46), C = "H", Hot = true },
		{ Size = Vector3.new(0.26, 0.16, 0.14), At = CFrame.new(0.28, 0.3, 0.05) * CFrame.Angles(0, 0.75, 0) * CFrame.new(0, 0.02, -0.46), C = "H", Hot = true },
		{ Size = Vector3.new(0.26, 0.33, 0.26), At = CFrame.new(0, 0.32, 0.32), C = "D" },
	},
	-- Nyx: a kunai mote, a dark diamond blade with a teal core
	kunai = {
		{ Size = Vector3.new(0.3, 0.12, 0.8), At = CFrame.new(0, 0.35, 0) * CFrame.Angles(0, 0, 0), C = "M" },
		{ Size = Vector3.new(0.1, 0.1, 0.45), At = CFrame.new(0, 0.42, -0.05), C = "H", Hot = true },
		{ Size = Vector3.new(0.1, 0.1, 0.3), At = CFrame.new(0, 0.35, 0.5), C = "D" },
	},
	-- Liora: a chunk of stone with a glowing green crack
	rock = {
		{ Size = Vector3.new(0.8, 0.55, 0.7), At = CFrame.new(0, 0.28, 0) * CFrame.Angles(0, 0.3, 0.12), C = "M" },
		{ Size = Vector3.new(0.45, 0.4, 0.45), At = CFrame.new(0.05, 0.7, 0) * CFrame.Angles(0.3, 0, 0.15), C = "L" },
		{ Size = Vector3.new(0.07, 0.08, 0.55), At = CFrame.new(0.02, 0.62, 0.05) * CFrame.Angles(0, 0.5, 0), C = "H", Hot = true },
	},
	-- Korrin: a cel flame tongue, dark root, main body, white-hot tip
	flame = {
		{ Size = Vector3.new(0.8, 0.6, 0.8), At = CFrame.new(0, 0.2, 0), C = "D", Hot = true, Ball = true },
		{ Size = Vector3.new(0.55, 0.65, 0.55), At = CFrame.new(0, 0.5, 0), C = "M", Hot = true, Ball = true },
		{ Size = Vector3.new(0.3, 0.5, 0.3), At = CFrame.new(0, 0.85, 0), C = "H", Hot = true, Ball = true },
	},
	-- Korrin: a chain link lying along the lane, iron with ember-hot links
	link = {
		{ Size = Vector3.new(0.13, 0.13, 0.7), At = CFrame.new(-0.26, 0.3, 0), C = "X" },
		{ Size = Vector3.new(0.13, 0.13, 0.7), At = CFrame.new(0.26, 0.3, 0), C = "X" },
		{ Size = Vector3.new(0.52, 0.13, 0.13), At = CFrame.new(0, 0.3, -0.42), C = "H", Hot = true },
		{ Size = Vector3.new(0.52, 0.13, 0.13), At = CFrame.new(0, 0.3, 0.42), C = "H", Hot = true },
	},
	-- Thessa: a standing zig-zag of lightning, white-hot at its top
	bolt = {
		{ Size = Vector3.new(0.16, 0.55, 0.16), At = CFrame.new(0.14, 0.22, 0) * CFrame.Angles(0, 0, -0.55), C = "M", Hot = true },
		{ Size = Vector3.new(0.16, 0.55, 0.16), At = CFrame.new(0.06, 0.64, 0) * CFrame.Angles(0, 0, 0.85), C = "L", Hot = true },
		{ Size = Vector3.new(0.13, 0.6, 0.13), At = CFrame.new(-0.02, 1.08, 0) * CFrame.Angles(0, 0, -0.5), C = "H", Hot = true },
	},
	-- Thessa: a spark, a bright diamond
	spark = {
		{ Size = Vector3.new(0.36, 0.36, 0.36), At = CFrame.new(0, 0.35, 0) * CFrame.Angles(D45, 0, D45), C = "M" },
		{ Size = Vector3.new(0.3, 0.3, 0.3), At = CFrame.new(0, 0.4, 0), C = "H", Hot = true, Ball = true },
	},
	-- Maren (and the default): a cut gem mote
	gem = {
		{ Size = Vector3.new(0.42, 0.42, 0.42), At = CFrame.new(0, 0.32, 0) * CFrame.Angles(D45, 0, D45), C = "M" },
		{ Size = Vector3.new(0.22, 0.22, 0.22), At = CFrame.new(0, 0.55, 0), C = "H", Hot = true, Ball = true },
	},
	-- Ariadne: a flying needle with a crimson eye and a hot point
	needle = {
		{ Size = Vector3.new(0.1, 0.1, 1.0), At = CFrame.new(0, 0.4, 0), C = "L" },
		{ Size = Vector3.new(0.16, 0.08, 0.14), At = CFrame.new(0, 0.44, 0.42), C = "X" },
		{ Size = Vector3.new(0.06, 0.06, 0.35), At = CFrame.new(0, 0.42, -0.62), C = "H", Hot = true },
	},
	-- Tamamo: an ofuda paper charm, a vermilion band and an ink stroke
	ofuda = {
		{ Size = Vector3.new(0.52, 0.95, 0.05), At = CFrame.new(0, 0.55, 0), C = "P" },
		{ Size = Vector3.new(0.54, 0.18, 0.07), At = CFrame.new(0, 0.88, 0), C = "X" },
		{ Size = Vector3.new(0.08, 0.55, 0.075), At = CFrame.new(0, 0.5, 0), C = rgb(28, 20, 24) },
	},
}
PIECES.foxfire = PIECES.flame

type Bound = { Part: BasePart, Bit: Bit }
type Ind = {
	Caster: Model,
	Root: BasePart,
	Ability: string,
	Style: Style,
	Hostile: boolean,
	Charge: boolean,
	Model: Model,
	Core: { Bound },
	Orbits: { { Bound } },
	All: { Bound },
	Highlight: Highlight,
	LightPart: BasePart,
	Light: PointLight,
	Born: number,
	Delay: number,
	Duration: number,
	HoldUntil: number,
	OutAt: number,
	Released: boolean,
	Expires: number,
	Dir: Vector3,
}

local folder: Instance? = nil
local live: { [Model]: Ind } = {}
local fading: { Ind } = {}

-- Whether this ability draws a cast indicator (EffectsController then leaves out the hand wind-up it replaces).
function CastIndicators.Covers(abilityId: string?): boolean
	return abilityId ~= nil and STYLES[abilityId] ~= nil
end

-- The palette of an enemy's core: red crown bands round the champion's white-hot heart.
local function hostilePal(pal: Palette): Palette
	local out = table.clone(pal)
	out.M = HOSTILE
	out.L = HOSTILE:Lerp(Color3.new(1, 1, 1), 0.4)
	out.D = rgb(90, 0, 10)
	return out
end

local function newPart(model: Model, bit: Bit, pal: Palette): Bound
	local part = Instance.new("Part")
	part.Name = "CastBit"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = if bit.Hot then Enum.Material.Neon else Enum.Material.SmoothPlastic
	part.Shape = if bit.Ball then Enum.PartType.Ball else Enum.PartType.Block
	part.Color = if typeof(bit.C) == "Color3" then bit.C else (pal[bit.C] or Color3.new(1, 0, 1))
	part.Size = bit.Size
	part.Transparency = 1
	part.Parent = model
	return { Part = part, Bit = bit }
end

-- The core: a white-hot diamond heart inside a crown of six banded spikes in the champion's colour, centred
-- on the origin, about 1 across at unit scale.
local function coreBits(): { Bit }
	local bits: { Bit } = {
		{ Size = Vector3.new(0.42, 0.42, 0.42), At = CFrame.Angles(D45, 0, D45), C = "H", Hot = true },
	}
	for i = 0, 5 do
		local a = math.pi * 2 * i / 6
		local tilt = if i % 2 == 0 then 0.35 else -0.25
		table.insert(bits, {
			Size = Vector3.new(0.16, 0.16, 0.42),
			At = CFrame.Angles(0, -a, 0) * CFrame.Angles(tilt, 0, 0) * CFrame.new(0, 0, -0.36) * CFrame.Angles(0, 0, D45),
			C = if i % 2 == 0 then "M" else "L",
		})
	end
	return bits
end
local CORE_BITS = coreBits()

local function isHostile(caster: Model): boolean
	local me = player.Character
	if not me then
		return false
	end
	return caster ~= me and caster:GetAttribute("TeamId") ~= me:GetAttribute("TeamId")
end

local function aimOf(caster: Model, root: BasePart): Vector3
	if caster == player.Character then
		return AimController.GetAimDirection()
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	return if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
end

-- Where the shot leaves from: in front of the body at hand height, held a little ahead along the aim so
-- the body does not hide it from the camera above.
local function anchorOf(ind: Ind): Vector3
	local lead = ind.Dir * 0.9 * ind.Style.Size * SCALE + Vector3.new(0, 0.35, 0)
	return ind.Root.Position + ind.Dir * 1.4 + Vector3.new(0, 1.2, 0) + lead
end

local function destroy(ind: Ind)
	ind.Model:Destroy()
	ind.LightPart:Destroy()
end

local function fade(caster: Model?, released: boolean)
	local ind = caster and live[caster]
	if not ind or ind.OutAt >= 0 then
		return
	end
	ind.OutAt = os.clock()
	ind.Released = released
	live[ind.Caster] = nil
	table.insert(fading, ind)
end

local function update(ind: Ind, now: number)
	local age = now - ind.Born
	local shown = age - ind.Delay
	local p = math.clamp(age / ind.Duration, 0, 1)
	if ind.HoldUntil > 0 then
		p = 1
	end
	local fadeIn = math.clamp(shown / FADE_IN, 0, 1)
	local u = if ind.OutAt >= 0 then math.clamp((now - ind.OutAt) / FADE_OUT, 0, 1) else 0
	-- a release keeps full opacity through its pop, then fades; an interrupt just fades
	local opacity = fadeIn * (1 - (if ind.Released then u * u else u))
	local hidden = opacity <= 0.001
	for _, bound in ind.All do
		bound.Part.Transparency = if hidden then 1 else 1 - opacity
	end
	ind.Highlight.OutlineTransparency = if hidden then 1 else 1 - opacity
	if hidden then
		ind.Light.Brightness = 0
		return
	end
	if ind.Root.Parent and ind.OutAt < 0 then
		ind.Dir = aimOf(ind.Caster, ind.Root)
	end
	local at = anchorOf(ind)
	local frame = CFrame.lookAt(at, at + ind.Dir)
	local size = ind.Style.Size * SCALE
	local merge = ind.Style.Merge == true
	-- the last moments of the cast pulse: it is about to fire
	local urgent = 0
	if p > 0.72 and ind.OutAt < 0 then
		urgent = 0.5 + 0.5 * math.sin(now * 34)
	end
	-- the core swells with the cast; a release pops it bigger, then it shrinks away
	local core = (0.3 + ((if merge then 0.8 else 0.9) - 0.3) * p) * size * fadeIn * (1 + 0.12 * urgent)
	if ind.OutAt >= 0 then
		core *= if ind.Released then (1 + 0.8 * math.min(u / 0.3, 1)) * (1 - u) else (1 - u)
	end
	core = math.max(core, 0.001)
	local spin = frame * CFrame.Angles(0, now * 5, 0)
	for _, bound in ind.Core do
		bound.Part.Size = bound.Bit.Size * core
		bound.Part.CFrame = spin * CFrame.new(bound.Bit.At.Position * core) * bound.Bit.At.Rotation
	end
	-- the kit pieces orbit in toward the core; on the release they fly out along the aim and shrink
	local count = #ind.Orbits
	if count > 0 then
		local radius = (1.45 + (0.75 - 1.45) * p) * size
		local s = 0.7 * (0.55 + 0.45 * p) * size * fadeIn
		for j, bits in ind.Orbits do
			local a = now * 7.5 + (j - 1) * math.pi * 2 / count
			local pos = Vector3.new(math.cos(a) * radius, 0.18 * math.sin(a * 2 + j), math.sin(a) * radius)
			local pieceScale = s
			if ind.OutAt >= 0 then
				if ind.Released then
					pos = pos * (1 - u) + Vector3.new(0, 0, -3.5 * u)
				end
				pieceScale *= 1 - u
			end
			pieceScale = math.max(pieceScale, 0.001)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			local piece = frame * CFrame.lookAt(pos - Vector3.new(0, 0.25 * pieceScale, 0), pos - Vector3.new(0, 0.25 * pieceScale, 0) + tangent)
			for _, bound in bits do
				bound.Part.Size = bound.Bit.Size * pieceScale
				bound.Part.CFrame = piece * CFrame.new(bound.Bit.At.Position * pieceScale) * bound.Bit.At.Rotation
			end
		end
	end
	-- the light pools on the floor round the caster, brighter as the cast completes; flashes on the release
	local energy = (0.8 + 2.2 * p) * fadeIn * (1 + 0.35 * urgent)
	local reach = (4 + 3.5 * p) * ind.Style.Size
	if ind.OutAt >= 0 then
		if ind.Released then
			energy = 6 * (1 - u)
			reach *= 1 + 0.4 * (1 - u)
		else
			energy *= 1 - u
		end
	end
	ind.Light.Brightness = energy
	ind.Light.Range = math.min(reach * 1.6, 60)
	-- low over the floor, so it pools there round the caster rather than washing their body out
	ind.LightPart.CFrame = CFrame.new(at.X, Config.Arena.FloorY + 1.1, at.Z)
end

local function start(caster: Model?, abilityId: string, duration: number, primed: boolean)
	local root = caster and caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not caster or not root or not folder then
		return
	end
	fade(caster, false)
	local style = STYLES[abilityId]
	local hostile = isHostile(caster)
	local pal = PAL[style.Pal]
	local model = Instance.new("Model")
	model.Name = "CastIndicator_" .. abilityId
	local all: { Bound } = {}
	local core: { Bound } = {}
	local corePal = if hostile then hostilePal(pal) else pal
	for _, bit in CORE_BITS do
		local bound = newPart(model, bit, corePal)
		table.insert(core, bound)
		table.insert(all, bound)
	end
	local orbits: { { Bound } } = {}
	local pieces = style.Orbit
	if not style.Merge and pieces and #pieces > 0 then
		local count = if #pieces > 1 then 4 else 3
		for j = 1, count do
			local kind = pieces[(j - 1) % #pieces + 1]
			local bits: { Bound } = {}
			for _, bit in PIECES[kind] or PIECES.gem do
				local bound = newPart(model, bit, pal)
				table.insert(bits, bound)
				table.insert(all, bound)
			end
			table.insert(orbits, bits)
		end
	end
	-- the ink outline: red for an enemy's, near-black for ours
	local highlight = Instance.new("Highlight")
	highlight.FillTransparency = 1
	highlight.OutlineColor = if hostile then HOSTILE_INK else FRIEND_INK
	highlight.OutlineTransparency = 1
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Adornee = model
	highlight.Parent = model
	model.Parent = folder

	local lightPart = Instance.new("Part")
	lightPart.Name = "CastIndicatorLight"
	lightPart.Anchored = true
	lightPart.CanCollide = false
	lightPart.CanQuery = false
	lightPart.CanTouch = false
	lightPart.Transparency = 1
	lightPart.Size = Vector3.one * 0.1
	lightPart.CFrame = CFrame.new(root.Position)
	local light = Instance.new("PointLight")
	light.Color = if hostile then pal.T:Lerp(HOSTILE, 0.6) else pal.T
	light.Brightness = 0
	light.Shadows = false
	light.Parent = lightPart
	lightPart.Parent = folder

	local now = os.clock()
	local ind: Ind = {
		Caster = caster,
		Root = root,
		Ability = abilityId,
		Style = style,
		Hostile = hostile,
		Charge = style.Charge == true,
		Model = model,
		Core = core,
		Orbits = orbits,
		All = all,
		Highlight = highlight,
		LightPart = lightPart,
		Light = light,
		Born = now,
		Delay = 0,
		Duration = math.max(duration, 0.05),
		HoldUntil = 0,
		OutAt = -1,
		Released = false,
		Expires = 0,
		Dir = aimOf(caster, root),
	}
	if ind.Charge then
		ind.Delay = CHARGE_SHOW
		if primed then
			ind.Born -= ind.Duration
			ind.Delay = 0
		end
		local javelin = AbilityDefinitions[abilityId] and AbilityDefinitions[abilityId].Javelin
		ind.Expires = ind.Born + (if javelin and javelin.MaxHold then javelin.MaxHold else 5) + 1
	else
		ind.Expires = ind.Born + ind.Duration + (Config.Combat.ReleaseGrace or 0.25) + 0.6
	end
	live[caster] = ind
	update(ind, now)
end

local function release(caster: Model?, abilityId: string?)
	local ind = caster and live[caster]
	if not ind or ind.OutAt >= 0 or (abilityId ~= nil and abilityId ~= ind.Ability) then
		return
	end
	local definition = AbilityDefinitions[ind.Ability]
	local channel = definition and definition.Channel
	if channel and abilityId ~= nil then
		-- the shots go out one by one: the charge stays lit (at its brightest) until the last
		ind.HoldUntil = os.clock() + (channel.Count - 1) * channel.Interval + 0.05
		ind.Expires = ind.HoldUntil + 0.5
		return
	end
	fade(caster, true)
end

-- Reads casts, releases and interrupts; never claims an event (EffectsController calls it for every one).
function CastIndicators.OnEvent(kind: string, data)
	if not folder or typeof(data) ~= "table" then
		return
	end
	if kind == "CastStarted" then
		local style = STYLES[data.AbilityId]
		if style and not style.Charge then
			start(data.Caster, data.AbilityId, data.Duration or 0.3, false)
		end
	elseif kind == "ChargeStarted" then
		local style = STYLES[data.AbilityId]
		if style and style.Charge then
			start(data.Caster, data.AbilityId, data.ChargeTime or 1, data.Primed == true)
		end
	elseif kind == "ChargeEnded" then
		release(data.Caster, nil)
	elseif kind == "AbilityFired" then
		release(data.Caster, data.AbilityId)
	elseif kind == "Interrupted" or kind == "CastCancelled" or kind == "Death" then
		fade(data.Target, false)
	end
end

local function step()
	if next(live) == nil and #fading == 0 then
		return
	end
	local now = os.clock()
	for caster, ind in live do
		if not ind.Root.Parent or (caster:GetAttribute("Health") or 1) <= 0 then
			fade(caster, false)
		elseif now >= ind.Expires or (ind.HoldUntil > 0 and now >= ind.HoldUntil) then
			fade(caster, ind.HoldUntil > 0)
		else
			update(ind, now)
		end
	end
	for i = #fading, 1, -1 do
		local ind = fading[i]
		if now - ind.OutAt >= FADE_OUT or not ind.Model.Parent then
			table.remove(fading, i)
			destroy(ind)
		else
			update(ind, now)
		end
	end
end

function CastIndicators.Start(parent: Instance)
	folder = parent
	RunService.RenderStepped:Connect(step)
end

return CastIndicators
