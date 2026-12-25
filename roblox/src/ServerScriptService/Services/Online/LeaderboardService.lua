-- Pantheon Online leaderboards (ONLINE.md "Wave 9", Stream C): one place to read every board, the fastest-clear and
-- achievement-point boards, and the leaderboard monument in Helios' Rest. Client: Controllers/Online/LeaderboardUi.
--
-- Boards (kind, sub, season):
--   "Rift"     sub "All" | classId, season bool      RiftService.ReadBoard (its own stores and cache)
--   "Arena"    sub "2v2" | "3v3", season bool        RatingService's OrderedDataStores (RatingService.BoardStore):
--                                                    season = this arena season's board, else the all-time one
--   "Points"   sub "All"                             achievement points of the hero (AchievementService.Points)
--   "Dungeon"  sub = a dungeon id ("Necropolis"...)  fastest clear, seconds (lower is better)
--   "Raid"     sub = "Erebus"                        fastest clear of the Halls of Erebus
-- Stores (DataStores names, "_Studio" in Studio): "AchievePoints_v1" (scope "All"), "FastClear_v1_<Kind>_<id>" (scope
-- "All"); keys tostring(UserId). Writes only on improvement: a session cache of each player's best skips writes that
-- can't improve, and UpdateAsync keeps the best (max points / min seconds), with the request budget checked and
-- retries. Reads: GetSortedAsync(top 50), cached CACHE_TTL s per board, one fetch at a time per board, names
-- batched through UserService. Studio without Config.Online.PersistInStudio = true: in-memory boards (as RiftService).
--
-- Clear times come from the group-content services (not this one):
--   LeaderboardService.SubmitClear(players, kind ("Dungeon" | "Raid"), id, seconds)
-- DungeonGateService (a dungeon victory) and RaidService (Erebus defeated) call it; see ONLINE.md Stream C notes.
--
-- The monument: a stone plinth with a SurfaceGui board in Helios' Rest (MONUMENT_AT, zone-local), built once the
-- Outskirts zone exists (Workspace.World.Outskirts.LeaderboardMonument). It shows the top 10 of one board and cycles
-- through MONUMENT_BOARDS every CYCLE seconds; its ProximityPrompt (F) opens the window (OpenScreen "Leaderboards").
--
-- OnlineAction: BoardGet(kind, sub, season). OnlineEvent: "Board" { Kind, Sub, Season, Title, SeasonName?, Unit
--   ("Rift" | "Rating" | "Points" | "Time"), Entries = {{ Rank, UserId, Name, Value, Text }}, Mine = { Rank?, Text }?,
--   Live }, "OpenScreen" { Screen = "Leaderboards" }.
-- API: Start(), SubmitClear(players, kind, id, seconds), SubmitPoints(player), Read(kind, sub, season) -> view.
-- Debug: BoardClear(kind, id, seconds, playerName?) (a fake clear), BoardRefresh() (drops the caches).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local UserService = game:GetService("UserService")

local Config = require(ReplicatedStorage.Shared.Config)
local Ranks = require(ReplicatedStorage.Shared.Ranks)
local Rifts = require(ReplicatedStorage.Shared.Online.Rifts)
local OnlineNet = require(script.Parent.OnlineNet)
local DataStores = require(script.Parent.Parent.DataStores)

local getRift = OnlineNet.Lazy("Online/RiftService")
local getRating = OnlineNet.Lazy("RatingService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getTraining = OnlineNet.Lazy("TrainingService")

local Raids: any = nil
local Seasons: any = nil
do
	local ok, raids = pcall(require, ReplicatedStorage.Shared.Online.Raids)
	Raids = if ok then raids else nil
	local okS, seasons = pcall(require, ReplicatedStorage.Shared.Online.Seasons)
	Seasons = if okS then seasons else nil
end

local LeaderboardService = {}

local online = (Config :: any).Online or {}
local matchConfig = Config.Match :: any
local PERSIST = online.PersistInStudio -- DataStores.Mode: Live on servers; Studio only when true
local TOP = 50
local CACHE_TTL = 60
local ASK_COOLDOWN = 1
local POINTS_STORE = "AchievePoints_v1"
local CLEAR_STORE = "FastClear_v1"
local MONUMENT_ZONE = "Outskirts"
local MONUMENT_AT = Vector3.new(-300, 0, 222) -- zone-local: north of the Helios' Rest waypoint plaza, facing the camera (+Z)
local CYCLE = 10
local MONUMENT_ROWS = 10
local MONUMENT_BOARDS = {
	{ "Rift", "All", false },
	{ "Arena", "2v2", true },
	{ "Arena", "3v3", true },
	{ "Points", "All", false },
	{ "Raid", "Erebus", false },
	{ "Dungeon", "Necropolis", false },
	{ "Dungeon", "Yomi", false },
	{ "Dungeon", "Asphodel", false },
}

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[LeaderboardService] {message}`)
	end
end

local function call(module: any, name: string, ...): (boolean, any, any, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil, nil, nil
	end
	local ok, a, b, c = pcall(module[name], ...)
	if not ok then
		warnOnce("call:" .. name .. tostring(a), `{name} failed: {a}`)
	end
	return ok, a, b, c
end

----------------------------------------------------------------------------------------------------
-- Names
----------------------------------------------------------------------------------------------------

local names: { [number]: string } = {}

local function resolveNames(userIds: { number })
	local missing = {}
	for _, id in userIds do
		if not names[id] then
			local player = Players:GetPlayerByUserId(id)
			if player then
				names[id] = player.DisplayName
			elseif id > 0 then
				table.insert(missing, id)
			end
		end
	end
	for start = 1, #missing, 100 do
		local batch = table.move(missing, start, math.min(start + 99, #missing), 1, {})
		local ok, infos = pcall(UserService.GetUserInfosByUserIdsAsync, UserService, batch)
		if ok and type(infos) == "table" then
			for _, info in infos do
				if type(info) == "table" and type(info.Id) == "number" then
					names[info.Id] = info.DisplayName or info.Username or `#{info.Id}`
				end
			end
		end
	end
	for _, id in userIds do
		if not names[id] then
			names[id] = `#{id}`
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Ordered boards (points, clears, arena reads)
----------------------------------------------------------------------------------------------------

local memory: { [string]: { [number]: number } } = {} -- "<store>|<scope>" -> { [userId] = value } (this session)
local cache: { [string]: { At: number, Rows: { { UserId: number, Value: number } }, Live: boolean } } = {}
local fetching: { [string]: boolean } = {}

local function budget(kind: Enum.DataStoreRequestType): boolean
	local ok, value = pcall(DataStoreService.GetRequestBudgetForRequestType, DataStoreService, kind)
	return not ok or value > 0
end

-- Our own stores (points, clears): DataStores' mode rules (Off in Studio unless PersistInStudio = true).
local function ownStore(store: string, scope: string): OrderedDataStore?
	local ok, result = pcall(DataStores.GetOrdered, store, scope, PERSIST)
	return if ok then result else nil
end

-- RatingService's arena boards: persisted exactly when RatingService persists.
local function arenaStore(store: string): OrderedDataStore?
	local okP, persisted = call(getRating(), "Persisted")
	if not (okP and persisted == true) then
		return nil
	end
	local ok, result = pcall(DataStores.ForceGetOrdered, store)
	return if ok then result else nil
end

-- Keeps the best value (ascending: lower is better) for userId on a board; writes only when it improves.
local function submit(store: string, scope: string, userId: number, value: number, ascending: boolean)
	local key = store .. "|" .. scope
	local board = memory[key] or {}
	memory[key] = board
	local known = board[userId]
	if known and (if ascending then known <= value else known >= value) then
		return -- no improvement this session: no write
	end
	board[userId] = value
	cache[key] = nil
	local ordered = ownStore(store, scope)
	if not ordered then
		return
	end
	task.spawn(function()
		for attempt = 1, 4 do
			while not budget(Enum.DataStoreRequestType.UpdateAsync) do
				task.wait(2)
			end
			local ok, err = pcall(function()
				(ordered :: OrderedDataStore):UpdateAsync(tostring(userId), function(old: any)
					if type(old) == "number" and (if ascending then old <= value else old >= value) then
						return nil -- the stored one is as good: no change
					end
					return value
				end)
			end)
			if ok then
				return
			end
			warnOnce("write" .. tostring(err), `board write failed ({err}); retrying`)
			task.wait(2 ^ attempt)
		end
	end)
end

local function readRows(key: string, ordered: OrderedDataStore?, ascending: boolean): ({ { UserId: number, Value: number } }, boolean)
	local cached = cache[key]
	if cached and os.clock() - cached.At < CACHE_TTL then
		return cached.Rows, cached.Live
	end
	if fetching[key] then
		for _ = 1, 40 do
			task.wait(0.25)
			if not fetching[key] then
				break
			end
		end
		local after = cache[key]
		if after then
			return after.Rows, after.Live
		end
	end
	fetching[key] = true
	local rows: { { UserId: number, Value: number } } = {}
	local live = false
	if ordered and budget(Enum.DataStoreRequestType.GetSortedAsync) then
		local ok, page = pcall(function()
			return (ordered :: OrderedDataStore):GetSortedAsync(ascending, TOP):GetCurrentPage()
		end)
		if ok and type(page) == "table" then
			live = true
			for _, entry in page do
				local userId = tonumber(entry.key)
				if userId and type(entry.value) == "number" then
					table.insert(rows, { UserId = userId, Value = entry.value })
				end
			end
		else
			warnOnce("read" .. key, `board read failed ({page}); showing this server's values`)
		end
	end
	-- this session's own values join in (fresh writes may not be readable yet; Studio has only these)
	local at: { [number]: number } = {}
	for i, row in rows do
		at[row.UserId] = i
	end
	for userId, value in memory[key] or {} do
		local i = at[userId]
		if i then
			rows[i].Value = if ascending then math.min(rows[i].Value, value) else math.max(rows[i].Value, value)
		else
			table.insert(rows, { UserId = userId, Value = value })
		end
	end
	table.sort(rows, function(a, b)
		if a.Value == b.Value then
			return a.UserId < b.UserId
		end
		return if ascending then a.Value < b.Value else a.Value > b.Value
	end)
	while #rows > TOP do
		table.remove(rows)
	end
	local ids = {}
	for _, row in rows do
		table.insert(ids, row.UserId)
	end
	resolveNames(ids)
	cache[key] = { At = os.clock(), Rows = rows, Live = live }
	fetching[key] = nil
	return rows, live
end

----------------------------------------------------------------------------------------------------
-- Submitting
----------------------------------------------------------------------------------------------------

local CLEAR_KINDS = { Dungeon = true, Raid = true }

local function clearStore(kind: string, id: string): string
	return `{CLEAR_STORE}_{kind}_{id}`
end

local function validId(id: any): boolean
	return type(id) == "string" and #id > 0 and #id <= 32 and string.match(id, "^[%w_]+$") ~= nil
end

-- A party cleared a dungeon / the raid in `seconds`: each player's best time on that board (writes on improvement).
function LeaderboardService.SubmitClear(players: { Player }, kind: string, id: string, seconds: number)
	if not CLEAR_KINDS[kind] or not validId(id) or type(seconds) ~= "number" or seconds ~= seconds or seconds < 5 or seconds > 86400 then
		return
	end
	local value = math.floor(seconds + 0.5)
	for _, player in players or {} do
		if typeof(player) == "Instance" and player:IsA("Player") and player.Parent == Players then
			names[player.UserId] = player.DisplayName
			submit(clearStore(kind, id), "All", player.UserId, value, true)
		end
	end
end

local pointsSent: { [Player]: number } = {}

-- The player's hero's achievement points onto the board (only when higher than what this session sent).
function LeaderboardService.SubmitPoints(player: Player)
	local ok, points = call(getAchievements(), "Points", player)
	if not ok or type(points) ~= "number" or points <= 0 or points <= (pointsSent[player] or 0) then
		return
	end
	pointsSent[player] = points
	names[player.UserId] = player.DisplayName
	submit(POINTS_STORE, "All", player.UserId, points, false)
end

----------------------------------------------------------------------------------------------------
-- Reading a board
----------------------------------------------------------------------------------------------------

local function activityName(id: string): string
	local activity = Raids and type(Raids.Activity) == "function" and Raids.Activity(id)
	return if type(activity) == "table" and activity.Name then activity.Name else id
end

local function queueMode(sub: any): string
	for _, id in matchConfig.QueueModes or {} do
		if id == sub then
			return id
		end
	end
	return matchConfig.Mode
end

-- A board view (see the header); `player` (optional) fills Mine.
function LeaderboardService.Read(kind: string, sub: any, season: any, player: Player?): any
	local view: any = { Kind = kind, Sub = sub, Season = season == true, Entries = {}, Live = false }
	if kind == "Rift" then
		local ok, entries, live, seasonName = call(getRift(), "ReadBoard", sub, season == true)
		view.Sub = if type(sub) == "string" then sub else "All"
		view.Title = "Rift Ladder"
		view.Unit = "Rift"
		view.SeasonName = seasonName
		view.Live = ok and live == true
		for _, e in (if ok and type(entries) == "table" then entries else {}) do
			table.insert(view.Entries, { Rank = e.Rank, UserId = e.UserId, Name = e.Name, Value = e.Tier, Text = `Rift {e.Tier} · {Rifts.FormatTime(e.Time)}` })
		end
	elseif kind == "Arena" then
		local modeId = queueMode(sub)
		view.Sub = modeId
		local def = matchConfig.Modes[modeId] or {}
		view.Title = `Arena {modeId}{if def.Name then " · " .. def.Name else ""}`
		view.Unit = "Rating"
		local current = if season == true and Seasons then Seasons.Current() else nil
		view.Season = current ~= nil
		view.SeasonName = if current then current.Name else nil
		local okStore, store = call(getRating(), "BoardStore", modeId, if current then current.Id else nil)
		local storeName = if okStore and type(store) == "string" then store else `ArenaRating_v1_{modeId}`
		local key = "arena|" .. storeName
		-- the live ratings of players on this server join in (Studio has only these)
		local board = {}
		for _, p in Players:GetPlayers() do
			local okS, summary = call(getRating(), "Summary", p)
			local m = okS and type(summary) == "table" and summary.Modes and summary.Modes[modeId]
			if m and (m.Wins + m.Losses) > 0 and (not current or summary.Season == current.Id) then
				board[p.UserId] = m.Rating
				names[p.UserId] = p.DisplayName
			end
		end
		memory[key] = board
		local rows, live = readRows(key, arenaStore(storeName), false)
		view.Live = live
		for rank, row in rows do
			table.insert(view.Entries, { Rank = rank, UserId = row.UserId, Name = names[row.UserId] or `#{row.UserId}`, Value = row.Value, Text = `{math.floor(row.Value)} · {Ranks.ForRating(row.Value).Name}` })
		end
	elseif kind == "Points" then
		view.Sub = "All"
		view.Title = "Achievement Points"
		view.Unit = "Points"
		if player then
			LeaderboardService.SubmitPoints(player)
		end
		local key = POINTS_STORE .. "|All"
		local rows, live = readRows(key, ownStore(POINTS_STORE, "All"), false)
		view.Live = live
		for rank, row in rows do
			table.insert(view.Entries, { Rank = rank, UserId = row.UserId, Name = names[row.UserId] or `#{row.UserId}`, Value = row.Value, Text = `{math.floor(row.Value)} pts` })
		end
	elseif CLEAR_KINDS[kind] and validId(sub) then
		view.Title = `Fastest Clear · {activityName(sub)}`
		view.Unit = "Time"
		local store = clearStore(kind, sub)
		local rows, live = readRows(store .. "|All", ownStore(store, "All"), true)
		view.Live = live
		for rank, row in rows do
			table.insert(view.Entries, { Rank = rank, UserId = row.UserId, Name = names[row.UserId] or `#{row.UserId}`, Value = row.Value, Text = Rifts.FormatTime(row.Value) })
		end
	else
		return nil
	end
	if player then
		for _, e in view.Entries do
			if e.UserId == player.UserId then
				view.Mine = { Rank = e.Rank, Text = e.Text }
				break
			end
		end
		if not view.Mine then
			if kind == "Arena" then
				local okS, summary = call(getRating(), "Summary", player)
				local m = okS and type(summary) == "table" and summary.Modes and summary.Modes[view.Sub]
				if m then
					view.Mine = { Text = `{m.Rating} · {Ranks.ForRating(m.Rating).Name} ({m.Wins}W {m.Losses}L)` }
				end
			elseif kind == "Points" then
				local okP, points = call(getAchievements(), "Points", player)
				if okP and type(points) == "number" then
					view.Mine = { Text = `{points} pts` }
				end
			elseif CLEAR_KINDS[kind] then
				local mine = (memory[clearStore(kind, sub) .. "|All"] or {})[player.UserId]
				if mine then
					view.Mine = { Text = Rifts.FormatTime(mine) }
				end
			end
		end
	end
	return view
end

local lastAsk: { [Player]: number } = {}
local pendingAsk: { [Player]: { any } } = {}

local function onBoardGet(player: Player, kind: any, sub: any, season: any)
	if type(kind) ~= "string" or (sub ~= nil and not OnlineNet.IsString(sub, 32)) then
		return
	end
	local wait = ASK_COOLDOWN - (os.clock() - (lastAsk[player] or 0))
	if wait > 0 then
		local queued = pendingAsk[player] ~= nil
		pendingAsk[player] = { kind, sub, season }
		if not queued then
			task.delay(wait, function()
				local args = pendingAsk[player]
				pendingAsk[player] = nil
				if args and player.Parent == Players then
					onBoardGet(player, args[1], args[2], args[3])
				end
			end)
		end
		return
	end
	lastAsk[player] = os.clock()
	local ok, view = pcall(LeaderboardService.Read, kind, sub, season == true, player)
	if not ok then
		warnOnce("read:" .. tostring(view), `board {kind}/{tostring(sub)} failed: {view}`)
		return
	end
	if view then
		OnlineNet.Fire(player, "Board", view)
	end
end

----------------------------------------------------------------------------------------------------
-- The monument
----------------------------------------------------------------------------------------------------

local monument: Model? = nil
local monumentRows: { { Rank: TextLabel, Name: TextLabel, Value: TextLabel } } = {}
local monumentTitle: TextLabel? = nil
local monumentSub: TextLabel? = nil
local monumentIndex = 0

local GOLD = Color3.fromRGB(240, 196, 92)
local INK = Color3.fromRGB(24, 18, 14)
local PARCHMENT = Color3.fromRGB(236, 222, 190)

local function zoneOrigin(): (Instance?, Vector3?, number?)
	local world = workspace:FindFirstChild("World")
	local folder = world and world:FindFirstChild(MONUMENT_ZONE)
	if not folder then
		return nil, nil, nil
	end
	local origin = folder:GetAttribute("Origin")
	local floorY: number? = nil
	local okZone, zone = call(getWorld(), "GetZone", MONUMENT_ZONE)
	if okZone and type(zone) == "table" then
		if typeof(zone.Origin) == "Vector3" then
			origin = zone.Origin
		end
		if type(zone.FloorY) == "number" then
			floorY = zone.FloorY
		end
	end
	if typeof(origin) ~= "Vector3" then
		return nil, nil, nil
	end
	return folder, origin, floorY or origin.Y
end

local function textLabel(props: { [string]: any }): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = PARCHMENT
	label.TextScaled = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	for k, v in props do
		(label :: any)[k] = v
	end
	return label
end

local function buildMonument()
	if monument and monument.Parent then
		return
	end
	local folder, origin, floorY = zoneOrigin()
	if not folder or not origin or not floorY then
		return
	end
	local base = Vector3.new(origin.X + MONUMENT_AT.X, floorY, origin.Z + MONUMENT_AT.Z)
	local model = Instance.new("Model")
	model.Name = "LeaderboardMonument"
	local function part(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, collide: boolean?): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = cf
		p.Color = color
		p.Material = material
		p.Anchored = true
		p.CanCollide = collide == true
		p.CanTouch = false
		p.CanQuery = collide == true
		p.Parent = model
		return p
	end
	local facing = CFrame.lookAt(base, base + Vector3.zAxis) -- front face toward the camera (+Z)
	local sand = Color3.fromRGB(196, 160, 112)
	local stone = Color3.fromRGB(150, 118, 78)
	part("Plinth", Vector3.new(15, 1.4, 6), facing * CFrame.new(0, 0.7, 0), stone, Enum.Material.Sandstone, true)
	part("Step", Vector3.new(13, 0.8, 4.6), facing * CFrame.new(0, 1.8, 0), sand, Enum.Material.Sandstone, true)
	for _, x in { -6.2, 6.2 } do
		part("Pillar", Vector3.new(1.6, 11, 1.6), facing * CFrame.new(x, 7.7, 0), sand, Enum.Material.Sandstone, true)
		part("Capital", Vector3.new(2.2, 0.8, 2.2), facing * CFrame.new(x, 13.6, 0), stone, Enum.Material.Sandstone)
	end
	local board = part("Board", Vector3.new(10.6, 10, 0.7), facing * CFrame.new(0, 7.6, 0), Color3.fromRGB(46, 34, 26), Enum.Material.Slate, true)
	part("Lintel", Vector3.new(15, 1.2, 2.4), facing * CFrame.new(0, 14.4, 0), stone, Enum.Material.Sandstone)
	local crest = part("Crest", Vector3.new(1.6, 1.6, 0.4), facing * CFrame.new(0, 15.7, 0) * CFrame.Angles(0, 0, math.rad(45)), GOLD, Enum.Material.Neon)
	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Range = 14
	light.Brightness = 1.2
	light.Parent = crest

	local gui = Instance.new("SurfaceGui")
	gui.Name = "BoardGui"
	gui.Face = Enum.NormalId.Front -- the part looks +Z (lookAt): its Front face (the LookVector side) faces the camera
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0
	gui.Brightness = 1.4
	gui.MaxDistance = 160
	gui.Parent = board
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = INK
	frame.BackgroundTransparency = 0.05
	frame.BorderSizePixel = 0
	frame.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = GOLD
	stroke.Thickness = 6
	stroke.Parent = frame
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0.04, 0), UDim.new(0.04, 0)
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0.03, 0), UDim.new(0.03, 0)
	pad.Parent = frame
	monumentTitle = textLabel({ Size = UDim2.fromScale(1, 0.1), TextColor3 = GOLD, Font = Enum.Font.GothamBlack, TextXAlignment = Enum.TextXAlignment.Center, Text = "THE HALL OF CHAMPIONS", Parent = frame })
	monumentSub = textLabel({ Position = UDim2.fromScale(0, 0.1), Size = UDim2.fromScale(1, 0.06), TextColor3 = Color3.fromRGB(168, 156, 136), Font = Enum.Font.GothamMedium, TextXAlignment = Enum.TextXAlignment.Center, Text = "", Parent = frame })
	table.clear(monumentRows)
	for i = 1, MONUMENT_ROWS do
		local y = 0.19 + (i - 1) * 0.08
		local color = if i == 1 then GOLD elseif i <= 3 then Color3.fromRGB(220, 220, 235) else PARCHMENT
		table.insert(monumentRows, {
			Rank = textLabel({ Position = UDim2.fromScale(0, y), Size = UDim2.fromScale(0.1, 0.065), TextColor3 = color, Font = Enum.Font.GothamBlack, Text = `{i}`, Parent = frame }),
			Name = textLabel({ Position = UDim2.fromScale(0.11, y), Size = UDim2.fromScale(0.55, 0.065), TextColor3 = color, Text = "", Parent = frame }),
			Value = textLabel({ Position = UDim2.fromScale(0.66, y), Size = UDim2.fromScale(0.34, 0.065), TextColor3 = color, TextXAlignment = Enum.TextXAlignment.Right, Text = "", Parent = frame }),
		})
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "BoardsPrompt"
	prompt.ActionText = "Read the boards"
	prompt.ObjectText = "Hall of Champions"
	prompt.KeyboardKeyCode = Enum.KeyCode.F
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = board
	prompt.Triggered:Connect(function(player: Player)
		OnlineNet.Fire(player, "OpenScreen", { Screen = "Leaderboards" })
	end)

	model.PrimaryPart = board
	model:SetAttribute("LeaderboardMonument", true)
	model.Parent = folder
	monument = model
end

local function showOnMonument()
	if not monument or not monument.Parent or not monumentTitle then
		return
	end
	monumentIndex = monumentIndex % #MONUMENT_BOARDS + 1
	local spec = MONUMENT_BOARDS[monumentIndex]
	local view = LeaderboardService.Read(spec[1], spec[2], spec[3], nil)
	if not view then
		return
	end
	(monumentTitle :: TextLabel).Text = string.upper(view.Title or "")
	if monumentSub then
		monumentSub.Text = (if view.SeasonName then view.SeasonName elseif view.Unit == "Time" then "fastest clears" else "all time")
			.. "  ·  press F to read every board"
	end
	for i, row in monumentRows do
		local e = view.Entries[i]
		row.Name.Text = if e then e.Name else (if i == 1 then "No names yet. Be the first." else "")
		row.Value.Text = if e then e.Text else ""
		row.Rank.Text = if e or i == 1 then `{i}` else ""
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function LeaderboardService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("BoardGet", onBoardGet)

	Players.PlayerRemoving:Connect(function(player)
		lastAsk[player] = nil
		pendingAsk[player] = nil
		pointsSent[player] = nil
	end)

	-- achievement points: on every unlock, and a slow sweep (a hero loaded with points earned elsewhere)
	task.defer(function()
		local achievements = getAchievements()
		local unlocked = achievements and achievements.Unlocked
		if unlocked and type(unlocked.Connect) == "function" then
			unlocked:Connect(function(player)
				task.delay(1, function()
					if player.Parent == Players then
						pcall(LeaderboardService.SubmitPoints, player)
					end
				end)
			end)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(30)
			for _, player in Players:GetPlayers() do
				pcall(LeaderboardService.SubmitPoints, player)
			end
		end
	end)

	-- the monument: built once Helios' Rest exists, then a new board every CYCLE seconds
	task.spawn(function()
		while true do
			local ok, err = pcall(buildMonument)
			if not ok then
				warnOnce("monument" .. tostring(err), `monument build failed: {err}`)
			end
			if monument and monument.Parent then
				local okShow, errShow = pcall(showOnMonument)
				if not okShow then
					warnOnce("show" .. tostring(errShow), `monument update failed: {errShow}`)
				end
				task.wait(CYCLE)
			else
				task.wait(3)
			end
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" and RunService:IsStudio() then
		-- BoardClear(kind, id, seconds, playerName?): a fake clear for the fastest-clear boards
		training.RegisterDebugCommand("BoardClear", function(kind: any, id: any, seconds: any, name: any)
			local player = if type(name) == "string" then Players:FindFirstChild(name) else Players:GetPlayers()[1]
			if not player or not player:IsA("Player") then
				return "no player"
			end
			LeaderboardService.SubmitClear({ player }, tostring(kind or "Dungeon"), tostring(id or "Necropolis"), tonumber(seconds) or 600)
			return "submitted"
		end)
		training.RegisterDebugCommand("BoardRefresh", function()
			table.clear(cache)
			return "caches dropped"
		end)
	end
end

return LeaderboardService
