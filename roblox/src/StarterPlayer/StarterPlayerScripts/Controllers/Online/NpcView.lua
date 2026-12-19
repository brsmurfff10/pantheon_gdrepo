-- Pantheon Online NPCs on the client (builder E1; started by DialogUi, not by ClientMain): draws every NPC whose
-- anchor NpcService placed (Workspace.World.<Zone>.Npcs.<npcId>, tag "OnlineNpc") as a part-built toon figure from
-- Shared/Online/Npcs (robe, head, headwear, a held prop per NPC), with a nameplate (role icon, name, title), a floating
-- quest mark ("!" offer, "?" turn-in / talk, grey "?" in progress), an idle (breathing bob, arms swaying, the head
-- leading the body round toward a nearby player), a greeting when a dialog opens (a wave, or open arms for traders, a
-- nod and a little hop), talking gestures while in conversation, and ambient chatter bubbles. Figures are local, non-colliding, non-queryable parts (the server's anchor
-- collides).
-- Talking: F within Npcs.InteractRange (10) studs of the nearest NPC, a click on the figure (ray against its body
-- capsule), or a tap on the on-screen prompt -> OnlineAction Talk(npcId); the server re-checks the range.
--   NpcView.Start()
--   NpcView.SetIndicators({ [npcId] = "TurnIn" | "Talk" | "Available" | "Active" })   (QuestUi, from "Quests")
--   NpcView.SetHidden({ npcId })                    (from "Npcs")
--   NpcView.SetDialogNpc(npcId?)                    the NPC in conversation (turns to the player, no prompt)
--   NpcView.Position(npcId) -> Vector3?             feet position
--   NpcView.Nearest(range?) -> npcId?, distance

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local NpcAvatars = require(script.Parent:WaitForChild("NpcAvatars")) -- wave 4: generated R15 bodies
local NpcBody = require(script.Parent:WaitForChild("NpcBody")) -- wave 5: Blender toon bodies (NpcKits), first choice
local heroBody: any = false -- Controllers/HeroBody, lazily (main story gods wear their champion body)
local function getHeroBody(): any
	if heroBody == false then
		local module = script.Parent.Parent:FindFirstChild("HeroBody")
		local ok, result = pcall(require, module)
		heroBody = if module and ok and type(result) == "table" then result else nil
	end
	return heroBody
end

local NpcView = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local NPC_TAG = "OnlineNpc"
local DRAW_RANGE = 260
local TURN_RANGE = 18
local AMBIENT_RANGE = 30
local INK = Color3.fromRGB(20, 14, 10)
local GOLD = OnlineUi.Gold

local Npcs: any = nil
do
	local ok, result = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Npcs"))
	end)
	if ok then
		Npcs = result
	else
		warn(`[NpcView] Shared/Online/Npcs failed to load: {result}`)
	end
end

-- Group: "R" / "L" (an arm and what its hand holds, turning about the shoulder) or "Head" (about the neck).
type PartSpec = { Part: BasePart, Offset: CFrame, Float: number?, Group: string? }
type View = {
	Id: string,
	Def: any,
	Anchor: BasePart,
	Model: Model,
	Parts: { PartSpec },
	Height: number,
	Radius: number,
	Feet: Vector3,
	BaseYaw: number,
	Yaw: number,
	Phase: number,
	Turns: boolean,
	Plate: BillboardGui,
	Mark: BillboardGui,
	MarkText: TextLabel,
	Bubble: BillboardGui,
	BubbleText: TextLabel,
	BubbleUntil: number,
	NextAmbient: number,
	Hidden: boolean,
	Indicator: string?,
	Scale: number,
	GestureAt: number,
	GestureKind: string,
	HeldR: boolean,
	HeldL: boolean,
	Champion: string?, -- main story gods: drawn as that champion's toon body (HeroBody) instead of Parts
	Follow: boolean, -- main story escorts: the feet follow the moving anchor (StoryService)
	NoTalk: boolean, -- not talkable (no prompt, no click)
}

local views: { [string]: View } = {}
local indicators: { [string]: string } = {}
local hiddenSet: { [string]: boolean } = {}
local dialogNpc: string? = nil
local hovered: View? = nil
local highlight: Highlight? = nil
local figuresFolder: Folder? = nil
local promptGui: ScreenGui? = nil
local promptButton: TextButton? = nil
local promptLabel: TextLabel? = nil
local promptTarget: string? = nil
local started = false
local rng = Random.new()

-- Limb groups (wave 3 stream A): which figure parts move with an arm or the head.
local ARM_PARTS = { Arm = true, Hand = true }
local HELD_PARTS = {
	Staff = true, StaffRing = true, StaffSun = true, Scale = true, Shaft = true, Tip = true, Shield = true, Boss = true,
	Chain = true, Lantern = true, Flame = true, Keys = true, Blade = true, Guard = true, Scroll = true, Reed = true,
	Censer = true, Ember = true,
}
local HEAD_PARTS = {
	Head = true, Eye = true, Veil = true, VeilTop = true, Circlet = true, SunDisc = true, SunRing = true, Turban = true,
	TurbanWrap = true, Jewel = true, HoodTop = true, HoodBack = true, HoodSide = true, Helm = true, Crest = true,
	Cheek = true, NemesTop = true, NemesBand = true, NemesBack = true, Lappet = true, Stripe = true, Wrap = true,
	WrapTail = true, Ash = true, Cap = true, Brim = true,
}
local SHOULDER_X, SHOULDER_Y, NECK_Y = 1.2, 5.0, 5.45 -- figure units (x Look.Scale)
local GESTURE_TIME = 1.5

----------------------------------------------------------------------------------------------------
-- Icons (IconKit is builder B's, in parallel: lazy, with the glyph as fallback)
----------------------------------------------------------------------------------------------------

local iconKit: any = nil
local function getIconKit(): any
	if iconKit == nil then
		local module = script.Parent:FindFirstChild("IconKit")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		iconKit = if ok and type(result) == "table" then result else false
	end
	return iconKit or nil
end

-- Puts an icon into `image` (an ImageLabel): IconKit.Set when it exists, else a glyph label inside it.
function NpcView.SetIcon(image: ImageLabel, kind: string, id: string, glyph: string, color: Color3?)
	local kit = getIconKit()
	if kit and type(kit.Set) == "function" then
		local ok = pcall(kit.Set, image, kind, id, glyph)
		if ok then
			return
		end
	end
	local label = image:FindFirstChild("Glyph") :: TextLabel?
	if not label then
		label = UiKit.Label({
			Name = "Glyph",
			Size = UDim2.fromScale(1, 1),
			Font = Enum.Font.GothamBlack,
			TextScaled = true,
			ZIndex = image.ZIndex + 1,
			Parent = image,
		})
		UiKit.Create("UITextSizeConstraint", { MaxTextSize = 40, Parent = label })
	end
	(label :: TextLabel).Text = glyph
	;(label :: TextLabel).TextColor3 = color or GOLD
end

----------------------------------------------------------------------------------------------------
-- Figures
----------------------------------------------------------------------------------------------------

local function folder(): Folder
	if not figuresFolder or figuresFolder.Parent ~= workspace then
		local f = Instance.new("Folder")
		f.Name = "OnlineNpcFigures"
		f.Parent = workspace
		figuresFolder = f
	end
	return figuresFolder :: Folder
end

local function darker(c: Color3, k: number): Color3
	return Color3.new(c.R * k, c.G * k, c.B * k)
end

-- Builds the figure's parts (feet at the origin, facing -Z) into `model`; returns specs, height, body radius.
local function buildFigure(model: Model, look: any): ({ PartSpec }, number, number)
	local specs: { PartSpec } = {}
	local s = tonumber(look.Scale) or 1
	local skin: Color3 = look.Skin or Color3.fromRGB(186, 132, 88)
	local robe: Color3 = look.Robe or Color3.fromRGB(200, 190, 170)
	local trim: Color3 = look.Trim or Color3.fromRGB(120, 86, 44)
	local accent: Color3 = look.Accent or GOLD
	local glow = look.Glow == true

	local function add(name: string, shape: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?, float: number?): BasePart
		local part = Instance.new("Part")
		part.Name = name
		part.Shape = if shape == "Ball" then Enum.PartType.Ball elseif shape == "Cylinder" then Enum.PartType.Cylinder else Enum.PartType.Block
		part.Size = size * s
		part.Color = color
		part.Material = material or Enum.Material.SmoothPlastic
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = material ~= Enum.Material.Neon
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model
		local scaled = CFrame.new(offset.Position * s) * offset.Rotation
		local group = nil
		if ARM_PARTS[name] or HELD_PARTS[name] then
			group = if offset.Position.X >= 0 then "R" else "L"
		elseif HEAD_PARTS[name] then
			group = "Head"
		end
		table.insert(specs, { Part = part, Offset = scaled, Float = float, Group = group })
		return part
	end
	local UP = CFrame.Angles(0, 0, math.rad(90)) -- a cylinder's axis (X) turned upright
	local FRONT = CFrame.Angles(0, math.rad(90), 0) -- a cylinder's axis turned to face front (a disc)
	local function at(x: number, y: number, z: number, rot: CFrame?): CFrame
		return CFrame.new(x, y, z) * (rot or CFrame.identity)
	end
	local fabric = Enum.Material.Fabric
	local metal = Enum.Material.Metal
	local wood = Enum.Material.Wood
	local neon = Enum.Material.Neon

	if look.Kind == "Board" then
		local plank = look.Robe or Color3.fromRGB(120, 86, 52)
		local frame = look.Trim or darker(plank, 0.75)
		local paper = look.Accent or Color3.fromRGB(236, 224, 200)
		for _, x in { -2.5, 2.5 } do
			add("Post", "Block", Vector3.new(0.45, 6.4, 0.45), at(x, 3.2, 0), frame, wood)
		end
		add("Board", "Block", Vector3.new(5.4, 3.4, 0.3), at(0, 4, 0), plank, wood)
		add("FrameTop", "Block", Vector3.new(5.8, 0.3, 0.45), at(0, 5.75, 0), frame, wood)
		add("FrameBottom", "Block", Vector3.new(5.8, 0.3, 0.45), at(0, 2.25, 0), frame, wood)
		add("Roof", "Block", Vector3.new(6.4, 0.25, 1.5), at(0, 6.55, 0.15, CFrame.Angles(math.rad(-18), 0, 0)), Color3.fromRGB(150, 52, 40), fabric)
		local notes = { { -1.7, 4.4, -8 }, { -0.4, 4.6, 5 }, { 0.95, 4.3, -3 }, { 2.0, 4.6, 9 }, { -1.0, 3.1, 4 }, { 1.4, 3.1, -6 } }
		for i, n in notes do
			add("Notice" .. i, "Block", Vector3.new(0.95, 1.1, 0.06), at(n[1], n[2], -0.2, CFrame.Angles(0, 0, math.rad(n[3]))), paper, fabric)
			add("Pin" .. i, "Ball", Vector3.new(0.18, 0.18, 0.18), at(n[1], n[2] + 0.45, -0.26), Color3.fromRGB(170, 40, 34))
		end
		add("Lamp", "Ball", Vector3.new(0.45, 0.45, 0.45), at(0, 6.25, -0.45), Color3.fromRGB(255, 170, 70), neon, 0.05)
		return specs, 6.8, 3.2
	end

	-- body
	add("Hem", "Block", Vector3.new(2.9, 0.7, 2.1), at(0, 0.35, 0), trim, fabric)
	add("Skirt", "Block", Vector3.new(2.5, 2.6, 1.8), at(0, 1.95, 0), robe, fabric)
	add("Belt", "Block", Vector3.new(2.36, 0.45, 1.5), at(0, 3.3, 0), trim, fabric)
	add("Torso", "Block", Vector3.new(2.2, 1.9, 1.3), at(0, 4.35, 0), robe, fabric)
	add("Collar", "Cylinder", Vector3.new(0.25, 2.5, 2.5), at(0, 5.22, 0, UP), accent, if glow then neon else metal)
	add("Neck", "Block", Vector3.new(0.6, 0.45, 0.6), at(0, 5.45, 0), skin)
	add("Head", "Ball", Vector3.new(1.45, 1.45, 1.45), at(0, 6.15, 0), skin)
	local eye = if glow then accent else INK
	for _, x in { -0.28, 0.28 } do
		add("Eye", "Block", Vector3.new(0.18, if glow then 0.12 else 0.26, 0.06), at(x, 6.2, -0.7), eye, if glow then neon else nil)
	end
	for _, side in { -1, 1 } do
		add("Shoulder", "Ball", Vector3.new(0.95, 0.95, 0.95), at(1.2 * side, 5.0, 0), robe, fabric)
		add("Arm", "Block", Vector3.new(0.6, 1.9, 0.6), at(1.32 * side, 4.05, 0, CFrame.Angles(0, 0, math.rad(6 * side))), robe, fabric)
		add("Hand", "Ball", Vector3.new(0.62, 0.62, 0.62), at(1.44 * side, 3.0, -0.05), skin)
	end
	local height = 7.0

	-- headwear
	local head = look.Head
	if head == "Veil" then
		add("Veil", "Block", Vector3.new(1.6, 2.2, 0.25), at(0, 5.6, 0.62), robe, fabric)
		add("VeilTop", "Block", Vector3.new(1.55, 0.35, 1.3), at(0, 6.82, 0.05), robe, fabric)
		add("Circlet", "Cylinder", Vector3.new(0.18, 1.6, 1.6), at(0, 6.55, 0, UP), accent, neon)
		add("SunDisc", "Ball", Vector3.new(0.85, 0.85, 0.85), at(0, 8.2, 0), accent, neon, 0.3)
		add("SunRing", "Cylinder", Vector3.new(0.1, 1.7, 1.7), at(0, 8.2, 0, FRONT), trim, neon, 0.3)
		height = 8.9
	elseif head == "Turban" then
		add("Turban", "Cylinder", Vector3.new(0.95, 1.8, 1.8), at(0, 6.75, 0.05, UP), robe, fabric)
		add("TurbanWrap", "Cylinder", Vector3.new(0.3, 1.95, 1.95), at(0, 6.45, 0.05, UP), trim, fabric)
		add("Jewel", "Ball", Vector3.new(0.45, 0.45, 0.45), at(0, 6.75, -0.88), accent, neon)
		height = 7.4
	elseif head == "Hood" then
		add("HoodTop", "Block", Vector3.new(1.8, 1.0, 1.7), at(0, 6.85, 0.1), darker(robe, 0.8), fabric)
		add("HoodBack", "Block", Vector3.new(1.8, 1.6, 0.5), at(0, 6.15, 0.72), darker(robe, 0.8), fabric)
		for _, side in { -1, 1 } do
			add("HoodSide", "Block", Vector3.new(0.26, 1.4, 1.45), at(0.86 * side, 6.2, 0.1), darker(robe, 0.8), fabric)
		end
	elseif head == "Helm" then
		add("Helm", "Cylinder", Vector3.new(0.95, 1.62, 1.62), at(0, 6.55, 0, UP), trim, metal)
		add("Crest", "Block", Vector3.new(0.3, 0.9, 1.7), at(0, 7.35, 0.1), accent, fabric)
		for _, side in { -1, 1 } do
			add("Cheek", "Block", Vector3.new(0.2, 0.8, 0.9), at(0.78 * side, 5.95, -0.25), trim, metal)
		end
		height = 7.8
	elseif head == "Nemes" then
		add("NemesTop", "Block", Vector3.new(1.75, 0.8, 1.6), at(0, 6.78, 0.05), robe, fabric)
		add("NemesBand", "Block", Vector3.new(1.62, 0.24, 1.56), at(0, 6.42, 0), accent, metal)
		add("NemesBack", "Block", Vector3.new(1.5, 1.6, 0.35), at(0, 5.9, 0.76), trim, fabric)
		for _, side in { -1, 1 } do
			add("Lappet", "Block", Vector3.new(0.45, 1.6, 0.55), at(0.82 * side, 5.6, -0.2), trim, fabric)
			add("Stripe", "Block", Vector3.new(0.47, 0.18, 0.57), at(0.82 * side, 5.7, -0.2), robe, fabric)
		end
		height = 7.3
	elseif head == "Wrap" then
		add("Wrap", "Ball", Vector3.new(1.55, 1.55, 1.55), at(0, 6.4, 0.16), robe, fabric)
		add("WrapTail", "Block", Vector3.new(0.4, 1.3, 0.25), at(0.35, 5.6, 0.82, CFrame.Angles(0, 0, math.rad(-12))), robe, fabric)
	elseif head == "Bald" then
		-- ash smudged on the forehead (a clue, if you look)
		add("Ash", "Block", Vector3.new(0.55, 0.14, 0.06), at(0, 6.58, -0.69), Color3.fromRGB(48, 44, 42))
	elseif head == "Cap" then
		add("Cap", "Cylinder", Vector3.new(0.45, 1.5, 1.5), at(0, 6.85, 0, UP), trim, fabric)
		add("Brim", "Block", Vector3.new(1.0, 0.12, 0.7), at(0, 6.68, -0.8), trim, fabric)
	end

	-- held props
	local prop = look.Prop
	if prop == "SunStaff" then
		add("Staff", "Cylinder", Vector3.new(7.2, 0.28, 0.28), at(1.62, 3.6, -0.2, UP), Color3.fromRGB(120, 86, 52), wood)
		add("StaffRing", "Cylinder", Vector3.new(0.15, 1.3, 1.3), at(1.62, 7.45, -0.2, FRONT), trim, metal)
		add("StaffSun", "Ball", Vector3.new(0.55, 0.55, 0.55), at(1.62, 7.45, -0.2), accent, neon, 0.08)
	elseif prop == "Pack" then
		add("Pack", "Block", Vector3.new(2.0, 2.4, 1.1), at(0, 4.2, 1.15), Color3.fromRGB(112, 76, 44), fabric)
		add("Bedroll", "Cylinder", Vector3.new(2.3, 0.9, 0.9), at(0, 5.6, 1.15), trim, fabric)
		add("Pouch", "Ball", Vector3.new(0.75, 0.75, 0.75), at(-1.05, 3.1, -0.55), accent, metal)
		add("Scale", "Cylinder", Vector3.new(0.1, 0.9, 0.9), at(1.45, 2.4, -0.3, UP), accent, metal)
	elseif prop == "Lantern" then
		add("Chain", "Block", Vector3.new(0.1, 0.8, 0.1), at(-1.44, 2.45, -0.15), INK, metal)
		add("Lantern", "Block", Vector3.new(0.62, 0.8, 0.62), at(-1.44, 1.75, -0.15), trim, metal)
		local flame = add("Flame", "Ball", Vector3.new(0.42, 0.42, 0.42), at(-1.44, 1.75, -0.15), accent, neon)
		local light = Instance.new("PointLight")
		light.Color = accent
		light.Range = 10
		light.Brightness = 1.2
		light.Parent = flame
		add("Keys", "Cylinder", Vector3.new(0.1, 0.75, 0.75), at(1.0, 3.25, -0.7, FRONT), Color3.fromRGB(214, 162, 52), metal)
	elseif prop == "Spear" then
		add("Shaft", "Cylinder", Vector3.new(8.6, 0.26, 0.26), at(1.62, 4.1, -0.25, UP), Color3.fromRGB(110, 78, 46), wood)
		add("Tip", "Block", Vector3.new(0.36, 1.1, 0.12), at(1.62, 8.85, -0.25), Color3.fromRGB(200, 170, 110), metal)
		add("Shield", "Cylinder", Vector3.new(0.3, 2.5, 2.5), at(-1.78, 3.9, -0.15), trim, metal)
		add("Boss", "Ball", Vector3.new(0.65, 0.65, 0.65), at(-1.98, 3.9, -0.15), accent, metal)
		height = math.max(height, 8.2)
	elseif prop == "Jar" then
		add("Jar", "Ball", Vector3.new(1.25, 1.25, 1.25), at(1.2, 6.0, 0.3), Color3.fromRGB(176, 104, 62), Enum.Material.Slate)
		add("JarNeck", "Cylinder", Vector3.new(0.6, 0.7, 0.7), at(1.2, 6.75, 0.3, UP), Color3.fromRGB(160, 92, 54), Enum.Material.Slate)
		add("Water", "Cylinder", Vector3.new(0.08, 0.55, 0.55), at(1.2, 7.07, 0.3, UP), accent, neon)
	elseif prop == "WoodSword" then
		add("Blade", "Block", Vector3.new(0.18, 1.8, 0.4), at(1.5, 3.7, -0.55, CFrame.Angles(math.rad(-20), 0, 0)), Color3.fromRGB(170, 128, 80), wood)
		add("Guard", "Block", Vector3.new(0.8, 0.15, 0.25), at(1.48, 2.95, -0.3), Color3.fromRGB(110, 78, 46), wood)
	elseif prop == "Scroll" then
		add("Scroll", "Cylinder", Vector3.new(1.4, 0.42, 0.42), at(-1.3, 3.15, -0.48), Color3.fromRGB(236, 224, 190), fabric)
		add("Reed", "Block", Vector3.new(0.08, 0.9, 0.08), at(1.44, 3.4, -0.3, CFrame.Angles(0, 0, math.rad(-25))), Color3.fromRGB(110, 78, 46), wood)
		add("Satchel", "Block", Vector3.new(0.7, 0.85, 0.4), at(1.2, 2.7, 0.62), trim, fabric)
	elseif prop == "Censer" then
		add("Chain", "Block", Vector3.new(0.08, 1.2, 0.08), at(1.44, 2.25, -0.2), INK, metal)
		add("Censer", "Ball", Vector3.new(0.62, 0.62, 0.62), at(1.44, 1.45, -0.2), Color3.fromRGB(122, 86, 44), metal)
		local ember = add("Ember", "Ball", Vector3.new(0.32, 0.32, 0.32), at(1.44, 1.72, -0.2), accent, neon)
		local attachment = Instance.new("Attachment")
		attachment.Parent = ember
		local smoke = Instance.new("ParticleEmitter")
		smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
		smoke.Color = ColorSequence.new(Color3.fromRGB(120, 112, 104))
		smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 1) })
		smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3 * s), NumberSequenceKeypoint.new(1, 1.4 * s) })
		smoke.Lifetime = NumberRange.new(1.5, 2.5)
		smoke.Rate = 6
		smoke.Speed = NumberRange.new(0.6, 1.2)
		smoke.SpreadAngle = Vector2.new(12, 12)
		smoke.Acceleration = Vector3.new(0.3, 0.6, 0)
		smoke.LightInfluence = 0.6
		smoke.Parent = attachment
	end
	return specs, height * s, 1.6 * s
end

----------------------------------------------------------------------------------------------------
-- Billboards
----------------------------------------------------------------------------------------------------

local function buildPlate(v: View)
	local def = v.Def
	local plate = UiKit.Create("BillboardGui", {
		Name = "NpcPlate",
		Size = UDim2.fromOffset(240, 52),
		StudsOffsetWorldSpace = Vector3.new(0, v.Height + 0.9, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 95,
		ResetOnSpawn = false,
		Adornee = v.Anchor,
		Parent = v.Model,
	})
	local row = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundTransparency = 1,
		Parent = plate,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 5),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local portrait = def.Portrait or {}
	local iconHolder = UiKit.Create("Frame", {
		LayoutOrder = 1,
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = Color3.fromRGB(20, 16, 30),
		BackgroundTransparency = 0.2,
		Parent = row,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(portrait.Color or GOLD, 1.5) })
	local icon = UiKit.Create("ImageLabel", {
		Size = UDim2.fromScale(0.8, 0.8),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
		Parent = iconHolder,
	})
	NpcView.SetIcon(icon, "Marker", def.Role or "Npc", Npcs.RoleGlyph(def.Role), portrait.Color)
	local name = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.fromOffset(0, 24),
		AutomaticSize = Enum.AutomaticSize.X,
		Text = def.Name,
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = GOLD,
		Parent = row,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 1.6, Transparency = 0.15, Parent = name })
	local title = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 27),
		Size = UDim2.new(1, 0, 0, 16),
		Text = "‹ " .. tostring(def.Title or "") .. " ›",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(236, 226, 206),
		Parent = plate,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 1.2, Transparency = 0.3, Parent = title })
	v.Plate = plate

	local mark = UiKit.Create("BillboardGui", {
		Name = "NpcMark",
		Size = UDim2.fromOffset(44, 56),
		StudsOffsetWorldSpace = Vector3.new(0, v.Height + 3.4, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 260,
		Enabled = false,
		Adornee = v.Anchor,
		Parent = v.Model,
	})
	local markText = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "!",
		Font = Enum.Font.GothamBlack,
		TextSize = 46,
		TextColor3 = GOLD,
		Parent = mark,
	})
	UiKit.Create("UIStroke", { Color = Color3.fromRGB(60, 34, 8), Thickness = 2.5, Parent = markText })
	v.Mark = mark
	v.MarkText = markText

	local bubble = UiKit.Create("BillboardGui", {
		Name = "NpcBubble",
		Size = UDim2.fromOffset(260, 70),
		StudsOffsetWorldSpace = Vector3.new(0, v.Height + 3.2, 0),
		AlwaysOnTop = false,
		LightInfluence = 0,
		MaxDistance = 60,
		Enabled = false,
		Adornee = v.Anchor,
		Parent = v.Model,
	})
	local card = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromOffset(0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		BackgroundColor3 = Color3.fromRGB(250, 244, 230),
		BackgroundTransparency = 0.05,
		Parent = bubble,
	}, { UiKit.Corner(10), UiKit.Padding(8), UiKit.Create("UISizeConstraint", { MaxSize = Vector2.new(250, 70) }) })
	local bubbleText = UiKit.Label({
		Size = UDim2.fromOffset(0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(40, 30, 24),
		Text = "",
		Parent = card,
	})
	UiKit.Create("UISizeConstraint", { MaxSize = Vector2.new(234, 60), Parent = bubbleText })
	v.Bubble = bubble
	v.BubbleText = bubbleText
end

----------------------------------------------------------------------------------------------------
-- Tracking anchors
----------------------------------------------------------------------------------------------------

local function removeView(id: string)
	local v = views[id]
	if v then
		views[id] = nil
		if v.Champion and getHeroBody() then
			pcall(getHeroBody().Release, v.Model)
		end
		v.Model:Destroy()
		if hovered == v then
			hovered = nil
		end
	end
end

local function applyMark(v: View)
	local kind = indicators[v.Id]
	v.Indicator = kind
	if not kind or v.Hidden then
		v.Mark.Enabled = false
		return
	end
	v.Mark.Enabled = true
	if kind == "Available" then
		v.MarkText.Text = "!"
		v.MarkText.TextColor3 = GOLD
	elseif kind == "TurnIn" or kind == "Talk" then
		v.MarkText.Text = "?"
		v.MarkText.TextColor3 = GOLD
	else
		v.MarkText.Text = "?"
		v.MarkText.TextColor3 = Color3.fromRGB(170, 166, 176)
	end
end

local function applyHidden(v: View)
	-- an NPC leaving mid-conversation (Sennu fleeing) stays until the conversation ends
	local hidden = hiddenSet[v.Id] == true and dialogNpc ~= v.Id
	v.Hidden = hidden
	v.Model.Parent = if hidden then nil else folder()
	applyMark(v)
end

-- the stand-in figure table (wave 4: def.Figure; Look became the avatar generator's text)
local function figureOf(def: any): any
	if type(def) ~= "table" then
		return {}
	end
	if type(def.Figure) == "table" then
		return def.Figure
	end
	return if type(def.Look) == "table" then def.Look else {}
end

local function addAnchor(anchor: Instance)
	if not anchor:IsA("BasePart") or not Npcs then
		return
	end
	local id = anchor:GetAttribute("NpcId")
	-- main story escorts carry a per-hero id ("Amunet_<userId>") and their def id in NpcDef
	local defId = anchor:GetAttribute("NpcDef")
	defId = if type(defId) == "string" and defId ~= "" then defId else id
	local def = Npcs.Get(defId)
	if not def or type(id) ~= "string" then
		return
	end
	removeView(id)
	local model = Instance.new("Model")
	model.Name = "Npc_" .. id
	local ok, specs, height, radius
	local champion: string? = nil
	local wantChamp = figureOf(def).Champion
	local hb = if type(wantChamp) == "string" then getHeroBody() else nil
	if hb and type(hb.Available) == "function" and hb.Available(wantChamp) then
		-- a god of the main story: the champion's own toon body, drawn every frame by step (HeroBody.Draw)
		ok, specs, height, radius = true, {}, 6.2, 1.6
		champion = wantChamp
	end
	-- wave 5: the Blender toon body (NpcKits + VfxMeshes.Npcs), then the wave-4 avatar, then the part figure.
	-- Figure.Body borrows another NPC's toon body (always one from another zone, so no twins in a town), tinted by
	-- Figure.BodyTint: the service NPCs (forge, agora, fishmonger...) have no kit of their own (polish step 6).
	local figure = figureOf(def)
	local kitId = if type(figure.Body) == "string" then figure.Body else defId
	if not ok and NpcBody.Has(kitId) then
		ok, specs, height, radius = pcall(NpcBody.Build, model, kitId, tonumber(figure.Scale), if typeof(figure.BodyTint) == "Color3" then figure.BodyTint else nil)
		if ok then
			model:SetAttribute("BodyKit", kitId) -- Townsfolk skips bodies a nearby NPC wears
		end
		if not ok then
			warn(`[NpcView] toon body for {id} failed, falling back: {specs}`)
			model:ClearAllChildren()
		else
			-- pose it once now: a body outside DRAW_RANGE isn't animated, and unposed it stands in its bind T-pose
			pcall(NpcBody.Animate, model, 0, false, 0, true)
		end
	end
	if not ok and NpcAvatars.Has(defId) then
		ok, specs, height, radius = pcall(NpcAvatars.Build, model, defId, tonumber(figureOf(def).Scale))
		if not ok then
			warn(`[NpcView] avatar for {id} failed, using the figure: {specs}`)
			model:ClearAllChildren()
		end
	end
	if not ok then
		ok, specs, height, radius = pcall(buildFigure, model, figureOf(def))
	end
	if not ok then
		warn(`[NpcView] building {id} failed: {specs}`)
		model:Destroy()
		return
	end
	local yaw = math.rad(tonumber(anchor:GetAttribute("Yaw")) or def.Yaw or 0)
	local feet = anchor.Position - Vector3.new(0, anchor.Size.Y / 2, 0)
	local v: View = {
		Id = id,
		Def = def,
		Anchor = anchor,
		Model = model,
		Parts = specs,
		Height = height,
		Radius = radius,
		Feet = feet,
		BaseYaw = yaw,
		Yaw = yaw,
		Phase = rng:NextNumber(0, math.pi * 2),
		Turns = figureOf(def).Kind ~= "Board",
		BubbleUntil = 0,
		NextAmbient = os.clock() + rng:NextNumber(4, 12),
		Hidden = false,
		Scale = tonumber(figureOf(def).Scale) or 1,
		GestureAt = -math.huge,
		GestureKind = "Wave",
		HeldR = false,
		HeldL = false,
		Champion = champion,
		Follow = anchor:GetAttribute("Follow") == true,
		NoTalk = anchor:GetAttribute("NoTalk") == true,
	} :: any
	for _, spec in specs do
		if HELD_PARTS[spec.Part.Name] then
			if spec.Group == "R" then
				v.HeldR = true
			elseif spec.Group == "L" then
				v.HeldL = true
			end
		end
	end
	buildPlate(v)
	views[id] = v
	model.Parent = folder()
	-- place once now (the loop only moves figures near the camera)
	local cf = CFrame.new(feet) * CFrame.Angles(0, yaw + math.pi, 0)
	for _, spec in specs do
		spec.Part.CFrame = cf * spec.Offset
	end
	applyHidden(v)
	anchor.AncestryChanged:Connect(function()
		if not anchor:IsDescendantOf(workspace) then
			local current = views[id]
			if current and current.Anchor == anchor then
				removeView(id)
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

function NpcView.SetIndicators(map: any)
	table.clear(indicators)
	if type(map) == "table" then
		for id, kind in map do
			if type(id) == "string" and type(kind) == "string" then
				indicators[id] = kind
			end
		end
	end
	for _, v in views do
		applyMark(v)
	end
end

function NpcView.SetHidden(list: any)
	table.clear(hiddenSet)
	if type(list) == "table" then
		for _, id in list do
			if type(id) == "string" then
				hiddenSet[id] = true
			end
		end
	end
	for _, v in views do
		applyHidden(v)
	end
end

function NpcView.SetDialogNpc(id: string?)
	local previous = dialogNpc
	dialogNpc = id
	local v = id and views[id]
	if v and id ~= previous then
		-- greet: traders open their arms, everyone else waves
		local role = v.Def and v.Def.Role
		v.GestureAt = os.clock()
		if NpcBody.Is(v.Model) then
			NpcBody.Greet(v.Model)
		elseif NpcAvatars.IsAvatar(v.Model) then
			NpcAvatars.Gesture(v.Model, if role == "Merchant" or role == "Stash" then "Open" else "Wave")
		end
		-- a full hand waves the other one, or lifts what it holds when both are full
		v.GestureKind = if role == "Merchant" or role == "Stash" then "Open"
			elseif not v.HeldR then "Wave"
			elseif not v.HeldL then "WaveL"
			else "Lift"
	end
	if previous and previous ~= id and views[previous] then
		applyHidden(views[previous])
	end
end

function NpcView.Position(id: string): Vector3?
	local v = views[id]
	return v and v.Feet
end

-- A gesture ("Wave" | "Open" | "WaveL" | "Lift") for cutscenes (Controllers/Online/Cutscene).
function NpcView.Gesture(id: string, kind: string?)
	local v = views[id]
	if not v then
		return
	end
	v.GestureAt = os.clock()
	v.GestureKind = kind or "Wave"
	if NpcBody.Is(v.Model) then
		NpcBody.Greet(v.Model)
	elseif NpcAvatars.IsAvatar(v.Model) then
		NpcAvatars.Gesture(v.Model, if kind == "Open" then "Open" else "Wave")
	end
end

-- A speech bubble over an NPC for `seconds` (main story barks).
function NpcView.Say(id: string, text: string, seconds: number?)
	local v = views[id]
	if not v then
		return
	end
	v.BubbleText.Text = text
	v.Bubble.Enabled = true
	v.BubbleUntil = os.clock() + (seconds or 5)
	v.NextAmbient = math.max(v.NextAmbient, os.clock() + 8)
end

local function myRoot(): BasePart?
	local character = player.Character
	local root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
	return if root and root:IsA("BasePart") then root else nil
end

function NpcView.Nearest(range: number?): (string?, number)
	local root = myRoot()
	if not root then
		return nil, math.huge
	end
	local best, bestD = nil, range or (Npcs and Npcs.InteractRange) or 10
	for id, v in views do
		if not v.Hidden and not v.NoTalk then
			local d = root.Position - v.Feet
			local dist = Vector3.new(d.X, 0, d.Z).Magnitude - (v.Radius - 1.2)
			if dist <= bestD and math.abs(d.Y) < 20 then
				best, bestD = id, dist
			end
		end
	end
	return best, bestD
end

local function talk(id: string)
	OnlineClient.Send("Talk", id)
	OnlineUi.Sound("ui_click")
end

-- The NPC whose body capsule the ray from a screen point passes through (nearest to the camera).
local function npcUnder(screen: Vector2): View?
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local best: View? = nil
	local bestT = math.huge
	for _, v in views do
		if v.Hidden or v.NoTalk then
			continue
		end
		-- closest approach between the ray and the figure's vertical axis
		local axisBottom = v.Feet
		local w0 = ray.Origin - axisBottom
		local a = ray.Direction:Dot(ray.Direction)
		local b = ray.Direction.Y
		local d = ray.Direction:Dot(w0)
		local e = w0.Y
		local denom = a - b * b
		if math.abs(denom) < 1e-6 then
			continue
		end
		local t = (b * e - d) / denom
		local u = (a * e - b * d) / denom
		if t <= 0 then
			continue
		end
		u = math.clamp(u, 0, v.Height)
		local onRay = ray.Origin + ray.Direction * t
		local onAxis = axisBottom + Vector3.new(0, u, 0)
		if (onRay - onAxis).Magnitude <= v.Radius + 0.4 and t < bestT then
			best, bestT = v, t
		end
	end
	return best
end

----------------------------------------------------------------------------------------------------
-- Prompt (F / tap)
----------------------------------------------------------------------------------------------------

local function buildPrompt()
	promptGui = OnlineUi.Gui("OnlineNpcPrompt", 31)
	local button = UiKit.Create("TextButton", {
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -196),
		Size = UDim2.fromOffset(0, 40),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.15,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = promptGui,
	}, {
		UiKit.Corner(10),
		UiKit.Stroke(OnlineUi.GoldDeep, 1.5),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 14) }),
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	UiKit.AutoScale(button, 820)
	local key = UiKit.Create("Frame", {
		LayoutOrder = 1,
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = GOLD,
		Parent = button,
	}, { UiKit.Corner(6) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "›" else Keybinds.ActionLabel(player, "Interact"),
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = OnlineUi.Ink,
		Parent = key,
	})
	promptLabel = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.fromOffset(0, 28),
		AutomaticSize = Enum.AutomaticSize.X,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Theme.Text,
		RichText = true,
		Text = "",
		Parent = button,
	})
	button.Activated:Connect(function()
		if promptTarget then
			talk(promptTarget)
		end
	end)
	promptButton = button
end

local function verbFor(def: any): string
	local role = def.Role
	if role == "Merchant" then
		return "Trade with"
	elseif role == "Stash" then
		return "Visit"
	elseif role == "Bounty" then
		return "Read the"
	end
	return "Talk to"
end

local function updatePrompt()
	if not promptButton or not promptLabel then
		return
	end
	local target = nil
	if OnlineClient.InWorld() and not dialogNpc then
		target = NpcView.Nearest()
	end
	if target ~= promptTarget then
		promptTarget = target
		if target then
			local def = views[target].Def
			promptLabel.Text = `{verbFor(def)} <font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(def.Name)}</font>`
			promptButton.Visible = true
		else
			promptButton.Visible = false
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Loop
----------------------------------------------------------------------------------------------------

local function angleTo(from: number, to: number): number
	return (to - from + math.pi) % (math.pi * 2) - math.pi
end

local NEAR_BODY_RANGE = 70 -- toon bodies beyond this pose every few frames

local function step(dt: number)
	local camera = workspace.CurrentCamera
	local focus = if camera then camera.Focus.Position else Vector3.zero
	local root = myRoot()
	local now = os.clock()
	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}
	for _, v in views do
		if v.Hidden then
			continue
		end
		local walking = false
		if v.Follow and v.Anchor.Parent then
			local feet = v.Anchor.Position - Vector3.new(0, v.Anchor.Size.Y / 2, 0)
			walking = (feet - v.Feet).Magnitude > 0.02
			v.Feet = feet
			v.BaseYaw = math.rad(tonumber(v.Anchor:GetAttribute("Yaw")) or 0)
		end
		local toCamera = v.Feet - focus
		if Vector3.new(toCamera.X, 0, toCamera.Z).Magnitude > DRAW_RANGE then
			continue
		end
		-- turn toward the local player when near (and always toward them in conversation)
		local wantYaw = v.BaseYaw
		if root and v.Turns then
			local d = root.Position - v.Feet
			local flat = Vector3.new(d.X, 0, d.Z)
			if (flat.Magnitude < TURN_RANGE or dialogNpc == v.Id) and flat.Magnitude > 0.5 and not walking then
				wantYaw = math.atan2(flat.X, flat.Z)
			end
		end
		-- the body follows a little slower than the head, which leads toward the player
		v.Yaw += angleTo(v.Yaw, wantYaw) * math.clamp(dt * 2.6, 0, 1)
		local t = now + v.Phase
		local breathe = math.sin(t * 1.7) * 0.05
		local sway = math.sin(t * 0.8) * math.rad(1.5)
		local s = v.Scale
		-- limbs: idle sway, a greeting when a conversation opens, talking hands while it lasts
		local rSwing, rRaise = math.sin(t * 1.7) * 0.05, 0.04
		local lSwing, lRaise = -math.sin(t * 1.7 + 0.4) * 0.05, 0.04
		local headYaw = if v.Turns then math.clamp(angleTo(v.Yaw, wantYaw), -0.75, 0.75) else 0
		local headPitch = math.sin(t * 1.7 + 0.6) * 0.03
		local headRoll = math.sin(t * 0.5) * 0.06
		local hop = 0
		if walking then
			-- a walking stride: arms swing, a small step bob
			rSwing += math.sin(t * 9) * 0.45
			lSwing -= math.sin(t * 9) * 0.45
			hop = math.abs(math.sin(t * 9)) * 0.18 * s
		end
		local g = os.clock() - v.GestureAt
		if v.Turns and g < GESTURE_TIME then
			local e = math.min(1, math.sin(math.clamp(g / GESTURE_TIME, 0, 1) * math.pi) * 1.7)
			if v.GestureKind == "Open" then
				rRaise += 0.95 * e
				lRaise += 0.95 * e
				rSwing += 0.55 * e
				lSwing += 0.55 * e
			elseif v.GestureKind == "WaveL" then
				lRaise += (2.35 + math.sin(g * 14) * 0.3) * e
				lSwing += 0.2 * e
			elseif v.GestureKind == "Lift" then
				rSwing += 0.7 * e
				rRaise += 0.15 * e
				lSwing += 0.4 * e
			else
				rRaise += (2.35 + math.sin(g * 14) * 0.3) * e
				rSwing += 0.2 * e
			end
			headPitch += math.sin(math.clamp(g / 0.6, 0, 1) * math.pi) * 0.28
			hop = math.sin(math.clamp(g / 0.35, 0, 1) * math.pi) * 0.2 * s
		elseif v.Turns and dialogNpc == v.Id then
			local beat = math.sin(t * 2.6)
			rSwing += 0.3 + 0.18 * beat
			rRaise += 0.12
			lSwing += 0.1 - 0.08 * beat
			headPitch += math.sin(t * 7) * 0.04
		end
		if v.Champion then
			-- HeroBody yaw: 1.5 pi faces +Z (LookPicker), NpcView yaw 0 faces +Z
			local hb = getHeroBody()
			if hb then
				pcall(hb.Draw, v.Model, v.Champion, {
					Feet = v.Feet, Yaw = -math.pi / 2 - v.Yaw, Pose = nil, Alive = true, Downed = false,
					Opacity = 1, Tint = Color3.new(1, 1, 1), Preview = true,
				})
			end
		end
		if NpcBody.Is(v.Model) then
			-- toon bodies animate their own bones (idles, greet, talk, the head toward the player): no bob or sway
			breathe, sway, hop = 0, 0, 0
			NpcBody.Animate(v.Model, dt, dialogNpc == v.Id, headYaw, toCamera.Magnitude < NEAR_BODY_RANGE)
		end
		-- authored facing -Z; yaw 0 faces +Z
		local base = CFrame.new(v.Feet + Vector3.new(0, breathe + hop, 0)) * CFrame.Angles(0, v.Yaw + math.pi, 0) * CFrame.Angles(0, 0, sway)
		-- right arm +X, swing forward = +X rotation, raise outward = +Z (right) / -Z (left) rotation
		local shoulderR = Vector3.new(SHOULDER_X * s, SHOULDER_Y * s, 0)
		local shoulderL = Vector3.new(-SHOULDER_X * s, SHOULDER_Y * s, 0)
		local neck = Vector3.new(0, NECK_Y * s, 0)
		local groups = {
			R = CFrame.new(shoulderR) * CFrame.Angles(rSwing, 0, 0) * CFrame.Angles(0, 0, rRaise) * CFrame.new(-shoulderR),
			L = CFrame.new(shoulderL) * CFrame.Angles(lSwing, 0, 0) * CFrame.Angles(0, 0, -lRaise) * CFrame.new(-shoulderL),
			Head = CFrame.new(neck) * CFrame.Angles(0, headYaw, 0) * CFrame.Angles(-headPitch, 0, headRoll) * CFrame.new(-neck),
		}
		for _, spec in v.Parts do
			local group = spec.Group and groups[spec.Group]
			local cf = if group then base * group * spec.Offset else base * spec.Offset
			if spec.Float then
				cf = cf + Vector3.new(0, math.sin(t * 2.2) * spec.Float, 0)
				if spec.Part.Shape == Enum.PartType.Cylinder then
					cf = cf * CFrame.Angles(t * 0.8, 0, 0)
				end
			end
			table.insert(parts, spec.Part)
			table.insert(cframes, cf)
		end
		-- the quest mark bobs
		if v.Mark.Enabled then
			v.Mark.StudsOffsetWorldSpace = Vector3.new(0, v.Height + 3.4 + math.sin(now * 3 + v.Phase) * 0.25, 0)
		end
		-- ambient chatter while a player is near
		local ambient = v.Def.Ambient
		if v.Bubble.Enabled and now > v.BubbleUntil then
			v.Bubble.Enabled = false
		end
		if ambient and #ambient > 0 and root and now >= v.NextAmbient then
			v.NextAmbient = now + rng:NextNumber(14, 24)
			local d = root.Position - v.Feet
			if Vector3.new(d.X, 0, d.Z).Magnitude < AMBIENT_RANGE and dialogNpc ~= v.Id then
				v.BubbleText.Text = ambient[rng:NextInteger(1, #ambient)]
				v.Bubble.Enabled = true
				v.BubbleUntil = now + 5
			end
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local hoverClock = 0
local function updateHover(dt: number)
	hoverClock += dt
	if hoverClock < 0.1 then
		return
	end
	hoverClock = 0
	local target: View? = nil
	if OnlineClient.InWorld() and UserInputService.MouseEnabled then
		target = npcUnder(UserInputService:GetMouseLocation())
	end
	if target ~= hovered then
		hovered = target
		if target then
			if not highlight then
				local h = Instance.new("Highlight")
				h.FillTransparency = 1
				h.OutlineColor = GOLD
				h.OutlineTransparency = 0.1
				h.DepthMode = Enum.HighlightDepthMode.Occluded
				highlight = h
			end
			(highlight :: Highlight).Adornee = target.Model
			;(highlight :: Highlight).Parent = target.Model
		elseif highlight then
			highlight.Adornee = nil
			highlight.Parent = nil
		end
	end
end

function NpcView.Start()
	if started then
		return
	end
	started = true
	if not Npcs then
		return
	end
	buildPrompt()
	for _, anchor in CollectionService:GetTagged(NPC_TAG) do
		task.spawn(addAnchor, anchor)
	end
	CollectionService:GetInstanceAddedSignal(NPC_TAG):Connect(function(anchor)
		task.defer(addAnchor, anchor)
	end)
	CollectionService:GetInstanceRemovedSignal(NPC_TAG):Connect(function(anchor)
		local id = anchor:GetAttribute("NpcId")
		local v = id and views[id]
		if v and v.Anchor == anchor then
			removeView(id)
		end
	end)
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Npcs" and type(data) == "table" then
			NpcView.SetHidden(data.Hidden)
		end
	end)
	RunService.RenderStepped:Connect(function(dt)
		local ok, err = pcall(step, dt)
		if not ok then
			warn(`[NpcView] {err}`)
		end
		updateHover(dt)
		updatePrompt()
	end)
	local function onKeyBegan(input: any, gameProcessed: boolean)
		if not OnlineClient.InWorld() then
			return
		end
		if Keybinds.Pressed("Interact", input.KeyCode) then
			if dialogNpc or not OnlineUi.KeysAllowed(input, gameProcessed) then
				return
			end
			local id = NpcView.Nearest()
			if id then
				talk(id)
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 and not gameProcessed then
			local v = npcUnder(UserInputService:GetMouseLocation())
			if not v then
				return
			end
			local id = NpcView.Nearest((Npcs.InteractRange or 10) + 2)
			if id == v.Id then
				talk(v.Id)
			else
				-- a click from afar: say where to go rather than nothing
				local root = myRoot()
				if root then
					local d = root.Position - v.Feet
					if Vector3.new(d.X, 0, d.Z).Magnitude > (Npcs.InteractRange or 10) + 2 then
						v.BubbleText.Text = "Come closer, champion."
						v.Bubble.Enabled = true
						v.BubbleUntil = os.clock() + 2
					end
				end
			end
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)
end

return NpcView
