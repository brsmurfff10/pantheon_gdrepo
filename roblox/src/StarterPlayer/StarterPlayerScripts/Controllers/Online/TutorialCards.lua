-- Pantheon Online tutorial cards (roblox/ONLINE.md "Wave 9: Closing the gaps", stream D): small one-time hint cards
-- that teach a system at the moment it first matters, once per hero. They sit on the notice rail (OnlineUi.Rail,
-- left edge, under QuestGuide's new-player coach), never block input, and go away on their own (DURATION), when the
-- player does the thing (Done), on × or GOT IT. OPEN <WINDOW> opens the window they talk about (WindowMenu, so it
-- works on touch and gamepad too). The text names the current input's controls (Online/InputMode, Keybinds).
--
--   potion     a healing potion drops for you, or your potion count goes up      the hotbar: slot 1 drinks, 2-4 hold more
--   inventory  your first item drop                                             the bag (I), picking up (Z)
--   map        your first waypoint ("WaypointUnlocked")                          the map (M) and waypoint travel
--   talents    a talent point to spend ("Talents".Available goes up)            the talent window (T)
--   abilities  level 3                                                          the abilities window (K): swap, rank, runes
--   mount      your first ride (player attribute Mounted)                        dismounting, the Stable
--   finder     level 10                                                         the Dungeon Finder (,)
--   patron     the level-25 call ("PatronReady")                                choosing a patron god
-- Only changes after the first snapshot count (a returning hero isn't shown what they already had). One card at a
-- time, queued; held (not dropped) while out of the world and the run, in a cutscene or dialog, while a window is
-- open, or while QuestGuide's coach card is up.
-- Seen: the server keeps it per hero (Services/Online/TutorialService; OnlineAction TipsGet / TipSeen, OnlineEvent
-- "Tips" { Seen }); nothing shows until the hero's set has arrived.
--   TutorialCards.Start()   (idempotent; Cutscene.Start starts it too)
--   TutorialCards.Show(tipId)   (Studio / debug: queue a card even if seen)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local InputMode = require(script.Parent:WaitForChild("InputMode"))

local Professions: any = nil
do
	local module = Shared:WaitForChild("Online"):FindFirstChild("Professions")
	if module then
		local ok, result = pcall(require, module)
		Professions = if ok then result else nil
	end
end

local TutorialCards = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local DURATION = 16 -- s a card stays up untouched
local REST = 2.5 -- s between two cards
local FIRST_DELAY = 3 -- s after entering the world before the first card

type Tip = {
	Id: string,
	Title: string,
	Text: (mode: string) -> string,
	Window: string?, -- WindowMenu entry id (the OPEN button)
	WindowLabel: string?,
	Module: string?, -- the window's controller (IsOpen: Done, and no OPEN when it is already open)
	Done: (() -> boolean)?,
}

local started = false
local seen: { [string]: boolean }? = nil -- nil until the server's "Tips" arrives
local queue: { string } = {}
local queued: { [string]: boolean } = {}
local forced: { [string]: boolean } = {}
local flags: { [string]: boolean } = {} -- things done this session (Done checks)

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function isOpen(moduleName: string?): boolean
	local module = moduleName and sibling(moduleName)
	if module and type(module.IsOpen) == "function" then
		local ok, open = pcall(module.IsOpen)
		return ok and open == true
	end
	return false
end

local function key(action: string): string
	local ok, text = pcall(Keybinds.ActionLabel, player, action)
	return if ok and type(text) == "string" then text else "?"
end

-- "how to open window X" for the current input
local function opener(mode: string, action: string, entry: string, touchQuick: boolean?): string
	if mode == "Gamepad" then
		return `D-pad left, then {entry}`
	elseif mode == "Touch" then
		return if touchQuick then `the {entry} button` else `MENU, then {entry}`
	end
	return `[{key(action)}]`
end

local TIPS: { [string]: Tip } = {
	potion = {
		Id = "potion",
		Title = "HEALING POTIONS",
		Text = function(mode)
			if mode == "Gamepad" then
				return "Walk over a potion to take it. D-pad up drinks your strongest one (potions share a cooldown)."
			elseif mode == "Touch" then
				return "Walk over a potion to take it. The POTION button drinks your strongest one (potions share a cooldown)."
			end
			return `Walk over a potion to take it. [{key("QuickPotion")}] drinks your strongest one; [{key("BeltSlot2")}]-[{key("BeltSlot4")}] hold elixirs and meals you put on the hotbar from the bag.`
		end,
		Done = function()
			return flags.potionUsed == true
		end,
	},
	inventory = {
		Id = "inventory",
		Title = "LOOT AND YOUR BAG",
		Text = function(mode)
			if mode == "Gamepad" then
				return `Loot is yours alone. D-pad right picks up the nearest drop; open your bag with {opener(mode, "Inventory", "BAG")} to equip it.`
			elseif mode == "Touch" then
				return "Loot is yours alone. Tap LOOT to pick up the nearest drop, and the BAG button to equip it."
			end
			return `Loot is yours alone. [{key("PickUp")}] picks up the nearest drop; [{key("Inventory")}] opens your bag: click an item to equip it.`
		end,
		Window = "Bag",
		WindowLabel = "BAG",
		Module = "InventoryUi",
	},
	map = {
		Id = "map",
		Title = "WAYPOINT FOUND",
		Text = function(mode)
			return `Open the map with {opener(mode, "Map", "MAP", true)}: pick any waypoint you have found to travel there in a flash.`
		end,
		Window = "Map",
		WindowLabel = "MAP",
		Module = "MapUi",
	},
	talents = {
		Id = "talents",
		Title = "TALENT POINT",
		Text = function(mode)
			return `You have a talent point to spend. Open your class's talent trees with {opener(mode, "Talents", "TALENTS")}.`
		end,
		Window = "Talents",
		WindowLabel = "TALENTS",
		Module = "TalentsUi",
	},
	abilities = {
		Id = "abilities",
		Title = "MAKE IT YOURS",
		Text = function(mode)
			return `Open your abilities with {opener(mode, "Abilities", if mode == "Touch" then "SKILLS" else "ABILITIES", true)}: swap what sits on each key, rank abilities up and socket runes.`
		end,
		Window = "Abilities",
		WindowLabel = "ABILITIES",
		Module = "AbilitiesUi",
	},
	mount = {
		Id = "mount",
		Title = "RIDING",
		Text = function(mode)
			local toggle = if mode == "Gamepad" then "D-pad down" elseif mode == "Touch" then "the MOUNT button" else `[{key("Mount")}]`
			return `{toggle} mounts and dismounts. Attacking or taking a hit throws you off. Pick favourites in the Stable.`
		end,
		Window = "Stable",
		WindowLabel = "STABLE",
		Module = "StableUi",
	},
	finder = {
		Id = "finder",
		Title = "DUNGEON FINDER",
		Text = function(mode)
			return `Dungeons are open to you. Queue as tank, healer or damage with {opener(mode, "DungeonFinder", "FINDER")}: companions fill any empty seat.`
		end,
		Window = "Finder",
		WindowLabel = "FINDER",
		Module = "FinderUi",
	},
	patron = {
		Id = "patron",
		Title = "SWEAR TO A PATRON",
		Text = function(mode)
			local how = if mode == "Keyboard" then "the ★ PATRON button" else opener(mode, "Abilities", "PATRON")
			return `The gods are listening. Pledge to a patron god with {how}: their gifts and champion form become yours.`
		end,
		Window = "Patron",
		WindowLabel = "PATRON",
		Module = "PatronUi",
	},
}

----------------------------------------------------------------------------------------------------
-- The card
----------------------------------------------------------------------------------------------------

local card: Frame
local titleLabel: TextLabel
local bodyLabel: TextLabel
local openButton: TextButton
local okButton: TextButton
local current: Tip? = nil
local shownAt = 0
local restUntil = 0

local function build()
	card = OnlineUi.Window({
		Name = "TutorialCard",
		LayoutOrder = 2, -- under QuestGuide's coach card
		Size = UDim2.fromOffset(380, 140),
		Visible = false,
		Parent = OnlineUi.Rail(),
	})
	local kicker = UiKit.Label({
		Position = UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, -60, 0, 14),
		Text = "TIP",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = OnlineUi.Muted,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	kicker.Name = "Kicker"
	titleLabel = UiKit.Label({
		Position = UDim2.fromOffset(18, 24),
		Size = UDim2.new(1, -60, 0, 18),
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	bodyLabel = UiKit.Label({
		Position = UDim2.fromOffset(18, 46),
		Size = UDim2.new(1, -36, 0, 44),
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = UiKit.Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = card,
	})
	openButton = OnlineUi.Button({
		Name = "Open",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 18, 1, -10),
		Size = UDim2.fromOffset(170, 36),
		TextSize = 13,
		Text = "OPEN",
		Parent = card,
	}, true, function()
		local tip = current
		if tip and tip.Window then
			if not isOpen(tip.Module) then
				local menu = sibling("WindowMenu")
				if menu and type(menu.OpenWindow) == "function" then
					pcall(menu.OpenWindow, tip.Window)
				end
			end
			TutorialCards.Dismiss(true)
		end
	end)
	okButton = OnlineUi.Button({
		Name = "Ok",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -10),
		Size = UDim2.fromOffset(110, 36),
		TextSize = 13,
		Text = "GOT IT",
		Parent = card,
	}, false, function()
		TutorialCards.Dismiss(false)
	end)
	OnlineUi.CloseButton(card, function()
		TutorialCards.Dismiss(false)
	end)
end

local function render()
	local tip = current
	if not tip then
		return
	end
	local mode = InputMode.Get()
	titleLabel.Text = tip.Title
	local ok, text = pcall(tip.Text, mode)
	bodyLabel.Text = if ok then text else ""
	local canOpen = tip.Window ~= nil and sibling("WindowMenu") ~= nil and not isOpen(tip.Module)
	openButton.Visible = canOpen
	if canOpen then
		openButton.Text = `OPEN {tip.WindowLabel or string.upper(tip.Window or "")}`
	end
	-- touch targets: the scaled rail keeps them >= OnlineUi.TapMin on phones (the buttons are 36 px at 820 px tall)
end

function TutorialCards.Dismiss(done: boolean)
	if not current then
		return
	end
	if done then
		pcall(OnlineUi.Sound, "ui_click")
	end
	current = nil
	card.Visible = false
	restUntil = os.clock() + REST
end

local function markSeen(id: string)
	if seen then
		seen[id] = true
	end
	OnlineClient.Send("TipSeen", id)
end

-- queue a tip (if this hero hasn't seen it)
local function want(id: string)
	if not TIPS[id] or queued[id] then
		return
	end
	if seen and seen[id] and not forced[id] then
		return
	end
	queued[id] = true
	table.insert(queue, id)
end

function TutorialCards.Show(id: string)
	forced[id] = true
	queued[id] = nil
	want(id)
end

----------------------------------------------------------------------------------------------------
-- When to hold
----------------------------------------------------------------------------------------------------

local enteredAt = 0

local function inPlay(): boolean
	return OnlineClient.InWorld() or player:GetAttribute("InOnlineRun") == true
end

local function held(): boolean
	if not inPlay() or os.clock() - enteredAt < FIRST_DELAY then
		return true
	end
	local cutscene = sibling("Cutscene")
	if cutscene and type(cutscene.IsPlaying) == "function" and cutscene.IsPlaying() then
		return true
	end
	local dialog = sibling("DialogUi")
	if dialog and type(dialog.IsOpen) == "function" and dialog.IsOpen() then
		return true
	end
	if OnlineUi.HudHidden() then
		return true
	end
	-- QuestGuide's new-player coach card (one notice at a time)
	local rail = OnlineUi.Rail()
	local coach = rail:FindFirstChild("Tip")
	if coach and coach:IsA("GuiObject") and coach.Visible then
		return true
	end
	return false
end

local function tick()
	if seen == nil then
		return
	end
	local isHeld = held()
	if current then
		card.Visible = not isHeld
		if isHeld then
			shownAt += 0.25 -- the clock doesn't run while it's hidden
		end
		local done = false
		if current.Done then
			local ok, result = pcall(current.Done)
			done = ok and result == true
		elseif current.Module then
			done = isOpen(current.Module)
		end
		if done then
			TutorialCards.Dismiss(true)
		elseif os.clock() - shownAt > DURATION then
			TutorialCards.Dismiss(false)
		else
			render()
		end
		return
	end
	if #queue == 0 or isHeld or os.clock() < restUntil or OnlineUi.WindowOpen() then
		return
	end
	local id = table.remove(queue, 1)
	queued[id] = nil
	local tip = TIPS[id]
	if not tip or (seen[id] and not forced[id]) then
		return
	end
	forced[id] = nil
	current = tip
	shownAt = os.clock()
	render()
	card.Visible = true
	pcall(OnlineUi.Sound, "ui_click")
	markSeen(id)
end

----------------------------------------------------------------------------------------------------
-- Triggers
----------------------------------------------------------------------------------------------------

local lastAvailable: number? = nil
local lastPotions: number? = nil

local function potionCount(data: any): number
	local total = 0
	if not Professions or type(Professions.Consumable) ~= "function" or type(data) ~= "table" or type(data.Bag) ~= "table" then
		return 0
	end
	for id, n in data.Bag do
		local ok, def = pcall(Professions.Consumable, id)
		if ok and type(def) == "table" and def.Kind == "Potion" and type(n) == "number" then
			total += n
		end
	end
	return total
end

local function onChanged(kind: string, data: any)
	if kind == "Tips" then
		local set = {}
		if type(data) == "table" and type(data.Seen) == "table" then
			for id, on in data.Seen do
				if type(id) == "string" and on == true then
					set[id] = true
				end
			end
		end
		seen = set
		-- drop queued tips the hero already has
		for i = #queue, 1, -1 do
			if set[queue[i]] and not forced[queue[i]] then
				queued[queue[i]] = nil
				table.remove(queue, i)
			end
		end
		return
	end
	if kind == "InWorld" then
		if data == true then
			enteredAt = os.clock()
			OnlineClient.Send("TipsGet") -- the hero may have changed
		else
			-- a new hero may follow: fresh baselines
			lastAvailable, lastPotions = nil, nil
		end
		return
	end
	if type(data) ~= "table" then
		return
	end
	if kind == "LootDrop" then
		if data.Kind == "Potion" then
			want("potion")
		elseif data.Kind == "Item" then
			want("inventory")
		end
	elseif kind == "Professions" then
		local n = potionCount(data)
		if lastPotions ~= nil and n > lastPotions then
			want("potion")
		end
		lastPotions = n
	elseif kind == "ProfUsed" then
		flags.potionUsed = true
	elseif kind == "WaypointUnlocked" then
		want("map")
	elseif kind == "Talents" then
		local available = tonumber(data.Available) or 0
		if lastAvailable ~= nil and available > lastAvailable then
			want("talents")
		end
		lastAvailable = available
	elseif kind == "LevelUp" then
		local level = tonumber(data.Level) or 0
		if level >= 3 then
			want("abilities")
		end
		if level >= 10 then
			want("finder")
		end
	elseif kind == "PatronReady" then
		want("patron")
	end
end

function TutorialCards.Start()
	if started then
		return
	end
	started = true
	build()
	OnlineClient.Changed:Connect(function(kind, data)
		local ok, err = pcall(onChanged, kind, data)
		if not ok then
			warn(`[TutorialCards] {kind}: {err}`)
		end
	end)
	InputMode.Changed:Connect(render)
	-- the first ride (MountService's player attribute)
	local wasMounted = player:GetAttribute("Mounted") == true
	player:GetAttributeChangedSignal("Mounted"):Connect(function()
		local now = player:GetAttribute("Mounted") == true
		if now and not wasMounted then
			want("mount")
		end
		wasMounted = now
	end)
	if OnlineClient.InWorld() then
		enteredAt = os.clock()
	end
	OnlineClient.Send("TipsGet")
	task.spawn(function()
		while true do
			task.wait(0.25)
			local ok, err = pcall(tick)
			if not ok then
				warn(`[TutorialCards] {err}`)
				task.wait(2)
			end
		end
	end)
	-- Studio: workspace attribute "DebugTip" = tipId shows that card (seen or not)
	if RunService:IsStudio() then
		workspace:GetAttributeChangedSignal("DebugTip"):Connect(function()
			local id = workspace:GetAttribute("DebugTip")
			if type(id) == "string" and TIPS[id] then
				TutorialCards.Show(id)
			end
		end)
	end
end

return TutorialCards
