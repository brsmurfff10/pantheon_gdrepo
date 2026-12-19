-- The settings window (ONLINE.md "Wave 4", stream F): a tabbed window in the Online gold style.
--   Controls  the control scheme, camera distance and shake, and every rebindable action (Shared/Keybinds): click a
--             key, press the new one (Esc cancels); a key already in use offers to swap the two.
--   Audio     master / music / ambience / effects / interface volume, mute in background, combat music.
--   Graphics  the quality preset and its options, nameplates, damage numbers, screen shake, interface scale.
--   Gameplay  quest guide trail, tutorial tips, ability range preview, auto-loot gold, chat bubbles.
-- Every change applies at once (a live preview) through Controllers/GraphicsSettings, which saves it through
-- SettingsService; keybinds and the control scheme go to SettingsService directly (Remotes.SettingsAction).
-- Each tab has its own Reset (click twice). Hovering (or tapping) a row shows its description in the footer.
--
-- Opened from the title screen's SETTINGS card and the in-game MENU panel (both through MenuController.OpenSettings),
-- and by the Settings keybind (default O). Escape (or the × / clicking outside) closes it; Escape first cancels a rebind.
-- API: SettingsUi.Start() (idempotent; MenuController starts it), Open(tab?), Close(), Toggle(), IsOpen(),
--      IsCapturingInput(input) (true while a rebind waits for a key, or for the key press it consumed).

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local SettingsSchema = require(Shared:WaitForChild("SettingsSchema"))
local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("Online"):WaitForChild("OnlineUi"))
local GraphicsSettings = require(script.Parent:WaitForChild("GraphicsSettings"))

local SettingsAction = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("SettingsAction")

local SettingsUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local INK = OnlineUi.Ink
local CELL = OnlineUi.Cell

local WIDTH, HEIGHT = 840, 580
local SIDEBAR = 172
local CONTENT_X = SIDEBAR + 28
local CONTENT_TOP = 70
local FOOTER = 92
local ROW_HEIGHT = 58
local CONTROL_WIDTH = 240

local TAB_INFO = {
	Controls = "Keys, control scheme and camera",
	Audio = "Volume and music",
	Graphics = "Quality, effects and interface",
	Gameplay = "Guidance, combat, loot and chat",
}

local started = false
local gui: ScreenGui
local backdrop: TextButton
local window: Frame
local pages: { [string]: ScrollingFrame } = {}
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Controls"
local hintTitle: TextLabel
local hintText: TextLabel
local statusLabel: TextLabel
local resetButton: TextButton
local conflictBar: Frame
local conflictText: TextLabel

local refreshers: { [string]: { () -> () } } = {} -- setting key (or "Keybinds" / "ControlScheme") -> refresh fns
local listening: string? = nil -- action waiting for a key press
local capturedInput: InputObject? = nil
local pendingConflict: { Action: string, Key: string, Other: string }? = nil
local resetArmedAt = 0
local statusToken = 0
local dragging: { Update: (number) -> (), Page: ScrollingFrame }? = nil
local dropdownLayer: Frame? = nil

local function onRefresh(key: string, fn: () -> ())
	refreshers[key] = refreshers[key] or {}
	table.insert(refreshers[key], fn)
	fn()
end

local function refresh(key: string)
	for _, fn in refreshers[key] or {} do
		local ok, err = pcall(fn)
		if not ok then
			warn("[SettingsUi] refresh " .. key .. ": " .. tostring(err))
		end
	end
end

local function setStatus(text: string, color: Color3?, sticky: boolean?)
	statusToken += 1
	local token = statusToken
	statusLabel.Text = text
	statusLabel.TextColor3 = color or Theme.Subtext
	if not sticky and text ~= "" then
		task.delay(4, function()
			if statusToken == token then
				statusLabel.Text = ""
			end
		end)
	end
end

local function setHint(title: string, text: string)
	hintTitle.Text = title
	hintText.Text = text
end

----------------------------------------------------------------------------------------------------
-- Building blocks
----------------------------------------------------------------------------------------------------

local function sectionHeader(page: ScrollingFrame, text: string, order: number)
	local holder = UiKit.Create("Frame", {
		Name = "Section",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -14, 0, 34),
		LayoutOrder = order,
		Parent = page,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(4, 12),
		Size = UDim2.new(1, -8, 0, 18),
		Text = string.upper(text),
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = holder,
	})
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 4, 1, 0),
		Size = UDim2.new(1, -8, 0, 1),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = holder,
	})
end

-- A setting row: name and a one-line description on the left, the control in the returned holder on the right.
local function row(page: ScrollingFrame, title: string, description: string, order: number): (Frame, Frame)
	local frame = UiKit.Create("Frame", {
		Name = "Row",
		BackgroundColor3 = CELL,
		BackgroundTransparency = 0.1,
		Size = UDim2.new(1, -14, 0, ROW_HEIGHT),
		LayoutOrder = order,
		Parent = page,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(OnlineUi.GoldDeep, 1)
	stroke.Transparency = 1
	stroke.Parent = frame
	UiKit.Label({
		Position = UDim2.fromOffset(14, 9),
		Size = UDim2.new(1, -(CONTROL_WIDTH + 28), 0, 20),
		Text = title,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = frame,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(14, 31),
		Size = UDim2.new(1, -(CONTROL_WIDTH + 28), 0, 16),
		Text = description,
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = frame,
	})
	local holder = UiKit.Create("Frame", {
		Name = "Control",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0, CONTROL_WIDTH, 1, 0),
		Parent = frame,
	})
	frame.MouseEnter:Connect(function()
		stroke.Transparency = 0.35
		setHint(title, description)
	end)
	frame.MouseLeave:Connect(function()
		stroke.Transparency = 1
	end)
	frame.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			setHint(title, description)
		end
	end)
	return frame, holder
end

local function noteRow(page: ScrollingFrame, text: string, order: number)
	UiKit.Label({
		Size = UDim2.new(1, -14, 0, 40),
		LayoutOrder = order,
		Text = text,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = page,
	})
end

-- On / off pill.
local function toggle(holder: Frame, get: () -> boolean, set: (boolean) -> ()): () -> ()
	local pill = UiKit.Create("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(58, 28),
		BackgroundColor3 = Theme.PanelLight,
		AutoButtonColor = false,
		Text = "",
		Parent = holder,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local pillStroke = UiKit.Stroke(OnlineUi.GoldDeep, 1)
	pillStroke.Parent = pill
	local knob = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, 14, 0.5, 0),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = Color3.fromRGB(236, 232, 244),
		Parent = pill,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local readout = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -82, 0.5, 0),
		Size = UDim2.fromOffset(50, 20),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = holder,
	})
	pill.Activated:Connect(function()
		set(not get())
	end)
	return function()
		local on = get()
		TweenService:Create(pill, OnlineUi.FAST, { BackgroundColor3 = if on then GOLD else Theme.PanelLight }):Play()
		TweenService:Create(knob, OnlineUi.FAST, {
			Position = UDim2.new(0, if on then 44 else 14, 0.5, 0),
			BackgroundColor3 = if on then INK else Color3.fromRGB(236, 232, 244),
		}):Play()
		readout.Text = if on then "ON" else "OFF"
		readout.TextColor3 = if on then GOLD else Theme.Subtext
	end
end

-- Horizontal slider with a value readout.
local function slider(page: ScrollingFrame, holder: Frame, key: string): () -> ()
	local setting = SettingsSchema.ByKey[key]
	local min, max = setting.Min or 0, setting.Max or 1
	local track = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -74, 0.5, 0),
		Size = UDim2.fromOffset(148, 6),
		BackgroundColor3 = Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = holder,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = track,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local knob = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = GOLD,
		ZIndex = 2,
		Parent = track,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(INK, 2) })
	local readout = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(54, 22),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = holder,
	})
	local hit = UiKit.Create("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -64, 0.5, 0),
		Size = UDim2.fromOffset(168, 40),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 3,
		Parent = holder,
	})
	hit:SetAttribute("NoUiSound", true)
	local function setFromX(x: number)
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local u = math.clamp((x - track.AbsolutePosition.X) / width, 0, 1)
		GraphicsSettings.Set(key, min + u * (max - min))
	end
	hit.InputBegan:Connect(function(input)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			dragging = { Update = setFromX, Page = page }
			page.ScrollingEnabled = false
			setFromX(input.Position.X)
		end
	end)
	return function()
		local value = tonumber(GraphicsSettings.Get(key)) or min
		local u = math.clamp((value - min) / math.max(max - min, 1e-6), 0, 1)
		fill.Size = UDim2.fromScale(u, 1)
		knob.Position = UDim2.fromScale(u, 0.5)
		readout.Text = SettingsSchema.Format(key, value)
	end
end

local function closeDropdown()
	if dropdownLayer then
		dropdownLayer:Destroy()
		dropdownLayer = nil
	end
end

type Option = { Value: string, Text: string }

-- A button showing the current choice; clicking opens a list over the window.
local function dropdown(holder: Frame, options: { Option }, get: () -> string, set: (string) -> (), textFor: ((string) -> string)?): () -> ()
	local button: TextButton
	button = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(200, 36),
		Text = "",
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = holder,
	}, false, function()
		if dropdownLayer then
			closeDropdown()
			return
		end
		local scale = window.AbsoluteSize.X / WIDTH
		if scale <= 0 then
			return
		end
		local layer = UiKit.Create("Frame", {
			Name = "Dropdown",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 50,
			Parent = window,
		})
		dropdownLayer = layer
		local catcher = UiKit.Create("TextButton", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Text = "",
			ZIndex = 50,
			Parent = layer,
		})
		catcher.Activated:Connect(closeDropdown)
		local at = (button.AbsolutePosition - window.AbsolutePosition) / scale
		local listHeight = #options * 34 + 8
		local y = at.Y + 40
		if y + listHeight > HEIGHT - 8 then
			y = at.Y - listHeight - 4 -- open upward near the bottom
		end
		local list = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(at.X, y),
			Size = UDim2.fromOffset(200, listHeight),
			BackgroundColor3 = OnlineUi.Panel,
			ZIndex = 51,
			Parent = layer,
		}, { UiKit.Corner(8), UiKit.Stroke(OnlineUi.GoldDeep, 1.5), UiKit.Padding(4) })
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
		local current = get()
		for index, option in options do
			local chosen = option.Value == current
			local item = UiKit.Create("TextButton", {
				Size = UDim2.new(1, 0, 0, 32),
				LayoutOrder = index,
				BackgroundColor3 = if chosen then GOLD else CELL,
				BackgroundTransparency = if chosen then 0 else 0.2,
				AutoButtonColor = false,
				Text = "  " .. option.Text,
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = if chosen then INK else Theme.Text,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 52,
				Parent = list,
			}, { UiKit.Corner(6) })
			item.MouseEnter:Connect(function()
				if not chosen then
					item.BackgroundTransparency = 0
					item.BackgroundColor3 = Theme.PanelLight
				end
			end)
			item.MouseLeave:Connect(function()
				if not chosen then
					item.BackgroundTransparency = 0.2
					item.BackgroundColor3 = CELL
				end
			end)
			item.Activated:Connect(function()
				closeDropdown()
				set(option.Value)
			end)
		end
	end)
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(16, 16),
		Text = "▼",
		TextSize = 11,
		TextColor3 = GOLD,
		Parent = button,
	})
	UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 12), Parent = button })
	return function()
		local value = get()
		local text = value
		if textFor then
			text = textFor(value)
		else
			for _, option in options do
				if option.Value == value then
					text = option.Text
				end
			end
		end
		button.Text = text
	end
end

----------------------------------------------------------------------------------------------------
-- Settings rows
----------------------------------------------------------------------------------------------------

local function settingRow(page: ScrollingFrame, key: string, order: number)
	local setting = SettingsSchema.ByKey[key]
	if not setting then
		return
	end
	local _, holder = row(page, setting.Label, setting.Description, order)
	if setting.Type == "bool" then
		onRefresh(key, toggle(holder, function()
			return GraphicsSettings.Get(key) == true
		end, function(on)
			GraphicsSettings.Set(key, on)
		end))
	elseif setting.Type == "number" then
		onRefresh(key, slider(page, holder, key))
	elseif setting.Type == "enum" then
		local options = {}
		for _, value in (if key == "Quality" then SettingsSchema.PresetOrder else setting.Options or {}) do
			table.insert(options, { Value = value, Text = value })
		end
		onRefresh(key, dropdown(holder, options, function()
			return tostring(GraphicsSettings.Get(key))
		end, function(value)
			GraphicsSettings.Set(key, value)
		end, function(value)
			return value
		end))
	end
end

----------------------------------------------------------------------------------------------------
-- Keybinds
----------------------------------------------------------------------------------------------------

local function effective(): { [string]: string }
	local map = {}
	for action in Keybinds.Actions do
		map[action] = Keybinds.Get(player, action).Name
	end
	return map
end

local function hideConflict()
	pendingConflict = nil
	conflictBar.Visible = false
end

local function stopListening()
	listening = nil
	refresh("Keybinds")
end

local function startListening(action: string)
	hideConflict()
	listening = action
	setStatus("Press a key for " .. Keybinds.Actions[action].Label .. "   (Esc cancels)", GOLD, true)
	refresh("Keybinds")
end

local function sendKeybind(action: string, keyName: string, swap: boolean)
	SettingsAction:FireServer("SetKeybind", action, keyName, swap)
	setStatus("Saving...", Theme.Subtext, true)
end

local function onKeyCaptured(keyCode: Enum.KeyCode)
	local action = listening :: string
	stopListening()
	local keyName = keyCode.Name
	if keyCode == Keybinds.Get(player, action) then
		setStatus("Unchanged.", Theme.Subtext)
		return
	end
	local ok, reason = Keybinds.Bindable(keyName)
	if not ok then
		setStatus(reason or "That key can't be bound.", Theme.Bad)
		return
	end
	local other = Keybinds.ConflictFor(action, keyName, effective())
	if other then
		pendingConflict = { Action = action, Key = keyName, Other = other }
		local old = Keybinds.ActionLabel(player, action)
		conflictText.Text = string.format(
			"<b>%s</b> is already bound to <b>%s</b>. Swap them? (%s moves to %s)",
			Keybinds.KeyText(keyName), Keybinds.Actions[other].Label, Keybinds.Actions[other].Label, old
		)
		conflictBar.Visible = true
		setStatus("", nil)
		refresh("Keybinds")
		return
	end
	sendKeybind(action, keyName, false)
end

local function keybindRow(page: ScrollingFrame, action: string, order: number)
	local definition = Keybinds.Actions[action]
	local description = definition.Description .. "  Default: " .. Keybinds.KeyText(definition.Default) .. "."
	local _, holder = row(page, definition.Label, description, order)
	local button = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(150, 36),
		Text = "",
		TextSize = 15,
		Parent = holder,
	}, false, function()
		if listening == action then
			stopListening()
			setStatus("Rebind cancelled.", Theme.Subtext)
		else
			startListening(action)
		end
	end)
	local stroke = button:FindFirstChildOfClass("UIStroke")
	onRefresh("Keybinds", function()
		local waiting = listening == action
		local conflict = pendingConflict and (pendingConflict.Action == action or pendingConflict.Other == action)
		button.Text = if waiting then "Press a key..." else Keybinds.ActionLabel(player, action)
		button.BackgroundColor3 = if waiting then GOLD elseif conflict then Color3.fromRGB(110, 40, 40) else Theme.PanelLight
		button.TextColor3 = if waiting then INK else Theme.Text
		if stroke then
			stroke.Color = if conflict then Theme.Bad else Color3.new(1, 1, 1)
			stroke.Thickness = if conflict then 2 else 0
		end
	end)
end

local function fixedRow(page: ScrollingFrame, title: string, description: string, keyText: string, order: number)
	local _, holder = row(page, title, description .. "  This key is fixed.", order)
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.fromOffset(150, 36),
		Text = keyText,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		Parent = holder,
	})
end

----------------------------------------------------------------------------------------------------
-- Tabs
----------------------------------------------------------------------------------------------------

local function newPage(tab: string): ScrollingFrame
	local page = UiKit.Create("ScrollingFrame", {
		Name = tab,
		Position = UDim2.fromOffset(CONTENT_X, CONTENT_TOP),
		Size = UDim2.fromOffset(WIDTH - CONTENT_X - 16, HEIGHT - CONTENT_TOP - FOOTER - 8),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Visible = false,
		Parent = window,
	})
	UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = page })
	UiKit.Create("UIPadding", { PaddingBottom = UDim.new(0, 8), Parent = page })
	pages[tab] = page
	return page
end

local function buildControls()
	local page = newPage("Controls")
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	sectionHeader(page, "Control Scheme", nextOrder())
	local _, schemeHolder = row(page, "Control Scheme",
		"WASD + Mouse: move with WASD, mouse buttons attack. Click to Move: hold left click to walk, click an enemy to attack.",
		nextOrder())
	onRefresh("ControlScheme", dropdown(schemeHolder, {
		{ Value = "Action", Text = "WASD + Mouse" },
		{ Value = "Click", Text = "Click to Move" },
	}, function()
		return if player:GetAttribute("ControlScheme") == "Click" then "Click" else "Action"
	end, function(value)
		SettingsAction:FireServer("SetControlScheme", value)
		setStatus("Saving...", Theme.Subtext)
	end))

	sectionHeader(page, "Camera", nextOrder())
	settingRow(page, "CameraZoom", nextOrder())
	settingRow(page, "FreeLookCamera", nextOrder())
	settingRow(page, "ScreenShake", nextOrder())

	local sections = {
		{ Category = "Combat", Title = "Combat" },
		{ Category = "Interface", Title = "Interface" },
		{ Category = "World", Title = "World" },
		{ Category = "Camera", Title = "Camera Keys" },
	}
	for _, section in sections do
		sectionHeader(page, section.Title, nextOrder())
		if section.Category == "Combat" then
			fixedRow(page, "Move", "Walk in the four screen directions.", Keybinds.MoveLabel, nextOrder())
			fixedRow(page, "Basic Attack", "Your primary attack, aimed at the cursor.", Keybinds.SlotLabels.Primary, nextOrder())
			fixedRow(page, "Secondary Attack", "Your secondary attack, aimed at the cursor.", Keybinds.SlotLabels.Secondary, nextOrder())
		end
		for _, action in Keybinds.Order do
			if (Keybinds.Actions[action].Category or "Interface") == section.Category then
				keybindRow(page, action, nextOrder())
			end
		end
	end
	noteRow(page, "Chat (/), the Roblox menu (Esc), the leaderboard (Tab) and WASD are fixed. Two actions can't share a key.", nextOrder())
end

local LAYOUTS: { [string]: { { Title: string, Keys: { string } } } } = {
	Audio = {
		{ Title = "Volume", Keys = { "MasterVolume", "MusicVolume", "AmbienceVolume", "SfxVolume", "UiVolume" } },
		{ Title = "Options", Keys = { "MuteUnfocused", "CombatMusic" } },
	},
	Graphics = {
		{ Title = "Quality", Keys = { "Quality" } },
		{ Title = "World", Keys = { "Shadows", "PostFX", "Bloom", "Weather", "Foliage", "AmbientLife" } },
		{ Title = "Interface and Effects", Keys = { "Nameplates", "MobNameplates", "DamageNumbers", "ScreenShake", "UiScale" } },
	},
	Gameplay = {
		{ Title = "Guidance", Keys = { "QuestTrail", "TutorialTips" } },
		{ Title = "Combat", Keys = { "AbilityPreview" } },
		{ Title = "Loot", Keys = { "AutoLootGold" } },
		{ Title = "Mounts and Companions", Keys = { "CompanionLoot", "OtherCompanions", "CompanionNames" } },
		{ Title = "Social", Keys = { "ChatBubbles" } },
		{ Title = "Faction War", Keys = { "WarKillFeed", "WarSoldierPlates" } },
		{ Title = "Trading", Keys = { "ExchangeConfirmBuy", "ExchangeSaleAlerts" } },
		{ Title = "Group Content", Keys = { "RaidTimers", "ReadyCheckSound" } },
	},
}

local function buildLayout(tab: string)
	local page = newPage(tab)
	local order = 0
	for _, section in LAYOUTS[tab] do
		order += 1
		sectionHeader(page, section.Title, order)
		for _, key in section.Keys do
			order += 1
			settingRow(page, key, order)
		end
	end
	if tab == "Graphics" then
		order += 1
		noteRow(page, "The frame rate limit and Roblox's own render quality are in the Roblox menu (Esc › Settings). Graphics options here are saved for this kind of device.", order)
	end
end

local function styleTabs()
	for tab, button in tabButtons do
		local active = tab == currentTab
		button.BackgroundColor3 = if active then GOLD else CELL
		button.BackgroundTransparency = if active then 0 else 0.15
		button.TextColor3 = if active then INK else Theme.Text
		local sub = button:FindFirstChild("Sub") :: TextLabel?
		if sub then
			sub.TextColor3 = if active then OnlineUi.GoldDeep:Lerp(INK, 0.6) else Theme.Subtext
		end
	end
	resetButton.Text = "Reset " .. currentTab
	resetArmedAt = 0
end

local function showTab(tab: string)
	if not pages[tab] then
		return
	end
	closeDropdown()
	currentTab = tab
	for name, page in pages do
		page.Visible = name == tab
	end
	styleTabs()
	setHint(tab, TAB_INFO[tab] or "")
end

local function resetCurrentTab()
	if os.clock() - resetArmedAt > 3 then
		resetArmedAt = os.clock()
		resetButton.Text = "Click to confirm"
		task.delay(3, function()
			if resetArmedAt ~= 0 and os.clock() - resetArmedAt >= 2.9 then
				styleTabs()
			end
		end)
		return
	end
	resetArmedAt = 0
	if currentTab == "Controls" then
		if listening then
			stopListening()
		end
		hideConflict()
		SettingsAction:FireServer("ResetKeybinds")
	end
	GraphicsSettings.Reset(currentTab)
	styleTabs()
	setStatus(currentTab .. " reset to defaults.", Theme.Good)
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("PantheonSettings", 45) -- over the main menu (and GameMenu at 40)
	gui.Enabled = false
	backdrop = UiKit.Create("TextButton", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		AutoButtonColor = false,
		Text = "",
		Parent = gui,
	})
	backdrop:SetAttribute("NoUiSound", true)
	backdrop.Activated:Connect(function()
		if not listening and not dragging then
			SettingsUi.Close()
		end
	end)

	window = OnlineUi.Window({
		Name = "Settings",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "SETTINGS", UDim2.fromOffset(24, 18))
	OnlineUi.CloseButton(window, function()
		SettingsUi.Close()
	end)

	-- sidebar
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(SIDEBAR + 12, CONTENT_TOP),
		Size = UDim2.new(0, 1, 1, -(CONTENT_TOP + 16)),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = window,
	})
	for index, tab in SettingsSchema.Tabs do
		local button = UiKit.Create("TextButton", {
			Name = tab,
			Position = UDim2.fromOffset(16, CONTENT_TOP + (index - 1) * 60),
			Size = UDim2.fromOffset(SIDEBAR - 12, 52),
			BackgroundColor3 = CELL,
			AutoButtonColor = false,
			Text = "",
			Parent = window,
		}, { UiKit.Corner(3) })
		OnlineUi.Plate(button) -- an engraved tab plate (bevel, bronze rim, top light)
		UiKit.Label({
			Name = "Main",
			Position = UDim2.fromOffset(14, 8),
			Size = UDim2.new(1, -20, 0, 20),
			Text = tab,
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextColor3 = Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = button,
		})
		UiKit.Label({
			Name = "Sub",
			Position = UDim2.fromOffset(14, 29),
			Size = UDim2.new(1, -20, 0, 14),
			Text = TAB_INFO[tab] or "",
			Font = Enum.Font.Gotham,
			TextSize = 10,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = button,
		})
		-- the main label follows the button's text colour
		button:GetPropertyChangedSignal("TextColor3"):Connect(function()
			(button:FindFirstChild("Main") :: TextLabel).TextColor3 = button.TextColor3
		end)
		button.Activated:Connect(function()
			showTab(tab)
		end)
		tabButtons[tab] = button
	end

	-- footer: hover description, status line, conflict prompt, reset
	local footer = UiKit.Create("Frame", {
		Name = "Footer",
		Position = UDim2.new(0, 16, 1, -FOOTER),
		Size = UDim2.new(1, -32, 0, FOOTER - 14),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.05,
		Parent = window,
	}, { UiKit.Corner(10) })
	-- a gilded rule along the footer's top edge, so the list visibly ends above it (rows used to look cut by it)
	OnlineUi.Ornament.Line(footer, {
		Name = "TopRule",
		Position = UDim2.fromOffset(0, -5),
		Size = UDim2.new(1, 0, 0, 1),
	})
	resetButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(SIDEBAR - 16, 40),
		Text = "Reset",
		TextSize = 14,
		Parent = footer,
	}, false, resetCurrentTab)
	hintTitle = UiKit.Label({
		Position = UDim2.fromOffset(CONTENT_X - 16, 8),
		Size = UDim2.new(1, -(CONTENT_X - 4), 0, 18),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = footer,
	})
	hintText = UiKit.Label({
		Position = UDim2.fromOffset(CONTENT_X - 16, 27),
		Size = UDim2.new(1, -(CONTENT_X - 4), 0, 30),
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextWrapped = true,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = footer,
	})
	statusLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 8),
		Size = UDim2.fromOffset(330, 18),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = footer,
	})
	conflictBar = UiKit.Create("Frame", {
		Name = "Conflict",
		Position = UDim2.fromOffset(CONTENT_X - 24, 4),
		Size = UDim2.new(1, -(CONTENT_X - 20), 1, -8),
		BackgroundColor3 = Color3.fromRGB(46, 22, 26),
		Visible = false,
		ZIndex = 5,
		Parent = footer,
	}, { UiKit.Corner(8), UiKit.Stroke(Theme.Bad, 1) })
	conflictText = UiKit.Label({
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -230, 1, -12),
		Text = "",
		RichText = true,
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
		Parent = conflictBar,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -112, 0.5, 0),
		Size = UDim2.fromOffset(96, 36),
		Text = "Swap",
		TextSize = 14,
		ZIndex = 6,
		Parent = conflictBar,
	}, true, function()
		local conflict = pendingConflict
		hideConflict()
		if conflict then
			sendKeybind(conflict.Action, conflict.Key, true)
		end
		refresh("Keybinds")
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(96, 36),
		Text = "Cancel",
		TextSize = 14,
		ZIndex = 6,
		Parent = conflictBar,
	}, false, function()
		hideConflict()
		refresh("Keybinds")
		setStatus("Rebind cancelled.", Theme.Subtext)
	end)

	buildControls()
	for _, tab in { "Audio", "Graphics", "Gameplay" } do
		buildLayout(tab)
	end
	showTab("Controls")
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

function SettingsUi.IsOpen(): boolean
	return started and gui ~= nil and gui.Enabled
end

function SettingsUi.IsCapturingInput(input: InputObject): boolean
	return listening ~= nil or (input ~= nil and input == capturedInput)
end

function SettingsUi.Open(tab: string?)
	SettingsUi.Start()
	if tab and pages[tab] then
		showTab(tab)
	end
	if gui.Enabled then
		return
	end
	gui.Enabled = true
	refresh("Keybinds")
	refresh("ControlScheme")
	setStatus("", nil)
	window.Position = UDim2.new(0.5, 0, 0.5, 18)
	TweenService:Create(window, OnlineUi.POP, { Position = UDim2.fromScale(0.5, 0.5) }):Play()
	OnlineUi.Sound("ui_click")
end

function SettingsUi.Close()
	if not started or not gui.Enabled then
		return
	end
	closeDropdown()
	if listening then
		stopListening()
	end
	hideConflict()
	if dragging then
		dragging.Page.ScrollingEnabled = true
		dragging = nil
	end
	gui.Enabled = false
end

function SettingsUi.Toggle()
	if SettingsUi.IsOpen() then
		SettingsUi.Close()
	else
		SettingsUi.Open()
	end
end

function SettingsUi.Start()
	if started then
		return
	end
	started = true
	GraphicsSettings.Start()
	build()

	GraphicsSettings.Changed:Connect(function(key)
		refresh(key)
	end)
	for action in Keybinds.Actions do
		player:GetAttributeChangedSignal(Keybinds.AttributeName(action)):Connect(function()
			if gui.Enabled and statusLabel.Text == "Saving..." then
				setStatus("Saved.", Theme.Good)
			end
			refresh("Keybinds")
		end)
	end
	player:GetAttributeChangedSignal("ControlScheme"):Connect(function()
		refresh("ControlScheme")
		if gui.Enabled then
			setStatus("Saved.", Theme.Good)
		end
	end)
	SettingsAction.OnClientEvent:Connect(function(kind: string, action: any, reason: any)
		if kind == "Rejected" then
			listening = nil
			setStatus(tostring(reason or "Not allowed"), Theme.Bad)
			refresh("Keybinds")
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if listening and input.UserInputType == Enum.UserInputType.Keyboard then
			capturedInput = input
			if input.KeyCode == Enum.KeyCode.Escape then
				stopListening()
				setStatus("Rebind cancelled.", Theme.Subtext)
				return
			end
			onKeyCaptured(input.KeyCode)
			return
		end
		if gui.Enabled and input.KeyCode == Enum.KeyCode.Escape then
			if dropdownLayer then
				closeDropdown()
			elseif pendingConflict then
				hideConflict()
				refresh("Keybinds")
			else
				SettingsUi.Close()
			end
			capturedInput = input
			return
		end
		if gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.UserInputType == Enum.UserInputType.Keyboard and Keybinds.Pressed("Settings", input.KeyCode) then
			capturedInput = input
			SettingsUi.Toggle()
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			dragging.Update(input.Position.X)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input == capturedInput then
			capturedInput = nil
		end
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging.Page.ScrollingEnabled = true
			dragging = nil
		end
	end)
end

return SettingsUi
