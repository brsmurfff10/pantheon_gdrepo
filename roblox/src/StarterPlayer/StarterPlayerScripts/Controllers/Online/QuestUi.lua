-- Pantheon Online quests on the client (builder E1): the tracker, the quest log, the banners, and the markers.
--  * Tracker (right side of the HUD, in the world): the tracked quests (up to 5), each with its current objectives
--    and counts ("◇ Slay Sand Wraiths 3/6"); a ready quest says where to turn it in. Click a quest: the log.
--  * Quest log (L): story quests and bounties on the left; on the right the selected quest's summary, step,
--    objectives and rewards, TRACK / UNTRACK and ABANDON (click twice). Footer: story progress, today's bounties.
--  * Banners: QUEST ACCEPTED / STEP COMPLETE / READY TO TURN IN / QUEST COMPLETE (with the rewards), and a small
--    progress feed for kills and quest-item pickups.
--  * Reads OnlineEvent "Quests" (state) and "QuestUpdate" (one-shots); passes Indicators to NpcView (the "!" / "?"
--    over NPCs).
--  * Wave 4 (builder D): starts QuestGuide (ground arrow + trail) and through it QuestMarkers (the "!" / "?" over
--    heads, replacing NpcView's marks); tracker objectives are buttons (focus = guide target + map ping), each quest
--    shows its distance (or the zone it's in), a TRAIL toggle; the newest accepted quest becomes the guide target;
--    the log groups by chapter / side questline / bounties and has GUIDE ME; turn-ins show a rewards panel with icon
--    chips; "QuestOffer" (the first quest on first entry) shows an Accept / Decline card, then the new-player tips.
--    GetMarkers returns MapKit kinds (Quest, QuestLow, QuestTurnIn, QuestTarget, QuestActive), QuestKind = the
--    server's kind.
--   QuestUi.Start()
--   QuestUi.GetMarkers() -> { { QuestId, Kind, Position, Radius, ZoneId, Label, Tracked } }   for the map (builder C)
--   QuestUi.Get() -> the latest "Quests" payload (or nil)
--   QuestUi.Changed: Signal () when the quests / markers change
--   QuestUi.ToggleLog(open?)
--  * Main story (ONLINE.md "Main Story"): Kind = "Main" quests are pinned first in the tracker in their own amber
--    style with a "★ MAIN STORY · ACT N" kicker (no untrack / abandon); while the next chapter waits on a level the
--    tracker pins "next chapter at level N". The log has QUESTS | STORY tabs: STORY is StoryUi's pane (acts, recaps,
--    choices, Codex). Reads OnlineEvent "Story" for that.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))

local QuestUi = {}
QuestUi.Changed = Signal.new()

local _player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local BOUNTY = Color3.fromRGB(120, 220, 200)
local GOOD = Color3.fromRGB(110, 230, 120)
local LOG_SIZE = Vector2.new(780, 520)

local state: any = nil
local gui: ScreenGui
local tracker: Frame
local trackerList: Frame
local logWindow: Frame
local listFrame: ScrollingFrame
local detail: any = {}
local banner: Frame
local bannerKicker: TextLabel
local bannerName: TextLabel
local bannerSub: TextLabel
local feed: Frame
local selectedId: string? = nil
local abandonArmed: string? = nil
local bannerToken = 0

local function lazy(name: string): () -> any
	local cached: any = nil
	return function()
		if cached == nil then
			local module = script.Parent:FindFirstChild(name)
			local ok, result = false, nil
			if module then
				ok, result = pcall(require, module)
			end
			cached = if ok and type(result) == "table" then result else false
		end
		return cached or nil
	end
end
local getNpcView = lazy("NpcView")
local getDialogUi = lazy("DialogUi")
local getQuestGuide = lazy("QuestGuide") -- wave 4 (builder D): the ground arrow / trail; starts QuestMarkers
local getQuestMarkers = lazy("QuestMarkers")
local getStoryUi = lazy("StoryUi") -- the main story: the log's STORY tab

local SIDE = Color3.fromRGB(150, 210, 255)
local MAIN = Color3.fromRGB(255, 176, 56) -- the main story: deeper amber than the zone stories' gold
local storyState: any = nil -- OnlineEvent "Story" (StoryService)
local logTab = "Quests" -- "Quests" | "Story"
local tabButtons: { [string]: TextButton } = {}
local storyPane: Frame? = nil
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII" }
local npcs: any = nil
do
	local ok, result = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Npcs"))
	end)
	npcs = if ok and type(result) == "table" then result else nil
end
local distanceLabels: { { Label: TextLabel, QuestId: string } } = {}
local buildRewards: () -> ()
local showRewards: (kicker: string, name: string, rewards: any, color: Color3) -> ()
local showOffer: (data: any) -> ()

-- wave 9: Forge shards (weekly contracts), which DialogUi.RewardsText does not list
local SHARD_NAMES = { Dust = "Arcane Dust", Shard = "Veiled Shard", Ember = "Godforged Ember" }
local function shardsText(rewards: any): string
	if type(rewards) ~= "table" or type(rewards.Shards) ~= "table" then
		return ""
	end
	local parts = {}
	for _, s in rewards.Shards do
		if type(s) == "table" and tonumber(s.Count) then
			table.insert(parts, `{s.Count} {SHARD_NAMES[s.Id] or tostring(s.Id)}`)
		end
	end
	return if #parts > 0 then `  ·  <font color="#B48CFF">{table.concat(parts, ", ")}</font>` else ""
end

local function rewardsText(rewards: any): string
	local dialog = getDialogUi()
	if dialog and type(dialog.RewardsText) == "function" then
		local ok, text = pcall(dialog.RewardsText, rewards)
		if ok and type(text) == "string" then
			return text -- DialogUi.RewardsText lists Forge shards itself now
		end
	end
	return shardsText(rewards)
end

local function activeList(): { any }
	return if state and type(state.Active) == "table" then state.Active else {}
end

local function findQuest(id: string?): any
	for _, quest in activeList() do
		if quest.Id == id then
			return quest
		end
	end
	return nil
end

local function kindColor(quest: any): Color3
	return if quest and quest.Kind == "Bounty" then BOUNTY
		elseif quest and quest.Kind == "Side" then SIDE
		elseif quest and quest.Kind == "Main" then MAIN
		else GOLD
end

-- QuestService marker kinds -> MapKit marker kinds (wave 4)
local MAP_KINDS = {
	Available = "Quest", AvailableLow = "QuestLow", TurnIn = "QuestTurnIn",
	Kill = "QuestTarget", Elite = "QuestTarget", Boss = "QuestTarget", Collect = "QuestTarget", Explore = "QuestTarget",
	Interact = "QuestTarget", Talk = "QuestTarget", Waypoint = "QuestTarget", Dungeon = "QuestTarget",
	Defend = "QuestTarget", Escort = "QuestTarget",
}

----------------------------------------------------------------------------------------------------
-- Markers
----------------------------------------------------------------------------------------------------

function QuestUi.Get(): any
	return state
end

function QuestUi.GetMarkers(): { any }
	local out = {}
	if not state or type(state.Markers) ~= "table" then
		return out
	end
	local tracked: { [string]: boolean } = {}
	for _, quest in activeList() do
		if quest.Tracked then
			tracked[quest.Id] = true
		end
	end
	local names: { [string]: string } = {}
	for _, quest in activeList() do
		names[quest.Id] = tostring(quest.Name or quest.Id)
	end
	for _, marker in state.Markers do
		if type(marker) == "table" and typeof(marker.Position) == "Vector3" then
			table.insert(out, {
				QuestId = marker.QuestId,
				Kind = MAP_KINDS[marker.Kind] or "Quest",
				QuestKind = marker.Kind,
				Objective = marker.Objective,
				Position = marker.Position,
				Radius = marker.Radius,
				ZoneId = marker.ZoneId,
				Label = marker.Label,
				Description = names[marker.QuestId],
				Tracked = tracked[marker.QuestId] == true or marker.Kind == "Available",
			})
		end
	end
	-- quests in progress: a silver "?" at their turn-in NPC (when that NPC is drawn)
	local view = getNpcView()
	if view and type(view.Position) == "function" and type(state.Indicators) == "table" then
		for npcId, kind in state.Indicators do
			if kind == "Active" then
				local ok, at = pcall(view.Position, npcId)
				local def = npcs and npcs.Get(npcId)
				if ok and typeof(at) == "Vector3" and def then
					table.insert(out, { Kind = "QuestActive", Position = at, Radius = 0, ZoneId = def.Zone, Label = def.Name, Tracked = true })
				end
			end
		end
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Tracker
----------------------------------------------------------------------------------------------------

local function buildTracker()
	tracker = UiKit.Create("Frame", {
		Name = "QuestTracker",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -18, 0.38, 0), -- under the minimap and its zone label
		Size = UDim2.fromOffset(290, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }) })
	UiKit.AutoScale(tracker, 820)
	-- Keep it clear of the minimap: 38% down is under the minimap on a monitor, but on a short (phone) screen the
	-- minimap reaches past that line and the two overlapped. Checked twice a second (cheap; the minimap can resize).
	task.spawn(function()
		local inset = game:GetService("GuiService"):GetGuiInset().Y
		while tracker and tracker.Parent do
			local playerGui = _player:FindFirstChildOfClass("PlayerGui")
			local mapGui = playerGui and playerGui:FindFirstChild("OnlineMinimap")
			local map = mapGui and mapGui:FindFirstChild("Minimap")
			-- AbsolutePosition is measured below the top-bar inset on every layer; a layer that ignores the inset
			-- starts its offsets `inset` higher, so `adjust` turns an absolute Y into this layer's offset
			local adjust = if gui.IgnoreGuiInset then inset else 0
			local want = UDim2.new(1, -18, 0.38, 0) -- a monitor: under the minimap and its zone label
			if map and map:IsA("GuiObject") and mapGui:IsA("ScreenGui") and mapGui.Enabled and map.Visible then
				local mapBottom = map.AbsolutePosition.Y + map.AbsoluteSize.Y
				if gui.AbsoluteSize.Y * 0.38 - adjust < mapBottom + 6 then
					-- a short (phone) screen: under the minimap is the item hotbar and the touch ability arc, so
					-- the tracker sits left of the minimap instead, below the top-left chips
					want = UDim2.new(0, math.floor(map.AbsolutePosition.X - 8), 0, math.floor(map.AbsolutePosition.Y + 78 + adjust))
				end
			end
			if tracker.Position ~= want then
				tracker.Position = want
			end
			task.wait(0.5)
		end
	end)
	local header = UiKit.Create("TextButton", {
		LayoutOrder = 0,
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundTransparency = 1,
		Text = "",
		Parent = tracker,
	})
	local headerLabel = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "QUESTS  <font color=\"#A89C88\">[L]</font>",
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = header,
	})
	UiKit.Create("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.2, Transparency = 0.4, Parent = headerLabel })
	header.Activated:Connect(function()
		QuestUi.ToggleLog()
	end)
	-- the breadcrumb trail toggle (QuestGuide)
	local trail = UiKit.Create("TextButton", {
		Name = "TrailToggle",
		Size = UDim2.fromOffset(92, 20),
		BackgroundColor3 = Color3.fromRGB(10, 8, 18),
		BackgroundTransparency = 0.45,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = GOLD,
		Text = "TRAIL: ON",
		ZIndex = 2,
		Parent = header,
	}, { UiKit.Corner(6) })
	trail.Activated:Connect(function()
		local g = getQuestGuide()
		if g and type(g.SetTrail) == "function" then
			local on = not g.TrailOn()
			g.SetTrail(on)
			trail.Text = if on then "TRAIL: ON" else "TRAIL: OFF"
			trail.TextColor3 = if on then GOLD else Theme.Subtext
			OnlineUi.Sound("ui_click")
		end
	end)
	trackerList = UiKit.Create("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = tracker,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }) })
end

local function shadowed(label: TextLabel): TextLabel
	UiKit.Create("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.2, Transparency = 0.35, Parent = label })
	return label
end

local function objectiveLine(objective: any): string
	local need = tonumber(objective.Need) or 1
	local count = if need > 1 then `  {tonumber(objective.Have) or 0}/{need}` else ""
	if objective.Done then
		return `<font color="#6EE678">◆ {OnlineUi.EscapeRich(tostring(objective.Text or ""))}{count}</font>`
	end
	return `◇ {OnlineUi.EscapeRich(tostring(objective.Text or ""))}<font color="#F0C45C">{count}</font>`
end

local refreshTrackerLater: () -> ()

local function guide(): any
	return getQuestGuide()
end

local function focusObjective(questId: string, index: number?)
	local g = guide()
	if g and type(g.Focus) == "function" then
		pcall(g.Focus, questId, index)
		OnlineUi.Sound("ui_click")
	end
	refreshTrackerLater()
end

local function distanceText(questId: string): string
	local g = guide()
	if not g or type(g.Distance) ~= "function" then
		return ""
	end
	local ok, studs, elsewhere = pcall(g.Distance, questId)
	if not ok then
		return ""
	end
	if type(elsewhere) == "string" then
		return `› {elsewhere}`
	end
	if type(studs) == "number" then
		return if studs < 8 then "here" else `{math.floor(studs + 0.5)} m`
	end
	return ""
end

local function updateDistances()
	for _, entry in distanceLabels do
		if entry.Label.Parent then
			entry.Label.Text = distanceText(entry.QuestId)
		end
	end
end

local function refreshTracker()
	for _, child in trackerList:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(distanceLabels)
	local g = guide()
	local focused = if g and type(g.FocusedQuest) == "function" then g.FocusedQuest() else nil
	local shown = 0
	for i, quest in activeList() do
		if not quest.Tracked then
			continue
		end
		shown += 1
		local isFocused = quest.Id == focused
		local block = UiKit.Create("TextButton", {
			Name = quest.Id,
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Color3.fromRGB(10, 8, 18),
			BackgroundTransparency = if isFocused then 0.3 else 0.45,
			AutoButtonColor = false,
			Text = "",
			Parent = trackerList,
		}, {
			UiKit.Corner(8),
		})
		local isMain = quest.Kind == "Main"
		if isFocused or isMain then
			UiKit.Stroke(kindColor(quest), if isMain then 1.4 else 1).Parent = block
		end
		-- the accent bar stays OUT of the list layout (a full-height child inside an auto-sized list would feed its
		-- own height back into the block and grow it without end); the text lives in `content`
		local bar = UiKit.Create("Frame", {
			Size = UDim2.fromOffset(3, 20),
			BackgroundColor3 = kindColor(quest),
			BorderSizePixel = 0,
			Parent = block,
		})
		local content = UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Parent = block,
		}, {
			UiKit.Create("UIPadding", {
				PaddingTop = UDim.new(0, 6),
				PaddingBottom = UDim.new(0, 7),
				PaddingLeft = UDim.new(0, 12),
				PaddingRight = UDim.new(0, 10),
			}),
			UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }),
		})
		-- the bar follows the text's height; AbsoluteSize is after the tracker's AutoScale, offsets before it
		content:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			local scale = math.max(tracker.AbsoluteSize.X / 290, 0.01)
			bar.Size = UDim2.fromOffset(3, content.AbsoluteSize.Y / scale)
		end)
		if isMain then
			shadowed(UiKit.Label({
				LayoutOrder = -1,
				Size = UDim2.new(1, 0, 0, 14),
				Text = `★ MAIN STORY  ·  ACT {ROMAN[tonumber(quest.Act) or 1] or tostring(quest.Act or "")}`,
				Font = Enum.Font.GothamBlack,
				TextSize = 11,
				TextColor3 = MAIN,
				TextTransparency = 0.15,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = content,
			}))
		end
		local titleRow = UiKit.Create("Frame", {
			LayoutOrder = 0,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Parent = content,
		})
		shadowed(UiKit.Label({
			Size = UDim2.new(1, -64, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			TextWrapped = true,
			Text = (if isFocused then "▼ " else "") .. tostring(quest.Name or quest.Id),
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = kindColor(quest),
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = titleRow,
		}))
		local distance = shadowed(UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromOffset(64, 18),
			Text = distanceText(quest.Id),
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = titleRow,
		}))
		table.insert(distanceLabels, { Label = distance, QuestId = quest.Id })
		local function objectiveButton(order: number, text: string, color: Color3, index: number?, rich: boolean)
			local button = UiKit.Create("TextButton", {
				LayoutOrder = order,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				BackgroundTransparency = 1,
				AutoButtonColor = false,
				Text = "",
				ZIndex = 3,
				Parent = content,
			})
			local label = shadowed(UiKit.Label({
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				TextWrapped = true,
				RichText = rich,
				Text = text,
				Font = Enum.Font.GothamMedium,
				TextSize = 13,
				TextColor3 = color,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 3,
				Parent = button,
			}))
			button.MouseEnter:Connect(function()
				label.TextTransparency = 0.25
			end)
			button.MouseLeave:Connect(function()
				label.TextTransparency = 0
			end)
			button.Activated:Connect(function()
				focusObjective(quest.Id, index)
			end)
		end
		if quest.Ready then
			objectiveButton(1, `✔ Return to {quest.TurnInName or "the quest giver"}`, GOOD, nil, false)
		else
			for j, objective in (if type(quest.Objectives) == "table" then quest.Objectives else {}) do
				objectiveButton(j, objectiveLine(objective), Theme.Text, j, true)
			end
		end
		block.MouseEnter:Connect(function()
			block.BackgroundTransparency = 0.25
		end)
		block.MouseLeave:Connect(function()
			block.BackgroundTransparency = if isFocused then 0.3 else 0.45
		end)
		block.Activated:Connect(function()
			selectedId = quest.Id
			QuestUi.ToggleLog(true)
		end)
	end
	-- the main story waiting on a level: pin where it goes next
	local hasMain = false
	for _, quest in activeList() do
		if quest.Kind == "Main" then
			hasMain = true
		end
	end
	local nextUp = storyState and storyState.Next
	if not hasMain and type(nextUp) == "table" then
		shown += 1
		local block = UiKit.Create("TextButton", {
			Name = "MainNext",
			LayoutOrder = 0,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Color3.fromRGB(10, 8, 18),
			BackgroundTransparency = 0.45,
			AutoButtonColor = false,
			Text = "",
			Parent = trackerList,
		}, {
			UiKit.Corner(8),
			UiKit.Stroke(MAIN, 1.4),
			UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 7), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 10) }),
			UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }),
		})
		shadowed(UiKit.Label({
			LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 14),
			Text = `★ MAIN STORY  ·  ACT {ROMAN[tonumber(nextUp.Act) or 1] or ""}`,
			Font = Enum.Font.GothamBlack, TextSize = 11, TextColor3 = MAIN, TextXAlignment = Enum.TextXAlignment.Left, Parent = block,
		}))
		shadowed(UiKit.Label({
			LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
			Text = tostring(nextUp.Name or ""), Font = Enum.Font.GothamBlack, TextSize = 15, TextColor3 = MAIN,
			TextXAlignment = Enum.TextXAlignment.Left, Parent = block,
		}))
		shadowed(UiKit.Label({
			LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
			Text = `◇ The next chapter opens at level {tonumber(nextUp.MinLevel) or 1}.`, Font = Enum.Font.GothamMedium, TextSize = 13,
			TextColor3 = Theme.Subtext, TextXAlignment = Enum.TextXAlignment.Left, Parent = block,
		}))
		block.Activated:Connect(function()
			logTab = "Story"
			QuestUi.ToggleLog(true)
		end)
	end
	tracker.Visible = OnlineClient.InWorld() and shown > 0
end

local trackerQueued = false
refreshTrackerLater = function()
	if trackerQueued then
		return
	end
	trackerQueued = true
	task.defer(function()
		trackerQueued = false
		refreshTracker()
	end)
end

local function flashTracker(questId: string)
	local block = trackerList:FindFirstChild(questId)
	if block and block:IsA("GuiObject") then
		block.BackgroundColor3 = Color3.fromRGB(90, 70, 20)
		TweenService:Create(block, TweenInfo.new(0.6), { BackgroundColor3 = Color3.fromRGB(10, 8, 18) }):Play()
	end
end

----------------------------------------------------------------------------------------------------
-- Log
----------------------------------------------------------------------------------------------------

local refreshLog: () -> ()

local function detailLabel(order: number, props: { [string]: any }): TextLabel
	props.LayoutOrder = order
	props.Size = props.Size or UDim2.new(1, 0, 0, 0)
	props.AutomaticSize = props.AutomaticSize or Enum.AutomaticSize.Y
	props.TextWrapped = true
	props.RichText = true
	props.TextXAlignment = Enum.TextXAlignment.Left
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextSize = props.TextSize or 14
	props.Parent = detail.Body
	return UiKit.Label(props)
end

local function buildLog()
	logWindow = OnlineUi.Window({
		Name = "QuestLog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(LOG_SIZE.X, LOG_SIZE.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(logWindow, 820, nil, UiKit.PhoneFloor)
	OnlineUi.Title(logWindow, "QUEST LOG")
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = "[ L ]",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = logWindow,
	})
	OnlineUi.CloseButton(logWindow, function()
		QuestUi.ToggleLog(false)
	end)
	-- QUESTS | STORY tabs (the main story's journal is StoryUi's pane)
	for i, tab in { "Quests", "Story" } do
		local button = UiKit.Create("TextButton", {
			Name = "Tab" .. tab,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, (i - 1.5) * 128, 0, 16),
			Size = UDim2.fromOffset(120, 26),
			BackgroundColor3 = OnlineUi.CellOff,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBlack,
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			Text = if tab == "Story" then "★ STORY" else "QUESTS",
			Parent = logWindow,
		}, { UiKit.Corner(6) })
		tabButtons[tab] = button
		button.Activated:Connect(function()
			if logTab ~= tab then
				logTab = tab
				OnlineUi.Sound("ui_click")
				refreshLog()
			end
		end)
	end
	listFrame = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(18, 58),
		Size = UDim2.new(0, 260, 1, -104),
		BackgroundColor3 = Color3.fromRGB(10, 9, 18),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = logWindow,
	}, {
		UiKit.Corner(8),
		UiKit.Padding(8),
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
	})
	local right = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(292, 58),
		Size = UDim2.new(1, -310, 1, -150),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = logWindow,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})
	detail.Body = right
	detail.Kicker = detailLabel(1, { TextSize = 12, Font = Enum.Font.GothamBold, TextColor3 = Theme.Subtext })
	detail.Name = detailLabel(2, { TextSize = 24, Font = Enum.Font.GothamBlack, TextColor3 = GOLD })
	detail.Summary = detailLabel(3, { TextSize = 15, TextColor3 = Theme.Subtext })
	detail.Step = detailLabel(4, { TextSize = 15, Font = Enum.Font.GothamBold, TextColor3 = Theme.Text })
	detail.Objectives = detailLabel(5, { TextSize = 15, TextColor3 = Theme.Text })
	detail.RewardsTitle = detailLabel(6, { TextSize = 13, Font = Enum.Font.GothamBlack, TextColor3 = GOLD, Text = "REWARDS" })
	detail.Rewards = detailLabel(7, { TextSize = 15, Font = Enum.Font.GothamBold, TextColor3 = Theme.Text })
	detail.Empty = UiKit.Label({
		Position = UDim2.fromOffset(292, 58),
		Size = UDim2.new(1, -310, 1, -150),
		Text = "No quests yet.\nTalk to the people of Helios' Rest: look for a gold ! over their heads.",
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 16,
		TextColor3 = Theme.Subtext,
		Visible = false,
		Parent = logWindow,
	})
	detail.Track = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 292, 1, -50),
		Size = UDim2.fromOffset(140, 38),
		Text = "TRACK",
		Parent = logWindow,
	}, true, function()
		if selectedId then
			OnlineClient.Send("TrackQuest", selectedId)
			OnlineUi.Sound("ui_click")
		end
	end)
	detail.Abandon = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 592, 1, -50),
		Size = UDim2.fromOffset(140, 38),
		Text = "ABANDON",
		Parent = logWindow,
	}, false, function()
		if not selectedId then
			return
		end
		if abandonArmed == selectedId then
			OnlineClient.Send("AbandonQuest", selectedId)
			abandonArmed = nil
			OnlineUi.Sound("ui_click")
		else
			abandonArmed = selectedId
			refreshLog()
		end
	end)
	detail.Guide = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 442, 1, -50),
		Size = UDim2.fromOffset(140, 38),
		Text = "GUIDE ME",
		Parent = logWindow,
	}, true, function()
		if selectedId then
			focusObjective(selectedId, nil)
			QuestUi.ToggleLog(false)
		end
	end)
	detail.Footer = UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -14),
		Size = UDim2.new(1, -40, 0, 18),
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = logWindow,
	})
end

local function listHeader(order: number, text: string, color: Color3)
	UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 22),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = listFrame,
	})
end

refreshLog = function()
	if not logWindow then
		return
	end
	for _, child in listFrame:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local quests = activeList()
	if selectedId and not findQuest(selectedId) then
		selectedId = nil
	end
	if not selectedId and quests[1] then
		selectedId = quests[1].Id
	end
	local order = 0
	local lastGroup = nil
	-- tabs
	for tab, button in tabButtons do
		local on = tab == logTab
		OnlineUi.Select(button, on)
		button.TextColor3 = if on then (if tab == "Story" then MAIN else GOLD) else Theme.Subtext
	end
	local storyUi = getStoryUi()
	if logTab == "Story" and storyUi and type(storyUi.MountPane) == "function" then
		if not storyPane then
			local ok, pane = pcall(storyUi.MountPane, logWindow)
			storyPane = if ok and typeof(pane) == "Instance" then pane :: Frame else nil
		end
	end
	local showStory = logTab == "Story" and storyPane ~= nil
	if storyPane then
		storyPane.Visible = showStory
		if showStory then
			pcall(storyUi.RefreshPane, storyState)
		end
	end
	listFrame.Visible = not showStory
	detail.Footer.Visible = not showStory
	if showStory then
		detail.Body.Visible = false
		detail.Empty.Visible = false
		detail.Track.Visible = false
		detail.Abandon.Visible = false
		detail.Guide.Visible = false
		return
	end
	for _, quest in quests do
		local group = if quest.Weekly then "WEEKLY CONTRACTS"
			elseif quest.Kind == "Bounty" then "BOUNTIES"
			elseif quest.Kind == "Main" then "★ MAIN STORY: " .. string.upper(tostring(quest.Chapter or ""))
			elseif quest.Kind == "Side" then "SIDE: " .. string.upper(tostring(quest.Line or "Side quests"))
			else "STORY: " .. string.upper(tostring(quest.Chapter or "The Dawn-Ember"))
		if group ~= lastGroup then
			lastGroup = group
			order += 1
			listHeader(order, group, kindColor(quest))
		end
		order += 1
		local selected = quest.Id == selectedId
		local row = UiKit.Create("TextButton", {
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, 40),
			BackgroundColor3 = if selected then OnlineUi.CellOn else OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = listFrame,
		}, { UiKit.Corner(6) })
		if selected then
			UiKit.Stroke(kindColor(quest), 1.5).Parent = row
		end
		UiKit.Label({
			Position = UDim2.fromOffset(10, 3),
			Size = UDim2.new(1, -50, 0, 20),
			Text = tostring(quest.Name or quest.Id),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = kindColor(quest),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(10, 21),
			Size = UDim2.new(1, -50, 0, 16),
			Text = if quest.Ready then "Ready to turn in" else `Level {tonumber(quest.Level) or 1}  ·  step {tonumber(quest.Step) or 1}/{tonumber(quest.Steps) or 1}`,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = if quest.Ready then GOOD else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(24, 24),
			Text = if quest.Tracked then "◉" else "○",
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = if quest.Tracked then GOLD else Theme.Subtext,
			Parent = row,
		})
		row.Activated:Connect(function()
			selectedId = quest.Id
			abandonArmed = nil
			refreshLog()
		end)
	end
	local quest = findQuest(selectedId)
	detail.Body.Visible = quest ~= nil
	detail.Empty.Visible = quest == nil
	local isMain = quest ~= nil and quest.Kind == "Main"
	detail.Track.Visible = quest ~= nil and not isMain -- the main story is always pinned
	detail.Abandon.Visible = quest ~= nil and not isMain
	detail.Guide.Visible = quest ~= nil
	if quest then
		local kindText = if quest.Weekly then "WEEKLY CONTRACT" elseif quest.Kind == "Bounty" then "DAILY BOUNTY" elseif quest.Kind == "Side" then "SIDE QUEST" elseif isMain then "★ MAIN STORY" else "STORY QUEST"
		local series = if type(quest.Chapter) == "string" then quest.Chapter elseif type(quest.Line) == "string" then quest.Line else nil
		detail.Kicker.Text = `{kindText}  ·  LEVEL {tonumber(quest.Level) or 1}` .. (if series then `  ·  {string.upper(series)}` else "")
		detail.Name.Text = OnlineUi.EscapeRich(tostring(quest.Name or ""))
		detail.Name.TextColor3 = kindColor(quest)
		detail.Summary.Text = OnlineUi.EscapeRich(tostring(quest.Summary or ""))
		if quest.Ready then
			detail.Step.Text = `<font color="#6EE678">✔ Done. Return to {OnlineUi.EscapeRich(tostring(quest.TurnInName or "the quest giver"))}.</font>`
			detail.Objectives.Text = ""
		else
			detail.Step.Text = `Step {tonumber(quest.Step) or 1} of {tonumber(quest.Steps) or 1}: {OnlineUi.EscapeRich(tostring(quest.StepText or ""))}`
			local lines = {}
			for _, objective in (if type(quest.Objectives) == "table" then quest.Objectives else {}) do
				table.insert(lines, objectiveLine(objective))
			end
			detail.Objectives.Text = table.concat(lines, "\n")
		end
		local rewards = rewardsText(quest.Rewards)
		detail.Rewards.Text = rewards
		detail.RewardsTitle.Visible = rewards ~= ""
		detail.Rewards.Visible = rewards ~= ""
		detail.Track.Text = if quest.Tracked then "UNTRACK" else "TRACK"
		detail.Abandon.Text = if abandonArmed == quest.Id then "SURE?" else "ABANDON"
		detail.Abandon.BackgroundColor3 = if abandonArmed == quest.Id then Theme.Bad else Theme.PanelLight
	end
	local done = if state and type(state.Done) == "table" then #state.Done else 0
	local bounties = state and state.Bounties
	local offered = if type(bounties) == "table" and type(bounties.Offered) == "table" then #bounties.Offered else 0
	local taken = if type(bounties) == "table" and type(bounties.Taken) == "table" then #bounties.Taken else 0
	detail.Footer.Text = `Story quests completed: <font color="{OnlineUi.Hex(GOLD)}">{done}</font>    ·    Today's bounties taken: <font color="#78DCC8">{taken}/{offered}</font> (new ones at sunrise, UTC)`
end

function QuestUi.ToggleLog(open: boolean?)
	if not logWindow then
		return
	end
	local want = if open == nil then not logWindow.Visible else open
	if want and not OnlineClient.InWorld() then
		want = false
	end
	if want == logWindow.Visible then
		if want then
			refreshLog()
		end
		return
	end
	abandonArmed = nil
	if want then
		refreshLog()
		logWindow.Visible = true
		local home = UDim2.fromScale(0.5, 0.5)
		logWindow.Position = home + UDim2.fromOffset(0, 30)
		TweenService:Create(logWindow, OnlineUi.POP, { Position = home }):Play()
		OnlineUi.Sound("ui_click")
	else
		logWindow.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Banners and the progress feed
----------------------------------------------------------------------------------------------------

local function buildBanner()
	banner = UiKit.Create("Frame", {
		Name = "QuestBanner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 96),
		Size = UDim2.fromOffset(560, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 2) }) })
	UiKit.AutoScale(banner, 820)
	bannerKicker = shadowed(UiKit.Label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 18),
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		Parent = banner,
	}))
	bannerName = shadowed(UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 36),
		Font = Enum.Font.GothamBlack,
		TextSize = 32,
		TextColor3 = GOLD,
		Parent = banner,
	}))
	bannerSub = shadowed(UiKit.Label({
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Theme.Text,
		Parent = banner,
	}))
	feed = UiKit.Create("Frame", {
		Name = "QuestFeed",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 190),
		Size = UDim2.fromOffset(420, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = gui,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 2) }) })
	UiKit.AutoScale(feed, 820)
end

local function showBanner(kicker: string, name: string, sub: string?, color: Color3?, seconds: number?)
	bannerToken += 1
	local token = bannerToken
	bannerKicker.Text = kicker
	bannerName.Text = name
	bannerName.TextColor3 = color or GOLD
	bannerSub.Text = sub or ""
	bannerSub.Visible = sub ~= nil and sub ~= ""
	banner.Visible = true
	for _, label in { bannerKicker, bannerName, bannerSub } do
		label.TextTransparency = 1
		TweenService:Create(label, OnlineUi.FADE, { TextTransparency = 0 }):Play()
	end
	banner.Position = UDim2.new(0.5, 0, 0, 80)
	TweenService:Create(banner, OnlineUi.POP, { Position = UDim2.new(0.5, 0, 0, 96) }):Play()
	task.delay(seconds or 3.5, function()
		if bannerToken ~= token then
			return
		end
		for _, label in { bannerKicker, bannerName, bannerSub } do
			TweenService:Create(label, OnlineUi.FADE, { TextTransparency = 1 }):Play()
		end
		task.delay(0.35, function()
			if bannerToken == token then
				banner.Visible = false
			end
		end)
	end)
end

local feedOrder = 0
local function pushFeed(text: string, color: Color3?)
	feedOrder += 1
	local label = shadowed(UiKit.Label({
		LayoutOrder = feedOrder,
		Size = UDim2.new(1, 0, 0, 20),
		RichText = true,
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = color or Theme.Text,
		Parent = feed,
	}))
	local labels = {}
	for _, child in feed:GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(labels, child)
		end
	end
	if #labels > 4 then
		table.sort(labels, function(a, b)
			return a.LayoutOrder < b.LayoutOrder
		end)
		labels[1]:Destroy()
	end
	task.delay(2.6, function()
		if label.Parent then
			local tween = TweenService:Create(label, OnlineUi.FADE, { TextTransparency = 1 })
			tween.Completed:Connect(function()
				label:Destroy()
			end)
			tween:Play()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Turn-in rewards summary, and the first-quest offer card (wave 4)
----------------------------------------------------------------------------------------------------

local rewardsPanel: Frame
local rewardsRefs: any = {}
local rewardsToken = 0

local function chips(parent: Instance, rewards: any, size: number): number
	local dialog = getDialogUi()
	if dialog and type(dialog.RewardChips) == "function" then
		local ok, count = pcall(dialog.RewardChips, parent, rewards, size)
		if ok and type(count) == "number" then
			return count
		end
	end
	return 0
end

buildRewards = function()
	rewardsPanel = OnlineUi.Window({
		Name = "QuestRewards",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 92),
		Size = UDim2.fromOffset(520, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(rewardsPanel, 820)
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0, 14), PaddingBottom = UDim.new(0, 16), PaddingLeft = UDim.new(0, 20), PaddingRight = UDim.new(0, 20),
		Parent = rewardsPanel,
	})
	UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = rewardsPanel })
	rewardsRefs.Kicker = UiKit.Label({ LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 16), Font = Enum.Font.GothamBlack, TextSize = 14, TextColor3 = GOOD, Parent = rewardsPanel })
	rewardsRefs.Name = UiKit.Label({
		LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
		Font = Enum.Font.GothamBlack, TextSize = 28, TextColor3 = GOLD, Parent = rewardsPanel,
	})
	rewardsRefs.Chips = UiKit.Create("Frame", {
		LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = rewardsPanel,
	})
	local shine = UiKit.Create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 236, 170)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 255, 255)),
		}),
		Offset = Vector2.new(-1, 0),
		Parent = rewardsRefs.Name,
	})
	rewardsRefs.Shine = shine
end

showRewards = function(kicker: string, name: string, rewards: any, color: Color3)
	rewardsToken += 1
	local token = rewardsToken
	rewardsRefs.Kicker.Text = kicker
	rewardsRefs.Name.Text = name
	rewardsRefs.Name.TextColor3 = color
	local count = chips(rewardsRefs.Chips, rewards, 30)
	rewardsRefs.Chips.Visible = count > 0
	if count == 0 then
		-- no chips module: the text summary
		showBanner(kicker, name, rewardsText(rewards), color, 5)
	end
	rewardsPanel.Visible = count > 0
	rewardsPanel.Position = UDim2.new(0.5, 0, 0, 60)
	TweenService:Create(rewardsPanel, OnlineUi.POP, { Position = UDim2.new(0.5, 0, 0, 92) }):Play()
	rewardsRefs.Shine.Offset = Vector2.new(-1, 0)
	TweenService:Create(rewardsRefs.Shine, TweenInfo.new(1.1, Enum.EasingStyle.Quad), { Offset = Vector2.new(1, 0) }):Play()
	-- the chips pop in one after another
	local i = 0
	for _, chip in rewardsRefs.Chips:GetChildren() do
		if chip:IsA("GuiObject") then
			i += 1
			local stroke = chip:FindFirstChildOfClass("UIStroke")
			chip.BackgroundTransparency = 1
			task.delay(0.15 + i * 0.12, function()
				if rewardsToken == token then
					TweenService:Create(chip, OnlineUi.FADE, { BackgroundTransparency = 0.25 }):Play()
					if stroke then
						stroke.Thickness = 3
						TweenService:Create(stroke, TweenInfo.new(0.4), { Thickness = 1 }):Play()
					end
					OnlineUi.Sound("obol_pickup")
				end
			end)
		end
	end
	OnlineUi.Sound("reward_spawn")
	OnlineUi.Sound("boon_pickup")
	task.delay(6, function()
		if rewardsToken == token then
			rewardsPanel.Visible = false
		end
	end)
end

-- The first quest, offered on the first entry into the world: accept or decline right here.
showOffer = function(data: any)
	local quest = data.Quest
	if type(quest) ~= "table" or gui:FindFirstChild("QuestOffer") then
		return
	end
	local card = OnlineUi.Window({
		Name = "QuestOffer",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.48),
		Size = UDim2.fromOffset(520, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = gui,
	})
	UiKit.AutoScale(card, 820)
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0, 18), PaddingBottom = UDim.new(0, 18), PaddingLeft = UDim.new(0, 22), PaddingRight = UDim.new(0, 22),
		Parent = card,
	})
	UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8), Parent = card })
	local function label(order: number, props: { [string]: any }): TextLabel
		props.LayoutOrder = order
		props.Size = props.Size or UDim2.new(1, 0, 0, 0)
		props.AutomaticSize = Enum.AutomaticSize.Y
		props.TextWrapped = true
		props.RichText = true
		props.TextXAlignment = Enum.TextXAlignment.Left
		props.Parent = card
		return UiKit.Label(props)
	end
	label(1, { Text = `A NEW QUEST  ·  FROM {string.upper(tostring(data.From or "the town"))}`, Font = Enum.Font.GothamBlack, TextSize = 13, TextColor3 = Theme.Subtext })
	label(2, { Text = OnlineUi.EscapeRich(tostring(quest.Name or "")), Font = Enum.Font.GothamBlack, TextSize = 26, TextColor3 = GOLD })
	local story = {}
	for _, line in (if type(data.Lines) == "table" then data.Lines else {}) do
		if type(line) == "string" then
			table.insert(story, `<i>"{OnlineUi.EscapeRich(line)}"</i>`)
		end
	end
	if #story > 0 then
		label(3, { Text = table.concat(story, "\n"), Font = Enum.Font.GothamMedium, TextSize = 15, TextColor3 = Theme.Text })
	end
	local objectives = {}
	for _, objective in (if type(quest.Objectives) == "table" then quest.Objectives else {}) do
		table.insert(objectives, objectiveLine(objective))
	end
	label(4, { Text = '<font color="#A89C88">OBJECTIVES</font>\n' .. table.concat(objectives, "\n"), Font = Enum.Font.GothamMedium, TextSize = 15, TextColor3 = Theme.Text })
	label(5, { Text = "REWARDS", Font = Enum.Font.GothamBlack, TextSize = 13, TextColor3 = GOLD })
	local chipFrame = UiKit.Create("Frame", { LayoutOrder = 6, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = card })
	chips(chipFrame, quest.Rewards, 24)
	local buttons = UiKit.Create("Frame", { LayoutOrder = 7, Size = UDim2.new(1, 0, 0, 44), BackgroundTransparency = 1, Parent = card })
	local function finish()
		card:Destroy()
		local g = getQuestGuide()
		if g and type(g.StartTips) == "function" and data.FirstTime then
			task.delay(1, function()
				pcall(g.StartTips)
			end)
		end
	end
	OnlineUi.Button({
		Position = UDim2.fromOffset(0, 4),
		Size = UDim2.fromOffset(200, 40),
		Text = "ACCEPT",
		Parent = buttons,
	}, true, function()
		OnlineClient.Send("AcceptOffer", quest.Id)
		OnlineUi.Sound("ui_click")
		finish()
	end)
	OnlineUi.Button({
		Position = UDim2.fromOffset(212, 4),
		Size = UDim2.fromOffset(140, 40),
		Text = "DECLINE",
		Parent = buttons,
	}, false, function()
		OnlineClient.Send("DeclineOffer")
		OnlineUi.Sound("ui_click")
		finish()
	end)
	card.Position = UDim2.fromScale(0.5, 0.52)
	TweenService:Create(card, OnlineUi.POP, { Position = UDim2.fromScale(0.5, 0.48) }):Play()
	OnlineUi.Sound("ui_aspect")
end

local function onUpdate(data: any)
	if type(data) ~= "table" then
		return
	end
	local name = tostring(data.Name or "")
	local color = if data.Kind == "Bounty" then BOUNTY elseif data.Kind == "Main" then MAIN else GOLD
	local event = data.Event
	if event == "Accepted" then
		local sub = nil
		if type(data.Quest) == "table" and type(data.Quest.Objectives) == "table" then
			local lines = {}
			for _, objective in data.Quest.Objectives do
				table.insert(lines, objectiveLine(objective))
			end
			sub = table.concat(lines, "\n")
		end
		showBanner(if data.Weekly then "WEEKLY CONTRACT ACCEPTED" elseif data.Kind == "Bounty" then "BOUNTY ACCEPTED" elseif data.Kind == "Main" then "★ MAIN STORY" else "QUEST ACCEPTED", name, sub, color)
		OnlineUi.Sound("ui_click")
		-- the newest quest is the one to guide toward (once QuestService's markers for it arrive)
		local questId = data.Id
		task.delay(0.6, function()
			local g = getQuestGuide()
			if g and type(g.Focus) == "function" and findQuest(questId) then
				pcall(g.Focus, questId, nil)
				refreshTrackerLater()
			end
		end)
	elseif event == "Progress" or event == "Collected" or event == "Interacted" then
		local need = tonumber(data.Need)
		local have = tonumber(data.Have)
		local text = if event == "Collected" and data.Item then `+1 {OnlineUi.EscapeRich(tostring(data.Item))}` else OnlineUi.EscapeRich(tostring(data.Text or ""))
		if need and have and need > 1 then
			text ..= `  <font color="#F0C45C">{have}/{need}</font>`
		end
		local done = need ~= nil and have ~= nil and have >= need
		pushFeed(if done then `<font color="#6EE678">✔</font> ` .. text else text, if event == "Collected" then Color3.fromRGB(255, 214, 140) else nil)
		if done then
			OnlineUi.Sound("obol_pickup")
		end
		flashTracker(data.Id)
	elseif event == "StepDone" then
		showBanner("STEP COMPLETE", name, OnlineUi.EscapeRich(tostring(data.Text or "")), color, 3)
	elseif event == "Ready" then
		showBanner("QUEST READY", name, `<font color="#6EE678">{OnlineUi.EscapeRich(tostring(data.Text or ""))}</font>`, color, 3.5)
		OnlineUi.Sound("obol_pickup")
	elseif event == "Completed" then
		showRewards(if data.Weekly then "WEEKLY CONTRACT COMPLETE" elseif data.Kind == "Bounty" then "BOUNTY COMPLETE" elseif data.Kind == "Main" then "★ STORY COMPLETE" else "QUEST COMPLETE", name, data.Rewards, color)
	elseif event == "Abandoned" then
		pushFeed(`Abandoned: {OnlineUi.EscapeRich(name)}`, Theme.Subtext)
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function onQuests(data: any)
	state = data
	-- the "!" / "?" over heads: QuestMarkers (wave 4) when it runs, else NpcView's own marks
	local markers = getQuestMarkers()
	local view = getNpcView()
	if markers and type(markers.SetIndicators) == "function" and pcall(markers.SetIndicators, data.Indicators) then
		if view and type(view.SetIndicators) == "function" then
			pcall(view.SetIndicators, {})
		end
	elseif view and type(view.SetIndicators) == "function" then
		pcall(view.SetIndicators, data.Indicators)
	end
	refreshTracker()
	if logWindow and logWindow.Visible then
		refreshLog()
	end
	QuestUi.Changed:Fire()
end

function QuestUi.Start()
	gui = OnlineUi.Gui("OnlineQuests", 33)
	buildTracker()
	buildLog()
	buildBanner()
	buildRewards()
	local g = getQuestGuide()
	if g and type(g.Start) == "function" then
		local ok, err = pcall(g.Start)
		if not ok then
			warn(`[QuestUi] QuestGuide.Start failed: {err}`)
		end
	end
	task.spawn(function()
		while true do
			task.wait(0.5)
			if tracker.Visible then
				pcall(updateDistances)
			end
		end
	end)
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Quests" and type(data) == "table" then
			onQuests(data)
		elseif kind == "QuestOffer" and type(data) == "table" then
			-- wait for the daily reward popup (Fanfare) to be dismissed, so the two cards never stack
			task.spawn(function()
				task.wait(0.5)
				local deadline = os.clock() + 120
				while os.clock() < deadline do
					local fan = _player.PlayerGui:FindFirstChild("OnlineFanfare")
					local daily = fan and fan:FindFirstChild("DailyReward", true)
					if not (daily and daily:IsA("GuiObject") and daily.Visible) then
						break
					end
					task.wait(0.25)
				end
				task.wait(0.4)
				showOffer(data)
			end)
		elseif kind == "QuestUpdate" then
			onUpdate(data)
		elseif kind == "Story" and type(data) == "table" then
			storyState = data
			refreshTrackerLater()
			if logWindow and logWindow.Visible and logTab == "Story" then
				refreshLog()
			end
		elseif kind == "InWorld" then
			if data ~= true then
				QuestUi.ToggleLog(false)
			end
			refreshTracker()
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Quests", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			QuestUi.ToggleLog()
		end
	end)
	-- (QuestService publishes "Quests" whenever the player enters the world and on every change)
end

return QuestUi
