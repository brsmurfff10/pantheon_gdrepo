-- On-screen touch controls for phones and tablets: a floating thumbstick on the left half of the screen, and on
-- the right a big basic-attack button with the abilities in two arcs around it (Secondary, Q, E inside; R and
-- Space, the dash on most champions, outside). Each button is also an aim stick:
--  * tap: cast at once, aimed at the nearest enemy (dashes: the way you walk, else the way you face);
--  * drag: aim along the drag (further = further, for ground areas and leaps), release to cast;
--  * drag back onto the button's centre: cancel (the button rings red), release to drop the cast.
-- The basic attack fires on the press and keeps firing while held, aimed at the nearest enemy unless dragged.
-- Buttons show the ability's glyph, name, cooldown sweep and countdown, charges, and blocked / recast states
-- from AbilityController, like the HUD's slots (whose row it hides while it is up).
--
-- It feeds the same paths as the keyboard and mouse: InputController.SetTouchMove for movement,
-- AimController.SetAimSource for the aim point, AbilityController.TouchPress / TouchRelease for casts (which run
-- the same prediction, cooldown and request code as the keys). The default Roblox thumbstick and jump button
-- are switched off while it is active, since MovementController drives the humanoid itself.
--
-- Active when UserInputService.PreferredInput is Touch (Online/InputMode; it follows the player switching devices),
-- e.g. Studio's device emulator. Taps aim with AimAssist: an enemy in the facing cone first, else the nearest.
-- Studio: workspace:SetAttribute("DebugMobileControls", true) forces it on (mouse drags work too), false forces it
-- off, nil goes back to the device check.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local CombatTypes = require(Shared:WaitForChild("CombatTypes"))
local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local AbilityController = require(script.Parent.AbilityController)
local AimController = require(script.Parent.AimController)
local InputController = require(script.Parent.InputController)
local AimAssist = require(script.Parent.AimAssist)
local InputMode = require(script.Parent:WaitForChild("Online"):WaitForChild("InputMode"))

local Theme = UiKit.Theme
local MobileControls = {}

local player = Players.LocalPlayer
local DEBUG_ATTRIBUTE = "DebugMobileControls"
local MIN_TOUCH = 48 -- smallest touch target, px
local AUTO_TARGET_RANGE = 45 -- studs: taps aim at the nearest enemy within this
local DEFAULT_REACH = 14 -- studs: aim distance for abilities without a Range
local INK = Color3.fromRGB(16, 12, 30)
local CANCEL = Color3.fromRGB(255, 80, 80)
local HIGHLIGHT = Color3.fromRGB(255, 214, 120)
local SWEEP = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.499, 1),
	NumberSequenceKeypoint.new(0.5, 0.3),
	NumberSequenceKeypoint.new(1, 0.3),
})
local SLOTS = { "Primary", "Secondary", "Q", "E", "R", "Space" }

type Button = {
	Slot: string,
	Holder: Frame,
	Disc: Frame,
	Glyph: TextLabel,
	Name: TextLabel,
	Tag: TextLabel,
	RightHalf: Frame,
	LeftHalf: Frame,
	RightSweep: UIGradient,
	LeftSweep: UIGradient,
	Countdown: TextLabel,
	Charges: TextLabel,
	Stroke: UIStroke,
	Knob: Frame,
	Size: number,
	AbilityId: string?,
}

-- One finger (or, when forced on in Studio, the mouse) on a control.
type Pointer = {
	Kind: string, -- "Move" | "Slot"
	Slot: string?,
	Start: Vector2,
	Current: Vector2,
	Dragged: boolean, -- left the dead zone at some point (a drag, not a tap)
	Cancel: boolean, -- dragged back onto the centre: release cancels
}

local started = false
local active = false -- mode on (touch device or forced)
local shown = false -- the controls are up (in play, alive)
local screen: ScreenGui
local moveZone: Frame
local stickBase: Frame
local stickKnob: Frame
local aimLabel: TextLabel
local buttons: { [string]: Button } = {}
local pointers: { [any]: Pointer } = {}
local stickRadius = 60
local stickHome = Vector2.new(120, 300)
local moveWorld = Vector3.zero -- the thumbstick's world direction (zero when released)
local lastDir = Vector3.new(0, 0, -1) -- the last way we aimed or walked (taps with no enemy face it)
local sticky: { Dir: Vector3?, Dist: number, Auto: boolean, Until: number }? = nil -- aim held through a cast's wind-up
local loadedChampion: string? = nil
local layoutFor = Vector2.zero
local highlight: { [string]: boolean } = {} -- controls the tutorial is pointing at
local controlsDisabledAt = -math.huge
local disabledControls: any = nil
local touchGuiDisabled: ScreenGui? = nil

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function wanted(): boolean
	if RunService:IsStudio() then
		local forced = workspace:GetAttribute(DEBUG_ATTRIBUTE)
		if forced == true then
			return true
		elseif forced == false then
			return false
		end
	end
	return InputMode.Get() == "Touch"
end

-- The ability in the local character's slot, through Shared/Loadout (nil when empty or locked).
local function slotDefinition(slot: string): any
	return AbilityController.SlotDefinition(slot)
end

-- The champion plus the ability in every slot: the buttons rebuild when an Online hero's loadout changes.
local function loadoutKey(champion: any): string
	local parts = { tostring(champion and champion.Id) }
	for _, slot in SLOTS do
		table.insert(parts, AbilityController.SlotAbilityId(slot) or "-")
	end
	return table.concat(parts, "|")
end

local function isMovement(definition: any): boolean
	return definition ~= nil and CombatTypes.MovementTargeting[definition.Targeting] == true
end

local function reach(definition: any): number
	if not definition then
		return DEFAULT_REACH
	end
	return tonumber(definition.Range) or (definition.Dash and tonumber(definition.Dash.Distance)) or DEFAULT_REACH
end

-- A screen-space drag as a world direction on the floor, relative to the camera (screen-up = away from it).
local function screenToWorld(delta: Vector2): Vector3
	local right, forward = Vector3.xAxis, Vector3.new(0, 0, -1)
	local camera = workspace.CurrentCamera
	if camera then
		local cf = camera.CFrame
		local r = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z)
		local f = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
		if f.Magnitude < 0.05 then
			-- looking straight down: the top of the screen is the camera's up
			f = Vector3.new(cf.UpVector.X, 0, cf.UpVector.Z)
		end
		if r.Magnitude > 0.01 then
			right = r.Unit
		end
		if f.Magnitude > 0.01 then
			forward = f.Unit
		end
	end
	local v = right * delta.X - forward * delta.Y
	return if v.Magnitude > 1e-3 then v.Unit else Vector3.zero
end

local function statusActive(model: Model, status: string): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow()
end


----------------------------------------------------------------------------------------------------
-- Aim (AimController asks every frame while the controls are up)
----------------------------------------------------------------------------------------------------

local function dragOf(pointer: Pointer): (Vector3, number)
	local button = pointer.Slot and buttons[pointer.Slot]
	local delta = pointer.Current - pointer.Start
	local full = if button then button.Size * 1.1 else 80
	return screenToWorld(delta), math.clamp(delta.Magnitude / full, 0.2, 1)
end

local function heldSlotPointer(): (Pointer?, boolean)
	-- a dragged (aiming) slot first; else whether an attack or ability is held undragged (auto-aim while held;
	-- not a dash, which goes the way we walk or face)
	local held = false
	for _, pointer in pointers do
		if pointer.Kind == "Slot" then
			if pointer.Dragged and not pointer.Cancel then
				return pointer, true
			end
			held = held or not isMovement(slotDefinition(pointer.Slot :: string))
		end
	end
	return nil, held
end

local function aimSource(root: BasePart): Vector3?
	if not shown then
		return nil
	end
	local origin = root.Position
	local dragging, held = heldSlotPointer()
	if dragging then
		local dir, frac = dragOf(dragging)
		if dir.Magnitude > 0 then
			lastDir = dir
			return origin + dir * reach(slotDefinition(dragging.Slot :: string)) * frac
		end
	end
	local auto = held
	if sticky and os.clock() < sticky.Until then
		if sticky.Dir then
			return origin + sticky.Dir * sticky.Dist
		end
		auto = auto or sticky.Auto
	end
	if auto then
		local target = AimAssist.Target(origin, lastDir, AUTO_TARGET_RANGE)
		if target then
			local flat = Vector3.new(target.X - origin.X, 0, target.Z - origin.Z)
			if flat.Magnitude > 0.05 then
				lastDir = flat.Unit
			end
			return target
		end
	end
	if moveWorld.Magnitude > 0 then
		lastDir = moveWorld
	end
	return origin + lastDir * DEFAULT_REACH
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function circle(props: { [string]: any }): Frame
	local frame = UiKit.Create("Frame", props, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	return frame
end

-- Half of the cooldown sweep: a clipped half of the button holding a full dark disc whose UIGradient is opaque on
-- one side of a line through the centre; turning the gradient turns the line (see setSweep).
local function sweepHalf(parent: Instance, right: boolean): (Frame, UIGradient)
	local half = UiKit.Create("Frame", {
		Name = if right then "SweepRight" else "SweepLeft",
		Position = UDim2.fromScale(if right then 0.5 else 0, 0),
		Size = UDim2.fromScale(0.5, 1),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = 3,
		Visible = false,
		Parent = parent,
	})
	local disc = circle({
		Position = UDim2.fromScale(if right then -1 else 0, 0),
		Size = UDim2.fromScale(2, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		ZIndex = 3,
		Parent = half,
	})
	local gradient = UiKit.Create("UIGradient", { Transparency = SWEEP, Parent = disc })
	return half, gradient
end

local function buildButton(slot: string): Button
	local holder = UiKit.Create("Frame", {
		Name = slot,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Active = true,
		Visible = false,
		Parent = screen,
	})
	local disc = circle({
		Name = "Disc",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.15,
		ZIndex = 2,
		Parent = holder,
	})
	local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
	stroke.Parent = disc
	UiKit.Create("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 170)),
		Parent = disc,
	})
	local glyph = UiKit.Label({
		Name = "Glyph",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.14),
		Size = UDim2.fromScale(0.6, 0.48),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = INK,
		ZIndex = 4,
		Parent = disc,
	})
	local name = UiKit.Label({
		Name = "AbilityName",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.62),
		Size = UDim2.fromScale(0.86, 0.2),
		Font = Enum.Font.GothamBold,
		TextScaled = true,
		TextColor3 = INK,
		ZIndex = 4,
		Parent = disc,
	})
	UiKit.Create("UITextSizeConstraint", { MaxTextSize = 12, MinTextSize = 6, Parent = name })
	local rightHalf, rightSweep = sweepHalf(disc, true)
	local leftHalf, leftSweep = sweepHalf(disc, false)
	local countdown = UiKit.Label({
		Name = "Countdown",
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextStrokeTransparency = 0.2,
		ZIndex = 6,
		Parent = disc,
	})
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0.26, 0),
		PaddingBottom = UDim.new(0.26, 0),
		Parent = countdown,
	})
	local charges = UiKit.Label({
		Name = "Charges",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromScale(0.34, 0.34),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextStrokeTransparency = 0.1,
		ZIndex = 7,
		Parent = holder,
	})
	-- "DASH" chip over a movement ability
	local tag = UiKit.Label({
		Name = "Tag",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.9, 0, 0, 14),
		BackgroundTransparency = 0,
		BackgroundColor3 = Theme.Panel,
		Text = "DASH",
		Font = Enum.Font.GothamBlack,
		TextSize = 10,
		TextColor3 = Theme.Accent,
		ZIndex = 7,
		Visible = false,
		Parent = holder,
	})
	tag.BackgroundTransparency = 0.1
	UiKit.Corner(4).Parent = tag
	-- the aim knob shown while dragging
	local knob = circle({
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.42, 0.42),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.25,
		ZIndex = 8,
		Visible = false,
		Parent = holder,
	})
	return {
		Slot = slot,
		Holder = holder,
		Disc = disc,
		Glyph = glyph,
		Name = name,
		Tag = tag,
		RightHalf = rightHalf,
		LeftHalf = leftHalf,
		RightSweep = rightSweep,
		LeftSweep = leftSweep,
		Countdown = countdown,
		Charges = charges,
		Stroke = stroke,
		Knob = knob,
		Size = 60,
		AbilityId = nil,
	}
end

-- Dark wedge over the remaining share of the cooldown, clockwise from 12 o'clock.
local function setSweep(button: Button, remaining: number)
	if remaining <= 0 then
		button.RightHalf.Visible = false
		button.LeftHalf.Visible = false
		return
	end
	local angle = math.clamp(remaining, 0, 1) * 360
	button.RightHalf.Visible = true
	button.RightSweep.Rotation = math.min(angle, 180) - 180
	button.LeftHalf.Visible = angle > 180
	button.LeftSweep.Rotation = angle - 180
end

local function polar(degrees: number, radius: number): Vector2
	local a = math.rad(degrees)
	return Vector2.new(math.cos(a), -math.sin(a)) * radius
end

local function place(slot: string, center: Vector2, size: number)
	local button = buttons[slot]
	button.Size = size
	button.Holder.Position = UDim2.fromOffset(center.X, center.Y)
	button.Holder.Size = UDim2.fromOffset(size, size)
end

-- Sizes from the screen's short side, so a phone and a tablet both get thumb-sized buttons.
local function layout(size: Vector2)
	layoutFor = size
	local short = math.min(size.X, size.Y)
	local attack = math.clamp(math.floor(short * 0.24), 76, 132)
	local ability = math.max(MIN_TOUCH, math.floor(attack * 0.62))
	local margin = math.clamp(math.floor(short * 0.045), 14, 40)
	local center = Vector2.new(size.X - margin - attack / 2, size.Y - margin - attack / 2)
	local inner = attack / 2 + ability / 2 + 10
	local outer = inner + ability + 8
	place("Primary", center, attack)
	place("Secondary", center + polar(180, inner), ability)
	place("Q", center + polar(135, inner), ability)
	place("E", center + polar(90, inner), ability)
	place("R", center + polar(112.5, outer), ability)
	place("Space", center + polar(157.5, outer), ability)

	stickRadius = math.clamp(math.floor(short * 0.14), 48, 96)
	stickHome = Vector2.new(margin + stickRadius * 1.3, size.Y - margin - stickRadius * 1.3)
	stickBase.Size = UDim2.fromOffset(stickRadius * 2, stickRadius * 2)
	stickKnob.Size = UDim2.fromOffset(stickRadius * 0.9, stickRadius * 0.9)
	-- the left half below the top HUD; the right half belongs to the buttons
	moveZone.Position = UDim2.fromScale(0, 0.3)
	moveZone.Size = UDim2.fromScale(0.5, 0.7)
	aimLabel.Position = UDim2.fromOffset(center.X - attack * 1.4, center.Y - outer - ability)
end

local function build()
	screen = UiKit.Create("ScreenGui", {
		Name = "MobileControls",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		-- under the HUD and every Trials / menu screen, so their buttons take touches first
		DisplayOrder = 4,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	moveZone = UiKit.Create("Frame", {
		Name = "MoveZone",
		BackgroundTransparency = 1,
		Active = true,
		Parent = screen,
	})
	stickBase = circle({
		Name = "Stick",
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.55,
		ZIndex = 2,
		Parent = screen,
	})
	local baseStroke = UiKit.Stroke(Color3.new(1, 1, 1), 2)
	baseStroke.Transparency = 0.6
	baseStroke.Parent = stickBase
	stickKnob = circle({
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.35,
		ZIndex = 3,
		Parent = stickBase,
	})
	aimLabel = UiKit.Label({
		Name = "AimLabel",
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(260, 22),
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextStrokeTransparency = 0.3,
		Visible = false,
		ZIndex = 9,
		Parent = screen,
	})
	for _, slot in SLOTS do
		buttons[slot] = buildButton(slot)
	end
	layout(screen.AbsoluteSize)
end

----------------------------------------------------------------------------------------------------
-- Pointers
----------------------------------------------------------------------------------------------------

local function setMove(pointer: Pointer?)
	if not pointer then
		moveWorld = Vector3.zero
		InputController.SetTouchMove(Vector3.zero)
		stickBase.Position = UDim2.fromOffset(stickHome.X, stickHome.Y)
		stickKnob.Position = UDim2.fromScale(0.5, 0.5)
		stickBase.BackgroundTransparency = 0.7
		stickKnob.BackgroundTransparency = 0.55
		return
	end
	local delta = pointer.Current - pointer.Start
	local clamped = if delta.Magnitude > stickRadius then delta.Unit * stickRadius else delta
	stickKnob.Position = UDim2.new(0.5, clamped.X, 0.5, clamped.Y)
	stickBase.BackgroundTransparency = 0.45
	stickKnob.BackgroundTransparency = 0.15
	-- a small dead zone, then full speed in that direction (the arena game moves at one speed)
	moveWorld = if delta.Magnitude > stickRadius * 0.18 then screenToWorld(delta) else Vector3.zero
	InputController.SetTouchMove(moveWorld)
end

local function refreshButtonDrag(pointer: Pointer)
	local button = pointer.Slot and buttons[pointer.Slot]
	if not button then
		return
	end
	local delta = pointer.Current - pointer.Start
	local radius = button.Size / 2
	if not pointer.Dragged and delta.Magnitude > math.max(radius * 0.4, 12) then
		pointer.Dragged = true
	end
	-- back over the centre after a drag: release cancels
	pointer.Cancel = pointer.Dragged and delta.Magnitude < math.max(radius * 0.45, 14)
	local clamped = if delta.Magnitude > radius then delta.Unit * radius else delta
	button.Knob.Visible = pointer.Dragged
	button.Knob.Position = UDim2.new(0.5, clamped.X, 0.5, clamped.Y)
	button.Knob.BackgroundColor3 = if pointer.Cancel then CANCEL else Color3.new(1, 1, 1)
	local definition = button.AbilityId and AbilityDefinitions[button.AbilityId]
	if pointer.Dragged and definition and pointer.Slot ~= "Primary" then
		aimLabel.Visible = true
		aimLabel.Text = if pointer.Cancel then "RELEASE TO CANCEL" else string.upper(tostring(definition.DisplayName))
		aimLabel.TextColor3 = if pointer.Cancel then CANCEL else Theme.Text
	end
end

local function beginPointer(key: any, kind: string, slot: string?, position: Vector2)
	if pointers[key] then
		return
	end
	for _, other in pointers do
		-- one finger per control
		if other.Kind == kind and other.Slot == slot then
			return
		end
	end
	local pointer: Pointer = { Kind = kind, Slot = slot, Start = position, Current = position, Dragged = false, Cancel = false }
	pointers[key] = pointer
	if kind == "Move" then
		stickBase.Position = UDim2.fromOffset(position.X, position.Y)
		setMove(pointer)
	elseif slot then
		local button = buttons[slot]
		if button then
			TweenService:Create(button.Disc, TweenInfo.new(0.08), { Size = UDim2.fromScale(0.92, 0.92), Position = UDim2.fromScale(0.04, 0.04) }):Play()
		end
		sticky = nil
		-- aim from this moment (the basic attack fires on the press)
		AimController.Refresh()
		AbilityController.TouchPress(slot)
	end
end

local function movePointer(key: any, position: Vector2)
	local pointer = pointers[key]
	if not pointer then
		return
	end
	pointer.Current = position
	if pointer.Kind == "Move" then
		setMove(pointer)
	else
		refreshButtonDrag(pointer)
	end
end

local function endPointer(key: any, dropped: boolean?)
	local pointer = pointers[key]
	if not pointer then
		return
	end
	pointers[key] = nil
	if pointer.Kind == "Move" then
		setMove(nil)
		return
	end
	local slot = pointer.Slot :: string
	local button = buttons[slot]
	if button then
		button.Knob.Visible = false
		TweenService:Create(button.Disc, TweenInfo.new(0.1), { Size = UDim2.fromScale(1, 1), Position = UDim2.fromScale(0, 0) }):Play()
	end
	aimLabel.Visible = false
	local cancelled = dropped == true or pointer.Cancel
	if not cancelled then
		-- keep this aim through the cast's wind-up (its late-aimed release reads it then)
		local definition = slotDefinition(slot)
		local hold = (definition and tonumber(definition.CastTime) or 0) + 0.25
		if pointer.Dragged then
			local dir, frac = dragOf(pointer)
			sticky = { Dir = dir, Dist = reach(definition) * frac, Auto = false, Until = os.clock() + hold }
		elseif isMovement(definition) then
			-- a tapped dash goes the way we walk, else the way we face
			local dir = if moveWorld.Magnitude > 0 then moveWorld else lastDir
			sticky = { Dir = dir, Dist = reach(definition), Auto = false, Until = os.clock() + hold }
		else
			sticky = { Dir = nil, Dist = 0, Auto = true, Until = os.clock() + hold }
		end
		AimController.Refresh()
	end
	AbilityController.TouchRelease(slot, cancelled)
end

local function releaseAll()
	for key in pointers do
		endPointer(key, true)
	end
	setMove(nil)
end

local function positionOf(input: InputObject): Vector2
	return Vector2.new(input.Position.X, input.Position.Y)
end

-- Touches, plus the left mouse button when forced on in Studio (so it can be tried without the emulator).
local function pointerKey(input: InputObject): any
	if input.UserInputType == Enum.UserInputType.Touch then
		return input
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 and UserInputService.MouseEnabled then
		return "Mouse"
	end
	return nil
end

local function hookControl(frame: GuiObject, kind: string, slot: string?)
	frame.InputBegan:Connect(function(input)
		local key = pointerKey(input)
		if key and shown and input.UserInputState == Enum.UserInputState.Begin then
			beginPointer(key, kind, slot, positionOf(input))
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Per frame
----------------------------------------------------------------------------------------------------

local function loadChampion(champion: any)
	loadedChampion = loadoutKey(champion)
	for _, slot in SLOTS do
		local button = buttons[slot]
		local abilityId = champion and AbilityController.SlotAbilityId(slot)
		local definition = abilityId and AbilityDefinitions[abilityId]
		button.AbilityId = if definition then abilityId else nil
		button.Holder.Visible = definition ~= nil
		if definition then
			button.Disc.BackgroundColor3 = definition.Color or Theme.PanelLight
			button.Glyph.Text = definition.IconText or string.sub(tostring(definition.DisplayName), 1, 1)
			button.Name.Text = string.upper(tostring(definition.DisplayName))
			button.Name.Visible = slot == "Primary" or button.Size >= 56
			button.Tag.Visible = isMovement(definition)
		end
	end
end

local function guiNamed(name: string): Instance?
	local playerGui = player:FindFirstChild("PlayerGui")
	return playerGui and playerGui:FindFirstChild(name)
end

-- The main menu, its champion picker or the Trials party screen is up (the controls would sit under them).
local function menuOpen(): boolean
	local menu = guiNamed("MainMenu")
	if menu then
		local root = menu:FindFirstChild("Menu")
		local pickerFrame = menu:FindFirstChild("ChampionPicker")
		if (root and root:IsA("GuiObject") and root.Visible) or (pickerFrame and pickerFrame:IsA("GuiObject") and pickerFrame.Visible) then
			return true
		end
	end
	local folder = script.Parent:FindFirstChild("Trials")
	local module = folder and folder:FindFirstChild("TrialsController")
	if module then
		local ok, trials = pcall(require, module)
		if ok and type(trials) == "table" and type(trials.GetMode) == "function" and trials.GetMode() == "Party" then
			return true
		end
	end
	return false
end

local function spectating(): boolean
	local module = script.Parent:FindFirstChild("SpectateController")
	if not module then
		return false
	end
	local ok, spectate = pcall(require, module)
	return ok and type(spectate) == "table" and type(spectate.IsActive) == "function" and spectate.IsActive() == true
end

-- Pantheon Online's full-screen moments (NPC dialog letterbox, cutscenes) hide the HUD: OnlineUi.HudHidden().
-- Optional: the module is required lazily and a failure means "not hidden".
local onlineUi: any = nil
local onlineUiTried = false
local function hudHidden(): boolean
	if not onlineUiTried then
		onlineUiTried = true
		local folder = script.Parent:FindFirstChild("Online")
		local module = folder and folder:FindFirstChild("OnlineUi")
		if module then
			local ok, m = pcall(require, module)
			onlineUi = if ok and type(m) == "table" and type(m.HudHidden) == "function" then m else nil
		end
	end
	if not onlineUi then
		return false
	end
	local ok, hidden = pcall(onlineUi.HudHidden)
	return ok and hidden == true
end

-- The HUD's ability row duplicates the buttons; hidden while the controls are active (the cast bar stays).
local function setHudRowHidden(hidden: boolean)
	local hud = guiNamed("CombatHUD")
	local root = hud and hud:FindFirstChild("Root")
	local row = root and root:FindFirstChild("Abilities")
	if row and row:IsA("GuiObject") and row.Visible == hidden then
		row.Visible = not hidden
	end
end

-- Roblox's own thumbstick and jump button would fight MovementController for the humanoid.
local function setDefaultControlsDisabled(disabled: boolean)
	if disabled then
		if os.clock() - controlsDisabledAt < 2 then
			return
		end
		controlsDisabledAt = os.clock()
		task.spawn(function()
			local ok, controls = pcall(function()
				local scripts = player:WaitForChild("PlayerScripts", 5)
				local module = scripts and scripts:WaitForChild("PlayerModule", 5)
				return module and (require(module) :: any):GetControls()
			end)
			if ok and controls and active then
				pcall(controls.Disable, controls)
				disabledControls = controls
			end
		end)
		local touchGui = guiNamed("TouchGui")
		if touchGui and touchGui:IsA("ScreenGui") and touchGui.Enabled then
			touchGui.Enabled = false
			touchGuiDisabled = touchGui
		end
	else
		controlsDisabledAt = -math.huge
		if disabledControls then
			pcall(disabledControls.Enable, disabledControls)
			disabledControls = nil
		end
		if touchGuiDisabled then
			touchGuiDisabled.Enabled = true
			touchGuiDisabled = nil
		end
	end
end

local function updateButton(button: Button)
	if not button.AbilityId then
		return
	end
	local slot = button.Slot
	local remaining, duration = AbilityController.GetCooldown(slot)
	setSweep(button, if remaining > 0 and duration > 0 then remaining / duration else 0)
	button.Countdown.Text = if slot ~= "Primary" and remaining > 0
		then (if remaining < 1 then string.format("%.1f", remaining) else tostring(math.ceil(remaining)))
		else ""
	local available = AbilityController.GetCharges(slot)
	button.Charges.Text = if available then tostring(available) else ""
	local blocked = AbilityController.GetBlockReason(slot) ~= nil
	button.Disc.BackgroundTransparency = if blocked then 0.6 else 0.15
	local held = false
	for _, pointer in pointers do
		if pointer.Slot == slot then
			held = true
			if pointer.Cancel then
				button.Stroke.Color = CANCEL
				button.Stroke.Thickness = 4
				return
			end
		end
	end
	if highlight[slot] then
		button.Stroke.Color = HIGHLIGHT
		button.Stroke.Thickness = 3 + math.sin(os.clock() * 8) * 1.5
	elseif blocked then
		button.Stroke.Color = Color3.fromRGB(255, 160, 60)
		button.Stroke.Thickness = 2
	elseif AbilityController.IsRecastOpen(slot) then
		button.Stroke.Color = Color3.fromRGB(255, 215, 90)
		button.Stroke.Thickness = 3
	else
		button.Stroke.Color = if held then Color3.new(1, 1, 1) else Theme.PanelStroke
		button.Stroke.Thickness = 2
	end
end

local function update()
	local want = wanted()
	if want ~= active then
		active = want
		if not active then
			releaseAll()
			setDefaultControlsDisabled(false)
		end
		setHudRowHidden(active)
	end
	local show = false
	local character, champion = nil, nil
	if active then
		setDefaultControlsDisabled(true)
		setHudRowHidden(true)
		character, champion = AbilityController.GetLoadout()
		show = character ~= nil and champion ~= nil and (tonumber(character:GetAttribute("Health")) or 0) > 0
			and not menuOpen() and not spectating() and not hudHidden()
	end
	if show ~= shown then
		shown = show
		if not show then
			releaseAll()
		end
	end
	-- every frame, not only on a change: OnlineUi.HideHud (NPC dialogs, cutscenes) turns this layer off and later
	-- restores the Enabled it saved, which is stale if the controls came up meanwhile (e.g. the hero spawning
	-- during the opening cutscene); without this the buttons stayed off for good.
	if screen.Enabled ~= show then
		screen.Enabled = show
	end
	if not show then
		return
	end
	if screen.AbsoluteSize ~= layoutFor and screen.AbsoluteSize.Magnitude > 0 then
		layout(screen.AbsoluteSize)
		loadedChampion = nil -- names hide on small buttons
	end
	if loadoutKey(champion) ~= loadedChampion then
		loadChampion(champion)
	end
	for _, button in buttons do
		updateButton(button)
	end
	-- the ghost stick pulses for the tutorial's "move" prompt
	local moving = false
	for _, pointer in pointers do
		if pointer.Kind == "Move" then
			moving = true
		end
	end
	if not moving then
		stickBase.BackgroundTransparency = if highlight.Move then 0.5 + math.sin(os.clock() * 6) * 0.15 else 0.7
	end
end

----------------------------------------------------------------------------------------------------
-- Public
----------------------------------------------------------------------------------------------------

-- Whether the touch controls are in use (touch device or forced), e.g. for prompts that name the controls.
function MobileControls.IsActive(): boolean
	return active
end

-- Pulses controls for the tutorial: "Move" (the stick) and / or slot names, as one name or a list; nil for none.
function MobileControls.Highlight(targets: any)
	local set = {}
	if type(targets) == "string" then
		set[targets] = true
	elseif type(targets) == "table" then
		for _, name in targets do
			if type(name) == "string" then
				set[name] = true
			end
		end
	end
	highlight = set
end

function MobileControls.Start()
	if started then
		return
	end
	started = true
	build()
	hookControl(moveZone, "Move", nil)
	for slot, button in buttons do
		-- the disc too, in case its children keep the holder from hearing the touch (a repeat begin is ignored)
		hookControl(button.Holder, "Slot", slot)
		hookControl(button.Disc, "Slot", slot)
	end
	UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			movePointer(input, positionOf(input))
		elseif input.UserInputType == Enum.UserInputType.MouseMovement and pointers["Mouse"] then
			movePointer("Mouse", positionOf(input))
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local key = pointerKey(input)
		if key then
			endPointer(key)
		end
	end)
	AimController.SetAimSource(aimSource)
	player.CharacterAdded:Connect(function()
		releaseAll()
		sticky = nil
	end)
	setMove(nil)
	RunService:BindToRenderStep("MobileControls", Enum.RenderPriority.Last.Value - 1, update)
	workspace:GetAttributeChangedSignal(DEBUG_ATTRIBUTE):Connect(function()
		if RunService:IsStudio() then
			print("[MobileControls] forced:", workspace:GetAttribute(DEBUG_ATTRIBUTE))
		end
	end)
end

return MobileControls
