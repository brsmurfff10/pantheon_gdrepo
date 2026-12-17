-- Combat HUD: champion portrait, health/shield, active crowd control, cast bar, and the five
-- ability slots with cooldown sweep, countdown, ready flash, rejection flash and tooltips.
-- Built in code from champion/ability data so new champions need no UI work.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local AbilityController = require(script.Parent.AbilityController)

local HudController = {}

local player = Players.LocalPlayer

local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local KEY_LABELS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPACE" }
local STATUS_ORDER = { "Petrified", "Gilded", "Stunned", "Silenced", "Rooted", "Countering", "Phased", "Burrowed", "Invulnerable", "Invisible", "Crystallizing", "Burning", "Oiled", "Slowed", "Snared", "Poisoned", "Scorched", "Hasted" }

local THEME = {
	Panel = Color3.fromRGB(16, 15, 26),
	PanelStroke = Color3.fromRGB(70, 62, 110),
	Text = Color3.fromRGB(240, 238, 250),
	Subtext = Color3.fromRGB(170, 165, 200),
	Health = Color3.fromRGB(110, 230, 120),
	HealthLow = Color3.fromRGB(255, 95, 85),
	Shield = Color3.fromRGB(225, 235, 255),
	Status = Color3.fromRGB(255, 200, 90),
	Ready = Color3.fromRGB(255, 255, 255),
	Rejected = Color3.fromRGB(255, 80, 80),
	Blocked = Color3.fromRGB(255, 160, 60),
}

local SLOT_SIZE = 58
local TOOLTIP_WIDTH = 260
local TOOLTIP_PADDING = 10
local SLOT_GAP = 8

type Slot = {
	Slot: string,
	Frame: Frame,
	Icon: Frame,
	Glyph: TextLabel,
	Overlay: Frame,
	Countdown: TextLabel,
	Charges: TextLabel,
	Stroke: UIStroke,
	AbilityId: string?,
	WasCooling: boolean,
}

local screen: ScreenGui
local uiScale: UIScale
local root: Frame
local portrait: Frame
local portraitText: TextLabel
local nameLabel: TextLabel
local healthFill: Frame
local shieldFill: Frame
local healthText: TextLabel
local statusLabel: TextLabel
local castBar: Frame
local castFill: Frame
local castLabel: TextLabel
local tooltip: Frame
local tooltipTitle: TextLabel
local tooltipBody: TextLabel
local tooltipStats: TextLabel
local slots: { [string]: Slot } = {}
local loadedChampion: string? = nil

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
	if not definition then
		return
	end
	tooltipTitle.Text = string.format("%s  [%s]", definition.DisplayName, KEY_LABELS[slot.Slot])
	tooltipBody.Text = definition.Description
	local lines = {}
	local damage = damageText(definition)
	if damage then
		table.insert(lines, "<b>Damage</b>  " .. damage)
	end
	if definition.Splash and definition.Splash.Heal then
		table.insert(lines, "<b>Heal</b>  " .. num(definition.Splash.Heal))
	end
	local shield = definition.SelfShield or definition.TeamShield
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
	tooltip.Position = UDim2.new(0, center / uiScale.Scale, 0, -8)
	tooltip.Visible = true
end

local function buildSlot(slotName: string, order: number, parent: Instance): Slot
	local frame = create("Frame", {
		Name = slotName,
		Size = UDim2.fromOffset(SLOT_SIZE, SLOT_SIZE),
		BackgroundColor3 = THEME.Panel,
		LayoutOrder = order,
		Parent = parent,
	}, { corner(8) }) :: Frame
	local slotStroke = stroke(THEME.PanelStroke, 2)
	slotStroke.Parent = frame

	local icon = create("Frame", {
		Name = "Icon",
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -8),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Parent = frame,
	}, { corner(6) }) :: Frame
	create("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(110, 110, 130)),
		Parent = icon,
	})
	local glyph = label({
		Name = "Glyph",
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = Color3.fromRGB(20, 16, 34),
		Parent = icon,
	})
	create("UIPadding", {
		PaddingTop = UDim.new(0.18, 0),
		PaddingBottom = UDim.new(0.18, 0),
		PaddingLeft = UDim.new(0.18, 0),
		PaddingRight = UDim.new(0.18, 0),
		Parent = glyph,
	})

	local overlay = create("Frame", {
		Name = "CooldownOverlay",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = icon,
	}, { corner(6) }) :: Frame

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

	local keyChip = create("Frame", {
		Name = "Key",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(if #KEY_LABELS[slotName] > 1 then 44 else 22, 16),
		BackgroundColor3 = THEME.Panel,
		ZIndex = 4,
		Parent = frame,
	}, { corner(4), stroke(THEME.PanelStroke, 1) })
	label({
		Size = UDim2.fromScale(1, 1),
		Text = KEY_LABELS[slotName],
		TextSize = 11,
		TextColor3 = THEME.Subtext,
		ZIndex = 5,
		Parent = keyChip,
	})

	local slot: Slot = {
		Slot = slotName,
		Frame = frame,
		Icon = icon,
		Glyph = glyph,
		Overlay = overlay,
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

local function build()
	screen = create("ScreenGui", {
		Name = "CombatHUD",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 5,
		Parent = player:WaitForChild("PlayerGui"),
	}) :: ScreenGui

	local width = #SLOT_ORDER * SLOT_SIZE + (#SLOT_ORDER - 1) * SLOT_GAP + 24
	root = create("Frame", {
		Name = "Root",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(math.max(width, 380), 132),
		BackgroundTransparency = 1,
		Parent = screen,
	}) :: Frame
	uiScale = create("UIScale", { Parent = root }) :: UIScale

	-- Health row -----------------------------------------------------------------------------
	local healthRow = create("Frame", {
		Name = "HealthRow",
		Size = UDim2.new(1, 0, 0, 48),
		BackgroundColor3 = THEME.Panel,
		BackgroundTransparency = 0.1,
		Parent = root,
	}, { corner(10), stroke(THEME.PanelStroke, 2) })

	portrait = create("Frame", {
		Name = "Portrait",
		Position = UDim2.fromOffset(6, 4),
		Size = UDim2.fromOffset(40, 40),
		Parent = healthRow,
	}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }), stroke(Color3.new(1, 1, 1), 2) }) :: Frame
	portraitText = label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		Parent = portrait,
	})

	nameLabel = label({
		Position = UDim2.fromOffset(54, 4),
		Size = UDim2.new(0.5, 0, 0, 14),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = healthRow,
	})
	statusLabel = label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 4),
		Size = UDim2.new(0.5, -20, 0, 14),
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = THEME.Status,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = healthRow,
	})

	local healthBack = create("Frame", {
		Name = "HealthBack",
		Position = UDim2.fromOffset(54, 22),
		Size = UDim2.new(1, -64, 0, 18),
		BackgroundColor3 = Color3.fromRGB(8, 8, 14),
		ClipsDescendants = true,
		Parent = healthRow,
	}, { corner(5) })
	healthFill = create("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = THEME.Health,
		BorderSizePixel = 0,
		Parent = healthBack,
	}, { corner(5) }) :: Frame
	shieldFill = create("Frame", {
		Name = "Shield",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = THEME.Shield,
		BorderSizePixel = 0,
		Parent = healthBack,
	}) :: Frame
	healthText = label({
		Size = UDim2.fromScale(1, 1),
		TextSize = 13,
		TextStrokeTransparency = 0.3,
		ZIndex = 2,
		Parent = healthBack,
	})

	-- Cast bar ------------------------------------------------------------------------------
	castBar = create("Frame", {
		Name = "CastBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -26),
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

	-- Ability row ---------------------------------------------------------------------------
	local abilityRow = create("Frame", {
		Name = "Abilities",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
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
	}, { corner(8), stroke(THEME.PanelStroke, 2) }) :: Frame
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
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 11,
		Parent = tooltip,
	})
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
end

local function loadChampion(champion)
	loadedChampion = champion and champion.Id
	local appearance = champion and champion.Appearance
	portrait.BackgroundColor3 = if appearance then appearance.Trim else THEME.Panel
	portraitText.Text = if appearance then appearance.Monogram else "?"
	nameLabel.Text = if champion then string.format("%s  ·  %s", champion.DisplayName, champion.Role) else ""
	for _, slotName in SLOT_ORDER do
		local slot = slots[slotName]
		local abilityId = champion and champion.Abilities[slotName]
		local definition = abilityId and AbilityDefinitions[abilityId]
		slot.AbilityId = abilityId
		slot.Frame.Visible = definition ~= nil
		if definition then
			slot.Icon.BackgroundColor3 = definition.Color
			slot.Glyph.Text = definition.IconText or string.sub(definition.DisplayName, 1, 1)
		end
	end
end

local function statusText(character: Model, now: number): string
	for _, status in STATUS_ORDER do
		local endsAt = character:GetAttribute("Status_" .. status)
		if typeof(endsAt) == "number" and endsAt > now then
			local label = if status == "Countering" and character:GetAttribute("CounterHold") then "SHIELD UP" else string.upper(status)
			return string.format("%s %.1fs", label, endsAt - now)
		end
	end
	return ""
end

local function update()
	local character, champion = AbilityController.GetLoadout()
	root.Visible = character ~= nil and champion ~= nil
	if not character or not champion then
		return
	end
	if champion.Id ~= loadedChampion then
		loadChampion(champion)
	end

	local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	uiScale.Scale = math.clamp(viewport.Y / 820, 0.7, 1.25)

	local maxHealth = math.max(character:GetAttribute("MaxHealth") or 1, 1)
	local health = math.clamp(character:GetAttribute("Health") or 0, 0, maxHealth)
	local shield = math.max(character:GetAttribute("Shield") or 0, 0)
	local total = math.max(maxHealth, health + shield)
	healthFill.Size = UDim2.fromScale(health / total, 1)
	healthFill.BackgroundColor3 = if health / maxHealth <= 0.3 then THEME.HealthLow else THEME.Health
	shieldFill.Position = UDim2.fromScale(health / total, 0)
	shieldFill.Size = UDim2.fromScale(shield / total, 1)
	healthText.Text = if shield > 0
		then string.format("%d / %d  (+%d)", math.ceil(health), maxHealth, math.ceil(shield))
		else string.format("%d / %d", math.ceil(health), maxHealth)

	local now = workspace:GetServerTimeNow()
	statusLabel.Text = statusText(character, now)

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
			slot.Overlay.Size = UDim2.fromScale(1, if cooling and duration > 0 then remaining / duration else 0)
			-- Primary attacks cycle too quickly for a readable countdown.
			slot.Countdown.Text = if slotName ~= "Primary" then formatCooldown(remaining) else ""
			if slot.WasCooling and not cooling and duration >= 2 then
				flashStroke(slot, THEME.Ready)
			end
			slot.WasCooling = cooling
			local available = AbilityController.GetCharges(slotName)
			slot.Charges.Text = if available then tostring(available) else ""

			local blocked = AbilityController.GetBlockReason(slotName) ~= nil
			slot.Icon.BackgroundTransparency = if blocked then 0.6 else 0
			if blocked then
				slot.Stroke.Color = THEME.Blocked
			elseif slot.Stroke.Color == THEME.Blocked then
				slot.Stroke.Color = THEME.PanelStroke
			end
		end
	end
end

function HudController.Start()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	build()
	AbilityController.Rejected:Connect(function(slotName)
		local slot = slots[slotName]
		if slot then
			flashStroke(slot, THEME.Rejected)
		end
	end)
	RunService:BindToRenderStep("ArenaHud", Enum.RenderPriority.Last.Value, update)
end

return HudController
