-- Pantheon Online touch HUD (ONLINE.md "Launch readiness"): what a phone needs besides MobileControls' stick and
-- ability cluster, since a phone has no hotkeys.
--  * Quick window buttons (top centre): MENU (WindowMenu: every window), BAG, MAP, QUESTS, SKILLS.
--  * Action buttons (bottom, between the stick and the ability cluster): USE (Interact: talk, gather, gates,
--    portals, loot), LOOT (pick up the nearest item), MOUNT, POTION. They "press" the action through
--    Keybinds.Press, so the same handlers as the keys run (NpcView, GatheringUi, DungeonPrompt, PortalUi,
--    LootController, MountController, ProfessionsUi).
-- Shown while Online/InputMode is "Touch", the hero is in the world, alive, and no cutscene plays. Every button is
-- at least 48 px (MIN_TOUCH) and scales with the screen's short side.
--   TouchHud.Start()   TouchHud.IsShown() -> boolean

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Keybinds = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local InputMode = require(script.Parent:WaitForChild("InputMode"))
local WindowMenu = require(script.Parent:WaitForChild("WindowMenu"))

local TouchHud = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local INK = Color3.fromRGB(20, 15, 12)
local MIN_TOUCH = 48

local gui: ScreenGui
local quickRow: Frame
local actionRow: Frame
local shown = false
local started = false
local layoutFor = Vector2.zero

local QUICK = {
	{ Label = "MENU", Glyph = "◆", Open = function()
		WindowMenu.Toggle()
	end },
	{ Label = "BAG", Glyph = "●", Open = function()
		WindowMenu.OpenWindow("Bag")
	end },
	{ Label = "MAP", Glyph = "◇", Open = function()
		WindowMenu.OpenWindow("Map")
	end },
	{ Label = "QUESTS", Glyph = "▼", Open = function()
		WindowMenu.OpenWindow("Quests")
	end },
	{ Label = "SKILLS", Glyph = "★", Open = function()
		WindowMenu.OpenWindow("Abilities")
	end },
}

local ACTIONS = {
	{ Label = "USE", Glyph = "●", Action = "Interact", Primary = true },
	{ Label = "LOOT", Glyph = "◆", Action = "PickUp" },
	{ Label = "MOUNT", Glyph = "♦", Action = "Mount" },
	{ Label = "POTION", Glyph = "✚", Action = "QuickPotion" },
}

local function cutscenePlaying(): boolean
	local module = script.Parent:FindFirstChild("Cutscene")
	if not module then
		return false
	end
	local ok, cutscene = pcall(require, module)
	return ok and type(cutscene) == "table" and type(cutscene.IsPlaying) == "function" and cutscene.IsPlaying()
end

local function roundButton(parent: Instance, size: number, glyph: string, label: string, primary: boolean, onPress: () -> ()): TextButton
	local button = UiKit.Create("TextButton", {
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = if primary then GOLD else INK,
		BackgroundTransparency = if primary then 0.1 else 0.25,
		AutoButtonColor = true,
		Text = "",
		Parent = parent,
	})
	UiKit.Create("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = button })
	UiKit.Create("UIStroke", { Color = GOLD, Thickness = 2, Transparency = 0.2, Parent = button })
	UiKit.Create("TextLabel", {
		Name = "Glyph",
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0, 0.12),
		Size = UDim2.fromScale(1, 0.45),
		Text = glyph,
		TextScaled = true,
		Font = Enum.Font.GothamBlack,
		TextColor3 = if primary then INK else GOLD,
		Parent = button,
	}, { UiKit.Create("UITextSizeConstraint", { MaxTextSize = 22, MinTextSize = 10 }) })
	UiKit.Create("TextLabel", {
		Name = "Label",
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.08, 0.58),
		Size = UDim2.fromScale(0.84, 0.26),
		Text = label,
		TextScaled = true,
		Font = Enum.Font.GothamBlack,
		TextColor3 = if primary then INK else Color3.new(1, 1, 1),
		Parent = button,
	}, { UiKit.Create("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 9 }) })
	button.Activated:Connect(function()
		OnlineUi.Sound("ui_click")
		onPress()
	end)
	return button
end

local function layout(size: Vector2)
	layoutFor = size
	local short = math.min(size.X, size.Y)
	-- MobileControls' cluster (same formula as its layout): keep clear of it on the right
	local attack = math.clamp(math.floor(short * 0.24), 76, 132)
	local ability = math.max(MIN_TOUCH, math.floor(attack * 0.62))
	local margin = math.clamp(math.floor(short * 0.045), 14, 40)
	local clusterLeft = size.X - margin - attack / 2 - (attack / 2 + ability / 2 + 10 + ability + 8) - ability / 2
	local button = math.clamp(math.floor(short * 0.13), MIN_TOUCH, 72)
	local gap = math.floor(button * 0.15)
	-- actions: a row ending just left of the cluster, on the bottom margin
	local rowWidth = #ACTIONS * button + (#ACTIONS - 1) * gap
	actionRow.Size = UDim2.fromOffset(rowWidth, button)
	actionRow.Position = UDim2.fromOffset(math.max(clusterLeft - 12 - rowWidth, size.X * 0.32), size.Y - margin - button)
	for _, child in actionRow:GetChildren() do
		if child:IsA("GuiButton") then
			child.Size = UDim2.fromOffset(button, button)
		end
	end
	-- quick windows: a row at the top centre
	local quick = math.clamp(math.floor(short * 0.12), MIN_TOUCH, 60)
	local quickWidth = #QUICK * quick + (#QUICK - 1) * gap
	quickRow.Size = UDim2.fromOffset(quickWidth, quick)
	quickRow.Position = UDim2.new(0.5, -quickWidth / 2, 0, margin)
	for _, child in quickRow:GetChildren() do
		if child:IsA("GuiButton") then
			child.Size = UDim2.fromOffset(quick, quick)
		end
	end
end

local function build()
	gui = OnlineUi.Gui("OnlineTouchHud", 9)
	gui.Enabled = false
	quickRow = UiKit.Create("Frame", { Name = "Quick", BackgroundTransparency = 1, Parent = gui })
	UiKit.Create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = quickRow,
	})
	for i, entry in QUICK do
		local b = roundButton(quickRow, MIN_TOUCH, entry.Glyph, entry.Label, false, entry.Open)
		b.LayoutOrder = i
		b.Name = entry.Label
	end
	actionRow = UiKit.Create("Frame", { Name = "Actions", BackgroundTransparency = 1, Parent = gui })
	UiKit.Create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = actionRow,
	})
	for i, entry in ACTIONS do
		local b = roundButton(actionRow, MIN_TOUCH, entry.Glyph, entry.Label, entry.Primary == true, function()
			Keybinds.Press(entry.Action)
		end)
		b.LayoutOrder = i
		b.Name = entry.Action
	end
end

local function update()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local want = InputMode.Get() == "Touch" and OnlineClient.InWorld() and humanoid ~= nil and humanoid.Health > 0
		and not cutscenePlaying() and not OnlineUi.HudHidden()
	if want ~= shown then
		shown = want
		gui.Enabled = want
		if not want and WindowMenu.IsOpen() then
			WindowMenu.Toggle(false)
		end
	end
	if shown and gui.AbsoluteSize ~= layoutFor and gui.AbsoluteSize.Magnitude > 0 then
		layout(gui.AbsoluteSize)
	end
end

function TouchHud.IsShown(): boolean
	return shown
end

function TouchHud.Start()
	if started then
		return
	end
	started = true
	build()
	WindowMenu.Start()
	-- a cheap 5 Hz check (not every frame): mode, world, life and cutscenes change rarely
	task.spawn(function()
		while true do
			local ok, err = pcall(update)
			if not ok then
				warn(`[TouchHud] {err}`)
			end
			task.wait(0.2)
		end
	end)
	InputMode.Changed:Connect(function()
		pcall(update)
	end)
	if RunService:IsStudio() then
		print("[TouchHud] ready (workspace attribute DebugInputMode = \"Touch\" shows it in Studio)")
	end
end

return TouchHud
