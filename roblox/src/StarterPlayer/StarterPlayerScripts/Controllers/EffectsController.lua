-- Cosmetic presentation of server combat events. Nothing here affects gameplay outcomes.
-- Projectiles are simulated locally from (Origin, Direction, Speed, StartTime) so they need no
-- per-frame replication; the server's ProjectileEnded event decides where they actually stop.
-- Effects are glowing particle sprites (GlowFx); ToonFx only supplies the segmented floor rings used by
-- telegraphs. Per-champion flavour lives in THEMES.
--
-- Champion FX modules: every ModuleScript in Controllers/Champions is loaded at Start (its Start() called if
-- present) and offered each combat event through Handle(kind, data) -> boolean before the generic effects;
-- the first to return true claims the event (the generic effect is skipped). Order, as effects.gd: the
-- CastIndicators read every event first (never claiming), then Bront, Skadi, Lyra, Tamamo, Khepri, then
-- Mammon and Plutus (Controllers/), then the rest of the folder (Ostra, Ariadne, Oren, ...) by name. A
-- module that fails to load or errors in Handle is warned about and skipped; it never takes the client down.
-- Aim previews (lanes, arrows, cones, area outlines, a module's Preview parts) show only to the caster's own
-- team (SeesCastPreview); cast bars, hand wind-ups and cast indicators show to everyone.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local HighlightController = require(script.Parent.HighlightController)
local AimController = require(script.Parent.AimController)
local DashController = require(script.Parent.DashController)
local AbilityController = require(script.Parent.AbilityController)
local ToonFx = require(script.Parent.ToonFx)
local GlowFx = require(script.Parent.GlowFx)
local NyxDaggerFx = require(script.Parent.NyxDaggerFx)
local NightfallFx = require(script.Parent.NightfallFx)
local VexFx = require(script.Parent.VexFx)
local LioraFx = require(script.Parent.LioraFx)
local KorrinFx = require(script.Parent.KorrinFx)
local ThessaFx = require(script.Parent.ThessaFx)
local MarenFx = require(script.Parent.MarenFx)
-- Mammon's and Plutus' kits draw their own events (see MammonFx.Handle, PlutusFx.Handle) ahead of the
-- generic effects.
local MammonFx = require(script.Parent.MammonFx)
local PlutusFx = require(script.Parent.PlutusFx)
-- Skillshot cast indicators: a charge-up at the caster's hand, shown to everyone.
local CastIndicators = require(script.Parent.CastIndicators)

-- Vex's projectiles and the VexFx style each uses (casts use the same kinds).
local VEX_PROJECTILES = { VexShard = "Star", PiercingBolt = "Lance", ArcaneSnare = "Snare" }

-- The champion styles are used only when their meshes loaded (see MeshLibrary); otherwise those
-- abilities fall back to the generic glow effects.
local function vexStyle(abilityId: string?): string?
	return if VexFx.Ready and abilityId then VEX_PROJECTILES[abilityId] else nil
end

-- Liora's projectiles and the LioraFx style each uses (casts use the same kinds).
local LIORA_PROJECTILES = { VenomDart = "Orb", Petrify = "Arrow" }
local function lioraStyle(abilityId: string?): string?
	return if LioraFx.Ready and abilityId then LIORA_PROJECTILES[abilityId] else nil
end

-- Korrin's wind-ups with their own KorrinFx cast (drawn on top of the usual telegraph).
local KORRIN_CASTS = { SearingHaymaker = "Haymaker", CinderChain = "Chain", Eruption = "Eruption", BlazeRush = "Rush" }
local function korrinCast(abilityId: string?): string?
	return if KorrinFx.Ready and abilityId then KORRIN_CASTS[abilityId] else nil
end
-- Kindling Guard stances in progress, by caster.
local guards: { [Model]: KorrinFx.Guard } = {}

-- Thessa's projectiles (by ability; her forks by the projectile's Style) and wind-ups.
local THESSA_PROJECTILES = { SparkBolt = "Spark", ForkedLightning = "Heavy" }
local THESSA_CASTS = { ForkedLightning = "Fork" }
local function thessaStyle(abilityId: string?, style: string?): string?
	if not ThessaFx.Ready or not abilityId or not THESSA_PROJECTILES[abilityId] then
		return nil
	end
	return if style == "Fork" then "Fork" else THESSA_PROJECTILES[abilityId]
end

-- Maren's projectile and wind-ups (her wind-ups draw their own hand gather).
local MAREN_PROJECTILES = { TideOrb = true }
local MAREN_CASTS = { TideOrb = "Orb", Undertow = "Undertow", HighTide = "Tide" }
local function marenStyle(abilityId: string?): boolean
	return MarenFx.Ready and abilityId ~= nil and MAREN_PROJECTILES[abilityId] == true
end

-- Abilities with their own dedicated projectile effect (no explosion on hit).
local DAGGER_ABILITIES = { NyxDagger = true, ShadowBlades = true, UmbralHook = true }
local function daggerStyle(abilityId: string?): boolean
	return NyxDaggerFx.Ready and abilityId ~= nil and DAGGER_ABILITIES[abilityId] == true
end
-- Hooks also draw a tether from the caster to the blade, and to the anchor while pulling.
local HOOK_ABILITIES = { UmbralHook = true }
local TETHER_TEXTURE = "rbxassetid://79626073838039"

local CombatEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("CombatEvent")

local EffectsController = {}

local player = Players.LocalPlayer
local effectsFolder: Folder
local playerGui: PlayerGui

-- Exactly one of Glow, Dagger, Vex, Liora, Korrin, Thessa or Maren is set.
type VisualProjectile = {
	Glow: GlowFx.Projectile?,
	Dagger: NyxDaggerFx.Handle?,
	Vex: VexFx.Handle?,
	Liora: LioraFx.Handle?,
	Korrin: KorrinFx.Handle?,
	Thessa: ThessaFx.Handle?,
	Maren: MarenFx.Handle?,
	Tether: { Instance }?, -- hook tether pieces, removed when the projectile ends
	AbilityId: string?,
	Owner: Model?,
	Origin: Vector3,
	Direction: Vector3,
	Speed: number,
	Range: number,
	StartTime: number,
}
local projectiles: { [number]: VisualProjectile } = {}

-- Telegraphs follow their caster during the wind-up. Casts aim where the cursor is when they
-- finish (late aim), so lines and cones turn with the caster's live facing, and the caster's own
-- ground-area marker follows their cursor. Each part has an offset relative to the floor frame
-- returned by Locate. Update animates anything that depends on cast progress (0..1); Extras are
-- destroyed with the telegraph; OnRemove runs whenever it is removed; OnComplete runs only when
-- the cast runs to its end (not when it is interrupted).
type TelegraphPart = { Part: BasePart, Offset: CFrame }
type Telegraph = {
	Parts: { TelegraphPart },
	Root: BasePart,
	Locate: () -> CFrame,
	StartsAt: number,
	EndsAt: number,
	Extras: { Instance }?,
	Update: ((progress: number, frame: CFrame) -> ())?,
	OnRemove: (() -> ())?,
	OnComplete: (() -> ())?,
}
local telegraphs: { Telegraph } = {}
-- A zone shows either Nyx's fog pool (Pool) or the generic dome and aura (Parts, Aura).
local zones: { [number]: { Parts: { Instance }, Aura: GlowFx.Persistent?, Pool: NightfallFx.Pool? } } = {}

local FLOOR_LAYER = {
	Marker = 0.05,
	Telegraph = 0.07,
	Fill = 0.09,
}

local COLORS = {
	DamageDealt = Color3.fromRGB(255, 236, 140),
	DamageTaken = Color3.fromRGB(255, 90, 90),
	Absorbed = Color3.fromRGB(150, 210, 255),
	Heal = Color3.fromRGB(120, 240, 140),
	Status = Color3.fromRGB(255, 200, 90),
	Neutral = Color3.fromRGB(235, 235, 245),
	Fizzle = Color3.fromRGB(150, 150, 160),
}

-- Per-champion flavour: Smoke tints the smoke in every glow effect; Dusty adds kicked-up dust to
-- melee swings (earthy champions).
type Theme = { Smoke: Color3, Dusty: boolean? }
local THEMES: { [string]: Theme } = {
	Vex = { Smoke = Color3.fromRGB(70, 45, 120) },
	Bront = { Smoke = Color3.fromRGB(125, 100, 72), Dusty = true },
	Nyx = { Smoke = Color3.fromRGB(40, 26, 62) },
	Liora = { Smoke = Color3.fromRGB(70, 96, 84) },
	Korrin = { Smoke = Color3.fromRGB(70, 50, 42), Dusty = true },
	Thessa = { Smoke = Color3.fromRGB(46, 50, 76) },
}
local DEFAULT_THEME: Theme = { Smoke = Color3.fromRGB(90, 90, 100) }

local abilityThemes: { [string]: Theme } = {}
for championId, champion in ChampionDefinitions do
	local theme = THEMES[championId]
	if theme then
		for _, abilityId in champion.Abilities do
			abilityThemes[abilityId] = theme
		end
	end
end

local function themeFor(abilityId: string?): Theme
	return abilityId and abilityThemes[abilityId] or DEFAULT_THEME
end

local function cosmeticPart(props): Part
	return ToonFx.Part(props)
end

local function floorPoint(position: Vector3, layer: number): Vector3
	return Vector3.new(position.X, Config.Arena.FloorY + layer, position.Z)
end

local function destroyTelegraph(telegraph: Telegraph)
	for _, entry in telegraph.Parts do
		entry.Part:Destroy()
	end
	if telegraph.Extras then
		for _, instance in telegraph.Extras do
			instance:Destroy()
		end
	end
	if telegraph.OnRemove then
		telegraph.OnRemove()
	end
end

local function clearTelegraphs(caster: Model)
	for i = #telegraphs, 1, -1 do
		if telegraphs[i].Root:IsDescendantOf(caster) then
			destroyTelegraph(telegraphs[i])
			table.remove(telegraphs, i)
		end
	end
end

local function disk(position: Vector3, radius: number, color: Color3, transparency: number, layer: number): Part
	return cosmeticPart({
		Name = "Disk",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(floorPoint(position, layer)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = color,
		Transparency = transparency,
	})
end

-- Thin circular outline built from short segments (parts cannot be hollow).
local function outline(position: Vector3, radius: number, color: Color3, lifetime: number)
	local count = math.clamp(math.floor(radius * 4), 16, 40)
	local parts = ToonFx.NewRing(count, color, 0.1)
	ToonFx.PlaceRing(parts, floorPoint(position, FLOOR_LAYER.Marker), radius, 0.35)
	for _, part in parts do
		Debris:AddItem(part, lifetime)
	end
end

-- Fan of thin blades approximating a cone. Offsets are relative to a frame at the cone's apex
-- looking along its direction.
local function coneBlades(range: number, angle: number, color: Color3, transparency: number): { TelegraphPart }
	local count = math.max(math.ceil(angle / 9), 2) + 1
	local blades = {}
	for i = 0, count - 1 do
		local yaw = math.rad(-angle / 2 + angle * i / (count - 1))
		local edge = i == 0 or i == count - 1
		local part = cosmeticPart({
			Name = "ConeBlade",
			Size = Vector3.new(if edge then 0.3 else 0.2, 0.05, range),
			Color = color,
			Transparency = if edge then transparency * 0.5 else transparency,
		})
		table.insert(blades, { Part = part, Offset = CFrame.Angles(0, -yaw, 0) * CFrame.new(0, 0, -range / 2) })
	end
	return blades
end

local function floorFrame(position: Vector3, direction: Vector3, layer: number): CFrame
	local base = floorPoint(position, layer)
	return CFrame.lookAt(base, base + direction)
end

local function floatingText(model: Model, text: string, color: Color3, scale: number)
	local adornee = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
	if not adornee then
		return
	end
	local billboard = Instance.new("BillboardGui")
	billboard.Adornee = adornee :: BasePart
	billboard.AlwaysOnTop = true
	billboard.Size = UDim2.fromOffset(120 * scale, 34 * scale)
	billboard.StudsOffset = Vector3.new((math.random() - 0.5) * 2, 2.2, 0)
	billboard.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.25
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.Parent = billboard
	billboard.ResetOnSpawn = false
	billboard.Parent = playerGui -- BillboardGuis do not render inside a ScreenGui

	-- Cartoon pop: the text starts oversized and snaps down to size before it rises away.
	local uiScale = Instance.new("UIScale")
	uiScale.Scale = 1.6
	uiScale.Parent = label
	TweenService:Create(uiScale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	local info = TweenInfo.new(0.75, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(billboard, info, { StudsOffset = billboard.StudsOffset + Vector3.new(0, 2.5, 0) }):Play()
	TweenService:Create(label, TweenInfo.new(0.75, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	Debris:AddItem(billboard, 0.8)
end

local function flash(model: Model, color: Color3)
	HighlightController.Flash(model, color)
end

local function abilityColor(abilityId: string?): Color3
	local definition = abilityId and AbilityDefinitions[abilityId]
	return if definition then definition.Color else COLORS.Neutral
end

local handlers: { [string]: (any) -> () } = {}

-- CombatFeelController draws its own damage/heal numbers and turns these off.
local damageNumbers = true
function EffectsController.SetDamageNumbers(on: boolean)
	damageNumbers = on
end

-- Champion FX modules (Controllers/Champions), loaded at Start: name -> module, and the two offer lists.
type ChampionEntry = { Name: string, Module: any }
local championModules: { [string]: any } = {}
local championsFirst: { ChampionEntry } = {}
local championsAfter: { ChampionEntry } = {}
local championErrors: { [string]: boolean } = {}

-- Where a combatant is aiming, on the floor plane. Our own character's body turns toward the cursor
-- through a physics constraint and trails it slightly, so our own telegraphs follow the cursor
-- direction itself (AimController) and track the mouse exactly; anyone else's follow their facing.
local function flatFacing(root: BasePart): Vector3
	local character = player.Character
	if character and root.Parent == character then
		return AimController.GetAimDirection()
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	return if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
end

local function castProgress(telegraph: Telegraph): number
	local span = telegraph.EndsAt - telegraph.StartsAt
	return if span > 0 then math.clamp((os.clock() - telegraph.StartsAt) / span, 0, 1) else 1
end

local function placeTelegraph(telegraph: Telegraph)
	local frame = telegraph.Locate()
	for _, entry in telegraph.Parts do
		entry.Part.CFrame = frame * entry.Offset
	end
	if telegraph.Update then
		telegraph.Update(castProgress(telegraph), frame)
	end
end

-- Registers a telegraph and places it immediately so it never shows a frame at the origin.
local function addTelegraph(telegraph: Telegraph)
	table.insert(telegraphs, telegraph)
	placeTelegraph(telegraph)
end

-- Whether this client sees `caster`'s cast previews (lanes, arrows, cones, area outlines): our own and our
-- teammates' casts only. Champion modules call it too.
function EffectsController.SeesCastPreview(caster: Instance?): boolean
	local me = player.Character
	if not caster or not me then
		return false
	end
	return caster == me or (me:GetAttribute("TeamId") ~= nil and caster:GetAttribute("TeamId") == me:GetAttribute("TeamId"))
end

-- Hides a module cast's piece for good: its parts (whatever transparency the module animates) and any
-- emitters, lights, beams and trails on it.
local function hideCastPiece(instance: Instance)
	local function hide(item: Instance)
		if item:IsA("BasePart") then
			item.LocalTransparencyModifier = 1
		elseif item:IsA("ParticleEmitter") or item:IsA("Light") or item:IsA("Beam") or item:IsA("Trail") then
			(item :: any).Enabled = false
		end
	end
	hide(instance)
	for _, item in instance:GetDescendants() do
		hide(item)
	end
end

local function facingLocator(root: BasePart): () -> CFrame
	return function()
		return floorFrame(root.Position, flatFacing(root), FLOOR_LAYER.Telegraph)
	end
end

local function handPoint(root: BasePart): Vector3
	return root.Position + flatFacing(root) * 1.7 + Vector3.new(0, 0.3, 0)
end

-- Cast bar shown above the health bar of anyone who is casting, visible to everyone.
local function castBar(caster: Model, label: string, color: Color3): (BillboardGui?, Frame?)
	local adornee = caster:FindFirstChild("Head") or caster:FindFirstChild("HumanoidRootPart")
	if not adornee then
		return nil, nil
	end
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "CastBar"
	billboard.Adornee = adornee :: BasePart
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.ResetOnSpawn = false
	billboard.Size = UDim2.fromOffset(110, 22)
	billboard.StudsOffset = Vector3.new(0, 2.6, 0) -- same anchor as the health bar
	billboard.SizeOffset = Vector2.new(0, 1.45) -- shifted up by its own height: just above it

	local name = Instance.new("TextLabel")
	name.BackgroundTransparency = 1
	name.Size = UDim2.new(1, 0, 0, 12)
	name.Font = Enum.Font.GothamBlack
	name.TextSize = 12
	name.Text = label
	name.TextColor3 = ToonFx.Lighten(color, 0.6)
	name.TextStrokeTransparency = 0.2
	name.Parent = billboard

	local back = Instance.new("Frame")
	back.Position = UDim2.fromOffset(8, 13)
	back.Size = UDim2.new(1, -16, 0, 7)
	back.BackgroundColor3 = Color3.fromRGB(24, 22, 32)
	back.BorderSizePixel = 0
	back.Parent = billboard
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = back
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Parent = back

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Parent = back
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = fill

	billboard.Parent = playerGui
	return billboard, fill
end

-- Universal wind-up shown for every cast with a cast time, to everyone: a ring that closes in on
-- the caster as the cast completes, energy gathering at their hand with orbiting shards, and a
-- cast bar. When the cast completes the energy pops.
-- withGather = false for abilities that draw their own hand wind-up (the dagger).
local function castIndicator(caster: Model, root: BasePart, definition, duration: number, withGather: boolean)
	local color = definition.Color
	local ring = ToonFx.NewRing(16, color, 0.15)
	local gather = if withGather then GlowFx.NewGather(color, handPoint(root)) else nil
	local billboard, fill = castBar(caster, definition.DisplayName or definition.Id, color)

	local extras: { Instance } = if gather then { gather.Part } else {}
	for _, part in ring do
		table.insert(extras, part)
	end
	if billboard then
		table.insert(extras, billboard)
	end

	local now = os.clock()
	addTelegraph({
		Parts = {},
		Root = root,
		Locate = facingLocator(root),
		StartsAt = now,
		EndsAt = now + duration,
		Extras = extras,
		Update = function(progress: number)
			ToonFx.PlaceRing(ring, floorPoint(root.Position, FLOOR_LAYER.Marker), 4.5 - 3 * progress, 0.25 + 0.4 * progress, os.clock() * 1.5)
			if gather then
				GlowFx.UpdateGather(gather, handPoint(root), progress)
			end
			if fill then
				fill.Size = UDim2.fromScale(progress, 1)
			end
		end,
		OnComplete = function()
			if gather and root.Parent then
				GlowFx.Impact(handPoint(root), color, 0.4, themeFor(definition.Id).Smoke)
			end
		end,
	})
end

-- Long danger line for telegraphed projectiles and charges: outlined lane whose fill races to the
-- far end as the cast completes. locate defaults to following the caster's facing.
local function lineTelegraph(root: BasePart, length: number, width: number, color: Color3, duration: number, locate: (() -> CFrame)?)
	local base = cosmeticPart({ Name = "LineBase", Size = Vector3.new(width, 0.05, length), Color = color, Transparency = 0.82 })
	local left = cosmeticPart({ Name = "LineRail", Size = Vector3.new(0.18, 0.05, length), Color = color, Transparency = 0.15 })
	local right = cosmeticPart({ Name = "LineRail", Size = Vector3.new(0.18, 0.05, length), Color = color, Transparency = 0.15 })
	local fill = cosmeticPart({ Name = "LineFill", Size = Vector3.new(width - 0.3, 0.05, 0.05), Color = color, Transparency = 0.45 })
	local now = os.clock()
	addTelegraph({
		Parts = {
			{ Part = base, Offset = CFrame.new(0, 0, -length / 2) },
			{ Part = left, Offset = CFrame.new(-width / 2, 0.01, -length / 2) },
			{ Part = right, Offset = CFrame.new(width / 2, 0.01, -length / 2) },
		},
		Extras = { fill },
		Root = root,
		Locate = locate or facingLocator(root),
		StartsAt = now,
		EndsAt = now + duration,
		Update = function(progress: number, frame: CFrame)
			local filled = math.max(length * progress, 0.05)
			fill.Size = Vector3.new(width - 0.3, 0.05, filled)
			fill.CFrame = frame * CFrame.new(0, 0.02, -filled / 2)
		end,
	})
end

-- Short chevron arrow for quick projectiles; chevrons light up one by one as the cast completes.
local function arrowTelegraph(root: BasePart, definition, duration: number)
	local color = definition.Color
	local parts: { TelegraphPart } = {}
	local chevrons: { { BasePart } } = {}
	for k, distance in { 2.5, 4, 5.5 } do
		local arms = {}
		for _, side in { -1, 1 } do
			local arm = cosmeticPart({ Name = "Chevron", Size = Vector3.new(0.3, 0.05, 1.3), Color = color, Transparency = 0.75 })
			table.insert(parts, {
				Part = arm,
				Offset = CFrame.new(0, 0, -distance) * CFrame.Angles(0, side * math.rad(40), 0) * CFrame.new(0, 0, 0.6),
			})
			table.insert(arms, arm)
		end
		chevrons[k] = arms
	end
	local now = os.clock()
	addTelegraph({
		Parts = parts,
		Root = root,
		Locate = facingLocator(root),
		StartsAt = now,
		EndsAt = now + duration,
		Update = function(progress: number)
			for k, arms in chevrons do
				local lit = progress >= (k - 1) / #chevrons
				for _, arm in arms do
					arm.Transparency = if lit then 0.1 else 0.75
				end
			end
		end,
	})
end

-- Cone outline with a wavefront arc that sweeps out to full range as the cast completes.
local function coneTelegraph(root: BasePart, definition, duration: number)
	local cone = definition.Cone
	local color = definition.Color
	local count = math.max(math.ceil(cone.Angle / 8), 4)
	local step = math.rad(cone.Angle) / count
	local front = {}
	for i = 1, count do
		front[i] = cosmeticPart({ Name = "ConeFront", Color = ToonFx.Lighten(color, 0.3), Transparency = 0.2, Size = Vector3.one * 0.05 })
	end
	local now = os.clock()
	addTelegraph({
		Parts = coneBlades(cone.Range, cone.Angle, color, if definition.Telegraph then 0.6 else 0.78),
		Extras = front,
		Root = root,
		Locate = facingLocator(root),
		StartsAt = now,
		EndsAt = now + duration,
		Update = function(progress: number, frame: CFrame)
			local radius = math.max(cone.Range * progress, 0.3)
			for i, part in front do
				local yaw = -math.rad(cone.Angle) / 2 + step * (i - 0.5)
				part.Size = Vector3.new(radius * step * 1.15, 0.05, 0.35)
				part.CFrame = frame * CFrame.Angles(0, -yaw, 0) * CFrame.new(0, 0.02, -radius)
			end
		end,
	})
end

-- Caster-only preview of a ground-targeted area that follows their cursor (clamped to range, or
-- held at exactly that range with FixedRange); everyone sees the strike warnings (AreaMarked /
-- AreaTelegraph) once the cast is released.
local function areaPreview(root: BasePart, definition, duration: number)
	local range = definition.Range or math.huge
	local radius = definition.Area.Radius
	local color = definition.Color
	local marker = disk(Vector3.zero, radius, color, 0.78, 0)
	local fill = disk(Vector3.zero, 0.05, color, 0.5, 0)
	local now = os.clock()
	addTelegraph({
		Parts = { { Part = marker, Offset = CFrame.Angles(0, 0, math.rad(90)) } },
		Extras = { fill },
		Root = root,
		Locate = function()
			local aim = AimController.GetAimPoint() or root.Position
			local offset = Vector3.new(aim.X - root.Position.X, 0, aim.Z - root.Position.Z)
			if definition.FixedRange then
				offset = (if offset.Magnitude > 0.01 then offset.Unit else flatFacing(root)) * range
			elseif offset.Magnitude > range then
				offset = offset.Unit * range
			end
			return CFrame.new(floorPoint(root.Position + offset, FLOOR_LAYER.Marker))
		end,
		StartsAt = now,
		EndsAt = now + duration,
		Update = function(progress: number, frame: CFrame)
			local size = math.max(radius * 2 * progress, 0.05)
			fill.Size = Vector3.new(0.05, size, size)
			fill.CFrame = frame * CFrame.new(0, 0.02, 0) * CFrame.Angles(0, 0, math.rad(90))
		end,
	})
end

-- AbilityPreview (Controllers/AbilityPreview) draws the local hero's own impact areas while it is on; the
-- caster-only previews here then stand aside so the two never stack (teammates still see these).
local abilityPreview: any = nil
local function ownPreviewOn(): boolean
	if abilityPreview == nil then
		local ok, mod = pcall(require, script.Parent:FindFirstChild("AbilityPreview") :: ModuleScript)
		abilityPreview = if ok and mod then mod else false
	end
	return abilityPreview ~= false and abilityPreview.Enabled()
end

-- While an AimOnHold key is held (or a Toggle shuffle runs): where the ground area will land, at the
-- cursor (within Range), shown to the caster only until AimEnded.
local aimPreviews: { [string]: Telegraph } = {}
local function startAimPreview(slot: string, definition)
	if ownPreviewOn() then
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local leap = definition.Dash and definition.Dash.Leap
	if not root or not (definition.Area or leap) or aimPreviews[slot] then
		return
	end
	-- a ground area at its Range, or a leap's landing circle at its dash distance
	local range = definition.Range or (definition.Dash and definition.Dash.Distance) or math.huge
	local radius = if definition.Area then definition.Area.Radius else leap.Radius
	local marker = disk(Vector3.zero, radius, definition.Color, 0.7, 0)
	local edge = disk(Vector3.zero, radius, definition.Color, 0.35, 0)
	local now = os.clock()
	local telegraph: Telegraph = {
		Parts = { { Part = marker, Offset = CFrame.Angles(0, 0, math.rad(90)) } },
		Extras = { edge },
		Root = root,
		Locate = function()
			local aim = AimController.GetAimPoint() or root.Position
			local offset = Vector3.new(aim.X - root.Position.X, 0, aim.Z - root.Position.Z)
			if offset.Magnitude > range then
				offset = offset.Unit * range
			end
			return CFrame.new(floorPoint(root.Position + offset, FLOOR_LAYER.Marker))
		end,
		StartsAt = now,
		EndsAt = math.huge,
		Update = function(_, frame: CFrame)
			-- a brighter rim just inside the edge, breathing
			local pulse = 0.94 + 0.04 * math.sin(os.clock() * 6)
			edge.Size = Vector3.new(0.05, radius * 2 * pulse, radius * 2 * pulse)
			edge.Transparency = 0.45
			edge.CFrame = frame * CFrame.new(0, -0.01, 0) * CFrame.Angles(0, 0, math.rad(90))
		end,
	}
	aimPreviews[slot] = telegraph
	addTelegraph(telegraph)
end

local function endAimPreview(slot: string)
	local telegraph = aimPreviews[slot]
	if telegraph then
		aimPreviews[slot] = nil
		telegraph.EndsAt = 0
	end
end

-- Self-centred zones (Nightfall): an outline of the zone around the caster, filling in as the
-- cast completes. Shown to everyone, since the zone will land wherever the caster stands.
local function selfAreaTelegraph(root: BasePart, definition, radius: number, duration: number)
	local color = definition.Color
	local rim = ToonFx.NewRing(math.clamp(math.floor(radius * 3), 20, 40), ToonFx.Lighten(color, 0.3), 0.15)
	local fill = disk(Vector3.zero, 0.05, color, 0.55, 0)
	local extras: { Instance } = { fill }
	for _, part in rim do
		table.insert(extras, part)
	end
	local now = os.clock()
	addTelegraph({
		Parts = {},
		Extras = extras,
		Root = root,
		Locate = function()
			return CFrame.new(floorPoint(root.Position, FLOOR_LAYER.Marker))
		end,
		StartsAt = now,
		EndsAt = now + duration,
		Update = function(progress: number, frame: CFrame)
			ToonFx.PlaceRing(rim, frame.Position, radius, 0.35)
			local size = math.max(radius * 2 * progress, 0.05)
			fill.Size = Vector3.new(0.05, size, size)
			fill.CFrame = frame * CFrame.new(0, 0.02, 0) * CFrame.Angles(0, 0, math.rad(90))
		end,
	})
end

-- A telegraph that only runs a module cast ({Parts, Update, Preview?}) over the wind-up. ownHand:
-- CastIndicators draws this ability's hand charge-up, so only the module's floor preview parts (its Preview
-- list) are kept. A module's Preview parts are cast previews: hidden from enemies.
local function moduleCast(root: BasePart, cast, duration: number, ownHand: boolean)
	local keep: { Instance } = cast.Preview or {}
	if ownHand then
		for _, part in cast.Parts do
			if not table.find(keep, part) then
				hideCastPiece(part)
			end
		end
	end
	if not EffectsController.SeesCastPreview(root.Parent) then
		for _, part in keep do
			hideCastPiece(part)
		end
	end
	local now = os.clock()
	addTelegraph({
		Parts = {},
		Extras = cast.Parts,
		Root = root,
		Locate = facingLocator(root),
		StartsAt = now,
		EndsAt = now + duration,
		Update = function(progress: number)
			cast.Update(progress, root, flatFacing(root))
		end,
	})
end

function handlers.CastStarted(data)
	local definition = AbilityDefinitions[data.AbilityId]
	local caster: Model? = data.Caster
	local root = caster and caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not definition or not caster or not root then
		return
	end
	local duration = data.Duration
	local vexKind = vexStyle(data.AbilityId)
	local lioraKind = lioraStyle(data.AbilityId)
	local korrinKind = korrinCast(data.AbilityId)
	local thessaKind = if ThessaFx.Ready then THESSA_CASTS[data.AbilityId] else nil
	local marenKind = if MarenFx.Ready then MAREN_CASTS[data.AbilityId] else nil
	-- these draw their own hand wind-up
	local dagger = daggerStyle(data.AbilityId) or vexKind ~= nil or lioraKind ~= nil
	-- skillshots whose hand charge-up CastIndicators draws skip the generic hand gather (it would stack)
	local ownHand = CastIndicators.Covers(data.AbilityId)
	-- Combo swings are too quick and frequent for the full cast indicator; their cone telegraph is
	-- enough.
	if not definition.Combo then
		castIndicator(caster, root, definition, duration, not ownHand and not dagger and korrinKind == nil and thessaKind == nil and marenKind == nil)
	end
	if data.Cone then
		-- This cast's cone (a combo step may differ from the base definition).
		definition = setmetatable({ Cone = data.Cone }, { __index = definition })
	end

	if thessaKind then
		moduleCast(root, ThessaFx.NewCast(thessaKind), duration, ownHand)
	end
	if marenKind then
		moduleCast(root, MarenFx.NewCast(marenKind, Config.Arena.FloorY), duration, ownHand)
	end
	if korrinKind then
		moduleCast(root, KorrinFx.NewCast(korrinKind, definition.Area and definition.Area.Radius, Config.Arena.FloorY), duration, ownHand)
	end

	-- Aim previews (lanes, arrows, cones, self-area outlines) only for our own and our teammates' casts;
	-- the cast indicator above and the module wind-ups' body effects show to everyone.
	local preview = EffectsController.SeesCastPreview(caster)
	-- our own cast: AbilityPreview draws the lane / cone / area (module wind-ups below still play)
	if caster == player.Character and ownPreviewOn() then
		preview = false
	end
	if vexKind then
		-- lanes start 1 stud in front of the caster and reach the ability's full range
		moduleCast(root, VexFx.NewCast(vexKind, Config.Arena.FloorY, definition.Projectile.Range - 1), duration, ownHand)
	elseif lioraKind then
		if definition.Telegraph and preview then
			local projectile = definition.Projectile
			lineTelegraph(root, projectile.Range, projectile.Radius * 2 + 0.6, definition.Color, duration)
		end
		moduleCast(root, LioraFx.NewCast(lioraKind), duration, ownHand)
	elseif dagger then
		-- The dagger's own telegraph: floor lane with an advancing fill, glints into the hand, the
		-- blade forming there.
		moduleCast(root, NyxDaggerFx.NewCast(Config.Arena.FloorY, definition.Projectile.Range - 1), duration, ownHand)
	elseif not preview then
		return -- an enemy's cast: no lane, arrow, cone or area outline
	elseif definition.Dash and definition.Telegraph then
		-- A braced charge: its lane turns with the caster's aim until the charge goes.
		local width = (Config.Combat.CharacterRadius + Config.Combat.HitboxRadius) * 2
		lineTelegraph(root, definition.Dash.Distance, width, definition.Color, duration)
	elseif definition.Projectile then
		if definition.Telegraph then
			local projectile = definition.Projectile
			lineTelegraph(root, projectile.Range, projectile.Radius * 2 + 0.6, definition.Color, duration)
		else
			arrowTelegraph(root, definition, duration)
		end
	elseif definition.Cone and not definition.Combo then
		-- Combo swings (Nyx's stabs and cleave) show only their blade and slash effects.
		coneTelegraph(root, definition, duration)
	elseif definition.Targeting == "GroundArea" and definition.Area and caster == player.Character then
		areaPreview(root, definition, duration)
	elseif definition.Targeting == "Barrier" and definition.Barrier and definition.Barrier.Radius and caster == player.Character then
		-- Riptide Bubble lands at the cursor: show where.
		areaPreview(root, setmetatable({ Area = { Radius = definition.Barrier.Radius } }, { __index = definition }), duration)
	elseif definition.Targeting == "SelfArea" and definition.Zone then
		selfAreaTelegraph(root, definition, definition.Zone.Radius, duration)
	elseif definition.Targeting == "SelfArea" and definition.CleanseAllies then
		-- High Tide: the caster's team sees how far the tide will reach.
		selfAreaTelegraph(root, definition, definition.Area.Radius, duration)
	end
end

-- Melee swing / cleave: energy sweeping across the cone that was hit. Nyx's combo uses her 3D
-- blade instead: two stabs from alternating hands, then a sweeping cleave.
-- Roots of the combatants in a list from a server event (those still in the world).
local function rootsOf(models: { Model }?): { BasePart }
	local roots = {}
	for _, model in models or {} do
		local root = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			table.insert(roots, root)
		end
	end
	return roots
end

function handlers.ConeStrike(data)
	if data.AbilityId == "Undertow" and MarenFx.Ready then
		local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
		if casterRoot then
			MarenFx.Undertow(casterRoot, data.Direction, data.Range, data.Angle, rootsOf(data.Hits), rootsOf(data.Healed), Config.Arena.FloorY)
		end
		return
	end
	if data.AbilityId == "KorrinJab" and KorrinFx.Ready then
		local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
		local hits = {}
		for _, target in data.Hits or {} do
			local root = target and target:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root then
				table.insert(hits, root)
			end
		end
		if casterRoot then
			KorrinFx.Swing(casterRoot, data.Direction, data.Range, data.ComboStep or 1, hits)
		end
		return
	end
	if data.AbilityId == "ShadeCombo" and NyxDaggerFx.Ready then
		-- The swing stays attached to Nyx as she moves.
		local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
		if casterRoot then
			if data.ComboStep == 3 then
				NyxDaggerFx.Cleave(casterRoot, data.Direction, data.Range, data.Angle)
			else
				NyxDaggerFx.Stab(casterRoot, data.Direction, data.Range, if data.ComboStep == 2 then -1 else 1)
			end
		end
		for _, target in data.Hits or {} do
			local root = target and target:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root then
				NyxDaggerFx.HitImpact(root.Position, root.Position - data.Origin)
			end
		end
		return
	end
	local theme = themeFor(data.AbilityId)
	GlowFx.Slash(data.Origin, data.Direction, data.Range, data.Angle, abilityColor(data.AbilityId), if theme.Dusty then theme.Smoke else nil)
end

-- Zones until ZoneEnded: Nightfall is Nyx's low fog pool; any other zone gets a dark translucent
-- dome with an outline and rolling smoke.
function handlers.ZoneCreated(data)
	if data.AbilityId == "Nightfall" then
		local pool = NightfallFx.Start(floorPoint(data.Position, 0), data.Radius)
		zones[data.Id] = { Parts = {}, Pool = pool }
		Debris:AddItem(pool.Part, data.Duration + 4) -- safety net if ZoneEnded is lost
		return
	end
	local color = abilityColor(data.AbilityId)
	local theme = themeFor(data.AbilityId)
	local dome = cosmeticPart({
		Name = "ZoneDome",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 2,
		Position = floorPoint(data.Position, 0),
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(18, 10, 32),
		Transparency = 0.45,
	})
	TweenService:Create(dome, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.one * data.Radius * 2,
	}):Play()
	local floor = disk(data.Position, data.Radius, color, 0.5, FLOOR_LAYER.Marker)
	outline(data.Position, data.Radius, color, data.Duration)
	local aura = GlowFx.NewAura(floorPoint(data.Position, 0.3), data.Radius, color, theme.Smoke)
	GlowFx.Nova(floorPoint(data.Position, 0.5), color, data.Radius * 0.6, theme.Smoke)
	zones[data.Id] = { Parts = { dome, floor }, Aura = aura }
	Debris:AddItem(dome, data.Duration + 1)
	Debris:AddItem(floor, data.Duration + 1)
	Debris:AddItem(aura.Part, data.Duration + 3)
end

function handlers.ZoneEnded(data)
	local zone = zones[data.Id]
	if not zone then
		return
	end
	zones[data.Id] = nil
	if zone.Pool then
		NightfallFx.Stop(zone.Pool)
	end
	if zone.Aura then
		GlowFx.Stop(zone.Aura, 2)
	end
	for _, part in zone.Parts do
		if part.Parent then
			TweenService:Create(part, TweenInfo.new(0.3), { Transparency = 1 }):Play()
			Debris:AddItem(part, 0.3)
		end
	end
end

-- A glowing chain-like beam from the caster's root to attachment1, scrolling toward the caster.
local function tether(owner: Model?, attachment1: Attachment, color: Color3): { Instance }?
	local root = owner and owner:FindFirstChild("HumanoidRootPart")
	if not root then
		return nil
	end
	local a0 = Instance.new("Attachment")
	a0.Name = "HookTether"
	a0.Parent = root
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = attachment1
	beam.Texture = TETHER_TEXTURE
	beam.TextureMode = Enum.TextureMode.Wrap
	beam.TextureLength = 3
	beam.TextureSpeed = -2
	beam.Width0 = 0.35
	beam.Width1 = 0.55
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Brightness = 1.5
	beam.Color = ColorSequence.new(color)
	beam.Transparency = NumberSequence.new(0.15)
	beam.Parent = a0
	return { a0, beam }
end

-- A hook landed: the tether holds from the caster to the anchor while the caster is reeled in.
function handlers.HookPull(data)
	local anchorPart = cosmeticPart({ Name = "HookAnchor", Size = Vector3.one * 0.2, Transparency = 1, Position = data.Anchor })
	local a1 = Instance.new("Attachment")
	a1.Parent = anchorPart
	local parts = tether(data.Caster, a1, GlowFx.Vivid(abilityColor(data.AbilityId)))
	Debris:AddItem(anchorPart, data.Duration + 0.1)
	if parts then
		local beam = parts[2] :: Beam
		task.delay(data.Duration, function()
			if beam.Parent then
				TweenService:Create(beam, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Width0 = 0, Width1 = 0 }):Play()
			end
		end)
		Debris:AddItem(parts[1], data.Duration + 0.1)
	end
end

-- Knockback: dust kicked up along the push path.
function handlers.ForcedMovement(data)
	local from = floorPoint(data.From, 0.6)
	local to = floorPoint(data.To, 0.6)
	if (to - from).Magnitude < 0.5 then
		return
	end
	GlowFx.Streak(from, to, nil, Color3.fromRGB(110, 100, 95))
end

-- Searing Haymaker lands the moment its cast ends: no warning stage, just the impact.
local INSTANT_AREAS = { SearingHaymaker = true }

function handlers.AreaMarked(data)
	if INSTANT_AREAS[data.AbilityId] then
		return
	end
	local color = abilityColor(data.AbilityId)
	local marker = disk(data.Position, data.Radius, color, 0.85, FLOOR_LAYER.Marker)
	Debris:AddItem(marker, data.Duration)
	outline(data.Position, data.Radius, color, data.Duration)
end

-- A strike warning: an outlined zone whose inner fill grows until impact, plus a falling comet.
function handlers.AreaTelegraph(data)
	if INSTANT_AREAS[data.AbilityId] then
		return
	end
	if data.AbilityId == "AstralBarrage" and VexFx.Ready then
		VexFx.BarrageStrike(floorPoint(data.Position, 0), data.Radius, data.Duration)
		return
	end
	local color = abilityColor(data.AbilityId)
	local zone = disk(data.Position, data.Radius, color, 0.7, FLOOR_LAYER.Telegraph)
	Debris:AddItem(zone, data.Duration)
	outline(data.Position, data.Radius, color, data.Duration)
	local fill = disk(data.Position, 0.05, color, 0.35, FLOOR_LAYER.Fill)
	TweenService:Create(fill, TweenInfo.new(data.Duration, Enum.EasingStyle.Linear), {
		Size = Vector3.new(0.05, data.Radius * 2, data.Radius * 2),
	}):Play()
	Debris:AddItem(fill, data.Duration)
	local landing = floorPoint(data.Position, 0.5)
	GlowFx.Comet(landing + Vector3.new(-6, 34, 6), landing, data.Duration, color)
end

function handlers.AreaImpact(data)
	if data.AbilityId == "Eruption" and KorrinFx.Ready then
		KorrinFx.Slam(data.Position, data.Radius, Config.Arena.FloorY)
		return
	end
	if data.AbilityId == "SearingHaymaker" and KorrinFx.Ready then
		KorrinFx.Smash(data.Position, data.Radius, Config.Arena.FloorY)
		return
	end
	if data.AbilityId == "AstralBarrage" and VexFx.Ready then
		VexFx.BarrageImpact(floorPoint(data.Position, 0), data.Radius, false)
		return
	end
	if data.AbilityId == "HighTide" and MarenFx.Ready then
		MarenFx.HighTide(data.Position, data.Radius, rootsOf(data.Hits), rootsOf(data.Cleansed), Config.Arena.FloorY)
		return
	end
	GlowFx.Nova(floorPoint(data.Position, 0.5), abilityColor(data.AbilityId), data.Radius, themeFor(data.AbilityId).Smoke)
end

-- Monster bolts (MobService fires them as "Mob<attack>"): the full player-ability glow was blinding in a crowd.
-- Same shape and colour, readable but calm: a softer core, a thinner wake, no sparks and a faint light.
local function dimMobProjectile(glow: any)
	for _, e in glow.Emitters do
		if e.Name == "Sparks" then
			e.Enabled = false
		else
			e.LightEmission = 0.25
			e.Rate = e.Rate * 0.5
			e.Transparency = NumberSequence.new(0.45, 1)
		end
	end
	glow.Trail.LightEmission = 0.2
	glow.Trail.Transparency = NumberSequence.new(0.45, 1)
	glow.Light.Brightness = 0.4
	glow.Light.Range = 6
end

function handlers.ProjectileSpawned(data)
	local glow, dagger, vex, liora, korrin, thessa, maren, tetherParts = nil, nil, nil, nil, nil, nil, nil, nil
	if marenStyle(data.AbilityId) then
		maren = MarenFx.Spawn(data.Origin, data.Direction)
	elseif thessaStyle(data.AbilityId, data.Style) then
		thessa = ThessaFx.Spawn(thessaStyle(data.AbilityId, data.Style) :: string, data.Origin, data.Direction)
	elseif data.AbilityId == "CinderChain" and KorrinFx.Ready then
		local ownerRoot = data.Owner and data.Owner:FindFirstChild("HumanoidRootPart") :: BasePart?
		korrin = KorrinFx.Spawn(data.Origin, data.Direction, ownerRoot)
	elseif vexStyle(data.AbilityId) then
		vex = VexFx.Spawn(vexStyle(data.AbilityId), data.Origin, data.Direction)
	elseif lioraStyle(data.AbilityId) then
		liora = LioraFx.Spawn(lioraStyle(data.AbilityId), data.Origin, data.Direction)
	elseif daggerStyle(data.AbilityId) then
		dagger = NyxDaggerFx.Spawn(data.Origin, data.Direction)
		if HOOK_ABILITIES[data.AbilityId] then
			local head = Instance.new("Attachment")
			head.Parent = dagger.Part
			tetherParts = tether(data.Owner, head, GlowFx.Vivid(abilityColor(data.AbilityId)))
		end
	else
		glow = GlowFx.NewProjectile(abilityColor(data.AbilityId), data.Radius, data.Origin)
		GlowFx.PlaceProjectile(glow, data.Origin, data.Direction)
		if typeof(data.AbilityId) == "string" and string.sub(data.AbilityId, 1, 3) == "Mob" then
			dimMobProjectile(glow)
		end
	end
	projectiles[data.Id] = {
		Glow = glow,
		Dagger = dagger,
		Vex = vex,
		Liora = liora,
		Korrin = korrin,
		Thessa = thessa,
		Maren = maren,
		Tether = tetherParts,
		AbilityId = data.AbilityId,
		Owner = data.Owner,
		Origin = data.Origin,
		Direction = data.Direction,
		Speed = data.Speed,
		Range = data.Range,
		StartTime = data.StartTime,
	}
end

function handlers.ProjectileEnded(data)
	local projectile = projectiles[data.Id]
	if not projectile then
		return
	end
	projectiles[data.Id] = nil
	local color = abilityColor(projectile.AbilityId)
	local smoke = themeFor(projectile.AbilityId).Smoke
	local position = data.Position
	if projectile.Tether then
		for _, instance in projectile.Tether do
			instance:Destroy()
		end
	end
	if projectile.Dagger then
		NyxDaggerFx.Finish(projectile.Dagger, position, projectile.Direction, data.Reason)
		return
	end
	if projectile.Vex then
		VexFx.Finish(projectile.Vex, position, projectile.Direction, data.Reason)
		return
	end
	if projectile.Liora then
		LioraFx.Finish(projectile.Liora, position, projectile.Direction, data.Reason, Config.Arena.FloorY)
		return
	end
	if projectile.Korrin then
		KorrinFx.Finish(projectile.Korrin, position, projectile.Direction, data.Reason)
		return
	end
	if projectile.Thessa then
		ThessaFx.Finish(projectile.Thessa, position, projectile.Direction, data.Reason)
		return
	end
	if projectile.Maren then
		-- Tide Orb heals the first ally it reaches: the burst is a heal if it ended on the owner's team.
		local target: Model? = data.Target
		local owner = projectile.Owner
		local healed = target ~= nil and owner ~= nil and target:GetAttribute("TeamId") ~= nil
			and target:GetAttribute("TeamId") == owner:GetAttribute("TeamId")
		MarenFx.Finish(projectile.Maren, position, projectile.Direction, data.Reason, healed, Config.Arena.FloorY)
		return
	end
	GlowFx.EndProjectile(projectile.Glow :: GlowFx.Projectile, position)
	if typeof(projectile.AbilityId) == "string" and string.sub(projectile.AbilityId, 1, 3) == "Mob" then
		-- a monster bolt: a small, calm pop (the full impact read as a player nuke in a crowd)
		if data.Reason == "Hit" then
			GlowFx.Impact(position, color, 0.55, smoke)
		elseif data.Reason ~= "Expired" then
			GlowFx.Impact(position, color, 0.3, smoke)
		end
		return
	end
	if data.Reason == "Countered" then
		GlowFx.Impact(position, Color3.new(1, 1, 1), 0.8, smoke)
	elseif data.Reason == "Hit" then
		GlowFx.Impact(position, color, 1, smoke)
	elseif data.Reason == "Wall" then
		GlowFx.Impact(position, color, 0.6, smoke)
	elseif data.Reason == "Expired" then
		GlowFx.Impact(position, color, 0.3, smoke)
	end
end

function handlers.Damage(data)
	local target: Model = data.Target
	if not target or not target.Parent then
		return
	end
	local isSelf = target == player.Character
	local dealt = data.Amount - data.Absorbed
	if dealt > 0 and damageNumbers then
		-- Crit (Pantheon Online gear crits): bigger, with "!"
		local crit = data.Crit == true
		floatingText(target, tostring(math.round(dealt)) .. (if crit then "!" else ""), if isSelf then COLORS.DamageTaken else COLORS.DamageDealt, if crit then 1.35 else 1)
	end
	if data.Absorbed > 0 and damageNumbers then
		floatingText(target, tostring(math.round(data.Absorbed)), COLORS.Absorbed, 0.8)
	end
	-- (polish step 8) mobs flash once, through MobBody's own hit flash (its tint and timing); a second white flash
	-- here raced it and made the look depend on event order
	if target:GetAttribute("IsMob") ~= true and target:GetAttribute("TeamId") ~= "Mobs" then
		flash(target, if isSelf then COLORS.DamageTaken else Color3.new(1, 1, 1))
	end
	-- Piercing Bolt passes through: a ring and sparks on every target it goes through.
	if data.AbilityId == "PiercingBolt" and VexFx.Ready then
		local root = target:FindFirstChild("HumanoidRootPart") :: BasePart?
		local source = data.Source and data.Source:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			VexFx.Pierce(root.Position, if source then root.Position - source.Position else Vector3.new(0, 0, -1))
		end
	end
end

function handlers.Heal(data)
	if data.Target and data.Target.Parent then
		if damageNumbers then
			floatingText(data.Target, "+" .. math.round(data.Amount), COLORS.Heal, 0.9)
		end
		flash(data.Target, COLORS.Heal)
	end
end

-- "COUNTER" above the countering combatant's health bar, fading in.
local function counterLabel(caster: Model, color: Color3): BillboardGui?
	local adornee = caster:FindFirstChild("Head") or caster:FindFirstChild("HumanoidRootPart")
	if not adornee then
		return nil
	end
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "CounterLabel"
	billboard.Adornee = adornee :: BasePart
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.ResetOnSpawn = false
	billboard.Size = UDim2.fromOffset(140, 26)
	billboard.StudsOffset = Vector3.new(0, 2.6, 0) -- same anchor as the health bar
	billboard.SizeOffset = Vector2.new(0, 1.3) -- just above it
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = Enum.Font.GothamBlack
	text.TextSize = 22
	text.Text = "COUNTER"
	text.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.45)
	text.TextStrokeColor3 = Color3.new(0, 0, 0)
	text.TextTransparency = 1
	text.TextStrokeTransparency = 1
	text.Parent = billboard
	billboard.Parent = playerGui
	TweenService:Create(text, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		TextTransparency = 0,
		TextStrokeTransparency = 0.3,
	}):Play()
	return billboard
end

-- Counter stance: the combatant's own silhouette glows in the counter's colour and "COUNTER"
-- shows above them, until the stance ends or triggers.
-- A held shield (Bulwark): a curved, glowing barrier in front of the caster that turns with them,
-- for the whole duration. Built from upright panels along a 160 degree arc plus a bright rim.
local function heldShield(root: BasePart, color: Color3, duration: number)
	local PANELS, ARC, RADIUS, HEIGHT = 9, 160, 2.3, 4.6
	local step = math.rad(ARC) / PANELS
	local width = 2 * RADIUS * math.sin(step / 2) + 0.05
	local parts: { Instance } = {}
	local panels, rims = {}, {}
	for i = 1, PANELS do
		panels[i] = cosmeticPart({
			Name = "ShieldPanel",
			Color = color,
			Transparency = 0.72,
			Size = Vector3.new(width, HEIGHT, 0.15),
		})
		rims[i] = cosmeticPart({ Name = "ShieldRim", Color = color:Lerp(Color3.new(1, 1, 1), 0.3), Size = Vector3.new(width, 0.18, 0.18) })
		table.insert(parts, panels[i])
		table.insert(parts, rims[i])
	end
	local now = os.clock()
	addTelegraph({
		Parts = {},
		Extras = parts,
		Root = root,
		Locate = function()
			return CFrame.new(root.Position)
		end,
		StartsAt = now,
		EndsAt = now + duration,
		Update = function()
			local grow = math.clamp((os.clock() - now) / 0.12, 0.1, 1)
			local base = CFrame.lookAt(root.Position, root.Position + flatFacing(root))
			for i = 1, PANELS do
				local yaw = -math.rad(ARC) / 2 + step * (i - 0.5)
				local frame = base * CFrame.Angles(0, -yaw, 0) * CFrame.new(0, 0.3, -RADIUS * grow)
				panels[i].CFrame = frame
				panels[i].Size = Vector3.new(width * grow, HEIGHT * grow, 0.15)
				rims[i].CFrame = frame * CFrame.new(0, HEIGHT * grow / 2, 0)
			end
		end,
	})
end

function handlers.CounterStarted(data)
	local caster: Model? = data.Caster
	local root = caster and caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not caster or not root then
		return
	end
	if data.Hold then
		heldShield(root, GlowFx.Vivid(abilityColor(data.AbilityId)), data.Duration)
		return
	end
	if data.AbilityId == "KindlingGuard" and KorrinFx.Ready then
		if guards[caster] then
			guards[caster].Stop()
		end
		guards[caster] = KorrinFx.NewGuard(root, data.Duration, Config.Arena.FloorY)
	end
	local color = GlowFx.Vivid(abilityColor(data.AbilityId))
	HighlightController.SetCounter(caster, color)
	local label = counterLabel(caster, color)
	local extras: { Instance } = if label then { label } else {}
	-- Prism Ward also has three prisms orbiting Vex for the stance.
	local stance = if data.AbilityId == "PrismWard" and VexFx.Ready then VexFx.NewPrismStance() else nil
	if stance then
		for _, part in stance.Parts do
			table.insert(extras, part)
		end
	end
	local now = os.clock()
	addTelegraph({
		Parts = {},
		Extras = extras,
		Root = root,
		Locate = function()
			return CFrame.new(root.Position)
		end,
		StartsAt = now,
		EndsAt = now + data.Duration,
		Update = if stance
			then function()
				stance.Update(root)
			end
			else nil,
		OnRemove = function()
			HighlightController.SetCounter(caster, nil)
		end,
	})
end

-- Mountain Leap: the landing circle, shown to everyone, fills in until the caster lands.
function handlers.LeapStarted(data)
	local color = abilityColor(data.AbilityId)
	local zone = disk(data.Position, data.Radius, color, 0.7, FLOOR_LAYER.Telegraph)
	Debris:AddItem(zone, data.Duration)
	outline(data.Position, data.Radius, color, data.Duration)
	local fill = disk(data.Position, 0.05, color, 0.35, FLOOR_LAYER.Fill)
	TweenService:Create(fill, TweenInfo.new(data.Duration, Enum.EasingStyle.Linear), {
		Size = Vector3.new(0.05, data.Radius * 2, data.Radius * 2),
	}):Play()
	Debris:AddItem(fill, data.Duration)
end

function handlers.LeapLanded(data)
	GlowFx.Nova(floorPoint(data.Position, 0.5), abilityColor(data.AbilityId), data.Radius, themeFor(data.AbilityId).Smoke)
end

-- Iron Rally: a golden pulse from the caster, and a glow on everyone shielded.
function handlers.TeamShield(data)
	local color = abilityColor(data.AbilityId)
	local root = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		GlowFx.Nova(floorPoint(root.Position, 0.5), color, 4, themeFor(data.AbilityId).Smoke)
		outline(root.Position, data.Radius, color, 0.4)
	end
	for _, target in data.Targets or {} do
		if target.Parent then
			flash(target, color)
			floatingText(target, "SHIELDED", color, 0.8)
		end
	end
end

-- Sanctuary: a shimmering shell around the caster until the shield expires or is used up.
function handlers.SelfShield(data)
	-- Sanctuary shields whichever ally is nearest the cursor: the shell follows data.Target (else the caster).
	local caster: Model? = data.Caster
	if data.Target and data.Target.Parent and data.Target:FindFirstChild("HumanoidRootPart") then
		caster = data.Target
	end
	local root = caster and caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not caster or not root then
		return
	end
	local color = abilityColor(data.AbilityId)
	floatingText(caster, "SHIELDED", color, 0.8)
	local endsAt = os.clock() + data.Duration
	if data.AbilityId == "Sanctuary" and LioraFx.Ready then
		local bubble = LioraFx.NewBubble(Config.Arena.FloorY)
		local connection
		connection = RunService.RenderStepped:Connect(function()
			local shield = caster:GetAttribute("Shield")
			local broken = typeof(shield) == "number" and shield <= 0
			if not root.Parent or os.clock() >= endsAt or broken then
				connection:Disconnect()
				bubble.Pop(broken and os.clock() < endsAt)
				return
			end
			bubble.Update(root)
		end)
		return
	end
	local shell = GlowFx.NewShell(color, root.Position, 6)
	local connection
	connection = RunService.Heartbeat:Connect(function()
		local shield = caster:GetAttribute("Shield")
		if not root.Parent or os.clock() >= endsAt or (typeof(shield) == "number" and shield <= 0) then
			connection:Disconnect()
			for _, emitter in shell.Emitters do
				emitter.Enabled = false
			end
			;(shell.Light :: PointLight).Enabled = false
			Debris:AddItem(shell.Part, 0.6)
			return
		end
		shell.Part.Position = root.Position
	end)
end

-- Thrown flasks (Mending Flask, Purifying Flash): a glowing flask arcs from the caster to the target
-- point while a ring marks where it will land, visible to everyone.
function handlers.SplashThrown(data)
	local color = abilityColor(data.AbilityId)
	local from = data.From + Vector3.new(0, 1, 0)
	local to = floorPoint(data.Position, 0.4)
	local height = math.clamp((to - from).Magnitude * 0.25, 2, 6)
	outline(data.Position, data.Radius, color, data.FlightTime)
	if data.AbilityId == "MendingFlask" and LioraFx.Ready then
		LioraFx.ThrowFlask(from, to, height, data.FlightTime)
		return
	end
	local flask = GlowFx.NewProjectile(color, 0.5, from)
	local started = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local t = math.clamp((os.clock() - started) / data.FlightTime, 0, 1)
		local position = from:Lerp(to, t) + Vector3.new(0, height * 4 * t * (1 - t), 0)
		GlowFx.PlaceProjectile(flask, position, to - from)
		if t >= 1 then
			connection:Disconnect()
			GlowFx.EndProjectile(flask, to)
		end
	end)
end

-- A brief white-hot sphere of light that swells and fades: Purifying Flash's burst.
local function whiteFlash(position: Vector3, radius: number)
	local sphere = cosmeticPart({
		Name = "Flash",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 0.5,
		CFrame = CFrame.new(position),
		Color = Color3.new(1, 1, 1),
		Transparency = 0.05,
	})
	local light = Instance.new("PointLight")
	light.Color = Color3.new(1, 1, 1)
	light.Range = radius * 3
	light.Brightness = 6
	light.Parent = sphere
	local info = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(sphere, info, { Size = Vector3.one * radius * 1.6, Transparency = 1 }):Play()
	TweenService:Create(light, info, { Brightness = 0 }):Play()
	Debris:AddItem(sphere, 0.4)
end

function handlers.SplashLanded(data)
	local color = abilityColor(data.AbilityId)
	local center = floorPoint(data.Position, 0.5)
	local definition = AbilityDefinitions[data.AbilityId]
	local cleanse = definition and definition.Splash and definition.Splash.Cleanse
	if cleanse then
		whiteFlash(center + Vector3.new(0, 0.5, 0), data.Radius)
		GlowFx.Impact(center, Color3.fromRGB(225, 235, 255), 1.3, Color3.fromRGB(200, 205, 215))
	elseif data.AbilityId == "MendingFlask" and LioraFx.Ready then
		local healed = {}
		for _, target in data.Targets or {} do
			local targetRoot = target.Parent and target:FindFirstChild("HumanoidRootPart") :: BasePart?
			if targetRoot then
				table.insert(healed, targetRoot)
			end
		end
		LioraFx.FlaskShatter(data.Position, data.Radius, Config.Arena.FloorY, healed)
	else
		GlowFx.Nova(center, color, data.Radius, themeFor(data.AbilityId).Smoke)
	end
	for _, target in data.Targets or {} do
		if target.Parent then
			flash(target, if cleanse then Color3.new(1, 1, 1) else color)
		end
	end
end

function handlers.Cleansed(data)
	if data.Target and data.Target.Parent then
		floatingText(data.Target, "CLEANSED", Color3.new(1, 1, 1), 0.9)
	end
end

function handlers.Hasted(data)
	if data.Target and data.Target.Parent then
		floatingText(data.Target, "HASTE", abilityColor(data.AbilityId), 0.75)
		local root = data.Target:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root and data.AbilityId == "Tumble" and LioraFx.Ready then
			LioraFx.HasteSwirl(root, data.Duration)
		elseif root and data.AbilityId == "Surf" and MarenFx.Ready then
			MarenFx.HasteStream(root, data.Duration, Config.Arena.FloorY)
		end
	end
end

-- Poison: green bubbles rising off the target while Status_Poisoned lasts.
local POISON_COLOR = Color3.fromRGB(140, 235, 80)
local POISON_BUBBLE = "rbxassetid://107282696611538" -- soft round mote
local function poisonBubbles(target: Model)
	local root = target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or root:FindFirstChild("PoisonFx") then
		return
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "PoisonFx"
	attachment.Parent = root
	local bubbles = Instance.new("ParticleEmitter")
	bubbles.Texture = POISON_BUBBLE
	bubbles.Color = ColorSequence.new(POISON_COLOR)
	bubbles.LightEmission = 0.6
	bubbles.LightInfluence = 0
	bubbles.Rate = 12
	bubbles.Lifetime = NumberRange.new(0.6, 1)
	bubbles.Speed = NumberRange.new(1, 2.5)
	bubbles.SpreadAngle = Vector2.new(35, 35)
	bubbles.EmissionDirection = Enum.NormalId.Top
	bubbles.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0.1) })
	bubbles.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	bubbles.Parent = attachment
	local connection
	connection = target:GetAttributeChangedSignal("Status_Poisoned"):Connect(function()
		if target:GetAttribute("Status_Poisoned") == nil then
			connection:Disconnect()
			bubbles.Enabled = false
			Debris:AddItem(attachment, 1)
		end
	end)
end

-- Petrify: the target turns to grey stone and its animation freezes until Status_Petrified clears.
local STONE_COLOR = Color3.fromRGB(150, 150, 155)
local function stoneLook(target: Model)
	if target:GetAttribute("StoneLook") then
		return
	end
	target:SetAttribute("StoneLook", true)
	local saved: { [BasePart]: { Color: Color3, Material: Enum.Material } } = {}
	for _, part in target:GetDescendants() do
		if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" and part.Transparency < 1 then
			saved[part] = { Color = part.Color, Material = part.Material }
			part.Color = STONE_COLOR
			part.Material = Enum.Material.Slate
		end
	end
	local humanoid = target:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	local frozen = RunService.Heartbeat:Connect(function()
		if animator then
			for _, track in animator:GetPlayingAnimationTracks() do
				track:AdjustSpeed(0)
			end
		end
	end)
	local connection
	connection = target:GetAttributeChangedSignal("Status_Petrified"):Connect(function()
		if target:GetAttribute("Status_Petrified") ~= nil then
			return
		end
		connection:Disconnect()
		frozen:Disconnect()
		target:SetAttribute("StoneLook", nil)
		for part, look in saved do
			if part.Parent then
				part.Color = look.Color
				part.Material = look.Material
			end
		end
		if animator then
			for _, track in animator:GetPlayingAnimationTracks() do
				track:AdjustSpeed(1)
			end
		end
	end)
end

-- The stone shell broke: it shatters in a burst of grey dust.
function handlers.PetrifyEnded(data)
	local target: Model? = data.Target
	local root = target and target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not target or not root then
		return
	end
	if LioraFx.Ready and (data.Reason == "Broken" or data.Reason == "Expired" or data.Reason == "Cleansed") then
		LioraFx.StoneCrumble(root, data.Reason == "Broken")
		if data.Reason == "Broken" then
			floatingText(target, "SHATTERED", STONE_COLOR, 0.9)
		end
	elseif data.Reason == "Broken" then
		GlowFx.Impact(root.Position, STONE_COLOR, 1.2, Color3.fromRGB(120, 120, 125))
		floatingText(target, "SHATTERED", STONE_COLOR, 0.9)
	elseif data.Reason == "Expired" then
		GlowFx.Poof(root.Position, STONE_COLOR, 0.8, Color3.fromRGB(120, 120, 125))
	end
end

-- Starshard marks: rings around the enemy per stack; the third hit bursts them (bonus damage + root).
function handlers.MarkStacks(data)
	local target: Model? = data.Target
	local root = target and target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and VexFx.Ready then
		VexFx.SetMarks(root, Config.Arena.FloorY, data.Stacks, data.Window, data.Proc)
	end
end

-- The stance was ended early with the Cancel Cast key: its glow, label and prisms go away.
function handlers.CounterEnded(data)
	if data.Caster then
		clearTelegraphs(data.Caster)
		local guard = guards[data.Caster]
		if guard then
			guards[data.Caster] = nil
			guard.Stop()
		end
	end
end

-- A colliding dash connects: an impact on the enemy. The caster's own client shows it as soon as
-- its dash arrives (DashController.Collided); everyone else when the server confirms the hit.
local function dashImpact(abilityId: string?, enemy: Model?, direction: Vector3)
	local root = enemy and enemy:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	if abilityId == "BlazeRush" and KorrinFx.Ready then
		KorrinFx.ChargeHit(root, direction)
	elseif abilityId == "Charge" and championModules.BrontFx then
		-- BrontFx draws the contact from the server's Damage event
		return
	else
		GlowFx.Impact(root.Position, abilityColor(abilityId), 1, themeFor(abilityId).Smoke)
	end
end

function handlers.DashCollided(data)
	local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	local targetRoot = data.Target and data.Target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if data.Caster ~= player.Character and casterRoot and targetRoot then
		dashImpact(data.AbilityId, data.Target, targetRoot.Position - casterRoot.Position)
	end
end

-- Thessa's lightning rods: planted, removed (expired or detonated), thrown, and exploding.
function handlers.RodPlanted(data)
	if ThessaFx.Ready then
		ThessaFx.PlantRod(data.Id, data.Position, Config.Arena.FloorY)
	end
end

function handlers.RodRemoved(data)
	if ThessaFx.Ready then
		ThessaFx.RemoveRod(data.Id, data.Reason)
	end
end

-- Static Step's recast: the rod swapped places with Thessa.
function handlers.RodMoved(data)
	if ThessaFx.Ready then
		ThessaFx.MoveRod(data.Id, data.Position, Config.Arena.FloorY)
	end
end

function handlers.RodThrown(data)
	if ThessaFx.Ready then
		ThessaFx.ThrowRod(data.From, data.To, data.FlightTime, Config.Arena.FloorY)
	end
end

function handlers.RodDetonated(data)
	if ThessaFx.Ready then
		ThessaFx.Detonate(data.Position, data.Radius, data.Sky, Config.Arena.FloorY)
	else
		GlowFx.Nova(floorPoint(data.Position, 1), abilityColor(data.AbilityId), data.Radius, themeFor(data.AbilityId).Smoke)
	end
end

-- Thunderhead: Thessa calls the storm down onto her rods (each RodDetonated draws its strike).
function handlers.StormCalled(data)
	local root = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and ThessaFx.Ready then
		ThessaFx.Storm(root)
	end
end

-- Storm Wall: a lightning wall that stops enemy projectiles until it dissipates.
function handlers.BarrierRaised(data)
	if ThessaFx.Ready then
		ThessaFx.NewWall(data.From, data.To, data.Duration, Config.Arena.FloorY)
	else
		local wall = cosmeticPart({
			Name = "Barrier",
			Size = Vector3.new(0.3, 4, (data.To - data.From).Magnitude),
			CFrame = CFrame.lookAt((data.From + data.To) / 2, data.To) + Vector3.new(0, 2, 0),
			Color = abilityColor(data.AbilityId),
			Material = Enum.Material.Neon,
			Transparency = 0.5,
		})
		Debris:AddItem(wall, data.Duration)
	end
end

-- Riptide Bubble: a bubble of water that swallows enemy projectiles until it bursts.
function handlers.DomeRaised(data)
	if MarenFx.Ready then
		MarenFx.NewDome(data.Id, data.Position, data.Radius, data.Duration, Config.Arena.FloorY)
	else
		local bubble = cosmeticPart({
			Name = "Dome",
			Shape = Enum.PartType.Ball,
			Size = Vector3.one * data.Radius * 2,
			CFrame = CFrame.new(floorPoint(data.Position, 0)),
			Color = abilityColor(data.AbilityId),
			Material = Enum.Material.ForceField,
		})
		Debris:AddItem(bubble, data.Duration)
	end
end

-- A barrier stopped an enemy projectile (Riptide Bubble ripples where it swallows one).
function handlers.BarrierHit(data)
	if MarenFx.Ready then
		MarenFx.DomeHit(data.Id, data.Position)
	end
end

-- Whirlpool: the vortex opens and gathers in front of everyone, then erupts once it has dragged the
-- enemies in (WhirlpoolBurst; Fizzled when Maren died while it gathered).
function handlers.WhirlpoolOpened(data)
	if MarenFx.Ready then
		MarenFx.Whirlpool(data.Position, data.Radius, data.Gather, Config.Arena.FloorY)
	else
		local color = abilityColor(data.AbilityId)
		local marker = disk(data.Position, data.Radius, color, 0.7, FLOOR_LAYER.Telegraph)
		Debris:AddItem(marker, data.Gather)
		outline(data.Position, data.Radius, color, data.Gather)
	end
end

function handlers.WhirlpoolBurst(data)
	if data.Fizzled then
		return
	end
	if MarenFx.Ready then
		MarenFx.WhirlpoolBurst(data.Position, data.Radius, Config.Arena.FloorY)
	else
		GlowFx.Nova(floorPoint(data.Position, 0.5), abilityColor(data.AbilityId), data.Radius, themeFor(data.AbilityId).Smoke)
	end
end

-- Kindling Guard's counter: Korrin streaks to the attacker in fire.
function handlers.CounterLunge(data)
	if data.AbilityId == "KindlingGuard" and KorrinFx.Ready then
		KorrinFx.Lunge(data.From, data.To, Config.Arena.FloorY)
	end
end

-- Cinder Chain: the chain holds while the hooked enemy is dragged in.
function handlers.TargetPulled(data)
	local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	local targetRoot = data.Target and data.Target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if casterRoot and targetRoot and data.AbilityId == "CinderChain" and KorrinFx.Ready then
		KorrinFx.Pull(casterRoot, targetRoot, data.Duration, Config.Arena.FloorY)
	end
end

-- A Scorch was used up (Searing Haymaker, Eruption): it bursts.
function handlers.ScorchConsumed(data)
	local root = data.Target and data.Target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and KorrinFx.Ready then
		KorrinFx.ScorchBurst(root)
	elseif root then
		GlowFx.Impact(root.Position, abilityColor(data.AbilityId), 1, themeFor(data.AbilityId).Smoke)
	end
end

function handlers.Countered(data)
	local target: Model? = data.Target
	if not target or not target.Parent then
		return
	end
	local root = target:FindFirstChild("HumanoidRootPart") :: BasePart?
	local color = abilityColor(data.AbilityId)
	if data.Hold then
		-- A held shield blocked a hit: a spark where it struck; the shield stays up.
		local attackerRoot = data.Attacker and data.Attacker:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			local toward = if attackerRoot then attackerRoot.Position - root.Position else root.CFrame.LookVector
			local flatToward = Vector3.new(toward.X, 0, toward.Z)
			flatToward = if flatToward.Magnitude > 0.01 then flatToward.Unit else Vector3.new(0, 0, -1)
			GlowFx.Impact(root.Position + flatToward * 2.3 + Vector3.new(0, 0.5, 0), color, 0.8, themeFor(data.AbilityId).Smoke)
		end
		floatingText(target, "BLOCKED", color, 0.9)
		return
	end
	flash(target, Color3.new(1, 1, 1))
	if data.First then
		floatingText(target, "COUNTER!", color, 1.4)
		local attackerRoot = data.Attacker and data.Attacker:FindFirstChild("HumanoidRootPart") :: BasePart?
		local guard = guards[target]
		if root and guard then
			-- Kindling Guard flares where the hit struck, then ends with the stance.
			guards[target] = nil
			guard.Flare()
			KorrinFx.Block(root, if attackerRoot then attackerRoot.Position - root.Position else root.CFrame.LookVector)
			task.delay(0.2, guard.Stop)
		elseif root and data.AbilityId == "PrismWard" and VexFx.Ready then
			-- Prism Ward turns the hit back at the attacker.
			local toward = if attackerRoot then attackerRoot.Position - root.Position else root.CFrame.LookVector
			VexFx.Reflect(root.Position + Vector3.new(toward.X, 0, toward.Z).Unit * 1.6, toward)
		elseif root then
			GlowFx.Nova(root.Position, color, 5, themeFor(data.AbilityId).Smoke)
		end
		-- The stance ends shortly after triggering (Counter.TriggerGrace on the server).
		task.delay(0.2, clearTelegraphs, target)
	elseif root then
		GlowFx.Impact(root.Position, color, 0.6, themeFor(data.AbilityId).Smoke)
	end
end

-- Fade: the combatant vanishes in a burst of smoke, and reappears in another when the
-- invisibility ends (or is broken by using an ability).
local function smokePoof(model: Model, abilityId: string?)
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		GlowFx.Poof(root.Position, abilityColor(abilityId), 1.2, themeFor(abilityId).Smoke)
	end
end

function handlers.Vanished(data)
	local target: Model? = data.Target
	if not target or not target.Parent then
		return
	end
	local abilityId = data.AbilityId
	smokePoof(target, abilityId)
	local connection
	connection = target:GetAttributeChangedSignal("Status_Invisible"):Connect(function()
		if target:GetAttribute("Status_Invisible") == nil then
			connection:Disconnect()
			if target.Parent then
				smokePoof(target, abilityId)
			end
		end
	end)
end

-- Phase Shift: the caster becomes a moving plume of arcane smoke (fog sprites shed behind them,
-- glinting motes, a soft light) until Status_Phased clears, then reforms in a burst.
local PHASE_FOG = "rbxassetid://120009489169857"
local PHASE_MOTE = "rbxassetid://107282696611538"

function handlers.PhaseStarted(data)
	local caster: Model? = data.Caster
	local root = caster and caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not caster or not root then
		return
	end
	local color = GlowFx.Vivid(abilityColor(data.AbilityId))
	local smokeColor = themeFor(data.AbilityId).Smoke
	if VexFx.Ready then
		VexFx.PhaseBurst(root.Position, Config.Arena.FloorY)
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "PhaseSmoke"
	attachment.Parent = root
	local smoke = Instance.new("ParticleEmitter")
	smoke.Texture = PHASE_FOG
	smoke.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	smoke.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	smoke.Color = ColorSequence.new(smokeColor:Lerp(color, 0.25), smokeColor)
	smoke.LightEmission = 0.15
	smoke.LightInfluence = 0
	smoke.Rate = 45
	smoke.Lifetime = NumberRange.new(0.6, 0.9)
	smoke.Speed = NumberRange.new(0.5, 1.5)
	smoke.SpreadAngle = Vector2.new(180, 180)
	smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 4), NumberSequenceKeypoint.new(1, 7) })
	smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
	smoke.Rotation = NumberRange.new(0, 360)
	smoke.RotSpeed = NumberRange.new(-60, 60)
	smoke.Parent = attachment
	local motes = Instance.new("ParticleEmitter")
	motes.Texture = PHASE_MOTE
	motes.Color = ColorSequence.new(color)
	motes.LightEmission = 1
	motes.LightInfluence = 0
	motes.Brightness = 2
	motes.Rate = 25
	motes.Lifetime = NumberRange.new(0.5, 0.9)
	motes.Speed = NumberRange.new(1, 3)
	motes.SpreadAngle = Vector2.new(180, 180)
	motes.Acceleration = Vector3.new(0, 2, 0)
	motes.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) })
	motes.Parent = attachment
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 10
	light.Brightness = 1.5
	light.Parent = attachment

	local ended = false
	local connection
	local function finish()
		if ended then
			return
		end
		ended = true
		connection:Disconnect()
		smoke.Enabled = false
		motes.Enabled = false
		light.Enabled = false
		Debris:AddItem(attachment, 1)
		if root.Parent then
			if VexFx.Ready then
				VexFx.PhaseBurst(root.Position, Config.Arena.FloorY)
			end
		end
	end
	connection = caster:GetAttributeChangedSignal("Status_Phased"):Connect(function()
		if caster:GetAttribute("Status_Phased") == nil then
			finish()
		end
	end)
	task.delay(data.Duration + 0.5, finish) -- safety net if the attribute change is missed
end

function handlers.Immune(data)
	if data.Target and data.Target.Parent then
		floatingText(data.Target, "IMMUNE", COLORS.Absorbed, 0.8)
	end
end

function handlers.StatusApplied(data)
	-- Slows are refreshed every tick; the status label under the health bar shows them instead of
	-- floating text each time.
	if data.Target and data.Target.Parent and data.Status ~= "Slowed" then
		floatingText(data.Target, string.upper(data.Status), COLORS.Status, 0.85)
		-- Roots (Arcane Snare): shackles hold the target for the root's duration.
		local root = data.Target:FindFirstChild("HumanoidRootPart") :: BasePart?
		-- (Ariadne's roots are her thread binding, drawn by AriadneFx)
		local sourceChampion = data.Source and data.Source:GetAttribute("ChampionId")
		if data.Status == "Rooted" and root and VexFx.Ready and sourceChampion ~= "Ariadne" then
			VexFx.Shackles(root, Config.Arena.FloorY, data.Duration)
		end
		-- Korrin's stuns get cartoon stars circling the head.
		if data.Status == "Stunned" and root and KorrinFx.Ready and data.Source and data.Source:GetAttribute("ChampionId") == "Korrin" then
			KorrinFx.StunStars(root, data.Duration)
		end
		-- Maren's: bubbles.
		if data.Status == "Stunned" and root and MarenFx.Ready and data.Source and data.Source:GetAttribute("ChampionId") == "Maren" then
			MarenFx.StunBubbles(root, data.Duration)
		end
	end
	if data.Target and data.Target.Parent then
		if data.Status == "Poisoned" then
			poisonBubbles(data.Target)
		elseif data.Status == "Petrified" then
			stoneLook(data.Target)
		elseif data.Status == "Scorched" and KorrinFx.Ready then
			KorrinFx.Mark(data.Target, Config.Arena.FloorY)
		end
	end
end

-- The caster cancelled their own cast: its wind-up and telegraph simply go away.
function handlers.CastCancelled(data)
	local target: Model? = data.Target
	if not target then
		return
	end
	clearTelegraphs(target)
	if target == player.Character then
		floatingText(target, "CANCELLED", COLORS.Neutral, 0.75)
	end
end

-- A cast that is cut short fizzles out in grey smoke instead of completing.
function handlers.Interrupted(data)
	local target: Model? = data.Target
	if not target then
		return
	end
	clearTelegraphs(target)
	if not target.Parent then
		return
	end
	local root = target:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		GlowFx.Poof(handPoint(root), COLORS.Fizzle, 0.5, Color3.fromRGB(70, 70, 78))
	end
	floatingText(target, "INTERRUPTED", COLORS.Status, 0.85)
end

-- Telegraphed charges (Bront's E): a lane to the full charge range, locked to the charge direction,
-- filling over the wind-up. Everyone sees it.
local function chargeLane(caster: Model?, definition, from: Vector3, to: Vector3, duration: number)
	local casterRoot = caster and caster:FindFirstChild("HumanoidRootPart") :: BasePart?
	local heading = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	if not definition or not definition.Dash or not definition.Dash.Telegraph or not casterRoot or heading.Magnitude <= 0.05 then
		return
	end
	local lane = floorFrame(from, heading.Unit, FLOOR_LAYER.Telegraph)
	local width = (Config.Combat.CharacterRadius + Config.Combat.HitboxRadius) * 2
	lineTelegraph(casterRoot, definition.Dash.Distance, width, definition.Color, duration, function()
		return lane
	end)
end

function handlers.Dash(data)
	local color = abilityColor(data.AbilityId)
	local smoke = themeFor(data.AbilityId).Smoke
	if data.AbilityId == "StaticStep" and ThessaFx.Ready then
		-- Static Step (and its recast): a lightning streak and a burst at each end, when she moves.
		task.delay(data.Startup, ThessaFx.Blink, data.From, data.To, Config.Arena.FloorY)
		return
	end
	if data.Teleport then
		-- Blink: a burst at both ends so opponents can track the relocation.
		GlowFx.Poof(data.From, color, 1, smoke)
		task.delay(data.Startup, function()
			GlowFx.Poof(data.To, color, 1, smoke)
		end)
		return
	end
	-- Telegraphed charges: the caster's own client drew the lane on press (DashController.Started).
	local definition = AbilityDefinitions[data.AbilityId]
	if data.Caster ~= player.Character and EffectsController.SeesCastPreview(data.Caster) then
		chargeLane(data.Caster, definition, data.From, data.To, data.Startup)
	end

	local from = floorPoint(data.From, 1)
	local to = floorPoint(data.To, 1)
	if (to - from).Magnitude < 0.5 then
		return
	end
	if data.AbilityId == "BlazeRush" and KorrinFx.Ready then
		local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
		if casterRoot then
			KorrinFx.Rush(casterRoot, data.From, data.To, data.Startup, data.Duration, Config.Arena.FloorY)
			-- his fist burns from the end of the charge until the primed uppercut (or the window closes)
			local prime = definition and definition.PrimeCombo
			local charged = data.Startup + data.Duration
			if prime then
				task.delay(charged, KorrinFx.Primed, casterRoot, to - from, prime.Window - charged)
			end
		end
		return
	end
	if data.AbilityId == "Surf" and MarenFx.Ready then
		local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
		if casterRoot then
			MarenFx.Surf(casterRoot, data.From, data.To, data.Startup, data.Duration, Config.Arena.FloorY)
		end
		return
	end
	if data.AbilityId == "Tumble" and LioraFx.Ready then
		LioraFx.DustPop(data.From, to - from, Config.Arena.FloorY)
		local casterRoot = data.Caster and data.Caster:FindFirstChild("HumanoidRootPart") :: BasePart?
		if casterRoot then
			LioraFx.RollTrail(casterRoot, to - from, data.Startup + data.Duration, Config.Arena.FloorY)
		end
		return
	end
	-- The streak marks the path once the charge actually starts moving. (A combo step that dashes has its
	-- Dash on the step, not the base definition.)
	if definition and definition.Dash and definition.Dash.Telegraph then
		task.delay(data.Startup, GlowFx.Streak, from, to, color, smoke)
		return
	end
	GlowFx.Streak(from, to, color, smoke)
end

function handlers.Death(data)
	if data.Target then
		clearTelegraphs(data.Target)
	end
	local position = data.Position
	if not position then
		return
	end
	if data.Target and data.Target:GetAttribute("Objective") == true then
		return -- the centre orb: its own break effect (the arena event FX) is the death effect
	end
	if data.Target and (data.Target:GetAttribute("IsMob") == true or data.Target:GetAttribute("TeamId") == "Mobs") then
		-- (polish step 8) a mob's death is MobBody's death clip plus CombatFeelController's small coloured burst: the
		-- violet Nova on top of every mob was the white-out when an AoE killed a pack (audit shot 41)
		return
	end
	GlowFx.Nova(floorPoint(position, 0.8), Color3.fromRGB(200, 160, 255), 5, Color3.fromRGB(50, 40, 70))
end

local function updateTelegraphs()
	local clock = os.clock()
	for i = #telegraphs, 1, -1 do
		local telegraph = telegraphs[i]
		if not telegraph.Root.Parent then
			destroyTelegraph(telegraph)
			table.remove(telegraphs, i)
		elseif clock >= telegraph.EndsAt then
			destroyTelegraph(telegraph)
			table.remove(telegraphs, i)
			if telegraph.OnComplete then
				telegraph.OnComplete()
			end
		else
			placeTelegraph(telegraph)
		end
	end
end

local function updateProjectiles()
	updateTelegraphs()
	local now = workspace:GetServerTimeNow()
	for id, projectile in projectiles do
		local elapsed = now - projectile.StartTime
		local distance = math.clamp(projectile.Speed * elapsed, 0, projectile.Range)
		local position = projectile.Origin + projectile.Direction * distance
		if projectile.Dagger then
			NyxDaggerFx.Move(projectile.Dagger, position, projectile.Direction)
		elseif projectile.Vex then
			VexFx.Move(projectile.Vex, position, projectile.Direction)
		elseif projectile.Liora then
			LioraFx.Move(projectile.Liora, position, projectile.Direction)
		elseif projectile.Korrin then
			KorrinFx.Move(projectile.Korrin, position, projectile.Direction)
		elseif projectile.Thessa then
			ThessaFx.Move(projectile.Thessa, position, projectile.Direction)
		elseif projectile.Maren then
			MarenFx.Move(projectile.Maren, position, projectile.Direction)
		elseif projectile.Glow then
			GlowFx.PlaceProjectile(projectile.Glow, position, projectile.Direction)
		end
		-- Safety net if an end event is ever lost.
		if elapsed > projectile.Range / projectile.Speed + 2 and projectile.Liora then
			LioraFx.Finish(projectile.Liora, position, projectile.Direction, "Expired", Config.Arena.FloorY)
			projectiles[id] = nil
		elseif elapsed > projectile.Range / projectile.Speed + 2 and projectile.Korrin then
			KorrinFx.Finish(projectile.Korrin, position, projectile.Direction, "Expired")
			projectiles[id] = nil
		elseif elapsed > projectile.Range / projectile.Speed + 2 and projectile.Thessa then
			ThessaFx.Finish(projectile.Thessa, position, projectile.Direction, "Expired")
			projectiles[id] = nil
		elseif elapsed > projectile.Range / projectile.Speed + 2 and projectile.Maren then
			MarenFx.Finish(projectile.Maren, position, projectile.Direction, "Expired", false, Config.Arena.FloorY)
			projectiles[id] = nil
		elseif elapsed > projectile.Range / projectile.Speed + 2 then
			local part = if projectile.Dagger then projectile.Dagger.Part
				elseif projectile.Vex then projectile.Vex.Part
				elseif projectile.Liora then projectile.Liora.Part
				else (projectile.Glow :: GlowFx.Projectile).Part
			part:Destroy()
			projectiles[id] = nil
		end
	end
end

-- ----------------------------------------------------------------------- champion FX registry

-- Folder modules offered events ahead of Mammon / Plutus, in this order (effects.gd's); the rest of the
-- folder comes after them, sorted by name.
local CHAMPIONS_FIRST = { "BrontFx", "SkadiFx", "LyraFx", "TamamoFx", "KhepriFx" }

local function loadChampionModules()
	local folder = script.Parent:FindFirstChild("Champions")
	if not folder then
		return
	end
	local found: { ModuleScript } = {}
	for _, child in folder:GetChildren() do
		if child:IsA("ModuleScript") then
			table.insert(found, child)
		end
	end
	table.sort(found, function(a, b)
		return a.Name < b.Name
	end)
	for _, module in found do
		local ok, result = pcall(require, module)
		if not ok then
			warn("[EffectsController] champion FX", module.Name, "failed to load:", result)
		elseif typeof(result) ~= "table" or typeof(result.Handle) ~= "function" then
			warn("[EffectsController] champion FX", module.Name, "has no Handle(kind, data); skipped")
		else
			if typeof(result.Start) == "function" then
				local started, err = pcall(result.Start)
				if not started then
					warn("[EffectsController] champion FX", module.Name, "Start failed:", err)
				end
			end
			championModules[module.Name] = result
		end
	end
	for _, name in CHAMPIONS_FIRST do
		local fx = championModules[name]
		if fx then
			table.insert(championsFirst, { Name = name, Module = fx })
		end
	end
	for _, module in found do
		local fx = championModules[module.Name]
		if fx and not table.find(CHAMPIONS_FIRST, module.Name) then
			table.insert(championsAfter, { Name = module.Name, Module = fx })
		end
	end
end

-- Offers an event to one champion module; true when it claims it. A module that errors is warned about
-- (once per event kind) and treated as not claiming, so the generic effect still draws.
local function offer(entry: ChampionEntry, kind: string, data): boolean
	local ok, claimed = pcall(entry.Module.Handle, kind, data)
	if not ok then
		local key = entry.Name .. "/" .. kind
		if not championErrors[key] then
			championErrors[key] = true
			warn("[EffectsController] champion FX", entry.Name, "errored on", kind, ":", claimed)
		end
		return false
	end
	return claimed == true
end

-- Shared helpers for champion modules (they require EffectsController lazily or at load: it has finished
-- loading by the time Start requires them).
EffectsController.AbilityColor = function(abilityId: string?): Color3
	return abilityColor(abilityId)
end
EffectsController.FloatingText = function(model: Model, text: string, color: Color3, scale: number)
	floatingText(model, text, color, scale)
end
EffectsController.Flash = function(model: Model, color: Color3)
	flash(model, color)
end
-- The telegraphed-charge lane (Bront's Charge), locked to from -> to, filling over `duration`.
EffectsController.ChargeLane = function(caster: Model?, definition, from: Vector3, to: Vector3, duration: number)
	chargeLane(caster, definition, from, to, duration)
end
-- Where a combatant is aiming on the floor plane (our own: the cursor direction).
EffectsController.FlatFacing = function(root: BasePart): Vector3
	return flatFacing(root)
end
-- The folder client effects are parented to.
function EffectsController.GetFolder(): Folder
	return effectsFolder
end

function EffectsController.Start()
	effectsFolder = Instance.new("Folder")
	effectsFolder.Name = "ClientEffects"
	effectsFolder.Parent = workspace
	ToonFx.Init(effectsFolder)
	GlowFx.Init(effectsFolder)
	NyxDaggerFx.Init(effectsFolder)
	NightfallFx.Init(effectsFolder)
	VexFx.Init(effectsFolder)
	LioraFx.Init(effectsFolder)
	KorrinFx.Init(effectsFolder)
	ThessaFx.Init(effectsFolder)
	MarenFx.Init(effectsFolder)
	MammonFx.Init(effectsFolder)
	PlutusFx.Init(effectsFolder)
	CastIndicators.Start(effectsFolder)

	playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	loadChampionModules()

	CombatEvent.OnClientEvent:Connect(function(kind: string, data)
		-- the skillshot cast indicators read casts / releases / interrupts but never claim an event
		local ok, err = pcall(CastIndicators.OnEvent, kind, data)
		if not ok then
			warn("[EffectsController] CastIndicators:", err)
		end
		for _, entry in championsFirst do
			if offer(entry, kind, data) then
				return
			end
		end
		if MammonFx.Ready and MammonFx.Handle(kind, data) then
			return
		end
		if PlutusFx.Ready and PlutusFx.Handle(kind, data) then
			return
		end
		for _, entry in championsAfter do
			if offer(entry, kind, data) then
				return
			end
		end
		local handler = handlers[kind]
		if handler then
			handler(data)
		end
	end)
	AbilityController.AimStarted:Connect(startAimPreview)
	AbilityController.AimEnded:Connect(endAimPreview)
	DashController.Started:Connect(function(definition, origin: Vector3, destination: Vector3)
		chargeLane(player.Character, definition, origin, destination, definition.Dash.Startup)
	end)
	DashController.Collided:Connect(function(definition, enemy: Model, direction: Vector3)
		dashImpact(definition.Id, enemy, direction)
	end)
	-- After ArenaAim (Camera + 2), so our own telegraphs use this frame's cursor direction.
	RunService:BindToRenderStep("ArenaEffects", Enum.RenderPriority.Camera.Value + 4, updateProjectiles)
end

return EffectsController
