-- Pantheon Online (ONLINE.md "Guilds and housing"): the guild panel (hotkey Keybinds "Guild", default G; also the chat
-- command "/g" with no text, and OnlineEvent "OpenScreen" { Screen = "Guild" }).
--  * Not in a guild: FOUND A GUILD (name, 2-4 character tag, the gold cost) and the pending invitations.
--  * In a guild: a header (name, [TAG], level and XP bar, message of the day) and five tabs:
--      ROSTER  members (online first): rank, name, class, level, contribution; leader: promote / demote, officers+:
--              remove lower ranks; invite by name; set the message of the day; ENTER HALL; LEAVE (click twice).
--      BANK    the guild's gold (deposit / withdraw: officers have a daily limit) and item slots (click a slot to take
--              it: officers+); while this tab is open your bag opens beside it and right-click / drag deposits.
--      QUESTS  the week's three guild quests with progress, the reset timer, guild perks by level.
--      CHAT    the guild channel (also "/g <text>" in the Roblox chat; incoming lines are echoed into the chat window).
--      LOG     the guild's recent history.
--  * Invitations pop an accept / decline card (SocialUi.Prompt).
-- Every button is a request (GuildCreate / GuildInvite / GuildAccept / GuildDecline / GuildLeave / GuildKick /
-- GuildPromote / GuildDemote / GuildMotd / GuildChat / GuildDeposit / GuildWithdraw / GuildDepositGold /
-- GuildWithdrawGold / GuildHall); the window redraws from the server's "Guild" events only.
-- API: GuildUi.Start(), GuildUi.Toggle(open?), GuildUi.IsOpen()

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local Guilds = require(Shared:WaitForChild("Online"):WaitForChild("Guilds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local GuildUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GREEN = Color3.fromRGB(90, 230, 120)
local GUILD_CHAT = Color3.fromRGB(120, 220, 160)
local RANK_COLORS = { Leader = GOLD, Officer = Color3.fromRGB(170, 130, 255), Member = Theme.Subtext }
local TABS = { "Roster", "Bank", "Quests", "Chat", "Log" }
local WIDTH, HEIGHT = 780, 520
local CELL, GAP = 56, 8
local CHAT_KEEP = 100

local gui: ScreenGui
local window: Frame
local header: Frame
local body: Frame
local tabBar: Frame
local tabButtons: { [string]: TextButton } = {}
local chatLog: ScrollingFrame
local chatBox: TextBox
local chatLines: { any } = {}

local state: any = nil
local tab = "Roster"
local hooked = false
local started = false
local confirmLeaveUntil = 0

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

function GuildUi.IsOpen(): boolean
	return window ~= nil and window.Visible
end

local function inGuild(): boolean
	return type(state) == "table" and typeof(state.Id) == "string"
end

local function myRank(): string
	return if inGuild() then tostring(state.MyRank or "Member") else "Member"
end

local function textBox(props: { [string]: any }): TextBox
	props.BackgroundColor3 = props.BackgroundColor3 or OnlineUi.Cell
	props.TextColor3 = props.TextColor3 or Theme.Text
	props.PlaceholderColor3 = props.PlaceholderColor3 or Theme.Subtext
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextSize = props.TextSize or 14
	props.ClearTextOnFocus = false
	props.Text = props.Text or ""
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return UiKit.Create("TextBox", props, { UiKit.Corner(6), UiKit.Padding(8), UiKit.Stroke(Theme.PanelStroke, 1) })
end

local function bar(parent: Instance, position: UDim2, size: UDim2, fraction: number, color: Color3): Frame
	local back = UiKit.Create("Frame", {
		Position = position,
		Size = size,
		BackgroundColor3 = Color3.fromRGB(10, 9, 16),
		BorderSizePixel = 0,
		Parent = parent,
	}, { UiKit.Corner(4) })
	UiKit.Create("Frame", {
		Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = back,
	}, { UiKit.Corner(4) })
	return back
end

local function duration(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	local d, h, m = math.floor(seconds / 86400), math.floor(seconds % 86400 / 3600), math.floor(seconds % 3600 / 60)
	if d > 0 then
		return `{d}d {h}h`
	elseif h > 0 then
		return `{h}h {m}m`
	end
	return `{m}m`
end

local function className(id: any): string
	local Classes = OnlineUi.SharedModule("Classes")
	local def = Classes and type(Classes.Get) == "function" and Classes.Get(id)
	return if def then def.DisplayName else (if typeof(id) == "string" then id else "—")
end

----------------------------------------------------------------------------------------------------
-- Inventory hooks (deposit while the BANK tab is open)
----------------------------------------------------------------------------------------------------

local HINT = "Right-click or drag to the guild bank: deposit"

local function bankOpen(): boolean
	return GuildUi.IsOpen() and tab == "Bank" and inGuild()
end

local function inside(frame: GuiObject, point: Vector2): boolean
	local p, s = frame.AbsolutePosition, frame.AbsoluteSize
	return point.X >= p.X and point.Y >= p.Y and point.X <= p.X + s.X and point.Y <= p.Y + s.Y
end

local function onDrop(kind: string, key: any, _item: any, point: Vector2?): boolean
	if not bankOpen() or kind ~= "Bag" or not point or not inside(window, point) then
		return false
	end
	OnlineClient.Send("GuildDeposit", key)
	OnlineUi.Sound("ui_click")
	return true
end

local function onContext(kind: string, key: any, _item: any): boolean
	if not bankOpen() or kind ~= "Bag" then
		return false
	end
	OnlineClient.Send("GuildDeposit", key)
	OnlineUi.Sound("ui_click")
	return true
end

local function hook(on: boolean)
	if on == hooked then
		return
	end
	local inv = sibling("InventoryUi")
	if not inv then
		return
	end
	hooked = on
	for _, pair in { { inv.DropHandlers, onDrop }, { inv.ContextHandlers, onContext } } do
		local handlers, fn = pair[1], pair[2]
		if type(handlers) == "table" then
			local at = table.find(handlers, fn)
			if on and not at then
				table.insert(handlers, 1, fn)
			elseif not on and at then
				table.remove(handlers, at)
			end
		end
	end
	if on then
		inv.HintSuffix = HINT
		if type(inv.ToggleInventory) == "function" then
			pcall(inv.ToggleInventory, true)
		end
	elseif inv.HintSuffix == HINT then
		inv.HintSuffix = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------------------------------------

local redraw: () -> ()

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if not child:IsA("UIComponent") then
			child:Destroy()
		end
	end
end

local function drawCreate()
	UiKit.Label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, 24),
		Text = "FOUND A GUILD",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 36),
		Text = `Gather heroes under one banner: a shared bank, weekly guild quests, perks as your guild grows and a hall of your own. Founding costs {OnlineUi.Commas(state and state.CreateCost or Guilds.CreateCost)} gold.`,
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = body,
	})
	local nameBox = textBox({
		Position = UDim2.fromOffset(0, 76),
		Size = UDim2.fromOffset(320, 34),
		PlaceholderText = `Guild name ({Guilds.NameMin}-{Guilds.NameMax} characters)`,
		Parent = body,
	})
	local tagBox = textBox({
		Position = UDim2.fromOffset(330, 76),
		Size = UDim2.fromOffset(110, 34),
		PlaceholderText = "TAG (2-4)",
		Parent = body,
	})
	tagBox:GetPropertyChangedSignal("Text"):Connect(function()
		local upper = string.upper(string.sub(string.gsub(tagBox.Text, "[^%w]", ""), 1, Guilds.TagMax))
		if upper ~= tagBox.Text then
			tagBox.Text = upper
		end
	end)
	OnlineUi.Button({
		Position = UDim2.fromOffset(450, 76),
		Size = UDim2.fromOffset(150, 34),
		Text = "FOUND",
		Parent = body,
	}, true, function()
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("GuildCreate", nameBox.Text, tagBox.Text)
	end)
	UiKit.Label({
		Position = UDim2.fromOffset(0, 130),
		Size = UDim2.new(1, 0, 0, 22),
		Text = "INVITATIONS",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	local invites = if state and type(state.Invites) == "table" then state.Invites else {}
	if #invites == 0 then
		UiKit.Label({
			Position = UDim2.fromOffset(0, 156),
			Size = UDim2.new(1, 0, 0, 20),
			Text = "No invitations. An officer of a guild can invite you with /ginvite.",
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = body,
		})
	end
	for index, inv in invites do
		local row = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, 156 + (index - 1) * 44),
			Size = UDim2.new(1, 0, 0, 38),
			BackgroundColor3 = OnlineUi.Cell,
			Parent = body,
		}, { UiKit.Corner(6) })
		UiKit.Label({
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(1, -230, 1, 0),
			Text = `<b>{OnlineUi.EscapeRich(tostring(inv.Name))}</b> {Guilds.TagText(inv.Tag)}  <font color="#aaa5c8">from {OnlineUi.EscapeRich(tostring(inv.FromName))}</font>`,
			RichText = true,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		OnlineUi.Button({
			Position = UDim2.new(1, -206, 0, 5),
			Size = UDim2.fromOffset(96, 28),
			Text = "JOIN",
			TextSize = 13,
			Parent = row,
		}, true, function()
			OnlineClient.Send("GuildAccept", inv.GuildId)
		end)
		OnlineUi.Button({
			Position = UDim2.new(1, -104, 0, 5),
			Size = UDim2.fromOffset(96, 28),
			Text = "DECLINE",
			TextSize = 13,
			Parent = row,
		}, false, function()
			OnlineClient.Send("GuildDecline", inv.GuildId)
		end)
	end
end

local function drawHeader()
	clear(header)
	if not inGuild() then
		OnlineUi.Title(header, "GUILD", UDim2.fromOffset(0, 0))
		return
	end
	OnlineUi.Title(header, `{string.upper(tostring(state.Name))}  {Guilds.TagText(state.Tag)}`, UDim2.fromOffset(0, 0)).Size = UDim2.fromOffset(520, 26)
	local level = tonumber(state.Level) or 1
	local need = tonumber(state.XpToNext) or 0
	UiKit.Label({
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.fromOffset(200, 16),
		Text = if need > 0 then `Level {level}  ·  {OnlineUi.Commas(state.Xp)} / {OnlineUi.Commas(need)} XP` else `Level {level}  ·  MAX`,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = header,
	})
	bar(header, UDim2.fromOffset(210, 38), UDim2.fromOffset(240, 8), if need > 0 then (tonumber(state.Xp) or 0) / need else 1, GOLD)
	UiKit.Label({
		Position = UDim2.fromOffset(470, 34),
		Size = UDim2.new(1, -470, 0, 16),
		Text = if state.Motd ~= "" then `“{tostring(state.Motd)}”` else "",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(220, 210, 180),
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = header,
	})
end

local function drawRoster()
	local members = if type(state.Members) == "table" then state.Members else {}
	local rank = myRank()
	local list = UiKit.Create("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, -92),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.fromOffset(0, #members * 36),
		Parent = body,
	})
	local online = 0
	for index, m in members do
		if m.Online then
			online += 1
		end
		local row = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, (index - 1) * 36),
			Size = UDim2.new(1, -8, 0, 32),
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = if m.Online then 0.1 else 0.5,
			Parent = list,
		}, { UiKit.Corner(6) })
		UiKit.Label({
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.fromOffset(14, 32),
			Text = "●",
			TextSize = 12,
			TextColor3 = if m.Online then GREEN else Color3.fromRGB(90, 86, 110),
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(26, 0),
			Size = UDim2.fromOffset(230, 32),
			Text = `<font color="{OnlineUi.Hex(RANK_COLORS[m.Rank] or Theme.Subtext)}">{Guilds.RankGlyph[m.Rank] or "●"}</font>  {OnlineUi.EscapeRich(tostring(m.Name))}`,
			RichText = true,
			TextSize = 14,
			TextColor3 = if m.Online then Theme.Text else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(260, 0),
			Size = UDim2.fromOffset(170, 32),
			Text = `{m.Rank}  ·  {className(m.Class)}  ·  Lv {tostring(m.Level)}`,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(430, 0),
			Size = UDim2.fromOffset(100, 32),
			Text = `★ {OnlineUi.Commas(m.Contrib or 0)}`,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = GOLD,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		if m.UserId ~= player.UserId then
			local x = -8
			local function action(text: string, primary: boolean, send: string)
				local button = OnlineUi.Button({
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, x, 0, 4),
					Size = UDim2.fromOffset(74, 24),
					Text = text,
					TextSize = 11,
					Parent = row,
				}, primary, function()
					OnlineUi.Sound("ui_click")
					OnlineClient.Send(send, m.UserId)
				end)
				x -= 80
				return button
			end
			local mine, theirs = Guilds.RankOrder[rank] or 1, Guilds.RankOrder[m.Rank] or 1
			if Guilds.CanDo(rank, "Kick") and theirs < mine then
				action("REMOVE", false, "GuildKick")
			end
			if Guilds.CanDo(rank, "Promote") then
				if m.Rank == "Officer" then
					action("DEMOTE", false, "GuildDemote")
					action("MAKE LEADER", false, "GuildPromote")
				elseif m.Rank == "Member" then
					action("PROMOTE", true, "GuildPromote")
				end
			end
		end
	end
	-- footer: invite, message of the day, hall, leave
	local footer = UiKit.Create("Frame", {
		Position = UDim2.new(0, 0, 1, -84),
		Size = UDim2.new(1, 0, 0, 84),
		BackgroundTransparency = 1,
		Parent = body,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(300, 16),
		Text = `{online} online  ·  {#members} / {Guilds.MaxMembers} members`,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = footer,
	})
	if Guilds.CanDo(rank, "Invite") then
		local inviteBox = textBox({
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.fromOffset(200, 28),
			PlaceholderText = "Hero name",
			Parent = footer,
		})
		OnlineUi.Button({
			Position = UDim2.fromOffset(206, 22),
			Size = UDim2.fromOffset(80, 28),
			Text = "INVITE",
			TextSize = 12,
			Parent = footer,
		}, true, function()
			if inviteBox.Text ~= "" then
				OnlineClient.Send("GuildInvite", inviteBox.Text)
				inviteBox.Text = ""
			end
		end)
	end
	if Guilds.CanDo(rank, "Motd") then
		local motdBox = textBox({
			Position = UDim2.fromOffset(0, 56),
			Size = UDim2.fromOffset(380, 28),
			PlaceholderText = "Message of the day",
			Text = tostring(state.Motd or ""),
			Parent = footer,
		})
		OnlineUi.Button({
			Position = UDim2.fromOffset(386, 56),
			Size = UDim2.fromOffset(60, 28),
			Text = "SET",
			TextSize = 12,
			Parent = footer,
		}, false, function()
			OnlineClient.Send("GuildMotd", motdBox.Text)
		end)
	end
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 22),
		Size = UDim2.fromOffset(150, 28),
		Text = "ENTER GUILD HALL",
		TextSize = 12,
		Parent = footer,
	}, true, function()
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("GuildHall")
	end)
	local leave = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 56),
		Size = UDim2.fromOffset(150, 28),
		Text = if os.clock() < confirmLeaveUntil then "CLICK TO CONFIRM" else "LEAVE GUILD",
		TextSize = 12,
		BackgroundColor3 = Color3.fromRGB(90, 30, 30),
		TextColor3 = Theme.Text,
		Parent = footer,
	}, false, function() end)
	leave.Activated:Connect(function()
		if os.clock() < confirmLeaveUntil then
			confirmLeaveUntil = 0
			OnlineClient.Send("GuildLeave")
		else
			confirmLeaveUntil = os.clock() + 4
			leave.Text = "CLICK TO CONFIRM"
		end
	end)
end

local function drawBank()
	local rank = myRank()
	local slots = tonumber(state.BankSlots) or 0
	local items = if type(state.Bank) == "table" then state.Bank else {}
	UiKit.Label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(400, 22),
		Text = `GUILD GOLD  <font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.Commas(state.Gold or 0)}</font>`,
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	local amount = textBox({
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.fromOffset(140, 30),
		PlaceholderText = "Amount",
		Parent = body,
	})
	amount:GetPropertyChangedSignal("Text"):Connect(function()
		local digits = string.gsub(amount.Text, "%D", "")
		if digits ~= amount.Text then
			amount.Text = digits
		end
	end)
	OnlineUi.Button({
		Position = UDim2.fromOffset(148, 30),
		Size = UDim2.fromOffset(100, 30),
		Text = "DEPOSIT",
		TextSize = 12,
		Parent = body,
	}, true, function()
		local n = tonumber(amount.Text)
		if n and n > 0 then
			OnlineClient.Send("GuildDepositGold", math.floor(n))
			amount.Text = ""
		end
	end)
	local canGold = tonumber(state.CanWithdrawGold) or 0
	if Guilds.CanDo(rank, "WithdrawGold") then
		OnlineUi.Button({
			Position = UDim2.fromOffset(254, 30),
			Size = UDim2.fromOffset(100, 30),
			Text = "WITHDRAW",
			TextSize = 12,
			Parent = body,
		}, false, function()
			local n = tonumber(amount.Text)
			if n and n > 0 then
				OnlineClient.Send("GuildWithdrawGold", math.floor(n))
				amount.Text = ""
			end
		end)
	end
	UiKit.Label({
		Position = UDim2.fromOffset(364, 30),
		Size = UDim2.new(1, -364, 0, 30),
		Text = if rank == "Leader"
			then "You may take gold and items freely."
			elseif rank == "Officer" then `Officers may take items, and {OnlineUi.Commas(canGold)} more gold today.`
			else "Members deposit; officers and the leader take.",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Parent = body,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.new(1, 0, 0, 18),
		Text = `ITEMS  ({slots} slots)  ·  right-click or drag a bag item here to deposit{if Guilds.CanDo(rank, "Withdraw") then "  ·  click a slot to take it" else ""}`,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	local social = sibling("SocialUi")
	local columns = math.floor((WIDTH - 40 + GAP) / (CELL + GAP))
	for slot = 1, slots do
		local item = items[slot]
		local col, row = (slot - 1) % columns, math.floor((slot - 1) / columns)
		local props = { Position = UDim2.fromOffset(col * (CELL + GAP), 100 + row * (CELL + GAP)) }
		local cell: Frame
		if social and type(social.ItemCell) == "function" then
			cell = social.ItemCell(body, CELL, if type(item) == "table" then item else nil, props)
		else
			props.Size = UDim2.fromOffset(CELL, CELL)
			props.BackgroundColor3 = OnlineUi.Cell
			props.Parent = body
			cell = UiKit.Create("Frame", props, { UiKit.Corner(6) })
		end
		if type(item) == "table" and Guilds.CanDo(rank, "Withdraw") then
			local click = UiKit.Create("TextButton", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Text = "",
				ZIndex = 3,
				Parent = cell,
			})
			click.Activated:Connect(function()
				OnlineUi.Sound("ui_click")
				OnlineClient.Send("GuildWithdraw", slot)
			end)
			click.MouseEnter:Connect(function()
				local tooltip = sibling("ItemTooltip")
				if tooltip then
					pcall(tooltip.Show, item, cell)
				end
			end)
			click.MouseLeave:Connect(function()
				local tooltip = sibling("ItemTooltip")
				if tooltip then
					pcall(tooltip.Hide)
				end
			end)
		end
	end
end

local function drawQuests()
	UiKit.Label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(400, 22),
		Text = "WEEKLY GUILD QUESTS",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(240, 22),
		Text = `Resets in {duration(tonumber(state.WeekEndsIn) or 0)}`,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = body,
	})
	for index, q in (if type(state.Quests) == "table" then state.Quests else {}) do
		local y = 30 + (index - 1) * 62
		local row = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, 56),
			BackgroundColor3 = OnlineUi.Cell,
			Parent = body,
		}, { UiKit.Corner(6) })
		UiKit.Label({
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -24, 0, 20),
			Text = `{if q.Done then "✚" else "●"}  {q.Text}`,
			TextSize = 14,
			TextColor3 = if q.Done then GREEN else Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 6),
			Size = UDim2.fromOffset(260, 20),
			Text = `+{OnlineUi.Commas(q.Xp)} guild XP  ·  +{OnlineUi.Commas(q.Gold)} gold to the bank`,
			Font = Enum.Font.GothamMedium,
			TextSize = 11,
			TextColor3 = GOLD,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		bar(row, UDim2.fromOffset(12, 34), UDim2.new(1, -120, 0, 10), (tonumber(q.Have) or 0) / math.max(tonumber(q.Need) or 1, 1), if q.Done then GREEN else GOLD)
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 29),
			Size = UDim2.fromOffset(100, 20),
			Text = `{OnlineUi.Commas(q.Have)} / {OnlineUi.Commas(q.Need)}`,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
	end
	UiKit.Label({
		Position = UDim2.fromOffset(0, 226),
		Size = UDim2.fromOffset(400, 22),
		Text = "GUILD PERKS",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(160, 226),
		Size = UDim2.new(1, -160, 0, 22),
		Text = "Members earn guild XP for every kill, quest, event and dungeon.",
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})
	for index, p in (if type(state.Perks) == "table" then state.Perks else {}) do
		local col, row = (index - 1) % 2, math.floor((index - 1) / 2)
		UiKit.Label({
			Position = UDim2.new(col * 0.5, 0, 0, 254 + row * 24),
			Size = UDim2.new(0.5, -8, 0, 22),
			Text = `<font color="{OnlineUi.Hex(if p.Active then GREEN else Theme.Subtext)}">{if p.Active then "✚" else "Lv " .. tostring(p.Level)}</font>  {OnlineUi.EscapeRich(tostring(p.Text))}`,
			RichText = true,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = if p.Active then Theme.Text else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = body,
		})
	end
end

local function chatText(entry: any): string
	local rankColor = RANK_COLORS[entry.Rank] or Theme.Subtext
	return `<font color="{OnlineUi.Hex(rankColor)}">{Guilds.RankGlyph[entry.Rank] or "●"}</font> <b>{OnlineUi.EscapeRich(tostring(entry.From))}</b>: {OnlineUi.EscapeRich(tostring(entry.Text))}`
end

local function refillChat()
	if not chatLog or not chatLog.Parent then
		return
	end
	clear(chatLog)
	local y = 0
	for _, entry in chatLines do
		local label = UiKit.Label({
			Position = UDim2.fromOffset(4, y),
			Size = UDim2.new(1, -12, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Text = chatText(entry),
			RichText = true,
			TextWrapped = true,
			Font = Enum.Font.GothamMedium,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = chatLog,
		})
		y += math.max(label.TextBounds.Y, 18) + 4
	end
	chatLog.CanvasSize = UDim2.fromOffset(0, y + 8)
	chatLog.CanvasPosition = Vector2.new(0, math.max(y - chatLog.AbsoluteSize.Y + 8, 0))
end

local function drawChat()
	chatLog = UiKit.Create("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, -44),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		Parent = body,
	}, { UiKit.Corner(6) })
	chatBox = textBox({
		Position = UDim2.new(0, 0, 1, -36),
		Size = UDim2.new(1, -110, 0, 34),
		PlaceholderText = "Say something to the guild (or /g in chat)",
		Parent = body,
	})
	local function send()
		local text = chatBox.Text
		if text ~= "" then
			OnlineClient.Send("GuildChat", text)
			chatBox.Text = ""
		end
	end
	chatBox.FocusLost:Connect(function(enter)
		if enter then
			send()
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 1, -36),
		Size = UDim2.fromOffset(100, 34),
		Text = "SEND",
		TextSize = 13,
		Parent = body,
	}, true, send)
	task.defer(refillChat)
end

local function drawLog()
	local entries = if type(state.Log) == "table" then state.Log else {}
	local list = UiKit.Create("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.fromOffset(0, #entries * 24),
		Parent = body,
	})
	for index, entry in entries do
		local when = DateTime.fromUnixTimestamp(tonumber(entry.T) or 0):FormatLocalTime("MMM D HH:mm", "en-us")
		UiKit.Label({
			Position = UDim2.fromOffset(0, (index - 1) * 24),
			Size = UDim2.new(1, -8, 0, 22),
			Text = `<font color="#aaa5c8">{when}</font>   {OnlineUi.EscapeRich(tostring(entry.Text))}`,
			RichText = true,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = list,
		})
	end
end

redraw = function()
	if not window then
		return
	end
	drawHeader()
	clear(body)
	tabBar.Visible = inGuild()
	for name, button in tabButtons do
		local on = name == tab
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then OnlineUi.Ink else Theme.Text
	end
	if not inGuild() then
		body.Position = UDim2.fromOffset(20, 70)
		body.Size = UDim2.new(1, -40, 1, -86)
		drawCreate()
		hook(false)
		return
	end
	body.Position = UDim2.fromOffset(20, 110)
	body.Size = UDim2.new(1, -40, 1, -126)
	if tab == "Roster" then
		drawRoster()
	elseif tab == "Bank" then
		drawBank()
	elseif tab == "Quests" then
		drawQuests()
	elseif tab == "Chat" then
		drawChat()
	else
		drawLog()
	end
	hook(window.Visible and tab == "Bank")
end

function GuildUi.Toggle(open: boolean?)
	if not window then
		return
	end
	local want = if open == nil then not window.Visible else open
	window.Visible = want
	if want then
		OnlineClient.Send("GuildGet")
		OnlineUi.Sound("ui_click")
		redraw()
	else
		hook(false)
	end
end

local function build()
	gui = OnlineUi.Gui("OnlineGuild", 34)
	window = OnlineUi.Window({
		Name = "GuildWindow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Visible = false,
		Parent = gui,
	})
	pcall(UiKit.AutoScale, window, 900)
	OnlineUi.CloseButton(window, function()
		GuildUi.Toggle(false)
	end)
	header = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -80, 0, 54),
		BackgroundTransparency = 1,
		Parent = window,
	})
	tabBar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 72),
		Size = UDim2.new(1, -40, 0, 30),
		BackgroundTransparency = 1,
		Parent = window,
	})
	for index, name in TABS do
		tabButtons[name] = OnlineUi.Button({
			Position = UDim2.fromOffset((index - 1) * 112, 0),
			Size = UDim2.fromOffset(104, 28),
			Text = string.upper(name),
			TextSize = 12,
			Parent = tabBar,
		}, false, function()
			tab = name
			OnlineUi.Sound("ui_click")
			redraw()
		end)
	end
	body = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 110),
		Size = UDim2.new(1, -40, 1, -126),
		BackgroundTransparency = 1,
		Parent = window,
	})
end

-- Echo a guild line into the Roblox chat window (a local system message; the text was filtered by the server).
local function echoToChat(entry: any)
	pcall(function()
		local channels = TextChatService:FindFirstChild("TextChannels")
		local system = channels and channels:FindFirstChild("RBXSystem")
		if system and system:IsA("TextChannel") then
			local tag = if inGuild() then Guilds.TagText(state.Tag) .. " " else "[Guild] "
			system:DisplaySystemMessage(`<font color="{OnlineUi.Hex(GUILD_CHAT)}">{OnlineUi.EscapeRich(tag)}{OnlineUi.EscapeRich(tostring(entry.From))}: {OnlineUi.EscapeRich(tostring(entry.Text))}</font>`)
		end
	end)
end

function GuildUi.Start()
	if started then
		return
	end
	started = true
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Guild" and type(data) == "table" then
			local wasIn = inGuild()
			state = data
			if not inGuild() and wasIn then
				tab = "Roster"
				chatLines = {}
			end
			-- don't wipe a half-typed chat line: the CHAT tab only redraws its log
			if window.Visible then
				if tab == "Chat" and inGuild() and chatBox and chatBox.Parent and chatBox:IsFocused() then
					drawHeader()
				else
					redraw()
				end
			end
		elseif kind == "GuildChat" and type(data) == "table" then
			table.insert(chatLines, data)
			while #chatLines > CHAT_KEEP do
				table.remove(chatLines, 1)
			end
			if window.Visible and tab == "Chat" then
				refillChat()
			end
			echoToChat(data)
		elseif kind == "GuildInvite" and type(data) == "table" then
			local social = sibling("SocialUi")
			if social and type(social.Prompt) == "function" then
				social.Prompt(
					string.format('<font color="%s">%s</font> invites you to join <b>%s</b> %s', OnlineUi.Hex(GOLD),
						OnlineUi.EscapeRich(tostring(data.FromName or "Someone")), OnlineUi.EscapeRich(tostring(data.Name or "a guild")),
						OnlineUi.EscapeRich(Guilds.TagText(data.Tag))),
					function()
						OnlineClient.Send("GuildAccept", data.GuildId)
					end,
					function()
						OnlineClient.Send("GuildDecline", data.GuildId)
					end,
					os.clock() + (tonumber(data.Expires) or 60)
				)
			end
		elseif kind == "OpenScreen" and type(data) == "table" and data.Screen == "Guild" then
			GuildUi.Toggle(true)
		elseif kind == "InWorld" and data ~= true then
			GuildUi.Toggle(false)
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Guild", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			GuildUi.Toggle()
		end
	end)
	task.defer(function()
		OnlineClient.Send("GuildGet")
	end)
end

return GuildUi
