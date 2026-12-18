-- Pantheon Online (ONLINE.md "Wave 3: the Living World", stream C): the social layer on the client.
--  * Party frames (left edge, while you're in a party in the world or a dungeon run): the painted Vessel portrait
--    (OnlineUi.Medallion), hero name, level, HP bar (character Health / MaxHealth), zone (or "In a dungeon" / "Away"),
--    a gold star on the leader, a red chip while they fight. Click a frame to open the Social panel.
--  * P: the Social panel. PARTY (members: inspect, trade, promote, kick; leave; pending invites to accept),
--    FINDER (the group finder: list yourself / your party under an activity, ask to join others' listings, answer
--    join requests; also prompted at the top of the screen),
--    NEARBY (heroes in your zone, nearest first: invite, inspect, trade), FRIENDS (your Roblox friends on this server).
--    A footer toggle shows your own nameplate (Nameplates.SetShowSelf).
--  * Invite prompts (OnlineEvent "PartyInvite"): accept / decline cards at the top of the screen, with a timer.
--    SocialUi.Prompt is shared with TradeUi's trade requests.
--  * Inspect (OnlineEvent "Inspect", from the INSPECT buttons or /inspect <name>): a read-only card of the hero: level,
--    Vessel, title, the 11 equipment slots (hover for ItemTooltip) and the ability loadout with ranks.
--  * Class tags: party frames, every list row and the inspect card show the hero's class (a badge in the class colour
--    with its glyph on the portrait, "◆ Guardian · Bulwark" beside the name), from the player attributes OnlineClass /
--    OnlineSpec (TalentService) or the server's Class field.
-- Everything is a request (OnlineAction PartyInvite / PartyAccept / PartyDecline / PartyLeave / PartyKick /
-- PartyPromote / Inspect / TradeRequest); the server validates and answers with "Party" / "Inspect" / "Toast".
-- API: SocialUi.Start(), SocialUi.Toggle(open?), SocialUi.Prompt(text, onAccept, onDecline, expiresAt?) -> dismiss(),
--      SocialUi.ItemCell(parent, size, item?, props?) -> Frame (rarity-bordered item icon with tooltip; TradeUi),
--      SocialUi.Party() -> the latest "Party" data, SocialUi.Inspect(userId)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions")) :: any
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))

local SocialUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local PARTY = Color3.fromRGB(90, 230, 120)
local COMBAT = Color3.fromRGB(255, 80, 70)
local NEARBY_RANGE = 160
local ROW_H = 58

local gui: ScreenGui
local framesRoot: Frame
local window: Frame
local tabButtons: { [string]: TextButton } = {}
local list: ScrollingFrame
local footerLeave: TextButton
local selfToggle: TextButton
local promptRoot: Frame
local inspectWindow: Frame
local inspectBody: Frame

local party: any = { Id = false, Members = {}, Invites = {} }
local tab = "Party"
local started = false
local friendCache: { [number]: boolean } = {}
local friendPending: { [number]: boolean } = {}
local frames: { [number]: any } = {}
local lastBuild = 0
-- group finder (server: PartyService "Finder" / "PartyJoinRequest")
local finder: any = { Listings = {} }
local joinRequests: { any } = {}
local ACTIVITY_ORDER = { "Questing", "WorldBoss", "Events", "Dungeon" }
local ACTIVITY_LABEL = { Questing = "Questing", WorldBoss = "World Boss", Events = "World Events", Dungeon = "Dungeon" }

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

-- The Faction War banner (FactionService's player attribute Faction) for a row's sub-line.
local function factionText(p: Player): string
	local faction = p:GetAttribute("Faction")
	return if faction == "Concord" then "  ·  ★ Concord" elseif faction == "Pact" then "  ·  ▼ Pact" else ""
end

local function heroName(p: Player): string
	local name = p:GetAttribute("OnlineHero")
	return if typeof(name) == "string" and name ~= "" then name else p.DisplayName
end

local function zoneName(zoneId: any): string
	if typeof(zoneId) ~= "string" then
		return ""
	end
	local MapKit = sibling("MapKit")
	if MapKit and type(MapKit.ZoneName) == "function" then
		local ok, name = pcall(MapKit.ZoneName, zoneId)
		if ok and typeof(name) == "string" and name ~= "" then
			return name
		end
	end
	return OnlineUi.Prettify(zoneId)
end

local function rootOf(p: Player): BasePart?
	local character = p.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function distanceTo(p: Player): number?
	local a, b = rootOf(player), rootOf(p)
	return if a and b then (a.Position - b.Position).Magnitude else nil
end

function SocialUi.Party(): any
	return party
end

function SocialUi.Inspect(userId: number)
	OnlineClient.Send("Inspect", userId)
end

----------------------------------------------------------------------------------------------------
-- Shared bits
----------------------------------------------------------------------------------------------------

local function smallButton(parent: Instance, text: string, primary: boolean, width: number, onClick: () -> ()): TextButton
	return OnlineUi.Button({
		Size = UDim2.fromOffset(width, 26),
		Text = text,
		TextSize = 12,
		Parent = parent,
	}, primary, function()
		OnlineUi.Sound("ui_click")
		onClick()
	end)
end

-- A rarity-bordered item icon; hover shows the tooltip. Empty when item is nil.
function SocialUi.ItemCell(parent: Instance, size: number, item: any?, props: { [string]: any }?): Frame
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = OnlineUi.Cell
	p.Parent = parent
	local color = if item then OnlineUi.RarityColor(item.Rarity) else Theme.PanelStroke
	local cell = UiKit.Create("Frame", p, { UiKit.Corner(6), UiKit.Stroke(color, if item then 2 else 1) })
	if item then
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), color:Lerp(Color3.new(1, 1, 1), 0.4)),
			Rotation = 90,
			Transparency = NumberSequence.new(0),
			Parent = cell,
		})
		local image, glyph = OnlineUi.ItemIcon(item)
		if image then
			UiKit.Create("ImageLabel", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.82, 0.82),
				BackgroundTransparency = 1,
				ScaleType = Enum.ScaleType.Fit,
				Image = image,
				Parent = cell,
			})
		else
			UiKit.Label({
				Size = UDim2.fromScale(1, 1),
				Text = glyph,
				TextSize = math.floor(size * 0.45),
				TextColor3 = color,
				Parent = cell,
			})
		end
		if tonumber(item.ItemLevel) then
			UiKit.Label({
				AnchorPoint = Vector2.new(1, 1),
				Position = UDim2.new(1, -3, 1, -1),
				Size = UDim2.fromOffset(size, 12),
				Text = tostring(item.ItemLevel),
				TextSize = 10,
				TextXAlignment = Enum.TextXAlignment.Right,
				TextColor3 = Theme.Subtext,
				TextStrokeTransparency = 0.4,
				Parent = cell,
			})
		end
		cell.MouseEnter:Connect(function()
			ItemTooltip.Show(item, cell)
		end)
		cell.MouseLeave:Connect(function()
			ItemTooltip.Hide()
		end)
	end
	return cell
end

----------------------------------------------------------------------------------------------------
-- Prompts (party invites, trade requests)
----------------------------------------------------------------------------------------------------

function SocialUi.Prompt(text: string, onAccept: () -> (), onDecline: () -> (), expiresAt: number?): () -> ()
	if not promptRoot then
		return function() end
	end
	local card = OnlineUi.Window({
		Size = UDim2.fromOffset(380, 92),
		Parent = promptRoot,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.new(1, -32, 0, 36),
		Text = text,
		RichText = true,
		TextWrapped = true,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local timer = UiKit.Create("Frame", {
		Position = UDim2.new(0, 16, 1, -6),
		Size = UDim2.new(1, -32, 0, 2),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = card,
	})
	local done = false
	local function dismiss()
		if done then
			return
		end
		done = true
		card:Destroy()
	end
	OnlineUi.Button({
		Position = UDim2.new(1, -194, 1, -42),
		Size = UDim2.fromOffset(86, 28),
		Text = "ACCEPT",
		TextSize = 13,
		Parent = card,
	}, true, function()
		if not done then
			OnlineUi.Sound("ui_click")
			dismiss()
			onAccept()
		end
	end)
	OnlineUi.Button({
		Position = UDim2.new(1, -100, 1, -42),
		Size = UDim2.fromOffset(84, 28),
		Text = "DECLINE",
		TextSize = 13,
		Parent = card,
	}, false, function()
		if not done then
			dismiss()
			onDecline()
		end
	end)
	OnlineUi.Sound("ui_click")
	if expiresAt then
		local total = math.max(expiresAt - os.time(), 1)
		TweenService:Create(timer, TweenInfo.new(total, Enum.EasingStyle.Linear), { Size = UDim2.new(0, 0, 0, 2) }):Play()
		task.delay(total, dismiss)
	end
	return dismiss
end

----------------------------------------------------------------------------------------------------
-- Party frames (left edge)
----------------------------------------------------------------------------------------------------

-- Class tags (ONLINE.md "Talents and specializations"): a round badge in the class colour with its glyph on a portrait,
-- and "◆ Guardian · Bulwark" beside names. The class comes from the player attribute OnlineClass (TalentService) or the
-- server's Class field; the specialization from OnlineSpec.
local classModules: any = nil
local function classModules_(): any
	if classModules == nil then
		local ok, result = pcall(function()
			local online = Shared:WaitForChild("Online")
			local classes = require(online:WaitForChild("Classes")) :: any
			local talents = online:FindFirstChild("Talents")
			local okTalents, talentsModule = false, nil
			if talents then
				okTalents, talentsModule = pcall(require, talents)
			end
			return { Classes = classes, Talents = if okTalents then talentsModule else nil }
		end)
		classModules = if ok then result else false
	end
	return classModules or nil
end

local function classDef(classId: any): any
	local m = classModules_()
	return if m and typeof(classId) == "string" then m.Classes.Get(classId) else nil
end

local function playerClass(p: Player?, fallback: any): any
	local value = p and p:GetAttribute("OnlineClass")
	return if typeof(value) == "string" and value ~= "" then value else fallback
end

local function playerSpec(p: Player?): string?
	local value = p and p:GetAttribute("OnlineSpec")
	return if typeof(value) == "string" and value ~= "" then value else nil
end

local function specName(specId: any): string?
	local m = classModules_()
	local spec = m and m.Talents and typeof(specId) == "string" and m.Talents.GetSpec(specId)
	return if spec then spec.Name else nil
end

-- "◆ Guardian · Bulwark" as rich text in the class colour ("" without a class).
local function classText(classId: any, specId: any?, size: number?): string
	local def = classDef(classId)
	if not def then
		return ""
	end
	local spec = specName(specId)
	return string.format('<font size="%d" color="#%s">%s %s%s</font>', size or 12, OnlineUi.Hex(def.Color), def.Glyph,
		def.DisplayName, if spec then "  ·  " .. spec else "")
end

local function classTag(parent: Instance, size: number, position: UDim2): Frame
	local tag = UiKit.Create("Frame", {
		Name = "ClassTag",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = GOLD,
		Visible = false,
		ZIndex = 4,
		Parent = parent,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(OnlineUi.Ink, 1.5) })
	UiKit.Label({
		Name = "Glyph",
		Size = UDim2.fromScale(1, 1),
		Text = "",
		TextSize = math.floor(size * 0.62),
		TextColor3 = OnlineUi.Ink,
		ZIndex = 5,
		Parent = tag,
	})
	return tag
end

local function setClassTag(tag: Frame?, classId: any)
	if not tag then
		return
	end
	local def = classDef(classId)
	tag.Visible = def ~= nil
	if def then
		tag.BackgroundColor3 = def.Color
		local glyph = tag:FindFirstChild("Glyph")
		if glyph and glyph:IsA("TextLabel") then
			glyph.Text = def.Glyph
		end
	end
end

local function memberPlayer(member: any): Player?
	return if type(member) == "table" then Players:GetPlayerByUserId(tonumber(member.UserId) or 0) else nil
end

local function buildFrame(member: any): any
	local holder = UiKit.Create("TextButton", {
		Size = UDim2.fromOffset(236, 58),
		BackgroundColor3 = Color3.fromRGB(16, 14, 26),
		BackgroundTransparency = 0.15,
		AutoButtonColor = false,
		Text = "",
		Parent = framesRoot,
	}, { UiKit.Corner(10), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	holder.Activated:Connect(function()
		SocialUi.Toggle(true)
	end)
	local medallion = OnlineUi.Medallion(holder, 44, member.ChampionId, { Position = UDim2.fromOffset(7, 7) })
	local tag = classTag(holder, 18, UDim2.fromOffset(46, 46))
	setClassTag(tag, playerClass(memberPlayer(member), member.Class))
	local leader = UiKit.Label({
		Position = UDim2.fromOffset(34, 0),
		Size = UDim2.fromOffset(20, 20),
		Text = "★",
		TextSize = 15,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.3,
		ZIndex = 3,
		Visible = false,
		Parent = holder,
	})
	local name = UiKit.Label({
		Position = UDim2.fromOffset(58, 6),
		Size = UDim2.fromOffset(140, 16),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = holder,
	})
	local level = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 6),
		Size = UDim2.fromOffset(40, 16),
		Text = "",
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = holder,
	})
	local bar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(58, 25),
		Size = UDim2.new(1, -66, 0, 10),
		BackgroundColor3 = Color3.fromRGB(26, 22, 34),
		BorderSizePixel = 0,
		Parent = holder,
	}, { UiKit.Corner(4), UiKit.Stroke(Color3.new(0, 0, 0), 1) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = PARTY,
		BorderSizePixel = 0,
		Parent = bar,
	}, { UiKit.Corner(4) })
	local zone = UiKit.Label({
		Position = UDim2.fromOffset(58, 38),
		Size = UDim2.new(1, -86, 0, 14),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = holder,
	})
	local combat = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 37),
		Size = UDim2.fromOffset(16, 16),
		Text = "×",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = COMBAT,
		Visible = false,
		Parent = holder,
	})
	return { Holder = holder, Medallion = medallion, Leader = leader, Name = name, Level = level, Fill = fill, Zone = zone, Combat = combat, ChampionId = member.ChampionId, ClassTag = tag }
end

local function rebuildFrames()
	for _, f in frames do
		f.Holder:Destroy()
	end
	frames = {}
	if not party.Id then
		return
	end
	for order, member in party.Members or {} do
		if tonumber(member.UserId) ~= player.UserId then
			local f = buildFrame(member)
			f.Holder.LayoutOrder = order
			frames[tonumber(member.UserId) :: number] = f
		end
	end
end

local function updateFrames()
	local show = party.Id and (player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true)
		and player:GetAttribute("LfgGroup") == nil -- a Dungeon Finder group: RaidUi's group frames instead
	framesRoot.Visible = show == true and next(frames) ~= nil
	if not framesRoot.Visible then
		return
	end
	local myZone = player:GetAttribute("OnlineZone")
	for userId, f in frames do
		local p = Players:GetPlayerByUserId(userId)
		local member = nil
		for _, m in party.Members or {} do
			if tonumber(m.UserId) == userId then
				member = m
			end
		end
		f.Leader.Visible = tonumber(party.Leader) == userId
		if not p then
			f.Name.Text = member and member.Hero or "?"
			f.Zone.Text = "Away"
			f.Fill.Size = UDim2.fromScale(0, 1)
			f.Holder.BackgroundTransparency = 0.5
			setClassTag(f.ClassTag, member and member.Class)
			continue
		end
		f.Holder.BackgroundTransparency = 0.15
		f.Name.Text = heroName(p)
		local lvl = tonumber(p:GetAttribute("OnlineLevel")) or (member and member.Level)
		f.Level.Text = if lvl then "Lv " .. tostring(lvl) else ""
		local champion = p:GetAttribute("ChampionId") or (member and member.ChampionId)
		if champion ~= f.ChampionId then
			f.ChampionId = champion
			OnlineUi.SetMedallion(f.Medallion, champion)
		end
		setClassTag(f.ClassTag, playerClass(p, member and member.Class))
		local character = p.Character
		local maxHealth = math.max(tonumber(character and character:GetAttribute("MaxHealth")) or 1, 1)
		local health = math.clamp(tonumber(character and character:GetAttribute("Health")) or 0, 0, maxHealth)
		f.Fill.Size = UDim2.fromScale(if character then health / maxHealth else 0, 1)
		f.Fill.BackgroundColor3 = if health / maxHealth < 0.3 then Color3.fromRGB(240, 90, 70) else PARTY
		local zoneId = p:GetAttribute("OnlineZone")
		if p:GetAttribute("InOnlineRun") == true then
			f.Zone.Text = "In a dungeon"
		elseif p:GetAttribute("InWorld") ~= true then
			f.Zone.Text = "Away"
		else
			local text = zoneName(zoneId)
			if zoneId == myZone then
				local d = distanceTo(p)
				text ..= if d then string.format("  ·  %d m", math.floor(d / 3.5 + 0.5)) else ""
			end
			f.Zone.Text = text
		end
		if character and health <= 0 then
			f.Zone.Text = "Dead"
		end
		f.Combat.Visible = p:GetAttribute("Fighting") == true
	end
end

----------------------------------------------------------------------------------------------------
-- Social panel
----------------------------------------------------------------------------------------------------

local function isFriend(p: Player): boolean?
	local cached = friendCache[p.UserId]
	if cached ~= nil then
		return cached
	end
	if not friendPending[p.UserId] then
		friendPending[p.UserId] = true
		task.spawn(function()
			local ok, result = pcall(player.IsFriendsWith, player, p.UserId)
			friendCache[p.UserId] = ok and result == true
			friendPending[p.UserId] = nil
			if window and window.Visible and tab == "Friends" then
				lastBuild = 0
			end
		end)
	end
	return nil
end

local function inMyParty(userId: number): boolean
	for _, m in party.Members or {} do
		if tonumber(m.UserId) == userId then
			return true
		end
	end
	return false
end

local function amLeader(): boolean
	return party.Id ~= false and party.Id ~= nil and tonumber(party.Leader) == player.UserId
end

local function addRow(order: number, entry: any)
	local row = UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, ROW_H),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.2,
		Parent = list,
	}, { UiKit.Corner(8) })
	if entry.Accent then
		UiKit.Stroke(entry.Accent, 1).Parent = row
	end
	OnlineUi.Medallion(row, 44, entry.ChampionId, { Position = UDim2.fromOffset(7, 7) })
	setClassTag(classTag(row, 18, UDim2.fromOffset(46, 46)), entry.Class)
	UiKit.Label({
		Position = UDim2.fromOffset(60, 8),
		Size = UDim2.new(1, -330, 0, 20),
		Text = (if entry.Leader then "★ " else "") .. OnlineUi.EscapeRich(entry.Name)
			.. (if entry.Class then "   " .. classText(entry.Class, entry.Spec) else ""),
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = entry.NameColor or Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(60, 30),
		Size = UDim2.new(1, -330, 0, 16),
		Text = entry.Sub or "",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	local buttons = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(270, 26),
		BackgroundTransparency = 1,
		Parent = row,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 6),
		}),
	})
	for index, b in entry.Buttons or {} do
		local button = smallButton(buttons, b.Text, b.Primary == true, b.Width or 64, b.Fn)
		button.LayoutOrder = index
	end
end

local function note(order: number, text: string)
	UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, 40),
		Text = text,
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		Parent = list,
	})
end

local function header(order: number, text: string)
	UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, 22),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = list,
	})
end

local function playerButtons(p: Player, canInvite: boolean): { any }
	local out = {}
	if canInvite then
		table.insert(out, { Text = "INVITE", Primary = true, Fn = function()
			OnlineClient.Send("PartyInvite", p.UserId)
		end })
	end
	table.insert(out, { Text = "INSPECT", Fn = function()
		OnlineClient.Send("Inspect", p.UserId)
	end, Width = 70 })
	if p:GetAttribute("InWorld") == true and player:GetAttribute("InWorld") == true then
		table.insert(out, { Text = "TRADE", Fn = function()
			OnlineClient.Send("TradeRequest", p.UserId)
		end })
		if p:GetAttribute("OnlineZone") == player:GetAttribute("OnlineZone") then
			-- a duel (DuelService / DuelUi): the server checks range and who's busy
			table.insert(out, { Text = "DUEL", Width = 54, Fn = function()
				OnlineClient.Send("DuelChallenge", p.UserId)
			end })
		end
	end
	return out
end

local function canInvite(p: Player): boolean
	local partyFull = party.Id and #(party.Members or {}) >= 4
	return not inMyParty(p.UserId) and (not party.Id or amLeader()) and not partyFull
		and p:GetAttribute("OnlineSlot") ~= nil and (p:GetAttribute("PartyId") == nil or p:GetAttribute("PartyId") == "")
end

local function buildList()
	lastBuild = os.clock()
	for _, child in list:GetChildren() do
		if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
	for name, button in tabButtons do
		local on = name == tab
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then OnlineUi.Ink else Theme.Text
	end
	footerLeave.Visible = tab == "Party" and party.Id ~= false and party.Id ~= nil
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	if tab == "Party" then
		local invites = party.Invites or {}
		if #invites > 0 then
			header(nextOrder(), "INVITES")
			for _, invite in invites do
				local from = Players:GetPlayerByUserId(tonumber(invite.FromUserId) or 0)
				addRow(nextOrder(), {
					Name = tostring(invite.FromName or "?"),
					ChampionId = from and from:GetAttribute("ChampionId"),
					Class = playerClass(from, nil),
					Spec = playerSpec(from),
					Sub = "invites you to their party",
					Accent = GOLD,
					Buttons = {
						{ Text = "ACCEPT", Primary = true, Width = 74, Fn = function()
							OnlineClient.Send("PartyAccept", invite.FromUserId)
						end },
						{ Text = "DECLINE", Width = 74, Fn = function()
							OnlineClient.Send("PartyDecline", invite.FromUserId)
						end },
					},
				})
			end
		end
		if not party.Id then
			note(nextOrder(), "You're not in a party. Invite heroes from NEARBY or FRIENDS, or type /invite <name> in chat.")
			return
		end
		header(nextOrder(), string.format("PARTY  %d / 4", #(party.Members or {})))
		for _, member in party.Members or {} do
			local userId = tonumber(member.UserId) or 0
			local p = Players:GetPlayerByUserId(userId)
			local me = userId == player.UserId
			local buttons = {}
			if p and not me then
				buttons = playerButtons(p, false)
				if amLeader() then
					table.insert(buttons, { Text = "LEAD", Width = 54, Fn = function()
						OnlineClient.Send("PartyPromote", userId)
					end })
					table.insert(buttons, { Text = "KICK", Width = 50, Fn = function()
						OnlineClient.Send("PartyKick", userId)
					end })
				end
			end
			local level = (p and tonumber(p:GetAttribute("OnlineLevel"))) or member.Level
			local where = if p then zoneName(p:GetAttribute("OnlineZone")) else "Away"
			addRow(nextOrder(), {
				Name = tostring(member.Hero or member.Name or "?") .. (if me then "  (you)" else ""),
				NameColor = if me then GOLD else PARTY,
				ChampionId = (p and p:GetAttribute("ChampionId")) or member.ChampionId,
				Class = playerClass(p, member.Class),
				Spec = playerSpec(p),
				Sub = string.format("Level %s  ·  %s", tostring(level or "?"), where),
				Leader = tonumber(party.Leader) == userId,
				Accent = PARTY,
				Buttons = buttons,
			})
		end
	elseif tab == "Nearby" then
		local nearby = {}
		local myZone = player:GetAttribute("OnlineZone")
		for _, p in Players:GetPlayers() do
			if p ~= player and p:GetAttribute("InWorld") == true and p:GetAttribute("OnlineZone") == myZone then
				local d = distanceTo(p)
				if d and d <= NEARBY_RANGE then
					table.insert(nearby, { Player = p, Distance = d })
				end
			end
		end
		table.sort(nearby, function(a, b)
			return a.Distance < b.Distance
		end)
		if #nearby == 0 then
			note(nextOrder(), "No heroes nearby.")
			return
		end
		for _, entry in nearby do
			local p = entry.Player
			local title = p:GetAttribute("Title")
			addRow(nextOrder(), {
				Name = heroName(p),
				NameColor = if inMyParty(p.UserId) then PARTY else nil,
				ChampionId = p:GetAttribute("ChampionId"),
				Class = playerClass(p, nil),
				Spec = playerSpec(p),
				Sub = string.format("Level %s  ·  %d m%s%s", tostring(p:GetAttribute("OnlineLevel") or "?"), math.floor(entry.Distance / 3.5 + 0.5),
					factionText(p), if typeof(title) == "string" and title ~= "" then "  ·  " .. title else ""),
				Buttons = playerButtons(p, canInvite(p)),
			})
		end
	elseif tab == "Finder" then
		local mine
		for _, l in finder.Listings or {} do
			if tonumber(l.UserId) == player.UserId then
				mine = l
			end
		end
		local inParty = party.Id ~= false and party.Id ~= nil
		header(nextOrder(), if inParty then "LIST YOUR PARTY" else "LOOK FOR A GROUP")
		if inParty and not amLeader() then
			note(nextOrder(), "Only your party leader can list the party.")
		else
			local bar = UiKit.Create("Frame", {
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, -8, 0, 30),
				BackgroundTransparency = 1,
				Parent = list,
			}, {
				UiKit.Create("UIListLayout", {
					FillDirection = Enum.FillDirection.Horizontal,
					SortOrder = Enum.SortOrder.LayoutOrder,
					Padding = UDim.new(0, 6),
				}),
			})
			for index, activity in ACTIVITY_ORDER do
				local on = mine ~= nil and mine.Activity == activity
				local b = smallButton(bar, string.upper(ACTIVITY_LABEL[activity]), on, 112, function()
					OnlineClient.Send("FinderList", activity)
				end)
				b.LayoutOrder = index
			end
			if mine then
				local stop = smallButton(bar, "UNLIST", false, 70, function()
					OnlineClient.Send("FinderList", "")
				end)
				stop.LayoutOrder = 10
			end
		end
		if #joinRequests > 0 then
			header(nextOrder(), "ASKING TO JOIN YOU")
			for _, req in joinRequests do
				local from = Players:GetPlayerByUserId(tonumber(req.FromUserId) or 0)
				addRow(nextOrder(), {
					Name = tostring(req.FromName or "?"),
					ChampionId = from and from:GetAttribute("ChampionId"),
					Class = playerClass(from, nil),
					Spec = playerSpec(from),
					Sub = string.format("Level %s  ·  wants to join your group", tostring(req.Level or "?")),
					Accent = GOLD,
					Buttons = {
						{ Text = "ACCEPT", Primary = true, Width = 74, Fn = function()
							OnlineClient.Send("FinderAnswer", req.FromUserId, true)
							SocialUi.DropJoinRequest(req.FromUserId)
						end },
						{ Text = "DECLINE", Width = 74, Fn = function()
							OnlineClient.Send("FinderAnswer", req.FromUserId, false)
							SocialUi.DropJoinRequest(req.FromUserId)
						end },
					},
				})
			end
		end
		header(nextOrder(), "LOOKING FOR GROUP")
		local shown = 0
		for _, l in finder.Listings or {} do
			local userId = tonumber(l.UserId) or 0
			if userId == player.UserId then
				continue
			end
			shown += 1
			local p = Players:GetPlayerByUserId(userId)
			local buttons = {}
			if not inParty then
				table.insert(buttons, { Text = "ASK TO JOIN", Primary = true, Width = 100, Fn = function()
					OnlineClient.Send("FinderJoin", userId)
				end })
			elseif p and (tonumber(l.Size) or 1) <= 1 and canInvite(p) then
				table.insert(buttons, { Text = "INVITE", Primary = true, Fn = function()
					OnlineClient.Send("PartyInvite", userId)
				end })
			end
			if p then
				table.insert(buttons, { Text = "INSPECT", Width = 70, Fn = function()
					OnlineClient.Send("Inspect", userId)
				end })
			end
			local size = tonumber(l.Size) or 1
			addRow(nextOrder(), {
				Name = tostring(l.Name or "?"),
				NameColor = if inMyParty(userId) then PARTY else nil,
				ChampionId = l.ChampionId,
				Class = playerClass(p, l.Class),
				Spec = playerSpec(p),
				Sub = string.format("Level %s  ·  %s  ·  %s  ·  %s", tostring(l.Level or "?"), ACTIVITY_LABEL[l.Activity] or "?",
					zoneName(l.Zone), if size > 1 then string.format("Party %d/%d", size, tonumber(l.Max) or 4) else "Solo"),
				Accent = if l.Activity == "WorldBoss" then Color3.fromRGB(255, 104, 84) else nil,
				Buttons = buttons,
			})
		end
		if shown == 0 then
			note(nextOrder(), "Nobody else is looking right now. List yourself above and others will see you here.")
		end
	elseif tab == "Friends" then
		local any = false
		local pending = false
		for _, p in Players:GetPlayers() do
			if p ~= player then
				local friend = isFriend(p)
				if friend == nil then
					pending = true
				elseif friend then
					any = true
					local where = if p:GetAttribute("InOnlineRun") == true then "In a dungeon"
						elseif p:GetAttribute("InWorld") == true then zoneName(p:GetAttribute("OnlineZone"))
						else "In the lobby"
					addRow(nextOrder(), {
						Name = heroName(p) .. "  (@" .. p.Name .. ")",
						NameColor = if inMyParty(p.UserId) then PARTY else nil,
						ChampionId = p:GetAttribute("ChampionId"),
						Class = playerClass(p, nil),
						Spec = playerSpec(p),
						Sub = string.format("Level %s  ·  %s%s", tostring(p:GetAttribute("OnlineLevel") or "?"), where, factionText(p)),
						Buttons = playerButtons(p, canInvite(p)),
					})
				end
			end
		end
		if not any then
			note(nextOrder(), if pending then "Looking for friends..." else "None of your Roblox friends are on this server.")
		end
	end
end

function SocialUi.Toggle(open: boolean?)
	if not window then
		return
	end
	local want = if open == nil then not window.Visible else open
	if want == window.Visible then
		return
	end
	window.Visible = want
	if want then
		OnlineUi.Sound("ui_click")
		buildList()
	else
		ItemTooltip.Hide()
	end
end

local function setTab(name: string)
	tab = name
	if name == "Finder" then
		OnlineClient.Send("FinderGet")
	end
	buildList()
end

function SocialUi.DropJoinRequest(userId: any)
	for i = #joinRequests, 1, -1 do
		if tonumber(joinRequests[i].FromUserId) == tonumber(userId) then
			table.remove(joinRequests, i)
		end
	end
	if window and window.Visible and tab == "Finder" then
		buildList()
	end
end

local function refreshSelfToggle()
	local Nameplates = sibling("Nameplates")
	local on = Nameplates and type(Nameplates.ShowSelf) == "function" and Nameplates.ShowSelf() or false
	selfToggle.Text = (if on then "◆" else "◇") .. "  SHOW MY NAMEPLATE"
	selfToggle.TextColor3 = if on then GOLD else Theme.Subtext
end

local function buildWindow()
	window = OnlineUi.Window({
		Name = "Social",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(640, 500),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "SOCIAL")
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = "[ P ]",
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		SocialUi.Toggle(false)
	end)
	for index, name in { "Party", "Finder", "Nearby", "Friends" } do
		tabButtons[name] = OnlineUi.Button({
			Position = UDim2.fromOffset(20 + (index - 1) * 116, 56),
			Size = UDim2.fromOffset(108, 30),
			Text = string.upper(name),
			TextSize = 13,
			Parent = window,
		}, false, function()
			OnlineUi.Sound("ui_click")
			setTab(name)
		end)
	end
	list = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 96),
		Size = UDim2.new(1, -40, 1, -150),
		BackgroundColor3 = Color3.fromRGB(10, 9, 18),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = window,
	}, {
		UiKit.Corner(8),
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), HorizontalAlignment = Enum.HorizontalAlignment.Center }),
		UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }),
	})
	footerLeave = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -14),
		Size = UDim2.fromOffset(130, 30),
		Text = "LEAVE PARTY",
		TextSize = 13,
		BackgroundColor3 = Color3.fromRGB(120, 40, 36),
		TextColor3 = Theme.Text,
		Visible = false,
		Parent = window,
	}, false, function()
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("PartyLeave")
	end)
	selfToggle = UiKit.Create("TextButton", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -14),
		Size = UDim2.fromOffset(230, 30),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
		Parent = window,
	})
	selfToggle.Activated:Connect(function()
		local Nameplates = sibling("Nameplates")
		if Nameplates and type(Nameplates.SetShowSelf) == "function" then
			Nameplates.SetShowSelf(not Nameplates.ShowSelf())
			OnlineUi.Sound("ui_click")
		end
		refreshSelfToggle()
	end)
	UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, -20, 1, -20),
		Size = UDim2.fromOffset(220, 16),
		Text = "/invite  /leave  /trade  /inspect  /w",
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = window,
	})
	refreshSelfToggle()
end

----------------------------------------------------------------------------------------------------
-- Inspect
----------------------------------------------------------------------------------------------------

local function buildInspectWindow()
	inspectWindow = OnlineUi.Window({
		Name = "Inspect",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(560, 470),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(inspectWindow, 820)
	OnlineUi.Title(inspectWindow, "INSPECT")
	OnlineUi.CloseButton(inspectWindow, function()
		inspectWindow.Visible = false
		ItemTooltip.Hide()
	end)
	inspectBody = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 54),
		Size = UDim2.new(1, -40, 1, -70),
		BackgroundTransparency = 1,
		Parent = inspectWindow,
	})
end

local function showInspect(data: any)
	inspectBody:ClearAllChildren()
	local champion = OnlineUi.Champion(data.ChampionId)
	OnlineUi.Medallion(inspectBody, 72, data.ChampionId, { Position = UDim2.fromOffset(0, 0) })
	local inspected = Players:GetPlayerByUserId(tonumber(data.UserId) or 0)
	local inspectedClass = playerClass(inspected, data.Class)
	setClassTag(classTag(inspectBody, 24, UDim2.fromOffset(64, 64)), inspectedClass)
	UiKit.Label({
		Position = UDim2.fromOffset(86, 2),
		Size = UDim2.new(1, -86, 0, 26),
		Text = tostring(data.Hero or data.Name or "?"),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = inspectBody,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(86, 30),
		Size = UDim2.new(1, -86, 0, 16),
		Text = if typeof(data.Title) == "string" then data.Title else "@" .. tostring(data.Name or ""),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = inspectBody,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(86, 50),
		Size = UDim2.new(1, -86, 0, 16),
		Text = string.format("Level %s  ·  %s%s", tostring(data.Level or "?"),
			if classDef(inspectedClass) then classText(inspectedClass, playerSpec(inspected) or data.Spec, 13)
				else "Appearance: " .. (if champion then tostring(champion.DisplayName) else OnlineUi.Prettify(data.ChampionId)),
			if typeof(data.Zone) == "string" then "  ·  " .. OnlineUi.EscapeRich(zoneName(data.Zone)) else ""),
		RichText = true, -- the class text is coloured (classText)
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = inspectBody,
	})
	-- gear: the 11 slots in a 4-column grid
	UiKit.Label({
		Position = UDim2.fromOffset(0, 88),
		Size = UDim2.fromOffset(240, 18),
		Text = "GEAR",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = inspectBody,
	})
	local equipment = if type(data.Equipment) == "table" then data.Equipment else {}
	for index, slot in OnlineUi.EquipSlots do
		local col, row = (index - 1) % 4, math.floor((index - 1) / 4)
		local item = equipment[slot]
		local cell = SocialUi.ItemCell(inspectBody, 54, if type(item) == "table" then item else nil, {
			Position = UDim2.fromOffset(col * 62, 112 + row * 78),
		})
		if type(item) ~= "table" then
			UiKit.Label({
				Size = UDim2.fromScale(1, 1),
				Text = OnlineUi.SlotGlyph(slot),
				TextSize = 20,
				TextColor3 = Color3.fromRGB(70, 66, 90),
				Parent = cell,
			})
		end
		UiKit.Label({
			Position = UDim2.new(0, -4, 1, 2),
			Size = UDim2.new(1, 8, 0, 14),
			Text = OnlineUi.SlotLabel(slot),
			Font = Enum.Font.GothamMedium,
			TextSize = 10,
			TextColor3 = Theme.Subtext,
			Parent = cell,
		})
	end
	-- abilities
	UiKit.Label({
		Position = UDim2.fromOffset(268, 88),
		Size = UDim2.fromOffset(240, 18),
		Text = "ABILITIES",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = inspectBody,
	})
	local IconKit = sibling("IconKit")
	for index, entry in (if type(data.Loadout) == "table" then data.Loadout else {}) do
		local y = 112 + (index - 1) * 46
		local rowFrame = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(268, y),
			Size = UDim2.new(1, -268, 0, 40),
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.2,
			Parent = inspectBody,
		}, { UiKit.Corner(6) })
		UiKit.Label({
			Position = UDim2.fromOffset(6, 0),
			Size = UDim2.fromOffset(44, 40),
			Text = Keybinds.SlotLabel(tostring(entry.Slot)),
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = GOLD,
			Parent = rowFrame,
		})
		local def = typeof(entry.AbilityId) == "string" and AbilityDefinitions[entry.AbilityId] or nil
		if IconKit and def then
			pcall(function()
				IconKit.Image({ Kind = "Ability", Id = entry.AbilityId, Fallback = "◆", FallbackColor = GOLD, Position = UDim2.fromOffset(52, 4), Size = UDim2.fromOffset(32, 32), Parent = rowFrame })
			end)
		end
		UiKit.Label({
			Position = UDim2.fromOffset(92, 0),
			Size = UDim2.new(1, -150, 1, 0),
			Text = if def then tostring(def.DisplayName or entry.AbilityId) else "Empty",
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = if def then Theme.Text else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = rowFrame,
		})
		if def then
			UiKit.Label({
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -8, 0, 0),
				Size = UDim2.fromOffset(56, 40),
				Text = "Rank " .. tostring(entry.Rank or 1),
				TextSize = 12,
				TextColor3 = GOLD,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = rowFrame,
			})
		end
	end
	inspectWindow.Visible = true
	OnlineUi.Sound("ui_click")
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function onPartyData(data: any)
	if type(data) ~= "table" then
		return
	end
	party = data
	if party.Id == nil then
		party.Id = false
	end
	rebuildFrames()
	updateFrames()
	if window.Visible then
		buildList()
	end
end

function SocialUi.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineSocial", 34)
	framesRoot = UiKit.Create("Frame", {
		Name = "PartyFrames",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 16, 0.5, 0),
		Size = UDim2.fromOffset(236, 4 * 64),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }),
	})
	UiKit.AutoScale(framesRoot, 820)
	promptRoot = UiKit.Create("Frame", {
		Name = "Prompts",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 150),
		Size = UDim2.fromOffset(380, 300),
		BackgroundTransparency = 1,
		Parent = gui,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8), HorizontalAlignment = Enum.HorizontalAlignment.Center }),
	})
	UiKit.AutoScale(promptRoot, 820)
	buildWindow()
	buildInspectWindow()

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Party" then
			onPartyData(data)
		elseif kind == "PartyInvite" and type(data) == "table" then
			local fromUserId = data.FromUserId
			SocialUi.Prompt(
				string.format('<font color="%s">%s</font> invites you to their party.', OnlineUi.Hex(GOLD), OnlineUi.EscapeRich(tostring(data.FromName or "Someone"))),
				function()
					OnlineClient.Send("PartyAccept", fromUserId)
				end,
				function()
					OnlineClient.Send("PartyDecline", fromUserId)
				end,
				tonumber(data.Expires)
			)
		elseif kind == "Finder" and type(data) == "table" then
			finder = data
			if window.Visible and tab == "Finder" then
				buildList()
			end
		elseif kind == "PartyJoinRequest" and type(data) == "table" then
			local fromUserId = data.FromUserId
			SocialUi.DropJoinRequest(fromUserId)
			table.insert(joinRequests, data)
			if window.Visible and tab == "Finder" then
				buildList()
			end
			SocialUi.Prompt(
				string.format('<font color="%s">%s</font> (level %s) asks to join your group.', OnlineUi.Hex(GOLD),
					OnlineUi.EscapeRich(tostring(data.FromName or "Someone")), tostring(data.Level or "?")),
				function()
					OnlineClient.Send("FinderAnswer", fromUserId, true)
					SocialUi.DropJoinRequest(fromUserId)
				end,
				function()
					OnlineClient.Send("FinderAnswer", fromUserId, false)
					SocialUi.DropJoinRequest(fromUserId)
				end,
				tonumber(data.Expires)
			)
		elseif kind == "Inspect" and type(data) == "table" then
			showInspect(data)
		elseif kind == "OpenSocial" then
			SocialUi.Toggle(true)
		elseif kind == "InWorld" then
			if data ~= true then
				SocialUi.Toggle(false)
				inspectWindow.Visible = false
			end
			updateFrames()
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Social", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			SocialUi.Toggle()
		end
	end)
	Players.PlayerRemoving:Connect(function(p)
		friendCache[p.UserId] = nil
	end)
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated < 0.2 then
			return
		end
		accumulated = 0
		local ok, err = pcall(updateFrames)
		if not ok then
			warn("[Online] SocialUi frames: " .. tostring(err))
		end
		-- NEARBY / FRIENDS refresh distances and arrivals; PARTY redraws on "Party" events only (no lost clicks)
		if window.Visible and tab ~= "Party" and tab ~= "Finder" and os.clock() - lastBuild > 2 then
			pcall(buildList)
		end
	end)
end

return SocialUi
