-- Combat HUD, in its minimal form: the six ability slots flush against the bottom edge, each with its
-- key chip under it, cooldown sweep and countdown, charges, ready / rejection / blocked / recast cues
-- and a hover tooltip; and the cast bar just above them. Health is shown only on the overhead bars
-- (HealthBarController). Built in code from champion/ability data so new champions need no UI work.
-- Loadouts (ONLINE.md "Overhaul: the Godforged"): each slot shows Shared/Loadout's ability for the local character
-- (its Ability_<Slot> attribute, else the champion kit) and redraws when those attributes change. A slot whose
-- attribute is "" is locked (an Online hero below its unlock level): a padlock with "Lv N". Icons are painted pictures
-- through Controllers/Online/IconKit when one exists for the ability, else the old colour tile and glyph. In the world a
-- rank pip (from Online/AbilitiesUi) sits on each slot and an ABILITIES button (K) opens the ability screen.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Loadout = require(Shared:WaitForChild("Loadout"))
local AbilityController = require(script.Parent.AbilityController)

local HudController = {}

local player = Players.LocalPlayer

local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local KEY_LABELS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPACE" }

local THEME = {
	Panel = Color3.fromRGB(18, 15, 17),
	PanelStroke = Color3.fromRGB(116, 88, 52),
	Text = Color3.fromRGB(246, 239, 226),
	Subtext = Color3.fromRGB(186, 174, 152),
	Ready = Color3.fromRGB(255, 255, 255),
	Rejected = Color3.fromRGB(255, 80, 80),
	Blocked = Color3.fromRGB(255, 160, 60),
	Recast = Color3.fromRGB(255, 215, 90),
	Gold = Color3.fromRGB(240, 196, 92),
	GoldDeep = Color3.fromRGB(176, 128, 44),
	Locked = Color3.fromRGB(30, 24, 21),
}

-- the carved look shared by every screen (Ui/Ornament)
local Ornament = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("Ornament"))

-- Slot unlock levels for the padlock (Shared/Online/Codex.SlotUnlockLevel when it has them).
local SLOT_LEVEL_FALLBACK = { Primary = 1, Secondary = 1, Space = 1, Q = 2, E = 4, R = 6 }

local SLOT_SIZE = 58
local TOOLTIP_WIDTH = 260
local TOOLTIP_PADDING = 10
local SLOT_GAP = 8
local CHIP_HEIGHT = 16

type Slot = {
	Slot: string,
	Frame: Frame,
	Icon: Frame,
	Picture: ImageLabel,
	Glyph: TextLabel,
	Lock: Frame,
	LockLevel: TextLabel,
	Rank: Frame,
	RankLabel: TextLabel,
	Locked: boolean,
	Overlay: Frame, -- the radial cooldown sweep (two clipped halves, see setSweep)
	SweepLeft: Frame,
	SweepRight: Frame,
	GradLeft: UIGradient,
	GradRight: UIGradient,
	Shine: Frame,
	Pop: UIScale,
	Caption: TextLabel,
	Countdown: TextLabel,
	Charges: TextLabel,
	Stroke: UIStroke,
	AbilityId: string?,
	WasCooling: boolean,
}

local screen: ScreenGui
local uiScale: UIScale
local root: Frame
local castBar: Frame
local castFill: Frame
local castLabel: TextLabel
local tooltip: Frame
local tooltipTitle: TextLabel
local tooltipBody: TextLabel
local tooltipStats: TextLabel
local slots: { [string]: Slot } = {}
local loadedChampion: string? = nil
local loadoutDirty = false -- an Ability_<Slot> attribute of the bound character changed
local boundCharacter: Model? = nil
local boundConnection: RBXScriptConnection? = nil
local abilitiesButton: TextButton? = nil

-- Optional Online modules, lazily required and tolerated missing (parallel builders land in any order).
local optional: { [string]: any } = {}
local function optionalModule(key: string, find: () -> Instance?): any
	local cached = optional[key]
	if cached ~= nil then
		return cached or nil
	end
	local module = find()
	if not (module and module:IsA("ModuleScript")) then
		return nil -- not there yet: look again next time
	end
	local ok, result = pcall(require, module)
	optional[key] = if ok and type(result) == "table" then result else false
	return optional[key] or nil
end

local function onlineModule(name: string): any
	return optionalModule(name, function()
		local folder = script.Parent:FindFirstChild("Online")
		return folder and folder:FindFirstChild(name)
	end)
end

local function sharedModule(key: string, path: { string }): any
	return optionalModule(key, function()
		local node: Instance? = Shared
		for _, name in path do
			node = node and node:FindFirstChild(name)
		end
		return node
	end)
end

local function slotUnlockLevel(slot: string): number
	local abilitiesUi = onlineModule("AbilitiesUi")
	if abilitiesUi and type(abilitiesUi.SlotLevel) == "function" then
		local ok, level = pcall(abilitiesUi.SlotLevel, slot)
		if ok and tonumber(level) then
			return tonumber(level) :: number
		end
	end
	local codex = sharedModule("Codex", { "Online", "Codex" })
	local levels = codex and codex.SlotUnlockLevel
	if type(levels) == "function" then
		local ok, level = pcall(levels, slot)
		if ok and tonumber(level) then
			return tonumber(level) :: number
		end
	elseif type(levels) == "table" and tonumber(levels[slot]) then
		return tonumber(levels[slot]) :: number
	end
	return SLOT_LEVEL_FALLBACK[slot] or 1
end

-- The painted picture for an ability through IconKit when Shared/Icons has one; false = draw the glyph tile.
local function setPicture(picture: ImageLabel, abilityId: string): boolean
	local icons = sharedModule("Icons", { "Icons" })
	local iconKit = onlineModule("IconKit")
	local has = false
	if icons and type(icons.Get) == "function" then
		local ok, id = pcall(icons.Get, "Ability", abilityId)
		has = ok and typeof(id) == "string" and id ~= ""
		if has then
			if iconKit and type(iconKit.Set) == "function" then
				pcall(iconKit.Set, picture, "Ability", abilityId)
			end
			if picture.Image == "" then
				picture.Image = id
			end
		end
	end
	picture.Visible = has
	if not has then
		picture.Image = ""
	end
	return has
end

local function rankOf(abilityId: string?): number?
	if not abilityId or player:GetAttribute("InWorld") ~= true then
		return nil
	end
	local abilitiesUi = onlineModule("AbilitiesUi")
	if abilitiesUi and type(abilitiesUi.RankOf) == "function" then
		local ok, rank = pcall(abilitiesUi.RankOf, abilityId)
		if ok and tonumber(rank) then
			return tonumber(rank)
		end
	end
	return nil
end

local function create(className: string, props: { [string]: any }, children: { Instance }?): Instance
	local instance = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			(instance :: any)[key] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	if props.Parent then
		instance.Parent = props.Parent
	end
	return instance
end

local function corner(radius: number): UICorner
	return create("UICorner", { CornerRadius = UDim.new(0, radius) }) :: UICorner
end

local function stroke(color: Color3, thickness: number): UIStroke
	return create("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) :: UIStroke
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = props.TextColor3 or THEME.Text
	return create("TextLabel", props) :: TextLabel
end

local function formatCooldown(seconds: number): string
	if seconds <= 0 then
		return ""
	elseif seconds < 1 then
		return string.format("%.1f", seconds)
	end
	return tostring(math.ceil(seconds))
end

-- 0.25 -> "0.25", 15 -> "15", 0.5 -> "0.5"
local function num(value: number): string
	local text = string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")
	return text
end

-- Per-step values of a combo ("11 / 15"), or the single value.
local function perStep(definition, field: string, format: (number) -> string): string
	local steps = definition.Combo and definition.Combo.Steps
	if not steps then
		return format(definition[field])
	end
	local parts = {}
	for _, step in steps do
		table.insert(parts, format(step[field] or definition[field]))
	end
	return table.concat(parts, " / ")
end

local function damageText(definition): string?
	local text: string?
	if definition.Area and definition.Area.Tick then
		text = string.format("%s every %ss", num(definition.Area.Tick.Damage), num(definition.Area.Tick.Interval))
	elseif definition.Zone and definition.Zone.TickInterval and definition.Damage > 0 then
		text = string.format("%s every %ss", num(definition.Damage), num(definition.Zone.TickInterval))
	elseif definition.Dash and definition.Dash.Collide and definition.Dash.Collide.Damage then
		text = num(definition.Dash.Collide.Damage)
	elseif definition.Combo then
		text = perStep(definition, "Damage", num)
	elseif definition.Damage > 0 then
		local count = definition.Projectile and definition.Projectile.Count or 1
		text = if count > 1 then string.format("%d × %s", count, num(definition.Damage)) else num(definition.Damage)
	end
	if definition.OnHit and definition.OnHit.Poison then
		local poison = definition.OnHit.Poison
		local dot = string.format("%s/s poison for %ss", num(poison.Damage), num(poison.Ticks))
		text = if text then text .. " + " .. dot else dot
	end
	if text and definition.Mark then
		text ..= string.format(" (+%s on hit %d)", num(definition.Mark.Damage), definition.Mark.Stacks)
	end
	return text
end

local function castTimeText(definition): string
	if definition.Combo then
		return perStep(definition, "CastTime", function(value)
			return num(value) .. "s"
		end)
	end
	if definition.CastTime > 0 then
		return num(definition.CastTime) .. "s"
	end
	if definition.Dash and definition.Dash.Telegraph then
		return num(definition.Dash.Startup) .. "s wind-up"
	end
	return "Instant"
end

local function showTooltip(slot: Slot)
	local definition = slot.AbilityId and AbilityDefinitions[slot.AbilityId]
	if slot.Locked then
		tooltipTitle.Text = string.format("Locked  [%s]", KEY_LABELS[slot.Slot])
		tooltipBody.Text = string.format("This slot opens at level %d.", slotUnlockLevel(slot.Slot))
		tooltipStats.Text = ""
		tooltipBody.Size = UDim2.new(1, 0, 0, 16)
		tooltipStats.Size = UDim2.new(1, 0, 0, 0)
		local center = slot.Frame.AbsolutePosition.X + slot.Frame.AbsoluteSize.X / 2 - root.AbsolutePosition.X
		tooltip.Position = UDim2.new(0, center / uiScale.Scale, 0, if castBar.Visible then -38 else -8)
		tooltip.Visible = true
		return
	end
	if not definition then
		return
	end
	local rank = rankOf(slot.AbilityId)
	tooltipTitle.Text = string.format("%s  [%s]%s", definition.DisplayName, KEY_LABELS[slot.Slot], if rank then "  ·  Rank " .. rank else "")
	tooltipBody.Text = definition.Description
	local lines = {}
	local damage = damageText(definition)
	if damage then
		table.insert(lines, "<b>Damage</b>  " .. damage)
	end
	if definition.Splash and definition.Splash.Heal then
		table.insert(lines, "<b>Heal</b>  " .. num(definition.Splash.Heal))
	end
	local shield = definition.SelfShield or definition.TeamShield or definition.AllyShield
	if shield then
		table.insert(lines, string.format("<b>Shield</b>  %s for %ss", num(shield.Amount), num(shield.Duration)))
	end
	table.insert(lines, "<b>Cast time</b>  " .. castTimeText(definition))
	if definition.PlantedTime then
		table.insert(lines, string.format("<b>Immobile</b>  %ss after use", num(definition.PlantedTime)))
	end
	if definition.Charges then
		table.insert(lines, string.format("<b>Charges</b>  %d, one back every %ss", definition.Charges.Count, num(definition.Charges.Recharge)))
	else
		table.insert(lines, "<b>Cooldown</b>  " .. perStep(definition, "Cooldown", function(value)
			return num(value) .. "s"
		end))
	end
	tooltipStats.Text = table.concat(lines, "\n")
	-- AutomaticSize does not account for wrapped lines here, so size the text rows explicitly.
	local wrapWidth = TOOLTIP_WIDTH - TOOLTIP_PADDING * 2
	local bodyHeight = TextService:GetTextSize(tooltipBody.Text, tooltipBody.TextSize, tooltipBody.Font, Vector2.new(wrapWidth, 1000)).Y
	tooltipBody.Size = UDim2.new(1, 0, 0, bodyHeight)
	tooltipStats.Size = UDim2.new(1, 0, 0, math.ceil(#lines * tooltipStats.TextSize * tooltipStats.LineHeight))
	local center = slot.Frame.AbsolutePosition.X + slot.Frame.AbsoluteSize.X / 2 - root.AbsolutePosition.X
	-- above the slots, and above the cast bar while it shows
	tooltip.Position = UDim2.new(0, center / uiScale.Scale, 0, if castBar.Visible then -38 else -8)
	tooltip.Visible = true
end

local function buildSlot(slotName: string, order: number, parent: Instance): Slot
	local frame = create("Frame", {
		Name = slotName,
		Size = UDim2.fromOffset(SLOT_SIZE, SLOT_SIZE),
		BackgroundColor3 = THEME.Panel,
		LayoutOrder = order,
		Parent = parent,
	}, { corner(3) }) :: Frame
	Ornament.Well(frame)
	local slotStroke = stroke(THEME.PanelStroke, 2)
	slotStroke.Parent = frame

	local icon = create("Frame", {
		Name = "Icon",
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -8),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Parent = frame,
	}, { corner(2) }) :: Frame
	create("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(110, 110, 130)),
		Parent = icon,
	})
	-- the painted icon fills the tile when there is one (under the cooldown overlay)
	local picture = create("ImageLabel", {
		Name = "Picture",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Crop,
		Image = "",
		Visible = false,
		Parent = icon,
	}, { corner(2) }) :: ImageLabel
	local glyph = label({
		Name = "Glyph",
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = Color3.fromRGB(24, 15, 8),
		Parent = icon,
	})
	create("UIPadding", {
		PaddingTop = UDim.new(0.18, 0),
		PaddingBottom = UDim.new(0.18, 0),
		PaddingLeft = UDim.new(0.18, 0),
		PaddingRight = UDim.new(0.18, 0),
		Parent = glyph,
	})

	-- the cooldown: a radial sweep (polish step 8; it was a bottom-up fill). Two half-width clip frames each hold a
	-- full-size dark veil whose UIGradient is opaque on one side of a line through the centre; turning the gradients
	-- turns the line, so the dark wedge shrinks clockwise from 12 o'clock as the cooldown runs out.
	local overlay = create("Frame", {
		Name = "CooldownOverlay",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 2,
		Parent = icon,
	}) :: Frame
	local veil = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.499, 1),
		NumberSequenceKeypoint.new(0.501, 0),
		NumberSequenceKeypoint.new(1, 0),
	})
	local function half(name: string, x: number): (Frame, UIGradient)
		local clip = create("Frame", {
			Name = name,
			Position = UDim2.fromScale(x, 0),
			Size = UDim2.fromScale(0.5, 1),
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			ZIndex = 2,
			Parent = overlay,
		}) :: Frame
		local shade = create("Frame", {
			Name = "Veil",
			Position = UDim2.fromScale(-x * 2, 0),
			Size = UDim2.fromScale(2, 1),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
			ZIndex = 2,
			Parent = clip,
		}) :: Frame
		local gradient = create("UIGradient", { Transparency = veil, Parent = shade }) :: UIGradient
		return clip, gradient
	end
	local sweepLeft, gradLeft = half("SweepLeft", 0)
	local sweepRight, gradRight = half("SweepRight", 0.5)
	-- the ready flash: a white sheen over the icon that fades as the slot pops
	local shine = create("Frame", {
		Name = "Shine",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(255, 244, 214),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = icon,
	}, { corner(2) }) :: Frame
	local pop = create("UIScale", { Parent = frame }) :: UIScale
	-- a short reason over the slot when a press is refused ("No target", "Stunned")
	local caption = label({
		Name = "Caption",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -4),
		Size = UDim2.fromOffset(110, 16),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(255, 104, 84),
		TextStrokeTransparency = 0.25,
		TextStrokeColor3 = Color3.fromRGB(24, 15, 8),
		TextTransparency = 1,
		ZIndex = 8,
		Parent = frame,
	})

	local countdown = label({
		Name = "Countdown",
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextStrokeTransparency = 0.2,
		ZIndex = 3,
		Parent = frame,
	})

	-- charges left, for charged slots
	local charges = label({
		Name = "Charges",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -3, 0, 1),
		Size = UDim2.fromOffset(16, 16),
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextStrokeTransparency = 0.1,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 4,
		Parent = frame,
	})

	-- rank pip (Online heroes): a small gold medal on the top-left corner
	local rank = create("Frame", {
		Name = "Rank",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(5, 5),
		Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = THEME.Panel,
		Visible = false,
		ZIndex = 5,
		Parent = frame,
	}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }), stroke(THEME.Gold, 1.5) }) :: Frame
	local rankLabel = label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = THEME.Gold,
		ZIndex = 6,
		Parent = rank,
	})

	-- locked slot: a padlock and the level that opens it
	local lock = create("Frame", {
		Name = "Lock",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
		BackgroundTransparency = 0.15,
		Visible = false,
		ZIndex = 6,
		Parent = frame,
	}, { corner(3) }) :: Frame
	label({
		Position = UDim2.fromScale(0, 0.12),
		Size = UDim2.fromScale(1, 0.46),
		Text = "🔒",
		TextScaled = true,
		TextColor3 = THEME.Subtext,
		ZIndex = 7,
		Parent = lock,
	})
	local lockLevel = label({
		Position = UDim2.fromScale(0, 0.58),
		Size = UDim2.fromScale(1, 0.26),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = THEME.Gold,
		ZIndex = 7,
		Parent = lock,
	})

	local keyChip = create("Frame", {
		Name = "Key",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(if #KEY_LABELS[slotName] > 1 then 44 else 24, 18), -- the one keycap size (slots, K button)
		BackgroundColor3 = Color3.fromRGB(40, 32, 28),
		ZIndex = 4,
		Parent = frame,
	}, { corner(2), stroke(THEME.PanelStroke, 1) })
	Ornament.Plate(keyChip, THEME.GoldDeep, 2)
	label({
		Size = UDim2.fromScale(1, 1),
		Text = KEY_LABELS[slotName],
		TextSize = 12,
		TextColor3 = THEME.Gold,
		ZIndex = 5,
		Parent = keyChip,
	})

	local slot: Slot = {
		Slot = slotName,
		Frame = frame,
		Icon = icon,
		Picture = picture,
		Glyph = glyph,
		Lock = lock,
		LockLevel = lockLevel,
		Rank = rank,
		RankLabel = rankLabel,
		Locked = false,
		Overlay = overlay,
		SweepLeft = sweepLeft,
		SweepRight = sweepRight,
		GradLeft = gradLeft,
		GradRight = gradRight,
		Shine = shine,
		Pop = pop,
		Caption = caption,
		Countdown = countdown,
		Charges = charges,
		Stroke = slotStroke,
		AbilityId = nil,
		WasCooling = false,
	}
	frame.MouseEnter:Connect(function()
		showTooltip(slot)
	end)
	frame.MouseLeave:Connect(function()
		tooltip.Visible = false
	end)
	return slot
end

local function flashStroke(slot: Slot, color: Color3)
	slot.Stroke.Color = color
	slot.Stroke.Thickness = 3
	TweenService:Create(slot.Stroke, TweenInfo.new(0.35), { Color = THEME.PanelStroke, Thickness = 2 }):Play()
end

-- The radial sweep: `left` (0..1) of the cooldown still to run, as a dark wedge from 12 o'clock, clockwise.
local function setSweep(slot: Slot, left: number)
	if left <= 0.001 then
		slot.Overlay.Visible = false
		return
	end
	slot.Overlay.Visible = true
	local elapsed = (1 - math.clamp(left, 0, 1)) * 360
	-- the right half shows [elapsed, 180], the left half [max(elapsed, 180), 360] (see the gradient's opaque side)
	slot.SweepRight.Visible = elapsed < 180
	slot.GradRight.Rotation = elapsed
	slot.GradLeft.Rotation = math.max(elapsed, 180)
end

-- Ready: the slot pops and a sheen fades off the icon (with the white edge flash).
local function readyFlash(slot: Slot)
	flashStroke(slot, THEME.Ready)
	slot.Shine.BackgroundTransparency = 0.35
	TweenService:Create(slot.Shine, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }):Play()
	slot.Pop.Scale = 1.1
	TweenService:Create(slot.Pop, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local REJECT_TEXT = {
	NoTarget = "No target",
	NoTails = "No tails",
	NoRods = "No rods",
	Stunned = "Stunned",
	Silenced = "Silenced",
	Rooted = "Rooted",
	Preparing = "Wait",
	Locked = "Locked",
}

local soundController: any = nil
local function refusedSound()
	if soundController == nil then
		soundController = false
		local module = script.Parent:FindFirstChild("SoundController")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and type(result) == "table" then
				soundController = result
			end
		end
	end
	if soundController then
		pcall(soundController.Play, "ui_click", nil, { Speed = 0.62, Volume = 0.7 })
	end
end

-- Refused: a red edge, a quick side-to-side shake of the icon, a low click, and the reason over the slot (a cooldown
-- press only shakes: the sweep already says why). Resource-style reasons ("NotEnough...", "No...") read as such.
local lastReject: { [Slot]: number } = {}
local function rejectFeedback(slot: Slot, reason: any)
	flashStroke(slot, THEME.Rejected)
	local now = os.clock()
	if now - (lastReject[slot] or 0) < 0.3 then
		return -- a held key on cooldown: the edge flash only, no shake / click spam
	end
	lastReject[slot] = now
	local icon = slot.Icon
	local base = UDim2.fromOffset(4, 4)
	icon.Position = base + UDim2.fromOffset(4, 0)
	TweenService:Create(icon, TweenInfo.new(0.05, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 3, true), { Position = base - UDim2.fromOffset(4, 0) }):Play()
	task.delay(0.32, function()
		icon.Position = base
	end)
	refusedSound()
	local text = if type(reason) == "string" then REJECT_TEXT[reason] else nil
	if not text and type(reason) == "string" and reason ~= "Cooldown" and reason ~= "Dead" then
		local lower = string.lower(reason)
		if string.find(lower, "resource") or string.find(lower, "enough") or string.find(lower, "^no") then
			text = "Not enough"
		end
	end
	if text then
		local caption = slot.Caption
		caption.Text = text
		caption.TextTransparency = 0
		caption.TextStrokeTransparency = 0.25
		TweenService:Create(caption, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.5), {
			TextTransparency = 1,
			TextStrokeTransparency = 1,
		}):Play()
	end
end

local function build()
	screen = create("ScreenGui", {
		Name = "CombatHUD",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 5,
		Parent = player:WaitForChild("PlayerGui"),
	}) :: ScreenGui

	-- the slots sit flush with the bottom edge, their key chips 2 px off it
	local width = #SLOT_ORDER * SLOT_SIZE + (#SLOT_ORDER - 1) * SLOT_GAP
	root = create("Frame", {
		Name = "Root",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -(CHIP_HEIGHT / 2 + 2)),
		Size = UDim2.fromOffset(width, SLOT_SIZE),
		BackgroundTransparency = 1,
		Parent = screen,
	}) :: Frame
	uiScale = create("UIScale", { Parent = root }) :: UIScale

	-- Cast bar ------------------------------------------------------------------------------
	castBar = create("Frame", {
		Name = "CastBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -24),
		Size = UDim2.fromOffset(220, 14),
		BackgroundColor3 = THEME.Panel,
		Visible = false,
		Parent = root,
	}, { corner(4), stroke(THEME.PanelStroke, 1) }) :: Frame
	castFill = create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BorderSizePixel = 0,
		Parent = castBar,
	}, { corner(4) }) :: Frame
	castLabel = label({
		Size = UDim2.fromScale(1, 1),
		TextSize = 10,
		TextStrokeTransparency = 0.3,
		ZIndex = 2,
		Parent = castBar,
	})

	-- Carved base: a bronze-rimmed plinth under the slots with a gold rule along its top and a diamond at each end
	-- (decoration only: inactive, under the row, sized to the row so nothing else moves)
	local base = create("Frame", {
		Name = "Base",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 8),
		Size = UDim2.new(1, 28, 0, SLOT_SIZE + 18),
		BackgroundColor3 = Color3.fromRGB(46, 36, 30),
		BackgroundTransparency = 0.12,
		BorderSizePixel = 0,
		Parent = root,
	}, { corner(3) }) :: Frame
	create("UIGradient", { Color = Ornament.Body, Rotation = 90, Parent = base })
	Ornament.MetalStroke(base, THEME.GoldDeep, 1.5, 0.15)
	Ornament.Line(base, {
		Name = "TopRule",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 3),
		Size = UDim2.new(1, -24, 0, 1),
		BackgroundColor3 = THEME.Gold,
	})
	Ornament.Diamond(base, 10, UDim2.new(0, 0, 0.5, 0), THEME.Gold)
	Ornament.Diamond(base, 10, UDim2.new(1, 0, 0.5, 0), THEME.Gold)

	-- Ability row ---------------------------------------------------------------------------
	local abilityRow = create("Frame", {
		Name = "Abilities",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, SLOT_SIZE),
		BackgroundTransparency = 1,
		Parent = root,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, SLOT_GAP),
		}),
	})
	for index, slotName in SLOT_ORDER do
		slots[slotName] = buildSlot(slotName, index, abilityRow)
	end
	-- the plinth goes with the row (MobileControls hides the row while its own buttons show)
	abilityRow:GetPropertyChangedSignal("Visible"):Connect(function()
		base.Visible = (abilityRow :: Frame).Visible
	end)

	-- Tooltip -------------------------------------------------------------------------------
	tooltip = create("Frame", {
		Name = "Tooltip",
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(TOOLTIP_WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y, -- grows to fit the description and stats
		BackgroundColor3 = THEME.Panel,
		Visible = false,
		ZIndex = 10,
		Parent = root,
	}, { corner(3), create("UIGradient", { Color = Ornament.Body, Rotation = 90 }) }) :: Frame
	Ornament.MetalStroke(tooltip, THEME.GoldDeep, 1.5)
	create("UIPadding", {
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 8),
		PaddingLeft = UDim.new(0, TOOLTIP_PADDING),
		PaddingRight = UDim.new(0, TOOLTIP_PADDING),
		Parent = tooltip,
	})
	create("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 5),
		Parent = tooltip,
	})
	tooltipTitle = label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 16),
		TextSize = 14,
		TextColor3 = THEME.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 11,
		Parent = tooltip,
	})
	tooltipTitle.FontFace = Ornament.Display
	tooltipBody = label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 0),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = THEME.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 11,
		Parent = tooltip,
	})
	tooltipStats = label({
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		LineHeight = 1.15,
		RichText = true,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 11,
		Parent = tooltip,
	})

	-- ABILITIES (Pantheon Online, in the world only): opens Online/AbilitiesUi, like its K key
	local button = create("TextButton", {
		Name = "AbilitiesButton",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(0, -16, 1, 0),
		Size = UDim2.fromOffset(46, 46),
		BackgroundColor3 = THEME.Panel,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = root,
	}, { corner(3) }) :: TextButton
	Ornament.Well(button)
	local buttonStroke = stroke(THEME.PanelStroke, 2) -- the slots' rest edge; gold on hover like them
	buttonStroke.Parent = button
	-- the painted Essence glyph (Shared/Icons), else a Geometric Shapes diamond (Roblox fonts render those; ◆ is tofu)
	local essenceIcon: string? = nil
	pcall(function()
		local Icons = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Icons")) :: any
		essenceIcon = Icons.Get("Currency", "Essence")
	end)
	if essenceIcon then
		create("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, -2),
			Size = UDim2.fromOffset(34, 34),
			BackgroundTransparency = 1,
			Image = essenceIcon,
			Parent = button,
		})
	else
		label({
			Size = UDim2.new(1, 0, 1, -6),
			Text = "◆",
			TextSize = 22,
			TextColor3 = THEME.Gold,
			Parent = button,
		})
	end
	local chip = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(24, 18),
		BackgroundColor3 = Color3.fromRGB(40, 32, 28),
		ZIndex = 2,
		Parent = button,
	}, { corner(2), stroke(THEME.PanelStroke, 1) })
	Ornament.Plate(chip, THEME.GoldDeep, 2)
	label({ Size = UDim2.fromScale(1, 1), Text = "K", TextSize = 12, TextColor3 = THEME.Gold, ZIndex = 3, Parent = chip })
	button.MouseEnter:Connect(function()
		buttonStroke.Color = THEME.Gold
		tooltipTitle.Text = "Abilities  [K]"
		tooltipBody.Text = "Your loadout, the Codex, ranks, runes, your class and appearance."
		tooltipBody.Size = UDim2.new(1, 0, 0, 32)
		tooltipStats.Text = ""
		tooltipStats.Size = UDim2.new(1, 0, 0, 0)
		tooltip.Position = UDim2.new(0, -40, 0, -56)
		tooltip.Visible = true
	end)
	button.MouseLeave:Connect(function()
		buttonStroke.Color = THEME.PanelStroke
		tooltip.Visible = false
	end)
	button.Activated:Connect(function()
		tooltip.Visible = false
		local abilitiesUi = onlineModule("AbilitiesUi")
		if abilitiesUi and type(abilitiesUi.Toggle) == "function" then
			abilitiesUi.Toggle()
		end
	end)
	abilitiesButton = button
end

local function loadChampion(character: Model, champion)
	loadedChampion = champion and champion.Id
	loadoutDirty = false
	for _, slotName in SLOT_ORDER do
		local slot = slots[slotName]
		local locked = character:GetAttribute(Loadout.Attribute(slotName)) == ""
		local abilityId = if locked or not champion then nil else Loadout.AbilityId(character, slotName, champion.Id)
		local definition = abilityId and AbilityDefinitions[abilityId]
		slot.AbilityId = if definition then abilityId else nil
		slot.Locked = locked
		slot.Frame.Visible = definition ~= nil or locked
		slot.Lock.Visible = locked
		if locked then
			slot.Icon.BackgroundColor3 = THEME.Locked
			slot.Glyph.Text = ""
			slot.Picture.Visible = false
			setSweep(slot, 0)
			slot.Countdown.Text = ""
			slot.Charges.Text = ""
			slot.Rank.Visible = false
			slot.LockLevel.Text = "Lv " .. slotUnlockLevel(slotName)
		elseif definition then
			slot.Icon.BackgroundColor3 = definition.Color
			local pictured = setPicture(slot.Picture, abilityId :: string)
			slot.Glyph.Text = if pictured then "" else (definition.IconText or string.sub(definition.DisplayName, 1, 1))
		end
	end
end

-- Redraw the slots when the character's loadout attributes (or its champion) change.
local function bindCharacter(character: Model?)
	if character == boundCharacter then
		return
	end
	if boundConnection then
		boundConnection:Disconnect()
		boundConnection = nil
	end
	boundCharacter = character
	loadoutDirty = true
	if character then
		boundConnection = character.AttributeChanged:Connect(function(name: string)
			if name == "ChampionId" or string.sub(name, 1, 8) == "Ability_" then
				loadoutDirty = true
			end
		end)
	end
end

local spectateModule: any = nil -- SpectateController, required once (update runs every frame)

local function update()
	local character, champion = AbilityController.GetLoadout()
	-- Hidden while spectating (after dying in VS AI, or watching an AI match), as in Godot.
	if spectateModule == nil then
		local spectate = script.Parent:FindFirstChild("SpectateController")
		if spectate then
			spectateModule = require(spectate) :: any
		end
	end
	local spectating = spectateModule and spectateModule.IsActive()
	root.Visible = character ~= nil and champion ~= nil and not spectating
	if spectating then
		return
	end
	if not character or not champion then
		return
	end
	bindCharacter(character)
	if champion.Id ~= loadedChampion or loadoutDirty then
		loadChampion(character, champion)
	end
	local world = player:GetAttribute("InWorld") == true
	if abilitiesButton then
		abilitiesButton.Visible = world
	end

	local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	uiScale.Scale = math.clamp(viewport.Y / 820, 0.7, 1.25)

	local castId, progress = AbilityController.GetCast()
	local castDefinition = castId and AbilityDefinitions[castId]
	-- Very short casts (primary attacks) would just flicker; only show deliberate wind-ups.
	castBar.Visible = castDefinition ~= nil and castDefinition.CastTime >= 0.2
	if castDefinition and castBar.Visible then
		castFill.Size = UDim2.fromScale(progress, 1)
		castFill.BackgroundColor3 = castDefinition.Color
		castLabel.Text = castDefinition.DisplayName
	end

	for _, slotName in SLOT_ORDER do
		local slot = slots[slotName]
		if slot.AbilityId then
			local remaining, duration = AbilityController.GetCooldown(slotName)
			local cooling = remaining > 0
			setSweep(slot, if cooling and duration > 0 then remaining / duration else 0)
			-- Primary attacks cycle too quickly for a readable countdown.
			slot.Countdown.Text = if slotName ~= "Primary" then formatCooldown(remaining) else ""
			if slot.WasCooling and not cooling and duration >= 1 and slotName ~= "Primary" then
				readyFlash(slot)
			end
			slot.WasCooling = cooling
			local available = AbilityController.GetCharges(slotName)
			slot.Charges.Text = if available then tostring(available) else ""

			local blocked = AbilityController.GetBlockReason(slotName) ~= nil
			slot.Icon.BackgroundTransparency = if blocked then 0.6 else 0
			if blocked then
				slot.Stroke.Color = THEME.Blocked
			elseif AbilityController.IsRecastOpen(slotName) then
				slot.Stroke.Color = THEME.Recast
			elseif slot.Stroke.Color == THEME.Blocked or slot.Stroke.Color == THEME.Recast then
				slot.Stroke.Color = THEME.PanelStroke
			end
			local rank = world and rankOf(slot.AbilityId)
			slot.Rank.Visible = rank ~= nil and rank ~= false
			if rank then
				slot.RankLabel.Text = tostring(rank)
			end
		end
	end
end

function HudController.Start()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	build()
	AbilityController.Rejected:Connect(function(slotName, reason)
		local slot = slots[slotName]
		if slot then
			rejectFeedback(slot, reason)
		end
	end)
	RunService:BindToRenderStep("ArenaHud", Enum.RenderPriority.Last.Value, update)
end

return HudController
