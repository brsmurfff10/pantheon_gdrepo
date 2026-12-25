-- Pantheon Online talents window (roblox/ONLINE.md "Talents and specializations"): T in the world (Keybinds
-- "Talents"), or TALENTS in the abilities window's class panel.
--  * Header: the class (glyph in its colour) and specialization, points available / spent, RESPEC (asks to confirm;
--    the gold price, free in Studio; the server wants you at the Oracle in a town).
--  * Three class branches side by side, five tiers each (the points a tier needs in its branch are shown on its row),
--    capstone at the bottom; a 4th column is the specialization: at level 30 two cards to pick from, then that
--    spec's own branch and its passive package (CHANGE goes back to the cards; switching costs a respec).
--  * Nodes: glyph + rank. Gold = full rank, class colour = partly learned, bright = learnable now, dim = locked,
--    "Later" = an ability that isn't in the game yet. Prerequisite lines join a node to the one it builds on.
--    Click learns a rank (TalentLearn), right-click unlearns one (TalentUnlearn: at the Oracle, for gold).
--    Hover: tooltip with the current rank's effect, the next rank's, and what is still missing.
-- Reads OnlineEvent "Talents" (TalentService); sends GetTalents / TalentLearn / TalentUnlearn / TalentRespec /
-- TalentSpec. The rules for what can be learned are Shared/Online/Talents', the same the server checks.
--  * BUILDS strip under the header (ONLINE.md "Wave 9" Stream B, Online/BuildService): the saved build slots (3, a 4th at
--    level 40, a 5th at 60). Click a slot to select it (hover: what it holds); LOAD swaps it in (free, out of combat;
--    the server says what it had to leave out); SAVE stores the current abilities, runes, talents and spec in it
--    (asks to confirm over a saved build; the name box names it); Enter in the name box renames the selected build;
--    right-click a saved slot twice clears it. Reads OnlineEvent "Builds"; sends GetBuilds / BuildSave / BuildLoad /
--    BuildRename / BuildClear.
--   TalentsUi.Start()   TalentsUi.Toggle(open?)   TalentsUi.Get() -> the latest "Talents" payload
--   TalentsUi.Builds() -> the latest "Builds" payload

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Talents = require(OnlineShared:WaitForChild("Talents")) :: any
local Classes = require(OnlineShared:WaitForChild("Classes")) :: any
local Codex = require(OnlineShared:WaitForChild("Codex")) :: any
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local TalentsUi = {}

local _player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local LOCKED = OnlineUi.Muted
local BAD = Color3.fromRGB(255, 110, 95)
local GOOD = Color3.fromRGB(110, 230, 120)
local WINDOW = Vector2.new(1080, 684)
local BODY_TOP = 132
local STRIP_TOP = 96 -- the BUILDS strip (saved builds, ONLINE.md "Wave 9" Stream B)
local GAP = 12
local NODE = 50
local COL_SPACING = 66

local gui: ScreenGui
local window: Frame
local body: Frame
local classBadge: Frame
local classGlyph: TextLabel
local classLabel: TextLabel
local pointsLabel: TextLabel
local respecButton: TextButton
local footnote: TextLabel
local tooltip: Frame
local tooltipText: TextLabel

local data: any = nil
local builds: any = nil -- the latest "Builds" payload
local buildStrip: Frame
local buildButtons: { TextButton } = {}
local buildName: TextBox
local buildSave: TextButton
local buildLoad: TextButton
local selectedBuild = 1
local saveArmedUntil = 0
local clearArmed: { index: number, expires: number }? = nil
local hoveredBuild: number? = nil
local hoveredId: string? = nil
local specPicking = false
local respecArmedUntil = 0
local started = false

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function classColor(classId: any): Color3
	local def = Classes.Get(classId)
	return if def then def.Color else GOLD
end

local function nodesOf(): { [string]: number }
	return if data and type(data.Nodes) == "table" then data.Nodes else {}
end

local function specOf(): string?
	return if data and typeof(data.Spec) == "string" then data.Spec else nil
end

local function canLearn(nodeId: string): (boolean, string?)
	if not data then
		return false, "Unknown"
	end
	return Talents.CanLearn(data.Class, nodesOf(), specOf(), nodeId, data.Level, data.Bonus)
end

local function gold(n: any): string
	return OnlineUi.Commas(math.floor(tonumber(n) or 0))
end

local function costText(n: any): string
	if data and data.Free then
		return "free in Studio"
	end
	return `{gold(n)} gold`
end

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		child:Destroy()
	end
end

----------------------------------------------------------------------------------------------------
-- Tooltip
----------------------------------------------------------------------------------------------------

local function hideTooltip()
	if tooltip then
		tooltip.Visible = false
	end
end

local function placeTooltip()
	if not tooltip or not tooltip.Visible then
		return
	end
	local mouse = UserInputService:GetMouseLocation()
	local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1920, 1080)
	local size = tooltip.AbsoluteSize
	local x = mouse.X + 18
	local y = mouse.Y + 12
	if x + size.X > view.X - 8 then
		x = mouse.X - size.X - 18
	end
	if y + size.Y > view.Y - 8 then
		y = view.Y - size.Y - 8
	end
	tooltip.Position = UDim2.fromOffset(math.max(x, 8), math.max(y, 8))
end

local function line(text: string, color: Color3?): string
	local hex = OnlineUi.Hex(color or Theme.Text)
	return `<font color="#{hex}">{OnlineUi.EscapeRich(text)}</font>`
end

local function showTooltip(nodeId: string)
	local node = Talents.Get(nodeId)
	if not node or not data then
		hideTooltip()
		return
	end
	local rank = nodesOf()[nodeId] or 0
	local color = classColor(node.Class)
	local parts = {}
	table.insert(parts, `<font size="17" color="#{OnlineUi.Hex(color)}"><b>{OnlineUi.EscapeRich(node.Name)}</b></font>`)
	local kind = if node.Capstone then "Capstone" elseif node.Spec then "Specialization talent" else "Talent"
	table.insert(parts, line(`{kind}  ·  Rank {rank} / {node.MaxRank}`, Theme.Subtext))
	if rank > 0 then
		table.insert(parts, "")
		table.insert(parts, line("CURRENT", GOLD))
		for _, text in Talents.DescribeNode(node, rank) do
			table.insert(parts, line(text))
		end
	end
	if rank < node.MaxRank then
		table.insert(parts, "")
		table.insert(parts, line(if rank > 0 then "NEXT RANK" else "LEARN", GOLD))
		for _, text in Talents.DescribeNode(node, rank + 1) do
			table.insert(parts, line(text, if rank > 0 then Theme.Subtext else Theme.Text))
		end
	end
	-- what's missing
	local ok, reason = canLearn(nodeId)
	if not ok and reason ~= "MaxRank" then
		table.insert(parts, "")
		if reason == "Tier" then
			local branch = Talents.GetBranch(node.Branch)
			local need = Talents.GateOf(node)
			local have = Talents.BranchSpent(nodesOf(), node.Branch, node.Tier)
			table.insert(parts, line(`Needs {need} points in {branch and branch.Name or "this branch"} on lower tiers ({have} / {need})`, BAD))
		elseif reason == "Requires" then
			local req = Talents.Get(node.Requires)
			table.insert(parts, line(`Needs {req and req.Name or "?"} at full rank`, BAD))
		elseif reason == "Later" then
			table.insert(parts, line("Coming soon: its ability isn't in the game yet.", BAD))
		else
			table.insert(parts, line(Talents.Reasons[reason or ""] or "Locked", BAD))
		end
	end
	table.insert(parts, "")
	local hints = {}
	if ok then
		table.insert(hints, "Click: learn a rank")
	end
	if rank > 0 then
		table.insert(hints, `Right-click: unlearn a rank ({costText(data.UnlearnCost)}, at the Oracle)`)
	end
	if #hints > 0 then
		table.insert(parts, line(table.concat(hints, "\n"), Theme.Subtext))
	end
	tooltipText.Text = table.concat(parts, "\n")
	tooltip.Visible = true
	placeTooltip()
end

----------------------------------------------------------------------------------------------------
-- Tree
----------------------------------------------------------------------------------------------------

local function nodeState(node: any): string
	local rank = nodesOf()[node.Id] or 0
	if not Talents.IsAvailable(node) then
		return "Later"
	end
	if rank >= node.MaxRank then
		return "Max"
	end
	if canLearn(node.Id) then
		return if rank > 0 then "Partial" else "Open"
	end
	return if rank > 0 then "Partial" else "Locked"
end

local function nodeCenter(node: any, colWidth: number, rowTop: number, rowH: number): Vector2
	local x = colWidth / 2 + (node.Col - 2) * COL_SPACING
	local y = rowTop + (node.Tier - 1) * rowH + rowH / 2
	return Vector2.new(x, y)
end

local function drawLine(parent: Instance, a: Vector2, b: Vector2, color: Color3, transparency: number)
	local delta = b - a
	local length = delta.Magnitude
	if length < 1 then
		return
	end
	local mid = (a + b) / 2
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(mid.X, mid.Y),
		Size = UDim2.fromOffset(length, 4),
		Rotation = math.deg(math.atan2(delta.Y, delta.X)),
		BackgroundColor3 = color,
		BackgroundTransparency = transparency,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = parent,
	})
end

local function buildNode(parent: Instance, node: any, center: Vector2, color: Color3)
	local rank = nodesOf()[node.Id] or 0
	local state = nodeState(node)
	local stroke = if state == "Max" then GOLD
		elseif state == "Partial" then color
		elseif state == "Open" then Color3.fromRGB(235, 232, 250)
		else LOCKED
	local size = if node.Capstone then NODE + 8 else NODE
	local button = UiKit.Create("TextButton", {
		Name = node.Id,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(center.X, center.Y),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = if state == "Max" then Color3.fromRGB(48, 38, 20) elseif rank > 0 then OnlineUi.CellHover else OnlineUi.CellOff,
		BackgroundTransparency = if state == "Locked" or state == "Later" then 0.35 else 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 3,
		Parent = parent,
	}, {
		UiKit.Create("UICorner", { CornerRadius = if node.Capstone then UDim.new(1, 0) else UDim.new(0, 10) }),
	})
	local s = UiKit.Stroke(stroke, if state == "Open" or state == "Max" then 2.5 else 1.5)
	s.Transparency = if state == "Locked" or state == "Later" then 0.3 else 0
	s.Parent = button
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = if state == "Later" then "…" else Talents.Glyph(node),
		TextSize = if node.Capstone then 26 else 22,
		TextColor3 = if state == "Max" then GOLD elseif state == "Locked" or state == "Later" then LOCKED else color,
		ZIndex = 4,
		Parent = button,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 4, 1, 4),
		Size = UDim2.fromOffset(30, 14),
		Text = `{rank}/{node.MaxRank}`,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = if state == "Max" then GOLD elseif rank > 0 then Theme.Text else Theme.Subtext,
		TextStrokeTransparency = 0.2,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 5,
		Parent = button,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 1, 3),
		Size = UDim2.fromOffset(COL_SPACING - 2, 12),
		Text = node.Name,
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = if state == "Locked" or state == "Later" then LOCKED else Theme.Subtext,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
		Parent = button,
	})
	button.MouseEnter:Connect(function()
		hoveredId = node.Id
		showTooltip(node.Id)
	end)
	button.MouseLeave:Connect(function()
		if hoveredId == node.Id then
			hoveredId = nil
			hideTooltip()
		end
	end)
	button.Activated:Connect(function()
		local ok, reason = canLearn(node.Id)
		if ok then
			OnlineUi.Sound("ui_click")
			OnlineClient.Send("TalentLearn", node.Id)
		elseif reason ~= "MaxRank" then
			OnlineUi.Sound("ui_error")
		end
	end)
	button.MouseButton2Click:Connect(function()
		if (nodesOf()[node.Id] or 0) > 0 then
			OnlineUi.Sound("ui_click")
			OnlineClient.Send("TalentUnlearn", node.Id)
		end
	end)
end

-- One branch column: header, tier rows with their gates, lines, nodes.
local function buildBranch(column: Frame, branch: any, tiers: number, gates: { number }, color: Color3, top: number)
	-- offsets, not AbsoluteSize: the window has a UIScale (AutoScale)
	local width = column.Size.X.Offset
	local spent = Talents.BranchSpent(nodesOf(), branch.Id)
	UiKit.Label({
		Position = UDim2.fromOffset(12, top),
		Size = UDim2.new(1, -70, 0, 20),
		Text = string.upper(branch.Name),
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, top + 2),
		Size = UDim2.fromOffset(60, 16),
		Text = `{spent} pts`,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = if spent > 0 then GOLD else Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = column,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(12, top + 20),
		Size = UDim2.new(1, -24, 0, 26),
		Text = branch.Blurb or "",
		Font = Enum.Font.Gotham,
		TextSize = 10,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = column,
	})
	local rowTop = top + 50
	local height = column.Size.Y.Offset
	local rowH = math.max((height - rowTop - 8) / tiers, NODE + 20)
	-- tier rows: a faint band and the gate
	for tier = 1, tiers do
		local y = rowTop + (tier - 1) * rowH
		local gate = gates[tier] or 0
		local have = Talents.BranchSpent(nodesOf(), branch.Id, tier)
		if gate > 0 then
			UiKit.Label({
				Position = UDim2.fromOffset(6, y + rowH / 2 - 8),
				Size = UDim2.fromOffset(28, 16),
				Text = `{gate}`,
				Font = Enum.Font.GothamBlack,
				TextSize = 11,
				TextColor3 = if have >= gate then GOOD else LOCKED,
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = column,
			})
		end
		if tier > 1 then
			UiKit.Create("Frame", {
				Position = UDim2.fromOffset(10, y),
				Size = UDim2.new(1, -20, 0, 1),
				BackgroundColor3 = Theme.PanelStroke,
				BackgroundTransparency = 0.6,
				BorderSizePixel = 0,
				Parent = column,
			})
		end
	end
	-- prerequisite lines, then nodes
	for _, node in branch.Nodes do
		if node.Requires then
			local req = Talents.Get(node.Requires)
			if req then
				local met = (nodesOf()[req.Id] or 0) >= req.MaxRank
				drawLine(column, nodeCenter(req, width, rowTop, rowH), nodeCenter(node, width, rowTop, rowH), if met then GOLD else LOCKED, if met then 0.1 else 0.4)
			end
		end
	end
	for _, node in branch.Nodes do
		buildNode(column, node, nodeCenter(node, width, rowTop, rowH), color)
	end
end

local function column(index: number, count: number, accent: Color3?): Frame
	local width = (WINDOW.X - 40 - (count - 1) * GAP) / count
	local frame = UiKit.Create("Frame", {
		Position = UDim2.fromOffset((index - 1) * (width + GAP), 0),
		Size = UDim2.fromOffset(width, WINDOW.Y - BODY_TOP - 46),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.1,
		Parent = body,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(accent or GOLD_DEEP, 1.2)
	stroke.Transparency = 0.35
	stroke.Parent = frame
	return frame
end

-- The specialization column before a spec is chosen (or while switching): the two cards.
local function buildSpecPicker(col: Frame, classId: string, color: Color3)
	local level = tonumber(data.Level) or 1
	local specLevel = tonumber(data.SpecLevel) or Talents.SpecLevel
	local current = specOf()
	UiKit.Label({
		Position = UDim2.fromOffset(12, 10),
		Size = UDim2.new(1, -24, 0, 20),
		Text = "SPECIALIZATION",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = col,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(12, 30),
		Size = UDim2.new(1, -24, 0, 28),
		Text = if level < specLevel then `Unlocks at level {specLevel} (you are {level}). Pick one of two paths: its passive applies at once and opens its own branch.`
			elseif current then `Switching refunds your {Talents.GetSpec(current).Name} talents and costs {costText(data.RespecCost)} (at the Oracle).`
			else "Choose your path. Its passive applies at once and opens its own talent branch.",
		Font = Enum.Font.Gotham,
		TextSize = 10,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = col,
	})
	local specs = Talents.Specs(classId)
	local cardTop = 64
	local cardH = (col.Size.Y.Offset - cardTop - 10 - (#specs - 1) * 10 - (if current then 36 else 0)) / math.max(#specs, 1)
	for index, spec in specs do
		local isCurrent = current == spec.Id
		local card = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(10, cardTop + (index - 1) * (cardH + 10)),
			Size = UDim2.new(1, -20, 0, cardH),
			BackgroundColor3 = OnlineUi.Cell,
			Parent = col,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(if isCurrent then GOLD else color, 1.2)
		stroke.Transparency = if isCurrent then 0 else 0.4
		stroke.Parent = card
		UiKit.Label({
			Position = UDim2.fromOffset(10, 8),
			Size = UDim2.new(1, -20, 0, 20),
			Text = `{spec.Glyph}  {string.upper(spec.Name)}`,
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = color,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
		local lines = { spec.Blurb, "" }
		for _, text in Talents.DescribeSpec(spec) do
			table.insert(lines, "● " .. text)
		end
		local branchNames = {}
		for _, node in spec.Branch.Nodes do
			table.insert(branchNames, node.Name)
		end
		table.insert(lines, "")
		table.insert(lines, "Branch: " .. table.concat(branchNames, ", "))
		UiKit.Label({
			Position = UDim2.fromOffset(10, 30),
			Size = UDim2.new(1, -20, 1, -72),
			Text = table.concat(lines, "\n"),
			Font = Enum.Font.Gotham,
			TextSize = 10,
			TextColor3 = Theme.Text,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = card,
		})
		local enabled = level >= specLevel and not isCurrent
		local button = OnlineUi.Button({
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -8),
			Size = UDim2.new(1, -20, 0, 28),
			Text = if isCurrent then "CURRENT" elseif level < specLevel then `LEVEL {specLevel}` elseif current then "SWITCH" else "CHOOSE",
			TextSize = 13,
			Parent = card,
		}, true, function()
			if level >= specLevel and not isCurrent then
				OnlineUi.Sound("ui_click")
				specPicking = false
				OnlineClient.Send("TalentSpec", spec.Id)
			end
		end)
		OnlineUi.SetEnabled(button, enabled)
	end
	if current then
		OnlineUi.Button({
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -8),
			Size = UDim2.new(1, -20, 0, 26),
			Text = "BACK",
			TextSize = 12,
			Parent = col,
		}, false, function()
			specPicking = false
			TalentsUi.Refresh()
		end)
	end
end

local function buildSpecColumn(col: Frame, classId: string, color: Color3)
	local spec = Talents.GetSpec(specOf())
	if not spec or specPicking then
		buildSpecPicker(col, classId, color)
		return
	end
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -78, 0, 10),
		Size = UDim2.fromOffset(62, 20),
		Text = "CHANGE",
		TextSize = 10,
		Parent = col,
	}, false, function()
		specPicking = true
		TalentsUi.Refresh()
	end)
	-- the passive package, under the branch
	local passiveH = 86
	local holder = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(col.Size.X.Offset, col.Size.Y.Offset - passiveH),
		BackgroundTransparency = 1,
		Parent = col,
	})
	buildBranch(holder, spec.Branch, 3, Talents.SpecGates, color, 10)
	local lines = {}
	for _, text in Talents.DescribeSpec(spec) do
		table.insert(lines, "● " .. text)
	end
	local passive = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.new(1, -20, 0, passiveH - 12),
		BackgroundColor3 = OnlineUi.Cell,
		Parent = col,
	}, { UiKit.Corner(8) })
	UiKit.Label({
		Position = UDim2.fromOffset(8, 4),
		Size = UDim2.new(1, -16, 0, 14),
		Text = `{spec.Glyph} {string.upper(spec.Name)} PASSIVE`,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = passive,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(8, 20),
		Size = UDim2.new(1, -16, 1, -22),
		Text = table.concat(lines, "\n"),
		Font = Enum.Font.Gotham,
		TextSize = 10,
		TextColor3 = Theme.Text,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = passive,
	})
end

----------------------------------------------------------------------------------------------------
-- Builds strip (saved builds)
----------------------------------------------------------------------------------------------------

local function buildSlot(index: number): any
	local slots = builds and type(builds.Slots) == "table" and builds.Slots
	return if slots then slots[index] else nil
end

local function showBuildTooltip(index: number)
	local slot = buildSlot(index)
	if not slot then
		hideTooltip()
		return
	end
	local parts = {}
	if not slot.Unlocked then
		local need = builds.UnlockLevels and builds.UnlockLevels[index] or "?"
		table.insert(parts, `<font size="16" color="#{OnlineUi.Hex(LOCKED)}"><b>Build slot {index}</b></font>`)
		table.insert(parts, line(`Opens at level {need}.`, Theme.Subtext))
	elseif slot.Empty then
		table.insert(parts, `<font size="16" color="#{OnlineUi.Hex(GOLD)}"><b>Build slot {index}</b></font>`)
		table.insert(parts, line("Empty. SAVE stores your current abilities, runes, talents and specialization here.", Theme.Subtext))
	else
		local def = Classes.Get(slot.Class)
		local color = classColor(slot.Class)
		table.insert(parts, `<font size="16" color="#{OnlineUi.Hex(color)}"><b>{OnlineUi.EscapeRich(tostring(slot.Name))}</b></font>`)
		local spec = Talents.GetSpec(slot.Spec)
		table.insert(parts, line(`{if def then def.DisplayName else "?"}{if spec then "  ·  " .. spec.Name else ""}  ·  {slot.Points or 0} talent points`, Theme.Subtext))
		if typeof(slot.Patron) == "string" then
			table.insert(parts, line(`Saved under {slot.Patron}`, GOLD))
		end
		table.insert(parts, "")
		for _, key in Codex.Slots do
			local id = slot.Loadout and slot.Loadout[key]
			if typeof(id) == "string" then
				local entry = Codex.Get(id)
				table.insert(parts, line(`{key}: {if entry then entry.Name else id}`))
			end
		end
		if (slot.Runes or 0) > 0 then
			table.insert(parts, line(`{slot.Runes} rune{if slot.Runes == 1 then "" else "s"} socketed`, Theme.Subtext))
		end
		if builds.Class and slot.Class ~= builds.Class then
			table.insert(parts, "")
			table.insert(parts, line("Another class's build: change class to load it.", BAD))
		end
		table.insert(parts, "")
		table.insert(parts, line("LOAD: free, out of combat (not in a rift or raid fight).\nRight-click twice: clear this slot.", Theme.Subtext))
	end
	tooltipText.Text = table.concat(parts, "\n")
	tooltip.Visible = true
	placeTooltip()
end

local function refreshBuilds()
	if not buildStrip then
		return
	end
	local now = os.clock()
	for index, button in buildButtons do
		local slot = buildSlot(index)
		local active = builds and builds.Active == index
		local label
		if not slot then
			label = `{index}  ·  …`
		elseif not slot.Unlocked then
			label = `🔒 Lv {builds.UnlockLevels and builds.UnlockLevels[index] or "?"}`
		elseif slot.Empty then
			label = `{index}  ·  empty`
		else
			label = `{if active then "★ " else ""}{slot.Name}`
		end
		if clearArmed and clearArmed.index == index and now < clearArmed.expires then
			label = "CLEAR?"
		end
		button.Text = label
		OnlineUi.Select(button, index == selectedBuild)
		button.TextColor3 = if slot and not slot.Unlocked then LOCKED
			elseif slot and not slot.Empty and builds.Class and slot.Class ~= builds.Class then Theme.Subtext
			elseif index == selectedBuild then GOLD
			else Theme.Text
	end
	local slot = buildSlot(selectedBuild)
	local usable = slot ~= nil and slot.Unlocked == true
	local loadable = usable and not slot.Empty and (builds.Class == nil or slot.Class == builds.Class)
	local armed = now < saveArmedUntil
	buildSave.Text = if armed then "OVERWRITE?" else "SAVE"
	OnlineUi.SetEnabled(buildSave, usable, if armed then BAD else nil)
	OnlineUi.SetEnabled(buildLoad, loadable)
	if hoveredBuild then
		showBuildTooltip(hoveredBuild)
	end
end

local function buildStripUi()
	buildStrip = UiKit.Create("Frame", {
		Name = "Builds",
		Position = UDim2.fromOffset(20, STRIP_TOP),
		Size = UDim2.new(1, -40, 0, 30),
		BackgroundTransparency = 1,
		Parent = window,
	})
	UiKit.Label({
		Size = UDim2.fromOffset(70, 30),
		Text = "BUILDS",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = buildStrip,
	})
	local x = 70
	for index = 1, 5 do
		local button = OnlineUi.Button({
			Position = UDim2.fromOffset(x, 0),
			Size = UDim2.fromOffset(112, 30),
			Text = `{index}`,
			TextSize = 12,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = buildStrip,
		}, false, function()
			selectedBuild = index
			saveArmedUntil = 0
			local slot = buildSlot(index)
			buildName.Text = if slot and not slot.Empty and typeof(slot.Name) == "string" then slot.Name else ""
			OnlineUi.Sound("ui_click")
			refreshBuilds()
		end)
		button.MouseButton2Click:Connect(function()
			local slot = buildSlot(index)
			if not slot or slot.Empty then
				return
			end
			if clearArmed and clearArmed.index == index and os.clock() < clearArmed.expires then
				clearArmed = nil
				OnlineClient.Send("BuildClear", index)
			else
				clearArmed = { index = index, expires = os.clock() + 3 }
				task.delay(3.1, refreshBuilds)
			end
			refreshBuilds()
		end)
		button.MouseEnter:Connect(function()
			hoveredBuild = index
			hoveredId = nil
			showBuildTooltip(index)
		end)
		button.MouseLeave:Connect(function()
			if hoveredBuild == index then
				hoveredBuild = nil
				hideTooltip()
			end
		end)
		buildButtons[index] = button
		x += 118
	end
	buildName = UiKit.Create("TextBox", {
		Position = UDim2.fromOffset(x + 6, 0),
		Size = UDim2.fromOffset(150, 30),
		BackgroundColor3 = OnlineUi.Cell,
		TextColor3 = Theme.Text,
		PlaceholderColor3 = Theme.Subtext,
		PlaceholderText = "Build name (Enter: rename)",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		ClearTextOnFocus = false,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = buildStrip,
	}, { UiKit.Corner(6), UiKit.Padding(6), UiKit.Stroke(Theme.PanelStroke, 1) })
	buildName:GetPropertyChangedSignal("Text"):Connect(function()
		if utf8.len(buildName.Text) and (utf8.len(buildName.Text) or 0) > 20 then
			buildName.Text = string.sub(buildName.Text, 1, (utf8.offset(buildName.Text, 21) or 21) - 1)
		end
	end)
	buildName.FocusLost:Connect(function(enterPressed)
		local slot = buildSlot(selectedBuild)
		if enterPressed and slot and not slot.Empty and buildName.Text ~= "" and buildName.Text ~= slot.Name then
			OnlineClient.Send("BuildRename", selectedBuild, buildName.Text)
		end
	end)
	buildSave = OnlineUi.Button({
		Position = UDim2.fromOffset(x + 162, 0),
		Size = UDim2.fromOffset(96, 30),
		Text = "SAVE",
		TextSize = 12,
		Parent = buildStrip,
	}, true, function()
		local slot = buildSlot(selectedBuild)
		if not slot or not slot.Unlocked then
			return
		end
		if not slot.Empty and os.clock() >= saveArmedUntil then
			saveArmedUntil = os.clock() + 4
			task.delay(4.1, refreshBuilds)
			refreshBuilds()
			return
		end
		saveArmedUntil = 0
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("BuildSave", selectedBuild, if buildName.Text ~= "" then buildName.Text else nil)
		refreshBuilds()
	end)
	buildLoad = OnlineUi.Button({
		Position = UDim2.fromOffset(x + 264, 0),
		Size = UDim2.fromOffset(96, 30),
		Text = "LOAD",
		TextSize = 12,
		Parent = buildStrip,
	}, true, function()
		local slot = buildSlot(selectedBuild)
		if not slot or slot.Empty or not slot.Unlocked then
			return
		end
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("BuildLoad", selectedBuild)
	end)
	refreshBuilds()
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

local function refreshHeader()
	if not data then
		classLabel.Text = "Loading..."
		pointsLabel.Text = ""
		return
	end
	local def = Classes.Get(data.Class)
	local color = classColor(data.Class)
	classBadge.BackgroundColor3 = color
	classGlyph.Text = if def then def.Glyph else "●"
	local spec = Talents.GetSpec(specOf())
	classLabel.Text = `<font color="#{OnlineUi.Hex(color)}">{if def then string.upper(def.DisplayName) else "?"}</font>`
		.. (if spec then `  <font color="#{OnlineUi.Hex(GOLD)}">{spec.Glyph} {string.upper(spec.Name)}</font>` else "")
		.. `  <font size="12" color="#{OnlineUi.Hex(Theme.Subtext)}">Level {data.Level}</font>`
	local available = tonumber(data.Available) or 0
	pointsLabel.Text = `<font color="#{OnlineUi.Hex(if available > 0 then GOOD else Theme.Subtext)}">{available} POINT{if available == 1 then "" else "S"} AVAILABLE</font>`
		.. `  <font size="12" color="#{OnlineUi.Hex(Theme.Subtext)}">{data.Spent or 0} / {data.Points or 0} spent</font>`
	local armed = os.clock() < respecArmedUntil
	respecButton.Text = if armed then `CONFIRM ({costText(data.RespecCost)})` else "RESPEC"
	OnlineUi.SetEnabled(respecButton, (tonumber(data.Spent) or 0) > 0, if armed then BAD else nil)
	footnote.Text = `Click a talent to learn a rank; right-click to unlearn one ({costText(data.UnlearnCost)}). Respecs and unlearning happen at the Oracle in a town. 1 point per level from level 2.`
end

function TalentsUi.Refresh()
	if not window or not window.Visible then
		return
	end
	refreshHeader()
	clear(body)
	if not data then
		return
	end
	local classId = data.Class
	local color = classColor(classId)
	local branches = Talents.Branches(classId)
	local count = #branches + 1
	for index, branch in branches do
		buildBranch(column(index, count), branch, 5, Talents.TierGates, color, 10)
	end
	buildSpecColumn(column(count, count, GOLD_DEEP), classId, color)
	if hoveredId then
		showTooltip(hoveredId)
	end
end

local function buildWindow()
	window = OnlineUi.Window({
		Name = "Talents",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "TALENTS")
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = `[ {Keybinds.ActionLabel(_player, "Talents")} ]`,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		TalentsUi.Toggle(false)
	end)
	classBadge = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 54),
		Size = UDim2.fromOffset(34, 34),
		BackgroundColor3 = GOLD,
		Parent = window,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(INK, 2) })
	classGlyph = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		TextSize = 18,
		TextColor3 = INK,
		Parent = classBadge,
	})
	classLabel = UiKit.Label({
		Position = UDim2.fromOffset(62, 54),
		Size = UDim2.fromOffset(420, 34),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	pointsLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -200, 0, 54),
		Size = UDim2.fromOffset(380, 34),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	respecButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 56),
		Size = UDim2.fromOffset(170, 30),
		Text = "RESPEC",
		TextSize = 12,
		Parent = window,
	}, true, function()
		if not data or (tonumber(data.Spent) or 0) <= 0 then
			return
		end
		if os.clock() < respecArmedUntil then
			respecArmedUntil = 0
			OnlineUi.Sound("ui_click")
			OnlineClient.Send("TalentRespec")
		else
			respecArmedUntil = os.clock() + 4
			task.delay(4.1, refreshHeader)
		end
		refreshHeader()
	end)
	buildStripUi()
	body = UiKit.Create("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(20, BODY_TOP),
		Size = UDim2.new(1, -40, 1, -BODY_TOP - 46),
		BackgroundTransparency = 1,
		Parent = window,
	})
	footnote = UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -12),
		Size = UDim2.new(1, -40, 0, 24),
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	-- tooltip (outside the window's scale, follows the mouse)
	tooltip = UiKit.Create("Frame", {
		Name = "TalentTooltip",
		Size = UDim2.fromOffset(300, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.04,
		Visible = false,
		ZIndex = 50,
		Parent = gui,
	}, { UiKit.Corner(8), UiKit.Padding(10) })
	local stroke = UiKit.Stroke(GOLD_DEEP, 1.2)
	stroke.Parent = tooltip
	tooltipText = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 51,
		Parent = tooltip,
	})
end

function TalentsUi.Toggle(open: boolean?)
	if not window then
		return
	end
	local want = if open == nil then not window.Visible else open
	if want and not OnlineUi.InWorld() then
		want = false
	end
	if want == window.Visible then
		if want then
			TalentsUi.Refresh()
		end
		return
	end
	if want then
		window.Visible = true
		specPicking = false
		OnlineClient.Send("GetTalents")
		OnlineClient.Send("GetBuilds")
		TalentsUi.Refresh()
		local home = UDim2.fromScale(0.5, 0.5)
		window.Position = home + UDim2.fromOffset(0, 30)
		TweenService:Create(window, OnlineUi.POP, { Position = home }):Play()
		OnlineUi.Sound("ui_click")
	else
		window.Visible = false
		hoveredId = nil
		hoveredBuild = nil
		hideTooltip()
		clear(body)
	end
end

function TalentsUi.Get(): any
	return data
end

function TalentsUi.Builds(): any
	return builds
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function TalentsUi.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineTalents", 37) -- over the abilities window (35) and journal (36), under the game menu (40)
	buildWindow()

	OnlineClient.Changed:Connect(function(kind, payload)
		if kind == "Talents" and type(payload) == "table" then
			data = payload
			if window.Visible then
				TalentsUi.Refresh()
			end
		elseif kind == "Builds" and type(payload) == "table" then
			builds = payload
			local first = buildSlot(selectedBuild)
			if first and not first.Unlocked then
				selectedBuild = 1
			end
			refreshBuilds()
		elseif kind == "InWorld" and payload ~= true and not OnlineUi.InWorld() then
			TalentsUi.Toggle(false)
		end
	end)

	RunService.RenderStepped:Connect(function()
		if tooltip.Visible then
			if not window.Visible then
				hideTooltip()
			else
				placeTooltip()
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Talents", input.KeyCode) and OnlineUi.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			TalentsUi.Toggle()
		end
	end)

	-- the first state (the server also sends it on load and on every change)
	task.delay(2, function()
		if data == nil then
			OnlineClient.Send("GetTalents")
		end
	end)
end

return TalentsUi
