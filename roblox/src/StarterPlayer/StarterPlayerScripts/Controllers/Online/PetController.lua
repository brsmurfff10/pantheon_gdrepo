-- Pantheon Online companions on the client (roblox/ONLINE.md "Mounts and Companions", project 4). The server
-- (Services/Online/PetService) owns every companion's logic; this renders and animates them, for every player.
--  * Every player with the attribute PetId (and PetLevel, PetName) gets a model in Workspace.OnlineCompanions: the
--    sculpted toon body when imported (Controllers/Online/CreatureBody: the skinned mesh ReplicatedStorage.VfxMeshes.
--    Pets.<MESH[petId]> with its CreatureKits clips -- Idle, Run or Fly blended by speed, Act as a one-shot on the
--    PetAct events and as an idle fidget -- and VFX on its sockets: foxfire, the sun-disc, the wisp's flame...),
--    else the procedural model of anchored parts built from Shared/Online/Pets Style + Colors by BUILDERS (Scarab,
--    Owl, Fox, Gryphon, Wisp, Sprite, Cat, Golem). Either is scaled by its tier (Pets.TierScale: it grows at level 10
--    and 25); Grown brightens the socket VFX, Exalted adds a soft aura and light. Hidden while its owner duels (attribute Dueling), outside the world, beyond CULL studs, or (other players'
--    only) with the setting Other Players' Companions off.
--  * Follow AI (per frame, all local): a damped spring toward a slot behind the owner's right shoulder (it keeps up
--    with a mount; snaps if left 60 studs behind); ground species hop with squash, flyers bob and bank; it turns to its
--    heading, looks around when idle, settles (sits / circles the owner) after a few idle seconds, and faces and
--    bristles at the nearest mob while its owner fights.
--  * OnlineEvent "PetAct" { Owner, Kind }: Fetch (swoops over each loot point, sparkles), Sense (flies to the secret
--    and leaves a pillar marker for 25 s), Gold ("+N gold" over it), Ping (a bolt to the Target), Mend (a sparkle on its
--    owner), Forage (digs, "+1 <material>"); "PetLevel" (a burst and "LEVEL N", a bigger one and a rebuild on a new tier).
--  * The name plate (setting Companion Names): the filtered PetName and "Lv N".
--   PetController.Start()
--   PetController.Preview(petId, level?) -> Model?   a still copy (rest pose, feet at the origin, facing -Z) for viewports
--   PetController.State() -> the latest "Pets" payload { Owned, Pet, Favs, RenameIn }

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Pets = require(Shared:WaitForChild("Online"):WaitForChild("Pets"))
local ModelStyle = require(Shared:WaitForChild("ModelStyle"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local CreatureBody = require(script.Parent:WaitForChild("CreatureBody"))

local PetController = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local CULL = 160
local SNAP = 60
local SPRING_K = 30
local SPRING_C = 10.5
local MAX_SPEED = 70
local IDLE_SETTLE = 4
local FIRE = "rbxasset://textures/particles/fire_main.dds"
local FIDGET_MIN, FIDGET_MAX = 12, 22 -- s between idle Act fidgets (sculpted bodies)

-- The sculpted body of each companion (roblox/tools/creature_to_roblox.py -> CreatureKits/<Mesh>, VfxMeshes.Pets).
local MESH = {
	dawn_scarab = "DawnScarab",
	kitsune_kit = "KitsuneKit",
	athena_owl = "AthenaOwl",
	frost_sprite = "FrostSprite",
	ember_wisp = "EmberWisp",
	shadow_cat = "ShadowCat",
	mini_golem = "MiniGolem",
	baby_gryphon = "GryphonChick",
}
local COMBAT_RANGE = 22

local folder: Folder
local started = false
local petState: any = { Owned = {}, Pet = false, Favs = {}, RenameIn = 0 }

----------------------------------------------------------------------------------------------------
-- Specs (local space: origin on the ground under the companion, forward = -Z, up = +Y; tier-1 studs)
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
	Radius: number?,
	Light: { Color: Color3, Range: number, Brightness: number }?,
}

local rad = math.rad
local ID = CFrame.identity
local INK = Color3.fromRGB(24, 18, 22)
local function cf(x: number, y: number, z: number, rx: number?, ry: number?, rz: number?): CFrame
	return CFrame.new(x, y, z) * CFrame.Angles(rad(rx or 0), rad(ry or 0), rad(rz or 0))
end
local function lighten(c: Color3, a: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), a)
end
local function darken(c: Color3, a: number): Color3
	return c:Lerp(Color3.new(0, 0, 0), a)
end
local function spec(name: string, parent: string?, joint: CFrame, offset: CFrame, size: Vector3, kind: string, color: Color3, extra: any?): Spec
	local s: any = { Name = name, Parent = parent, Joint = joint, Offset = offset, Size = size, Kind = kind, Color = color }
	for k, v in extra or {} do
		s[k] = v
	end
	return s
end
local NEON = Enum.Material.Neon

local function eyes(out: { Spec }, parent: string, x: number, y: number, z: number, size: number, color: Color3?)
	for side = -1, 1, 2 do
		table.insert(out, spec("Eye" .. side, parent, cf(side * x, y, z), ID, Vector3.new(size, size * 1.25, size * 0.7), "Ball", color or INK, {
			Material = if color then NEON else nil,
		}))
		if not color then
			table.insert(out, spec("Glint" .. side, "Eye" .. side, cf(side * size * 0.15, size * 0.25, -size * 0.3), ID, Vector3.new(size * 0.35, size * 0.35, size * 0.2), "Ball", Color3.new(1, 1, 1), { Material = NEON }))
		end
	end
end

local function fourLegs(out: { Spec }, parent: string, x: number, y: number, zf: number, zb: number, len: number, w: number, color: Color3)
	for _, leg in { { "FL", -x, zf, 0 }, { "FR", x, zf, math.pi }, { "BL", -x, zb, math.pi }, { "BR", x, zb, 0 } } do
		table.insert(out, spec("Leg" .. leg[1], parent, cf(leg[2], y, leg[3]), cf(0, -len / 2, 0), Vector3.new(w, len, w), "Ball", color, { Anim = "Leg", Phase = leg[4] }))
	end
end

local function wings(out: { Spec }, parent: string, at: CFrame, length: number, color: Color3, tip: Color3, tipMaterial: Enum.Material?)
	for side = -1, 1, 2 do
		local name = "Wing" .. side
		table.insert(out, spec(name, parent, at * CFrame.new(side * 0.35, 0, 0), cf(side * length * 0.45, 0, 0.05), Vector3.new(length, 0.12, length * 0.55), "Ball", color, { Anim = "Flap", Phase = side }))
		table.insert(out, spec(name .. "Tip", name, cf(side * length * 0.85, 0, 0.18, 0, side * 20, 0), ID, Vector3.new(length * 0.45, 0.1, length * 0.35), "Ball", tip, { Material = tipMaterial }))
	end
end

local BUILDERS: { [string]: (any) -> { Spec } } = {}

BUILDERS.Scarab = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.45, 0), ID, Vector3.new(0.95, 0.45, 1.25), "Ball", c.Trim, { Anim = "Body" }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Shell" .. side, "Body", cf(side * 0.26, 0.2, 0.12), ID, Vector3.new(0.55, 0.55, 1.15), "Ball", c.Body, { Material = Enum.Material.Glass }))
	end
	table.insert(out, spec("Seam", "Body", cf(0, 0.47, 0.12), ID, Vector3.new(0.07, 0.07, 1.05), "Block", c.Accent, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Head", "Body", cf(0, 0.05, -0.7), ID, Vector3.new(0.6, 0.35, 0.42), "Ball", c.Trim, { Anim = "Head" }))
	-- the sun-disc (polish step 6: a gold disc with a small bright heart; it was a solid neon disc wider than the head)
	table.insert(out, spec("Sun", "Head", cf(0, 0.42, -0.02, 0, 90, 0), ID, Vector3.new(0.07, 0.42, 0.42), "Cyl", c.Accent, { Material = Enum.Material.Metal, Anim = "Spin" }))
	table.insert(out, spec("SunCore", "Sun", cf(0.03, 0, 0), ID, Vector3.new(0.05, 0.22, 0.22), "Cyl", c.Glow, { Material = NEON }))
	eyes(out, "Head", 0.2, 0.06, -0.16, 0.12, c.Glow)
	for side = -1, 1, 2 do
		for i, z in { -0.4, 0, 0.35 } do
			table.insert(out, spec("Leg" .. side .. i, "Body", cf(side * 0.42, -0.1, z, 0, 0, side * 55), cf(0, -0.2, 0), Vector3.new(0.09, 0.45, 0.09), "Block", c.Trim, {
				Anim = "Leg", Phase = if ((i % 2 == 1) == (side == -1)) then 0 else math.pi,
			}))
		end
		table.insert(out, spec("Antenna" .. side, "Head", cf(side * 0.14, 0.12, -0.15, -40, 0, side * -25), cf(0, 0.2, 0), Vector3.new(0.05, 0.4, 0.05), "Block", c.Trim, { Anim = "Ear", Phase = side }))
	end
	return out
end

BUILDERS.Owl = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.6, 0), ID, Vector3.new(0.95, 1.1, 0.9), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Belly", "Body", cf(0, -0.1, -0.22), ID, Vector3.new(0.7, 0.8, 0.5), "Ball", c.Accent))
	table.insert(out, spec("Head", "Body", cf(0, 0.68, -0.05), ID, Vector3.new(0.95, 0.75, 0.8), "Ball", c.Body, { Anim = "Head" }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Disc" .. side, "Head", cf(side * 0.2, 0, -0.3), ID, Vector3.new(0.38, 0.4, 0.2), "Ball", c.Accent))
		table.insert(out, spec("Tuft" .. side, "Head", cf(side * 0.32, 0.38, 0, 0, 0, side * -25), ID, Vector3.new(0.12, 0.32, 0.14), "Wedge", c.Trim, { Anim = "Ear", Phase = side }))
	end
	eyes(out, "Head", 0.2, 0.02, -0.38, 0.2, nil)
	table.insert(out, spec("Iris1", "Eye1", cf(0, 0, -0.05), ID, Vector3.new(0.12, 0.12, 0.08), "Ball", c.Glow, { Material = NEON }))
	table.insert(out, spec("Iris-1", "Eye-1", cf(0, 0, -0.05), ID, Vector3.new(0.12, 0.12, 0.08), "Ball", c.Glow, { Material = NEON }))
	table.insert(out, spec("Beak", "Head", cf(0, -0.12, -0.42, 0, 180, 0), ID, Vector3.new(0.1, 0.16, 0.14), "Wedge", Color3.fromRGB(230, 190, 90)))
	wings(out, "Body", cf(0, 0.15, 0.05), 0.95, c.Body, c.Trim)
	table.insert(out, spec("Tail", "Body", cf(0, -0.4, 0.4, 30), cf(0, 0, 0.15), Vector3.new(0.45, 0.1, 0.4), "Wedge", c.Trim, { Anim = "Tail" }))
	return out
end

BUILDERS.Fox = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.75, 0), ID, Vector3.new(0.75, 0.7, 1.4), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Chest", "Body", cf(0, -0.05, -0.5), ID, Vector3.new(0.6, 0.6, 0.5), "Ball", c.Accent))
	table.insert(out, spec("Head", "Body", cf(0, 0.45, -0.75), ID, Vector3.new(0.75, 0.62, 0.65), "Ball", c.Body, { Anim = "Head" }))
	table.insert(out, spec("Cheeks", "Head", cf(0, -0.1, -0.12), ID, Vector3.new(0.78, 0.38, 0.45), "Ball", c.Accent))
	table.insert(out, spec("Snout", "Head", cf(0, -0.08, -0.38), ID, Vector3.new(0.28, 0.24, 0.38), "Ball", c.Accent))
	table.insert(out, spec("Nose", "Snout", cf(0, 0.06, -0.2), ID, Vector3.new(0.1, 0.08, 0.08), "Ball", c.Trim))
	for side = -1, 1, 2 do
		table.insert(out, spec("Ear" .. side, "Head", cf(side * 0.22, 0.36, 0.02, 0, 0, side * -12), ID, Vector3.new(0.22, 0.45, 0.12), "Ball", c.Body, { Anim = "Ear", Phase = side }))
		table.insert(out, spec("EarTip" .. side, "Ear" .. side, cf(0, 0.17, 0), ID, Vector3.new(0.15, 0.15, 0.09), "Ball", c.Trim))
	end
	eyes(out, "Head", 0.18, 0.08, -0.27, 0.11, nil)
	table.insert(out, spec("Tail", "Body", cf(0, 0.2, 0.6, -40), cf(0, 0, 0.5), Vector3.new(0.48, 0.48, 1.1), "Ball", c.Body, { Anim = "Tail" }))
	table.insert(out, spec("TailTip", "Tail", cf(0, 0, 1.0), ID, Vector3.new(0.4, 0.4, 0.45), "Ball", c.Accent))
	table.insert(out, spec("Foxfire", "Tail", cf(0, 0.1, 1.3), ID, Vector3.new(0.3, 0.42, 0.3), "Ball", c.Glow, { Material = NEON, Transparency = 0.15, Anim = "Flicker" }))
	fourLegs(out, "Body", 0.22, -0.2, -0.45, 0.45, 0.55, 0.18, c.Trim)
	return out
end

BUILDERS.Gryphon = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.7, 0.05), ID, Vector3.new(0.85, 0.75, 1.3), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Fluff", "Body", cf(0, 0.05, -0.45), ID, Vector3.new(0.85, 0.85, 0.65), "Ball", c.Accent))
	table.insert(out, spec("Head", "Body", cf(0, 0.55, -0.6), ID, Vector3.new(0.72, 0.68, 0.7), "Ball", c.Accent, { Anim = "Head" }))
	table.insert(out, spec("Beak", "Head", cf(0, -0.05, -0.42, 0, 180, 0), ID, Vector3.new(0.18, 0.24, 0.28), "Wedge", c.Trim))
	table.insert(out, spec("Crest", "Head", cf(0, 0.36, 0.1, -30, 0, 0), ID, Vector3.new(0.08, 0.3, 0.25), "Wedge", c.Trim))
	eyes(out, "Head", 0.2, 0.1, -0.28, 0.13, nil)
	wings(out, "Body", cf(0, 0.25, -0.1), 1.0, c.Accent, c.Trim)
	fourLegs(out, "Body", 0.22, -0.25, -0.4, 0.4, 0.42, 0.16, c.Trim)
	table.insert(out, spec("Tail", "Body", cf(0, 0.1, 0.6, 20), cf(0, 0, 0.35), Vector3.new(0.12, 0.12, 0.75), "Block", c.Body, { Anim = "Tail" }))
	table.insert(out, spec("TailTuft", "Tail", cf(0, 0, 0.75), ID, Vector3.new(0.26, 0.3, 0.3), "Ball", c.Trim))
	return out
end

BUILDERS.Wisp = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.6, 0), ID, Vector3.new(0.7, 0.85, 0.7), "Ball", c.Body, {
		Anim = "Body", Material = NEON, Light = { Color = c.Glow, Range = 10, Brightness = 1.6 },
	}))
	table.insert(out, spec("Shell", "Body", ID, ID, Vector3.new(1.05, 1.2, 1.05), "Ball", c.Glow, { Material = NEON, Transparency = 0.6, Anim = "Flicker" }))
	table.insert(out, spec("Flame", "Body", cf(0, 0.4, 0.05), cf(0, 0.12, 0), Vector3.new(0.42, 0.5, 0.42), "Ball", c.Accent, { Material = NEON, Anim = "Flicker", Phase = 2 }))
	table.insert(out, spec("FlameTip", "Flame", cf(0, 0.38, 0.04), cf(0, 0.1, 0), Vector3.new(0.22, 0.42, 0.22), "Ball", lighten(c.Accent, 0.35), { Material = NEON, Anim = "Flicker", Phase = 4 }))
	eyes(out, "Body", 0.13, 0.08, -0.3, 0.12, nil)
	for i = 1, 3 do
		table.insert(out, spec("Spark" .. i, "Body", ID, ID, Vector3.new(0.14, 0.14, 0.14), "Ball", c.Accent, { Material = NEON, Anim = "Orbit", Phase = i * 2.1, Radius = 0.75 }))
	end
	return out
end

BUILDERS.Sprite = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.6, 0), ID, Vector3.new(0.55, 0.55, 0.55), "Ball", c.Body, {
		Anim = "Body", Material = NEON, Light = { Color = c.Glow, Range = 9, Brightness = 1.2 },
	}))
	table.insert(out, spec("Flake", "Body", ID, ID, Vector3.new(0.05, 0.05, 0.05), "Ball", c.Body, { Anim = "SpinZ", Transparency = 1 }))
	for i = 0, 5 do
		table.insert(out, spec("Arm" .. i, "Flake", cf(0, 0, 0, 0, 0, i * 60), cf(0, 0.55, 0), Vector3.new(0.12, 0.75, 0.06), "Block", c.Accent, { Material = Enum.Material.Ice }))
		table.insert(out, spec("Barb" .. i, "Arm" .. i, cf(0, 0.85, 0, 0, 0, 45), ID, Vector3.new(0.06, 0.3, 0.05), "Block", c.Trim, { Material = Enum.Material.Ice }))
	end
	eyes(out, "Body", 0.11, 0.04, -0.26, 0.1, nil)
	table.insert(out, spec("Halo", "Body", cf(0, 0, 0, 90, 0, 0), ID, Vector3.new(1.7, 0.03, 1.7), "Cyl", c.Glow, { Material = NEON, Transparency = 0.7 }))
	return out
end

BUILDERS.Cat = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 0.62, 0), ID, Vector3.new(0.6, 0.55, 1.15), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Head", "Body", cf(0, 0.38, -0.62), ID, Vector3.new(0.62, 0.55, 0.55), "Ball", c.Body, { Anim = "Head" }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Ear" .. side, "Head", cf(side * 0.18, 0.3, 0.02, 0, 0, side * -10), ID, Vector3.new(0.08, 0.28, 0.22), "Wedge", c.Accent, { Anim = "Ear", Phase = side }))
		table.insert(out, spec("Whisker" .. side, "Head", cf(side * 0.3, -0.08, -0.25, 0, 0, side * 8), ID, Vector3.new(0.3, 0.02, 0.02), "Block", lighten(c.Accent, 0.4)))
	end
	eyes(out, "Head", 0.14, 0.05, -0.24, 0.12, c.Glow)
	table.insert(out, spec("Nose", "Head", cf(0, -0.05, -0.28), ID, Vector3.new(0.07, 0.05, 0.05), "Ball", Color3.fromRGB(200, 120, 150)))
	table.insert(out, spec("Tail", "Body", cf(0, 0.15, 0.55, -60), cf(0, 0, 0.4), Vector3.new(0.12, 0.12, 0.85), "Ball", c.Body, { Anim = "Tail" }))
	table.insert(out, spec("TailTip", "Tail", cf(0, 0, 0.8, -40), cf(0, 0, 0.2), Vector3.new(0.12, 0.12, 0.45), "Ball", c.Accent, { Anim = "Tail", Phase = 1 }))
	table.insert(out, spec("Shadow", "Body", cf(0, -0.1, 0), ID, Vector3.new(0.9, 0.7, 1.4), "Ball", c.Accent, { Transparency = 0.75, Anim = "Flicker" }))
	fourLegs(out, "Body", 0.17, -0.15, -0.38, 0.38, 0.5, 0.14, c.Trim)
	return out
end

BUILDERS.Golem = function(c)
	local out: { Spec } = {}
	local stone = Enum.Material.Sandstone
	table.insert(out, spec("Body", nil, cf(0, 0.85, 0), ID, Vector3.new(0.95, 0.85, 0.7), "Block", c.Body, { Anim = "Body", Material = stone }))
	table.insert(out, spec("Belly", "Body", cf(0, -0.1, -0.36), ID, Vector3.new(0.6, 0.45, 0.06), "Block", c.Accent, { Material = stone }))
	table.insert(out, spec("Head", "Body", cf(0, 0.62, -0.05), ID, Vector3.new(0.6, 0.45, 0.5), "Block", c.Body, { Anim = "Head", Material = stone }))
	table.insert(out, spec("Brow", "Head", cf(0, 0.12, -0.24), ID, Vector3.new(0.62, 0.1, 0.1), "Block", c.Accent, { Material = stone }))
	eyes(out, "Head", 0.14, -0.02, -0.25, 0.1, c.Glow)
	table.insert(out, spec("Crystal", "Body", cf(0.15, 0.55, 0.3, 20, 0, -15), cf(0, 0.2, 0), Vector3.new(0.18, 0.45, 0.18), "Block", c.Glow, { Material = NEON, Transparency = 0.2 }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Arm" .. side, "Body", cf(side * 0.62, 0.25, 0), cf(0, -0.3, 0), Vector3.new(0.28, 0.7, 0.3), "Block", c.Body, { Anim = "Leg", Phase = if side == 1 then 0 else math.pi, Material = stone }))
		table.insert(out, spec("Fist" .. side, "Arm" .. side, cf(0, -0.7, 0), ID, Vector3.new(0.36, 0.3, 0.36), "Block", c.Accent, { Material = stone }))
		table.insert(out, spec("Foot" .. side, "Body", cf(side * 0.25, -0.42, 0), cf(0, -0.2, 0), Vector3.new(0.32, 0.42, 0.4), "Block", c.Trim, { Anim = "Leg", Phase = if side == 1 then math.pi else 0, Material = stone }))
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Instances
----------------------------------------------------------------------------------------------------

local function makePart(s: Spec, scale: number): BasePart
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
	part.Size = s.Size * scale
	-- one material / colour policy for part-built models (Shared/ModelStyle: no white or neon blowouts)
	local color, material, transparency, reflectance = ModelStyle.Tone(s.Color, s.Material, s.Transparency, s.Size * scale)
	part.Color = color
	part.Material = material
	part.Transparency = transparency
	part.Reflectance = reflectance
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
		light.Range = s.Light.Range * scale
		light.Brightness = s.Light.Brightness
		light.Shadows = false
		light.Parent = part
	end
	return part
end

local function scaled(c: CFrame, scale: number): CFrame
	return c - c.Position + c.Position * scale
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

type Rig = {
	Owner: Player,
	PetId: string,
	Def: any,
	Tier: number,
	Scale: number,
	Model: Model,
	Specs: { Spec },
	Parts: { BasePart },
	Base: { number },
	Root: BasePart,
	Plate: BillboardGui,
	NameLabel: TextLabel,
	Pos: Vector3,
	Vel: Vector3,
	Yaw: number,
	Phase: number,
	Idle: number,
	LookYaw: number,
	NextLook: number,
	Task: any?,
	Lunge: number,
	Alpha: number,
	Visible: boolean,
	Born: number,
	Body: any?, -- the sculpted toon body (CreatureBody) when imported; Specs is empty then
	NextFidget: number,
}

local rigs: { [Player]: Rig } = {}

local function tierOf(target: Player): number
	return Pets.TierOf(target:GetAttribute("PetLevel") or 1)
end

local function rootOf(target: Player): BasePart?
	local character = target.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function feetOf(target: Player): Vector3?
	local character = target.Character
	local root = rootOf(target)
	if not character or not root then
		return nil
	end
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

local function plateText(rig: Rig)
	local name = rig.Owner:GetAttribute("PetName")
	local level = rig.Owner:GetAttribute("PetLevel") or 1
	local display = if typeof(name) == "string" and name ~= "" then name else rig.Def.Name
	rig.NameLabel.Text = `{OnlineUi.EscapeRich(display)}  <font color="#C8C8C8" size="11">Lv {level}</font>`
	local GraphicsSettings = script.Parent.Parent:FindFirstChild("GraphicsSettings")
	local show = true
	if GraphicsSettings then
		local ok, module = pcall(require, GraphicsSettings)
		if ok and type(module) == "table" and module.Get then
			show = module.Get("CompanionNames") ~= false
		end
	end
	rig.Plate.Enabled = show
end

-- VFX on a toon body's sockets (CreatureKits Sockets: points riding a bone). Grown (tier 2+) burns brighter.
local function socketFx(def: any, body: any, tier: number)
	local glow = def.Colors.Glow
	local boost = if tier >= 2 then 1.6 else 1
	for name, a in CreatureBody.Sockets(body) do
		local function light(range: number, brightness: number)
			local l = Instance.new("PointLight")
			l.Color = glow
			l.Range = range * boost
			l.Brightness = brightness
			l.Shadows = false
			l.Parent = a
		end
		local function sparkle(rate: number, size: number, rise: number)
			emitter(a, {
				Texture = SPARKLE, Color = ColorSequence.new(glow), LightEmission = 1, Rate = rate * boost,
				Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(0.2, 0.7), SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, rise, 0),
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, 0) }),
				Transparency = NumberSequence.new(0.15),
			})
		end
		if name == "TailTip" then -- the kitsune's foxfire
			light(5, 0.9)
			sparkle(7, 0.35, 2)
		elseif name == "Sun" then -- the scarab's sun-disc
			light(5, 0.8)
			sparkle(3, 0.25, 0.5)
		elseif name == "Flame" then -- the ember wisp's crown
			light(8, 1.4)
			emitter(a, {
				Texture = FIRE, Color = ColorSequence.new(def.Colors.Accent, glow), LightEmission = 0.9, Rate = 9 * boost,
				Lifetime = NumberRange.new(0.25, 0.5), Speed = NumberRange.new(0.5, 1.2), Acceleration = Vector3.new(0, 3, 0),
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 0.05) }),
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) }),
				Rotation = NumberRange.new(0, 360),
			})
		elseif name == "Core" then -- the frost sprite's chill
			light(7, 1)
			sparkle(4, 0.25, -0.5)
		elseif name == "Crystal" then -- the golem's back crystals
			light(5, 0.7)
			if tier >= 2 then
				sparkle(2, 0.25, 1)
			end
		elseif name == "Bell" then -- the shadow cat's lantern bell
			light(4, 0.7)
		end
	end
end

local function build(target: Player, petId: string, startAt: Vector3?): Rig?
	local def = Pets.Get(petId)
	local builder = def and BUILDERS[def.Style]
	local mesh = def and MESH[petId]
	local useBody = mesh ~= nil and CreatureBody.Has(mesh)
	if not def or not (builder or useBody) then
		return nil
	end
	local tier = tierOf(target)
	local scale = (def.Size / 1.5) * Pets.TierScale[tier]
	local model = Instance.new("Model")
	model.Name = `{target.Name}_{petId}`
	local specs: { Spec } = {}
	local parts, base = {}, {}
	local body: any = nil
	if useBody then
		-- the mesh is authored at def.Size: only the tier grows it
		local ok, result = pcall(CreatureBody.Build, mesh, model, Pets.TierScale[tier])
		if ok then
			body = result
			for index, part in body.Parts do
				table.insert(parts, part)
				table.insert(base, body.Base[index])
				part.Transparency = 1
			end
			socketFx(def, body, tier)
		else
			warn(`[PetController] {petId}: {result}`)
		end
	end
	if not body then
		if not builder then
			model:Destroy()
			return nil
		end
		specs = builder(def.Colors)
		for _, s in specs do
			local part = makePart(s, scale)
			table.insert(base, part.Transparency)
			part.Transparency = 1
			part.Parent = model
			table.insert(parts, part)
		end
	end
	local root = if body then body.Main else parts[1]
	if tier >= 3 then
		emitter(root, {
			Texture = SPARKLE,
			Color = ColorSequence.new(def.Colors.Glow),
			LightEmission = 1,
			Rate = 6,
			Lifetime = NumberRange.new(0.6, 1.2),
			Speed = NumberRange.new(0.3, 1),
			SpreadAngle = Vector2.new(180, 180),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) }),
			Transparency = NumberSequence.new(0.2, 1),
		})
	end
	local plate = Instance.new("BillboardGui")
	plate.Name = "Plate"
	plate.Size = UDim2.fromOffset(190, 26) -- polish step 6: the 13 px plate was illegible at the iso distance
	plate.StudsOffsetWorldSpace = Vector3.new(0, def.Size * Pets.TierScale[tier] * 0.45 + 0.9, 0)
	plate.MaxDistance = 70
	plate.AlwaysOnTop = false
	plate.LightInfluence = 0
	plate.Parent = root
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 16
	label.RichText = true
	label.TextColor3 = OnlineUi.RarityColor(def.Rarity)
	label.TextStrokeTransparency = 0.25
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.Parent = plate
	model.Parent = folder
	local feet = feetOf(target)
	local rig: Rig = {
		Owner = target,
		PetId = petId,
		Def = def,
		Tier = tier,
		Scale = scale,
		Model = model,
		Specs = specs,
		Parts = parts,
		Base = base,
		Root = root,
		Plate = plate,
		NameLabel = label,
		Pos = startAt or (if feet then feet + Vector3.new(2, if def.Fly then 3 else 0, 2) else Vector3.zero),
		Vel = Vector3.zero,
		Yaw = 0,
		Phase = 0,
		Idle = 0,
		LookYaw = 0,
		NextLook = 0,
		Task = nil,
		Lunge = 0,
		Alpha = 0,
		Visible = true,
		Born = os.clock(),
		Body = body,
		NextFidget = os.clock() + FIDGET_MIN + math.random() * (FIDGET_MAX - FIDGET_MIN),
	}
	if body and tier >= 3 then
		local light = Instance.new("PointLight")
		light.Color = def.Colors.Glow
		light.Range = 7
		light.Brightness = 0.8
		light.Shadows = false
		light.Parent = body.Main
	end
	plateText(rig)
	return rig
end

----------------------------------------------------------------------------------------------------
-- Animation
----------------------------------------------------------------------------------------------------

local function angleLerp(a: number, b: number, t: number): number
	local d = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + d * t
end

local function animOf(s: Spec, rig: Rig, move: number, t: number, combat: boolean): CFrame
	local anim = s.Anim
	if not anim then
		return ID
	end
	local p = s.Phase or 0
	local phase = rig.Phase
	if anim == "Body" then
		if rig.Def.Fly then
			return CFrame.Angles(-0.25 * move, 0, math.sin(t * 1.7) * 0.06)
		end
		return CFrame.Angles(math.sin(phase * 2) * 0.08 * move, 0, math.sin(phase) * 0.06 * move)
	elseif anim == "Leg" then
		return CFrame.Angles(math.sin(phase + p) * 0.8 * move, 0, 0)
	elseif anim == "Head" then
		local look = if move < 0.2 then math.sin(t * 0.7 + rig.LookYaw) * 0.45 else 0
		return CFrame.Angles(math.sin(t * 2.1) * 0.05 + (if combat then -0.15 else 0), look, 0)
	elseif anim == "Tail" then
		return CFrame.Angles(math.sin(t * 2.2 + p) * 0.15, math.sin(t * (if combat then 7 else 2.6) + p) * 0.35, 0)
	elseif anim == "Ear" then
		local twitch = if math.sin(t * 1.1 + p * 2) > 0.95 then 0.4 else 0
		return CFrame.Angles(if combat then 0.3 else 0, 0, twitch * p)
	elseif anim == "Flap" then
		local speed = if rig.Def.Fly then 9 + 6 * move else 3
		local amp = if rig.Def.Fly then 0.55 else 0.12
		return CFrame.Angles(0, 0, p * (0.15 + math.sin(t * speed) * amp))
	elseif anim == "Spin" then
		return CFrame.Angles(t * 1.4, 0, 0)
	elseif anim == "SpinZ" then
		return CFrame.Angles(0, 0, t * 0.9)
	elseif anim == "Flicker" then
		return CFrame.new(0, math.sin(t * 12 + p) * 0.03, 0) * CFrame.Angles(math.sin(t * 10 + p) * 0.15, 0, math.sin(t * 8.7 + p) * 0.15)
	elseif anim == "Orbit" then
		local a = t * 2.4 + p
		local r = (s.Radius or 0.8) * rig.Scale
		return CFrame.new(math.cos(a) * r, math.sin(t * 3 + p) * 0.15 * rig.Scale, math.sin(a) * r)
	end
	return ID
end

local mobCache: { Model } = {}
local mobCacheAt = 0

local function nearestMob(at: Vector3): Model?
	local t = os.clock()
	if t - mobCacheAt > 0.5 then
		mobCacheAt = t
		table.clear(mobCache)
		for _, model in CollectionService:GetTagged("Combatant") do
			if model:IsA("Model") and model:GetAttribute("IsMob") == true then
				table.insert(mobCache, model)
			end
		end
	end
	local best, bestD = nil, COMBAT_RANGE
	for _, model in mobCache do
		local root = model.Parent and model:FindFirstChild("HumanoidRootPart")
		local health = model:GetAttribute("Health")
		if root and root:IsA("BasePart") and (typeof(health) ~= "number" or health > 0) then
			local d = (root.Position - at).Magnitude
			if d < bestD then
				best, bestD = model, d
			end
		end
	end
	return best
end

local graphicsModule: any = nil -- GraphicsSettings, required once (showFor runs per pet per frame)

local function showFor(rig: Rig): boolean
	local owner = rig.Owner
	if owner:GetAttribute("InWorld") ~= true then
		return false
	end
	local dueling = owner:GetAttribute("Dueling")
	if dueling ~= nil and dueling ~= false then
		return false
	end
	if owner ~= player then
		if graphicsModule == nil then
			local GraphicsSettings = script.Parent.Parent:FindFirstChild("GraphicsSettings")
			if GraphicsSettings then
				local ok, module = pcall(require, GraphicsSettings)
				graphicsModule = if ok and type(module) == "table" then module else false
			end
		end
		local module = graphicsModule
		if module and module.Get and module.Get("OtherCompanions") == false then
			return false
		end
	end
	return true
end

-- the nearest foe per rig, re-picked a few times a second (scanning every mob per pet per frame adds up)
local ENEMY_EVERY = 0.15
local enemyFor: { [any]: { Model: Model?, At: number } } = setmetatable({}, { __mode = "k" }) :: any
local function enemyOf(rig: any, at: Vector3, t: number): Model?
	local memo = enemyFor[rig]
	if memo and t - memo.At < ENEMY_EVERY then
		local model = memo.Model
		if model == nil then
			return nil
		end
		-- a foe that died or left in between drops at once
		local health = model:GetAttribute("Health")
		if model.Parent and (typeof(health) ~= "number" or health > 0) then
			return model
		end
	end
	local model = nearestMob(at)
	enemyFor[rig] = { Model = model, At = t }
	return model
end

local function step(rig: Rig, dt: number, t: number)
	local owner = rig.Owner
	local feet = feetOf(owner)
	local ownerRoot = rootOf(owner)
	local camera = workspace.CurrentCamera
	local visible = feet ~= nil and showFor(rig)
		and (camera == nil or (camera.CFrame.Position - (feet :: Vector3)).Magnitude < CULL)
	if not visible or not feet or not ownerRoot then
		if rig.Visible then
			rig.Visible = false
			for _, part in rig.Parts do
				part.Transparency = 1
			end
			rig.Plate.Enabled = false
			rig.Alpha = 0
		end
		return
	end
	if not rig.Visible then
		rig.Visible = true
		plateText(rig)
		if (rig.Pos - feet).Magnitude > SNAP then
			rig.Pos = feet + Vector3.new(2, 0, 2)
		end
	end
	local def = rig.Def
	local fly = def.Fly == true
	local flyHeight = (if fly then 3.4 else 0) + (if fly then math.sin(t * 2.1 + rig.Born) * 0.35 else 0)

	-- where it wants to be
	local look = ownerRoot.CFrame.LookVector
	local ownerYaw = math.atan2(-look.X, -look.Z)
	local slot = CFrame.Angles(0, ownerYaw, 0) * Vector3.new(2.8, 0, 2.4)
	local ownerSpeed = Vector3.new(ownerRoot.AssemblyLinearVelocity.X, 0, ownerRoot.AssemblyLinearVelocity.Z).Magnitude
	local enemy = enemyOf(rig, feet, t)
	local combat = enemy ~= nil
	if ownerSpeed > 1 or combat then
		rig.Idle = 0
	else
		rig.Idle += dt
	end
	local target = feet + slot + Vector3.new(0, flyHeight, 0)
	if rig.Idle > IDLE_SETTLE and fly then
		local a = t * 0.55 + rig.Born
		target = feet + Vector3.new(math.cos(a) * 3.2, flyHeight + 0.4, math.sin(a) * 3.2)
	end
	local job = rig.Task
	if job and job.Kind == "Visit" then
		if t > job.Until then
			rig.Task = nil
		else
			local point = job.Points[math.min(job.Index, #job.Points)]
			target = point + Vector3.new(0, if fly then 2.2 else 0.2, 0)
			if job.Index <= #job.Points and ((rig.Pos - target).Magnitude < 1.6 or t - job.Start > 0.6 + job.Index * 0.45) then
				if job.OnReach then
					pcall(job.OnReach, point, job.Index)
				end
				job.Index += 1
			end
			if job.Index > #job.Points and not job.Hold then
				rig.Task = nil
			end
		end
	end

	-- the spring (snaps when left far behind)
	if (rig.Pos - target).Magnitude > SNAP then
		rig.Pos = target
		rig.Vel = Vector3.zero
	end
	local accel = (target - rig.Pos) * SPRING_K - rig.Vel * SPRING_C
	rig.Vel += accel * dt
	if rig.Vel.Magnitude > MAX_SPEED then
		rig.Vel = rig.Vel.Unit * MAX_SPEED
	end
	rig.Pos += rig.Vel * dt
	if not fly then
		rig.Pos = Vector3.new(rig.Pos.X, feet.Y, rig.Pos.Z)
	end
	local planar = Vector3.new(rig.Vel.X, 0, rig.Vel.Z)
	local speed = planar.Magnitude
	local move = math.clamp(speed / 12, 0, 1)

	-- facing: its heading, the foe in a fight, else its owner's way with a look around
	local wantYaw = rig.Yaw
	if speed > 1.2 then
		wantYaw = math.atan2(-planar.X, -planar.Z)
	elseif enemy then
		local eroot = enemy:FindFirstChild("HumanoidRootPart")
		if eroot and eroot:IsA("BasePart") then
			local d = eroot.Position - rig.Pos
			wantYaw = math.atan2(-d.X, -d.Z)
		end
	else
		if t > rig.NextLook then
			rig.NextLook = t + 2 + math.random() * 3
			rig.LookYaw = (math.random() - 0.5) * 1.6
		end
		wantYaw = ownerYaw + rig.LookYaw
	end
	rig.Yaw = angleLerp(rig.Yaw, wantYaw, math.clamp(dt * 8, 0, 1))

	-- hop / bob / sit
	local lift, squash, pitch = 0, 1, 0
	if fly then
		pitch = -0.3 * move
	else
		rig.Phase += dt * (6 + speed * 0.9) * (if move > 0.05 then 1 else 0)
		local hump = math.abs(math.sin(rig.Phase))
		local hop = if def.Style == "Golem" or def.Style == "Scarab" then 0.12 else 0.45
		lift = hump * hop * rig.Scale * move
		squash = 1 + 0.12 * move * (2 * hump - 1)
		if combat and move < 0.2 then
			lift += math.abs(math.sin(t * 9)) * 0.12 * rig.Scale -- bristling
		end
		if rig.Idle > IDLE_SETTLE then
			pitch = 0.18 -- settled: sitting back
			lift -= 0.08 * rig.Scale
		end
	end
	if rig.Lunge > 0 then
		rig.Lunge = math.max(rig.Lunge - dt * 3, 0)
		pitch -= rig.Lunge * 0.4
	end
	rig.Phase += if fly then dt * 4 else 0

	-- fade
	rig.Alpha = math.min(rig.Alpha + dt / 0.35, 1)
	local body = rig.Body
	if body then
		-- the toon body: the clips carry the gait, hops and wing beats; the frame only turns and flies it
		if rig.Lunge > 0 and not CreatureBody.Playing(body) and rig.Lunge > 0.9 then
			CreatureBody.Play(body, "Act")
		end
		if rig.Idle > IDLE_SETTLE and not combat and t > rig.NextFidget then
			rig.NextFidget = t + FIDGET_MIN + math.random() * (FIDGET_MAX - FIDGET_MIN)
			CreatureBody.Play(body, "Act")
		end
		local at = CFrame.new(rig.Pos) * CFrame.Angles(0, rig.Yaw, 0) * CFrame.Angles(if fly then -0.12 * move else 0, 0, 0)
		local cframes = table.create(#body.Parts)
		for index, part in body.Parts do
			cframes[index] = at * body.Offsets[index]
			local want = 1 - (1 - body.Base[index]) * rig.Alpha
			if math.abs(part.Transparency - want) > 0.01 then
				part.Transparency = want
			end
		end
		workspace:BulkMoveTo(body.Parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		CreatureBody.Animate(body, dt, speed)
		return
	end
	local base = CFrame.new(rig.Pos + Vector3.new(0, lift, 0)) * CFrame.Angles(0, rig.Yaw, 0) * CFrame.Angles(pitch, 0, 0)
	local joints: { [string]: CFrame } = {}
	local cframes = table.create(#rig.Parts)
	local scale = rig.Scale
	for index, s in rig.Specs do
		local parentFrame = if s.Parent then joints[s.Parent] else base
		local joint = (parentFrame or base) * scaled(s.Joint, scale) * animOf(s, rig, move, t, combat)
		joints[s.Name] = joint
		cframes[index] = joint * scaled(s.Offset, scale)
		local part = rig.Parts[index]
		local want = 1 - (1 - rig.Base[index]) * rig.Alpha
		if math.abs(part.Transparency - want) > 0.01 then
			part.Transparency = want
		end
	end
	if squash ~= 1 then
		-- squash on the body only (parts keep their size; a cheap vertical nudge reads as the bounce)
		cframes[1] = cframes[1] * CFrame.new(0, (squash - 1) * 0.3 * scale, 0)
	end
	workspace:BulkMoveTo(rig.Parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

----------------------------------------------------------------------------------------------------
-- Effects
----------------------------------------------------------------------------------------------------

local function burst(position: Vector3, color: Color3, count: number, texture: string, speed: number, size: number)
	local holder = Instance.new("Part")
	holder.Size = Vector3.new(1, 1, 1)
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
		LightEmission = if texture == SPARKLE then 1 else 0.1,
		Rate = 0,
		Lifetime = NumberRange.new(0.4, 0.8),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 3,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, if texture == SPARKLE then 0 else size * 2) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
	})
	e:Emit(count)
	Debris:AddItem(holder, 1.2)
end

local function floatText(at: Vector3, text: string, color: Color3, size: number?)
	local holder = Instance.new("Part")
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Position = at
	holder.Parent = folder
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(200, 30)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Parent = holder
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextSize = size or 16
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.3
	label.Parent = gui
	TweenService:Create(holder, TweenInfo.new(1.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = at + Vector3.new(0, 3, 0) }):Play()
	TweenService:Create(label, TweenInfo.new(1.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(holder, 1.4)
end

local function bolt(from: Vector3, to: Vector3, color: Color3)
	local length = (to - from).Magnitude
	if length < 0.1 then
		return
	end
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Material = NEON
	part.Color = color
	part.Size = Vector3.new(0.25, 0.25, length)
	part.CFrame = CFrame.lookAt((from + to) / 2, to)
	part.Parent = folder
	TweenService:Create(part, TweenInfo.new(0.3), { Transparency = 1, Size = Vector3.new(0.05, 0.05, length) }):Play()
	Debris:AddItem(part, 0.35)
	burst(to, color, 10, SPARKLE, 8, 0.5)
end

local markers: { Instance } = {}

local function senseMarker(at: Vector3, color: Color3, text: string)
	local pillar = Instance.new("Part")
	pillar.Name = "CompanionSense"
	pillar.Anchored = true
	pillar.CanCollide = false
	pillar.CanQuery = false
	pillar.CanTouch = false
	pillar.Material = NEON
	pillar.Color = color
	pillar.Shape = Enum.PartType.Cylinder
	pillar.Size = Vector3.new(26, 1.2, 1.2)
	pillar.CFrame = CFrame.new(at + Vector3.new(0, 13, 0)) * CFrame.Angles(0, 0, math.rad(90))
	pillar.Transparency = 0.55
	pillar.Parent = folder
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(220, 40)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 0, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 250
	gui.Parent = pillar
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextSize = 15
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.3
	label.Text = `◆ {text} ◆`
	label.Parent = gui
	TweenService:Create(pillar, TweenInfo.new(1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Transparency = 0.8 }):Play()
	table.insert(markers, pillar)
	task.delay(25, function()
		local index = table.find(markers, pillar)
		if index then
			table.remove(markers, index)
		end
		pillar:Destroy()
	end)
end

local function petPosition(rig: Rig): Vector3
	return rig.Pos + Vector3.new(0, rig.Def.Size * Pets.TierScale[rig.Tier] * 0.5, 0)
end

local SECRET_NAMES = {
	Chest = "A hidden chest",
	Wall = "Something behind the wall",
	Urns = "A cache among the urns",
	Shrine = "A puzzle shrine",
	Lore = "A lore tablet",
	Cursed = "A cursed chest",
}

local function onAct(data: any)
	local owner: Player? = nil
	for _, p in Players:GetPlayers() do
		if p.UserId == data.Owner then
			owner = p
			break
		end
	end
	local rig = owner and rigs[owner]
	if not owner or not rig or not rig.Visible then
		return
	end
	local glow = rig.Def.Colors.Glow
	local t = os.clock()
	if rig.Body and (data.Kind == "Fetch" or data.Kind == "Sense" or data.Kind == "Gold" or data.Kind == "Mend") then
		CreatureBody.Play(rig.Body, "Act") -- Ping and Forage play it through Lunge
	end
	if data.Kind == "Fetch" and type(data.Points) == "table" then
		rig.Task = {
			Kind = "Visit",
			Points = data.Points,
			Index = 1,
			Start = t,
			Until = t + 4,
			OnReach = function(point: Vector3)
				burst(point + Vector3.new(0, 0.8, 0), GOLD, 12, SPARKLE, 6, 0.5)
			end,
		}
		if owner == player then
			OnlineUi.Sound("obol_pickup")
		end
	elseif data.Kind == "Sense" and typeof(data.Position) == "Vector3" then
		rig.Task = { Kind = "Visit", Points = { data.Position }, Index = 1, Start = t, Until = t + 6, Hold = true }
		senseMarker(data.Position, glow, SECRET_NAMES[data.Text] or "Something hidden")
		if owner == player then
			OnlineUi.Sound("reward_spawn")
			floatText(petPosition(rig) + Vector3.new(0, 1.5, 0), "!", glow, 26)
		end
	elseif data.Kind == "Gold" then
		floatText(petPosition(rig) + Vector3.new(0, 1, 0), `+{OnlineUi.Commas(data.Amount or 0)} gold`, GOLD, 14)
	elseif data.Kind == "Ping" and typeof(data.Target) == "Instance" then
		local root = data.Target:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			rig.Lunge = 1
			bolt(petPosition(rig), root.Position, glow)
		end
	elseif data.Kind == "Mend" then
		local feet = feetOf(owner)
		if feet then
			burst(feet + Vector3.new(0, 2.5, 0), glow, 16, SPARKLE, 5, 0.6)
			bolt(petPosition(rig), feet + Vector3.new(0, 2.5, 0), lighten(glow, 0.3))
		end
	elseif data.Kind == "Forage" then
		rig.Lunge = 1.4
		burst(rig.Pos + Vector3.new(0, 0.4, 0), Color3.fromRGB(150, 120, 90), 10, SMOKE, 4, 0.6)
		floatText(petPosition(rig) + Vector3.new(0, 1, 0), `+1 {data.Text or "material"}`, Color3.fromRGB(150, 230, 140), 14)
	end
end

----------------------------------------------------------------------------------------------------
-- Tracking
----------------------------------------------------------------------------------------------------

local function release(rig: Rig)
	if rigs[rig.Owner] == rig then
		rigs[rig.Owner] = nil
	end
	if rig.Visible then
		burst(petPosition(rig), rig.Def.Colors.Glow, 14, SPARKLE, 6, 0.5)
	end
	rig.Model:Destroy()
end

local function refresh(target: Player)
	local petId = target:GetAttribute("PetId")
	local current = rigs[target]
	if current and (petId ~= current.PetId or tierOf(target) ~= current.Tier) then
		local at = current.Pos
		local sameKind = petId == current.PetId
		release(current)
		current = nil
		if sameKind and typeof(petId) == "string" then
			local rig = build(target, petId, at)
			if rig then
				rigs[target] = rig
				burst(petPosition(rig), rig.Def.Colors.Glow, 40, SPARKLE, 10, 0.8)
			end
			return
		end
	end
	if typeof(petId) == "string" and not current then
		local rig = build(target, petId)
		if rig then
			rigs[target] = rig
			burst(petPosition(rig), rig.Def.Colors.Glow, 22, SPARKLE, 8, 0.6)
		end
	elseif current then
		plateText(current)
	end
end

local function watch(target: Player)
	for _, attribute in { "PetId", "PetLevel", "PetName" } do
		target:GetAttributeChangedSignal(attribute):Connect(function()
			refresh(target)
		end)
	end
	refresh(target)
end

-- A still copy (rest pose) for ViewportFrames: feet at the origin, facing -Z, at its tier's size.
function PetController.Preview(petId: string, level: number?): Model?
	local def = Pets.Get(petId)
	local mesh = def and MESH[petId]
	if def and mesh and CreatureBody.Has(mesh) then
		local model = Instance.new("Model")
		model.Name = petId
		local ok, body = pcall(CreatureBody.Build, mesh, model, Pets.TierScale[Pets.TierOf(level or 1)])
		if ok then
			local at = CFrame.new(0, if def.Fly then 0.3 else 0, 0)
			for index, part in body.Parts do
				part.CFrame = at * body.Offsets[index]
			end
			return model
		end
		model:Destroy()
	end
	local builder = def and BUILDERS[def.Style]
	if not def or not builder then
		return nil
	end
	local scale = (def.Size / 1.5) * Pets.TierScale[Pets.TierOf(level or 1)]
	local model = Instance.new("Model")
	model.Name = petId
	local joints: { [string]: CFrame } = {}
	local base = CFrame.new(0, if def.Fly then 0.3 else 0, 0)
	for _, s in builder(def.Colors) do
		local part = makePart(s, scale)
		local joint = (if s.Parent then joints[s.Parent] else base) * scaled(s.Joint, scale)
		joints[s.Name] = joint
		part.CFrame = joint * scaled(s.Offset, scale)
		part.Parent = model
	end
	return model
end

function PetController.State(): any
	return petState
end

function PetController.Start()
	if started then
		return
	end
	started = true
	folder = Instance.new("Folder")
	folder.Name = "OnlineCompanions"
	folder.Parent = workspace

	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Pets" and type(data) == "table" then
			petState = data
		elseif kind == "PetAct" and type(data) == "table" then
			onAct(data)
		elseif kind == "PetLevel" and type(data) == "table" then
			local rig = rigs[player]
			if rig then
				local at = petPosition(rig)
				burst(at, GOLD, if data.TierUp then 50 else 24, SPARKLE, if data.TierUp then 12 else 8, 0.7)
				floatText(at + Vector3.new(0, 1.5, 0), if data.TierUp then `{string.upper(Pets.TierNames[data.Tier] or "")}!` else `LEVEL {data.Level}`, GOLD, if data.TierUp then 22 else 16)
				OnlineUi.Sound(if data.TierUp then "victory" else "boon_pickup")
			end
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
	end)

	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		dt = math.min(dt, 1 / 15)
		for target, rig in rigs do
			local ok, err = pcall(step, rig, dt, t)
			if not ok then
				warn(`[PetController] {err}`)
				rigs[target] = nil
				rig.Model:Destroy()
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not OnlineClient.InWorld() or not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		if Keybinds.Pressed("Companion", input.KeyCode) then
			OnlineClient.Send("TogglePet")
		elseif Keybinds.Pressed("MountRandom", input.KeyCode) then
			OnlineClient.Send("MountRandom")
		end
	end)
end

return PetController
