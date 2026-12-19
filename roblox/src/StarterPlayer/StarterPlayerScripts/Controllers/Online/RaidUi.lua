-- Pantheon Online group content HUD (roblox/ONLINE.md "Dungeon Finder" / "Raids"; server Services/Online/FinderService
-- and RaidService). Four pieces:
--  * group frames (left edge) while in a Dungeon Finder group (player attribute LfgGroup; OnlineEvent "LfgGroup"):
--    one row per seat with the role glyph, name, a health bar (players' characters by UserId, companions' bodies by
--    Model), a DOWN mark and the debuffs that matter (Umbral Weight stacks, shown as ◆n and tinted as they climb).
--    SocialUi hides its party frames meanwhile;
--  * the raid boss bar (top centre) while a raid fight runs (OnlineEvent "Raid"): the boss's name and phase, one bar
--    per body (two after Erebus splits), the phase thresholds as gold ticks (Markers), the shroud count; the Trials
--    boss bar (TrialsController) stands aside while the player attribute InRaid is set;
--  * DBM-style timer bars (right edge): the next mechanics ("Raid" Timers: label, end time, colour), hidden when
--    Settings > Gameplay > Boss Timer Bars is off (Pref_RaidTimers);
--  * Melinoë's vendor window (OnlineEvent "OpenScreen" { Screen = "UmbralVendor" }, "RaidVendor"): Umbral Shards, the
--    weekly lockout per boss and the reset, and the stock (BUY -> RaidVendorBuy).
-- API: RaidUi.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Raids = require(Shared:WaitForChild("Online"):WaitForChild("Raids"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local RaidUi = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local SUB = Color3.fromRGB(170, 160, 150)
local VIOLET = OnlineUi.Raid -- the raid accent (was violet)
local ROW_H = 30
local MAX_TIMERS = 6

local group: any = nil
local raid: any = nil
local vendor: any = nil

local hud: ScreenGui
local framesRoot: Frame
local rows: { any } = {}
local bossRoot: Frame
local bossTitle: TextLabel
local bossPhase: TextLabel
local bossBars: { any } = {}
local timersRoot: Frame
local timerRows: { any } = {}

local vendorGui: ScreenGui
local vendorWindow: Frame
local vendorShards: TextLabel
local vendorLock: TextLabel
local vendorList: Frame

----------------------------------------------------------------------------------------------------
-- Group frames
----------------------------------------------------------------------------------------------------

local function roleInfo(role: any): any
	return Raids.RoleInfo[role] or Raids.RoleInfo.Damage
end

local function bodyOf(member: any): Model?
	if member.Companion then
		local model = member.Model
		return if typeof(model) == "Instance" and model.Parent then model else nil
	end
	local p = if type(member.UserId) == "number" then Players:GetPlayerByUserId(member.UserId) else nil
	return p and p.Character or nil
end

local function buildRow(index: number): any
	local row = UiKit.Create("Frame", {
		Name = `Seat{index}`,
		Size = UDim2.new(1, 0, 0, ROW_H),
		LayoutOrder = index,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.2,
		Parent = framesRoot,
	}, { UiKit.Corner(4) })
	local stroke = UiKit.Stroke(Color3.fromRGB(80, 64, 50), 1)
	stroke.Transparency = 0.4
	stroke.Parent = row
	local glyph = UiKit.Label({
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.fromOffset(18, ROW_H),
		Text = "",
		TextSize = 14,
		Font = Enum.Font.GothamBlack,
		Parent = row,
	})
	local barBack = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 4),
		Size = UDim2.new(1, -28, 1, -8),
		BackgroundColor3 = Color3.fromRGB(26, 20, 20),
		Parent = row,
	}, { UiKit.Corner(3) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(80, 190, 90),
		Parent = barBack,
	}, { UiKit.Corner(3) })
	local name = UiKit.Label({
		Position = UDim2.fromOffset(6, 0),
		Size = UDim2.new(1, -60, 1, 0),
		Text = "",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.4,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = barBack,
	})
	local debuff = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -4, 0, 0),
		Size = UDim2.fromOffset(54, ROW_H - 8),
		RichText = true,
		Text = "",
		TextSize = 12,
		Font = Enum.Font.GothamBlack,
		TextColor3 = VIOLET,
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 3,
		Parent = barBack,
	})
	return { Frame = row, Glyph = glyph, Fill = fill, Name = name, Debuff = debuff, Stroke = stroke }
end

local function rebuildFrames()
	for _, row in rows do
		row.Frame:Destroy()
	end
	rows = {}
	if not group or not group.Members then
		framesRoot.Visible = false
		return
	end
	for i, member in group.Members do
		local row = buildRow(i)
		row.Member = member
		local info = roleInfo(member.Role)
		row.Glyph.Text = info.Glyph
		row.Glyph.TextColor3 = info.Color
		row.Name.Text = member.Name or "?"
		if member.UserId == player.UserId then
			row.Stroke.Color = GOLD
			row.Stroke.Transparency = 0
		end
		table.insert(rows, row)
	end
	framesRoot.Size = UDim2.fromOffset(196, #rows * (ROW_H + 3) + 22)
end

local function updateFrames()
	local show = group ~= nil and player:GetAttribute("LfgGroup") ~= nil and #rows > 0
	framesRoot.Visible = show
	if not show then
		return
	end
	for _, row in rows do
		local body = bodyOf(row.Member)
		local health = body and tonumber(body:GetAttribute("Health"))
		local maxHealth = body and tonumber(body:GetAttribute("MaxHealth"))
		local downed = body == nil or (health ~= nil and health <= 0) or (body and body:GetAttribute("Downed") == true)
		local fraction = if health and maxHealth and maxHealth > 0 then math.clamp(health / maxHealth, 0, 1) else 0
		row.Fill.Size = UDim2.fromScale(if downed then 0 else fraction, 1)
		row.Fill.BackgroundColor3 = if fraction < 0.3 then Color3.fromRGB(220, 80, 60) elseif fraction < 0.6 then Color3.fromRGB(220, 180, 60) else Color3.fromRGB(80, 190, 90)
		row.Name.TextColor3 = if downed then Color3.fromRGB(150, 140, 140) else Color3.new(1, 1, 1)
		local parts = {}
		if downed then
			table.insert(parts, '<font color="#ff7a6a">DOWN</font>')
		else
			local weight = body and tonumber(body:GetAttribute("UmbralWeight")) or 0
			if weight > 0 then
				local hot = weight >= Raids.Erebus.Tuning.WeightSwapAt
				table.insert(parts, string.format('<font color="#%s">◆%d</font>', if hot then "ff6a5a" else "b48cff", weight))
			end
		end
		row.Debuff.Text = table.concat(parts, " ")
	end
end

----------------------------------------------------------------------------------------------------
-- Boss bar
----------------------------------------------------------------------------------------------------

local function bossBar(index: number): any
	local back = UiKit.Create("Frame", {
		Name = `Bar{index}`,
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundColor3 = Color3.fromRGB(22, 14, 26),
		Parent = bossRoot,
	}, { UiKit.Corner(3) })
	local stroke = UiKit.Stroke(Color3.fromRGB(120, 90, 180), 1)
	stroke.Parent = back
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(150, 70, 220),
		Parent = back,
	}, {
		UiKit.Corner(3),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(170, 150, 200)),
			Rotation = 90,
		}),
	})
	local label = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		ZIndex = 4,
		Parent = back,
	})
	local markers = UiKit.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 3, Parent = back })
	return { Back = back, Fill = fill, Label = label, Markers = markers, Model = nil }
end

local function buildBoss()
	bossRoot = UiKit.Create("Frame", {
		Name = "RaidBoss",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 58),
		Size = UDim2.fromOffset(560, 70),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = hud,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center }),
	})
	local head = UiKit.Create("Frame", { Name = "Head", Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1, LayoutOrder = 0, Parent = bossRoot })
	bossTitle = UiKit.Label({
		Size = UDim2.new(1, 0, 1, 0),
		Text = "",
		TextSize = 18,
		Font = Enum.Font.GothamBlack,
		TextColor3 = VIOLET,
		TextStrokeTransparency = 0.3,
		Parent = head,
	})
	bossPhase = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(160, 24),
		RichText = true,
		Text = "",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = head,
	})
	for i = 1, 2 do
		local bar = bossBar(i)
		bar.Back.LayoutOrder = i
		table.insert(bossBars, bar)
	end
end

local function updateBoss()
	local bosses = raid and raid.Bosses
	local show = raid ~= nil and raid.Encounter ~= nil and type(bosses) == "table" and #bosses > 0 and player:GetAttribute("InRaid") ~= nil
	bossRoot.Visible = show
	if not show then
		return
	end
	bossTitle.Text = string.upper(raid.BossName or (bosses[1] and bosses[1].Name) or "")
	local phaseText = if raid.Phase then `PHASE {raid.Phase}` else ""
	local boss1 = bosses[1]
	local shroud = boss1 and boss1.Parent and tonumber(boss1:GetAttribute("Shrouded"))
	if shroud and shroud > 0 then
		phaseText ..= string.format('  <font color="#b48cff">SHROUDED ×%d</font>', shroud)
	end
	bossPhase.Text = phaseText
	for i, bar in bossBars do
		local model = bosses[i]
		bar.Back.Visible = model ~= nil
		if model then
			local health = tonumber(model:GetAttribute("Health")) or 0
			local maxHealth = math.max(tonumber(model:GetAttribute("MaxHealth")) or 1, 1)
			local fraction = math.clamp(health / maxHealth, 0, 1)
			bar.Fill.Size = UDim2.fromScale(fraction, 1)
			bar.Label.Text = string.format("%s   %d%%", model.Name, math.ceil(fraction * 100))
			if bar.Model ~= model or bar.MarkerKey ~= tostring(raid.Markers and #raid.Markers) then
				bar.Model = model
				bar.MarkerKey = tostring(raid.Markers and #raid.Markers)
				for _, child in bar.Markers:GetChildren() do
					child:Destroy()
				end
				if i == 1 and #bosses == 1 then
					for _, at in raid.Markers or {} do
						UiKit.Create("Frame", {
							AnchorPoint = Vector2.new(0.5, 0),
							Position = UDim2.new(at, 0, 0, -3),
							Size = UDim2.new(0, 3, 1, 6),
							BackgroundColor3 = GOLD,
							BorderSizePixel = 0,
							ZIndex = 3,
							Parent = bar.Markers,
						})
					end
				end
			end
		end
	end
	bossRoot.Size = UDim2.fromOffset(560, 28 + #bosses * 24)
end

----------------------------------------------------------------------------------------------------
-- Timer bars
----------------------------------------------------------------------------------------------------

local function buildTimers()
	timersRoot = UiKit.Create("Frame", {
		Name = "RaidTimers",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 230),
		Size = UDim2.fromOffset(250, MAX_TIMERS * 26),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = hud,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	for i = 1, MAX_TIMERS do
		local back = UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 22),
			LayoutOrder = i,
			BackgroundColor3 = Color3.fromRGB(18, 14, 16),
			BackgroundTransparency = 0.15,
			Visible = false,
			Parent = timersRoot,
		}, { UiKit.Corner(3) })
		local fill = UiKit.Create("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = VIOLET,
			BackgroundTransparency = 0.25,
			Parent = back,
		}, { UiKit.Corner(3) })
		local label = UiKit.Label({
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.new(1, -56, 1, 0),
			Text = "",
			TextSize = 12,
			Font = Enum.Font.GothamBold,
			TextColor3 = Color3.new(1, 1, 1),
			TextStrokeTransparency = 0.3,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 3,
			Parent = back,
		})
		local time = UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -8, 0, 0),
			Size = UDim2.fromOffset(46, 22),
			Text = "",
			TextSize = 12,
			Font = Enum.Font.GothamBlack,
			TextColor3 = Color3.new(1, 1, 1),
			TextStrokeTransparency = 0.3,
			TextXAlignment = Enum.TextXAlignment.Right,
			ZIndex = 3,
			Parent = back,
		})
		table.insert(timerRows, { Back = back, Fill = fill, Label = label, Time = time })
	end
end

local function updateTimers()
	local list = raid and raid.Timers
	local show = list ~= nil and #list > 0 and player:GetAttribute("InRaid") ~= nil and player:GetAttribute("Pref_RaidTimers") ~= false
	timersRoot.Visible = show
	if not show then
		return
	end
	local now = workspace:GetServerTimeNow()
	local shown = 0
	for _, timer in list do
		local left = (tonumber(timer.EndsAt) or 0) - now
		if left < -0.5 or shown >= MAX_TIMERS then
			continue
		end
		shown += 1
		local row = timerRows[shown]
		row.Back.Visible = true
		row.Label.Text = timer.Label or ""
		row.Time.Text = if left > 0 then string.format("%.1f", left) else "NOW"
		row.Fill.Size = UDim2.fromScale(math.clamp(left / math.max(tonumber(timer.Duration) or 1, 0.1), 0, 1), 1)
		row.Fill.BackgroundColor3 = if typeof(timer.Color) == "Color3" then timer.Color else VIOLET
		row.Fill.BackgroundTransparency = if left < 3 then 0.05 else 0.3
	end
	for i = shown + 1, MAX_TIMERS do
		timerRows[i].Back.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Melinoë's vendor
----------------------------------------------------------------------------------------------------

local function buildVendor()
	vendorGui = OnlineUi.Gui("OnlineUmbralVendor", 9)
	vendorWindow = OnlineUi.Window({
		Name = "UmbralVendor",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(560, 470),
		Visible = false,
		Parent = vendorGui,
	})
	UiKit.AutoScale(vendorWindow, 900)
	OnlineUi.Title(vendorWindow, "MELINOË'S WARES")
	OnlineUi.CloseButton(vendorWindow, function()
		vendorWindow.Visible = false
	end)
	vendorShards = UiKit.Label({
		Position = UDim2.fromOffset(22, 56),
		Size = UDim2.new(1, -44, 0, 22),
		RichText = true,
		Text = "",
		TextSize = 16,
		Font = Enum.Font.GothamBlack,
		TextColor3 = VIOLET,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = vendorWindow,
	})
	vendorLock = UiKit.Label({
		Position = UDim2.fromOffset(22, 80),
		Size = UDim2.new(1, -44, 0, 36),
		RichText = true,
		Text = "",
		TextSize = 12,
		Font = Enum.Font.Gotham,
		TextColor3 = SUB,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = vendorWindow,
	})
	vendorList = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(22, 124),
		Size = UDim2.new(1, -44, 1, -140),
		BackgroundTransparency = 1,
		Parent = vendorWindow,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
end

local function refreshVendor()
	if not vendor then
		return
	end
	vendorShards.Text = string.format("◆ %d UMBRAL SHARDS", tonumber(vendor.Shards) or 0)
	local parts = {}
	for _, key in Raids.Erebus.BossOrder do
		local boss = Raids.Erebus.Bosses[key]
		local locked = vendor.Lockout and vendor.Lockout[key]
		table.insert(parts, string.format('%s: <font color="#%s">%s</font>', boss.Name, if locked then "ff8a7a" else "8ef0a0", if locked then "looted this week" else "spoils available"))
	end
	local reset = (tonumber(vendor.ResetAt) or 0) - os.time()
	vendorLock.Text = string.format("%s<br/>Lockout resets in %dd %dh.  Your set: %s",
		table.concat(parts, "   "), math.max(math.floor(reset / 86400), 0), math.max(math.floor(reset % 86400 / 3600), 0),
		OnlineUi.EscapeRich(vendor.SetName or "none"))
	for _, child in vendorList:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for i, entry in vendor.Stock or Raids.Vendor do
		local row = UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 52),
			LayoutOrder = i,
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.1,
			Parent = vendorList,
		}, { UiKit.Corner(4) })
		OnlineUi.Plate(row, if entry.Kind == "SetPiece" then VIOLET else nil)
		UiKit.Label({
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -150, 0, 20),
			Text = entry.Name,
			TextSize = 14,
			Font = Enum.Font.GothamBold,
			TextColor3 = if entry.Kind == "SetPiece" then VIOLET elseif entry.Kind == "Title" then GOLD else Color3.fromRGB(255, 150, 60),
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(12, 27),
			Size = UDim2.new(1, -150, 0, 18),
			Text = entry.Text or "",
			TextSize = 11,
			Font = Enum.Font.Gotham,
			TextColor3 = SUB,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local affordable = (tonumber(vendor.Shards) or 0) >= entry.Cost
		local button = OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(120, 34),
			Text = `◆ {entry.Cost}  BUY`,
			TextSize = 13,
			Parent = row,
		}, true, function()
			OnlineUi.Sound("ui_purchase")
			OnlineClient.Send("RaidVendorBuy", entry.Id)
		end)
		OnlineUi.SetEnabled(button, affordable)
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function RaidUi.Start()
	hud = OnlineUi.Gui("OnlineRaidHud", 7)
	OnlineUi.PassThrough(hud)
	framesRoot = UiKit.Create("Frame", {
		Name = "GroupFrames",
		Position = UDim2.new(0, 16, 0.5, -150),
		Size = UDim2.fromOffset(196, 60),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = hud,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	local header = UiKit.Label({
		Name = "Header",
		LayoutOrder = 0,
		Size = UDim2.new(1, 0, 0, 18),
		Text = "GROUP",
		TextSize = 12,
		Font = Enum.Font.GothamBlack,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.4,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = framesRoot,
	})
	buildBoss()
	buildTimers()
	buildVendor()

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "LfgGroup" and type(data) == "table" then
			group = if data.Id then data else nil
			header.Text = if group and group.Kind == "Raid" then "RAID" else "GROUP"
			rebuildFrames()
		elseif kind == "Raid" and type(data) == "table" then
			raid = data
		elseif kind == "RaidVendor" and type(data) == "table" then
			vendor = data
			refreshVendor()
		elseif kind == "OpenScreen" and type(data) == "table" and data.Screen == "UmbralVendor" then
			vendorWindow.Visible = true
			OnlineClient.Send("RaidInfo")
		elseif kind == "InWorld" and data ~= true then
			vendorWindow.Visible = false
		end
	end)
	player:GetAttributeChangedSignal("InRaid"):Connect(function()
		if player:GetAttribute("InRaid") == nil then
			raid = nil
		end
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < 0.1 then
			return
		end
		acc = 0
		updateFrames()
		updateBoss()
		updateTimers()
	end)
end

return RaidUi
