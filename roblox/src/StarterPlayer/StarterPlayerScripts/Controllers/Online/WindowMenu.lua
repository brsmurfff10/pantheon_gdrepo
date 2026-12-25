-- Pantheon Online window menu (ONLINE.md "Launch readiness"): every window the keyboard opens with a hotkey, as a
-- grid of big buttons, for players with no keyboard. Touch opens it with TouchHud's MORE button; a gamepad with
-- D-pad left (GamepadControls), and then it is navigated with the stick (GuiService.SelectedObject starts on the first
-- entry; B closes). Picking an entry closes the menu and toggles that window through its controller's own API, so
-- each window behaves exactly as with its hotkey. Entries whose controller isn't loaded are hidden.
--   WindowMenu.Start()   WindowMenu.Toggle(open?)   WindowMenu.IsOpen() -> boolean
--   WindowMenu.Entries   { { Id, Label, Glyph, Open = () -> () } }   (TouchHud's quick buttons reuse them)
--   WindowMenu.OpenWindow(id)                                        toggles one entry's window

local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local WindowMenu = {}

local GOLD = OnlineUi.Gold
local CLOSE_ACTION = "PantheonWindowMenuClose"

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

-- (module, function name, arguments): called with pcall when picked
local function call(moduleName: string, fnName: string, ...: any): () -> ()
	local args = table.pack(...)
	return function()
		local module = sibling(moduleName)
		local fn = module and module[fnName]
		if type(fn) == "function" then
			local ok, err = pcall(fn, table.unpack(args, 1, args.n))
			if not ok then
				warn(`[WindowMenu] {moduleName}.{fnName}: {err}`)
			end
		end
	end
end

local function settings()
	local module = script.Parent.Parent:FindFirstChild("MenuController")
	local ok, menu = pcall(require, module)
	if ok and type(menu) == "table" and type(menu.OpenSettings) == "function" then
		menu.OpenSettings()
	end
end

-- the small MENU panel (Settings, Leave World): on a phone it has no button of its own (TouchHud's MENU is this menu)
local function system()
	local module = script.Parent.Parent:FindFirstChild("MenuController")
	local ok, menu = pcall(require, module)
	if ok and type(menu) == "table" and type(menu.ShowMenu) == "function" then
		menu.ShowMenu(true)
	end
end

local function war()
	local faction = sibling("FactionUi")
	if faction and type(faction.Open) == "function" then
		pcall(faction.Open, "War")
	end
end

WindowMenu.Entries = {
	{ Id = "Bag", Label = "BAG", Glyph = "◆", Module = "InventoryUi", Open = call("InventoryUi", "ToggleInventory") },
	{ Id = "Hero", Label = "HERO", Glyph = "●", Module = "InventoryUi", Open = call("InventoryUi", "ToggleSheet") },
	{ Id = "Abilities", Label = "ABILITIES", Glyph = "★", Module = "AbilitiesUi", Open = call("AbilitiesUi", "Toggle") },
	{ Id = "Talents", Label = "TALENTS", Glyph = "♦", Module = "TalentsUi", Open = call("TalentsUi", "Toggle") },
	{ Id = "Quests", Label = "QUESTS", Glyph = "▼", Module = "QuestUi", Open = call("QuestUi", "ToggleLog") },
	{ Id = "Map", Label = "MAP", Glyph = "◇", Module = "MapUi", Open = call("MapUi", "Toggle") },
	{ Id = "Journal", Label = "JOURNAL", Glyph = "★", Module = "JournalUi", Open = call("JournalUi", "Toggle") },
	{ Id = "Patron", Label = "PATRON", Glyph = "✚", Module = "PatronUi", Open = call("PatronUi", "Toggle") },
	{ Id = "Social", Label = "SOCIAL", Glyph = "●", Module = "SocialUi", Open = call("SocialUi", "Toggle") },
	{ Id = "Guild", Label = "GUILD", Glyph = "◆", Module = "GuildUi", Open = call("GuildUi", "Toggle") },
	{ Id = "Stable", Label = "STABLE", Glyph = "♦", Module = "StableUi", Open = call("StableUi", "Toggle") },
	{ Id = "Finder", Label = "FINDER", Glyph = "⚔", Module = "FinderUi", Open = call("FinderUi", "Toggle") },
	{ Id = "Exchange", Label = "EXCHANGE", Glyph = "◇", Module = "ExchangeUi", Open = call("ExchangeUi", "Toggle") },
	{ Id = "War", Label = "WAR", Glyph = "⚔", Module = "FactionUi", Open = war },
	{ Id = "Rifts", Label = "RIFTS", Glyph = "▼", Module = "RiftUi", Open = call("RiftUi", "Toggle") },
	{ Id = "Leaderboards", Label = "LADDERS", Glyph = "▲", Module = "LeaderboardUi", Open = call("LeaderboardUi", "Toggle") },
	{ Id = "Crafts", Label = "CRAFTS", Glyph = "✚", Module = "ProfessionsUi", Open = call("ProfessionsUi", "Toggle") },
	{ Id = "Pass", Label = "SEASON", Glyph = "★", Module = "BattlePassUi", Open = call("BattlePassUi", "Toggle") },
	{ Id = "Shop", Label = "AGORA", Glyph = "◆", Module = "ShopUi", Open = call("ShopUi", "Toggle") },
	{ Id = "Emotes", Label = "EMOTES", Glyph = "●", Module = "EmoteUi", Open = call("EmoteUi", "Open") },
	{ Id = "Photo", Label = "PHOTO", Glyph = "◇", Module = "PhotoMode", Open = call("PhotoMode", "Toggle") },
	{ Id = "Settings", Label = "SETTINGS", Glyph = "●", Open = settings },
	{ Id = "System", Label = "SYSTEM", Glyph = "≡", Open = system },
}

local gui: ScreenGui? = nil
local window: Frame? = nil
local firstButton: GuiObject? = nil
local started = false

function WindowMenu.IsOpen(): boolean
	return window ~= nil and window.Visible
end

local function build()
	gui = OnlineUi.Gui("OnlineWindowMenu", 60)
	local columns = 5
	local cell = Vector2.new(112, 70)
	local gap = 10
	local visible = {}
	for _, entry in WindowMenu.Entries do
		if not entry.Module or script.Parent:FindFirstChild(entry.Module) then
			table.insert(visible, entry)
		end
	end
	local rows = math.ceil(#visible / columns)
	local width = columns * cell.X + (columns - 1) * gap + 40
	local height = rows * cell.Y + (rows - 1) * gap + 76
	local frame = OnlineUi.Window({
		Name = "WindowMenu",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(width, height),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(frame, 600)
	OnlineUi.Title(frame, "MENU")
	OnlineUi.CloseButton(frame, function()
		WindowMenu.Toggle(false)
	end)
	for i, entry in visible do
		local col = (i - 1) % columns
		local row = math.floor((i - 1) / columns)
		local button = OnlineUi.Button({
			Name = entry.Id,
			Position = UDim2.fromOffset(20 + col * (cell.X + gap), 56 + row * (cell.Y + gap)),
			Size = UDim2.fromOffset(cell.X, cell.Y),
			Text = "",
			Selectable = true,
			Parent = frame,
		}, false, function()
			WindowMenu.Toggle(false)
			OnlineUi.Sound("ui_click")
			entry.Open()
		end)
		UiKit.Label({
			Position = UDim2.fromOffset(0, 8),
			Size = UDim2.new(1, 0, 0, 26),
			Text = entry.Glyph,
			Font = Enum.Font.GothamBlack,
			TextSize = 22,
			TextColor3 = GOLD,
			Parent = button,
		})
		UiKit.Label({
			Position = UDim2.new(0, 0, 1, -28),
			Size = UDim2.new(1, 0, 0, 20),
			Text = entry.Label,
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			Parent = button,
		})
		if i == 1 then
			firstButton = button
		end
	end
	window = frame
end

function WindowMenu.OpenWindow(id: string)
	for _, entry in WindowMenu.Entries do
		if entry.Id == id then
			entry.Open()
			return
		end
	end
end

function WindowMenu.Toggle(open: boolean?)
	if not window then
		build()
	end
	local frame = window :: Frame
	local want = if open == nil then not frame.Visible else open
	if want and not OnlineClient.InWorld() then
		want = false
	end
	frame.Visible = want
	if want then
		OnlineUi.Sound("ui_click")
		GuiService.SelectedObject = firstButton -- a gamepad starts on the first entry (no-op for touch)
		ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_, state)
			if state == Enum.UserInputState.Begin then
				WindowMenu.Toggle(false)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 50, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(CLOSE_ACTION)
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(frame) then
			GuiService.SelectedObject = nil
		end
	end
end

function WindowMenu.Start()
	if started then
		return
	end
	started = true
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "InWorld" and data ~= true and window and window.Visible then
			WindowMenu.Toggle(false)
		end
	end)
end

return WindowMenu
