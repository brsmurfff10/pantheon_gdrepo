-- Pantheon Online Season Pass window (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass"). Data:
-- Shared/Online/BattlePass; server: Services/Online/BattlePassService.
--  * HUD button "★ PASS T<n>" placed just right of the Agora button (it follows that button; under the HUD's top-left
--    lines when the Agora button isn't there), with a gold dot while a reward is waiting, and a brief "+N PASS XP"
--    under it on each gain. The BattlePass key (Keybinds, default . (Period)) opens the window too.
--  * PASS tab: the season name and time left, your tier and XP bar, CLAIM ALL, UNLOCK PREMIUM (Ambrosia) and the
--    30-tier track: FREE rewards on top, PREMIUM below; click a ready reward to claim it.
--  * WEEKLY tab: this week's three weekly tasks (progress, rewards, reset countdown) and today's daily tasks (read from
--    AchievementService's "Journal"), so every repeatable goal is in one place.
-- OnlineEvent read: "BattlePass", "PassXp", "Journal", "Cosmetics" (Ambrosia balance). OnlineAction sent: GetPass,
--   ClaimPassTier(track, tier), ClaimPassAll, BuyPremiumPass, GetJournal.
-- API: BattlePassUi.Start(), BattlePassUi.Toggle(open?), BattlePassUi.Open(tab?)

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local BattlePass = require(OnlineShared:WaitForChild("BattlePass"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Cosmetics: any = nil
local Achievements: any = nil
do
	local ok, result = pcall(require, OnlineShared:WaitForChild("Cosmetics"))
	Cosmetics = if ok then result else nil
	ok, result = pcall(require, OnlineShared:WaitForChild("Achievements"))
	Achievements = if ok then result else nil
end

local BattlePassUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local AMBROSIA = Color3.fromRGB(236, 150, 255)
local ESSENCE = Color3.fromRGB(150, 200, 255)
local RUNE = Color3.fromRGB(190, 130, 255)
local GREEN = Color3.fromRGB(110, 230, 140)
local WIDTH, HEIGHT = 900, 560
local COLUMN_W, CELL_H = 112, 120

local state: any = nil
local journal: any = nil
local ambrosia = 0
local gui: ScreenGui
local window: Frame
local hudButton: TextButton
local hudDot: Frame
local xpPop: TextLabel
local pages: { [string]: Frame } = {}
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Pass"
local open = false

-- pass page widgets
local seasonLabel: TextLabel
local tierLabel: TextLabel
local xpFill: Frame
local xpText: TextLabel
local premiumButton: TextButton
local claimAllButton: TextButton
local track: ScrollingFrame
-- weekly page
local weeklyList: Frame
local resetLabel: TextLabel

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function clock(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	local d = seconds // 86400
	local h = (seconds % 86400) // 3600
	local m = (seconds % 3600) // 60
	if d > 0 then
		return string.format("%dd %dh", d, h)
	end
	return string.format("%dh %02dm", h, m)
end

local function cosmeticDef(id: any): any
	return Cosmetics and Cosmetics.Get(id) or nil
end

local function cosmeticName(id: string): string?
	local def = cosmeticDef(id)
	return def and def.Name or nil
end

-- glyph, colour, text of a reward
local function rewardLook(reward: any): (string, Color3, string)
	local text = BattlePass.RewardText(reward, cosmeticName)
	if reward.Gold then
		return "●", GOLD, text
	elseif reward.Essence then
		return "♦", ESSENCE, text
	elseif reward.Rune then
		return "◆", RUNE, text
	elseif reward.Cosmetic then
		local def = cosmeticDef(reward.Cosmetic)
		return "★", if def then OnlineUi.RarityColor(def.Rarity) else AMBROSIA, text
	end
	return "?", Theme.Subtext, text
end

local function claimedSet(list: any): { [number]: boolean }
	local set = {}
	for _, tier in (type(list) == "table" and list or {}) do
		if type(tier) == "number" then
			set[tier] = true
		end
	end
	return set
end

local function tierNow(): number
	return if state then tonumber(state.Tier) or 0 else 0
end

local function anyClaimable(): boolean
	if not state then
		return false
	end
	local free, prem = claimedSet(state.Free), claimedSet(state.Prem)
	for tier = 1, tierNow() do
		if not free[tier] or (state.Premium and not prem[tier]) then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function tabButton(parent: Instance, id: string, text: string, x: number)
	tabButtons[id] = OnlineUi.Button({
		Position = UDim2.fromOffset(x, 54),
		Size = UDim2.fromOffset(120, 28),
		Text = text,
		TextSize = 13,
		Parent = parent,
	}, false, function()
		BattlePassUi.Open(id)
	end)
end

local function buildPassPage(page: Frame)
	seasonLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, -330, 0, 20),
		Text = "",
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		RichText = true,
		Parent = page,
	})
	tierLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.fromOffset(200, 28),
		Text = "TIER 0",
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = page,
	})
	local bar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(170, 32),
		Size = UDim2.new(1, -500, 0, 14),
		BackgroundColor3 = Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = page,
	}, { UiKit.Corner(7) })
	xpFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = bar,
	}, { UiKit.Corner(7) })
	xpText = UiKit.Label({
		Position = UDim2.new(0, 0, 1, 2),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "",
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = bar,
	})
	claimAllButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -196, 0, 18),
		Size = UDim2.fromOffset(120, 34),
		Text = "CLAIM ALL",
		TextSize = 13,
		Parent = page,
	}, true, function()
		OnlineClient.Send("ClaimPassAll")
	end)
	premiumButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 18),
		Size = UDim2.fromOffset(188, 34),
		Text = "UNLOCK PREMIUM",
		TextSize = 13,
		RichText = true,
		BackgroundColor3 = AMBROSIA,
		Parent = page,
	}, true, function()
		if state and not state.Premium then
			OnlineClient.Send("BuyPremiumPass")
		end
	end)
	-- track labels
	for i, text in { "FREE", "PREMIUM" } do
		UiKit.Label({
			Position = UDim2.fromOffset(0, 96 + (i - 1) * (CELL_H + 8) + CELL_H / 2 - 10),
			Size = UDim2.fromOffset(70, 20),
			Text = text,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = if i == 1 then Theme.Text else AMBROSIA,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = page,
		})
	end
	track = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(76, 70),
		Size = UDim2.new(1, -76, 0, 26 + CELL_H * 2 + 8 + 16),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollingDirection = Enum.ScrollingDirection.X,
		CanvasSize = UDim2.fromOffset(BattlePass.Tiers * COLUMN_W, 0),
		Parent = page,
	})
	UiKit.Label({
		Position = UDim2.new(0, 0, 1, -24),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "Earn pass XP from monsters, elites, bosses, bounties, quests, dungeons, world events, daily and weekly tasks, and duels.",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = page,
	})
end

local function buildWeeklyPage(page: Frame)
	resetLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = page,
	})
	weeklyList = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 1, -28),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }) })
end

local function build()
	gui = OnlineUi.Gui("OnlineBattlePass", 33)
	window = OnlineUi.Window({
		Name = "BattlePass",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 900)
	OnlineUi.Title(window, "SEASON PASS")
	OnlineUi.CloseButton(window, function()
		BattlePassUi.Toggle(false)
	end)
	tabButton(window, "Pass", "PASS", 20)
	tabButton(window, "Weekly", "WEEKLY", 146)
	for _, id in { "Pass", "Weekly" } do
		pages[id] = UiKit.Create("Frame", {
			Name = id,
			Position = UDim2.fromOffset(20, 96),
			Size = UDim2.new(1, -40, 1, -112),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = window,
		})
	end
	buildPassPage(pages.Pass)
	buildWeeklyPage(pages.Weekly)
end

local function buildHud()
	local hud = OnlineUi.Gui("OnlinePassButton", 6)
	hudButton = UiKit.Create("TextButton", {
		Name = "PassButton",
		Position = UDim2.fromOffset(16, 124),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		RichText = true,
		Font = Enum.Font.GothamBold,
		Text = "",
		TextSize = 13,
		TextColor3 = GOLD,
		Visible = false,
		Parent = hud,
	}, {
		UiKit.Corner(6),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	local stroke = UiKit.Stroke(GOLD, 1)
	stroke.Transparency = 0.5
	stroke.Parent = hudButton
	OnlineUi.Plate(hudButton, GOLD) -- an engraved chip (bevel, rim, top light)
	hudDot = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(10, 10),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Visible = false,
		Parent = hudButton,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	xpPop = UiKit.Label({
		Position = UDim2.new(0, 0, 1, 2),
		Size = UDim2.fromOffset(160, 14),
		Text = "",
		TextSize = 11,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.5,
		TextTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = hudButton,
	})
	hudButton.Activated:Connect(function()
		BattlePassUi.Toggle()
	end)
end

----------------------------------------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------------------------------------

local function keyName(): string
	local ok, key = pcall(Keybinds.Get, player, "BattlePass")
	return if ok and typeof(key) == "EnumItem" then Keybinds.KeyText(key.Name) else "."
end

local function placeHud()
	if not hudButton then
		return
	end
	hudButton.Visible = OnlineClient.InWorld() and state ~= nil
	-- just right of the Agora button when it's there
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local shopGui = playerGui and playerGui:FindFirstChild("OnlineShopButton")
	local shop = shopGui and shopGui:FindFirstChild("ShopButton")
	if shop and shop:IsA("GuiObject") and shop.Visible then
		-- AbsolutePosition is measured below the topbar inset; our gui ignores the inset, so add it back
		local at, size = shop.AbsolutePosition + GuiService:GetGuiInset(), shop.AbsoluteSize
		hudButton.Position = UDim2.fromOffset(at.X + size.X + 8, at.Y)
	else
		hudButton.Position = UDim2.fromOffset(16, 124)
	end
end

local function refreshHud()
	if not hudButton then
		return
	end
	local tier = tierNow()
	hudButton.Text = string.format('★ PASS <font color="#ffffff">T%d</font>  <font color="#9a96b0">(%s)</font>', tier, keyName())
	hudDot.Visible = anyClaimable()
	placeHud()
end

local function cell(parent: Instance, tier: number, trackId: string, reward: any, y: number)
	local reached = tier <= tierNow()
	local claimed = claimedSet(if trackId == "Free" then state.Free else state.Prem)[tier] == true
	local locked = trackId == "Premium" and not state.Premium
	local ready = reached and not claimed and not locked
	local glyph, color, text = rewardLook(reward)
	local button = UiKit.Create("TextButton", {
		Position = UDim2.fromOffset(4, y),
		Size = UDim2.fromOffset(COLUMN_W - 8, CELL_H),
		BackgroundColor3 = if ready then Color3.fromRGB(46, 38, 22) else OnlineUi.Cell,
		BackgroundTransparency = if reached or ready then 0.05 else 0.35,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(if ready then GOLD elseif trackId == "Premium" then AMBROSIA else Theme.PanelStroke, if ready then 2 else 1)
	stroke.Transparency = if ready then 0 else 0.55
	stroke.Parent = button
	UiKit.Label({
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, 34),
		Text = glyph,
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = color,
		TextTransparency = if reached then 0 else 0.45,
		Parent = button,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(4, 48),
		Size = UDim2.new(1, -8, 0, 40),
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextWrapped = true,
		TextColor3 = if reached then Theme.Text else Theme.Subtext,
		Parent = button,
	})
	UiKit.Label({
		Position = UDim2.new(0, 0, 1, -24),
		Size = UDim2.new(1, 0, 0, 18),
		Text = if claimed then "● CLAIMED" elseif locked then "★ PREMIUM" elseif ready then "CLAIM" else "",
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = if claimed then GREEN elseif locked then AMBROSIA else GOLD,
		Parent = button,
	})
	button.Activated:Connect(function()
		if ready then
			OnlineClient.Send("ClaimPassTier", trackId, tier)
		elseif locked then
			OnlineClient.Send("BuyPremiumPass")
		end
	end)
end

local function refreshPass()
	if not state then
		return
	end
	local season = OnlineUi.EscapeRich(tostring(state.Name or state.Season or "Season"))
	local ends = tonumber(state.EndsAt)
	seasonLabel.Text = if ends
		then string.format('<font color="#f0c45c">%s</font>  ·  ends in %s', season, clock(ends - os.time()))
		else string.format('<font color="#f0c45c">%s</font>', season)
	local tier = tierNow()
	local tiers = tonumber(state.Tiers) or BattlePass.Tiers
	tierLabel.Text = string.format("TIER %d", tier)
	local per = tonumber(state.XpPerTier) or BattlePass.XpPerTier
	local into = tonumber(state.Into) or 0
	if tier >= tiers then
		xpFill.Size = UDim2.fromScale(1, 1)
		xpText.Text = string.format("Season complete!  %s pass XP", OnlineUi.Commas(state.Xp or 0))
	else
		xpFill.Size = UDim2.fromScale(math.clamp(into / per, 0, 1), 1)
		xpText.Text = string.format("%s / %s XP to tier %d", OnlineUi.Commas(into), OnlineUi.Commas(per), tier + 1)
	end
	if state.Premium then
		premiumButton.Text = "★ PREMIUM UNLOCKED"
		premiumButton.BackgroundColor3 = Theme.PanelLight
		premiumButton.TextColor3 = AMBROSIA
	else
		premiumButton.Text = string.format("UNLOCK PREMIUM  ◆ %s", OnlineUi.Commas(state.PremiumCost or BattlePass.PremiumCost))
		premiumButton.BackgroundColor3 = AMBROSIA
		premiumButton.TextColor3 = OnlineUi.Ink
	end
	OnlineUi.SetEnabled(claimAllButton, anyClaimable())
	-- the track
	track:ClearAllChildren()
	for t = 1, BattlePass.Tiers do
		local column = UiKit.Create("Frame", {
			Position = UDim2.fromOffset((t - 1) * COLUMN_W, 0),
			Size = UDim2.fromOffset(COLUMN_W, 26 + CELL_H * 2 + 8),
			BackgroundTransparency = 1,
			Parent = track,
		})
		UiKit.Label({
			Size = UDim2.new(1, 0, 0, 22),
			Text = tostring(t),
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = if t <= tier then GOLD else Theme.Subtext,
			Parent = column,
		})
		cell(column, t, "Free", BattlePass.Free[t], 26)
		cell(column, t, "Premium", BattlePass.Premium[t], 26 + CELL_H + 8)
	end
end

local function taskRow(order: number, text: string, have: number, need: number, done: boolean, reward: string)
	local row = UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, -10, 0, 58),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		Parent = weeklyList,
	}, { UiKit.Corner(8) })
	UiKit.Label({
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -230, 0, 18),
		Text = (if done then "● " else "◆ ") .. text,
		TextSize = 14,
		TextColor3 = if done then GREEN else Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = row,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 8),
		Size = UDim2.fromOffset(210, 18),
		Text = reward,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = row,
	})
	local barFrame = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(14, 34),
		Size = UDim2.new(1, -110, 0, 10),
		BackgroundColor3 = Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = row,
	}, { UiKit.Corner(5) })
	UiKit.Create("Frame", {
		Size = UDim2.fromScale(if need > 0 then math.clamp(have / need, 0, 1) else 0, 1),
		BackgroundColor3 = if done then GREEN else GOLD,
		BorderSizePixel = 0,
		Parent = barFrame,
	}, { UiKit.Corner(5) })
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 30),
		Size = UDim2.fromOffset(86, 18),
		Text = string.format("%s / %s", OnlineUi.Commas(math.min(have, need)), OnlineUi.Commas(need)),
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = row,
	})
end

local function header(order: number, text: string)
	UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, -10, 0, 22),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = weeklyList,
	})
end

local function refreshWeekly()
	for _, child in weeklyList:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	local weekly = state and state.Weekly
	resetLabel.Text = if type(weekly) == "table" and tonumber(weekly.ResetIn)
		then "New weekly tasks in " .. clock(tonumber(weekly.ResetIn) :: number)
		else ""
	header(1, "WEEKLY TASKS")
	local rewards = BattlePass.Weekly.Rewards
	local rewardText = string.format("+%s pass XP · gold · %d Essence", OnlineUi.Commas(BattlePass.Weekly.Xp), rewards.Essence or 0)
	local order = 2
	for _, task in (type(weekly) == "table" and type(weekly.Tasks) == "table" and weekly.Tasks or {}) do
		taskRow(order, tostring(task.Text or task.Id), tonumber(task.Have) or 0, tonumber(task.Need) or 1, task.Done == true, rewardText)
		order += 1
	end
	header(50, "TODAY'S DAILY TASKS")
	local dailies = type(journal) == "table" and journal.Dailies or nil
	local daily = BattlePass.TallyXp.DailiesDone or 0
	if type(dailies) == "table" and type(dailies.Tasks) == "table" then
		for i, task in dailies.Tasks do
			local def = Achievements and Achievements.DailyGet(task.Id)
			local text = if def then def.Text else tostring(task.Id)
			local rewardBits = {}
			if def and def.Rewards then
				if def.Rewards.Gold then
					table.insert(rewardBits, `{def.Rewards.Gold} gold`)
				end
				if def.Rewards.Essence then
					table.insert(rewardBits, `{def.Rewards.Essence} Essence`)
				end
			end
			table.insert(rewardBits, 1, `+{daily} pass XP`)
			taskRow(50 + i, text, tonumber(task.Have) or 0, tonumber(task.Need) or 1, task.Done == true, table.concat(rewardBits, " · "))
		end
	else
		UiKit.Label({
			LayoutOrder = 51,
			Size = UDim2.new(1, -10, 0, 20),
			Text = "Daily tasks load when you enter the world (Journal, J).",
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = weeklyList,
		})
	end
end

local function refresh()
	refreshHud()
	if not open then
		return
	end
	for id, page in pages do
		page.Visible = id == currentTab
	end
	for id, button in tabButtons do
		button.BackgroundColor3 = if id == currentTab then GOLD else Theme.PanelLight
		button.TextColor3 = if id == currentTab then OnlineUi.Ink else Theme.Text
	end
	if currentTab == "Pass" then
		refreshPass()
	else
		refreshWeekly()
	end
end

----------------------------------------------------------------------------------------------------
-- Open / close
----------------------------------------------------------------------------------------------------

function BattlePassUi.Toggle(want: boolean?)
	local target = if want == nil then not open else want
	if target and not OnlineClient.InWorld() then
		return
	end
	open = target
	window.Visible = open
	if open then
		OnlineClient.Send("GetPass")
		OnlineClient.Send("GetJournal")
		refresh()
	end
end

function BattlePassUi.Open(tab: string?)
	if tab and pages[tab] then
		currentTab = tab
	end
	if not open then
		BattlePassUi.Toggle(true)
	else
		refresh()
	end
end

local function popXp(amount: number)
	if not xpPop or amount <= 0 then
		return
	end
	xpPop.Text = string.format("+%s PASS XP", OnlineUi.Commas(amount))
	xpPop.TextTransparency = 0
	xpPop.TextStrokeTransparency = 0.5
	TweenService:Create(xpPop, TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
end

function BattlePassUi.Start()
	build()
	buildHud()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "BattlePass" and type(data) == "table" then
			state = data
			refresh()
		elseif kind == "PassXp" and type(data) == "table" then
			popXp(tonumber(data.Amount) or 0)
			if data.TierUp and hudButton then
				local pulse = UiKit.Create("UIScale", { Scale = 1.25, Parent = hudButton })
				TweenService:Create(pulse, OnlineUi.POP, { Scale = 1 }):Play()
				task.delay(0.4, function()
					pulse:Destroy()
				end)
			end
		elseif kind == "Journal" and type(data) == "table" then
			journal = data
			if open and currentTab == "Weekly" then
				refresh()
			end
		elseif kind == "Cosmetics" and type(data) == "table" then
			ambrosia = tonumber(data.Ambrosia) or ambrosia
		elseif kind == "InWorld" then
			if data ~= true then
				BattlePassUi.Toggle(false)
			end
			refreshHud()
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local ok, pressed = pcall(Keybinds.Pressed, "BattlePass", input.KeyCode)
		if ok and pressed then
			BattlePassUi.Toggle()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.5)
			placeHud()
		end
	end)
	OnlineClient.Send("GetPass")
end

return BattlePassUi
