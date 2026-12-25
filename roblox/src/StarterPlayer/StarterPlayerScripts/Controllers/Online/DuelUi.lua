-- Pantheon Online duels and the Coliseum on the client (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass").
-- Server: Services/Online/DuelService; numbers: Shared/Online/Duels.
--  * Challenges: SocialUi's DUEL buttons and the chat command /duel <name> send DuelChallenge; an incoming
--    "DuelInvite" is an accept / decline card (SocialUi.Prompt). /yield (or the YIELD button) forfeits.
--  * Rings: every duel in your zone is drawn on the ground (gold during the countdown, red while fighting), so anyone
--    can see it. Fighters and anyone within WatchRange get the 3-2-1 / FIGHT! call, the duel bar (both health bars and
--    the clock, top centre, under the region banner) and the result banner (VICTORY / DEFEAT / DRAW, with your duel
--    record). Bystanders get a small "WATCH" chip: a slow orbit camera over the ring (CameraController.SetOverride)
--    until the duel ends or they press it again.
--  * "DuelWarn" { Seconds }: RETURN TO THE RING in red.
--  * The Coliseum: OnlineEvent "OpenScreen" { Screen = "Coliseum" } (the Lanista's dialog) opens a small panel to
--    queue for ranked (ColiseumJoin("2v2" | "3v3"); HALL OF CHAMPIONS opens LeaderboardUi's ARENA boards). While
--    queued (attribute ColiseumQueued) a bar at the top shows the wait with LEAVE QUEUE (ColiseumLeave).
-- Everything here is pass-through for clicks except its buttons (OnlineUi.PassThrough): aiming up the screen works.
-- API: DuelUi.Start(), DuelUi.Challenge(userId), DuelUi.IsWatching() -> boolean

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Duels = require(Shared:WaitForChild("Online"):WaitForChild("Duels"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local DuelUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local RED = Color3.fromRGB(255, 84, 70)
local BLUE = Color3.fromRGB(96, 180, 255)
local SEGMENTS = 44

type DuelView = {
	Id: number,
	ZoneId: string,
	Center: Vector3,
	Radius: number,
	Phase: string,
	StartsAt: number,
	EndsAt: number,
	A: { UserId: number, Name: string, Model: Model? },
	B: { UserId: number, Name: string, Model: Model? },
	Winner: number?,
	Reason: string?,
	Stats: any,
}
type Ring = { Folder: Folder, Parts: { BasePart }, Disc: BasePart, Posts: { BasePart } }

local duels: { [number]: DuelView } = {}
local rings: { [number]: Ring } = {}
local shownResult: { [number]: boolean } = {}
local lastCall: { [number]: string } = {}
local ringFolder: Folder? = nil

local gui: ScreenGui
local callLabel: TextLabel
local callScale: UIScale
local warnLabel: TextLabel
local bar: Frame
local barNames: { TextLabel } = {}
local barFills: { Frame } = {}
local barClock: TextLabel
local yieldButton: TextButton
local banner: Frame
local bannerTitle: TextLabel
local bannerSub: TextLabel
local watchChip: TextButton
local queueBar: Frame
local queueLabel: TextLabel
local coliseumWindow: Frame
local coliseumRating: TextLabel

local watching: number? = nil
local watchAngle = 0
local queuedSince: number? = nil
local socialUi: any = nil
local cameraController: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function lazy(name: string, parent: Instance): any
	local module = parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function social(): any
	if socialUi == nil then
		socialUi = lazy("SocialUi", script.Parent) or false
	end
	return socialUi or nil
end

local function camera(): any
	if cameraController == nil then
		cameraController = lazy("CameraController", script.Parent.Parent) or false
	end
	return cameraController or nil
end

local function myZone(): any
	return player:GetAttribute("OnlineZone")
end

local function isFighter(d: DuelView): boolean
	return d.A.UserId == player.UserId or d.B.UserId == player.UserId
end

local function myRoot(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function nearby(d: DuelView, range: number): boolean
	local root = myRoot()
	if not root then
		return false
	end
	local delta = root.Position - d.Center
	return Vector3.new(delta.X, 0, delta.Z).Magnitude <= range
end

local function modelOf(f: any): Model?
	if typeof(f.Model) == "Instance" and f.Model.Parent then
		return f.Model
	end
	local p = if type(f.UserId) == "number" and f.UserId > 0 then Players:GetPlayerByUserId(f.UserId) else nil
	return p and p.Character or nil
end

local function clock(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

----------------------------------------------------------------------------------------------------
-- Rings (client-side parts)
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	return p
end

local function buildRing(d: DuelView): Ring
	if not ringFolder or not ringFolder.Parent then
		ringFolder = Instance.new("Folder")
		ringFolder.Name = "DuelRings"
		ringFolder.Parent = workspace
	end
	local folder = Instance.new("Folder")
	folder.Name = "Duel_" .. d.Id
	local radius = d.Radius or Duels.Radius
	local y = d.Center.Y + 0.12
	local parts = {}
	local segment = 2 * math.pi * radius / SEGMENTS * 0.72
	for i = 1, SEGMENTS do
		local angle = (i / SEGMENTS) * math.pi * 2
		local at = Vector3.new(d.Center.X + math.cos(angle) * radius, y, d.Center.Z + math.sin(angle) * radius)
		local p = part({
			Name = "Seg",
			Size = Vector3.new(segment, 0.22, 0.5),
			CFrame = CFrame.lookAt(at, at + Vector3.new(-math.sin(angle), 0, math.cos(angle))) * CFrame.Angles(0, math.rad(90), 0),
			Color = GOLD,
			Transparency = 0.1,
			Parent = folder,
		})
		table.insert(parts, p)
	end
	local disc = part({
		Name = "Disc",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.1, radius * 2, radius * 2),
		CFrame = CFrame.new(d.Center.X, y - 0.06, d.Center.Z) * CFrame.Angles(0, 0, math.rad(90)),
		Color = GOLD,
		Material = Enum.Material.ForceField,
		Transparency = 0.55,
		Parent = folder,
	})
	local posts = {}
	for i = 0, 3 do
		local angle = i * math.pi / 2 + math.pi / 4
		local at = Vector3.new(d.Center.X + math.cos(angle) * (radius + 1.2), y + 2.2, d.Center.Z + math.sin(angle) * (radius + 1.2))
		local post = part({
			Name = "Post",
			Size = Vector3.new(0.5, 4.4, 0.5),
			CFrame = CFrame.new(at),
			Color = Color3.fromRGB(70, 52, 36),
			Material = Enum.Material.Wood,
			Parent = folder,
		})
		local flame = part({
			Name = "Flame",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(0.9, 0.9, 0.9),
			CFrame = CFrame.new(at + Vector3.new(0, 2.5, 0)),
			Color = GOLD,
			Parent = folder,
		})
		local light = Instance.new("PointLight")
		light.Color = GOLD
		light.Range = 10
		light.Brightness = 1.2
		light.Parent = flame
		table.insert(posts, post)
		table.insert(posts, flame)
	end
	folder.Parent = ringFolder
	return { Folder = folder, Parts = parts, Disc = disc, Posts = posts }
end

local function ringColor(d: DuelView): Color3
	if d.Phase == "Fighting" then
		return RED
	elseif d.Phase == "Over" then
		return if d.Winner and d.Winner ~= 0 then GOLD else Theme.Subtext
	end
	return GOLD
end

local function removeRing(id: number)
	local ring = rings[id]
	rings[id] = nil
	if ring then
		local folder = ring.Folder
		for _, p in folder:GetDescendants() do
			if p:IsA("BasePart") then
				TweenService:Create(p, TweenInfo.new(0.5), { Transparency = 1 }):Play()
			end
		end
		task.delay(0.6, function()
			folder:Destroy()
		end)
	end
end

local function syncRing(d: DuelView)
	local visible = d.ZoneId == myZone() and OnlineClient.InWorld()
	if not visible then
		removeRing(d.Id)
		return
	end
	local ring = rings[d.Id]
	if not ring then
		ring = buildRing(d)
		rings[d.Id] = ring
	end
	local color = ringColor(d)
	for _, p in ring.Parts do
		p.Color = color
	end
	ring.Disc.Color = color
	for _, p in ring.Posts do
		if p.Name == "Flame" then
			p.Color = color
			local light = p:FindFirstChildOfClass("PointLight")
			if light then
				light.Color = color
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Screen pieces
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("OnlineDuels", 28)

	-- the 3-2-1 call: upper third, never the middle of the screen
	callLabel = UiKit.Label({
		Name = "Call",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.26),
		Size = UDim2.fromOffset(500, 90),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 72,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.4,
		Visible = false,
		Parent = gui,
	})
	callScale = UiKit.Create("UIScale", { Parent = callLabel })

	warnLabel = UiKit.Label({
		Name = "Warn",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 150),
		Size = UDim2.fromOffset(520, 30),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = RED,
		TextStrokeTransparency = 0.5,
		Visible = false,
		Parent = gui,
	})

	-- the duel bar: top centre, under the region banner
	bar = UiKit.Create("Frame", {
		Name = "DuelBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 88),
		Size = UDim2.fromOffset(520, 46),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		Visible = false,
		Parent = gui,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(RED, 1)
	stroke.Transparency = 0.4
	stroke.Parent = bar
	for i = 1, 2 do
		local left = i == 1
		barNames[i] = UiKit.Label({
			Position = if left then UDim2.fromOffset(12, 4) else UDim2.new(1, -212, 0, 4),
			Size = UDim2.fromOffset(200, 16),
			Text = "",
			TextSize = 13,
			TextXAlignment = if left then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right,
			Parent = bar,
		})
		local track = UiKit.Create("Frame", {
			Position = if left then UDim2.fromOffset(12, 24) else UDim2.new(1, -212, 0, 24),
			Size = UDim2.fromOffset(200, 12),
			BackgroundColor3 = Color3.fromRGB(40, 30, 30),
			BorderSizePixel = 0,
			Parent = bar,
		}, { UiKit.Corner(4) })
		barFills[i] = UiKit.Create("Frame", {
			AnchorPoint = if left then Vector2.new(0, 0) else Vector2.new(1, 0),
			Position = if left then UDim2.fromScale(0, 0) else UDim2.fromScale(1, 0),
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = if left then BLUE else RED,
			BorderSizePixel = 0,
			Parent = track,
		}, { UiKit.Corner(4) })
	end
	barClock = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 4),
		Size = UDim2.fromOffset(90, 18),
		Text = "⚔",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		Parent = bar,
	})
	yieldButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 23),
		Size = UDim2.fromOffset(60, 18),
		Text = "YIELD",
		TextSize = 11,
		Parent = bar,
	}, false, function()
		OnlineClient.Send("DuelForfeit")
	end)

	-- result banner
	banner = UiKit.Create("Frame", {
		Name = "DuelResult",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 140),
		Size = UDim2.fromOffset(460, 74),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.2,
		Visible = false,
		Parent = gui,
	}, { UiKit.Corner(10) })
	local bannerStroke = UiKit.Stroke(GOLD, 1.5)
	bannerStroke.Parent = banner
	bannerTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(1, 0, 0, 38),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 32,
		TextColor3 = GOLD,
		Parent = banner,
	})
	bannerSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 46),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		RichText = true,
		Parent = banner,
	})

	-- the WATCH chip for bystanders
	watchChip = UiKit.Create("TextButton", {
		Name = "WatchChip",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 88),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Text,
		Text = "",
		Visible = false,
		Parent = gui,
	}, { UiKit.Corner(6), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })
	local chipStroke = UiKit.Stroke(RED, 1)
	chipStroke.Transparency = 0.4
	chipStroke.Parent = watchChip

	-- the Coliseum queue bar (shown out of the world, over the main menu: its own gui above the menu's)
	local queueGui = OnlineUi.Gui("OnlineColiseumQueue", 55)
	queueBar = UiKit.Create("Frame", {
		Name = "ColiseumQueue",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 16),
		Size = UDim2.fromOffset(520, 40),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.15,
		Visible = false,
		Parent = queueGui,
	}, { UiKit.Corner(8) })
	local queueStroke = UiKit.Stroke(GOLD, 1)
	queueStroke.Parent = queueBar
	queueLabel = UiKit.Label({
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -150, 1, 0),
		Text = "",
		RichText = true,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = queueBar,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(124, 28),
		Text = "LEAVE QUEUE",
		TextSize = 13,
		Parent = queueBar,
	}, false, function()
		OnlineClient.Send("ColiseumLeave")
	end)

	OnlineUi.PassThrough(gui)
	OnlineUi.PassThrough(queueGui)

	-- the Coliseum panel (a modal window from the Lanista's dialog)
	local windowGui = OnlineUi.Gui("OnlineColiseum", 37)
	coliseumWindow = OnlineUi.Window({
		Name = "Coliseum",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(460, 300),
		Visible = false,
		Parent = windowGui,
	})
	UiKit.AutoScale(coliseumWindow, 820)
	OnlineUi.Title(coliseumWindow, "THE COLISEUM")
	OnlineUi.CloseButton(coliseumWindow, function()
		coliseumWindow.Visible = false
	end)
	UiKit.Label({
		Position = UDim2.fromOffset(20, 56),
		Size = UDim2.new(1, -40, 0, 140),
		Text = "⚔ Ranked arena: heroes against heroes, rated by the crowd.\n\n"
			.. "You leave the world for the arena lobby and wait for a ranked match. When it's over, you come back right "
			.. "where you stood. You can leave the queue until the match begins.",
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextWrapped = true,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = coliseumWindow,
	})
	coliseumRating = UiKit.Label({
		Position = UDim2.fromOffset(20, 200),
		Size = UDim2.new(1, -40, 0, 20),
		Text = "",
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = coliseumWindow,
	})
	-- wave 9: a queue per mode (separate ratings), plus the arena boards
	for i, mode in { "2v2", "3v3" } do
		OnlineUi.Button({
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 20 + (i - 1) * 112, 1, -18),
			Size = UDim2.fromOffset(102, 40),
			Text = mode,
			Parent = coliseumWindow,
		}, true, function()
			coliseumWindow.Visible = false
			OnlineClient.Send("ColiseumJoin", mode)
		end)
	end
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.fromOffset(190, 40),
		Text = "HALL OF CHAMPIONS",
		TextSize = 14,
		Parent = coliseumWindow,
	}, false, function()
		local module = script.Parent:FindFirstChild("LeaderboardUi")
		local ok, board = pcall(require, module :: ModuleScript)
		if ok and type(board) == "table" and type(board.Toggle) == "function" then
			coliseumWindow.Visible = false
			pcall(board.Toggle, true, "Arena")
		end
	end)
end

local function showCall(text: string, color: Color3?)
	callLabel.Text = text
	callLabel.TextColor3 = color or GOLD
	callLabel.Visible = true
	callScale.Scale = 1.6
	TweenService:Create(callScale, OnlineUi.POP, { Scale = 1 }):Play()
	OnlineUi.Sound("ui_click")
end

local function showResult(d: DuelView)
	if shownResult[d.Id] then
		return
	end
	shownResult[d.Id] = true
	local mine = isFighter(d)
	if not mine and not nearby(d, Duels.WatchRange) then
		return
	end
	local winnerName = if d.Winner == d.A.UserId then d.A.Name elseif d.Winner == d.B.UserId then d.B.Name else nil
	local loserName = if d.Winner == d.A.UserId then d.B.Name elseif d.Winner == d.B.UserId then d.A.Name else nil
	local reason = ({
		Defeated = "brought to their knees",
		LeftRing = "stepped out of the ring",
		Forfeit = "yielded",
		Left = "left the duel",
		Fell = "fell in battle",
		Time = "on points when time ran out",
	} :: { [string]: string })[d.Reason or ""] or ""
	if mine then
		if d.Winner == player.UserId then
			bannerTitle.Text = "VICTORY"
			bannerTitle.TextColor3 = GOLD
			OnlineUi.Sound("victory")
		elseif d.Winner == 0 or d.Winner == nil then
			bannerTitle.Text = "DRAW"
			bannerTitle.TextColor3 = Theme.Text
		else
			bannerTitle.Text = "DEFEAT"
			bannerTitle.TextColor3 = RED
		end
		local stats = type(d.Stats) == "table" and d.Stats[tostring(player.UserId)] or nil
		local record = if type(stats) == "table"
			then string.format("  ·  Duels won <font color=\"#ffffff\">%d</font> of %d", tonumber(stats.Won) or 0, tonumber(stats.Fought) or 0)
			else ""
		local who = if d.Winner == player.UserId then `{loserName or "Your foe"} {reason}` elseif winnerName then `{winnerName} wins: you {reason == "brought to their knees" and "were brought to your knees" or reason}` else "Neither hero gave way"
		bannerSub.Text = OnlineUi.EscapeRich(who) .. record
	else
		bannerTitle.Text = if winnerName then `{string.upper(winnerName)} WINS` else "DRAW"
		bannerTitle.TextColor3 = GOLD
		bannerSub.Text = OnlineUi.EscapeRich(if winnerName then `{loserName or "?"} {reason}` else `{d.A.Name} and {d.B.Name} fought to a standstill`)
	end
	banner.Visible = true
	banner.BackgroundTransparency = 1
	TweenService:Create(banner, OnlineUi.FADE, { BackgroundTransparency = 0.2 }):Play()
	task.delay(Duels.ResultTime, function()
		banner.Visible = false
	end)
end

----------------------------------------------------------------------------------------------------
-- Watching
----------------------------------------------------------------------------------------------------

local function stopWatching()
	if watching == nil then
		return
	end
	watching = nil
	local cam = camera()
	if cam and type(cam.SetOverride) == "function" then
		cam.SetOverride(nil)
	end
end

local function startWatching(id: number)
	local d = duels[id]
	local cam = camera()
	if not d or not cam or type(cam.SetOverride) ~= "function" or player:GetAttribute("PhotoMode") == true then
		return
	end
	watching = id
	watchAngle = math.rad(45)
	cam.SetOverride(function(dt: number)
		local duel = duels[id]
		local center = if duel then duel.Center else Vector3.zero
		watchAngle += dt * 0.12
		local radius = (if duel then duel.Radius else Duels.Radius) * 2.1
		local eye = center + Vector3.new(math.cos(watchAngle) * radius, radius * 0.95, math.sin(watchAngle) * radius)
		return CFrame.lookAt(eye, center + Vector3.new(0, 2, 0)), 40
	end)
end

function DuelUi.IsWatching(): boolean
	return watching ~= nil
end

function DuelUi.Challenge(userId: number)
	OnlineClient.Send("DuelChallenge", userId)
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onDuel(d: any)
	if type(d) ~= "table" or type(d.Id) ~= "number" or typeof(d.Center) ~= "Vector3" or type(d.A) ~= "table" or type(d.B) ~= "table" then
		return
	end
	duels[d.Id] = d
	syncRing(d)
	if d.Phase == "Over" then
		showResult(d)
		if watching == d.Id then
			task.delay(Duels.ResultTime - 0.5, function()
				if watching == d.Id then
					stopWatching()
				end
			end)
		end
	end
end

local function onGone(id: any)
	if type(id) ~= "number" then
		return
	end
	duels[id] = nil
	lastCall[id] = nil
	removeRing(id)
	if watching == id then
		stopWatching()
	end
end

local function onInvite(data: any)
	local ui = social()
	local fromUserId = data.FromUserId
	if not ui or type(ui.Prompt) ~= "function" or type(fromUserId) ~= "number" then
		return
	end
	ui.Prompt(
		string.format('⚔ <font color="%s">%s</font> challenges you to a duel!', OnlineUi.Hex(RED), OnlineUi.EscapeRich(tostring(data.FromName or "Someone"))),
		function()
			OnlineClient.Send("DuelAccept", fromUserId)
		end,
		function()
			OnlineClient.Send("DuelDecline", fromUserId)
		end,
		os.time() + (tonumber(data.Expires) or Duels.InviteTimeout)
	)
	OnlineUi.Sound("ui_click")
end

local function setHealth(index: number, model: Model?)
	local fill = barFills[index]
	local health = model and model:GetAttribute("Health")
	local max = model and model:GetAttribute("MaxHealth")
	local frac = if type(health) == "number" and type(max) == "number" and max > 0 then math.clamp(health / max, 0, 1) else 0
	fill.Size = UDim2.fromScale(frac, 1)
end

local function update()
	local now = serverNow()
	local focus: DuelView? = nil -- the duel the bar / calls are about
	local chip: DuelView? = nil
	for _, d in duels do
		if d.ZoneId == myZone() then
			if isFighter(d) then
				focus = d
			elseif d.Phase ~= "Over" and (watching == d.Id or nearby(d, Duels.WatchRange)) then
				focus = focus or d
				chip = chip or d
			end
		end
	end
	-- calls
	local called = false
	if focus and focus.Phase ~= "Over" then
		local text: string? = nil
		if focus.Phase == "Countdown" then
			local left = math.ceil(focus.StartsAt - now)
			text = if left >= 1 then tostring(math.min(left, 3)) else "FIGHT!"
		elseif focus.Phase == "Fighting" and now - focus.StartsAt < 1.1 then
			text = "FIGHT!"
		end
		if text then
			called = true
			if lastCall[focus.Id] ~= text then
				lastCall[focus.Id] = text
				showCall(text, if text == "FIGHT!" then RED else GOLD)
			end
		end
	end
	if not called and callLabel.Visible then
		callLabel.Visible = false
	end
	-- the bar
	if focus and focus.Phase ~= "Over" then
		bar.Visible = true
		barNames[1].Text = focus.A.Name
		barNames[2].Text = focus.B.Name
		setHealth(1, modelOf(focus.A))
		setHealth(2, modelOf(focus.B))
		barClock.Text = if focus.Phase == "Fighting" then "⚔ " .. clock(focus.EndsAt - now) else "⚔"
		yieldButton.Visible = isFighter(focus) and focus.Phase == "Fighting"
	else
		bar.Visible = false
	end
	-- the chip (moves under the bar)
	if chip and not (focus and isFighter(focus)) then
		watchChip.Visible = true
		watchChip.Position = UDim2.new(0.5, 0, 0, if bar.Visible then 140 else 88)
		watchChip.Text = string.format('⚔ %s vs %s   <font color="%s">%s</font>', OnlineUi.EscapeRich(chip.A.Name), OnlineUi.EscapeRich(chip.B.Name),
			OnlineUi.Hex(RED), if watching == chip.Id then "STOP WATCHING" else "WATCH")
	else
		watchChip.Visible = false
	end
	if watching and (not duels[watching] or not OnlineClient.InWorld()) then
		stopWatching()
	end
	-- the Coliseum queue
	local queued = player:GetAttribute("ColiseumQueued") == true and not OnlineClient.InWorld()
	if queued then
		queuedSince = queuedSince or os.clock()
		local inMatch = player:GetAttribute("MatchTeam") ~= nil
		queueLabel.Text = if inMatch
			then '⚔ <font color="#f0c45c">COLISEUM</font>  ·  fight well, champion: you return to the world after the match'
			else string.format('⚔ <font color="#f0c45c">COLISEUM</font>  ·  waiting for a ranked match  %s', clock(os.clock() - (queuedSince :: number)))
		queueBar.Visible = not inMatch
	else
		queuedSince = nil
		queueBar.Visible = false
	end
end

local function rebuildRings()
	for id in rings do
		local d = duels[id]
		if not d or d.ZoneId ~= myZone() or not OnlineClient.InWorld() then
			removeRing(id)
		end
	end
	for _, d in duels do
		syncRing(d)
	end
end

----------------------------------------------------------------------------------------------------
-- Chat commands
----------------------------------------------------------------------------------------------------

local function findPlayer(text: string): Player?
	local needle = string.lower(text)
	if needle == "" then
		return nil
	end
	local best: Player? = nil
	for _, p in Players:GetPlayers() do
		if p ~= player then
			local name, display = string.lower(p.Name), string.lower(p.DisplayName)
			if name == needle or display == needle then
				return p
			end
			if not best and (string.sub(name, 1, #needle) == needle or string.sub(display, 1, #needle) == needle) then
				best = p
			end
		end
	end
	return best
end

local function makeCommands()
	if TextChatService.ChatVersion ~= Enum.ChatVersion.TextChatService then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "PantheonDuelCommands"
	local duel = Instance.new("TextChatCommand")
	duel.Name = "Duel"
	duel.PrimaryAlias = "/duel"
	duel.Triggered:Connect(function(_source, message: string)
		local name = string.match(message, "^%S+%s+(.-)%s*$") or ""
		local target = findPlayer(name)
		if target then
			DuelUi.Challenge(target.UserId)
		end
	end)
	duel.Parent = folder
	local yield = Instance.new("TextChatCommand")
	yield.Name = "Yield"
	yield.PrimaryAlias = "/yield"
	yield.SecondaryAlias = "/forfeit"
	yield.Triggered:Connect(function()
		OnlineClient.Send("DuelForfeit")
	end)
	yield.Parent = folder
	folder.Parent = TextChatService
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function DuelUi.Start()
	build()
	watchChip.Activated:Connect(function()
		local chipDuel: DuelView? = nil
		for _, d in duels do
			if d.ZoneId == myZone() and d.Phase ~= "Over" and not isFighter(d) and (watching == d.Id or nearby(d, Duels.WatchRange)) then
				chipDuel = d
				break
			end
		end
		if watching then
			stopWatching()
		elseif chipDuel then
			startWatching(chipDuel.Id)
		end
	end)
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Duel" then
			onDuel(data)
		elseif kind == "DuelGone" and type(data) == "table" then
			onGone(data.Id)
		elseif kind == "DuelList" and type(data) == "table" then
			for _, d in (type(data.Duels) == "table" and data.Duels or {}) do
				onDuel(d)
			end
		elseif kind == "DuelInvite" and type(data) == "table" then
			onInvite(data)
		elseif kind == "DuelWarn" and type(data) == "table" then
			warnLabel.Text = string.format("RETURN TO THE RING  %d", tonumber(data.Seconds) or 0)
			warnLabel.Visible = true
			task.delay(1.1, function()
				if warnLabel.Text == string.format("RETURN TO THE RING  %d", tonumber(data.Seconds) or 0) then
					warnLabel.Visible = false
				end
			end)
		elseif kind == "OpenScreen" and type(data) == "table" and data.Screen == "Coliseum" then
			local rating = player:GetAttribute("Rating")
			coliseumRating.Text = if type(rating) == "number" then `Your rating: {rating}` else "Your rating: unranked"
			coliseumWindow.Visible = true
		elseif kind == "InWorld" then
			rebuildRings()
			if data ~= true then
				stopWatching()
				coliseumWindow.Visible = false
			end
		end
	end)
	player:GetAttributeChangedSignal("OnlineZone"):Connect(rebuildRings)
	pcall(makeCommands)
	local warned = false
	RunService.RenderStepped:Connect(function()
		local ok, err = pcall(update)
		if not ok and not warned then
			warned = true
			warn("[DuelUi] " .. tostring(err))
		end
	end)
end

return DuelUi
