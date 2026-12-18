--!strict
-- Pantheon Online Paragon (roblox/ONLINE.md "Endgame loops"; numbers in Shared/Online/Paragon): XP earned at the level
-- cap (Leveling.MaxLevel) fills Paragon levels instead of vanishing (ProgressionService.OverflowXp); every Paragon level
-- is one point to spend on the Might / Vitality / Precision / Celerity boards. The boards' sheet joins the gear sheet
-- (GearStatService.ExtraSources), so it is applied wherever gear is (the world, Online dungeon runs and rifts).
-- Data: Hero.Endgame.Paragon = { Level, Xp, Points = { [boardId] = n } } (Services/Online/EndgameData).
--
-- Player attributes (every client can read them: WorldHud's bar, Nameplates): ParagonLevel, ParagonXp, ParagonNext.
-- OnlineAction handled: GetParagon, ParagonSpend(boardId, count), ParagonReset() (free respec), GetState.
-- OnlineEvent fired: "Paragon" { Level, Xp, Next, Points = { [boardId] = n }, Unspent, Sheet }, "Toast".
-- API: ParagonService.AddXp(player, xp) -> taken, ParagonService.Level(player) -> number, ParagonService.Start().
-- Debug (TrainingService.RegisterDebugCommand): SetParagonXp(playerName?, xp) adds `xp` Paragon XP (even below the
--   cap); SetParagonLevel(playerName?, level).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Paragon = require(ReplicatedStorage.Shared.Online.Paragon)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)
local EndgameData = require(script.Parent.EndgameData)

local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getTraining = OnlineNet.Lazy("TrainingService")

local ParagonService = {}

local MAX_LEVELS_PER_AWARD = 200 -- a huge award can't spin forever

local function unspent(data: { [string]: any }): number
	return math.max(data.Level - Paragon.Spent(data.Points), 0)
end

local function setAttributes(player: Player)
	local data = EndgameData.Paragon(player)
	if not data then
		return
	end
	player:SetAttribute("ParagonLevel", if data.Level > 0 then data.Level else nil)
	player:SetAttribute("ParagonXp", data.Xp)
	player:SetAttribute("ParagonNext", Paragon.XpToNext(data.Level))
end

local function publish(player: Player)
	local data = EndgameData.Paragon(player)
	if not data then
		return
	end
	setAttributes(player)
	OnlineNet.Fire(player, "Paragon", {
		Level = data.Level,
		Xp = data.Xp,
		Next = Paragon.XpToNext(data.Level),
		Points = table.clone(data.Points),
		Unspent = unspent(data),
		Sheet = Paragon.Sheet(data.Points),
		AtCap = (function()
			local hero = EndgameData.Hero(player)
			return hero ~= nil and (hero.Level or 0) >= Leveling.MaxLevel
		end)(),
	})
end

local function refreshStats(player: Player)
	local gear = getGear()
	if gear and type(gear.Refresh) == "function" then
		task.defer(function()
			pcall(gear.Refresh, player)
		end)
	end
end

function ParagonService.Level(player: Player): number
	local data = EndgameData.Paragon(player)
	return if data then data.Level else 0
end

-- Adds Paragon XP; returns what was taken (everything, unless the hero isn't loaded).
function ParagonService.AddXp(player: Player, xp: number): number
	local data = EndgameData.Paragon(player)
	if not data or typeof(xp) ~= "number" or xp ~= xp or xp <= 0 or xp == math.huge then
		return 0
	end
	local gain = math.floor(xp)
	local before = data.Level
	data.Xp += gain
	local guard = 0
	while data.Level < Paragon.MaxLevel and data.Xp >= Paragon.XpToNext(data.Level) and guard < MAX_LEVELS_PER_AWARD do
		data.Xp -= Paragon.XpToNext(data.Level)
		data.Level += 1
		guard += 1
	end
	EndgameData.Dirty(player, data.Level > before)
	if data.Level > before then
		OnlineNet.Toast(player, `◆ Paragon {data.Level}! A point waits on your boards (U).`, "Level")
		publish(player)
	else
		setAttributes(player)
	end
	return gain
end

local function onSpend(player: Player, boardId: any, count: any)
	local board = Paragon.Get(boardId)
	local data = EndgameData.Paragon(player)
	if not board or not data then
		return
	end
	local n = if OnlineNet.IsInt(count, 1, 1000) then count :: number else 1
	local have = data.Points[board.Id] or 0
	n = math.min(n, unspent(data), board.Cap - have)
	if n <= 0 then
		OnlineNet.Toast(player, if have >= board.Cap then `{board.Name} is full.` else "No Paragon points to spend.", "Warn")
		return
	end
	data.Points[board.Id] = have + n
	EndgameData.Dirty(player, false)
	refreshStats(player)
	publish(player)
end

local function onReset(player: Player)
	local data = EndgameData.Paragon(player)
	if not data then
		return
	end
	data.Points = {}
	EndgameData.Dirty(player, false)
	refreshStats(player)
	publish(player)
	OnlineNet.Toast(player, "Paragon points returned.", "Info")
end

local function findPlayer(name: any): Player?
	if type(name) == "string" and name ~= "" then
		local p = Players:FindFirstChild(name)
		return if p and p:IsA("Player") then p else nil
	end
	return Players:GetPlayers()[1]
end

local started = false
function ParagonService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	local progression = getProgression()
	if progression then
		progression.OverflowXp = ParagonService.AddXp
	else
		warn("[ParagonService] ProgressionService unavailable: no Paragon XP this session.")
	end
	local gear = getGear()
	if gear and type(gear.ExtraSources) == "table" then
		table.insert(gear.ExtraSources, function(player: Player, _hero: any)
			local data = EndgameData.Paragon(player)
			return if data then Paragon.Sheet(data.Points) else nil
		end)
	else
		warn("[ParagonService] GearStatService.ExtraSources unavailable: Paragon boards add no stats this session.")
	end

	OnlineNet.On("GetParagon", publish)
	OnlineNet.On("GetState", function(player: Player)
		task.delay(1, publish, player)
	end)
	OnlineNet.On("ParagonSpend", onSpend)
	OnlineNet.On("ParagonReset", onReset)

	local profile = getProfile()
	for _, signalName in { "Loaded", "ActiveChanged" } do
		local signal = profile and profile[signalName]
		if type(signal) == "table" and type(signal.Connect) == "function" then
			signal:Connect(function(player: Player)
				task.defer(function()
					setAttributes(player)
					refreshStats(player)
				end)
			end)
		end
	end
	for _, player in Players:GetPlayers() do
		task.spawn(setAttributes, player)
	end

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		-- SetParagonXp(playerName?, xp): adds Paragon XP (works below the level cap too)
		training.RegisterDebugCommand("SetParagonXp", function(playerName: any, xp: any)
			local target = findPlayer(playerName)
			if not target then
				return "no player"
			end
			local taken = ParagonService.AddXp(target, tonumber(xp) or Paragon.XpToNext(ParagonService.Level(target)))
			return `+{taken} Paragon XP: Paragon {ParagonService.Level(target)}`
		end)
		-- SetParagonLevel(playerName?, level): sets the Paragon level (XP 0; spent points beyond it are refunded)
		training.RegisterDebugCommand("SetParagonLevel", function(playerName: any, level: any)
			local target = findPlayer(playerName)
			local data = target and EndgameData.Paragon(target)
			if not target or not data then
				return "no player / hero"
			end
			data.Level = math.clamp(math.floor(tonumber(level) or 0), 0, Paragon.MaxLevel)
			data.Xp = 0
			if Paragon.Spent(data.Points) > data.Level then
				data.Points = {}
			end
			EndgameData.Dirty(target, true)
			refreshStats(target)
			publish(target)
			return `Paragon {data.Level}`
		end)
	end
end

return ParagonService
