-- Pantheon Online duels and the Coliseum (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass"). Numbers:
-- Shared/Online/Duels. Client: Controllers/Online/DuelUi.
--
-- Duels. The world is PvE (every world player is on team "World"); a duel makes exactly two of them enemies for a
-- while through CombatService.HostilityOverrides (CanAffect), with WorldService's safe-zone filter and GearStatService's
-- outgoing gear damage honouring the same check, so duels work in town too. Summons count for their owner
-- (SummonOwner ObjectValue). Flow: DuelChallenge(userId) (in range, same zone, neither busy) -> the other gets
-- "DuelInvite" and answers DuelAccept / DuelDecline (InviteTimeout) -> a ring at the pair's midpoint, both placed
-- facing each other and healed, 3-2-1 ("Countdown") -> "Fighting": hostile to each other only. A blow from the
-- opponent that would kill leaves the loser at 1 HP (a CombatService.LethalGuard) and ends the duel. Also ends it:
-- leaving the ring for OutsideGrace s, leaving the world / zone / game, dying to something else, DuelForfeit, or
-- TimeLimit (the higher health fraction wins; equal is a draw). Afterwards both are cleansed and healed to full.
-- Stats: AchievementService tallies DuelsFought / DuelsWon (the Season Pass and weekly tasks read them).
-- Every client gets the duels ("Duel" events, FireAll) to draw the rings: anyone nearby can watch.
--
-- Coliseum. The NPC "Coliseum" in Helios' Rest opens DuelUi's Coliseum panel (NpcService OpenScreen "Coliseum");
-- ColiseumJoin (in range of the NPC, out of combat, not dueling) remembers where the hero stood, takes them out of
-- the world (WorldService.LeaveWorld) and readies them for ranked in the arena lobby (MatchService.SetReady: the
-- same-server arena, Config.Match.Mode). When their ranked match is over (attribute MatchTeam came and went and
-- MatchService.IsPlayerBusy is false) they are put back where they stood (WorldService.ReturnToWorld).
-- ColiseumLeave (before a match starts) unreadies and returns them. Player attribute ColiseumQueued while queued.
-- Queues (Wave 9): ColiseumJoin(mode) picks a Config.Match.QueueModes queue ("2v2" | "3v3", default Config.Match.Mode;
-- separate queues and ratings, RatingService); attribute ColiseumMode while queued. ColiseumInfo() answers
-- "ColiseumInfo" { Modes = { { Id, Name, TeamSize, Rating, Wins, Losses, Tier, Peak, Games } }, Season = { Id, Name,
-- Ends }?, Rewards = { { Tier, Title?, Cosmetic?, Gold? } }, Claimed = { { Season, Tier } }, Queued = mode?,
-- MinGames } (the Coliseum panel and LeaderboardUi's ARENA view).
--
-- OnlineAction handled: GetState (active duels), DuelChallenge(userId), DuelAccept(fromUserId),
--   DuelDecline(fromUserId), DuelForfeit(), ColiseumJoin(mode?), ColiseumLeave(), ColiseumInfo(); Studio:
--   DebugDuelBot(championId?).
-- OnlineEvent fired:
--   "DuelInvite" { FromUserId, FromName, Expires (s) }       to the challenged player
--   "Duel" { Id, ZoneId, Center, Radius, Phase = "Countdown" | "Fighting" | "Over", StartsAt, EndsAt (server time),
--            A = { UserId, Name, Model }, B = { ... }, Winner? (UserId; 0 = draw), Reason?, Stats? = { [userId string] =
--            { Won, Fought } } }                             to everyone
--   "DuelGone" { Id }, "DuelList" { Duels = { Duel } } (GetState), "DuelWarn" { Seconds } (outside the ring), "Toast"
-- Player attributes: Dueling (duel id), ColiseumQueued (bool).
-- API: DuelService.IsDueling(player) -> boolean, DuelService.Start().
-- Debug (TrainingService.RegisterDebugCommand): DuelBot(playerName?, championId?, difficulty?) starts a duel against an
--   AI bot (BotService) at once; EndDuels().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Duels = require(ReplicatedStorage.Shared.Online.Duels)
local OnlineNet = require(script.Parent.OnlineNet)
local CombatService = require(script.Parent.Parent.CombatService)

local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getAchievementService = OnlineNet.Lazy("Online/AchievementService")
local getMatchService = OnlineNet.Lazy("MatchService")
local getBotService = OnlineNet.Lazy("BotService")
local getTrainingService = OnlineNet.Lazy("TrainingService")
local getRatingService = OnlineNet.Lazy("RatingService")

local DuelService = {}

local TICK = 0.2
local RING_SLACK = 1.5 -- studs past the ring before the outside timer starts

type Fighter = {
	Player: Player?,
	UserId: number,
	Name: string,
	Model: Model?,
	Bot: boolean,
	OutsideSince: number?,
	LastWarn: number?,
}
type Duel = {
	Id: number,
	ZoneId: string,
	Center: Vector3,
	Phase: string,
	A: Fighter,
	B: Fighter,
	StartsAt: number,
	EndsAt: number,
	Winner: number?,
	Reason: string?,
	Stats: any,
}

local started = false
local nextId = 0
local duels: { [number]: Duel } = {}
local duelOf: { [Player]: Duel } = {}
local modelDuel: { [Model]: Duel } = {}
local invites: { [Player]: { [number]: number } } = {} -- challenged -> { [challenger userId] = expires (os.clock) }
local lastChallenge: { [Player]: number } = {}
local coliseum: { [Player]: { ZoneId: string, Position: Vector3, Facing: Vector3, Played: boolean, Since: number, Mode: string } } = {}

local matchConfig = Config.Match :: any
local function queueMode(value: any): string
	for _, id in matchConfig.QueueModes or {} do
		if id == value then
			return id
		end
	end
	return matchConfig.Mode
end

local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[fn], ...)
	if not ok then
		warn(`[DuelService] {fn} failed: {result}`)
	end
	return ok, result
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function rootOf(model: Model?): BasePart?
	local root = model and model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function inWorld(player: Player): boolean
	return player.Parent == Players and player:GetAttribute("InWorld") == true and player:GetAttribute("InOnlineRun") ~= true
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

-- The fighter a model acts for: itself, or the character owning a summon.
local function ownerOf(model: Model): Model
	local owner = model:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return owner.Value :: Model
	end
	return model
end

local function opponentOf(duel: Duel, model: Model): Fighter?
	if duel.A.Model == model then
		return duel.B
	elseif duel.B.Model == model then
		return duel.A
	end
	return nil
end

local function hostile(source: Model, target: Model): boolean
	if next(modelDuel) == nil then
		return false
	end
	local a = ownerOf(source)
	local duel = modelDuel[a]
	if not duel or duel.Phase ~= "Fighting" then
		return false
	end
	local opponent = opponentOf(duel, a)
	return opponent ~= nil and opponent.Model ~= nil and opponent.Model == ownerOf(target)
end

local finish: (duel: Duel, winner: Fighter?, reason: string) -> ()

local function lethalGuard(target: Model, source: Model?): boolean
	local duel = modelDuel[target]
	if not duel or duel.Phase ~= "Fighting" or source == nil then
		return false
	end
	local opponent = opponentOf(duel, target)
	if not opponent or opponent.Model == nil or opponent.Model ~= ownerOf(source) then
		return false -- a mob (or anything else) can still kill a duelist
	end
	task.defer(finish, duel, opponent, "Defeated")
	return true
end

local function damageFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	if Duels.DamageScale ~= 1 and source and amount > 0 and hostile(source, target) then
		return amount * Duels.DamageScale
	end
	return amount
end

----------------------------------------------------------------------------------------------------
-- Duel state
----------------------------------------------------------------------------------------------------

local function fighterView(f: Fighter): any
	return { UserId = f.UserId, Name = f.Name, Model = f.Model }
end

local function view(duel: Duel): any
	return {
		Id = duel.Id,
		ZoneId = duel.ZoneId,
		Center = duel.Center,
		Radius = Duels.Radius,
		Phase = duel.Phase,
		StartsAt = duel.StartsAt,
		EndsAt = duel.EndsAt,
		A = fighterView(duel.A),
		B = fighterView(duel.B),
		Winner = duel.Winner,
		Reason = duel.Reason,
		Stats = duel.Stats,
	}
end

local function broadcast(duel: Duel)
	OnlineNet.FireAll("Duel", view(duel))
end

function DuelService.IsDueling(player: Player): boolean
	return duelOf[player] ~= nil
end

local function healFull(model: Model?)
	if model and CombatService.IsAlive(model) then
		pcall(CombatService.Cleanse, model)
		local max = model:GetAttribute("MaxHealth")
		if type(max) == "number" then
			CombatService.Heal(nil, model, max)
		end
	end
end

local function refreshModel(f: Fighter, duel: Duel)
	if f.Player then
		local character = f.Player.Character
		if character ~= f.Model then
			if f.Model and modelDuel[f.Model] == duel then
				modelDuel[f.Model] = nil
			end
			f.Model = character
		end
	end
	if f.Model and duel.Phase ~= "Over" then
		modelDuel[f.Model] = duel
	end
end

local function tally(player: Player?, stat: string): number
	if not player then
		return 0
	end
	local ok, n = call(getAchievementService(), "Get", player, stat)
	return if ok and type(n) == "number" then n else 0
end

finish = function(duel: Duel, winner: Fighter?, reason: string)
	if duel.Phase == "Over" then
		return
	end
	duel.Phase = "Over"
	duel.Winner = if winner then winner.UserId else 0
	duel.Reason = reason
	for _, f in { duel.A, duel.B } do
		if f.Model and modelDuel[f.Model] == duel then
			modelDuel[f.Model] = nil
		end
		if f.Player then
			duelOf[f.Player] = nil
			if f.Player.Parent then
				f.Player:SetAttribute("Dueling", nil)
			end
		end
		healFull(f.Model)
	end
	-- stats (duels against a debug bot don't count)
	local stats = {}
	if not duel.A.Bot and not duel.B.Bot then
		local achievements = getAchievementService()
		for _, f in { duel.A, duel.B } do
			if f.Player and f.Player.Parent then
				call(achievements, "Progress", f.Player, "DuelsFought", 1)
				if winner == f then
					call(achievements, "Progress", f.Player, "DuelsWon", 1)
				end
			end
		end
	end
	for _, f in { duel.A, duel.B } do
		if f.Player then
			stats[tostring(f.UserId)] = { Won = tally(f.Player, "DuelsWon"), Fought = tally(f.Player, "DuelsFought") }
		end
	end
	duel.Stats = stats
	broadcast(duel)
	for _, f in { duel.A, duel.B } do
		if f.Bot and f.Model then
			local model = f.Model
			task.delay(1.2, function()
				call(getBotService(), "Despawn", model)
			end)
		end
	end
	task.delay(Duels.ResultTime, function()
		duels[duel.Id] = nil
		OnlineNet.FireAll("DuelGone", { Id = duel.Id })
	end)
end

local function placeFighter(f: Fighter, zoneId: string, position: Vector3, facing: Vector3)
	if f.Player then
		call(getWorldService(), "TravelToPoint", f.Player, zoneId, position, facing)
	elseif f.Model then
		local root = rootOf(f.Model)
		local y = if root then root.Position.Y else position.Y + 3
		f.Model:PivotTo(CFrame.lookAt(Vector3.new(position.X, y, position.Z), Vector3.new(position.X, y, position.Z) + facing))
	end
end

local function begin(a: Fighter, b: Fighter, zoneId: string): Duel?
	local ra, rb = rootOf(a.Model), rootOf(b.Model)
	if not ra or not rb then
		return nil
	end
	nextId += 1
	local mid = (ra.Position + rb.Position) / 2
	local floorY = mid.Y - 3
	local ok, zone = call(getWorldService(), "GetZone", zoneId)
	if ok and type(zone) == "table" and type(zone.FloorY) == "number" then
		floorY = zone.FloorY
	end
	local center = Vector3.new(mid.X, floorY, mid.Z)
	local dir = flat(rb.Position - ra.Position)
	dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.xAxis
	local duel: Duel = {
		Id = nextId,
		ZoneId = zoneId,
		Center = center,
		Phase = "Countdown",
		A = a,
		B = b,
		StartsAt = serverNow() + Duels.Countdown,
		EndsAt = 0,
	}
	duels[duel.Id] = duel
	for _, f in { a, b } do
		if f.Player then
			duelOf[f.Player] = duel
			f.Player:SetAttribute("Dueling", duel.Id)
		end
		refreshModel(f, duel)
	end
	task.spawn(placeFighter, a, zoneId, center - dir * Duels.StartOffset, dir)
	task.spawn(placeFighter, b, zoneId, center + dir * Duels.StartOffset, -dir)
	healFull(a.Model)
	healFull(b.Model)
	broadcast(duel)
	task.delay(Duels.Countdown, function()
		if duel.Phase ~= "Countdown" then
			return
		end
		duel.Phase = "Fighting"
		duel.EndsAt = serverNow() + Duels.TimeLimit
		healFull(a.Model)
		healFull(b.Model)
		broadcast(duel)
	end)
	return duel
end

local function playerFighter(player: Player): Fighter
	return { Player = player, UserId = player.UserId, Name = player.DisplayName, Model = player.Character, Bot = false }
end

local function healthFraction(model: Model?): number
	if not model or not CombatService.IsAlive(model) then
		return 0
	end
	local health = model:GetAttribute("Health")
	local max = model:GetAttribute("MaxHealth")
	if type(health) ~= "number" or type(max) ~= "number" or max <= 0 then
		return 0
	end
	return health / max
end

-- Why fighter `f` can no longer take part (nil: fine).
local function gone(f: Fighter, duel: Duel): string?
	if f.Player then
		local p = f.Player
		if p.Parent ~= Players then
			return "Left"
		end
		if not inWorld(p) or p:GetAttribute("OnlineZone") ~= duel.ZoneId then
			return "Left"
		end
	end
	if not f.Model or not f.Model.Parent or not CombatService.IsAlive(f.Model) then
		return "Fell"
	end
	return nil
end

local function tickDuel(duel: Duel, now: number)
	if duel.Phase == "Over" then
		return
	end
	refreshModel(duel.A, duel)
	refreshModel(duel.B, duel)
	for _, f in { duel.A, duel.B } do
		local reason = gone(f, duel)
		if reason then
			finish(duel, if f == duel.A then duel.B else duel.A, reason)
			return
		end
	end
	if duel.Phase ~= "Fighting" then
		return
	end
	-- the ring
	for _, f in { duel.A, duel.B } do
		local root = rootOf(f.Model)
		if root then
			local outside = flat(root.Position - duel.Center).Magnitude > Duels.Radius + RING_SLACK
			if outside then
				f.OutsideSince = f.OutsideSince or now
				local left = Duels.OutsideGrace - (now - (f.OutsideSince :: number))
				if left <= 0 then
					finish(duel, if f == duel.A then duel.B else duel.A, "LeftRing")
					return
				end
				if f.Player and (f.LastWarn == nil or now - (f.LastWarn :: number) >= 0.9) then
					f.LastWarn = now
					OnlineNet.Fire(f.Player, "DuelWarn", { Seconds = math.ceil(left) })
				end
			else
				f.OutsideSince = nil
				f.LastWarn = nil
			end
		end
	end
	-- the clock
	if serverNow() >= duel.EndsAt then
		local fa, fb = healthFraction(duel.A.Model), healthFraction(duel.B.Model)
		local winner = if math.abs(fa - fb) < 0.005 then nil elseif fa > fb then duel.A else duel.B
		finish(duel, winner, "Time")
	end
end

----------------------------------------------------------------------------------------------------
-- Challenges
----------------------------------------------------------------------------------------------------

-- Why `player` can't duel right now (nil: they can).
local function busyReason(player: Player): string?
	if not inWorld(player) then
		return "must be out in the world"
	end
	if duelOf[player] then
		return "is already dueling"
	end
	if coliseum[player] then
		return "is queued for the Coliseum"
	end
	local character = player.Character
	if not character or not CombatService.IsAlive(character) then
		return "isn't standing"
	end
	return nil
end

local function within(a: Player, b: Player, range: number): boolean
	local ra, rb = rootOf(a.Character), rootOf(b.Character)
	return ra ~= nil and rb ~= nil and flat(ra.Position - rb.Position).Magnitude <= range
end

local function onChallenge(player: Player, userId: any)
	if not OnlineNet.IsInt(userId, 1) then
		return
	end
	local now = os.clock()
	if now - (lastChallenge[player] or -math.huge) < Duels.ChallengeCooldown then
		OnlineNet.Toast(player, "Wait a moment before challenging again.", "Warn")
		return
	end
	local target = Players:GetPlayerByUserId(userId)
	if not target or target == player then
		return
	end
	local mine = busyReason(player)
	if mine then
		OnlineNet.Toast(player, if duelOf[player] then "You are already dueling." else "You can't duel right now.", "Warn")
		return
	end
	local theirs = busyReason(target)
	if theirs then
		OnlineNet.Toast(player, `{target.DisplayName} {theirs}.`, "Warn")
		return
	end
	if target:GetAttribute("OnlineZone") ~= player:GetAttribute("OnlineZone") or not within(player, target, Duels.ChallengeRange) then
		OnlineNet.Toast(player, `{target.DisplayName} is too far away to duel.`, "Warn")
		return
	end
	lastChallenge[player] = now
	invites[target] = invites[target] or {}
	invites[target][player.UserId] = now + Duels.InviteTimeout
	OnlineNet.Fire(target, "DuelInvite", { FromUserId = player.UserId, FromName = player.DisplayName, Expires = Duels.InviteTimeout })
	OnlineNet.Toast(player, `⚔ Duel challenge sent to {target.DisplayName}.`, "Info")
end

local function takeInvite(player: Player, fromUserId: any): Player?
	if not OnlineNet.IsInt(fromUserId, 1) then
		return nil
	end
	local mine = invites[player]
	local expires = mine and mine[fromUserId]
	if mine then
		mine[fromUserId] = nil
	end
	if not expires or os.clock() > expires then
		OnlineNet.Toast(player, "That challenge has expired.", "Warn")
		return nil
	end
	return Players:GetPlayerByUserId(fromUserId)
end

local function onAccept(player: Player, fromUserId: any)
	local challenger = takeInvite(player, fromUserId)
	if not challenger then
		return
	end
	for _, p in { player, challenger } do
		local reason = busyReason(p)
		if reason then
			local text = if p == player then "You can't duel right now." else `{p.DisplayName} {reason}.`
			OnlineNet.Toast(player, text, "Warn")
			return
		end
	end
	local zoneId = player:GetAttribute("OnlineZone")
	if typeof(zoneId) ~= "string" or challenger:GetAttribute("OnlineZone") ~= zoneId
		or not within(player, challenger, Duels.ChallengeRange * 1.5)
	then
		OnlineNet.Toast(player, `{challenger.DisplayName} is too far away now.`, "Warn")
		return
	end
	invites[challenger] = nil
	if not begin(playerFighter(challenger), playerFighter(player), zoneId) then
		OnlineNet.Toast(player, "The duel couldn't start.", "Warn")
	end
end

local function onDecline(player: Player, fromUserId: any)
	if not OnlineNet.IsInt(fromUserId, 1) then
		return
	end
	local mine = invites[player]
	if not mine or mine[fromUserId] == nil then
		return -- no such invite: never toast a player who didn't challenge us
	end
	mine[fromUserId] = nil
	local challenger = Players:GetPlayerByUserId(fromUserId)
	if challenger then
		OnlineNet.Toast(challenger, `{player.DisplayName} declined your duel.`, "Info")
	end
end

local function onForfeit(player: Player)
	local duel = duelOf[player]
	if not duel then
		return
	end
	local me = if duel.A.Player == player then duel.A else duel.B
	finish(duel, if me == duel.A then duel.B else duel.A, "Forfeit")
end

----------------------------------------------------------------------------------------------------
-- Coliseum
----------------------------------------------------------------------------------------------------

local function returnFromColiseum(player: Player, note: string?)
	local record = coliseum[player]
	coliseum[player] = nil
	if player.Parent then
		player:SetAttribute("ColiseumQueued", nil)
		player:SetAttribute("ColiseumMode", nil)
	end
	if not record or player.Parent ~= Players then
		return
	end
	task.spawn(function()
		local ok, back = call(getWorldService(), "ReturnToWorld", player, record.ZoneId, record.Position, record.Facing)
		if not ok or back ~= true then
			call(getWorldService(), "EnterWorld", player)
		end
		if note then
			OnlineNet.Toast(player, note, "Info")
		end
	end)
end

local function onColiseumJoin(player: Player, modeArg: any)
	if coliseum[player] then
		return
	end
	local modeId = queueMode(modeArg)
	local modeDef = matchConfig.Modes[modeId] or {}
	local matches = getMatchService()
	if not matches or type(matches.SetReady) ~= "function" then
		OnlineNet.Toast(player, "The Coliseum gates are closed today.", "Warn")
		return
	end
	if busyReason(player) then
		OnlineNet.Toast(player, "You can't enter the Coliseum right now.", "Warn")
		return
	end
	local ok, near = call(getNpcService(), "InRange", player, Duels.ColiseumNpc, Duels.ColiseumRange)
	if ok and near == false then
		OnlineNet.Toast(player, "Speak with the Lanista to enter the Coliseum.", "Warn")
		return
	end
	local _, fighting = call(getWorldService(), "InCombat", player)
	if fighting == true then
		OnlineNet.Toast(player, "You can't leave for the Coliseum in the middle of a fight.", "Warn")
		return
	end
	local root = rootOf(player.Character)
	local zoneId = player:GetAttribute("OnlineZone")
	if not root or typeof(zoneId) ~= "string" then
		return
	end
	coliseum[player] = {
		ZoneId = zoneId,
		Position = root.Position,
		Facing = root.CFrame.LookVector,
		Played = false,
		Since = os.clock(),
		Mode = modeId,
	}
	player:SetAttribute("ColiseumQueued", true)
	player:SetAttribute("ColiseumMode", modeId)
	call(getWorldService(), "LeaveWorld", player, true)
	task.spawn(function()
		-- the lobby body loads first; then ready up (a few tries while the lobby catches up)
		for _ = 1, 20 do
			task.wait(0.5)
			if not coliseum[player] or player.Parent ~= Players then
				return
			end
			local done, readied = call(matches, "SetReady", player, true, modeId)
			if done and readied == true then
				OnlineNet.Toast(player, `⚔ You wait at the Coliseum gate for a ranked {modeId}{if modeDef.Name then " (" .. modeDef.Name .. ")" else ""}. The crowd is already chanting.`, "Info")
				return
			end
		end
		returnFromColiseum(player, "The Coliseum couldn't take you right now. Try again later.")
	end)
end

local function onColiseumLeave(player: Player)
	local record = coliseum[player]
	if not record or player:GetAttribute("MatchTeam") ~= nil then
		return
	end
	call(getMatchService(), "SetReady", player, false)
	returnFromColiseum(player, "You leave the Coliseum queue.")
end

local function tickColiseum()
	local matches = getMatchService()
	for player, record in coliseum do
		if player.Parent ~= Players then
			coliseum[player] = nil
		elseif player:GetAttribute("InWorld") == true then
			coliseum[player] = nil -- back in the world some other way
			player:SetAttribute("ColiseumQueued", nil)
			player:SetAttribute("ColiseumMode", nil)
		elseif player:GetAttribute("MatchTeam") ~= nil then
			record.Played = true
		elseif record.Played then
			local _, busy = call(matches, "IsPlayerBusy", player)
			if busy ~= true then
				returnFromColiseum(player, "The crowd roars as you leave the Coliseum.")
			end
		end
	end
end

-- The hero's arena standing per queue, the arena season and its rewards (the Coliseum panel, LeaderboardUi).
local function onColiseumInfo(player: Player)
	local _, summary = call(getRatingService(), "Summary", player)
	local modes = {}
	for _, id in matchConfig.QueueModes or { matchConfig.Mode } do
		local def = matchConfig.Modes[id] or {}
		local m = type(summary) == "table" and summary.Modes and summary.Modes[id] or {}
		table.insert(modes, {
			Id = id,
			Name = def.Name or id,
			TeamSize = def.TeamSize,
			Rating = m.Rating or 0,
			Wins = m.Wins or 0,
			Losses = m.Losses or 0,
			Tier = m.Tier,
			Peak = m.Peak or m.Rating or 0,
			Games = m.Games or 0,
		})
	end
	local seasonView, rewards = nil, {}
	local okSeasons, Seasons = pcall(require, ReplicatedStorage.Shared.Online.Seasons)
	if okSeasons and type(Seasons) == "table" then
		local current = Seasons.Current()
		if current then
			seasonView = { Id = current.Id, Name = current.Name, Ends = current.Ends }
		end
		for _, row in Seasons.ArenaRewards or {} do
			table.insert(rewards, { Tier = row.Tier, Title = row.Title, Cosmetic = row.Cosmetic, Gold = row.Gold })
		end
	end
	local record = coliseum[player]
	OnlineNet.Fire(player, "ColiseumInfo", {
		Modes = modes,
		Season = seasonView,
		Rewards = rewards,
		Claimed = if type(summary) == "table" then summary.Claimed else {},
		Queued = if record then record.Mode else nil,
		MinGames = matchConfig.SeasonMinGames,
	})
end

----------------------------------------------------------------------------------------------------
-- Debug: a duel against an AI bot
----------------------------------------------------------------------------------------------------

local function duelBot(player: Player, championId: any, difficulty: any): string
	if not OnlineNet.IsStudio then
		return "Studio only"
	end
	local reason = busyReason(player)
	if reason then
		return "player " .. reason
	end
	local bots = getBotService()
	if not bots or type(bots.Spawn) ~= "function" then
		return "no BotService"
	end
	local root = rootOf(player.Character)
	local zoneId = player:GetAttribute("OnlineZone")
	if not root or typeof(zoneId) ~= "string" then
		return "no body / zone"
	end
	local champion = if typeof(championId) == "string" and championId ~= "" then championId else Config.Combat.DefaultChampion
	local look = flat(root.CFrame.LookVector)
	look = if look.Magnitude > 0.1 then look.Unit else Vector3.zAxis
	local position = root.Position + look * 16
	local ok, model = call(bots, "Spawn", "Duel Bot", "DuelBot", champion, if typeof(difficulty) == "string" then difficulty else "Normal", position, -look)
	if not ok or typeof(model) ~= "Instance" or not model:IsA("Model") then
		return "bot spawn failed"
	end
	local _, zone = call(getWorldService(), "GetZone", zoneId)
	if type(zone) == "table" and zone.Region then
		call(bots, "SetRegion", model, zone.Region)
	end
	-- the bot's health matches the hero's, so the fight lasts
	local max = player.Character and player.Character:GetAttribute("MaxHealth")
	if type(max) == "number" then
		model:SetAttribute("BaseMaxHealth", max)
		model:SetAttribute("MaxHealth", max)
		model:SetAttribute("Health", max)
	end
	local bot: Fighter = { Player = nil, UserId = -(nextId + 1), Name = "Duel Bot", Model = model, Bot = true }
	local duel = begin(playerFighter(player), bot, zoneId)
	if not duel then
		call(bots, "Despawn", model)
		return "duel failed"
	end
	return `duel {duel.Id} vs bot ({champion})`
end

local function registerDebugCommands()
	local training = getTrainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local function target(name: any): Player?
		if typeof(name) == "string" and name ~= "" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	training.RegisterDebugCommand("DuelBot", function(name: any, championId: any, difficulty: any)
		local player = target(name)
		return if player then duelBot(player, championId, difficulty) else "no player"
	end)
	-- photo mode is client-side (Controllers/Online/PhotoMode); this toggles it on a player's client (on: true / false / nil)
	training.RegisterDebugCommand("PhotoMode", function(name: any, on: any)
		local player = target(name)
		if not player then
			return "no player"
		end
		local want = if on == true or on == "true" or on == "on" then true elseif on == false or on == "false" or on == "off" then false else nil
		OnlineNet.Fire(player, "PhotoMode", { On = want })
		return "sent"
	end)
	training.RegisterDebugCommand("EndDuels", function()
		local n = 0
		for _, duel in duels do
			if duel.Phase ~= "Over" then
				finish(duel, nil, "Ended")
				n += 1
			end
		end
		return n
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function sendList(player: Player)
	local list = {}
	for _, duel in duels do
		table.insert(list, view(duel))
	end
	OnlineNet.Fire(player, "DuelList", { Duels = list })
end

function DuelService.Start()
	if started then
		return
	end
	started = true

	table.insert(CombatService.HostilityOverrides, hostile)
	table.insert(CombatService.LethalGuards, lethalGuard)
	table.insert(CombatService.DamageFilters, damageFilter)
	CombatService.Died:Connect(function(model: Model)
		local duel = modelDuel[model]
		if duel and duel.Phase ~= "Over" then
			local opponent = opponentOf(duel, model)
			finish(duel, opponent, "Fell")
		end
	end)

	OnlineNet.On("GetState", sendList)
	OnlineNet.On("DuelChallenge", onChallenge)
	OnlineNet.On("DuelAccept", onAccept)
	OnlineNet.On("DuelDecline", onDecline)
	OnlineNet.On("DuelForfeit", onForfeit)
	OnlineNet.On("ColiseumJoin", onColiseumJoin)
	OnlineNet.On("ColiseumLeave", onColiseumLeave)
	OnlineNet.On("ColiseumInfo", onColiseumInfo)
	OnlineNet.On("DebugDuelBot", function(player, championId)
		if OnlineNet.IsStudio then
			OnlineNet.Toast(player, "DuelBot: " .. duelBot(player, championId, nil), "Info")
		end
	end)
	if OnlineNet.IsStudio then
		task.defer(registerDebugCommands)
	end

	Players.PlayerRemoving:Connect(function(player)
		local duel = duelOf[player]
		if duel then
			local me = if duel.A.Player == player then duel.A else duel.B
			finish(duel, if me == duel.A then duel.B else duel.A, "Left")
		end
		invites[player] = nil
		lastChallenge[player] = nil
		coliseum[player] = nil
	end)

	local acc = 0
	local coliseumAcc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		coliseumAcc += dt
		if acc >= TICK then
			acc = 0
			if next(duels) ~= nil then
				local now = os.clock()
				for _, duel in duels do
					local ok, err = pcall(tickDuel, duel, now)
					if not ok then
						warn(`[DuelService] duel {duel.Id} tick failed: {err}`)
						finish(duel, nil, "Error")
					end
				end
			end
		end
		if coliseumAcc >= 1 then
			coliseumAcc = 0
			if next(coliseum) ~= nil then
				pcall(tickColiseum)
			end
		end
	end)
end

return DuelService
