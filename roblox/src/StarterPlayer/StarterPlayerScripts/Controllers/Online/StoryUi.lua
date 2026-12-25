-- Pantheon Online main story UI (ONLINE.md "Main Story"): the journal's STORY tab, the chapter-complete fanfare and
-- the story barks.
--  * STORY tab (QuestUi's log mounts it with StoryUi.MountPane(logWindow) and refreshes it with RefreshPane(state)):
--    the eight acts on the left (◆ done, ★ current, ◇ locked); on the right the chosen act's blurb, each finished
--    quest's recap, the current quest with its summary, the choices made and the Codex pages earned.
--  * "StoryChapter" { Act, Numeral, Title, Codex, Next }: a full-width chapter banner ("ACT I COMPLETE"), a fanfare
--    and the Codex page earned, then the next act and the level it opens at.
--  * "StoryBark" { Npc?, Name, Text }: a subtitle line at the bottom of the screen (and a bubble over the NPC).
--  * Reads OnlineEvent "Story" (StoryService) and "Quests" (QuestService) for the current quest's progress.
--   StoryUi.Start(), StoryUi.MountPane(parent) -> Frame, StoryUi.RefreshPane(state?), StoryUi.Get() -> state

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Story: any = nil
do
	local ok, result = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Story"))
	end)
	Story = if ok then result else nil
end

local StoryUi = {}

local _player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local MAIN = Color3.fromRGB(255, 176, 56)
local DONE = Color3.fromRGB(110, 230, 120)
local MUTED = Color3.fromRGB(120, 116, 136)

local state: any = nil
local quests: any = nil
local selectedAct: number? = nil

local pane: Frame? = nil
local actList: ScrollingFrame
local body: ScrollingFrame

local gui: ScreenGui
local chapter: Frame
local chapterKicker: TextLabel
local chapterTitle: TextLabel
local chapterSub: TextLabel
local bark: TextLabel
local barkToken = 0

local function online(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

function StoryUi.Get(): any
	return state
end

----------------------------------------------------------------------------------------------------
-- The STORY tab
----------------------------------------------------------------------------------------------------

local function doneSet(): { [string]: boolean }
	local out = {}
	for _, id in (if state and type(state.Done) == "table" then state.Done else {}) do
		out[id] = true
	end
	return out
end

local function activeQuest(): any
	for _, quest in (if quests and type(quests.Active) == "table" then quests.Active else {}) do
		if quest.Kind == "Main" then
			return quest
		end
	end
	return nil
end

local function currentAct(): number
	if not Story then
		return 1
	end
	local done = doneSet()
	local nextDef = Story.Next(done)
	return if nextDef then nextDef.Act else #Story.Acts
end

local function label(parent: Instance, order: number, props: { [string]: any }): TextLabel
	local base = {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = parent,
	}
	for k, v in props do
		base[k] = v
	end
	return UiKit.Label(base)
end

function StoryUi.MountPane(parent: Instance): Frame
	if pane then
		return pane
	end
	local root = UiKit.Create("Frame", {
		Name = "StoryPane",
		Position = UDim2.fromOffset(18, 58),
		Size = UDim2.new(1, -36, 1, -76),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = parent,
	})
	actList = UiKit.Create("ScrollingFrame", {
		Size = UDim2.new(0, 250, 1, 0),
		BackgroundColor3 = Color3.fromRGB(10, 9, 18),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = root,
	}, {
		UiKit.Corner(8),
		UiKit.Padding(8),
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
	})
	body = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(266, 0),
		Size = UDim2.new(1, -266, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = root,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})
	pane = root
	return root
end

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

function StoryUi.RefreshPane(newState: any?)
	if newState ~= nil then
		state = newState
	end
	if not pane or not Story then
		return
	end
	clear(actList)
	clear(body)
	local done = doneSet()
	local acts = if state and type(state.Acts) == "table" then state.Acts else {}
	local current = currentAct()
	local act = selectedAct or current
	if act > current then
		act = current
	end
	label(actList, 0, {
		Text = "THE SHATTERED PANTHEON", Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = MAIN,
	})
	for _, a in Story.Acts do
		local finished = acts[tostring(a.N)] == true
		local open = a.N <= current
		local selected = a.N == act
		local row = UiKit.Create("TextButton", {
			LayoutOrder = a.N,
			Size = UDim2.new(1, 0, 0, 44),
			BackgroundColor3 = if selected then OnlineUi.CellOn else OnlineUi.CellOff,
			AutoButtonColor = false,
			Text = "",
			Parent = actList,
		}, { UiKit.Corner(6) })
		if selected then
			UiKit.Stroke(MAIN, 1.5).Parent = row
		end
		local mark = if finished then "◆" elseif open then "★" else "◇"
		UiKit.Label({
			Position = UDim2.fromOffset(10, 4),
			Size = UDim2.new(1, -40, 0, 18),
			Text = `ACT {a.Numeral}`,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = if open then MAIN else MUTED,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(10, 21),
			Size = UDim2.new(1, -40, 0, 18),
			Text = if open then a.Title else "???",
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = if open then Theme.Text else MUTED,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(22, 22),
			Text = mark,
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = if finished then DONE elseif open then MAIN else MUTED,
			Parent = row,
		})
		if open then
			row.Activated:Connect(function()
				selectedAct = a.N
				OnlineUi.Sound("ui_click")
				StoryUi.RefreshPane()
			end)
		end
	end

	-- the chosen act
	local a = Story.Acts[act]
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	label(body, nextOrder(), {
		Text = `ACT {a.Numeral}  ·  {string.upper(a.Zone)}  ·  LEVEL {a.Levels[1]}-{a.Levels[2]}`,
		Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Theme.Subtext,
	})
	label(body, nextOrder(), { Text = OnlineUi.EscapeRich(a.Title), Font = Enum.Font.GothamBlack, TextSize = 24, TextColor3 = MAIN })
	label(body, nextOrder(), { Text = `<i>{OnlineUi.EscapeRich(a.Blurb)}</i>`, TextColor3 = Theme.Subtext, TextSize = 14 })
	local active = activeQuest()
	for _, id in a.Quests do
		local def = Story.Quests[id]
		if done[id] then
			label(body, nextOrder(), {
				Text = `<font color="{OnlineUi.Hex(DONE)}">◆</font> <b>{OnlineUi.EscapeRich(def.Name)}</b>\n<font color="#C9C2B4">{OnlineUi.EscapeRich(def.Recap or def.Summary or "")}</font>`,
			})
		elseif active and active.Id == id then
			local lines = { `<font color="{OnlineUi.Hex(MAIN)}">★</font> <b><font color="{OnlineUi.Hex(MAIN)}">{OnlineUi.EscapeRich(def.Name)}</font></b>`, OnlineUi.EscapeRich(def.Summary or "") }
			if active.Ready then
				table.insert(lines, `<font color="#6EE678">◆ Return to {OnlineUi.EscapeRich(tostring(active.TurnInName or "the quest giver"))}.</font>`)
			else
				for _, objective in (if type(active.Objectives) == "table" then active.Objectives else {}) do
					local need = tonumber(objective.Need) or 1
					local count = if need > 1 then `  {tonumber(objective.Have) or 0}/{need}` else ""
					local color = if objective.Done then "#6EE678" else "#F0EADE"
					table.insert(lines, `<font color="{color}">{if objective.Done then "◆" else "◇"} {OnlineUi.EscapeRich(tostring(objective.Text or ""))}{count}</font>`)
				end
			end
			label(body, nextOrder(), { Text = table.concat(lines, "\n") })
		elseif state and type(state.Next) == "table" and state.Next.Id == id then
			label(body, nextOrder(), {
				Text = `<font color="{OnlineUi.Hex(MAIN)}">◇</font> <b>{OnlineUi.EscapeRich(def.Name)}</b>  <font color="#A89C88">opens at level {def.MinLevel or 1}</font>`,
			})
		else
			label(body, nextOrder(), { Text = `<font color="#6E6A80">◇ ???</font>` })
		end
	end
	-- choices made in this act
	local choices = if state and type(state.Choices) == "table" then state.Choices else {}
	local made = {}
	for _, id in a.Quests do
		local def = Story.Quests[id]
		for _, step in def.Steps do
			for _, objective in step.Objectives do
				if objective.Type == "Choice" and type(objective.Key) == "string" and choices[objective.Key] then
					for _, option in objective.Options do
						if option.Id == choices[objective.Key] then
							table.insert(made, `◆ {OnlineUi.EscapeRich(option.Text)}`)
						end
					end
				end
			end
		end
	end
	if #made > 0 then
		label(body, nextOrder(), { Text = "YOUR WORDS", Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = GOLD })
		label(body, nextOrder(), { Text = table.concat(made, "\n"), TextColor3 = Theme.Subtext })
	end
	-- Codex pages of this act
	local codex = {}
	for _, id in (if state and type(state.Codex) == "table" then state.Codex else {}) do
		codex[id] = true
	end
	local pages = {}
	for id, page in Story.Codex do
		if page.Act == act and codex[id] then
			table.insert(pages, page)
		end
	end
	table.sort(pages, function(x, y)
		return x.Title < y.Title
	end)
	if #pages > 0 then
		label(body, nextOrder(), { Text = "CODEX", Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = GOLD })
		for _, page in pages do
			label(body, nextOrder(), {
				Text = `<b><font color="{OnlineUi.Hex(GOLD)}">★ {OnlineUi.EscapeRich(page.Title)}</font></b>\n<font color="#C9C2B4">{OnlineUi.EscapeRich(page.Text)}</font>`,
				TextSize = 13,
			})
		end
	end
	if state and state.Finished then
		label(body, nextOrder(), {
			Text = `<b><font color="{OnlineUi.Hex(MAIN)}">The story so far is told.</font></b> The Pantheon burns again, and below the broken Halls, Tartarus stirs. To be continued.`,
		})
	end
end

----------------------------------------------------------------------------------------------------
-- Chapter fanfare and barks
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("OnlineStory", 47)
	chapter = UiKit.Create("Frame", {
		Name = "Chapter",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 0, 0, 190),
		BackgroundColor3 = Color3.fromRGB(8, 4, 14),
		BackgroundTransparency = 0,
		Visible = false,
		Parent = gui,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.35), NumberSequenceKeypoint.new(0.75, 0.35), NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	local inner = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(900, 190),
		BackgroundTransparency = 1, Parent = chapter,
	})
	UiKit.AutoScale(inner, 960)
	chapterKicker = UiKit.Label({
		Position = UDim2.fromOffset(0, 18), Size = UDim2.new(1, 0, 0, 26), Text = "", Font = Enum.Font.GothamBlack, TextSize = 20,
		TextColor3 = MAIN, Parent = inner,
	})
	chapterTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 48), Size = UDim2.new(1, 0, 0, 64), Text = "", Font = Enum.Font.GothamBlack, TextSize = 50,
		TextColor3 = Color3.fromRGB(255, 244, 220), Parent = inner,
	})
	UiKit.Create("UIStroke", { Color = Color3.fromRGB(60, 30, 0), Thickness = 2, Parent = chapterTitle })
	chapterSub = UiKit.Label({
		Position = UDim2.fromOffset(40, 118), Size = UDim2.new(1, -80, 0, 56), Text = "", TextWrapped = true, RichText = true,
		Font = Enum.Font.GothamMedium, TextSize = 17, TextColor3 = Color3.fromRGB(230, 222, 206), Parent = inner,
	})
	bark = UiKit.Label({
		Name = "Bark",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(760, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 17,
		TextColor3 = Color3.fromRGB(245, 238, 225),
		Text = "",
		Visible = false,
		Parent = gui,
	})
	UiKit.Create("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.6, Transparency = 0.15, Parent = bark })
	OnlineUi.PassThrough(gui)
end

local function showChapter(data: any)
	if type(data) ~= "table" then
		return
	end
	-- wait out a playing cutscene (the boss falls, then the chapter closes)
	local cutscene = online("Cutscene")
	local deadline = os.clock() + 40
	while cutscene and cutscene.IsPlaying() and os.clock() < deadline do
		task.wait(0.25)
	end
	chapterKicker.Text = `ACT {tostring(data.Numeral or "")} COMPLETE`
	chapterTitle.Text = string.upper(tostring(data.Title or ""))
	local sub = {}
	if type(data.Codex) == "table" then
		table.insert(sub, `<font color="{OnlineUi.Hex(GOLD)}">★ Codex: {OnlineUi.EscapeRich(tostring(data.Codex.Title or ""))}</font>`)
	end
	if type(data.Next) == "table" then
		table.insert(sub, `Next: Act {tostring(data.Next.Numeral)}, {OnlineUi.EscapeRich(tostring(data.Next.Title))} (level {tostring(data.Next.Level or "")})`)
	else
		table.insert(sub, "The Halls of Erebus await.")
	end
	chapterSub.Text = table.concat(sub, "\n")
	chapter.Visible = true
	chapter.Size = UDim2.new(1, 0, 0, 0)
	for _, l in { chapterKicker, chapterTitle, chapterSub } do
		l.TextTransparency = 1
		TweenService:Create(l, TweenInfo.new(0.8), { TextTransparency = 0 }):Play()
	end
	TweenService:Create(chapter, OnlineUi.POP, { Size = UDim2.new(1, 0, 0, 190) }):Play()
	OnlineUi.Sound("victory")
	task.delay(0.4, OnlineUi.Sound, "ui_aspect")
	task.wait(6)
	for _, l in { chapterKicker, chapterTitle, chapterSub } do
		TweenService:Create(l, TweenInfo.new(0.7), { TextTransparency = 1 }):Play()
	end
	task.wait(0.7)
	chapter.Visible = false
end

local function showBark(data: any)
	if type(data) ~= "table" or type(data.Text) ~= "string" then
		return
	end
	barkToken += 1
	local my = barkToken
	local name = tostring(data.Name or "")
	bark.Text = if name ~= "" then `<font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(name)}:</font> {OnlineUi.EscapeRich(data.Text)}` else `<i>{OnlineUi.EscapeRich(data.Text)}</i>`
	bark.Visible = true
	bark.TextTransparency = 0
	if type(data.Npc) == "string" then
		local view = online("NpcView")
		if view and type(view.Say) == "function" then
			pcall(view.Say, data.Npc, data.Text, 5)
		end
	end
	task.delay(5, function()
		if barkToken == my then
			TweenService:Create(bark, TweenInfo.new(0.6), { TextTransparency = 1 }):Play()
			task.delay(0.6, function()
				if barkToken == my then
					bark.Visible = false
				end
			end)
		end
	end)
end

function StoryUi.Start()
	build()
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Story" and type(data) == "table" then
			state = data
			if pane and pane.Visible then
				StoryUi.RefreshPane()
			end
		elseif kind == "Quests" and type(data) == "table" then
			quests = data
		elseif kind == "StoryChapter" then
			task.spawn(showChapter, data)
		elseif kind == "StoryBark" then
			showBark(data)
		end
	end)
	OnlineClient.Send("StoryGet")
end

return StoryUi
