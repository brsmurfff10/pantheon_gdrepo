-- Pantheon Online mounts on the client (roblox/ONLINE.md "Wave 3: the Living World", stream E).
--  * X (in the world): OnlineAction "Mount" (the server toggles: summon cast / dismount; Services/Online/MountService).
--  * Every client renders every mounted player's mount (player attributes Mounted + MountId): a procedural model of
--    anchored Parts (ellipsoids, blocks, wheels) in Workspace.OnlineMounts, built from Shared/Online/Mounts Style +
--    Colors, at ground level under the character's root, facing its LookVector, sized for the 3x toon bodies. The rider
--    sits SeatHeight studs up (builder A raises the body while Mounted). Animated every frame: a gallop bob and pitch,
--    leg swing (trot / bound / gallop phase per style), tail and lantern sway, chariot wheels rolling with the distance
--    travelled, the skiff's hover and wing flutter, and dust (mist for the Nightmare, sparkles for the Skiff).
--  * Summon: while a player's MountCast attribute is set a gather swirl plays at their feet (and the local player
--    gets a cast bar); mounting bursts sparkles + a gold ring and fades the mount in; dismounting puffs and fades out.
--   MountController.Start()
--   MountController.SeatHeight(player) -> number?   the seat height of their current mount (nil when on foot)
--   MountController.Preview(mountId) -> Model?        a still copy for ViewportFrames
--   MountController.State() -> { Owned = { mountId }, Mount = mountId? }   the local hero's stable ("Mounts" event)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mounts = require(Shared:WaitForChild("Online"):WaitForChild("Mounts"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local MountController = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local FADE_IN = 0.3
local FADE_OUT = 0.25

local folder: Folder
local started = false
local mountState: { Owned: { string }, Mount: string? } = { Owned = {}, Mount = nil } -- the latest "Mounts" event

----------------------------------------------------------------------------------------------------
-- Model specs (local space: origin on the ground under the root, forward = -Z, up = +Y)
----------------------------------------------------------------------------------------------------

type Spec = {
	Name: string,
	Parent: string?,
	Joint: CFrame,
	Offset: CFrame,
	Size: Vector3,
	Kind: string, -- "Ball" | "Block" | "Cyl" | "Wedge"
	Color: Color3,
	Material: Enum.Material?,
	Transparency: number?,
	Anim: string?,
	Phase: number?,
	Radius: number?, -- wheels
	Light: { Color: Color3, Range: number, Brightness: number }?,
}

local rad = math.rad
local function cf(x: number, y: number, z: number, rx: number?, ry: number?, rz: number?): CFrame
	return CFrame.new(x, y, z) * CFrame.Angles(rad(rx or 0), rad(ry or 0), rad(rz or 0))
end
local ID = CFrame.identity

local function darken(c: Color3, a: number): Color3
	return c:Lerp(Color3.new(0, 0, 0), a)
end
local function lighten(c: Color3, a: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), a)
end

local function spec(name: string, parent: string?, joint: CFrame, offset: CFrame, size: Vector3, kind: string, color: Color3, extra: any?): Spec
	local s: any = { Name = name, Parent = parent, Joint = joint, Offset = offset, Size = size, Kind = kind, Color = color }
	for k, v in extra or {} do
		s[k] = v
	end
	return s
end

-- Four legs on `parent`: hips at (±x, y, ±z) relative to the body joint, `len` long, phases by gait.
local function legs(out: { Spec }, parent: string, x: number, y: number, zFront: number, zBack: number, len: number, width: number, color: Color3, hoof: Color3, gait: string, extra: any?)
	local phases = if gait == "Bound"
		then { FL = 0, FR = 0.25, BL = math.pi, BR = math.pi + 0.25 }
		elseif gait == "Gallop" then { FL = 0, FR = 0.5, BL = math.pi * 0.9, BR = math.pi * 0.9 + 0.5 }
		else { FL = 0, FR = math.pi, BL = math.pi, BR = 0 } -- trot: diagonal pairs
	for _, leg in { { "FL", -x, zFront }, { "FR", x, zFront }, { "BL", -x, zBack }, { "BR", x, zBack } } do
		local name = "Leg" .. leg[1]
		table.insert(out, spec(name, parent, cf(leg[2], y, leg[3]), cf(0, -len / 2, 0), Vector3.new(width, len, width), "Ball", color, {
			Anim = "Leg",
			Phase = phases[leg[1]],
			Transparency = extra and extra.Transparency,
			Material = extra and extra.Material,
		}))
		table.insert(out, spec(name .. "Hoof", name, cf(0, -len + 0.15, -0.08), ID, Vector3.new(width * 1.25, 0.32, width * 1.5), "Ball", hoof, {
			Material = extra and extra.HoofMaterial,
			Transparency = extra and extra.HoofTransparency,
		}))
	end
end

local function horse(out: { Spec }, prefix: string, at: CFrame, c: any, ghost: boolean)
	local body = prefix .. "Body"
	local glass = if ghost then 0.3 else nil
	local mat = if ghost then Enum.Material.Glass else nil
	table.insert(out, spec(body, nil, at, ID, Vector3.new(1.8, 1.9, 4.1), "Ball", c.Body, { Anim = "Body", Transparency = glass, Material = mat }))
	table.insert(out, spec(prefix .. "Chest", body, cf(0, 0.1, -1.4), ID, Vector3.new(1.7, 1.8, 1.8), "Ball", c.Body, { Transparency = glass, Material = mat }))
	table.insert(out, spec(prefix .. "Neck", body, cf(0, 0.55, -1.75, -32), cf(0, 1.05, 0), Vector3.new(0.85, 2.3, 1.05), "Ball", c.Body, { Anim = "Neck", Transparency = glass, Material = mat }))
	local neck = prefix .. "Neck"
	table.insert(out, spec(prefix .. "Head", neck, cf(0, 2.05, -0.1, 5), cf(0, 0, -0.55), Vector3.new(0.8, 0.85, 1.85), "Ball", c.Body, { Transparency = glass, Material = mat }))
	local head = prefix .. "Head"
	for side = -1, 1, 2 do
		table.insert(out, spec(prefix .. "Ear" .. side, head, cf(side * 0.25, 0.45, 0.15, 0, 0, side * -12), ID, Vector3.new(0.22, 0.5, 0.18), "Ball", c.Body, { Anim = "Ear", Phase = side }))
		table.insert(out, spec(prefix .. "Eye" .. side, head, cf(side * 0.36, 0.15, -0.35), ID, Vector3.new(0.14, 0.2, 0.2), "Ball", if ghost then c.Glow else Color3.fromRGB(20, 16, 24), { Material = if ghost then Enum.Material.Neon else nil }))
	end
	table.insert(out, spec(prefix .. "Mane", neck, cf(0, 0.95, 0.45), ID, Vector3.new(0.3, 2.1, 0.5), "Block", if ghost then c.Glow else c.Accent, {
		Material = if ghost then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		Transparency = if ghost then 0.25 else nil,
	}))
	table.insert(out, spec(prefix .. "Tail", body, cf(0, 0.45, 2.0, 35), cf(0, 0, 0.95), Vector3.new(0.45, 0.6, 2.1), "Ball", if ghost then c.Glow else c.Accent, {
		Anim = "Tail",
		Material = if ghost then Enum.Material.Neon else nil,
		Transparency = if ghost then 0.25 else nil,
	}))
	legs(out, body, 0.55, -0.55, -1.35, 1.35, 2.45, 0.5, c.Body, if ghost then c.Glow else c.Trim, "Gallop", {
		Transparency = if ghost then 0.45 else nil,
		Material = mat,
		HoofMaterial = if ghost then Enum.Material.Neon else nil,
	})
end

local BUILDERS: { [string]: (any) -> { Spec } } = {}

BUILDERS.Strider = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 2.9, 0), ID, Vector3.new(2.3, 1.9, 4.8), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Belly", "Body", cf(0, -0.35, 0), ID, Vector3.new(2.0, 1.3, 4.0), "Ball", lighten(c.Body, 0.25)))
	table.insert(out, spec("Hump", "Body", cf(0, 0.85, 1.4), ID, Vector3.new(1.5, 1.0, 1.4), "Ball", c.Body))
	table.insert(out, spec("Blanket", "Body", cf(0, 0.78, -0.1), ID, Vector3.new(2.25, 0.22, 2.0), "Block", c.Trim))
	table.insert(out, spec("Saddle", "Body", cf(0, 0.98, -0.1), ID, Vector3.new(1.6, 0.4, 1.5), "Block", c.Accent))
	table.insert(out, spec("Neck", "Body", cf(0, 0.55, -2.0, -28), cf(0, 1.15, 0), Vector3.new(0.85, 2.6, 0.9), "Ball", c.Body, { Anim = "Neck" }))
	table.insert(out, spec("Head", "Neck", cf(0, 2.35, 0, 28), cf(0, 0, -0.5), Vector3.new(1.0, 0.85, 1.75), "Ball", c.Body))
	table.insert(out, spec("Crest", "Head", cf(0, 0.5, 0.25), ID, Vector3.new(0.18, 0.75, 1.1), "Wedge", c.Accent))
	for side = -1, 1, 2 do
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.42, 0.18, -0.45), ID, Vector3.new(0.16, 0.22, 0.22), "Ball", Color3.fromRGB(24, 18, 16)))
		table.insert(out, spec("Bag" .. side, "Body", cf(side * 1.2, 0.1, 0.9), ID, Vector3.new(0.45, 0.8, 0.9), "Block", c.Trim))
	end
	table.insert(out, spec("Tail", "Body", cf(0, 0.0, 2.25, 22), cf(0, 0, 1.45), Vector3.new(0.6, 0.55, 3.0), "Ball", c.Body, { Anim = "Tail" }))
	table.insert(out, spec("TailTip", "Tail", cf(0, 0, 2.9), ID, Vector3.new(0.3, 0.6, 0.7), "Wedge", c.Accent))
	legs(out, "Body", 0.8, -0.45, -1.55, 1.55, 2.5, 0.55, c.Body, darken(c.Trim, 0.3), "Trot")
	return out
end

BUILDERS.Chariot = function(c)
	local out: { Spec } = {}
	-- the car under the rider
	table.insert(out, spec("Car", nil, cf(0, 1.35, 0.2), ID, Vector3.new(2.5, 0.3, 2.2), "Block", c.Accent, { Anim = "Car", Material = Enum.Material.Metal }))
	table.insert(out, spec("Front", "Car", cf(0, 0.75, -1.05), ID, Vector3.new(2.5, 1.3, 0.22), "Block", c.Accent, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Sun", "Front", cf(0, 0.1, -0.14, 0, 90, 0), ID, Vector3.new(0.12, 1.0, 1.0), "Cyl", c.Glow, { Material = Enum.Material.Neon }))
	table.insert(out, spec("Rim", "Front", cf(0, 0.68, 0), ID, Vector3.new(2.6, 0.16, 0.34), "Block", c.Trim, { Material = Enum.Material.Metal }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Side" .. side, "Car", cf(side * 1.2, 0.5, 0.1), ID, Vector3.new(0.18, 0.8, 1.9), "Block", c.Accent, { Material = Enum.Material.Metal }))
		table.insert(out, spec("Wheel" .. side, "Car", cf(side * 1.5, -0.15, 0.15), ID, Vector3.new(0.3, 2.4, 2.4), "Cyl", c.Trim, { Anim = "Wheel", Radius = 1.2, Material = Enum.Material.Metal }))
		table.insert(out, spec("Hub" .. side, "Wheel" .. side, cf(side * 0.08, 0, 0), ID, Vector3.new(0.34, 0.6, 0.6), "Cyl", c.Accent, { Material = Enum.Material.Metal }))
		table.insert(out, spec("SpokeA" .. side, "Wheel" .. side, ID, ID, Vector3.new(0.34, 2.15, 0.16), "Block", c.Accent))
		table.insert(out, spec("SpokeB" .. side, "Wheel" .. side, ID, ID, Vector3.new(0.34, 0.16, 2.15), "Block", c.Accent))
	end
	table.insert(out, spec("Pole", "Car", cf(0, 0.1, -2.6), ID, Vector3.new(0.22, 0.22, 3.4), "Block", c.Trim, { Material = Enum.Material.Wood }))
	-- the horse in front
	horse(out, "H", cf(0, 2.75, -5.4), c, false)
	table.insert(out, spec("HPlume", "HHead", cf(0, 0.6, 0.35), ID, Vector3.new(0.22, 0.7, 0.5), "Ball", c.Glow, { Material = Enum.Material.Neon }))
	table.insert(out, spec("HHarness", "HBody", cf(0, 0.2, -0.8), ID, Vector3.new(1.9, 0.3, 0.4), "Block", c.Accent, { Material = Enum.Material.Metal }))
	return out
end

BUILDERS.Fox = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 2.55, 0), ID, Vector3.new(2.0, 1.75, 4.4), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Chest", "Body", cf(0, -0.15, -1.55), ID, Vector3.new(1.7, 1.6, 1.6), "Ball", c.Accent))
	table.insert(out, spec("Saddle", "Body", cf(0, 0.85, 0), ID, Vector3.new(1.7, 0.35, 1.6), "Block", c.Trim))
	table.insert(out, spec("SaddleRope", "Body", cf(0, 0.68, 0), ID, Vector3.new(2.05, 0.14, 0.3), "Block", GOLD))
	table.insert(out, spec("Head", "Body", cf(0, 0.95, -2.35), ID, Vector3.new(1.45, 1.25, 1.4), "Ball", c.Body, { Anim = "Neck" }))
	table.insert(out, spec("Snout", "Head", cf(0, -0.2, -0.8), ID, Vector3.new(0.6, 0.5, 1.0), "Ball", c.Accent))
	table.insert(out, spec("Nose", "Snout", cf(0, 0.1, -0.48), ID, Vector3.new(0.2, 0.16, 0.16), "Ball", Color3.fromRGB(28, 20, 22)))
	for side = -1, 1, 2 do
		table.insert(out, spec("Ear" .. side, "Head", cf(side * 0.42, 0.75, 0.05, 0, 0, side * -14), ID, Vector3.new(0.45, 0.95, 0.28), "Ball", c.Body, { Anim = "Ear", Phase = side }))
		table.insert(out, spec("EarTip" .. side, "Ear" .. side, cf(0, 0.36, 0), ID, Vector3.new(0.3, 0.3, 0.2), "Ball", Color3.fromRGB(36, 26, 28)))
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.4, 0.15, -0.55), ID, Vector3.new(0.16, 0.24, 0.16), "Ball", Color3.fromRGB(28, 20, 22)))
		table.insert(out, spec("Tail" .. side, "Body", cf(side * 0.35, 0.3, 2.0, -25, side * 12, 0), cf(0, 0, 1.5), Vector3.new(1.05, 1.05, 3.1), "Ball", c.Body, { Anim = "Tail", Phase = side * 0.8 }))
		table.insert(out, spec("TailTip" .. side, "Tail" .. side, cf(0, 0, 2.85), ID, Vector3.new(0.85, 0.85, 1.0), "Ball", c.Accent))
	end
	-- the lantern on a cord from the right tail
	table.insert(out, spec("Cord", "Tail1", cf(0, 0.35, 2.4), cf(0, -0.45, 0), Vector3.new(0.08, 0.9, 0.08), "Block", Color3.fromRGB(60, 40, 30), { Anim = "Lantern" }))
	table.insert(out, spec("Lantern", "Cord", cf(0, -1.0, 0), cf(0, -0.4, 0), Vector3.new(0.75, 0.95, 0.75), "Ball", c.Glow, {
		Material = Enum.Material.Neon,
		Light = { Color = c.Glow, Range = 14, Brightness = 1.6 },
	}))
	table.insert(out, spec("LanternCap", "Lantern", cf(0, 0.05, 0), ID, Vector3.new(0.6, 0.14, 0.6), "Block", c.Trim))
	table.insert(out, spec("LanternBase", "Lantern", cf(0, -0.85, 0), ID, Vector3.new(0.5, 0.12, 0.5), "Block", c.Trim))
	legs(out, "Body", 0.6, -0.45, -1.45, 1.45, 2.0, 0.5, c.Body, Color3.fromRGB(36, 26, 28), "Bound")
	return out
end

BUILDERS.Nightmare = function(c)
	local out: { Spec } = {}
	horse(out, "", cf(0, 2.95, 0), c, true)
	table.insert(out, spec("Saddle", "Body", cf(0, 0.92, 0.1), ID, Vector3.new(1.4, 0.35, 1.4), "Block", c.Accent))
	table.insert(out, spec("SaddleTrim", "Body", cf(0, 0.8, 0.1), ID, Vector3.new(1.9, 0.14, 1.6), "Block", c.Trim, { Material = Enum.Material.Neon, Transparency = 0.3 }))
	table.insert(out, spec("Wisp", "Body", cf(0, 0, 0), ID, Vector3.new(0.4, 0.4, 0.4), "Ball", c.Glow, {
		Transparency = 1,
		Light = { Color = c.Glow, Range = 16, Brightness = 1.4 },
	}))
	return out
end

BUILDERS.Skiff = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Hull", nil, cf(0, 1.75, 0.2), ID, Vector3.new(2.6, 1.1, 6.0), "Ball", c.Body, { Anim = "Hover", Material = Enum.Material.Metal }))
	table.insert(out, spec("Deck", "Hull", cf(0, 0.48, 0), ID, Vector3.new(2.0, 0.2, 4.2), "Block", c.Accent))
	table.insert(out, spec("Keel", "Hull", cf(0, -0.45, 0), ID, Vector3.new(0.5, 0.4, 5.0), "Block", c.Trim, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Prow", "Hull", cf(0, 0.75, -3.0), ID, Vector3.new(1.3, 1.05, 1.3), "Ball", c.Body, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Sun", "Prow", cf(0, 1.15, 0.1, 0, 90, 0), ID, Vector3.new(0.16, 1.6, 1.6), "Cyl", c.Glow, {
		Material = Enum.Material.Neon,
		Anim = "Spin",
		Light = { Color = c.Glow, Range = 16, Brightness = 1.8 },
	}))
	table.insert(out, spec("Stern", "Hull", cf(0, 0.6, 2.75, 30), cf(0, 0.7, 0), Vector3.new(0.55, 1.6, 0.55), "Ball", c.Body, { Material = Enum.Material.Metal }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Horn" .. side, "Prow", cf(side * 0.4, 0.15, -0.55, -30, side * -20, 0), cf(0, 0, -0.35), Vector3.new(0.18, 0.18, 0.8), "Block", c.Trim, { Material = Enum.Material.Metal }))
		table.insert(out, spec("Wing" .. side, "Hull", cf(side * 1.15, 0.45, 0.3), cf(side * 0.9, 0, 0), Vector3.new(1.8, 0.12, 3.0), "Ball", c.Accent, {
			Anim = "Wing",
			Phase = side,
			Material = Enum.Material.Glass,
			Transparency = 0.15,
		}))
		table.insert(out, spec("Rail" .. side, "Hull", cf(side * 1.05, 0.7, 0), ID, Vector3.new(0.14, 0.24, 4.2), "Block", c.Trim, { Material = Enum.Material.Metal }))
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Instances
----------------------------------------------------------------------------------------------------

type Built = {
	Spec: Spec,
	Part: BasePart,
	BaseTransparency: number,
}

type Rig = {
	Player: Player,
	MountId: string,
	Def: any,
	Model: Model,
	Parts: { Built },
	ByName: { [string]: Built },
	PartList: { BasePart },
	Dust: ParticleEmitter?,
	DustPart: BasePart,
	Phase: number,
	Distance: number,
	Yaw: number?,
	Speed: number,
	LastPos: Vector3?,
	Alpha: number, -- fade 0..1
	Leaving: boolean,
	Born: number,
}

local rigs: { [Player]: Rig } = {}

local function makePart(s: Spec): BasePart
	local part: BasePart
	if s.Kind == "Wedge" then
		part = Instance.new("WedgePart")
	else
		local p = Instance.new("Part")
		if s.Kind == "Cyl" then
			p.Shape = Enum.PartType.Cylinder
		end
		part = p
	end
	part.Name = s.Name
	part.Size = s.Size
	part.Color = s.Color
	part.Material = s.Material or Enum.Material.SmoothPlastic
	part.Transparency = s.Transparency or 0
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if s.Kind == "Ball" then
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = part
	end
	if s.Light then
		local light = Instance.new("PointLight")
		light.Color = s.Light.Color
		light.Range = s.Light.Range
		light.Brightness = s.Light.Brightness
		light.Shadows = false
		light.Parent = part
	end
	return part
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

local function dustFor(def: any, part: BasePart): ParticleEmitter
	if def.Style == "Skiff" then
		return emitter(part, {
			Texture = SPARKLE,
			Color = ColorSequence.new(def.Colors.Glow),
			LightEmission = 1,
			Rate = 18,
			Lifetime = NumberRange.new(0.6, 1.1),
			Speed = NumberRange.new(0.5, 2),
			SpreadAngle = Vector2.new(60, 60),
			Acceleration = Vector3.new(0, -2, 0),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) }),
			Transparency = NumberSequence.new(0.1, 1),
		})
	end
	local ghost = def.Style == "Nightmare"
	return emitter(part, {
		Texture = SMOKE,
		Color = ColorSequence.new(if ghost then def.Colors.Glow else Color3.fromRGB(214, 190, 150)),
		LightEmission = if ghost then 0.6 else 0,
		Rate = 0,
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(1, 3),
		SpreadAngle = Vector2.new(70, 20),
		Acceleration = Vector3.new(0, 1.5, 0),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 2.2) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, if ghost then 0.5 else 0.55), NumberSequenceKeypoint.new(1, 1) }),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-40, 40),
	})
end

local function build(target: Player, mountId: string): Rig?
	local def = Mounts.Get(mountId)
	local builder = def and BUILDERS[def.Style]
	if not def or not builder then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = `{target.Name}_{mountId}`
	local rig: Rig = {
		Player = target,
		MountId = mountId,
		Def = def,
		Model = model,
		Parts = {},
		ByName = {},
		PartList = {},
		Dust = nil,
		DustPart = nil :: any,
		Phase = 0,
		Distance = 0,
		Yaw = nil,
		Speed = 0,
		LastPos = nil,
		Alpha = 0,
		Leaving = false,
		Born = os.clock(),
	}
	for _, s in builder(def.Colors) do
		local part = makePart(s)
		local built: Built = { Spec = s, Part = part, BaseTransparency = part.Transparency }
		part.Transparency = 1
		part.Parent = model
		table.insert(rig.Parts, built)
		rig.ByName[s.Name] = built
		table.insert(rig.PartList, part)
	end
	local dustPart = Instance.new("Part")
	dustPart.Name = "Dust"
	dustPart.Size = Vector3.new(2, 0.2, 3)
	dustPart.Transparency = 1
	dustPart.Anchored = true
	dustPart.CanCollide = false
	dustPart.CanQuery = false
	dustPart.CanTouch = false
	dustPart.Parent = model
	rig.DustPart = dustPart
	rig.Dust = dustFor(def, dustPart)
	model.Parent = folder
	return rig
end

----------------------------------------------------------------------------------------------------
-- Animation
----------------------------------------------------------------------------------------------------

local function rootOf(target: Player): (Model?, BasePart?)
	local character = target.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if character and root and root:IsA("BasePart") then
		return character, root
	end
	return nil, nil
end

local function feetOf(character: Model, root: BasePart): Vector3
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local y
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		y = root.Position.Y - (humanoid.HipHeight + root.Size.Y / 2)
	elseif humanoid then
		y = root.Position.Y - root.Size.Y / 2 - 2
	else
		y = root.Position.Y - root.Size.Y / 2
	end
	return Vector3.new(root.Position.X, y, root.Position.Z)
end

local function angleLerp(a: number, b: number, t: number): number
	local d = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + d * t
end

local function animOf(s: Spec, rig: Rig, move: number, t: number): CFrame
	local anim = s.Anim
	if not anim then
		return ID
	end
	local phase = rig.Phase
	local p = s.Phase or 0
	if anim == "Body" then
		local bob = math.abs(math.sin(phase)) * 0.32 * move + math.sin(t * 2.2) * 0.04
		return CFrame.new(0, bob, 0) * CFrame.Angles(math.sin(phase * 2) * 0.05 * move, 0, math.sin(phase) * 0.03 * move)
	elseif anim == "Car" then
		return CFrame.new(0, math.abs(math.sin(rig.Distance * 0.9)) * 0.07 * move, 0) * CFrame.Angles(0, 0, math.sin(rig.Distance * 0.6) * 0.02 * move)
	elseif anim == "Leg" then
		return CFrame.Angles(math.sin(phase + p) * 0.7 * move + math.sin(t * 1.3 + p) * 0.02, 0, 0)
	elseif anim == "Neck" then
		return CFrame.Angles(math.sin(phase * 2 + 0.6) * 0.1 * move + math.sin(t * 1.4) * 0.04, 0, 0)
	elseif anim == "Tail" then
		return CFrame.Angles(math.sin(phase * 2) * 0.12 * move, math.sin(t * 2.4 + p) * (0.25 + 0.15 * move), 0)
	elseif anim == "Ear" then
		local twitch = if math.sin(t * 0.9 + p * 2) > 0.96 then 0.35 else 0
		return CFrame.Angles(-0.1 * move, 0, twitch * p)
	elseif anim == "Wheel" then
		return CFrame.Angles(-rig.Distance / (s.Radius or 1.2), 0, 0)
	elseif anim == "Lantern" then
		return CFrame.Angles(math.sin(t * 3.1) * 0.22 + 0.35 * move + math.sin(phase * 2) * 0.12 * move, 0, math.sin(t * 2.3) * 0.15)
	elseif anim == "Hover" then
		return CFrame.new(0, math.sin(t * 2) * 0.28, 0) * CFrame.Angles(math.sin(t * 1.3) * 0.03 - 0.06 * move, 0, math.sin(t * 1.7) * 0.05)
	elseif anim == "Wing" then
		return CFrame.Angles(0, 0, p * (math.sin(t * 7) * 0.12 + 0.1 * move))
	elseif anim == "Spin" then
		return CFrame.Angles(t * 0.8, 0, 0)
	end
	return ID
end

local function step(rig: Rig, dt: number, t: number)
	local character, root = rootOf(rig.Player)
	if not character or not root then
		return false
	end
	local feet = feetOf(character, root)
	-- speed from movement (other players' velocity replicates poorly; positions are reliable)
	local speed = 0
	if rig.LastPos then
		local delta = feet - rig.LastPos
		speed = Vector3.new(delta.X, 0, delta.Z).Magnitude / math.max(dt, 1 / 240)
		if speed > 80 then
			speed = 0 -- a teleport
		end
	end
	rig.LastPos = feet
	rig.Speed += (speed - rig.Speed) * math.clamp(dt * 8, 0, 1)
	local move = math.clamp(rig.Speed / 14, 0, 1)
	rig.Phase += dt * rig.Speed * 0.5
	rig.Distance += dt * rig.Speed

	local look = root.CFrame.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	rig.Yaw = if rig.Yaw then angleLerp(rig.Yaw :: number, yaw, math.clamp(dt * 12, 0, 1)) else yaw
	local base = CFrame.new(feet) * CFrame.Angles(0, rig.Yaw :: number, 0)

	-- fade
	if rig.Leaving then
		rig.Alpha = math.max(rig.Alpha - dt / FADE_OUT, 0)
	else
		rig.Alpha = math.min(rig.Alpha + dt / FADE_IN, 1)
	end
	local rise = (1 - rig.Alpha) * -0.8

	local joints: { [string]: CFrame } = {}
	local cframes = table.create(#rig.Parts)
	for index, built in rig.Parts do
		local s = built.Spec
		local parentFrame = if s.Parent then joints[s.Parent] else base * CFrame.new(0, rise, 0)
		local joint = (parentFrame or base) * s.Joint * animOf(s, rig, move, t)
		joints[s.Name] = joint
		cframes[index] = joint * s.Offset
		local want = 1 - (1 - built.BaseTransparency) * rig.Alpha
		if math.abs(built.Part.Transparency - want) > 0.01 then
			built.Part.Transparency = want
		end
	end
	workspace:BulkMoveTo(rig.PartList, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	rig.DustPart.CFrame = base * CFrame.new(0, 0.2, 0.6)
	if rig.Dust and rig.Def.Style ~= "Skiff" then
		rig.Dust.Rate = if rig.Leaving then 0 else 26 * move
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- Summon / dismount VFX
----------------------------------------------------------------------------------------------------

local function burst(position: Vector3, color: Color3, count: number, texture: string, speed: number, size: number)
	local holder = Instance.new("Part")
	holder.Size = Vector3.new(3, 0.5, 3)
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Position = position
	holder.Parent = folder
	local e = emitter(holder, {
		Texture = texture,
		Color = ColorSequence.new(color),
		LightEmission = if texture == SPARKLE then 1 else 0.2,
		Rate = 0,
		Lifetime = NumberRange.new(0.5, 1.0),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, if texture == SPARKLE then -4 else 2, 0),
		Drag = 2,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, if texture == SPARKLE then 0 else size * 2.5) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
		Rotation = NumberRange.new(0, 360),
	})
	e:Emit(count)
	task.delay(1.4, function()
		holder:Destroy()
	end)
end

local function fx(): (any, any)
	local Controllers = script.Parent.Parent
	local okT, ToonFx = pcall(require, Controllers:FindFirstChild("ToonFx") :: ModuleScript)
	local okG, GlowFx = pcall(require, Controllers:FindFirstChild("GlowFx") :: ModuleScript)
	return if okT then ToonFx else nil, if okG then GlowFx else nil
end

local function summonBurst(target: Player, def: any)
	local character, root = rootOf(target)
	if not character or not root then
		return
	end
	local feet = feetOf(character, root)
	local glow = def.Colors.Glow
	burst(feet + Vector3.new(0, 2.5, 0), glow, 45, SPARKLE, 14, 0.9)
	burst(feet + Vector3.new(0, 2.5, 0), GOLD, 25, SPARKLE, 8, 0.6)
	burst(feet + Vector3.new(0, 0.4, 0), Color3.fromRGB(230, 214, 180), 10, SMOKE, 5, 1.2)
	local ToonFx = fx()
	if ToonFx then
		pcall(ToonFx.Shockwave, feet + Vector3.new(0, 0.2, 0), glow, 12, 0.55)
	end
	if target == player then
		OnlineUi.Sound("reward_spawn")
	end
end

local function dismountPuff(rig: Rig)
	local character, root = rootOf(rig.Player)
	if character and root then
		local feet = feetOf(character, root)
		burst(feet + Vector3.new(0, 1.2, 0), Color3.fromRGB(230, 214, 180), 12, SMOKE, 5, 1.4)
		burst(feet + Vector3.new(0, 2.0, 0), rig.Def.Colors.Glow, 14, SPARKLE, 8, 0.6)
	end
end

-- summon casts (any player): a gather swirl at the feet while MountCast is set
local gathers: { [Player]: any } = {}

local function stopGather(target: Player)
	local g = gathers[target]
	gathers[target] = nil
	if g then
		local _, GlowFx = fx()
		if GlowFx and type(GlowFx.Stop) == "function" then
			pcall(GlowFx.Stop, g)
		elseif type(g) == "table" and g.Part then
			g.Part:Destroy()
		end
	end
end

-- the local player's cast bar
local castGui: ScreenGui? = nil
local castFill: Frame? = nil
local castLabel: TextLabel? = nil
local castToken = 0

local function buildCastBar()
	local gui = OnlineUi.Gui("OnlineMountCast", 34)
	castGui = gui
	local frame = UiKit.Create("Frame", {
		Name = "Bar",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -196),
		Size = UDim2.fromOffset(260, 34),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(frame, 820)
	castLabel = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = GOLD,
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.3,
		Parent = frame,
	})
	local track = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 19),
		Size = UDim2.new(1, 0, 0, 12),
		BackgroundColor3 = Color3.fromRGB(14, 12, 24),
		BackgroundTransparency = 0.15,
		Parent = frame,
	}, { UiKit.Corner(6) })
	local stroke = UiKit.Stroke(OnlineUi.GoldDeep, 1.5)
	stroke.Parent = track
	castFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		Parent = track,
	}, {
		UiKit.Corner(6),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 240, 190), OnlineUi.GoldDeep), Rotation = 90 }),
	})
end

local function showCastBar(endsAt: number?)
	castToken += 1
	local token = castToken
	local frame = castGui and castGui:FindFirstChild("Bar") :: Frame?
	if not frame or not castFill or not castLabel then
		return
	end
	if not endsAt then
		frame.Visible = false
		return
	end
	local def = Mounts.Get(mountState.Mount)
	castLabel.Text = if def then `Summoning {def.Name}...` else "Summoning..."
	frame.Visible = true
	local remaining = math.max(endsAt - workspace:GetServerTimeNow(), 0.05)
	local total = Mounts.CastTime
	castFill.Size = UDim2.fromScale(math.clamp(1 - remaining / total, 0, 1), 1)
	TweenService:Create(castFill, TweenInfo.new(remaining, Enum.EasingStyle.Linear), { Size = UDim2.fromScale(1, 1) }):Play()
	task.delay(remaining + 0.15, function()
		if token == castToken then
			frame.Visible = false
		end
	end)
end

local function onCastAttribute(target: Player)
	local endsAt = target:GetAttribute("MountCast")
	if typeof(endsAt) == "number" then
		local character, root = rootOf(target)
		if character and root and not gathers[target] then
			local _, GlowFx = fx()
			if GlowFx and type(GlowFx.NewGather) == "function" then
				local ok, g = pcall(GlowFx.NewGather, GOLD, feetOf(character, root) + Vector3.new(0, 1.5, 0))
				if ok then
					gathers[target] = g
				end
			end
		end
	else
		stopGather(target)
	end
	if target == player then
		showCastBar(if typeof(endsAt) == "number" then endsAt else nil)
	end
end

----------------------------------------------------------------------------------------------------
-- Tracking
----------------------------------------------------------------------------------------------------

local function release(rig: Rig)
	if rigs[rig.Player] == rig then
		rigs[rig.Player] = nil
	end
	rig.Leaving = true
	dismountPuff(rig)
	task.delay(FADE_OUT + 0.1, function()
		rig.Model:Destroy()
	end)
	-- keep animating while it fades
	local connection
	connection = RunService.RenderStepped:Connect(function(dt)
		if not rig.Model.Parent or not step(rig, dt, os.clock()) then
			connection:Disconnect()
		end
	end)
end

local function refresh(target: Player)
	local mounted = target:GetAttribute("Mounted") == true
	local mountId = target:GetAttribute("MountId")
	local current = rigs[target]
	if current and (not mounted or current.MountId ~= mountId) then
		release(current)
		current = nil
	end
	if mounted and typeof(mountId) == "string" and not current then
		local rig = build(target, mountId)
		if rig then
			rigs[target] = rig
			summonBurst(target, rig.Def)
		end
	end
end

local function watch(target: Player)
	target:GetAttributeChangedSignal("Mounted"):Connect(function()
		refresh(target)
	end)
	target:GetAttributeChangedSignal("MountId"):Connect(function()
		refresh(target)
	end)
	target:GetAttributeChangedSignal("MountCast"):Connect(function()
		onCastAttribute(target)
	end)
	refresh(target)
end

-- A still copy of a mount (rest pose, feet at the origin, facing -Z) for ViewportFrames (JournalUi's stable).
function MountController.Preview(mountId: string): Model?
	local def = Mounts.Get(mountId)
	local builder = def and BUILDERS[def.Style]
	if not def or not builder then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = mountId
	local joints: { [string]: CFrame } = {}
	for _, s in builder(def.Colors) do
		local part = makePart(s)
		local parentFrame = if s.Parent then joints[s.Parent] else CFrame.identity
		local joint = (parentFrame or CFrame.identity) * s.Joint
		joints[s.Name] = joint
		part.CFrame = joint * s.Offset
		part.Parent = model
	end
	return model
end

-- The local hero's stable: { Owned = { mountId }, Mount = default mountId? } (from OnlineEvent "Mounts").
function MountController.State(): { Owned: { string }, Mount: string? }
	return mountState
end

function MountController.SeatHeight(target: Player): number?
	if target:GetAttribute("Mounted") ~= true then
		return nil
	end
	return Mounts.SeatHeight(target:GetAttribute("MountId"))
end

function MountController.Start()
	if started then
		return
	end
	started = true
	folder = Instance.new("Folder")
	folder.Name = "OnlineMounts"
	folder.Parent = workspace
	buildCastBar()
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Mounts" and type(data) == "table" then
			mountState = {
				Owned = if type(data.Owned) == "table" then data.Owned else {},
				Mount = if typeof(data.Mount) == "string" then data.Mount else nil,
			}
		end
	end)

	for _, target in Players:GetPlayers() do
		watch(target)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(target)
		local rig = rigs[target]
		if rig then
			rigs[target] = nil
			rig.Model:Destroy()
		end
		stopGather(target)
	end)

	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		for target, rig in rigs do
			local ok, alive = pcall(step, rig, dt, t)
			if not ok then
				warn(`[MountController] {alive}`)
				rigs[target] = nil
				rig.Model:Destroy()
			elseif not alive then
				-- no character (respawning): hide until it's back
				for _, built in rig.Parts do
					built.Part.Transparency = 1
				end
				rig.Alpha = 0
				rig.LastPos = nil
			end
		end
		for target, g in gathers do
			local character, root = rootOf(target)
			local endsAt = target:GetAttribute("MountCast")
			if character and root and typeof(endsAt) == "number" then
				local _, GlowFx = fx()
				local progress = math.clamp(1 - (endsAt - workspace:GetServerTimeNow()) / Mounts.CastTime, 0, 1)
				if GlowFx and type(GlowFx.UpdateGather) == "function" then
					pcall(GlowFx.UpdateGather, g, feetOf(character, root) + Vector3.new(0, 1.5, 0), progress)
				end
			else
				stopGather(target)
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Mount", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			OnlineClient.Send("Mount")
		end
	end)
end

return MountController
