-- Pantheon Online mounts on the client (roblox/ONLINE.md "Mounts and Companions", project 4; first built in "Wave 3").
--  * X (in the world): OnlineAction "Mount" (the server toggles: summon cast / dismount; Services/Online/MountService).
--  * Every client renders every mounted player's mount (player attributes Mounted + MountId) as its sculpted toon body
--    when imported (Controllers/Online/MountBody: the skinned mesh ReplicatedStorage.VfxMeshes.Mounts.<Mounts.Mesh>
--    from vfx/Roblox/MountBodies.glb, played from MountKits by roblox/tools/mount_to_roblox.py: Idle <-> Run blended
--    by the rider's speed, Run's rate scaled to it, a dust puff per footfall, socket VFX: flames, foxfire, sun discs,
--    lanterns, ghost wisps). Otherwise (not imported yet) it falls back to a procedural model of
--    anchored Parts (ellipsoids, blocks, wedges, wheels) in Workspace.OnlineMounts, built from Shared/Online/Mounts
--    Style + Colors by BUILDERS (Camel, Skiff, Scarab, Fox, Nightmare, Pegasus, Elk, Bull, Hound, Steed, Sleipnir,
--    Phoenix, Chariot, Barque), at ground level under the character's root, facing its LookVector, sized for the 3x
--    toon bodies. The rider sits SeatHeight studs up (HeroAnimator / HeroBody raise the body and play the Ride pose
--    while Mounted). Animated every frame from one spec list (joints + per-part anims): a gallop bob and pitch, leg
--    swing (trot / bound / gallop / an insect's tripod gait), neck, tail, ears, wing beats (folded at rest), orbiting
--    foxfire, flickering flames, the sail's billow, chariot wheels rolling with the distance travelled, hovering hulls;
--    a ground trail by Mounts Trail (dust, snow, mist, embers, sparks, sparkles, flame) and a puff on every footfall.
--  * Summon: while a player's MountCast attribute is set a gather swirl plays at their feet (and the local player
--    gets a cast bar); mounting bursts sparkles + a gold ring and fades the mount in; dismounting puffs and fades out.
--   MountController.Start()
--   MountController.SeatHeight(player) -> number?   the seat height of their current mount (nil when on foot)
--   MountController.Preview(mountId) -> Model?        a still copy for ViewportFrames (StableUi)
--   MountController.State() -> { Owned = { mountId }, Mount = mountId?, Favs = { mountId } }   ("Mounts" event)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mounts = require(Shared:WaitForChild("Online"):WaitForChild("Mounts"))
local ModelStyle = require(Shared:WaitForChild("ModelStyle"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local MountBody = require(script.Parent:WaitForChild("MountBody"))

local MountController = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local FADE_IN = 0.3
local FADE_OUT = 0.25

local folder: Folder
local started = false
local mountState: { Owned: { string }, Mount: string?, Favs: { string } } = { Owned = {}, Mount = nil, Favs = {} } -- the latest "Mounts" event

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
	Radius: number?, -- wheels; the Orbit radius
	Amp: number?, -- Flap strength (1 default)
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
	local prefix = extra and extra.Prefix or "Leg"
	local phaseShift = extra and extra.PhaseShift or 0
	for _, leg in { { "FL", -x, zFront }, { "FR", x, zFront }, { "BL", -x, zBack }, { "BR", x, zBack } } do
		local name = prefix .. leg[1]
		table.insert(out, spec(name, parent, cf(leg[2], y, leg[3]), cf(0, -len / 2, 0), Vector3.new(width, len, width), "Ball", color, {
			Anim = "Leg",
			Phase = phases[leg[1]] + phaseShift,
			Transparency = extra and extra.Transparency,
			Material = extra and extra.Material,
		}))
		table.insert(out, spec(name .. "Hoof", name, cf(0, -len + 0.15, -0.08), ID, Vector3.new(width * 1.25, 0.32, width * 1.5), "Ball", hoof, {
			Material = extra and extra.HoofMaterial,
			Transparency = extra and extra.HoofTransparency,
		}))
	end
end

-- A horse on `at` (the body joint). opts: Ghost (glassy, glowing eyes / mane), Mane (default true), ManeColor,
-- ManeMaterial, ManeTransparency, TailColor, HoofColor, HoofMaterial, Eyes (Color3, neon), EightLegs, Bulk (body
-- scale), NoEars.
local function horse(out: { Spec }, prefix: string, at: CFrame, c: any, opts: any?)
	opts = opts or {}
	local ghost = opts.Ghost == true
	local body = prefix .. "Body"
	local glass = if ghost then 0.3 else nil
	local mat = if ghost then Enum.Material.Glass else opts.Material
	local bulk = opts.Bulk or 1
	table.insert(out, spec(body, nil, at, ID, Vector3.new(1.8 * bulk, 1.9 * bulk, 4.1), "Ball", c.Body, { Anim = "Body", Transparency = glass, Material = mat }))
	table.insert(out, spec(prefix .. "Chest", body, cf(0, 0.1, -1.4), ID, Vector3.new(1.7 * bulk, 1.8 * bulk, 1.8), "Ball", c.Body, { Transparency = glass, Material = mat }))
	table.insert(out, spec(prefix .. "Rump", body, cf(0, 0.15, 1.3), ID, Vector3.new(1.85 * bulk, 1.75 * bulk, 1.7), "Ball", c.Body, { Transparency = glass, Material = mat }))
	table.insert(out, spec(prefix .. "Neck", body, cf(0, 0.55, -1.75, -32), cf(0, 1.05, 0), Vector3.new(0.85, 2.3, 1.05), "Ball", c.Body, { Anim = "Neck", Transparency = glass, Material = mat }))
	local neck = prefix .. "Neck"
	table.insert(out, spec(prefix .. "Head", neck, cf(0, 2.05, -0.1, 5), cf(0, 0, -0.55), Vector3.new(0.8, 0.85, 1.85), "Ball", c.Body, { Transparency = glass, Material = mat }))
	local head = prefix .. "Head"
	table.insert(out, spec(prefix .. "Muzzle", head, cf(0, -0.12, -1.2), ID, Vector3.new(0.66, 0.6, 0.6), "Ball", darken(c.Body, 0.12), { Transparency = glass, Material = mat }))
	for side = -1, 1, 2 do
		if not opts.NoEars then
			table.insert(out, spec(prefix .. "Ear" .. side, head, cf(side * 0.25, 0.45, 0.15, 0, 0, side * -12), ID, Vector3.new(0.22, 0.5, 0.18), "Ball", c.Body, { Anim = "Ear", Phase = side }))
		end
		local eye = opts.Eyes or (if ghost then c.Glow else nil)
		table.insert(out, spec(prefix .. "Eye" .. side, head, cf(side * 0.36, 0.15, -0.35), ID, Vector3.new(0.14, 0.2, 0.2), "Ball", eye or Color3.fromRGB(20, 16, 24), { Material = if eye then Enum.Material.Neon else nil }))
	end
	if opts.Mane ~= false then
		local maneColor = opts.ManeColor or (if ghost then c.Glow else c.Accent)
		local maneMat = opts.ManeMaterial or (if ghost then Enum.Material.Neon else Enum.Material.SmoothPlastic)
		table.insert(out, spec(prefix .. "Mane", neck, cf(0, 0.95, 0.45), ID, Vector3.new(0.3, 2.1, 0.5), "Block", maneColor, {
			Material = maneMat,
			Transparency = opts.ManeTransparency or (if ghost then 0.25 else nil),
			Anim = opts.ManeAnim,
		}))
		table.insert(out, spec(prefix .. "Forelock", head, cf(0, 0.48, 0.25, -30), ID, Vector3.new(0.26, 0.5, 0.5), "Wedge", maneColor, {
			Material = maneMat,
			Transparency = opts.ManeTransparency,
		}))
	end
	if opts.Tail ~= false then
		local tailColor = opts.TailColor or (if ghost then c.Glow else c.Accent)
		table.insert(out, spec(prefix .. "Tail", body, cf(0, 0.45, 2.0, 35), cf(0, 0, 0.95), Vector3.new(0.45, 0.6, 2.1), "Ball", tailColor, {
			Anim = "Tail",
			Material = opts.TailMaterial or (if ghost then Enum.Material.Neon else nil),
			Transparency = opts.TailTransparency or (if ghost then 0.25 else nil),
		}))
	end
	local legExtra = {
		Transparency = if ghost then 0.45 else nil,
		Material = mat,
		HoofMaterial = opts.HoofMaterial or (if ghost then Enum.Material.Neon else nil),
	}
	local hoof = opts.HoofColor or (if ghost then c.Glow else c.Trim)
	if opts.EightLegs then
		legExtra.Prefix = "LegA"
		legs(out, body, 0.62, -0.55, -1.6, 1.15, 2.45, 0.42, c.Body, hoof, "Gallop", legExtra)
		legExtra.Prefix = "LegB"
		legExtra.PhaseShift = 0.9
		legs(out, body, 0.5, -0.55, -0.95, 1.65, 2.45, 0.42, c.Body, hoof, "Gallop", legExtra)
	else
		legs(out, body, 0.55, -0.55, -1.35, 1.35, 2.45, 0.5, c.Body, hoof, "Gallop", legExtra)
	end
end

local function saddle(out: { Spec }, parent: string, at: CFrame, c: any, width: number?)
	local w = width or 1.5
	table.insert(out, spec("Blanket", parent, at * CFrame.new(0, -0.12, 0), ID, Vector3.new(w + 0.55, 0.18, 1.8), "Block", c.Trim))
	table.insert(out, spec("Saddle", parent, at, ID, Vector3.new(w, 0.36, 1.3), "Block", c.Accent))
	table.insert(out, spec("Cantle", parent, at * CFrame.new(0, 0.22, 0.6), ID, Vector3.new(w * 0.8, 0.32, 0.18), "Block", darken(c.Accent, 0.2)))
	table.insert(out, spec("Pommel", parent, at * CFrame.new(0, 0.2, -0.6), ID, Vector3.new(0.3, 0.32, 0.22), "Block", GOLD, { Material = Enum.Material.Metal }))
end

-- A wing on `parent` at `at`: a feathered fan of three layers sweeping out along ±X. `side` -1 left, 1 right.
local function wing(out: { Spec }, name: string, parent: string, at: CFrame, side: number, color: Color3, tip: Color3, length: number, extra: any?)
	local mat = extra and extra.Material
	local amp = extra and extra.Amp
	table.insert(out, spec(name, parent, at, cf(side * length * 0.42, 0, 0.15), Vector3.new(length * 0.9, 0.2, length * 0.42), "Ball", color, {
		Anim = "Flap", Phase = side, Amp = amp, Material = mat,
	}))
	table.insert(out, spec(name .. "Mid", name, cf(side * length * 0.45, 0, 0.35), ID, Vector3.new(length * 0.75, 0.16, length * 0.5), "Ball", color, { Material = mat }))
	for i = 1, 3 do
		table.insert(out, spec(name .. "Quill" .. i, name, cf(side * length * (0.3 + i * 0.2), -0.02, 0.55 + i * 0.12, 0, side * (8 + i * 9), 0), ID,
			Vector3.new(0.14, 0.5, length * 0.46), "Wedge", tip, { Material = extra and extra.TipMaterial or mat, Transparency = extra and extra.TipTransparency }))
	end
end

local BUILDERS: { [string]: (any) -> { Spec } } = {}

BUILDERS.Camel = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 3.05, 0), ID, Vector3.new(2.25, 2.0, 4.7), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Belly", "Body", cf(0, -0.4, 0), ID, Vector3.new(1.95, 1.3, 3.9), "Ball", lighten(c.Body, 0.18)))
	table.insert(out, spec("HumpF", "Body", cf(0, 0.95, -1.25), ID, Vector3.new(1.45, 1.35, 1.35), "Ball", c.Body))
	table.insert(out, spec("HumpB", "Body", cf(0, 0.95, 1.4), ID, Vector3.new(1.45, 1.3, 1.35), "Ball", c.Body))
	saddle(out, "Body", cf(0, 1.02, 0.1), c, 1.45)
	for i = -2, 2 do
		table.insert(out, spec("Tassel" .. i, "Body", cf(1.12, 0.6, 0.1 + i * 0.36), ID, Vector3.new(0.14, 0.42, 0.14), "Ball", if i % 2 == 0 then c.Accent else GOLD))
		table.insert(out, spec("TasselL" .. i, "Body", cf(-1.12, 0.6, 0.1 + i * 0.36), ID, Vector3.new(0.14, 0.42, 0.14), "Ball", if i % 2 == 0 then c.Accent else GOLD))
	end
	table.insert(out, spec("Neck", "Body", cf(0, 0.2, -2.05, -48), cf(0, 1.25, 0), Vector3.new(0.82, 2.7, 0.95), "Ball", c.Body, { Anim = "Neck" }))
	table.insert(out, spec("Head", "Neck", cf(0, 2.45, -0.05, 52), cf(0, 0, -0.45), Vector3.new(0.95, 0.85, 1.55), "Ball", c.Body))
	table.insert(out, spec("Snout", "Head", cf(0, -0.12, -0.95), ID, Vector3.new(0.75, 0.62, 0.7), "Ball", lighten(c.Body, 0.22)))
	table.insert(out, spec("Halter", "Head", cf(0, 0, -0.55), ID, Vector3.new(1.0, 0.16, 0.18), "Block", c.Accent))
	for side = -1, 1, 2 do
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.42, 0.2, -0.35), ID, Vector3.new(0.16, 0.2, 0.2), "Ball", Color3.fromRGB(24, 18, 16)))
		table.insert(out, spec("Ear" .. side, "Head", cf(side * 0.34, 0.42, 0.35, 0, 0, side * -30), ID, Vector3.new(0.18, 0.36, 0.16), "Ball", c.Body, { Anim = "Ear", Phase = side }))
		table.insert(out, spec("Bag" .. side, "Body", cf(side * 1.2, 0.05, 1.3), ID, Vector3.new(0.45, 0.85, 0.9), "Block", c.Trim))
		table.insert(out, spec("BagFlap" .. side, "Bag" .. side, cf(0, 0.38, 0), ID, Vector3.new(0.5, 0.18, 0.95), "Block", c.Accent))
	end
	table.insert(out, spec("Tail", "Body", cf(0, 0.2, 2.3, 30), cf(0, 0, 0.6), Vector3.new(0.3, 0.3, 1.3), "Ball", c.Body, { Anim = "Tail" }))
	table.insert(out, spec("TailTuft", "Tail", cf(0, 0, 1.25), ID, Vector3.new(0.4, 0.45, 0.55), "Ball", darken(c.Body, 0.35)))
	legs(out, "Body", 0.72, -0.5, -1.55, 1.55, 2.6, 0.48, c.Body, darken(c.Body, 0.45), "Trot")
	for _, leg in { "FL", "FR", "BL", "BR" } do
		table.insert(out, spec("Knee" .. leg, "Leg" .. leg, cf(0, -1.25, 0), ID, Vector3.new(0.6, 0.55, 0.6), "Ball", c.Body))
	end
	return out
end

BUILDERS.Skiff = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Hull", nil, cf(0, 0.95, 0.1), ID, Vector3.new(2.2, 0.75, 5.4), "Ball", c.Body, { Anim = "Hover", Material = Enum.Material.WoodPlanks }))
	table.insert(out, spec("Deck", "Hull", cf(0, 0.32, 0.2), ID, Vector3.new(1.7, 0.14, 3.4), "Block", lighten(c.Body, 0.15), { Material = Enum.Material.WoodPlanks }))
	table.insert(out, spec("Runner", "Hull", cf(0, -0.48, 0), ID, Vector3.new(0.35, 0.18, 6.0), "Block", c.Trim, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Prow", "Hull", cf(0, 0.35, -2.55, -35), ID, Vector3.new(0.5, 0.5, 1.2), "Ball", c.Trim))
	table.insert(out, spec("Mast", "Hull", cf(0, 2.55, -1.15), ID, Vector3.new(0.2, 4.6, 0.2), "Block", darken(c.Body, 0.3), { Material = Enum.Material.Wood }))
	table.insert(out, spec("Boom", "Mast", cf(0, -1.6, 1.4), ID, Vector3.new(0.14, 0.14, 3.0), "Block", darken(c.Body, 0.3), { Material = Enum.Material.Wood }))
	-- the sail: a striped triangle (wedges, tall edge on the mast)
	table.insert(out, spec("Sail", "Mast", cf(0.05, 0.35, 1.35, 0, 180, 0), ID, Vector3.new(0.08, 3.8, 2.7), "Wedge", c.Accent, { Anim = "Sail", Material = Enum.Material.Fabric }))
	table.insert(out, spec("SailStripe", "Sail", cf(0.03, -0.5, -0.32), ID, Vector3.new(0.08, 1.2, 0.85), "Block", c.Trim, { Material = Enum.Material.Fabric }))
	table.insert(out, spec("SailStripe2", "Sail", cf(0.03, -1.45, -0.62), ID, Vector3.new(0.08, 0.5, 1.45), "Block", c.Trim, { Material = Enum.Material.Fabric }))
	table.insert(out, spec("Pennant", "Mast", cf(0, 2.35, 0), cf(0, 0, 0.45), Vector3.new(0.06, 0.3, 0.9), "Wedge", c.Glow, { Anim = "Tail", Material = Enum.Material.Neon }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Rail" .. side, "Hull", cf(side * 0.95, 0.45, 0.3), ID, Vector3.new(0.12, 0.2, 3.2), "Block", c.Trim))
		table.insert(out, spec("Fin" .. side, "Hull", cf(side * 1.05, -0.2, 1.8, 0, 0, side * 30), ID, Vector3.new(0.9, 0.1, 0.9), "Wedge", c.Trim))
	end
	return out
end

BUILDERS.Scarab = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 2.25, 0.2), ID, Vector3.new(2.3, 1.1, 3.9), "Ball", c.Trim, { Anim = "Body" }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Shell" .. side, "Body", cf(side * 0.68, 0.45, 0.35), ID, Vector3.new(1.45, 1.35, 3.7), "Ball", c.Body, { Material = Enum.Material.Glass }))
		table.insert(out, spec("ShellRim" .. side, "Shell" .. side, cf(side * 0.42, -0.25, 0), ID, Vector3.new(0.7, 0.6, 3.3), "Ball", c.Accent, { Material = Enum.Material.Metal }))
	end
	table.insert(out, spec("Seam", "Body", cf(0, 1.12, 0.35), ID, Vector3.new(0.18, 0.18, 3.4), "Block", c.Accent, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Thorax", "Body", cf(0, 0.2, -1.95), ID, Vector3.new(2.0, 1.15, 1.35), "Ball", c.Trim))
	table.insert(out, spec("Collar", "Thorax", cf(0, 0.3, 0), ID, Vector3.new(2.1, 0.3, 1.0), "Block", c.Accent, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Head", "Thorax", cf(0, -0.05, -0.95), ID, Vector3.new(1.35, 0.8, 0.9), "Ball", c.Trim, { Anim = "Neck" }))
	table.insert(out, spec("Clypeus", "Head", cf(0, 0.05, -0.4), ID, Vector3.new(1.3, 0.22, 0.55), "Block", c.Accent, { Material = Enum.Material.Metal }))
	-- Khepri's sun, carried above the head
	-- (polish step 6: the disc was 1.35 studs of solid neon, a sun-sized blob over a cart-sized beetle; now a gold
	-- disc with a small bright heart)
	table.insert(out, spec("Sun", "Head", cf(0, 1.05, -0.3, 0, 90, 0), ID, Vector3.new(0.16, 0.9, 0.9), "Cyl", c.Accent, {
		Material = Enum.Material.Metal, Anim = "Spin", Light = { Color = c.Accent, Range = 12, Brightness = 1.1 },
	}))
	table.insert(out, spec("SunCore", "Sun", cf(0.06, 0, 0), ID, Vector3.new(0.1, 0.5, 0.5), "Cyl", Color3.fromRGB(255, 226, 150), { Material = Enum.Material.Neon }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.5, 0.15, -0.2), ID, Vector3.new(0.22, 0.24, 0.22), "Ball", c.Glow, { Material = Enum.Material.Neon }))
		table.insert(out, spec("Antenna" .. side, "Head", cf(side * 0.3, 0.3, -0.35, -35, 0, side * -25), cf(0, 0.45, 0), Vector3.new(0.1, 0.9, 0.1), "Block", c.Trim, { Anim = "Antenna", Phase = side }))
		table.insert(out, spec("AntennaClub" .. side, "Antenna" .. side, cf(0, 0.95, 0), ID, Vector3.new(0.26, 0.4, 0.26), "Ball", c.Accent))
		-- six legs, tripod gait (L1 R2 L3 together)
		for i, z in { -1.7, -0.9, -0.1 } do
			local name = "Leg" .. side .. "_" .. i
			local phase = if ((i % 2 == 1) == (side == -1)) then 0 else math.pi
			table.insert(out, spec(name, "Body", cf(side * 0.95, -0.15, z, 0, side * (i - 2) * -14, side * 62), cf(0, -0.8, 0), Vector3.new(0.34, 1.6, 0.34), "Ball", c.Trim, { Anim = "Leg", Phase = phase }))
			table.insert(out, spec(name .. "Low", name, cf(0, -1.55, 0, 0, 0, side * -72), cf(0, -0.68, 0), Vector3.new(0.26, 1.4, 0.26), "Ball", c.Trim))
			table.insert(out, spec(name .. "Claw", name .. "Low", cf(0, -1.38, -0.05), ID, Vector3.new(0.34, 0.18, 0.4), "Ball", c.Accent, { Material = Enum.Material.Metal }))
		end
	end
	saddle(out, "Body", cf(0, 1.32, 0.3), c, 1.35)
	return out
end

BUILDERS.Fox = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 2.55, 0), ID, Vector3.new(2.0, 1.75, 4.4), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Chest", "Body", cf(0, -0.15, -1.55), ID, Vector3.new(1.75, 1.65, 1.6), "Ball", lighten(c.Body, 0.2)))
	table.insert(out, spec("Back", "Body", cf(0, 0.55, 0.4), ID, Vector3.new(1.6, 0.8, 3.2), "Ball", c.Accent))
	saddle(out, "Body", cf(0, 0.95, 0), c, 1.4)
	table.insert(out, spec("Rope", "Body", cf(0, 0.55, -1.0), ID, Vector3.new(2.05, 0.2, 0.3), "Block", c.Trim))
	for i = -1, 1 do
		table.insert(out, spec("Shide" .. i, "Rope", cf(i * 0.6, -0.3, -0.16), ID, Vector3.new(0.22, 0.45, 0.05), "Block", Color3.fromRGB(250, 250, 245)))
	end
	table.insert(out, spec("Head", "Body", cf(0, 0.95, -2.35), ID, Vector3.new(1.45, 1.25, 1.4), "Ball", c.Body, { Anim = "Neck" }))
	table.insert(out, spec("Snout", "Head", cf(0, -0.2, -0.8), ID, Vector3.new(0.6, 0.5, 1.0), "Ball", c.Body))
	table.insert(out, spec("Nose", "Snout", cf(0, 0.1, -0.48), ID, Vector3.new(0.2, 0.16, 0.16), "Ball", Color3.fromRGB(28, 20, 22)))
	table.insert(out, spec("Brow", "Head", cf(0, 0.42, -0.5), ID, Vector3.new(0.5, 0.12, 0.2), "Block", c.Trim))
	for side = -1, 1, 2 do
		table.insert(out, spec("Ear" .. side, "Head", cf(side * 0.42, 0.75, 0.05, 0, 0, side * -14), ID, Vector3.new(0.45, 0.95, 0.28), "Ball", c.Body, { Anim = "Ear", Phase = side }))
		table.insert(out, spec("EarTip" .. side, "Ear" .. side, cf(0, 0.36, 0), ID, Vector3.new(0.3, 0.3, 0.2), "Ball", c.Accent))
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.4, 0.15, -0.55), ID, Vector3.new(0.16, 0.24, 0.16), "Ball", Color3.fromRGB(28, 20, 22)))
		table.insert(out, spec("Mark" .. side, "Head", cf(side * 0.42, 0.32, -0.5, 0, 0, side * 25), ID, Vector3.new(0.38, 0.1, 0.12), "Block", c.Trim))
	end
	-- three tails, foxfire at the tips
	for i, yaw in { -24, 0, 24 } do
		local name = "Tail" .. i
		table.insert(out, spec(name, "Body", cf(yaw / 60, 0.35, 2.0, -28 - (if yaw == 0 then 8 else 0), yaw, 0), cf(0, 0, 1.45), Vector3.new(0.95, 0.95, 3.0), "Ball", c.Body, { Anim = "Tail", Phase = i * 0.9 }))
		table.insert(out, spec(name .. "Tip", name, cf(0, 0, 2.75), ID, Vector3.new(0.8, 0.8, 0.95), "Ball", c.Accent))
		table.insert(out, spec(name .. "Fire", name, cf(0, 0.1, 3.3), ID, Vector3.new(0.55, 0.75, 0.55), "Ball", c.Glow, {
			Material = Enum.Material.Neon, Transparency = 0.15, Anim = "Flicker", Phase = i,
		}))
	end
	for i = 1, 3 do
		table.insert(out, spec("Wisp" .. i, "Body", ID, ID, Vector3.new(0.45, 0.6, 0.45), "Ball", c.Glow, {
			Material = Enum.Material.Neon, Transparency = 0.1, Anim = "Orbit", Phase = i * 2.1, Radius = 2.4,
			Light = if i == 1 then { Color = c.Glow, Range = 12, Brightness = 1.3 } else nil,
		}))
	end
	legs(out, "Body", 0.6, -0.45, -1.45, 1.45, 2.0, 0.5, c.Body, Color3.fromRGB(36, 26, 28), "Bound")
	return out
end

BUILDERS.Nightmare = function(c)
	local out: { Spec } = {}
	horse(out, "", cf(0, 2.95, 0), c, { Ghost = true })
	table.insert(out, spec("Saddle", "Body", cf(0, 0.92, 0.1), ID, Vector3.new(1.4, 0.35, 1.4), "Block", c.Accent))
	table.insert(out, spec("SaddleTrim", "Body", cf(0, 0.8, 0.1), ID, Vector3.new(1.9, 0.14, 1.6), "Block", c.Trim, { Material = Enum.Material.Neon, Transparency = 0.3 }))
	table.insert(out, spec("Wisp", "Body", cf(0, 0, 0), ID, Vector3.new(0.4, 0.4, 0.4), "Ball", c.Glow, {
		Transparency = 1,
		Light = { Color = c.Glow, Range = 16, Brightness = 1.4 },
	}))
	return out
end

BUILDERS.Pegasus = function(c)
	local out: { Spec } = {}
	horse(out, "", cf(0, 2.95, 0), c, { ManeColor = c.Accent, TailColor = c.Accent, HoofColor = c.Trim, HoofMaterial = Enum.Material.Metal })
	saddle(out, "Body", cf(0, 0.92, 0.25), { Trim = Color3.fromRGB(60, 110, 190), Accent = c.Trim }, 1.4)
	for side = -1, 1, 2 do
		wing(out, "Wing" .. side, "Body", cf(side * 0.7, 0.75, -0.75, 0, 0, side * 18), side, c.Body, lighten(c.Accent, 0.4), 3.8)
	end
	table.insert(out, spec("Plume", "Head", cf(0, 0.6, 0.35), ID, Vector3.new(0.2, 0.7, 0.45), "Ball", c.Accent))
	return out
end

BUILDERS.Elk = function(c)
	local out: { Spec } = {}
	horse(out, "", cf(0, 3.0, 0), c, { Mane = false, Tail = false, HoofColor = darken(c.Accent, 0.3), Bulk = 1.08 })
	table.insert(out, spec("Ruff", "Neck", cf(0, 0.2, -0.2), ID, Vector3.new(1.15, 1.6, 1.15), "Ball", c.Accent))
	table.insert(out, spec("Beard", "Head", cf(0, -0.5, -0.3), ID, Vector3.new(0.35, 0.6, 0.45), "Ball", c.Accent))
	table.insert(out, spec("Scut", "Body", cf(0, 0.55, 2.05), ID, Vector3.new(0.5, 0.55, 0.45), "Ball", Color3.fromRGB(250, 250, 250)))
	saddle(out, "Body", cf(0, 0.98, 0.2), { Trim = c.Trim, Accent = c.Accent }, 1.45)
	local ice = lighten(c.Glow, 0.25)
	for side = -1, 1, 2 do
		local beam = "Antler" .. side
		table.insert(out, spec(beam, "Head", cf(side * 0.3, 0.45, 0.35, 15, 0, side * -32), cf(0, 0.9, 0), Vector3.new(0.2, 1.8, 0.2), "Block", ice, { Material = Enum.Material.Ice }))
		table.insert(out, spec(beam .. "Top", beam, cf(0, 1.75, 0, 35, 0, side * 25), cf(0, 0.55, 0), Vector3.new(0.18, 1.1, 0.18), "Block", ice, { Material = Enum.Material.Ice }))
		for i, h in { 0.7, 1.3 } do
			table.insert(out, spec(beam .. "Tine" .. i, beam, cf(0, h, 0, -50, 0, side * -20), cf(0, 0.38, 0), Vector3.new(0.14, 0.8, 0.14), "Block", ice, { Material = Enum.Material.Ice }))
		end
		table.insert(out, spec(beam .. "Glint", beam .. "Top", cf(0, 1.1, 0), ID, Vector3.new(0.22, 0.22, 0.22), "Ball", c.Glow, { Material = Enum.Material.Neon }))
	end
	return out
end

BUILDERS.Bull = function(c)
	local out: { Spec } = {}
	local metal = Enum.Material.Metal
	table.insert(out, spec("Body", nil, cf(0, 2.95, 0), ID, Vector3.new(2.5, 2.3, 4.3), "Ball", c.Body, { Anim = "Body", Material = metal }))
	table.insert(out, spec("Hump", "Body", cf(0, 0.6, -1.2), ID, Vector3.new(2.3, 1.7, 1.8), "Ball", c.Body, { Material = metal }))
	table.insert(out, spec("Band", "Body", cf(0, 0, -0.2), ID, Vector3.new(2.6, 2.35, 0.3), "Ball", c.Accent, { Material = metal }))
	table.insert(out, spec("Band2", "Body", cf(0, 0, 1.2), ID, Vector3.new(2.55, 2.25, 0.3), "Ball", c.Accent, { Material = metal }))
	for i = -1, 1 do
		table.insert(out, spec("Patina" .. i, "Body", cf(1.05, 0.2 + i * 0.3, 0.5 + i * 0.6), ID, Vector3.new(0.4, 0.5, 0.7), "Ball", c.Trim))
	end
	-- the furnace heart, glowing through a grate in the chest
	table.insert(out, spec("Furnace", "Body", cf(0, -0.1, -2.05), ID, Vector3.new(1.0, 1.0, 0.5), "Ball", c.Glow, {
		Material = Enum.Material.Neon, Anim = "Flicker", Light = { Color = c.Glow, Range = 14, Brightness = 1.8 },
	}))
	for i = -1, 1 do
		table.insert(out, spec("Grate" .. i, "Body", cf(i * 0.28, -0.1, -2.25), ID, Vector3.new(0.1, 1.0, 0.1), "Block", c.Accent, { Material = metal }))
	end
	saddle(out, "Body", cf(0, 1.15, 0.45), { Trim = Color3.fromRGB(110, 30, 30), Accent = c.Accent }, 1.5)
	table.insert(out, spec("Head", "Body", cf(0, 0.1, -2.45, 18), cf(0, 0, -0.5), Vector3.new(1.45, 1.25, 1.5), "Ball", c.Body, { Anim = "Neck", Material = metal }))
	table.insert(out, spec("Muzzle", "Head", cf(0, -0.25, -0.75), ID, Vector3.new(1.1, 0.75, 0.7), "Ball", darken(c.Body, 0.15), { Material = metal }))
	table.insert(out, spec("Ring", "Muzzle", cf(0, -0.2, -0.35, 90, 0, 0), ID, Vector3.new(0.5, 0.08, 0.5), "Cyl", GOLD, { Material = metal }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.55, 0.25, -0.35), ID, Vector3.new(0.2, 0.2, 0.2), "Ball", c.Glow, { Material = Enum.Material.Neon }))
		table.insert(out, spec("Horn" .. side, "Head", cf(side * 0.6, 0.45, 0.1, 0, 0, side * -70), cf(0, 0.5, 0), Vector3.new(0.34, 1.1, 0.34), "Ball", lighten(c.Body, 0.3), { Material = metal }))
		table.insert(out, spec("HornTip" .. side, "Horn" .. side, cf(0, 1.0, 0, -15, 0, side * 70), cf(0, 0.38, 0), Vector3.new(0.22, 0.8, 0.22), "Ball", lighten(c.Body, 0.45), { Material = metal }))
		table.insert(out, spec("Ear" .. side, "Head", cf(side * 0.75, 0.1, 0.25, 0, 0, side * -80), ID, Vector3.new(0.22, 0.5, 0.3), "Ball", c.Body, { Anim = "Ear", Phase = side, Material = metal }))
	end
	table.insert(out, spec("Tail", "Body", cf(0, 0.55, 2.1, 30), cf(0, 0, 0.8), Vector3.new(0.22, 0.22, 1.7), "Block", c.Accent, { Anim = "Tail", Material = metal }))
	table.insert(out, spec("TailTip", "Tail", cf(0, 0, 1.6), ID, Vector3.new(0.4, 0.4, 0.4), "Ball", c.Glow, { Material = Enum.Material.Neon }))
	legs(out, "Body", 0.82, -0.7, -1.45, 1.45, 2.25, 0.7, c.Body, darken(c.Accent, 0.3), "Trot", { Material = metal, HoofMaterial = metal })
	return out
end

BUILDERS.Hound = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 2.6, 0.2), ID, Vector3.new(1.9, 1.7, 4.1), "Ball", c.Body, { Anim = "Body" }))
	table.insert(out, spec("Chest", "Body", cf(0, 0.05, -1.5), ID, Vector3.new(2.05, 1.95, 1.8), "Ball", c.Body))
	table.insert(out, spec("Belly", "Body", cf(0, -0.45, 0.3), ID, Vector3.new(1.5, 0.9, 2.8), "Ball", c.Accent))
	saddle(out, "Body", cf(0, 0.92, 0.25), { Trim = c.Accent, Accent = c.Trim }, 1.35)
	-- two heads, each on its own neck
	for side = -1, 1, 2 do
		local neck = "Neck" .. side
		table.insert(out, spec(neck, "Chest", cf(side * 0.45, 0.5, -0.5, -55, side * -16, 0), cf(0, 0.75, 0), Vector3.new(0.8, 1.6, 0.85), "Ball", c.Body, { Anim = "Neck", Phase = side }))
		local head = "Head" .. side
		table.insert(out, spec(head, neck, cf(0, 1.5, -0.1, 55, 0, 0), cf(0, 0, -0.3), Vector3.new(1.0, 0.9, 1.15), "Ball", c.Body))
		table.insert(out, spec(head .. "Snout", head, cf(0, -0.15, -0.75), ID, Vector3.new(0.55, 0.45, 0.9), "Ball", c.Trim))
		table.insert(out, spec(head .. "Jaw", head .. "Snout", cf(0, -0.22, 0.05), ID, Vector3.new(0.5, 0.18, 0.8), "Ball", c.Glow, { Material = Enum.Material.Neon, Transparency = 0.2 }))
		for e = -1, 1, 2 do
			table.insert(out, spec(head .. "Eye" .. e, head, cf(e * 0.3, 0.15, -0.45), ID, Vector3.new(0.16, 0.12, 0.12), "Ball", c.Glow, { Material = Enum.Material.Neon }))
			table.insert(out, spec(head .. "Ear" .. e, head, cf(e * 0.32, 0.55, 0.15, -10, 0, e * -18), ID, Vector3.new(0.22, 0.6, 0.16), "Wedge", c.Trim, { Anim = "Ear", Phase = e }))
		end
	end
	-- a mane of live coals along the neck and spine
	for i = 0, 5 do
		local z = -1.9 + i * 0.6
		table.insert(out, spec("Coal" .. i, "Body", cf(0, 0.85 - i * 0.04, z, 0, 0, 0), cf(0, 0.25, 0), Vector3.new(0.3, 0.6 - i * 0.05, 0.5), "Wedge", if i % 2 == 0 then c.Glow else lighten(c.Glow, 0.35), {
			Material = Enum.Material.Neon, Anim = "Flicker", Phase = i,
		}))
	end
	table.insert(out, spec("Heat", "Chest", ID, ID, Vector3.new(0.3, 0.3, 0.3), "Ball", c.Glow, { Transparency = 1, Light = { Color = c.Glow, Range = 14, Brightness = 1.6 } }))
	table.insert(out, spec("Tail", "Body", cf(0, 0.3, 2.05, -20), cf(0, 0, 0.9), Vector3.new(0.4, 0.4, 2.0), "Ball", c.Body, { Anim = "Tail" }))
	table.insert(out, spec("TailFire", "Tail", cf(0, 0.1, 1.9), ID, Vector3.new(0.45, 0.7, 0.45), "Ball", c.Glow, { Material = Enum.Material.Neon, Anim = "Flicker", Phase = 3 }))
	legs(out, "Body", 0.65, -0.4, -1.55, 1.3, 2.1, 0.55, c.Body, c.Trim, "Bound")
	return out
end

BUILDERS.Steed = function(c)
	local out: { Spec } = {}
	horse(out, "", cf(0, 3.0, 0), c, {
		Bulk = 1.06,
		ManeColor = c.Glow, ManeMaterial = Enum.Material.Neon, ManeTransparency = 0.1, ManeAnim = "Flicker",
		TailColor = c.Glow, TailMaterial = Enum.Material.Neon, TailTransparency = 0.1,
		HoofColor = c.Glow, HoofMaterial = Enum.Material.Neon,
		Eyes = c.Glow,
	})
	-- barding: a chanfron on the face, plates on the chest
	table.insert(out, spec("Chanfron", "Head", cf(0, 0.32, -0.55, -8, 0, 0), ID, Vector3.new(0.55, 0.14, 1.5), "Block", c.Accent, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Spike", "Chanfron", cf(0, 0.3, 0.3, -30, 0, 0), ID, Vector3.new(0.14, 0.6, 0.14), "Wedge", c.Trim, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Peytral", "Chest", cf(0, -0.1, -0.55), ID, Vector3.new(1.9, 1.3, 0.6), "Ball", c.Accent, { Material = Enum.Material.Metal }))
	table.insert(out, spec("PeytralGem", "Peytral", cf(0, 0.1, -0.3), ID, Vector3.new(0.35, 0.35, 0.2), "Ball", c.Glow, { Material = Enum.Material.Neon }))
	saddle(out, "Body", cf(0, 0.98, 0.2), { Trim = c.Accent, Accent = darken(c.Accent, 0.3) }, 1.45)
	for i = 1, 3 do
		table.insert(out, spec("Flame" .. i, "Neck", cf(0, 0.35 + i * 0.55, 0.55), cf(0, 0.3, 0), Vector3.new(0.24, 0.8, 0.5), "Wedge", lighten(c.Glow, 0.25), {
			Material = Enum.Material.Neon, Anim = "Flicker", Phase = i * 1.7,
		}))
	end
	table.insert(out, spec("Glow", "Body", ID, ID, Vector3.new(0.3, 0.3, 0.3), "Ball", c.Glow, { Transparency = 1, Light = { Color = c.Glow, Range = 16, Brightness = 1.5 } }))
	return out
end

BUILDERS.Sleipnir = function(c)
	local out: { Spec } = {}
	horse(out, "", cf(0, 2.95, 0), c, { EightLegs = true, ManeColor = c.Accent, TailColor = c.Accent, HoofColor = c.Accent })
	saddle(out, "Body", cf(0, 0.95, 0.2), { Trim = Color3.fromRGB(120, 40, 36), Accent = Color3.fromRGB(96, 64, 44) }, 1.45)
	for i = 1, 3 do
		table.insert(out, spec("Rune" .. i, "Mane", cf(0.17, 0.75 - i * 0.5, 0), ID, Vector3.new(0.06, 0.28, 0.18), "Block", c.Glow, { Material = Enum.Material.Neon }))
		table.insert(out, spec("RuneL" .. i, "Mane", cf(-0.17, 0.75 - i * 0.5, 0), ID, Vector3.new(0.06, 0.28, 0.18), "Block", c.Glow, { Material = Enum.Material.Neon }))
	end
	for i = 1, 4 do
		local x, z = (if i % 2 == 0 then 0.6 else -0.55), -1.2 + i * 0.6
		table.insert(out, spec("Dapple" .. i, "Body", cf(x, 0.55, z), ID, Vector3.new(0.55, 0.4, 0.55), "Ball", lighten(c.Body, 0.25)))
	end
	return out
end

BUILDERS.Phoenix = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Body", nil, cf(0, 3.35, 0.2), ID, Vector3.new(2.0, 1.8, 3.4), "Ball", c.Body, { Anim = "Hover" }))
	table.insert(out, spec("Breast", "Body", cf(0, -0.25, -1.0), ID, Vector3.new(1.8, 1.7, 1.6), "Ball", c.Accent))
	saddle(out, "Body", cf(0, 0.92, 0.15), { Trim = c.Trim, Accent = darken(c.Trim, 0.2) }, 1.35)
	table.insert(out, spec("Neck", "Body", cf(0, 0.45, -1.4, -25), cf(0, 0.75, 0), Vector3.new(0.8, 1.6, 0.85), "Ball", c.Body, { Anim = "Neck" }))
	table.insert(out, spec("Head", "Neck", cf(0, 1.55, -0.1, 25), cf(0, 0, -0.25), Vector3.new(0.95, 0.9, 1.1), "Ball", c.Body))
	table.insert(out, spec("Beak", "Head", cf(0, -0.1, -0.85, 0, 180, 0), ID, Vector3.new(0.4, 0.4, 0.7), "Wedge", c.Accent, { Material = Enum.Material.Metal }))
	for side = -1, 1, 2 do
		table.insert(out, spec("Eye" .. side, "Head", cf(side * 0.38, 0.12, -0.35), ID, Vector3.new(0.15, 0.18, 0.18), "Ball", Color3.fromRGB(255, 250, 220), { Material = Enum.Material.Neon }))
		wing(out, "Wing" .. side, "Body", cf(side * 0.75, 0.55, -0.4, 0, 0, side * 12), side, c.Body, c.Glow, 4.2, {
			TipMaterial = Enum.Material.Neon, Amp = 1.25,
		})
		table.insert(out, spec("Talon" .. side, "Body", cf(side * 0.45, -0.95, -0.2, 40, 0, 0), ID, Vector3.new(0.3, 0.7, 0.3), "Ball", c.Trim))
	end
	for i = 1, 3 do
		table.insert(out, spec("Crest" .. i, "Head", cf((i - 2) * 0.18, 0.45, 0.3, 30 + (i - 2) * 10, 0, (i - 2) * -15), cf(0, 0.45, 0), Vector3.new(0.12, 1.0, 0.3), "Wedge", c.Glow, {
			Material = Enum.Material.Neon, Anim = "Flicker", Phase = i,
		}))
		table.insert(out, spec("Plume" .. i, "Body", cf((i - 2) * 0.45, 0.15, 1.5, 20, (i - 2) * 16, 0), cf(0, 0, 1.6), Vector3.new(0.4, 0.22, 3.2), "Ball", if i == 2 then c.Accent else c.Body, {
			Anim = "Tail", Phase = i,
		}))
		table.insert(out, spec("PlumeFire" .. i, "Plume" .. i, cf(0, 0, 3.15), ID, Vector3.new(0.6, 0.4, 0.9), "Ball", c.Glow, { Material = Enum.Material.Neon, Transparency = 0.1, Anim = "Flicker", Phase = i + 4 }))
	end
	table.insert(out, spec("Heart", "Body", ID, ID, Vector3.new(0.3, 0.3, 0.3), "Ball", c.Glow, { Transparency = 1, Light = { Color = c.Glow, Range = 18, Brightness = 1.8 } }))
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
	horse(out, "H", cf(0, 2.75, -5.4), c, nil)
	table.insert(out, spec("HPlume", "HHead", cf(0, 0.6, 0.35), ID, Vector3.new(0.22, 0.7, 0.5), "Ball", c.Glow, { Material = Enum.Material.Neon }))
	table.insert(out, spec("HHarness", "HBody", cf(0, 0.2, -0.8), ID, Vector3.new(1.9, 0.3, 0.4), "Block", c.Accent, { Material = Enum.Material.Metal }))
	return out
end

BUILDERS.Barque = function(c)
	local out: { Spec } = {}
	table.insert(out, spec("Hull", nil, cf(0, 1.75, 0.2), ID, Vector3.new(2.6, 1.1, 6.0), "Ball", c.Body, { Anim = "Hover", Material = Enum.Material.Metal }))
	table.insert(out, spec("Deck", "Hull", cf(0, 0.48, 0), ID, Vector3.new(2.0, 0.2, 4.2), "Block", c.Accent))
	table.insert(out, spec("Keel", "Hull", cf(0, -0.45, 0), ID, Vector3.new(0.5, 0.4, 5.0), "Block", c.Trim, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Prow", "Hull", cf(0, 0.75, -3.0), ID, Vector3.new(1.3, 1.05, 1.3), "Ball", c.Body, { Material = Enum.Material.Metal }))
	table.insert(out, spec("Sun", "Prow", cf(0, 1.0, 0.1, 0, 90, 0), ID, Vector3.new(0.16, 1.2, 1.2), "Cyl", c.Glow, {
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
	Puff: ParticleEmitter?,
	Step: number,
	DustPart: BasePart,
	Phase: number,
	Distance: number,
	Yaw: number?,
	Speed: number,
	LastPos: Vector3?,
	Alpha: number, -- fade 0..1
	Leaving: boolean,
	Born: number,
	Body: any?, -- the sculpted toon body (MountBody) when imported; Parts is empty then
	BodyBase: { CFrame }?,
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
	-- one material / colour policy for part-built models (Shared/ModelStyle: no white or neon blowouts)
	local color, material, transparency, reflectance = ModelStyle.Tone(s.Color, s.Material, s.Transparency, s.Size)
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

local FIRE = "rbxasset://textures/particles/fire_main.dds"

-- The ground trail while moving (Mounts.Defs Trail) and a footfall puff for legged mounts.
local TRAILS: { [string]: { [string]: any } } = {
	Dust = { Texture = SMOKE, Color = Color3.fromRGB(214, 190, 150), Light = 0, Size = { 0.6, 2.2 }, Rise = 1.5, Transparency = 0.55 },
	Snow = { Texture = SMOKE, Color = Color3.fromRGB(235, 245, 255), Light = 0.3, Size = { 0.5, 1.8 }, Rise = 0.8, Transparency = 0.4 },
	Mist = { Texture = SMOKE, Light = 0.6, Size = { 0.6, 2.2 }, Rise = 1.5, Transparency = 0.5, UseGlow = true },
	Embers = { Texture = SPARKLE, Light = 1, Size = { 0.35, 0 }, Rise = 5, Transparency = 0.1, UseGlow = true, Speed = { 1, 4 } },
	Sparks = { Texture = SPARKLE, Color = Color3.fromRGB(255, 190, 90), Light = 1, Size = { 0.3, 0 }, Rise = -6, Transparency = 0.05, Speed = { 4, 8 } },
	Sparkle = { Texture = SPARKLE, Light = 1, Size = { 0.5, 0 }, Rise = -2, Transparency = 0.1, UseGlow = true, Speed = { 0.5, 2 } },
	Flame = { Texture = FIRE, Light = 0.9, Size = { 1.1, 0.2 }, Rise = 4, Transparency = 0.25, UseGlow = true, Speed = { 0.5, 2 } },
}

local function dustFor(def: any, part: BasePart): ParticleEmitter
	local trail = TRAILS[def.Trail or "Dust"] or TRAILS.Dust
	local color = if trail.UseGlow then def.Colors.Glow else trail.Color
	return emitter(part, {
		Texture = trail.Texture,
		Color = ColorSequence.new(color),
		LightEmission = trail.Light,
		Rate = 0,
		Lifetime = NumberRange.new(0.5, 0.95),
		Speed = NumberRange.new(trail.Speed and trail.Speed[1] or 1, trail.Speed and trail.Speed[2] or 3),
		SpreadAngle = Vector2.new(70, 25),
		Acceleration = Vector3.new(0, trail.Rise, 0),
		Drag = 1.5,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, trail.Size[1]), NumberSequenceKeypoint.new(1, trail.Size[2]) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, trail.Transparency), NumberSequenceKeypoint.new(1, 1) }),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-40, 40),
	})
end

-- VFX on a toon body's sockets (MountKits Sockets: points riding a bone): flames, foxfire, sun discs, lanterns.
local function socketFx(def: any, body: any)
	local glow = def.Colors.Glow
	-- a body whose baked vertex colours read near-black in the world's light (bot pass 2026-12-19: the Bronze Bull)
	-- gets soft fill lights just outside its flanks and over its back, tinted to its body colour
	local fill = tonumber(def.BodyFill)
	if fill and body.Main then
		for _, offset in { Vector3.new(3.6, 0.6, 0), Vector3.new(-3.6, 0.6, 0), Vector3.new(0, 3.4, 0.8) } do
			local a = Instance.new("Attachment")
			a.Name = "BodyFill"
			a.Position = offset
			a.Parent = body.Main
			local l = Instance.new("PointLight")
			l.Color = def.Colors.Body:Lerp(Color3.new(1, 1, 1), 0.35)
			l.Range = 8
			l.Brightness = fill
			l.Shadows = false
			l.Parent = a
		end
		-- 2026-12-24: the lights alone left it murky; a faint fill-only Highlight lifts the whole body to bronze
		-- (only bodies with BodyFill get one, so the 31-highlight budget isn't at risk)
		local h = Instance.new("Highlight")
		h.Name = "BodyFillTint"
		h.FillColor = def.Colors.Body:Lerp(Color3.new(1, 0.85, 0.6), 0.3)
		h.FillTransparency = 0.72
		h.OutlineTransparency = 1
		h.DepthMode = Enum.HighlightDepthMode.Occluded
		h.Adornee = body.Model
		h.Parent = body.Model
	end
	local fiery = def.Trail == "Embers" or def.Trail == "Flame" or def.Trail == "Sparks"
	for name, a in MountBody.Sockets(body) do
		local function light(range: number, brightness: number)
			local l = Instance.new("PointLight")
			l.Color = glow
			l.Range = range
			l.Brightness = brightness
			l.Shadows = false
			l.Parent = a
		end
		if name == "Sun" or name == "Bow" or name == "Stern" or name == "Furnace" then
			light(if name == "Sun" then 9 else 7, 1.2)
			emitter(a, {
				Texture = SPARKLE, Color = ColorSequence.new(glow), LightEmission = 1, Rate = 4,
				Lifetime = NumberRange.new(0.6, 1.1), Speed = NumberRange.new(0.3, 1), SpreadAngle = Vector2.new(180, 180),
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) }),
				Transparency = NumberSequence.new(0.15),
			})
		elseif string.match(name, "^Tail%dTip$") then
			-- foxfire on each tail tip
			light(6, 1)
			emitter(a, {
				Texture = SPARKLE, Color = ColorSequence.new(glow), LightEmission = 1, Rate = 8,
				Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(0.2, 0.8), Acceleration = Vector3.new(0, 2, 0),
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) }),
				Transparency = NumberSequence.new(0.1),
			})
		elseif fiery and (name == "Mane" or name == "Tail" or name == "Crest" or name == "Nose"
			or string.match(name, "^Maw") or string.match(name, "^Wing")) then
			if name == "Mane" or name == "Crest" then
				light(8, 1.1)
			end
			emitter(a, {
				Texture = FIRE, Color = ColorSequence.new(glow), LightEmission = 0.9,
				Rate = if name == "Nose" then 3 else 10, Lifetime = NumberRange.new(0.3, 0.6),
				Speed = NumberRange.new(0.5, 1.5), Acceleration = Vector3.new(0, 4, 0), Drag = 1,
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0.1) }),
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) }),
				Rotation = NumberRange.new(0, 360),
			})
		elseif name == "Mane" or name == "Tail" or name == "AntlerL" or name == "AntlerR" or name == "Body" then
			-- ghostly wisps (nightmares, the frost elk's antlers)
			emitter(a, {
				Texture = if string.match(name, "^Antler") then SPARKLE else SMOKE, Color = ColorSequence.new(glow),
				LightEmission = 0.7, Rate = if name == "Body" then 3 else 5, Lifetime = NumberRange.new(0.5, 1),
				Speed = NumberRange.new(0.3, 1), Acceleration = Vector3.new(0, 1.5, 0),
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0.1) }),
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 1) }),
			})
		end
	end
end

local function build(target: Player, mountId: string): Rig?
	local def = Mounts.Get(mountId)
	local builder = def and BUILDERS[def.Style]
	local useBody = def ~= nil and MountBody.Has(mountId)
	if not def or not (builder or useBody) then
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
		Puff = nil,
		Step = 0,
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
	if useBody then
		local ok, body = pcall(MountBody.Build, mountId, model)
		if ok then
			rig.Body = body
			rig.PartList = body.Parts
			for _, part in body.Parts do
				part.Transparency = 1
			end
			socketFx(def, body)
		else
			warn(`[MountController] {mountId}: {body}`)
			useBody = false
		end
	end
	if not useBody and builder then
		for _, s in builder(def.Colors) do
			local part = makePart(s)
			local built: Built = { Spec = s, Part = part, BaseTransparency = part.Transparency }
			part.Transparency = 1
			part.Parent = model
			table.insert(rig.Parts, built)
			rig.ByName[s.Name] = built
			table.insert(rig.PartList, part)
		end
	elseif not useBody then
		model:Destroy()
		return nil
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
	if not def.Hover then
		rig.Puff = emitter(dustPart, {
			Texture = SMOKE,
			Color = ColorSequence.new(if def.Trail == "Snow" then Color3.fromRGB(240, 248, 255) else Color3.fromRGB(222, 200, 160)),
			Rate = 0,
			Lifetime = NumberRange.new(0.35, 0.6),
			Speed = NumberRange.new(2, 4),
			SpreadAngle = Vector2.new(80, 10),
			Acceleration = Vector3.new(0, 1, 0),
			Drag = 3,
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1.5) }),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) }),
		})
	end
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

-- The rider's facing: the drawn hero body's (HeroBody turns it onto the way it moves; the root only faces the aim),
-- else the root's.
local heroBody: any = nil
local function facingOf(character: Model, root: BasePart): Vector3
	if heroBody == nil then
		local module = script.Parent.Parent:FindFirstChild("HeroBody")
		local ok, result = pcall(require, module :: ModuleScript)
		heroBody = if ok and type(result) == "table" then result else false
	end
	local look = heroBody and heroBody.Look(character)
	local v = look and look.Facing
	if typeof(v) == "Vector3" and v.X * v.X + v.Z * v.Z > 0.01 then
		return v
	end
	return root.CFrame.LookVector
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
	elseif anim == "Flap" then
		local amp = s.Amp or 1
		local beat = math.sin(t * (5 + 3 * move) + p) * (0.15 + 0.5 * move) * amp
		local fold = (1 - move) * 0.25
		return CFrame.Angles(0, -p * fold, p * (0.2 + beat + math.sin(t * 1.6) * 0.05))
	elseif anim == "Orbit" then
		local a = t * 1.8 + p
		local r = s.Radius or 2.2
		return CFrame.new(math.cos(a) * r, 0.8 + math.sin(t * 3 + p) * 0.35, math.sin(a) * r * 1.5)
	elseif anim == "Flicker" then
		return CFrame.new(0, math.sin(t * 13 + p) * 0.05, 0) * CFrame.Angles(math.sin(t * 11 + p) * 0.14, 0, math.sin(t * 9.3 + p * 1.7) * 0.14)
	elseif anim == "Antenna" then
		return CFrame.Angles(math.sin(t * 2.6 + p) * 0.2 - 0.15 * move, 0, math.sin(t * 1.9 + p) * 0.12)
	elseif anim == "Sail" then
		return CFrame.Angles(0, math.sin(t * 1.2) * 0.08 + 0.15 * move, math.sin(t * 0.9) * 0.03)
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

	local look = facingOf(character, root)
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

	local body = rig.Body
	if body then
		-- the toon body: every part rides the ground frame, the bones do the rest
		local at = base * CFrame.new(0, rise, 0)
		local cframes = table.create(#body.Parts)
		for index, part in body.Parts do
			cframes[index] = at * body.Offsets[index]
			local want = 1 - (1 - body.Base[index]) * rig.Alpha
			if math.abs(part.Transparency - want) > 0.01 then
				part.Transparency = want
			end
		end
		workspace:BulkMoveTo(body.Parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		MountBody.Animate(body, dt, rig.Speed)
		rig.DustPart.CFrame = base * CFrame.new(0, 0.2, 0.6)
		if rig.Dust then
			local idle = if rig.Def.Hover then 4 else 0
			rig.Dust.Rate = if rig.Leaving then 0 else idle + 24 * move
		end
		-- a puff on every footfall of the Run clip
		local stepIndex = MountBody.Footfalls(body)
		if stepIndex ~= rig.Step then
			rig.Step = stepIndex
			if rig.Puff and move > 0.3 and not rig.Leaving then
				rig.Puff:Emit(3)
			end
		end
		return true
	end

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
	if rig.Dust then
		local idle = if rig.Def.Hover then 4 else 0
		rig.Dust.Rate = if rig.Leaving then 0 else idle + 24 * move
	end
	-- a puff on every footfall (two per stride)
	local stepIndex = math.floor(rig.Phase / math.pi)
	if stepIndex ~= rig.Step then
		rig.Step = stepIndex
		if rig.Puff and move > 0.3 and not rig.Leaving then
			rig.Puff:Emit(3)
		end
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
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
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
	local def = Mounts.Get(player:GetAttribute("MountCastId")) or Mounts.Get(mountState.Mount)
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
	if def and MountBody.Has(mountId) then
		local model = Instance.new("Model")
		model.Name = mountId
		local ok, body = pcall(MountBody.Build, mountId, model)
		if ok then
			for index, part in body.Parts do
				part.CFrame = body.Offsets[index]
			end
			return model
		end
		model:Destroy()
	end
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
function MountController.State(): { Owned: { string }, Mount: string?, Favs: { string } }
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
				Favs = if type(data.Favs) == "table" then data.Favs else {},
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
				for _, part in rig.PartList do
					part.Transparency = 1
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

	local function onKeyBegan(input: any, gameProcessed: boolean)
		if Keybinds.Pressed("Mount", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			OnlineClient.Send("Mount")
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)
end

return MountController
